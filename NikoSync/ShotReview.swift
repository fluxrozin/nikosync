import Combine
import Foundation
import ImageIO
import OpenCineNikon
import SwiftUI
import UIKit

/// How much is read after each shot. Lower levels isolate side effects on the body.
enum ReviewLevel: String, Codable, CaseIterable {
    case off, thumbnail, sharp
}

/// One displayed cut. No filename, handle or image is ever stored or exported.
struct ReviewRecord: Codable {
    enum Outcome: String, Codable {
        case loading, sharp, small, thumbnailOnly, failed, superseded, interrupted
    }
    enum Source: String, Codable { case display, rawPreview }

    var run_id = UUID().uuidString
    var build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    var sessionID: UUID
    var route: WiFiRoute
    var source: Source
    /// False when only the card difference found the file.
    var announced: Bool
    /// On the connection clock. The times below count from here, not from exposure.
    var detectedMS: Int
    var selectedMS: Int
    var thumbnailMS: Int?
    var imageMS: Int?
    var readMS: Int?
    var fileBytes: Int
    var readBytes = 0
    var width: Int?
    var height: Int?
    var thumbnailPortrait: Bool?
    var imagePortrait: Bool?
    var interruptions = 0
    var outcome = Outcome.loading
    var level: ReviewLevel?
    var partBytes: Int?
    var pollMS: Int?
}

struct ReviewPhoto {
    let image: UIImage
    let width: Int
    let height: Int
    let sharp: Bool
}

enum ReviewDecoder {
    /// A thumbnail or a small embedded preview must not pass as a sharp photo.
    static let sharpSide = 1920

    /// Upright and bounded in memory. Width and height describe the source as displayed.
    static func decode(_ data: Data, limit: Int) async -> ReviewPhoto? {
        await Task.detached(priority: .userInitiated) {
            autoreleasepool { () -> ReviewPhoto? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = props[kCGImagePropertyPixelWidth] as? Int,
                      let height = props[kCGImagePropertyPixelHeight] as? Int,
                      (1...20_000).contains(width), (1...20_000).contains(height) else { return nil }
                let options = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: min(limit, max(width, height))
                ] as [CFString: Any] as CFDictionary
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
                let turned = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
                return ReviewPhoto(image: UIImage(cgImage: image),
                                   width: turned ? height : width, height: turned ? width : height,
                                   sharp: max(width, height) >= sharpSide)
            }
        }.value
    }
}

/// Shows the newest cut: thumbnail first, then a sharp image. Display only.
/// Skipping an older cut here never decides what a later transfer must save.
@MainActor
final class ShotReview: ObservableObject {
    private struct Notice {
        let handle: UInt32
        let ms: Int
        let announced: Bool
    }

    private struct Shot {
        var choice: NikonStillReviewSelection.Choice
        var info: PTPObjectInfo
        let stem: String
        var record: ReviewRecord
        var triedThumbnail = false
        var failures = 0
        var done = false
    }

    private struct Paused: Error {}

    @Published private(set) var photo: ReviewPhoto?
    @Published private(set) var current: ReviewRecord?
    @Published private(set) var history: [ReviewRecord]

    @Published var level: ReviewLevel {
        didSet {
            defaults.set(level.rawValue, forKey: "reviewLevel")
            if level == .off {
                pending.removeAll()
                finish(.interrupted)
            }
        }
    }
    @Published var smallReads: Bool {
        didSet { defaults.set(smallReads, forKey: "reviewSmallReads") }
    }
    /// Set by LivePreview, recorded with each cut.
    var pollMS = 0

    private let defaults: UserDefaults
    private var session: NativeCameraSession?
    private var transport: IdentifiedTransport?
    private var route = WiFiRoute.camera
    private var allowed: () -> Bool = { false }
    private var seen = Set<UInt32>()
    private var pending: [Notice] = []
    private var notices = 0
    private var shot: Shot?
    private var task: Task<Void, Never>?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        level = ReviewLevel(rawValue: defaults.string(forKey: "reviewLevel") ?? "") ?? .sharp
        smallReads = defaults.bool(forKey: "reviewSmallReads")
        history = defaults.data(forKey: "reviewHistory").flatMap {
            try? JSONDecoder().decode([ReviewRecord].self, from: $0)
        } ?? []
    }

    func attach(_ session: NativeCameraSession, _ transport: IdentifiedTransport, _ route: WiFiRoute,
                allowed: @escaping () -> Bool) {
        self.session = session
        self.transport = transport
        self.route = route
        self.allowed = allowed
        seen.removeAll()
        pending.removeAll()
        shot = nil
        photo = nil
        current = nil
    }

    func detach() async {
        allowed = { false }
        task?.cancel()
        await task?.value
        finish(.interrupted)
        session = nil
        transport = nil
        pending.removeAll()
        shot = nil
        photo = nil
        current = nil
    }

    func note(_ handle: UInt32, at ms: Int, announced: Bool) {
        guard session != nil, seen.insert(handle).inserted, level != .off else { return }
        pending.append(Notice(handle: handle, ms: ms, announced: announced))
        notices += 1
        pump()
    }

    private var mayRead: Bool { allowed() && level != .off }

    /// Resume after LV, a control or a file that was not readable yet.
    func pump() {
        guard task == nil, mayRead, !pending.isEmpty || shot?.done == false else { return }
        task = Task {
            defer { task = nil }
            while !Task.isCancelled, mayRead {
                if !pending.isEmpty, await choose() { continue }
                guard shot?.done == false, !Task.isCancelled, mayRead else { return }
                await load()
            }
        }
    }

    private var clock: Int { transport.map { milliseconds(since: $0.connectedAt) } ?? 0 }

    /// Returns false when nothing was settled, so that an unreadable file waits
    /// for the next pump instead of spinning.
    private func choose() async -> Bool {
        guard let session, let transport else { return false }
        let batch = pending
        var selection = NikonStillReviewSelection()
        var infos: [UInt32: PTPObjectInfo] = [:]
        var waiting = Set<UInt32>()
        // Events arrive in capture order. Stop once an older cut is reached.
        for notice in batch.reversed() {
            guard !Task.isCancelled, mayRead else { return false }
            guard let info = try? await session.getObjectInfo(handle: notice.handle) else {
                if clock - notice.ms < NikonStillReviewPolicy.objectWindowMilliseconds {
                    waiting.insert(notice.handle)
                }
                continue
            }
            // A late card difference must not bring back an earlier photo.
            if !notice.announced, isOlder(info, handle: notice.handle) { continue }
            infos[notice.handle] = info
            if selection.offer(handle: notice.handle, filename: info.filename) { break }
        }
        let settled = Set(batch.map(\.handle)).subtracting(waiting)
        pending.removeAll { settled.contains($0.handle) }
        guard let choice = selection.choice, let info = infos[choice.handle],
              let notice = batch.first(where: { $0.handle == choice.handle }) else { return !settled.isEmpty }
        let stem = (choice.filename as NSString).deletingPathExtension.uppercased()
        if let shot, shot.stem == stem, shot.info.captureDate == info.captureDate {
            // The other half of a RAW pair. Use it only if it helps this cut.
            if choice.kind == .displayImage, shot.choice.kind == .raw,
               !shot.done || shot.record.outcome != .sharp {
                self.shot?.choice = choice
                self.shot?.info = info
                self.shot?.failures = 0
                self.shot?.done = false
                self.shot?.record.source = .display
                self.shot?.record.fileBytes = Int(info.compressedSize)
                self.shot?.record.outcome = .loading
            }
            return true
        }
        finish(.superseded)
        shot = Shot(choice: choice, info: info, stem: stem, record: ReviewRecord(
            sessionID: transport.sessionID, route: route,
            source: choice.kind == .raw ? .rawPreview : .display, announced: notice.announced,
            detectedMS: notice.ms, selectedMS: clock - notice.ms, fileBytes: Int(info.compressedSize),
            level: level, partBytes: smallReads ? 262_144 : Int(NikonStillReviewPolicy.fullImageChunkLength),
            pollMS: pollMS))
        current = shot?.record
        return true
    }

    private func isOlder(_ info: PTPObjectInfo, handle: UInt32) -> Bool {
        guard let shot, !info.captureDate.isEmpty, !shot.info.captureDate.isEmpty,
              (info.filename as NSString).deletingPathExtension.uppercased() != shot.stem else { return false }
        if info.captureDate != shot.info.captureDate { return info.captureDate < shot.info.captureDate }
        return info.storageID == shot.info.storageID && handle < shot.choice.handle
    }

    private func load() async {
        guard let session, let active = shot else { return }
        if !active.triedThumbnail {
            shot?.triedThumbnail = true
            if let data = try? await session.getUprightThumb(handle: active.choice.handle,
                                                             filename: active.choice.filename),
               let image = await ReviewDecoder.decode(data, limit: 1024) {
                photo = ReviewPhoto(image: image.image, width: image.width, height: image.height, sharp: false)
                shot?.record.thumbnailMS = clock - active.record.detectedMS
                shot?.record.thumbnailPortrait = image.height > image.width
            } else if !Task.isCancelled {
                // Never leave the previous cut on screen as if it were this one.
                photo = nil
            }
            current = shot?.record
            return
        }
        guard level == .sharp else {
            finish(active.record.thumbnailMS == nil ? .failed : .thumbnailOnly)
            return
        }

        // A new file, LV or a control stops the read at a chunk boundary. Do not
        // cancel the task for that: cancellation may break a PTP transaction.
        let generation = notices
        let began = ContinuousClock.now
        var paused = false
        let data = await NikonStillReviewImageReader.read(
            kind: active.choice.kind, objectSize: active.info.compressedSize
        ) { offset, length in
            var result = Data()
            while result.count < Int(length) {
                guard self.mayRead, self.level == .sharp, self.notices == generation else {
                    paused = true
                    throw Paused()
                }
                let rest = length - UInt32(result.count)
                let part = try await session.getPartialObject(
                    handle: active.choice.handle, offset: offset + UInt32(result.count),
                    length: self.smallReads ? min(rest, 262_144) : rest)
                if part.isEmpty { break }
                self.shot?.record.readBytes += part.count
                result.append(part.prefix(Int(rest)))
            }
            return result
        }
        if paused || Task.isCancelled {
            shot?.record.interruptions += 1
            return
        }
        guard let data, let image = await ReviewDecoder.decode(data, limit: 3072) else {
            shot?.failures += 1
            if (shot?.failures ?? 0) >= 2 {
                finish(shot?.record.thumbnailMS == nil ? .failed : .thumbnailOnly)
            }
            return
        }
        shot?.record.readMS = milliseconds(since: began)
        shot?.record.imageMS = clock - active.record.detectedMS
        shot?.record.width = image.width
        shot?.record.height = image.height
        shot?.record.imagePortrait = image.height > image.width
        photo = image
        finish(image.sharp ? .sharp : .small)
    }

    private func finish(_ outcome: ReviewRecord.Outcome) {
        guard shot?.done == false else { return }
        shot?.done = true
        shot?.record.outcome = outcome
        guard let record = shot?.record else { return }
        current = record
        history = Array(([record] + history.filter { $0.run_id != record.run_id }).prefix(200))
        defaults.set(try? JSONEncoder().encode(history), forKey: "reviewHistory")
    }

    func clearHistory() {
        history = []
        defaults.removeObject(forKey: "reviewHistory")
    }

    var report: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return history.reversed().compactMap {
            try? String(decoding: encoder.encode($0), as: UTF8.self)
        }.joined(separator: "\n")
    }
}

extension ReviewRecord {
    var title: String {
        switch outcome {
        case .loading: return thumbnailMS == nil ? "読込中" : "サムネイル・読込中"
        case .sharp: return "鮮明"
        case .small: return "寸法不足"
        case .thumbnailOnly: return "サムネイルのみ"
        case .failed: return "表示できません"
        case .superseded: return "次の撮影へ切替"
        case .interrupted: return "切断で中断"
        }
    }

    var detail: String {
        var parts = [source == .display ? "JPEG/HEIF" : "RAW 内プレビュー"]
        if let width, let height { parts.append("\(width)×\(height)") }
        if let thumbnailMS { parts.append("サムネイル \(thumbnailMS) ms") }
        if let imageMS { parts.append("写真 \(imageMS) ms") }
        if !announced { parts.append("差分で検出") }
        return parts.joined(separator: " ・ ")
    }
}

struct ShotReviewView: View {
    @ObservedObject var review: ShotReview

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("最新の写真").font(.subheadline.bold())
            if let photo = review.photo {
                Image(uiImage: photo.image)
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 480)
                    .background(.black)
                    .overlay(alignment: .topLeading) {
                        if !photo.sharp {
                            Text("サムネイル・低解像度").font(.caption.bold())
                                .padding(6).background(.black.opacity(0.7)).foregroundStyle(.white)
                        }
                    }
                    .accessibilityLabel(photo.sharp ? "最新の写真" : "最新の写真のサムネイル")
            } else if review.current == nil {
                Text("LV を止めて ZR 本体で撮ると、ここに表示します。").foregroundStyle(.secondary)
            }
            if let record = review.current {
                Text(record.title).bold()
                Text(record.detail).monospacedDigit().foregroundStyle(.secondary)
            }
        }.font(.footnote)
    }
}

/// Temporary switches to find which read makes ZR drop its focus and shutter sounds.
struct SoundTestSettings: View {
    @ObservedObject var preview: LivePreview
    @ObservedObject var review: ShotReview

    var body: some View {
        DisclosureGroup("電子音の切り分け") {
            VStack(alignment: .leading, spacing: 8) {
                Text("撮影後の読取")
                Picker("撮影後の読取", selection: $review.level) {
                    Text("なし").tag(ReviewLevel.off)
                    Text("サムネイル").tag(ReviewLevel.thumbnail)
                    Text("鮮明まで").tag(ReviewLevel.sharp)
                }.pickerStyle(.segmented)
                Toggle("通知を短い間隔で確認（400 ms）", isOn: $preview.fastPoll)
                Toggle("写真を小さく分けて読む（256 KiB）", isOn: $review.smallReads)
                Text("次の撮影から反映します。オフでは750 ms、約1 MB です。").foregroundStyle(.secondary)
            }
        }.font(.footnote)
    }
}

struct ReviewHistory: View {
    @ObservedObject var review: ShotReview

    var body: some View {
        List {
            Section {
                Text("時間はアプリが新しいファイルを検出してからの値です。撮影の瞬間からの時間ではありません。写真とファイル名は保存しません。")
                    .font(.footnote)
                ForEach(review.history, id: \.run_id) { record in
                    VStack(alignment: .leading) {
                        Text(record.title).bold()
                        Text(record.detail).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            if !review.history.isEmpty {
                Section {
                    ReportShareButton(kind: .review) { review.report }
                    Button("記録を削除", role: .destructive) { review.clearHistory() }
                }
            }
        }
        .navigationTitle("写真表示の記録")
    }
}
