import SwiftUI
import Charts
import SystemConfiguration
import SystemConfiguration.CaptiveNetwork

@MainActor struct MeshWalk: View {
    struct Point: Identifiable {
        let id = UUID()
        let date: Date
        let room: String
        let local: Double?
        let internet: Double?
        let transition: Bool
    }
    @Environment(\.scenePhase) private var phase
    @State private var points = [Point]()
    @State private var room = "Start"
    @State private var draft = ""
    @State private var job: Task<Void,Never>?
    @State private var status = ""
    @State private var knownAP = false
    private var rooms: [String] { Array(Set(points.map(\.room))).sorted() }

    var body: some View {
        List {
            Section("Walk through your home") {
                TextField("Room or waypoint", text: $draft)
                Button("Mark next room") {
                    room = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    draft = ""
                }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                LabeledContent("Current location", value: room)
                if job == nil {
                    Button("Start a new walk") { start() }
                } else { Button("Stop walk", role: .destructive) { stop() } }
                if !status.isEmpty { Text(status) }
                Text("Keep this screen open. Samples router and internet response times while you walk. Mark each room on entry. Up to 300 samples per walk.").font(.caption)
            }
            if !points.isEmpty {
                Section("TCP response · ms") {
                    Chart(points) { item in
                        if let ms = item.internet {
                            PointMark(x: .value("Time",item.date), y: .value("ms",ms)).foregroundStyle(.teal)
                        } else {
                            RuleMark(x: .value("Missed",item.date)).foregroundStyle(.red)
                        }
                        if item.transition { RuleMark(x: .value("AP change",item.date)).foregroundStyle(.orange) }
                    }.frame(height: 155)
                    Text("Red: missed internet response. Orange: observed access point change.").font(.caption)
                    Text(knownAP ? "Observed access point changes: \(points.filter { $0.transition }.count)" : "Access point identity unavailable. Gaps cannot prove roaming.")
                }
                ForEach(rooms,id: \.self) { name in
                    let group = points.filter { $0.room == name }
                    Section(name) {
                        LabeledContent("Gateway median", value: metric(AnalysisMath.median(group.compactMap(\.local))))
                        LabeledContent("Internet median", value: metric(AnalysisMath.median(group.compactMap(\.internet))))
                        LabeledContent("Missed internet checks", value: "\(group.filter { $0.internet == nil }.count) of \(group.count)")
                        LabeledContent("Peak response", value: metric(group.compactMap(\.internet).max()))
                    }
                }
            }
        }
        .navigationTitle("Mesh walk")
        .onDisappear { stop() }
        .onChange(of: phase) { if $0 != .active { stop() } }
    }
    private func stop() { job?.cancel(); job = nil }
    private func accessPoint(_ name: String) -> String? {
        guard let values = CNCopyCurrentNetworkInfo(name as CFString) as? [String:Any],
              let value = values[kCNNetworkInfoKeyBSSID as String] as? String,
              !["", "02:00:00:00:00:00", "00:00:00:00:00:00"].contains(value) else { return nil }
        return value
    }
    private func start() {
        let network = NetworkInterfaceService.shared
        let info = network.currentInterface
        guard info.isLAN, info.interfaceType == "Wi-Fi" else { status = "Join Wi-Fi first."; return }
        points = []; status = ""; knownAP = false
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { room = draft; draft = "" }
        job = Task {
            var previous: String?
            while points.count < 300 && !Task.isCancelled {
                let now = network.currentInterface
                guard now.isLAN, now.interfaceName == info.interfaceName, now.gatewayIP == info.gatewayIP,
                      now.ssid == info.ssid else { status = "Wi-Fi path changed. Walk stopped."; break }
                let ap = accessPoint(now.interfaceName)
                let changed = previous != nil && ap != nil && previous != ap
                if let ap { previous = ap; knownAP = true }
                let location = room
                let date = Date()
                async let internet = NetworkTroubleshooter.live.internet()
                let local = now.gatewayIP.isEmpty ? nil : await NetworkTroubleshooter.live.router(now.gatewayIP)
                let result = await internet
                if Task.isCancelled { return }
                points.append(Point(date: date, room: location, local: local, internet: result, transition: changed))
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if !Task.isCancelled { job = nil }
        }
    }
}
