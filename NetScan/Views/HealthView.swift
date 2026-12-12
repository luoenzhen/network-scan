import SwiftUI
import Charts

func metric(_ number: Double?, _ unit: String = "ms") -> String {
    guard let number else { return "—" }
    return String(format: "%.1f", number) + " " + unit
}

struct HealthCard: View {
    let sample: HealthSample?
    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().stroke(.secondary.opacity(0.15), lineWidth: 7)
                Circle().trim(from: 0, to: CGFloat(sample?.score ?? 0)/100)
                    .stroke((sample?.score ?? 0) >= 80 ? Color.teal : Color.orange, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(sample.map { String($0.score) } ?? "—").font(.title2.bold())
            }.frame(width: 68, height: 68)
            VStack(alignment: .leading, spacing: 5) {
                Text("Connection health").font(.headline)
                Text(sample?.advice ?? "Run a check to start your history.").font(.subheadline)
                if let sample { Text(sample.date, style: .relative).font(.caption).foregroundColor(.secondary) }
            }
            Spacer()
        }.padding(.vertical, 6)
    }
}

@MainActor struct HealthView: View {
    @EnvironmentObject var monitor: HealthMonitor
    @ObservedObject var devices: DeviceListViewModel
    @ObservedObject var network = NetworkInterfaceService.shared
    @State private var days = 1
    @State private var selected = ""
    @State private var showSpeed = false
    @AppStorage("scanRetention") private var retention = 20
    private var current: String { HealthMonitor.profile(network.currentInterface) }
    private var profiles: [String] { Set(monitor.rows.map(\.profile) + [current]).sorted() }
    private var recent: [HealthSample] { monitor.rows.filter { $0.date >= Date().addingTimeInterval(-Double(days)*86400) } }
    private var summary: HealthSummary { HealthSummary(rows: recent.filter { $0.profile == (selected.isEmpty ? current : selected) }) }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { PathAnalysis() } label: {
                        Label("Network analysis", systemImage: "waveform.path.ecg")
                    }
                    HealthCard(sample: monitor.rows.last { $0.profile == current })
                    if monitor.busy { ProgressView("Measuring…") }
                    Button("Check now") { monitor.run() }.disabled(monitor.busy)
                    Button(monitor.watching ? "Stop monitoring" : "Monitor every 30 seconds") { monitor.toggle() }
                    Button("Test download & upload") { showSpeed = true }
                        .disabled(monitor.busy || monitor.watching || !network.currentInterface.isLAN)
                    if !monitor.message.isEmpty { Text(monitor.message).foregroundColor(.orange) }
                } footer: {
                    Text("Foreground only. Checks use Apple DNS lookup and Cloudflare TCP. Score: unanswered = 0; otherwise subtract 40 for DNS failure and 10/20/35 above 50/100/200 ms. Stop monitoring to run a Wi-Fi speed test.")
                }
                Section("History") {
                    Picker("Network", selection: $selected) {
                        Text("Current").tag("")
                        ForEach(profiles, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Period", selection: $days) {
                        Text("24 hours").tag(1)
                        Text("7 days").tag(7)
                        Text("30 days").tag(30)
                    }.pickerStyle(.segmented)
                    HealthHistory(summary: summary)
                }
                Section("Compare networks · last \(days) days") {
                    ForEach(profiles, id: \.self) { key in
                        let group = HealthSummary(rows: recent.filter { $0.profile == key })
                        if !group.rows.isEmpty {
                            LabeledContent(key, value: "\(metric(group.availability, "%")) · \(group.rows.count) checks")
                        }
                    }
                }
                Section("Home network") {
                    NavigationLink("Device map & alerts") { DeviceMap(devices: devices) }
                    NavigationLink("Room performance map") { RoomMap() }
                    NavigationLink("Smart home & IPv6") { CloudCheck() }
                    NavigationLink("Raspberry Pi history") { PiHistory() }
                    Picker("Saved device scans", selection: $retention) {
                        ForEach([20, 50, 100, 200], id: \.self) { Text("\($0)").tag($0) }
                    }
                }
                Section("Learn") {
                    NavigationLink("Sample packet inspector") { PacketLesson() }
                }
            }.navigationTitle("Health")
                .confirmationDialog("Uses up to 52 MB of test payload on Wi-Fi via speed.cloudflare.com.", isPresented: $showSpeed, titleVisibility: .visible) {
                    Button("Start speed test") { monitor.run(speed: true) }
                }
        }
    }
}

private struct PacketLesson: View {
    @StateObject var stream = PacketStreamViewModel()
    var body: some View { PacketInspectorView(viewModel: stream) }
}

struct HealthHistory: View {
    let summary: HealthSummary
    private var usage: [HealthSample] {
        zip(summary.rows, summary.rows.dropFirst()).compactMap { a,b in
            guard b.date.timeIntervalSince(a.date) <= 90, let x = a.received, let y = b.received,
                  let u = a.sent, let v = b.sent, y >= x, v >= u else { return nil }
            var row = b
            row.received = y-x
            row.sent = v-u
            return row
        }
    }
    var body: some View {
        if summary.rows.isEmpty { Text("No checks in this period.").foregroundColor(.secondary) }
        else {
            LabeledContent("Answered · \(summary.rows.count) checks", value: metric(summary.availability, "%"))
            LabeledContent("TCP jitter", value: metric(summary.jitter))
            if let last = summary.rows.last {
                LabeledContent("Latest router response", value: last.router.map { $0 ? "Yes" : "No" } ?? "Not checked")
                LabeledContent("Latest DNS lookup", value: last.dns ? "Answered" : "Failed")
            }
            Text("Response time · ms").font(.caption)
            Chart(summary.rows) { item in
                if let ms = item.latency {
                    PointMark(x: .value("Time", item.date), y: .value("ms", ms)).foregroundStyle(.teal)
                } else {
                    RuleMark(x: .value("Miss", item.date)).foregroundStyle(.orange.opacity(0.5))
                }
            }.frame(height: 155)
            if let test = summary.rows.last(where: { $0.down != nil || $0.up != nil }) {
                LabeledContent("Latest download", value: metric(test.down, "Mbps"))
                LabeledContent("Upload", value: metric(test.up, "Mbps"))
                LabeledContent("During download attempt", value: metric(test.loaded))
                Text(test.date.formatted()).font(.caption)
            }
            if !usage.isEmpty {
                Text("Observed traffic · MB per interval").font(.caption)
                Chart(usage) { row in
                    BarMark(x: .value("Time", row.date), y: .value("MB", Double(row.received ?? 0)/1e6))
                        .foregroundStyle(by: .value("Direction", "In"))
                    BarMark(x: .value("Time", row.date), y: .value("MB", Double(row.sent ?? 0)/1e6))
                        .foregroundStyle(by: .value("Direction", "Out"))
                }.frame(height: 130)
            }
            DisclosureGroup("Unanswered periods · \(summary.incidents.count)") {
                ForEach(summary.incidents, id: \.start) { event in
                    Text(event.start.formatted() + " → " + (event.end?.formatted() ?? "unknown recovery"))
                }
            }
            ShareLink(item: summary.report) { Label("Share ISP report", systemImage: "square.and.arrow.up") }
            Text("Orange marks unanswered checks. Percentages count samples, not uptime. Traffic uses adjacent iPhone counters up to 90 seconds apart. Latest 12,000 checks or 30 days, whichever is shorter.").font(.caption)
        }
    }
}
