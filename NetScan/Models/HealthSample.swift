import Foundation

struct HealthSample: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var profile: String
    var latency: Double?
    var dns: Bool
    var router: Bool?
    var down: Double?
    var up: Double?
    var loaded: Double?
    var uploadLoaded: Double?
    var received: UInt64?
    var sent: UInt64?

    var score: Int {
        guard let ms = latency else { return 0 }
        return max(0, 100 - (dns ? 0 : 40) - (ms > 200 ? 35 : ms > 100 ? 20 : ms > 50 ? 10 : 0))
    }
    var advice: String {
        if latency == nil {
            return router == true ? "Router responded. Check the upstream link or the test endpoint." :
                "No internet probe response. Check your connection and retry."
        }
        if !dns { return "Internet probe answered but DNS failed. Check your resolver." }
        if score < 100 { return "High response time. Compare closer to the router or off peak." }
        return "Internet and DNS responded promptly."
    }
}

struct HealthSummary {
    let rows: [HealthSample] // ascending, one profile
    var failures: Int { rows.filter { $0.latency == nil }.count }
    var availability: Double { rows.isEmpty ? 0 : 100 * Double(rows.count - failures) / Double(rows.count) }
    var jitter: Double? {
        let differences = zip(rows, rows.dropFirst()).compactMap { a, b -> Double? in
            guard let x = a.latency, let y = b.latency, b.date.timeIntervalSince(a.date) <= 90 else { return nil }
            return abs(y - x)
        }
        return differences.isEmpty ? nil : differences.reduce(0,+) / Double(differences.count)
    }
    struct Incident { let start: Date; let end: Date? }
    var incidents: [Incident] {
        var result: [Incident] = []
        var start: Date?
        var last: Date?
        for row in rows {
            if let previous = last, row.date.timeIntervalSince(previous) > 90, let first = start {
                result.append(Incident(start: first, end: nil))
                start = nil
            }
            if row.latency == nil { start = start ?? row.date }
            else if let first = start { result.append(Incident(start: first, end: row.date)); start = nil }
            last = row.date
        }
        if let first = start { result.append(Incident(start: first, end: nil)) }
        return result
    }
    var report: String {
        let iso = ISO8601DateFormatter()
        var lines = ["NetScan · connection observations (UTC)", "TCP to 1.1.1.1:443; DNS: www.apple.com. Failed probes alone do not prove an ISP outage.",
                     "Checks: \(rows.count); unanswered: \(failures). Gaps over 90s excluded from recovery estimates."]
        for event in incidents {
            lines.append("Unanswered \(iso.string(from: event.start)) → \(event.end.map { iso.string(from: $0) } ?? "recovery unknown")")
        }
        lines.append("UTC,TCP ms,DNS,router,download Mbps,upload Mbps,download loaded ms,upload loaded ms")
        for row in rows {
            func value(_ n: Double?) -> String { n.map { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "" }
            lines.append([iso.string(from: row.date),value(row.latency),String(row.dns),row.router.map { String($0) } ?? "",value(row.down),value(row.up),value(row.loaded),value(row.uploadLoaded)].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }
}
