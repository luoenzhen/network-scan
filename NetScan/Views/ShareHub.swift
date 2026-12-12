import SwiftUI
import PhotosUI
import AVKit
import UniformTypeIdentifiers
import CoreImage.CIFilterBuiltins

@MainActor struct ShareHub: View {
    @StateObject private var server = ShareServer()
    @Environment(\.scenePhase) private var phase
    @State private var picking = false
    @State private var photo: PhotosPickerItem?
    @State private var message = ""
    @State private var draft = ""
    @State private var settings = false
    @State private var media = false
    @State private var player: AVPlayer?
    @State private var videoURL: URL?
    @State private var pending: SharedItem?
    @State private var remote = false
    var body: some View {
        NavigationStack {
            List {
                session
                drive
                if !server.link.isEmpty { conversation; camera }
                Section("Connect") {
                    Button { media = true } label: { Label("Play from Files or NAS", systemImage: "play.tv") }
                    Button { remote = true } label: { Label("Windows remote", systemImage: "laptopcomputer") }
                }
                if !server.status.isEmpty { Text(server.status).foregroundColor(.secondary) }
            }
            .navigationTitle("Share")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { settings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $settings) { SettingsView() }
            .sheet(isPresented: $remote) { PCRemote() }
            .sheet(isPresented: $media) { MoviePicker { url in
                guard url.startAccessingSecurityScopedResource() || FileManager.default.isReadableFile(atPath: url.path) else {
                    server.status = "Cannot access this movie."; return
                }
                videoURL = url
                player = AVPlayer(url: url)
            } }
            .fullScreenCover(isPresented: Binding(get: { player != nil && !media }, set: { if !$0 { closeVideo() } })) {
                VideoPlayer(player: player).onAppear { player?.play() }
                    .overlay(alignment: .topTrailing) { Button("Done") { closeVideo() }.buttonStyle(.borderedProminent).padding() }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
                do {
                    for url in try result.get() {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 16_777_216 else {
                            server.status = "Skipped \(url.lastPathComponent): exceeds 16 MiB."; continue
                        }
                        try server.add(url.lastPathComponent, data: Data(contentsOf: url), publish: true)
                    }
                } catch { server.status = error.localizedDescription }
            }
            .task(id: photo) {
                guard let photo else { return }
                do {
                    guard let bytes = try await photo.loadTransferable(type: Data.self), !Task.isCancelled else { return }
                    let ext = photo.supportedContentTypes.first?.preferredFilenameExtension ?? "img"
                    try server.add("Photo-\(UUID().uuidString.prefix(6)).\(ext)", data: bytes, publish: true)
                } catch { server.status = "Cannot import photo. Check the 16 MiB limit." }
                self.photo = nil
            }
            .alert("Delete this copy from the drive?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
                Button("Delete", role: .destructive) { if let pending { server.remove(pending) } }
                Button("Cancel", role: .cancel) {}
            }
        }
        .onChange(of: phase) { if $0 == .background { server.stop(); draft = ""; message = "" } }
        .onDisappear { server.stopCamera() }
        .onChange(of: settings) { if $0 { server.stopCamera() } }
        .onChange(of: remote) { if $0 { server.stopCamera() } }
        .onChange(of: media) { if $0 { server.stopCamera() } }
        .onChange(of: server.link) { if $0.isEmpty { draft = ""; message = "" } }
    }
    private func closeVideo() {
        player?.pause(); player = nil
        videoURL?.stopAccessingSecurityScopedResource(); videoURL = nil
    }
    private var session: some View {
        Section {
            if server.link.isEmpty {
                Button { server.start() } label: {
                    Label(server.starting ? "Starting…" : "Start a local session", systemImage: "qrcode")
                }.disabled(server.starting)
            } else {
                if let image = qr(server.link) {
                    Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                        .frame(height: 180).padding(12).background(Color.white).frame(maxWidth: .infinity)
                }
                Text(server.link).font(.caption.monospaced()).textSelection(.enabled)
                Button("Copy private link") { UIPasteboard.general.string = server.link }
                LabeledContent("Time left") { Text(server.expires, style: .timer) }
                Toggle("Accept uploads", isOn: $server.uploads)
                Button("End session", role: .destructive) { server.stop(); draft = ""; message = "" }
            }
        } header: { Text("Browser sharing") } footer: {
            Text("Use trusted Wi-Fi only. HTTP is unencrypted. Anyone with the link can access checked files, chat, shared text and any live camera. Keep NetScan open. Sessions end after 15 minutes or when backgrounded.")
        }
    }
    private var drive: some View {
        Section {
            Button { picking = true } label: { Label("Add documents", systemImage: "doc.badge.plus") }
            PhotosPicker(selection: $photo, matching: .images) { Label("Add photo", systemImage: "photo") }
            ForEach(server.files) { item in
                HStack {
                    Button {
                        if server.shared.contains(item.id) { server.shared.remove(item.id) }
                        else { server.shared.insert(item.id) }
                    } label: {
                        Label(item.name, systemImage: server.shared.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    }.buttonStyle(.borderless)
                    Spacer()
                    ShareLink(item: item.url) { Image(systemName: "square.and.arrow.up") }.buttonStyle(.borderless)
                }.swipeActions { Button("Delete", role: .destructive) { pending = item } }
            }
        } header: { Text("Wireless drive · \(server.shared.count) selected") } footer: {
            Text("Imports are selected automatically. Browser uploads stay private until checked. Copies remain on this phone. 16 MiB per file; 64 MiB inbound per session.")
        }
    }
    @ViewBuilder private var conversation: some View {
        Section("Shared clipboard") {
            TextField("Paste or type text", text: $draft, axis: .vertical)
            Button("Send to browser") { server.clip = String(draft.prefix(4000)); draft = "" }
            if !server.clip.isEmpty {
                Text(server.clip).lineLimit(6)
                Button("Copy shared text") { UIPasteboard.general.string = server.clip }
                Button("Clear shared text") { server.clip = "" }
            }
        }
        Section("Offline chat") {
            ForEach(server.chat.indices, id: \.self) { Text(server.chat[$0]) }
            TextField("Write a message", text: $message, axis: .vertical)
            Button("Send message") { server.append(message, from: "iPhone"); message = "" }
        }
    }
    private var camera: some View {
        Section("Live camera · no audio") {
            if let data = server.frame, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 240)
            }
            if server.camera != nil {
                Button("Stop broadcasting", role: .destructive) { server.stopCamera() }
            } else {
                Button("Start camera for everyone with the link") { Task { await server.toggleCamera() } }
            }
        }
    }
    private func qr(_ string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

private struct MoviePicker: UIViewControllerRepresentable {
    let open: (URL) -> Void
    class Coordinator: NSObject, UIDocumentPickerDelegate {
        let open: (URL) -> Void
        init(_ open: @escaping (URL) -> Void) { self.open = open }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { open(url) }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(open) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.movie, .video], asCopy: false)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
