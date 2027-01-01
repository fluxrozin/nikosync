import XCTest
@testable import NikoSync

final class NikoSyncTests: XCTestCase {
    func testNativeSessionIsLinked() {
        XCTAssertEqual(NikonAdapter.sessionName, "OpenCineNikon.NativeCameraSession")
    }

    func testWiFiPlan() throws {
        let plan = try NikonAdapter.sampleReadSizes(overUSB: false)
        XCTAssertEqual(plan, [1, 1, 1, 1, 1].map { UInt64($0) * 1_048_576 })
    }

    func testUSBPlanIncludesShortFinalRequest() throws {
        let plan = try NikonAdapter.sampleReadSizes(overUSB: true)
        XCTAssertEqual(plan, [4_194_304, 1_048_576])
    }

    func testNoticesAreReadableOffline() throws {
        for file in ["LICENSE", "NOTICE"] {
            let text = try NikonAdapter.notice(file)
            XCTAssertTrue(text.contains("Apache License"))
        }
    }
}

final class ReportFileTests: XCTestCase {
    func testNamesIdentifyReportAndExportTimeInLocalTime() throws {
        let instant = Date(timeIntervalSince1970: 0)
        let japan = try XCTUnwrap(TimeZone(secondsFromGMT: 9 * 3600))
        let wifi = try ReportFile(kind: .wifi, contents: "{}", build: "8", now: instant, timeZone: japan)
        let live = try ReportFile(kind: .liveView, contents: "{}", build: "8", now: instant, timeZone: japan)
        XCTAssertEqual(wifi.url.lastPathComponent, "NikoSync-WiFi-b8-19700101-090000.jsonl")
        XCTAssertEqual(live.url.lastPathComponent, "NikoSync-LiveView-b8-19700101-090000.jsonl")
    }

    func testSimultaneousExportsKeepExactUTF8AndCleanUpIndependently() throws {
        let text = "{\"route\":\"カメラ AP\"}\n{\"result\":\"stopped\"}"
        let now = Date(timeIntervalSince1970: 100)
        let first = try ReportFile(kind: .liveView, contents: text, now: now)
        let other = try ReportFile(kind: .liveView, contents: "{}", now: now)
        XCTAssertNotEqual(first.url, other.url)
        XCTAssertEqual(try Data(contentsOf: first.url), Data(text.utf8))
        first.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.url.path))
        XCTAssertEqual(try Data(contentsOf: other.url), Data("{}".utf8))
        other.remove()
    }
}
