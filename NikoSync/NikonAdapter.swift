import Foundation
import OpenCineNikon

/// M0-1 exercises the native SDK without opening a camera session or requesting permissions.
enum NikonAdapter {
    static let sessionName = String(reflecting: NativeCameraSession.self)
    static let revision = "0a4d93f49f60c0473d78551e57caebb2ed84eab3"

    /// Simulate full responses for a synthetic 5 MiB object. No camera data is read.
    static func sampleReadSizes(overUSB: Bool) throws -> [UInt64] {
        var cursor = try PTPObjectTransferCursor(
            objectHandle: 1,
            totalBytes: 5 * 1_048_576,
            chunkSize: PTPObjectTransferCursor.chunkSize(overUSB: overUSB),
            supportsExtendedReads: false
        )
        var sizes: [UInt64] = []
        while let request = try cursor.nextRequest() {
            sizes.append(request.byteCount)
            try cursor.advance(by: request.byteCount)
        }
        return sizes
    }

    static func notice(_ file: String) throws -> String {
        let url = Bundle.main.bundleURL
            .appending(path: "ThirdPartyNotices/OpenCine")
            .appending(path: file)
        return try String(contentsOf: url, encoding: .utf8)
    }
}
