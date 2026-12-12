import Foundation

enum AnalysisMath {
    static func median(_ readings: [Double]) -> Double? {
        let values = readings.filter { $0.isFinite && $0 >= 0 }.sorted()
        guard !values.isEmpty else { return nil }
        return (values[values.count / 2] + values[(values.count - 1) / 2]) / 2
    }

    static func planPercent(_ measured: Double?, _ plan: Double) -> Double? {
        guard let measured, plan.isFinite, plan > 0, measured.isFinite, measured >= 0 else { return nil }
        return measured * 100 / plan
    }

    static func finding(router: Double?, internet: Double?, alternate: Double?, dns: Bool, site: Int?) -> String {
        if let router, router > 40, min(internet ?? .infinity, alternate ?? .infinity) > 70 {
            return "The local path is slow too. Repeat beside the router, then compare with Ethernet to separate Wi-Fi from router load."
        }
        if internet == nil && alternate == nil {
            return router != nil ? "The router answered but both public TCP checks missed. Check the WAN link and filtering before contacting your ISP." :
                "No reliable TCP baseline. Confirm the local connection first. Routers can ignore checks."
        }
        if !dns { return "Public TCP responded but the site name did not resolve. Verify the spelling and resolver." }
        if site == nil { return "DNS and public TCP worked. Compare another site to isolate a destination, TLS or filtering issue." }
        if let site, site >= 500 { return "The destination returned a server error. Try another site before changing the network." }
        if let internet, let alternate, min(internet,alternate) > 100 {
            return "Both public responses were slow. Repeat off peak and compare over Ethernet."
        }
        return "No clear bottleneck in this sample. Compare loaded latency and repeat in the affected room."
    }
}

struct GatewayReport: Decodable {
    struct Client: Decodable {
        let name: String
        let downloadBytes: UInt64
        let uploadBytes: UInt64
        let services: [String]
        func rate(_ seconds: Double, upload: Bool) -> Double {
            Double(upload ? uploadBytes : downloadBytes) * 8 / seconds / 1_000_000
        }
    }
    struct Radio: Decodable {
        let name: String
        let band: String
        let channel: Int
        let busyPercent: Double
    }
    let network: String
    let recordedAt: Date
    let intervalSeconds: Double
    let clients: [Client]
    let radios: [Radio]
    let route: [String]
    let settings: [String:Bool]

    enum Problem: LocalizedError {
        case invalid
        var errorDescription: String? { "Invalid report. Check the interval, radio readings, names and record limits." }
    }
    static func parse(_ data: Data) throws -> GatewayReport {
        guard data.count <= 2_000_000 else { throw Problem.invalid }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let report = try decoder.decode(Self.self, from: data)
        guard !report.network.isEmpty, report.intervalSeconds >= 1, report.intervalSeconds <= 31_536_000,
              report.clients.count <= 1024, report.radios.count <= 100, report.route.count <= 64,
              report.clients.allSatisfy({ !$0.name.isEmpty && $0.services.count <= 128 }),
              Set(report.clients.map(\.name)).count == report.clients.count,
              report.radios.allSatisfy({ (0...100).contains($0.busyPercent) && (1...233).contains($0.channel) }) else { throw Problem.invalid }
        return report
    }
    func ranked(upload: Bool) -> [Client] {
        clients.sorted { a,b in
            upload ? a.uploadBytes > b.uploadBytes : a.downloadBytes > b.downloadBytes
        }
    }
    var recommendations: [String] {
        var notes: [String] = []
        if settings["wps"] == true { notes.append("Disable WPS if you do not need push-button pairing.") }
        if settings["wanAdmin"] == true { notes.append("Review internet-facing router administration.") }
        if settings["automaticUpdates"] == false { notes.append("Schedule firmware checks or enable automatic updates.") }
        if settings["guestIsolation"] == false { notes.append("Consider isolating guest devices from your home LAN.") }
        if settings["encryptionEnabled"] == false { notes.append("Enable Wi-Fi encryption before using this network.") }
        return notes
    }
}
