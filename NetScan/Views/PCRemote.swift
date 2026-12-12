import SwiftUI
import CryptoKit
import Security

private final class PCTrust: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let fingerprint: String
    init(_ value: String) { fingerprint = value }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        let hash = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).prefix(8).map { String(format: "%02x", $0) }.joined()
        guard hash == fingerprint else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor struct PCRemote: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var tools = NetworkToolsViewModel()
    @State private var address = ""
    @State private var fingerprint = ""
    @State private var code = ""
    @State private var token = ""
    @State private var session: URLSession?
    @State private var status = ""
    @State private var text = ""
    @State private var power = ""
    @State private var busy = false
    @State private var last = CGSize.zero
    @State private var confirming = false
    var body: some View {
        NavigationStack {
            Form {
                if token.isEmpty {
                    Section("Pair with Windows") {
                        TextField("PC IPv4 address", text: $address).keyboardType(.decimalPad)
                        TextField("16-character certificate ID", text: $fingerprint)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("6-digit code", text: $code).keyboardType(.numberPad)
                        Button("Request pairing") { pair() }
                    }.disabled(busy)
                    Text("Start WindowsRemote/remote.py on your PC. Enter the values shown there, then approve the prompt on the PC within 22 seconds.").font(.caption)
                } else {
                    Section("Trackpad") {
                        RoundedRectangle(cornerRadius: 18).fill(Color.teal.opacity(0.12)).frame(height: 155)
                            .overlay(Text("Drag to move").foregroundColor(.secondary))
                            .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
                                guard !busy else { return }
                                let x = Int(drag.translation.width - last.width)
                                let y = Int(drag.translation.height - last.height)
                                last = drag.translation
                                send("move", ["x":max(-200,min(200,x*2)), "y":max(-200,min(200,y*2))])
                            }.onEnded { _ in last = .zero })
                        HStack { control("Left click","left"); Spacer(); control("Right click","right") }
                        TextField("Text for the focused window", text: $text)
                        Button("Type on PC") { send("type", ["text":text]); text = "" }.disabled(busy || text.isEmpty || text.count > 500)
                    }
                    Section("PowerPoint · focus the presentation first") {
                        HStack { control("Start","start"); Spacer(); control("End","end") }
                        HStack { control("Previous","previous"); Spacer(); control("Next","next") }
                    }
                    Section("Power · also confirm on PC") {
                        ForEach(["sleep","restart","shutdown"], id: \.self) { action in
                            Button(action.capitalized, role: .destructive) { power = action; confirming = true }.disabled(busy)
                        }
                    }
                    Button("Disconnect") { send("disconnect") }.disabled(busy)
                    Button("Forget expired session") { reset(); status = "Close the old PC window before pairing again." }
                }
                if busy { ProgressView() }
                if !status.isEmpty { Text(status).font(.callout) }
                NavigationLink("Wake a sleeping PC") { WakeOnLANView(viewModel: tools).padding() }
            }
            .navigationTitle("PC remote")
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Request \(power)?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Request \(power)", role: .destructive) { send(power) }
            }
        }
        .onDisappear { reset() }
        .onChange(of: phase) { if $0 == .background { reset() } }
    }
    private func control(_ title: String, _ action: String) -> some View {
        Button(title) { send(action) }.buttonStyle(.bordered).disabled(busy)
    }
    private func reset() {
        session?.invalidateAndCancel(); session = nil
        token = ""; code = ""; text = ""; busy = false
    }
    private func pair() {
        let parts = address.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4, parts.map({ String($0) }).joined(separator: ".") == address,
              parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && (16...31).contains(parts[1])),
              fingerprint.count == 16, fingerprint.allSatisfy({ $0.isHexDigit }), code.count == 6 else {
            status = "Check the private IPv4 address, certificate ID and code."; return
        }
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.timeoutIntervalForResource = 28
        session?.invalidateAndCancel()
        session = URLSession(configuration: config, delegate: PCTrust(fingerprint.lowercased()), delegateQueue: nil)
        send("pair", ["code":code])
    }
    private func send(_ action: String, _ values: [String:Any] = [:]) {
        guard let session, !busy, let url = URL(string: "https://\(address):8789/control") else { return }
        var body = values
        body["action"] = action
        body["token"] = token
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        busy = true
        status = action == "pair" ? "Approve the connection on Windows." : ""
        Task {
            defer { if self.session === session { busy = false } }
            do {
                let (data,response) = try await session.data(for: request)
                guard self.session === session else { return }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    status = "Request declined or session expired."; return
                }
                if action == "pair" {
                    let result = try JSONDecoder().decode([String:String].self, from: data)
                    token = result["token"] ?? ""; code = ""
                    status = token.isEmpty ? "Pairing failed." : "Connected to \(address)"
                } else if action == "disconnect" { reset(); status = "Disconnected." }
            } catch { if self.session === session { status = error.localizedDescription } }
        }
    }
}
