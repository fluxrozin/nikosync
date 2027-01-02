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

    func testArchiveHoldsEveryNonEmptyReportAndCleansUp() throws {
        let instant = Date(timeIntervalSince1970: 0)
        let japan = try XCTUnwrap(TimeZone(secondsFromGMT: 9 * 3600))
        let archive = try ReportFile(all: [(.wifi, "{\"a\":1}"), (.controls, ""), (.review, "{}")],
                                     build: "7", now: instant, timeZone: japan)
        XCTAssertEqual(archive.url.lastPathComponent, "NikoSync-Logs-b7-19700101-090000.zip")
        let data = try Data(contentsOf: archive.url)
        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4B, 3, 4])
        XCTAssertNotNil(data.range(of: Data("NikoSync-WiFi-b7-19700101-090000.jsonl".utf8)))
        XCTAssertNotNil(data.range(of: Data("NikoSync-Review-b7-19700101-090000.jsonl".utf8)))
        XCTAssertNil(data.range(of: Data("NikoSync-Controls".utf8)))
        let parent = archive.url.deletingLastPathComponent()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: parent.path).count, 1)
        archive.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: parent.path))
        XCTAssertThrowsError(try ReportFile(all: [(.wifi, "")]))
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

@MainActor
final class BodyGradeTests: XCTestCase {
    func testOfflineGradeReplacesPendingRowAndSurvivesReopening() throws {
        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let controls = CameraControls(defaults: store)
        controls.mark(.half)
        let trial = try XCTUnwrap(controls.currentBodyTrial)
        XCTAssertEqual(trial.body, .half)
        XCTAssertEqual(trial.outcome, .marked)
        for result in [ControlRecord.Outcome.passed, .restricted, .unknown] {
            controls.grade(trial.id, result)
            XCTAssertNil(controls.marker)
            XCTAssertEqual(controls.currentBodyTrial?.outcome, result)
            let restored = CameraControls(defaults: store)
            XCTAssertEqual(restored.history.count, 1)
            XCTAssertEqual(restored.currentBodyTrial?.id, trial.id)
            XCTAssertEqual(restored.currentBodyTrial?.outcome, result)
            let exported = try JSONDecoder().decode(ControlRecord.self, from: Data(restored.report.utf8))
            XCTAssertEqual(exported.body, .half)
            XCTAssertEqual(exported.outcome, result)
            XCTAssertNil(exported.sessionID)
            XCTAssertNil(exported.previewID)
        }
    }

    func testGradingLatestActionDoesNotBringBackAnOlderPendingAction() throws {
        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let controls = CameraControls(defaults: store)
        controls.mark(.half)
        controls.mark(.focus)
        let latest = try XCTUnwrap(controls.currentBodyTrial)
        controls.grade(latest.id, .passed)
        XCTAssertEqual(controls.currentBodyTrial?.body, .focus)
        XCTAssertEqual(controls.currentBodyTrial?.outcome, .passed)
        XCTAssertEqual(controls.history.last?.outcome, .marked)
        controls.clear()
        XCTAssertNil(controls.currentBodyTrial)
        XCTAssertTrue(CameraControls(defaults: store).history.isEmpty)
    }
}
