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
        case event, eventClosed, eventNetwork, eventPacket, eventOther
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
