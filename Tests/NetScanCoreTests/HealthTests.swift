import XCTest
@testable import NetScanCore

final class HealthTests: XCTestCase {
    private func row(_ time: Double, _ ms: Double?) -> HealthSample {
        HealthSample(date: Date(timeIntervalSince1970: time), profile: "PRIVATE", latency: ms, dns: true, router: nil)
    }
    func testCoverageGapsAreNotDowntime() {
        let summary = HealthSummary(rows: [row(0, nil), row(30, nil), row(60, 20), row(90, nil), row(3600, 120)])
        XCTAssertEqual(summary.incidents.count, 2)
        XCTAssertEqual(summary.incidents.first?.end, Date(timeIntervalSince1970: 60))
        XCTAssertNil(summary.incidents.last?.end)
        XCTAssertEqual(summary.availability, 40)
        XCTAssertNil(summary.jitter)
        XCTAssertFalse(summary.report.contains("PRIVATE"))
    }
    func testJitterAndScore() {
        let rows = [row(0,10), row(30,12), row(60, 6), row(500, 240)]
        XCTAssertEqual(HealthSummary(rows: rows).jitter, 4)
        XCTAssertEqual(rows.last?.score, 65)
        XCTAssertEqual(row(0,nil).score, 0)
    }
}
