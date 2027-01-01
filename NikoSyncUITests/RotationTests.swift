import UIKit
import XCTest

final class RotationTests: XCTestCase {
    @MainActor
    func testUnregisteredCameraSetupChoiceDoesNotStartConnecting() {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let setup = app.segmentedControls.firstMatch
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        let wizard = setup.buttons["新規追加"]
        let existing = setup.buttons["既存の設定"]
        XCTAssertTrue(wizard.isSelected)
        existing.tap()
        XCTAssertTrue(existing.isSelected)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "確認番号なし")).firstMatch.waitForExistence(timeout: 4))
        wizard.tap()
        XCTAssertTrue(wizard.isSelected)
    }

    @MainActor
    private func openOfflineControls(_ app: XCUIApplication) {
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
        XCTAssertTrue(app.staticTexts["controlTitle"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testOfflineHalfPressConfirmsGradeAndRestoresItAfterRelaunch() {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        openOfflineControls(app)
        app.buttons["bodyAction"].tap()
        app.buttons["半押し"].tap()
        XCTAssertTrue(app.staticTexts["bodyGradePending"].waitForExistence(timeout: 5))
        app.buttons["gradeBodyAction"].tap()
        app.buttons["操作可"].tap()
        let saved = app.staticTexts["bodyGradeSaved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(saved.label.contains("半押し"))
        XCTAssertTrue(saved.label.contains("操作可"))
        XCTAssertTrue(saved.label.contains("保存済み"))

        app.terminate()
        openOfflineControls(app)
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(saved.label.contains("半押し"))
        XCTAssertTrue(saved.label.contains("操作可"))
    }

    @MainActor
    func testControlScreenRotatesWithPhone() {
        let app = XCUIApplication()
        let phone = XCUIDevice.shared
        phone.orientation = .portrait
        defer { phone.orientation = .portrait }
        openOfflineControls(app)
        let title = app.staticTexts["controlTitle"]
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
