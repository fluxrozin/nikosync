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
