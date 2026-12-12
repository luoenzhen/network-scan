import SwiftUI
import WidgetKit
import UserNotifications

enum SpeedCheck {
    static func measure(upload: Bool, bytes: Int) async -> Double? {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 20
        config.allowsCellularAccess = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let path = upload ? "__up" : "__down?bytes=\(bytes)"
        var request = URLRequest(url: URL(string: "https://speed.cloudflare.com/\(path)")!)
        request.httpMethod = upload ? "POST" : "GET"
        if upload { request.httpBody = Data(count: bytes) }
        let start = ProcessInfo.processInfo.systemUptime
        guard let (data,response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              upload || data.count == bytes else { return nil }
        return NetworkTroubleshooter.megabitsPerSecond(bytes: bytes, seconds: ProcessInfo.processInfo.systemUptime - start)
    }

    private enum Event {
        case transfer(Double?, TimeInterval)
        case probe(Double?, TimeInterval)
    }
    static func adaptive(upload: Bool) async -> (Double?, Double?) {
        guard let pilot = await measure(upload: upload, bytes: 1_000_000), !Task.isCancelled else { return (nil,nil) }
        let size = Int(min(upload ? 10.0 : 40.0, max(1, pilot / 4)))
        return await withTaskGroup(of: Event.self) { group in
            group.addTask {
                let rate = await measure(upload: upload, bytes: size * 1_000_000)
                return .transfer(rate, ProcessInfo.processInfo.systemUptime)
            }
            for delay in [40, 200, 500, 1000, 1600] {
                group.addTask {
                    do { try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000) }
                    catch { return .probe(nil, 0) }
                    let ms = await NetworkTroubleshooter.live.internet()
                    return .probe(ms, ProcessInfo.processInfo.systemUptime)
                }
            }
            var rate: Double?
            var end = 0.0
            var samples = [(Double, TimeInterval)]()
            for await event in group {
                switch event {
                case let .transfer(value, time):
                    rate = value; end = time; group.cancelAll()
                case let .probe(value, time):
                    if let value { samples.append((value, time)) }
                }
            }
            return (rate, rate == nil ? nil : AnalysisMath.median(samples.filter { $0.1 <= end }.map { $0.0 }))
        }
    }
}

@MainActor final class HealthMonitor: ObservableObject {
    @Published private(set) var rows: [HealthSample] = []
    @Published private(set) var watching = false
    @Published private(set) var busy = false
    @Published var message = ""
    @Published var watched = Set(UserDefaults.standard.stringArray(forKey: "watchInventory") ?? [])
    private var task: Task<Void,Never>?
    private var generation = UUID()
    private let writer = DispatchQueue(label: "NetScan.health.storage")
    private let file = URL.documentsDirectory.appendingPathComponent("health-v3.json")
    private var missing: [String:Int] = [:]
    private var lastScan: UUID?
    private var active = true
    private var sessionProfile: String?

    init() {
        if let data = try? Data(contentsOf: file) {
            do { rows = try JSONDecoder().decode([HealthSample].self, from: data) }
            catch { message = "Unable to read saved health history." }
        }
    }
    nonisolated static func profile(_ i: NetworkInterfaceInfo) -> String {
        i.isLAN ? DeviceInventory.networkScope(i) : (i.isConnected ? "Cellular" : "Offline")
    }
    func phase(_ isActive: Bool) {
        active = isActive
        if !active { cancel() }
        else if watching { run() }
    }
    private func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        busy = false
    }
    func toggle() {
        watching.toggle()
        sessionProfile = watching ? Self.profile(NetworkInterfaceService.shared.currentInterface) : nil
        cancel()
        if watching { run() }
    }
    func run(speed: Bool = false) {
        guard active, !busy else { return }
        cancel()
        let token = generation
        task = Task {
            repeat {
                busy = true
                await sample(speed: speed)
                guard generation == token else { return }
                busy = false
                if !watching || speed { return }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            } while watching && !Task.isCancelled && active
        }
    }
    private func sample(speed: Bool) async {
        let info = NetworkInterfaceService.shared.currentInterface
        let observed = Self.profile(info)
        if watching && info.isConnected { sessionProfile = observed }
        // Retain a lost connection in its original session until a new path appears.
        let key = watching && !info.isConnected ? (sessionProfile ?? observed) : observed
        let checks = NetworkTroubleshooter.live
        async let net = checks.internet()
        async let dns = checks.dns("www.apple.com")
        var gateway: Bool?
        if info.isLAN && !info.gatewayIP.isEmpty { gateway = await checks.router(info.gatewayIP) != nil }
        let (latency, resolved) = await (net, dns)
        var row = HealthSample(profile: key, latency: latency, dns: resolved != nil, router: gateway)
        guard !Task.isCancelled else { return }
        if speed && info.isLAN {
            (row.down, row.loaded) = await SpeedCheck.adaptive(upload: false)
            if !Task.isCancelled { (row.up, row.uploadLoaded) = await SpeedCheck.adaptive(upload: true) }
        }
        guard !Task.isCancelled else { return }
        guard observed == Self.profile(NetworkInterfaceService.shared.currentInterface) else {
            message = "Network changed during the check. Try again."
            return
        }
        message = speed && (row.down == nil || row.up == nil) ? "Speed test incomplete. Use Wi-Fi and retry." : ""
        let counters = info.isConnected ? TrafficMonitorService.interfaceBytes(name: info.interfaceName) : nil
        row.received = counters?.received
        row.sent = counters?.sent
        rows.append(row)
        let cutoff = Date().addingTimeInterval(-30*86400)
        rows = Array(rows.suffix(12000).filter { $0.date >= cutoff })
        let snapshot = rows
        writer.async { [file] in
            do { try JSONEncoder().encode(snapshot).write(to: file, options: .atomic) }
            catch { DispatchQueue.main.async { self.message = "Could not save history." } }
        }
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.netscan.app") != nil,
           let shared = UserDefaults(suiteName: "group.com.netscan.app") {
            shared.set(row.score, forKey: "score")
            shared.set(row.date, forKey: "checked")
            WidgetCenter.shared.reloadTimelines(ofKind: "NetScanHealth")
        }
    }
    func watch(_ id: String) {
        if watched.contains(id) { watched.remove(id); missing[id] = nil }
        else {
            watched.insert(id)
            NewDeviceNotifier.shared.requestAuthorization { allowed in
                if !allowed { self.message = "Enable notifications in Settings for alerts." }
            }
        }
        UserDefaults.standard.set(Array(watched), forKey: "watchInventory")
    }
    func observe(_ scan: ScanSnapshot?) {
        guard let scan, scan.id != lastScan else { return }
        lastScan = scan.id
        let prefix = scan.network + "#"
        let seen = Set(scan.devices.map { prefix + $0.id.uuidString })
        for id in watched where id.hasPrefix(prefix) {
            if seen.contains(id) { missing[id] = 0; continue }
            missing[id, default: 0] += 1
            if missing[id] == 2 {
                let note = UNMutableNotificationContent()
                note.title = "Device not seen twice"
                note.body = "Check your watched devices in NetScan. Sleeping devices may not respond."
                note.sound = .default
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: note, trigger: nil))
            }
        }
    }
}
