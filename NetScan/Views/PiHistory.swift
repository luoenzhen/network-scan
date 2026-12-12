import SwiftUI

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

struct PiHistory: View {
    private struct Entry: Decodable { let time: Double; let latency: Double?; let dns: Bool }
    @AppStorage("piAddress") private var address = ""
    @State private var token = ""
    @State private var rows = [HealthSample]()
    @State private var note = ""
    @State private var busy = false
    @State private var requestTask: Task<Void,Never>?
    var body: some View {
        List {
            Section("Private HTTPS endpoint") {
                TextField("https://pi.example.com:8787", text: $address).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .onChange(of: address) { _ in rows = []; token = ""; note = "" }
                SecureField("Companion token", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Fetch last 24 hours") { requestTask = Task { await fetch() } }
                Text("Use your Pi’s trusted HTTPS address on the LAN or over a private VPN. The token stays in memory only.").font(.caption)
            }.disabled(busy)
            if busy { ProgressView() }
            if !note.isEmpty { Text(note) }
            if !rows.isEmpty {
                Section("Raspberry Pi · not this iPhone") {
                    Text("Latest: " + (rows.last?.date.formatted() ?? "—"))
                    HealthHistory(summary: HealthSummary(rows: rows))
                }
            }
        }.navigationTitle("Pi monitor").onDisappear { requestTask?.cancel(); token = "" }
    }
    @MainActor private func fetch() async {
        rows = []
        guard let base = URLComponents(string: address), base.scheme == "https", base.host != nil,
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil,
              ["","/"].contains(base.path), let url = base.url, token.count >= 32,
              token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            note = "Enter the HTTPS origin and a valid token."; return
        }
        busy = true; note = ""
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel(); busy = false }
        var request = URLRequest(url: url.appendingPathComponent("v1/history"), timeoutInterval: 12)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                note = "Request rejected. Check the token and address."; return
            }
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            rows = entries.suffix(1500).map { HealthSample(date: Date(timeIntervalSince1970: $0.time), profile: "Pi", latency: $0.latency, dns: $0.dns, router: nil) }.sorted { $0.date < $1.date }
            if rows.isEmpty { note = "No samples in the last day." }
        } catch { note = error.localizedDescription }
    }
}
