import Foundation

struct FocusGrid: Equatable {
    let width: Int
    let height: Int
    let rotation: Int
    var originX = 0
    var originY = 0

    struct Point: Equatable {
        let x: UInt32
        let y: UInt32
    }

    struct Area: Equatable {
        let x, y, width, height: Int

        // Only use a recent, stable observation for an intentional re-tap
        // at the same spot. The ZR can snap to discrete positions. Do not
        // extrapolate that residual to another part of the picture.
        func correction(for tap: Point, repeating prior: Point, on grid: FocusGrid) -> Point? {
            let dx = Int(prior.x) - x, dy = Int(prior.y) - y
            guard width > 1, height > 1, abs(dx) * 2 <= width * 3, abs(dy) * 2 <= height * 3,
                  abs(Int(tap.x) - Int(prior.x)) * 8 <= width,
                  abs(Int(tap.y) - Int(prior.y)) * 8 <= height else { return nil }
            func adjust(_ delta: Int, _ extent: Int) -> Int {
                guard abs(delta) * 4 > extent else { return 0 }
                return delta.signum() * min(abs(delta), extent / 2)
            }
            let newX = Int(tap.x) + adjust(dx, width), newY = Int(tap.y) + adjust(dy, height)
            guard (0..<grid.width).contains(newX), (0..<grid.height).contains(newY),
                  newX != Int(tap.x) || newY != Int(tap.y) else { return nil }
            return Point(x: UInt32(newX), y: UInt32(newY))
        }
    }

    // Project both corners of a camera box through the same crop as the JPEG.
    func position(x: CGFloat, y: CGFloat, in rect: CGRect) -> CGPoint {
        let a = x / CGFloat(width), b = y / CGFloat(height)
        let u: CGFloat, v: CGFloat
        switch rotation {
        case -90: (u, v) = (b, 1 - a)
        case 90: (u, v) = (1 - b, a)
        case 180: (u, v) = (1 - a, 1 - b)
        default: (u, v) = (a, b)
        }
        return CGPoint(x: rect.minX + u * rect.width, y: rect.minY + v * rect.height)
    }

    // Undo the exact UIImage rotation after excluding the aspect-fit bars.
    func point(_ tap: CGPoint, in rect: CGRect) -> Point? {
        guard width > 0, height > 0, rect.contains(tap) else { return nil }
        let u = (tap.x - rect.minX) / rect.width
        let v = (tap.y - rect.minY) / rect.height
        let x, y: CGFloat
        switch rotation {
        case -90: (x, y) = (1 - v, u)
        case 90: (x, y) = (v, 1 - u)
        case 180: (x, y) = (1 - u, 1 - v)
        case 0: (x, y) = (u, v)
        default: return nil
        }
        return Point(x: UInt32(min(width - 1, Int((x * CGFloat(width)).rounded()))),
                     y: UInt32(min(height - 1, Int((y * CGFloat(height)).rounded()))))
    }
}

// Freeze the presentation that was actually drawn. A rotation or a change
// between fit and fill invalidates taps until the new picture is on screen.
struct FocusViewport: Equatable {
    let grid: FocusGrid
    let bounds: CGRect
    let image: CGRect
    let fill: Bool

    struct Tap: Codable {
        let landscape, fill, hiddenControls: Bool
        let rotation, column, row: Int
    }

    func describe(_ point: FocusGrid.Point, hiddenControls: Bool) -> Tap {
        let p = grid.position(x: CGFloat(point.x), y: CGFloat(point.y), in: image)
        let visible = bounds.intersection(image)
        func third(_ distance: CGFloat, _ length: CGFloat) -> Int {
            guard length > 0, distance.isFinite else { return 1 }
            return min(2, max(0, Int(3 * distance / length)))
        }
        return Tap(landscape: bounds.width > bounds.height, fill: fill, hiddenControls: hiddenControls,
                   rotation: grid.rotation, column: third(p.x - visible.minX, visible.width),
                   row: third(p.y - visible.minY, visible.height))
    }

    func point(_ tap: CGPoint, bounds current: CGRect, fill currentFill: Bool) -> FocusGrid.Point? {
        guard bounds == current, fill == currentFill, bounds.contains(tap) else { return nil }
        return grid.point(tap, in: image)
    }

    func box(x: Int, y: Int, width: Int, height: Int) -> CGRect {
        let w = CGFloat(width) / 2, h = CGFloat(height) / 2
        let a = grid.position(x: CGFloat(x) - w, y: CGFloat(y) - h, in: image)
        let b = grid.position(x: CGFloat(x) + w, y: CGFloat(y) + h, in: image)
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
    }

    // Measure the returned primary box in the original display space.
    // No image, absolute tap coordinates or subject coordinates are retained.
    struct Offset: Codable {
        let landscape: Bool
        let fill: Bool
        let rotation: Int
        let dxPt: Int
        let dyPt: Int
        let inside: Bool
        let sampleMS: Int
        let boxCount: Int
    }

    func offset(from target: FocusGrid.Point, to box: CGRect, sampleMS: Int, count: Int) -> Offset {
        let tap = grid.position(x: CGFloat(target.x), y: CGFloat(target.y), in: image)
        return Offset(landscape: bounds.width > bounds.height, fill: fill, rotation: grid.rotation,
                      dxPt: Int((box.midX - tap.x).rounded()), dyPt: Int((box.midY - tap.y).rounded()),
                      inside: box.contains(tap), sampleMS: sampleMS, boxCount: count)
    }
}

enum ControlPolicy {
    static func single(selector: UInt8?, drive: UInt16?, shutter: UInt32?) -> Bool {
        guard selector == 0, drive == 1, let shutter else { return false }
        let numerator = shutter >> 16
        let denominator = shutter & 0xFFFF
        return numerator > 0 && numerator < 0xFFFF && numerator <= denominator
    }

    static func nextAperture(_ current: UInt16, options: [UInt16]) -> UInt16? {
        let valid = Set(options.filter { $0 > 0 && $0 != .max }).sorted()
        guard let index = valid.firstIndex(of: current), valid.count > 1 else { return nil }
        return valid[index + 1 < valid.count ? index + 1 : index - 1]
    }
}

// Keep only codes and relative times. SDK error strings can contain endpoints.
struct ControlTrail: Codable {
    enum Kind: String, Codable {
        case readerCancelled, event, eventClosed, eventNetwork, eventPacket, eventOther
        case commandClosed, commandNetwork, commandTimeout, commandPacket, commandOther
        case refused, busy, resumed, recordOn, recordOff, slow, control
    }
    struct Entry: Codable {
        let kind: Kind
        let ms: Int
        let code: UInt16?
        let response: UInt16?
        let durationMS: Int?
    }
    private(set) var entries: [Entry] = []

    mutating func note(_ kind: Kind, at ms: Int, code: UInt16? = nil,
                       response: UInt16? = nil, durationMS: Int? = nil) {
        entries.append(Entry(kind: kind, ms: ms, code: code, response: response, durationMS: durationMS))
        if entries.count > 32 { entries.removeFirst() }
    }
}

func milliseconds(since start: ContinuousClock.Instant) -> Int {
    let d = start.duration(to: .now).components
    return Int(d.seconds * 1000 + d.attoseconds / 1_000_000_000_000_000)
}

enum PreviewLayout {
    static func rect(for size: CGSize, in bounds: CGRect, fill: Bool) -> CGRect {
        guard size.width > 0, size.height > 0, !bounds.isEmpty else { return .zero }
        let x = bounds.width / size.width
        let y = bounds.height / size.height
        let scale = fill ? max(x, y) : min(x, y)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                      width: width, height: height)
    }
}
