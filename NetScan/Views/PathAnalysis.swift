import SwiftUI
import Charts

struct PathReading {
    var time = Date()
    var local: Double?
    var v4: Double?
    var v6: Double?
    var alternate: Double?
    var lookup: Double?
    var status: Int?
    var webTime: Double?
    var resolver = ""
    var exitIP = ""
    var edge = ""
    var host = ""
    var profile = ""
    var finding: String {
        if let webTime, webTime > 1500, let v4, v4 < 80, let lookup, lookup < 150 {
            return "The destination was slow despite a quick DNS lookup and IPv4 baseline. Compare another site to check for server or redirect delays."
        }
        return AnalysisMath.finding(router: local, internet: v4, alternate: alternate, dns: lookup != nil, site: status)
    }
    static func sample(_ host: String, _ info: NetworkInterfaceInfo) async -> PathReading {
        var result = PathReading()
        result.profile = HealthMonitor.profile(info)
        result.host = host
        let checks = NetworkTroubleshooter.live
        async let target = checks.dns(host)
        async let identity = checks.dns("whoami.akamai.net")
        async let secondary = TCPReachability.probe(host: "8.8.8.8", port: 443, timeout: 3)
        if info.isLAN && !info.gatewayIP.isEmpty { result.local = await checks.router(info.gatewayIP) }
        let targetResult = await target
        result.lookup = targetResult?.milliseconds
        let identityResult = await identity
        result.resolver = identityResult?.addresses.sorted().joined(separator: ", ") ?? ""
        result.alternate = await secondary
        var four = [Double](), six = [Double]()
        for _ in 0..<3 {
            guard !Task.isCancelled else { return result }
            async let a = checks.internet()
            async let b = TCPReachability.probe(host: "2606:4700:4700::1111", port: 443, timeout: 3)
            if let ms = await a { four.append(ms) }
            if let ms = await b { six.append(ms) }
        }
        result.v4 = AnalysisMath.median(four)
        result.v6 = AnalysisMath.median(six)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 8
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        if let url = URL(string: "https://\(host)/") {
            var request = URLRequest(url: url)
            request.httpMethod = "HEAD"
            let start = ProcessInfo.processInfo.systemUptime
            if let (_, response) = try? await session.data(for: request) {
                result.status = (response as? HTTPURLResponse)?.statusCode
                result.webTime = (ProcessInfo.processInfo.systemUptime-start)*1000
            }
        }
        if let url = URL(string: "https://www.cloudflare.com/cdn-cgi/trace"),
           let (data, response) = try? await session.data(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200 {
            for line in String(decoding: data.prefix(4096), as: UTF8.self).split(separator: "\n") {
                if line.hasPrefix("ip=") { result.exitIP = String(line.dropFirst(3)) }
                if line.hasPrefix("colo=") { result.edge = String(line.dropFirst(5)) }
            }
        }
        return result
    }
}

@MainActor struct PathAnalysis: View {
    let planFirst: Bool

    init(planFirst: Bool = false) { self.planFirst = planFirst }

    @EnvironmentObject var monitor: HealthMonitor
    @ObservedObject var network = NetworkInterfaceService.shared
    @Environment(\.scenePhase) var phase
    @State private var host = "www.apple.com"
    @State private var reading: PathReading?
    @State private var baseline: PathReading?
    @State private var task: Task<Void,Never>?
    @State private var note = ""
    @AppStorage("planDown") private var down = 800.0
    @AppStorage("planUp") private var up = 40.0
    @State private var confirm = false
    private var tests: [HealthSample] {
        let key = HealthMonitor.profile(network.currentInterface)
        return monitor.rows.filter { $0.profile == key && ($0.down != nil || $0.up != nil) }
    }

    var body: some View {
        List {
            if planFirst {
                plan
            } else {
                diagnostics
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(planFirst ? "NBN speed" : "Network analysis").navigationBarTitleDisplayMode(.inline)
        .onDisappear { cancel() }
        .onChange(of: phase) { if $0 == .background { cancel() } }
        .onChange(of: HealthMonitor.profile(network.currentInterface)) { _ in cancel(); reading = nil }
        .confirmationDialog("Uses up to 52 MB on Wi-Fi. Pause other transfers for a baseline.", isPresented: $confirm, titleVisibility: .visible) {
            Button("Start test") { monitor.run(speed: true) }
        }
    }

    @ViewBuilder private var diagnostics: some View {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Connection check", systemImage: "waveform.path.ecg").font(.headline)
                    Text("Compare your gateway and a website, then review IPv4, IPv6, DNS and VPN results.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.padding(.vertical, 5)
                TextField("Destination hostname", text: $host).accessibilityLabel("Destination hostname").keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().disabled(task != nil).onChange(of: host) { _ in reading = nil }
                if task == nil {
                    Button { run() } label: {
                        Text("Find bottlenecks").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 34)
                    }.buttonStyle(.borderedProminent).disabled(monitor.busy || host.isEmpty)
                    if monitor.busy { Text("Wait for the current health check to finish.").font(.caption) }
                } else {
                    ProgressView("Comparing paths…")
                    Button("Cancel", role: .cancel) { cancel() }
                }
                if !note.isEmpty { Text(note).foregroundColor(.secondary) }
            } footer: {
                Text("Checks the router, Cloudflare, Google, Akamai DNS and your HTTPS destination. No credentials sent. TCP timing includes explicit refusals.")
            }
            if let r = reading {
                Section("Bottleneck assessment") {
                    Text(r.finding)
                    LabeledContent("Checked", value: r.time.formatted())
                    LabeledContent("Gateway", value: metric(r.local))
                    LabeledContent("Google TCP", value: metric(r.alternate))
                    LabeledContent("DNS lookup", value: metric(r.lookup))
                    LabeledContent(r.host, value: r.status.map { "HTTP \($0)" } ?? "No response")
                    LabeledContent("HTTPS incl. redirects", value: metric(r.webTime))
                }
                Section("IPv4 vs IPv6 · Cloudflare TCP") {
                    LabeledContent("IPv4", value: metric(r.v4))
                    LabeledContent("IPv6", value: metric(r.v6))
                    Text("Median of replies in three paired attempts. A dash means no measurement, not proof a protocol is disabled.").font(.caption)
                }
                privacy(r)
            }
            Section("Explore") {
                NavigationLink { MeshWalk() } label: { Label("Mesh walk test", systemImage: "figure.walk") }
                NavigationLink { RoomMap() } label: { Label("Room performance map", systemImage: "map") }
                NavigationLink { RouterAnalysis() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Router data & configuration", systemImage: "wifi.router")
                        Text("Import a report for device traffic, channel activity and routes.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            plan
    }
    private func privacy(_ r: PathReading) -> some View {
        Section("DNS privacy & VPN comparison") {
            LabeledContent("Resolver egress", value: r.resolver.isEmpty ? "Unavailable" : r.resolver)
            LabeledContent("Public exit", value: r.exitIP.isEmpty ? "Unavailable" : r.exitIP)
            LabeledContent("Cloudflare edge", value: r.edge.isEmpty ? "Unavailable" : r.edge)
            Text("Akamai observes a resolver’s outbound address. This cannot prove DNS encryption, identify every resolver or detect all leaks.").font(.caption)
            Button("Use as VPN-off baseline") { baseline = r }
            if let old = baseline {
                Text("Baseline: \(old.time.formatted()) · \(old.exitIP) · \(old.resolver)").font(.caption)
                Text("Enable your VPN and run Find bottlenecks again.")
                if old.time != r.time {
                    LabeledContent("Exit IP", value: compare(old.exitIP,r.exitIP))
                    LabeledContent("Resolver", value: compare(old.resolver,r.resolver))
                    Text("Changes can also come from network switching or resolver rotation. Unchanged results do not prove a leak.").font(.caption)
                }
                Button("Clear baseline") { baseline = nil }
            }
        }
    }
    private func compare(_ a: String, _ b: String) -> String {
        a.isEmpty || b.isEmpty ? "Unknown" : (a == b ? "Unchanged" : "Changed")
    }
    private var plan: some View {
        Section("NBN plan & congestion") {
            Text("Enter the speeds on your plan to compare them with this connection.").font(.subheadline).foregroundStyle(.secondary)
            planField("Download Mbps", $down)
            planField("Upload Mbps", $up)
            Button("Test against plan") { confirm = true }
                .disabled(monitor.busy || monitor.watching || task != nil || !network.currentInterface.isLAN || down <= 0 || up <= 0)
            if !network.currentInterface.isLAN { Text("Connect to Wi-Fi or Ethernet to test your plan.").font(.caption) }
            if monitor.busy { ProgressView() }
            if monitor.watching { Text("Stop monitoring in Health before the speed test.") }
            if !monitor.message.isEmpty { Text(monitor.message) }
            if let test = tests.last {
                Text(test.date.formatted()).font(.caption)
                LabeledContent("Download", value: planResult(test.down, down))
                LabeledContent("Upload", value: planResult(test.up, up))
                LabeledContent("Idle TCP", value: metric(test.latency))
                LabeledContent("Download latency", value: metric(test.loaded))
                LabeledContent("Upload latency", value: metric(test.uploadLoaded))
                if let idle = test.latency, let peak = [test.loaded,test.uploadLoaded].compactMap({ $0 }).max() {
                    LabeledContent("Largest increase", value: metric(max(0, peak-idle)))
                    Text(peak-idle > 50 ? "Possible queueing under load. Repeat with other devices idle and compare on Ethernet." : "No large increase observed in the available samples.")
                }
                Text("End-to-end throughput includes Wi-Fi and test-server limits. Earlier v4 download probes may have missed the transfer.").font(.caption)
                if tests.count > 1 {
                    Chart(tests.suffix(30)) { row in
                        if let value = row.down {
                            PointMark(x: .value("Time",row.date), y: .value("Download Mbps",value))
                        }
                    }.frame(height: 115)
                    Text("Download Mbps · up to 30 recent tests").font(.caption)
                }
            } else { Text("No speed tests on this profile.") }
        }
    }
    private func planField(_ title: String, _ value: Binding<Double>) -> some View {
        LabeledContent(title) {
            TextField(title, value: value, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        }
    }
    private func planResult(_ value: Double?, _ plan: Double) -> String {
        metric(value,"Mbps") + " · " + metric(AnalysisMath.planPercent(value,plan),"%")
    }
    private func cancel() { task?.cancel(); task = nil }
    private func run() {
        let name = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.contains("."), name.count <= 253, !DNSLookupService.isIPAddress(name),
              name.range(of: #"^[a-z0-9][a-z0-9.-]*[a-z0-9]$"#, options: .regularExpression) != nil else {
            note = "Enter a hostname without a path."; return
        }
        note = ""; reading = nil
        let info = network.currentInterface
        task = Task {
            let result = await PathReading.sample(name, info)
            guard !Task.isCancelled else { return }
            task = nil
            if result.profile == HealthMonitor.profile(network.currentInterface) { reading = result }
            else { note = "Network changed. Try again." }
        }
    }
}
