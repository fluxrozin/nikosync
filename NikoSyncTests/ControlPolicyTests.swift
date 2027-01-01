import XCTest
@testable import NikoSync

final class ControlPolicyTests: XCTestCase {
    func testRetapCanRefineAnInBoxMissButDoesNotChaseTheBox() {
        let grid = FocusGrid(width: 6000, height: 4000, rotation: 0)
        let box = FocusGrid.Area(x: 3000, y: 2000, width: 200, height: 100)
        let prior = FocusGrid.Point(x: 3060, y: 2010)
        XCTAssertEqual(box.correction(for: prior, repeating: prior, on: grid), .init(x: 3120, y: 2010))
        XCTAssertNil(box.correction(for: .init(x: 3150, y: 2010), repeating: prior, on: grid))
        let centered = FocusGrid.Point(x: 3040, y: 1980)
        XCTAssertNil(box.correction(for: centered, repeating: centered, on: grid))
        let far = FocusGrid.Point(x: 5000, y: 2000)
        XCTAssertNil(box.correction(for: far, repeating: far, on: grid))
        let miss = FocusGrid.Point(x: 3170, y: 2025)
        XCTAssertEqual(box.correction(for: miss, repeating: miss, on: grid), .init(x: 3270, y: 2025))
        let edge = FocusGrid.Area(x: 150, y: 2000, width: 200, height: 100)
        let corner = FocusGrid.Point(x: 8, y: 2000)
        XCTAssertNil(edge.correction(for: corner, repeating: corner, on: grid))
    }

    func testHiddenControlsAllowAllFourVisibleCornersInFitAndFill() throws {
        let bounds = CGRect(x: 0, y: 0, width: 852, height: 393)
        for fill in [true, false] {
            for angle in [0, 90, -90, 180] {
                let grid = FocusGrid(width: 6048, height: 4000, rotation: angle)
                let size = abs(angle) == 90 ? CGSize(width: 424, height: 640) : CGSize(width: 640, height: 424)
                let image = PreviewLayout.rect(for: size, in: bounds, fill: fill)
                let view = FocusViewport(grid: grid, bounds: bounds, image: image, fill: fill)
                let visible = image.intersection(bounds).insetBy(dx: 5, dy: 5)
                for x in [visible.minX, visible.maxX] {
                    for y in [visible.minY, visible.maxY] {
                        let p = try XCTUnwrap(view.point(.init(x: x, y: y), bounds: bounds, fill: fill))
                        let tap = view.describe(p, hiddenControls: true)
                        XCTAssertTrue(tap.landscape && tap.hiddenControls)
                        XCTAssertEqual(tap.column, x == visible.minX ? 0 : 2)
                        XCTAssertEqual(tap.row, y == visible.minY ? 0 : 2)
                        let result = grid.position(x: CGFloat(p.x), y: CGFloat(p.y), in: image)
                        XCTAssertEqual(result.x, x, accuracy: 0.2)
                        XCTAssertEqual(result.y, y, accuracy: 0.2)
                    }
                }
            }
        }
    }

    func testLandscapePhoneKeepsOffsetsInScreenAxesWhenCameraTurnsLeft() {
        let grid = FocusGrid(width: 6000, height: 4000, rotation: -90)
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let image = PreviewLayout.rect(for: CGSize(width: 400, height: 600), in: bounds, fill: false)
        let view = FocusViewport(grid: grid, bounds: bounds, image: image, fill: false)
        let box = view.box(x: 3000, y: 2000, width: 100, height: 80)
        let offset = view.offset(from: .init(x: 2970, y: 2010), to: box, sampleMS: 200, count: 2)
        XCTAssertTrue(offset.landscape)
        XCTAssertEqual(offset.rotation, -90)
        XCTAssertEqual(offset.dxPt, -1)
        XCTAssertEqual(offset.dyPt, -3)
    }

    func testLandscapeTapRequiresCurrentLayoutAndMeasuresReturnedBoxInPoints() throws {
        let grid = FocusGrid(width: 6000, height: 4000, rotation: 90)
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 400)
        let image = PreviewLayout.rect(for: CGSize(width: 400, height: 600), in: bounds, fill: true)
        let view = FocusViewport(grid: grid, bounds: bounds, image: image, fill: true)
        let tap = CGPoint(x: 600, y: 300)
        XCTAssertNil(view.point(tap, bounds: CGRect(x: 0, y: 0, width: 400, height: 800), fill: true))
        XCTAssertNil(view.point(tap, bounds: bounds, fill: false))
        let point = try XCTUnwrap(view.point(tap, bounds: bounds, fill: true))
        XCTAssertEqual(point, .init(x: 3500, y: 1000))
        let box = view.box(x: 3540, y: 1020, width: 100, height: 60)
        XCTAssertEqual(box.width, 12, accuracy: 0.01)
        XCTAssertEqual(box.height, 20, accuracy: 0.01)
        let offset = view.offset(from: point, to: box, sampleMS: 220, count: 1)
        XCTAssertTrue(offset.inside)
        XCTAssertEqual(offset.dxPt, -4)
        XCTAssertEqual(offset.dyPt, 8)
    }

    func testCameraOverlayAndTapRoundTripThroughFillAndRotation() throws {
        let image = CGRect(x: -50, y: 12, width: 380, height: 220)
        for angle in [0, 90, -90, 180] {
            let grid = FocusGrid(width: 6000, height: 4000, rotation: angle)
            let tap = CGPoint(x: 45, y: 100)
            let target = try XCTUnwrap(grid.point(tap, in: image))
            let projected = grid.position(x: CGFloat(target.x), y: CGFloat(target.y), in: image)
            XCTAssertEqual(projected.x, tap.x, accuracy: 0.1)
            XCTAssertEqual(projected.y, tap.y, accuracy: 0.1)
        }
    }

    func testBorderlessFillCropsOnlyTheOutsideAndMapsVisiblePoints() throws {
        let box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let square = CGSize(width: 100, height: 100)
        let fit = PreviewLayout.rect(for: square, in: box, fill: false)
        let fill = PreviewLayout.rect(for: square, in: box, fill: true)
        XCTAssertEqual(fit, CGRect(x: 50, y: 0, width: 100, height: 100))
        XCTAssertEqual(fill, CGRect(x: 0, y: -50, width: 200, height: 200))
        let grid = FocusGrid(width: 3000, height: 3000, rotation: 0)
        XCTAssertEqual(grid.point(CGPoint(x: 100, y: 0), in: fill)?.y, 750)
    }

    func testRotatedTouchExcludesBarsAndMapsToCameraGrid() throws {
        let grid = FocusGrid(width: 6000, height: 4000, rotation: -90)
        let rect = CGRect(x: 50, y: 0, width: 200, height: 300)
        XCTAssertNil(grid.point(CGPoint(x: 40, y: 90), in: rect))
        XCTAssertNil(grid.point(CGPoint(x: 250, y: 90), in: rect))
        let p = try XCTUnwrap(grid.point(CGPoint(x: 100, y: 60), in: rect))
        XCTAssertEqual(p.x, 4800)
        XCTAssertEqual(p.y, 1000)
        let q = FocusGrid(width: 6000, height: 4000, rotation: 90)
        XCTAssertEqual(q.point(CGPoint(x: 100, y: 60), in: rect)?.y, 3000)
        let flip = FocusGrid(width: 6000, height: 4000, rotation: 180)
        XCTAssertEqual(flip.point(CGPoint(x: 50, y: 0), in: rect)?.x, 5999)
    }

    func testSingleShotRejectsUnknownDriveMovieAndOpenShutter() {
        XCTAssertTrue(ControlPolicy.single(selector: 0, drive: 1, shutter: 0x0001007D))
        XCTAssertFalse(ControlPolicy.single(selector: 1, drive: 1, shutter: 0x0001007D))
        XCTAssertFalse(ControlPolicy.single(selector: 0, drive: 2, shutter: 0x0001007D))
        for shutter: UInt32? in [nil, 0, 0xFFFFFFFF, 0xFFFFFFFD, 0xFFFF_FFFE, 0x001E0001] {
            XCTAssertFalse(ControlPolicy.single(selector: 0, drive: 1, shutter: shutter))
        }
    }

    func testApertureProbeOnlyUsesAdjacentAdvertisedValue() {
        XCTAssertEqual(ControlPolicy.nextAperture(400, options: [560, 280, 400, 450]), 450)
        XCTAssertEqual(ControlPolicy.nextAperture(560, options: [560,400]), 400)
        XCTAssertNil(ControlPolicy.nextAperture(500, options: [400,560]))
        XCTAssertNil(ControlPolicy.nextAperture(400, options: [400,400]))
    }

    func testProbeTrailLimitsEventsAndKeepsLatestFailure() {
        var trail = ControlTrail()
        for i in 0..<200 { trail.note(.event, at: i, code: 0x4002) }
        trail.note(.commandClosed, at: 200, code: 0x9428)
        XCTAssertLessThanOrEqual(trail.entries.count, 32)
        XCTAssertEqual(trail.entries.last?.kind, .commandClosed)
        XCTAssertEqual(trail.entries.last?.ms, 200)
    }
}
