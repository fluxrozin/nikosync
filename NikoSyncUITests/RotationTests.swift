import UIKit
import XCTest

final class RotationTests: XCTestCase {
    @MainActor
    func testControlScreenRotatesWithPhone() {
        let app = XCUIApplication()
        let phone = XCUIDevice.shared
        phone.orientation = .portrait
        defer { phone.orientation = .portrait }
        app.launch()
        let offline = app.buttons["offlineControls"]
        XCTAssertTrue(offline.waitForExistence(timeout: 12))
        if !offline.isHittable { app.swipeUp() }
        offline.tap()
        let title = app.staticTexts["controlTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight, .portrait] {
            phone.orientation = orientation
            let end = Date().addingTimeInterval(8)
            while Date() < end {
                let frame = app.windows.firstMatch.frame
                if (frame.width > frame.height) == orientation.isLandscape && title.isHittable { break }
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            }
            let frame = app.windows.firstMatch.frame
            XCTAssertEqual(frame.width > frame.height, orientation.isLandscape)
            XCTAssertTrue(title.isHittable)
        }
    }
}
