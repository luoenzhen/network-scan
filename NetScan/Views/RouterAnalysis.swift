import SwiftUI
import UniformTypeIdentifiers

struct RouterAnalysis: View {
    @State private var report: GatewayReport?
    @State private var importing = false
    @State private var upload = false
    @State private var error = ""
    @State private var example = false
    @ObservedObject private var network = NetworkInterfaceService.shared
    private var info: NetworkInterfaceInfo { network.currentInterface }
    private var exampleText: String {
        """
        {
          "network":"Example home",
          "recordedAt":"2026-12-01T08:30:00Z",
          "intervalSeconds":60,
          "clients":[
            {"name":"TV","downloadBytes":180000000,"uploadBytes":600000,"services":["DNS","Media server"]},
            {"name":"Laptop","downloadBytes":9000000,"uploadBytes":51000000,"services":["DNS","Backup"]}
          ],
          "radios":[{"name":"Hall","band":"5 GHz","channel":36,"busyPercent":79}],
          "route":["Brisbane","Sydney","Singapore"],
          "settings":{"wps":true,"wanAdmin":false,"automaticUpdates":true,"guestIsolation":false,"encryptionEnabled":true}
        }
        """
    }
    var body: some View {
        List {
            Section("Current iPhone configuration") {
                LabeledContent("Interface", value: info.interfaceType)
                LabeledContent("Address", value: info.ipAddress.isEmpty ? "Unavailable" : info.ipAddress)
                LabeledContent("Gateway", value: info.gatewayIP.isEmpty ? "Unavailable" : info.gatewayIP)
                if info.isLAN && info.ipAddress.hasPrefix("169.254.") {
                    Text("Link-local address. Check DHCP and reconnect to Wi-Fi.")
                }
                if info.isLAN && info.gatewayIP.isEmpty { Text("No IPv4 gateway reported. Check the router assignment before assuming a WAN fault.") }
                if info.isLAN && info.cidrPrefix >= 31 { Text("Unusually small home subnet. Verify the subnet mask.") }
            }
            Section {
                Button("Import router JSON") { importing = true }
                Button("Explore example report") { load(Data(exampleText.utf8), demo: true) }
                ShareLink(item: exampleText) { Label("Share JSON template", systemImage: "doc") }
                if !error.isEmpty { Text(error).foregroundColor(.orange) }
                if let r = report {
                    Text(example ? "EXAMPLE · fictional data" : "Imported snapshot · \(r.network)").bold()
                    Text(r.recordedAt.formatted() + " · \(Int(r.intervalSeconds)) s interval")
                    Button("Clear report") { report = nil; error = "" }
                }
            } header: { Text("Gateway evidence") } footer: {
                Text("Import a normalized report, not a router configuration backup. The report stays in memory and may describe a different network. Missing sections are not measured.")
            }
            if let r = report {
                bandwidth(r)
                dependencies(r)
                radio(r)
                route(r)
                audit(r)
            }
        }.navigationTitle(example && report != nil ? "Example report" : "Router analysis")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 2_000_000 else { throw GatewayReport.Problem.invalid }
                load(try Data(contentsOf: url), demo: false)
            } catch { self.error = error.localizedDescription; report = nil }
        }
    }
    private func load(_ data: Data, demo: Bool) {
        do { report = try GatewayReport.parse(data); example = demo; error = "" }
        catch { report = nil; self.error = "Check the report against the template. " + error.localizedDescription }
    }
    private func bandwidth(_ r: GatewayReport) -> some View {
        let clients = r.ranked(upload: upload)
        let maxRate = clients.first?.rate(r.intervalSeconds, upload: upload) ?? 0
        return Section("Average bandwidth by device") {
            Picker("Direction", selection: $upload) {
                Text("Download").tag(false)
                Text("Upload").tag(true)
            }.pickerStyle(.segmented)
            if clients.isEmpty { Text("No client counters supplied.") }
            ForEach(clients, id: \.name) { item in
                let rate = item.rate(r.intervalSeconds, upload: upload)
                VStack {
                    LabeledContent(item.name, value: metric(rate,"Mbps"))
                    ProgressView(value: rate, total: max(0.001,maxRate)).tint(.teal)
                }
            }
            Text("Interval averages, scaled to the busiest client. Use byte differences, not cumulative totals.").font(.caption)
        }
    }
    private func dependencies(_ r: GatewayReport) -> some View {
        let names = Set(r.clients.flatMap(\.services)).sorted()
        return Section("Service dependencies") {
            if names.isEmpty { Text("No service relationships supplied.") }
            ForEach(names,id: \.self) { service in
                let clients = r.clients.filter { $0.services.contains(service) }
                DisclosureGroup("\(service) · \(clients.count) devices") {
                    ForEach(clients,id: \.name) { client in Label(client.name,systemImage:"arrow.turn.down.right") }
                }
            }
            Text("Reported usage only. A service being advertised does not mean a device depends on it.").font(.caption)
        }
    }
    private func radio(_ r: GatewayReport) -> some View {
        Section("Wi-Fi channel activity") {
            if r.radios.isEmpty { Text("No radio measurements supplied.") }
            ForEach(r.radios.indices,id: \.self) { i in
                let ap = r.radios[i]
                let peers = r.radios.filter { $0.channel == ap.channel && $0.band == ap.band }.count - 1
                VStack(alignment:.leading) {
                    LabeledContent(ap.name, value: "\(ap.band) · ch \(ap.channel)")
                    ProgressView(value: ap.busyPercent, total: 100).tint(ap.busyPercent >= 70 ? .orange : .teal)
                    Text("\(metric(ap.busyPercent,"%")) busy · \(peers) other reported radios on this channel")
                    if ap.busyPercent >= 70 { Text("High occupancy. Repeat at a quieter time before changing channels.") }
                }
            }
            Text("Busy airtime can come from your own traffic. These readings cannot identify the cause of interference.").font(.caption)
        }
    }
    private func route(_ r: GatewayReport) -> some View {
        Section("Reported regional path") {
            if r.route.isEmpty { Text("No route supplied. An exit IP alone cannot identify intermediate hops.") }
            ForEach(r.route.indices,id: \.self) { i in
                HStack {
                    Image(systemName: i == 0 ? "location.circle" : "arrow.down.circle").foregroundColor(.teal)
                    Text("\(i+1) · \(r.route[i])")
                }
            }
            Text("Regions in report order. Geography is approximate; no live traceroute is performed.").font(.caption)
        }
    }
    private func audit(_ r: GatewayReport) -> some View {
        Section("Configuration review") {
            ForEach(["wps","wanAdmin","automaticUpdates","guestIsolation","encryptionEnabled"], id: \.self) { key in
                LabeledContent(["wps":"WPS","wanAdmin":"WAN administration","automaticUpdates":"Automatic updates","guestIsolation":"Guest isolation","encryptionEnabled":"Wi-Fi encryption"][key] ?? key,
                               value: r.settings[key].map { $0 ? "On" : "Off" } ?? "Unknown")
            }
            ForEach(r.recommendations,id: \.self) { note in Label(note,systemImage:"exclamationmark.triangle") }
        }
    }
}
