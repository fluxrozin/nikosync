import XCTest
@testable import NikoSync

final class PreviewTests: XCTestCase {
    func testRepaintsAndSupersededFramesDoNotInflateDisplayRate() {
        var meter = PreviewMeter()
        meter.receive()
        meter.receive()
        meter.draw(sequence: 2, receivedMS: 30, at: 50)
        meter.draw(sequence: 2, receivedMS: 30, at: 60)
        meter.draw(sequence: 1, receivedMS: 10, at: 70)
        let sample = meter.sample(at: 500)
        XCTAssertEqual(sample.received, 2)
        XCTAssertEqual(sample.drawn, 1)
        XCTAssertEqual(sample.receiveFPS, 4)
        XCTAssertEqual(sample.drawFPS, 2)
        XCTAssertEqual(sample.firstDrawMS, 50)
        XCTAssertEqual(sample.maxRenderMS, 20)
    }

    func testFirstFrameDelayIsSeparateFromStallsAndTrailingFreeze() {
        var meter = PreviewMeter()
        meter.receive()
        meter.draw(sequence: 1, receivedMS: 1_400, at: 1_500)
        XCTAssertEqual(meter.sample(at: 2_800).maxGapMS, 1_300)
        XCTAssertEqual(meter.sample(at: 2_800).staleMS, 1_300)
        meter.receive()
        meter.draw(sequence: 2, receivedMS: 3_450, at: 3_500)
        let recovered = meter.sample(at: 3_520)
        XCTAssertEqual(recovered.recoveries, 1)
        XCTAssertEqual(recovered.lastRecoveryMS, 2_000)
        XCTAssertEqual(recovered.maxGapMS, 2_000)
        XCTAssertEqual(recovered.staleMS, 0)
        XCTAssertEqual(meter.sample(at: 7_000).maxGapMS, 3_500)
    }

    func testNoDrawBeforeFirstFrame() {
        var meter = PreviewMeter()
        meter.receive()
        let sample = meter.sample(at: 0)
        XCTAssertNil(sample.firstDrawMS)
        XCTAssertEqual(sample.drawFPS, 0)
        XCTAssertEqual(sample.receiveFPS, 0)
        XCTAssertEqual(meter.sample(at: 5_000).maxGapMS, 0)
    }
}
