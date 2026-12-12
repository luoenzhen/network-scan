import SwiftUI
import Network
import AVFoundation
import CoreImage
import UniformTypeIdentifiers

struct SharedItem: Identifiable {
    let id = UUID()
    let url: URL
    var name: String { url.lastPathComponent }
    var bytes: Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
}

final class PreviewFrames: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "netscan.camera")
    private let context = CIContext()
    private var last = 0.0
    var publish: ((Data) -> Void)?
    func start() {
        queue.async {
            guard let camera = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: camera),
                  self.session.canAddInput(input) else { self.publish?(Data()); return }
            self.session.sessionPreset = .medium
            self.session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: self.queue)
            guard self.session.canAddOutput(output) else { self.publish?(Data()); return }
            self.session.addOutput(output)
            self.session.startRunning()
            if !self.session.isRunning { self.publish?(Data()) }
        }
    }
    func stop() { queue.async { self.session.stopRunning() } }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - last > 0.35, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        last = now
        let image = CIImage(cvPixelBuffer: buffer).oriented(.right)
        if let jpeg = context.jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB()) { publish?(jpeg) }
    }
}

@MainActor final class ShareServer: ObservableObject {
    @Published var link = ""
    @Published var status = ""
    @Published var files: [SharedItem] = []
    @Published var shared = Set<UUID>()
    @Published var uploads = false
    @Published var clip = ""
    @Published var chat: [String] = []
    @Published var frame: Data?
    @Published var camera: PreviewFrames?
    @Published var expires = Date()
    @Published var starting = false
    private var listener: NWListener?
    private var clients: [UUID:NWConnection] = [:]
    private var expiry: Task<Void,Never>?
    private var origin = ""
    private var prefix = ""
    private var profile = ""
    private var cameraRequest = UUID()
    private var uploadCount = 0
    private var received = 0
    private let drive = URL.documentsDirectory.appendingPathComponent("SharedDrive", isDirectory: true)
    init() {
        do {
            try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
            files = try FileManager.default.contentsOfDirectory(at: drive, includingPropertiesForKeys: [.isRegularFileKey])
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .map { SharedItem(url: $0) }.sorted { $0.name < $1.name }
        } catch { status = error.localizedDescription }
    }
    func add(_ name: String, data: Data, publish: Bool) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"),
              name.utf8.count <= 180, name.rangeOfCharacter(from: .controlCharacters) == nil,
              data.count <= 16_777_216 else { throw CocoaError(.fileWriteInvalidFileName) }
        var url = drive.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            url = drive.appendingPathComponent(String(UUID().uuidString.prefix(8)) + "-" + name)
        }
        try data.write(to: url, options: .withoutOverwriting)
        let item = SharedItem(url: url)
        files.insert(item, at: 0)
        if publish { shared.insert(item.id) }
    }
    func remove(_ item: SharedItem) {
        do {
            try FileManager.default.removeItem(at: item.url)
            shared.remove(item.id)
            files.removeAll { $0.id == item.id }
        } catch { status = error.localizedDescription }
    }
    func append(_ text: String, from: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        chat = Array((chat + [from + ": " + String(text.prefix(4000))]).suffix(60))
    }
    func start() {
        let info = NetworkInterfaceService.shared.currentInterface
        guard info.isLAN, !info.ipAddress.isEmpty, listener == nil else { status = "Connect to Wi-Fi first."; return }
        do {
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .wifi
            parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(info.ipAddress), port: .any)
            let server = try NWListener(using: parameters)
            listener = server
            profile = DeviceInventory.networkScope(info)
            starting = true
            status = ""
            prefix = "/" + UUID().uuidString.lowercased() + "/"
            server.stateUpdateHandler = { [weak self, weak server] state in
                DispatchQueue.main.async {
                    guard let self, let server, self.listener === server else { return }
                    switch state {
                    case .ready:
                        guard let port = server.port else { self.stop(); return }
                        self.origin = "\(info.ipAddress):\(port.rawValue)"
                        self.link = "http://" + self.origin + self.prefix
                        self.starting = false
                    case .failed(let error), .waiting(let error):
                        self.stop(); self.status = error.localizedDescription
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self, weak server] connection in
                DispatchQueue.main.async {
                    guard let self, let server, self.listener === server, self.clients.count < 6 else { connection.cancel(); return }
                    self.accept(connection)
                }
            }
            expires = Date().addingTimeInterval(900)
            expiry = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard !Task.isCancelled, let self else { return }
                    let now = NetworkInterfaceService.shared.currentInterface
                    if self.expires <= Date() || !now.isLAN || self.profile != DeviceInventory.networkScope(now) {
                        self.stop(); self.status = "Session expired or network changed."; return
                    }
                }
            }
            server.start(queue: .main)
        } catch { status = error.localizedDescription }
    }
    func stopCamera() { cameraRequest = UUID(); camera?.stop(); camera = nil; frame = nil }
    func toggleCamera() async {
        if camera != nil { stopCamera(); return }
        let current = link
        let request = cameraRequest
        guard await AVCaptureDevice.requestAccess(for: .video) else { status = "Allow camera access in Settings."; return }
        guard request == cameraRequest, !current.isEmpty, current == link, camera == nil else { return }
        let feed = PreviewFrames()
        camera = feed
        feed.publish = { [weak self, weak feed] jpeg in
            DispatchQueue.main.async {
                guard let self, let feed, self.camera === feed else { return }
                if jpeg.isEmpty { self.stopCamera(); self.status = "Camera unavailable." }
                else { self.frame = jpeg }
            }
        }
        feed.start()
    }
    func stop() {
        expiry?.cancel(); expiry = nil
        listener?.cancel(); listener = nil
        clients.values.forEach { $0.cancel() }; clients.removeAll()
        stopCamera()
        starting = false; link = ""; uploads = false; received = 0; uploadCount = 0
        chat = []; clip = ""; shared.removeAll()
    }
    private final class Buffer { var data = Data() }
    private func accept(_ connection: NWConnection) {
        let id = UUID()
        clients[id] = connection
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now()+30) { [weak self] in self?.clients.removeValue(forKey: id)?.cancel() }
        read(id, Buffer())
    }
    private func read(_ id: UUID, _ buffer: Buffer) {
        guard let c = clients[id] else { return }
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] part, _, done, error in
            DispatchQueue.main.async {
                guard let self, self.clients[id] != nil else { return }
                guard let part, !part.isEmpty, error == nil else { self.clients.removeValue(forKey: id)?.cancel(); return }
                buffer.data.append(part)
                let data = buffer.data
                guard let split = data.range(of: Data("\r\n\r\n".utf8)) else {
                    if data.count > 8192 || done { self.reply(id, 400) } else { self.read(id, buffer) }
                    return
                }
                guard split.lowerBound <= 8192 else { self.reply(id, 400); return }
                let lines = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                let fields = lines[0].split(separator: " ")
                var headers = [String:String]()
                for line in lines.dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { self.reply(id, 400); return }
                    let key = line[..<colon].lowercased()
                    guard headers[key] == nil else { self.reply(id, 400); return }
                    headers[key] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                }
                guard fields.count == 3, headers["host"] == self.origin, !self.link.isEmpty,
                      self.expires > Date(), fields[1].hasPrefix(self.prefix),
                      headers["transfer-encoding"] == nil else { self.reply(id, 403); return }
                let path = String(fields[1].dropFirst(self.prefix.count).prefix { $0 != "?" })
                let post = fields[0] == "POST"
                guard fields[0] == "GET" || (post && headers["x-netscan"] == "1" && headers["origin"] == "http://" + self.origin),
                      let size = Int(headers["content-length"] ?? "0"), size >= 0,
                      size <= (post && path.hasPrefix("upload/") && self.uploads ? 16_777_216 : 16384)
                else { self.reply(id, 403); return }
                if data.count < split.upperBound + size && !done { self.read(id, buffer); return }
                guard data.count == split.upperBound + size else { self.reply(id, 400); return }
                self.route(id, path, post, Data(data.suffix(size)))
            }
        }
    }
    private func route(_ id: UUID, _ path: String, _ post: Bool, _ body: Data) {
        if post {
            if path == "clip" { clip = String(String(decoding: body, as: UTF8.self).prefix(4000)) }
            else if path == "chat" { append(String(decoding: body, as: UTF8.self), from: "Guest") }
            else if path.hasPrefix("upload/"), uploads, uploadCount < 100, received + body.count <= 67_108_864,
                    let name = String(path.dropFirst(7)).removingPercentEncoding, !name.hasPrefix("."), !body.isEmpty {
                do { try add(name, data: body, publish: false); received += body.count; uploadCount += 1 }
                catch { reply(id, 400); return }
            } else { reply(id, 403); return }
            reply(id, 200); return
        }
        switch path {
        case "": reply(id, 200, Data(SharePage.html.utf8), "text/html; charset=utf-8")
        case "state":
            let list: [[String:Any]] = files.filter { shared.contains($0.id) }.map {
                ["id":$0.id.uuidString, "name":$0.name, "bytes":$0.bytes]
            }
            let state: [String:Any] = ["files":list, "clip":clip, "chat":chat, "camera":frame != nil,
                                       "upload":uploads, "seconds":Int(expires.timeIntervalSinceNow)]
            reply(id, 200, (try? JSONSerialization.data(withJSONObject: state)) ?? Data(), "application/json")
        case "frame":
            if let frame { reply(id, 200, frame, "image/jpeg") } else { reply(id, 404) }
        default:
            guard let item = files.first(where: { shared.contains($0.id) && path == "file/" + $0.id.uuidString }),
                  let data = try? Data(contentsOf: item.url, options: .mappedIfSafe) else { reply(id, 404); return }
            reply(id, 200, data, "application/octet-stream", attachment: true)
        }
    }
    private func reply(_ id: UUID, _ code: Int, _ data: Data = Data(), _ type: String = "text/plain", attachment: Bool = false) {
        guard let c = clients[id] else { return }
        let disposition = attachment ? "Content-Disposition: attachment\r\n" : ""
        let head = "HTTP/1.1 \(code) \(code == 200 ? "OK" : "Error")\r\nContent-Type: \(type)\r\n\(disposition)Content-Length: \(data.count)\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'\r\n\r\n"
        c.send(content: Data(head.utf8) + data, completion: .contentProcessed { [weak self] _ in
            DispatchQueue.main.async { self?.clients.removeValue(forKey: id)?.cancel() }
        })
    }
}
