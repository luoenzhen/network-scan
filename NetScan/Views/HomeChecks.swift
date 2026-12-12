import SwiftUI
import PhotosUI

struct DeviceMap: View {
    @ObservedObject var devices: DeviceListViewModel
    @EnvironmentObject var monitor: HealthMonitor
    @State private var byRoom = true
    private var groups: [String:[NetworkDevice]] {
        Dictionary(grouping: devices.devices.filter { !$0.isGateway }) {
            byRoom ? ($0.annotation.location.isEmpty ? "Unassigned" : $0.annotation.location) : $0.deviceType.rawValue
        }
    }
    var body: some View {
        List {
            Label(devices.devices.first(where: { $0.isGateway })?.displayName ?? "Local network", systemImage: "wifi.router")
                .font(.headline)
            Picker("Group by", selection: $byRoom) {
                Text("Room").tag(true)
                Text("Category").tag(false)
            }.pickerStyle(.segmented)
            if groups.isEmpty { Text("Run a scan in Devices to populate this map.") }
            ForEach(groups.keys.sorted(), id: \.self) { group in
                DisclosureGroup(group) {
                    ForEach(groups[group] ?? []) { device in
                        HStack {
                            Label(device.displayName, systemImage: device.deviceType.iconName)
                            Spacer()
                            if let id = device.inventoryID, !device.isLocalDevice {
                                let key = devices.networkScope + "#" + id.uuidString
                                Button { monitor.watch(key) } label: {
                                    Image(systemName: monitor.watched.contains(key) ? "bell.fill" : "bell")
                                }.buttonStyle(.borderless).accessibilityLabel("Toggle absence alert for \(device.displayName)")
                            }
                        }
                    }
                }
            }
            Section("Alert subscriptions") {
                ForEach(monitor.watched.sorted(), id: \.self) { key in
                    let item = devices.history.lazy.flatMap { scan in
                        scan.devices.filter { scan.network + "#" + $0.id.uuidString == key }
                    }.first
                    Button("Remove · " + (item?.name ?? String(key.suffix(8)))) { monitor.watch(key) }
                }
                Text("Logical groups, not physical links. Enable Watch in Devices for repeated foreground scans. Alerts follow two missed scans on the same profile. Sleeping devices and changed addresses can cause false alerts.").font(.caption)
            }
        }.navigationTitle("Device map")
    }
}

private struct RoomPoint: Identifiable, Codable {
    var id = UUID()
    let x: Double
    let y: Double
    let ms: Double?
    let date: Date
    var color: Color {
        guard let ms else { return .red }
        return ms < 30 ? .green : ms < 70 ? .yellow : .orange
    }
}

struct RoomMap: View {
    @State private var selection: PhotosPickerItem?
    @State private var plan: UIImage?
    @State private var points: [RoomPoint] = []
    @State private var busy = false
    @State private var note = ""
    @State private var job: Task<Void,Never>?
    private let file = URL.documentsDirectory.appendingPathComponent("survey.json")
    private struct Survey: Codable { var image: Data; var points: [RoomPoint] }
    private func save() {
        guard let image = plan?.jpegData(compressionQuality: 0.82) else { return }
        do { try JSONEncoder().encode(Survey(image: image, points: points)).write(to: file, options: .atomic) }
        catch { note = "Unable to save the map." }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PhotosPicker(selection: $selection, matching: .images) {
                    Label(plan == nil ? "Choose floor plan" : "Replace plan and clear points", systemImage: "photo")
                }.disabled(busy)
                Text("Stand at each location and tap it on the plan. Each marker shows the median of three internet TCP checks, not signal strength.")
                if let plan {
                    Image(uiImage: plan).resizable().scaledToFit()
                        .overlay {
                            GeometryReader { geo in
                                ZStack {
                                    ForEach(points) { point in
                                        Text(point.ms.map { String(Int($0)) } ?? "×")
                                            .font(.caption.bold()).foregroundColor(.black).padding(7)
                                            .background(point.color, in: Circle())
                                            .position(x: geo.size.width * point.x, y: geo.size.height * point.y)
                                    }
                                }.frame(width: geo.size.width, height: geo.size.height)
                                .contentShape(Rectangle())
                                .onTapGesture(coordinateSpace: .local) { p in measure(p, geo.size) }
                            }
                        }
                    Text("Green <30 ms · Yellow 30–69 · Orange ≥70 · Red fewer than two replies").font(.caption)
                    Button("Undo last point") { points.removeLast(); save() }.disabled(points.isEmpty || busy)
                    Button("Delete map", role: .destructive) {
                        do { try FileManager.default.removeItem(at: file); self.plan = nil; points = []; selection = nil }
                        catch { note = "Unable to delete the saved map." }
                    }.disabled(busy)
                }
                if busy { ProgressView("Measuring…") }
                Text(note)
            }.padding()
        }.navigationTitle("Room map")
        .onAppear {
            if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Survey.self, from: data) {
                plan = UIImage(data: saved.image); points = saved.points
            }
        }
        .task(id: selection) {
            guard let selection else { return }
            guard let data = try? await selection.loadTransferable(type: Data.self),
                  let image = UIImage(data: data), !Task.isCancelled else { return }
            plan = image.preparingThumbnail(of: CGSize(width: 2000, height: 2000)) ?? image
            points = []; save()
        }
        .onDisappear { job?.cancel(); busy = false }
    }
    private func measure(_ p: CGPoint, _ size: CGSize) {
        guard !busy else { return }
        let info = NetworkInterfaceService.shared.currentInterface
        guard info.isLAN else { note = "Connect to your home network first."; return }
        busy = true; note = ""
        job = Task {
            var times = [Double]()
            for _ in 0..<3 {
                if let ms = await NetworkTroubleshooter.live.internet() { times.append(ms) }
                if Task.isCancelled { return }
            }
            busy = false
            guard HealthMonitor.profile(info) == HealthMonitor.profile(NetworkInterfaceService.shared.currentInterface) else {
                note = "Network changed. Repeat this point."; return
            }
            times.sort()
            let median = times.count < 2 ? nil : (times[1] + times[(times.count-1)/2])/2
            points.append(RoomPoint(x: p.x/size.width, y: p.y/size.height, ms: median, date: Date()))
            save()
        }
    }
}

struct CloudCheck: View {
    @State private var host = ""
    @State private var results: [String:String] = [:]
    @State private var busy = false
    @State private var job: Task<Void,Never>?
    var body: some View {
        Form {
            Section("Vendor cloud") {
                TextField("Service hostname", text: $host).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(busy).onChange(of: host) { _ in results = [:] }
                Button("Check current connection") { check() }.disabled(busy)
                if busy { ProgressView() }
                Text("Enter your vendor’s documented hostname. Run on Wi-Fi, then turn Wi-Fi off and repeat. An HTTPS response (even 403) confirms contact, not account or device status.").font(.caption)
            }
            ForEach(results.keys.sorted(), id: \.self) { key in
                Section(key) { Text(results[key] ?? "") }
            }
        }.navigationTitle("Smart home & IPv6").onDisappear { job?.cancel() }
    }
    private func check() {
        let name = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.contains("."), name.count <= 253, !DNSLookupService.isIPAddress(name),
              name.range(of: #"^[a-z0-9][a-z0-9.-]*[a-z0-9]$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://\(name)/") else { results = ["Hostname":"Enter a DNS name without a path."]; return }
        busy = true
        job = Task {
            defer { busy = false }
            let info = NetworkInterfaceService.shared.currentInterface
            let key = HealthMonitor.profile(info)
            let checks = NetworkTroubleshooter.live
            let gateway = info.isLAN && !info.gatewayIP.isEmpty ? await checks.router(info.gatewayIP) : nil
            let net = await checks.internet()
            let resolved = await checks.dns(name)
            let v6 = await TCPReachability.probe(host: "2606:4700:4700::1111", port: 443)
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.httpMethod = "HEAD"
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let response = try? await session.data(for: request)
            guard !Task.isCancelled else { return }
            guard key == HealthMonitor.profile(NetworkInterfaceService.shared.currentInterface) else {
                results["Retry"] = "Connection changed during check."; return
            }
            let code = (response?.1 as? HTTPURLResponse)?.statusCode
            let aaaa = resolved?.addresses.contains { $0.contains(":") } == true
            results[key] = ["Router: " + (info.isLAN ? metric(gateway) : "N/A"),
                            "Internet TCP: " + metric(net), "DNS: " + metric(resolved?.milliseconds),
                            "IPv6 address returned: " + (aaaa ? "yes" : "no"),
                            "Cloudflare IPv6 TCP: " + metric(v6),
                            "Vendor HTTPS: " + (code.map { "HTTP \($0)" } ?? "no response"),
                            resolved == nil ? "Check DNS or the hostname." : code == nil ? "Compare the other connection; HTTPS was unavailable." : "Service responded. Check app permissions and region."].joined(separator: "\n")
        }
    }
}
