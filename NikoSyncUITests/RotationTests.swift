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
        // SwiftUI List creates off-screen rows lazily. Scroll before
        // asserting that the button is available on smaller simulators.
        for _ in 0..<3 {
            if offline.exists && offline.isHittable { break }
            app.swipeUp()
        }
        guard offline.waitForExistence(timeout: 5), offline.isHittable else {
            return XCTFail("未接続の本体操作ボタンを表示できません")
        }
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
