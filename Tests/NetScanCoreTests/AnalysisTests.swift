import XCTest
@testable import NetScanCore

final class AnalysisTests: XCTestCase {
    func testRatesAndRanking() throws {
        let source = """
        {"network":"A","recordedAt":"2026-12-12T01:00:00Z","intervalSeconds":60,
        "clients":[{"name":"TV","downloadBytes":60000000,"uploadBytes":1,"services":[]},
        {"name":"PC","downloadBytes":0,"uploadBytes":10,"services":["DNS"]}],
        "radios":[],"route":[],"settings":{"wps":true}}
        """
        let report = try GatewayReport.parse(Data(source.utf8))
        XCTAssertEqual(report.ranked(upload: true).first?.name, "PC")
        XCTAssertEqual(report.ranked(upload: false).first?.rate(60,upload: false), 8)
        XCTAssertEqual(report.recommendations.count, 1)
        XCTAssertThrowsError(try GatewayReport.parse(Data(source.replacingOccurrences(of: ":60,", with: ":0,").utf8)))
    }
    func testMissingEvidence() {
        XCTAssertNil(AnalysisMath.median([]))
        XCTAssertEqual(AnalysisMath.median([10,30,20,800]),25)
        XCTAssertNil(AnalysisMath.planPercent(nil,800))
        XCTAssertNil(AnalysisMath.planPercent(50,0))
        XCTAssertEqual(AnalysisMath.planPercent(720,800),90)
        XCTAssertTrue(AnalysisMath.finding(router: nil, internet: nil, alternate: 23, dns: false, site: nil).contains("resolver"))
    }
}
