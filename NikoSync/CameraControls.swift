import Combine
import Foundation
import OpenCineNikon

enum TestMode: String, Codable, CaseIterable {
    case tether = "Tether", remote = "Remote", monitor = "Monitor"
}

enum BodyAction: String, Codable, CaseIterable {
    case idle = "操作なし", half = "半押し", focus = "AF", shutter = "シャッター"
    case dial = "ダイヤル", screen = "背面表示", playback = "再生", menu = "メニュー"
    case movieStart = "録画開始", movieStop = "録画停止"
}

enum CameraAction: String, Codable {
    case inspect = "設定読出し", release = "単写", focus = "タッチAF", aperture = "絞り変更と復元"
    case movieStart = "録画開始", movieStop = "録画停止"
}

enum PreviewLoss: String, Codable {
    case command, event, restartFailed, stalled, other

    // Pinned NikonMonitorRuntime.PreviewEvent.recover has only a reason string.
    // Never persist it. The typed transport trail is independent evidence.
    static func classify(_ reason: String) -> Self {
        if reason.hasPrefix("camera link lost (") { return .command }
        if reason.hasPrefix("live view could not restart (") { return .restartFailed }
        if reason == "live view stall escalation" { return .stalled }
        return .other
    }

    var label: String {
        switch self {
        case .command: return "映像取得側の通信エラー"
        case .event: return "イベント受信側の切断"
        case .restartFailed: return "映像の再開に失敗"
        case .stalled: return "映像の停止が継続"
        case .other: return "映像の復旧要求"
        }
    }
}

struct ControlRecord: Identifiable, Codable {
    enum Outcome: String, Codable, Error {
        case marked = "操作前", passed = "操作可", restricted = "制限あり", unknown = "不明"
        case complete = "応答確認", blocked = "条件外", refused = "カメラが拒否", busy = "処理中"
        case interrupted = "中断", disconnected = "通信断", unconfirmed = "結果未確認"
        case restored = "復元確認", checkSetting = "本体の絞りを確認", moved = "AF位置を変更"
        case outOfFocus = "AF駆動後に合焦せず"
        case superseded = "次のタップで確認終了"
    }

    var run_id = UUID()
    var id: UUID { run_id }
    var build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    let sessionID: UUID?
    let route: WiFiRoute?
    let previewID: String?
    let mode: TestMode
    let ms: Int
    var body: BodyAction?
    var action: CameraAction?
    var loss: PreviewLoss?
    var outcome: Outcome
    var ackMS: Int?
    var commandStartMS: Int?
    var afDriveMS: Int?
    var afMode: String?
    var afTap: FocusViewport.Tap?
    var afBeforeCorrection: FocusViewport.Offset?
    var afCorrectionMS: Int?
    var afCorrectionResponse: UInt16?
    var afDriveStartMS: Int?
    var afBoxCount: Int?
    var afOffset: FocusViewport.Offset?
    var preserveFocus: Bool?
    var elapsedMS: Int?
    var selector: UInt8?
    var drive: UInt16?
    var shutter: UInt32?
    var before: UInt16?
    var requested: UInt16?
    var readback: UInt16?
    var after: UInt16?
    var response: UInt16?
    var trace: ControlTrail?
    var title: String {
        if let loss { return loss.label }
        if let body { return "本体・" + body.rawValue }
        return action?.rawValue ?? "接続"
    }
}

@MainActor
final class CameraControls: ObservableObject {
    @Published private(set) var mode = TestMode.tether
    @Published private(set) var recording: Bool?
    @Published private(set) var ownsMovie = false
    @Published private(set) var working = false
    @Published private(set) var history: [ControlRecord]
    @Published private(set) var historySaveFailed = false
    @Published private(set) var marker: BodyAction?
    @Published var touchEnabled = false
    @Published private(set) var focusNotice: String?
    private var noticeTask: Task<Void, Never>?
    private let defaults: UserDefaults
    private var transport: IdentifiedTransport?
    private var session: NativeCameraSession?
    private var route: WiFiRoute?
    private var previewID: String?
    private var settling: Settlement?
    private var task: Task<Void, Never>?
    private var lastFrame: ContinuousClock.Instant?
    private var grid: FocusGrid?
    private var pendingOffset: Request?
    private var placingFocus = false
    private var pollingFocus = false
    private var singleArea: FocusGrid.Area?
    private var stableFrames = 0
    private var boxCount: Int?
    private var accepting = true
    private var movieUpdate: Task<Void, Never>?
    private var markerID: UUID?

    var canPreserveFocus: Bool {
        session?.operationPolicy.supports(.initiateCaptureRecInMedia) == true
    }

    struct Request {
        var row: ControlRecord
        let point: FocusGrid.Point?
        let grid: FocusGrid?
        let viewport: FocusViewport?
        let began = ContinuousClock.now
    }

    private struct Settlement {
        var request: Request
        let started = ContinuousClock.now
        var nextPoll = ContinuousClock.now
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        history = defaults.data(forKey: "controlHistory").flatMap {
            try? JSONDecoder().decode([ControlRecord].self, from: $0)
        } ?? []
    }

    func attach(_ session: NativeCameraSession, _ transport: IdentifiedTransport, _ route: WiFiRoute) {
        self.session = session
        self.transport = transport
        self.route = route
        accepting = true
        mode = .tether
        marker = nil
        recording = nil
        ownsMovie = false
        touchEnabled = false
    }

    func select(_ value: TestMode) {
        guard !working, previewID == nil, recording != true else { return }
        mode = value
        touchEnabled = false
        marker = nil
    }

    func beginPreview(_ id: String) {
        previewID = id
        marker = nil
        touchEnabled = false
        lastFrame = nil
        grid = nil
        singleArea = nil
        stableFrames = 0
        boxCount = nil
        showFocusNotice(nil)
    }

    func showFocusNotice(_ text: String?) {
        noticeTask?.cancel()
        focusNotice = text
        guard text != nil else { return }
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1800)) } catch { return }
            self?.focusNotice = nil
        }
    }

    func observeFrame(_ frame: PTPLiveViewFrame) -> FocusGrid? {
        lastFrame = .now
        grid = frame.focus.map {
            FocusGrid(width: $0.coordinateWidth, height: $0.coordinateHeight,
                      rotation: Int(frame.rotation.displayDegreesClockwise),
                      originX: frame.zoomWindow?.originX ?? 0, originY: frame.zoomWindow?.originY ?? 0)
        }
        boxCount = frame.focus?.boxes.count
        var area: FocusGrid.Area?
        if let focus = frame.focus, frame.zoomWindow == nil, !focus.subjectDetectionActive,
           !focus.trackingAFActive, focus.focusDriving != true, focus.boxes.count == 1,
           let box = focus.boxes.first {
            area = FocusGrid.Area(x: box.centerX, y: box.centerY, width: box.width, height: box.height)
        }
        stableFrames = area == singleArea ? stableFrames + 1 : 1
        singleArea = area
        if let request = pendingOffset { measureOffset(request, frame) }
        if let state = frame.isRecording, state != recording || (state && !ownsMovie) { updateMovie() }
        return grid
    }

    // A frame prefetched before DeviceReady can still show the previous AF area.
    // Sample a subsequent frame without delaying the next operation.
    private func measureOffset(_ request: Request, _ frame: PTPLiveViewFrame) {
        let elapsed = milliseconds(since: request.began)
        let sinceCompletion = elapsed - (request.row.elapsedMS ?? 0)
        guard let viewport = request.viewport, let point = request.point,
              viewport.grid == grid, touchEnabled, sinceCompletion < 1000 else {
            pendingOffset = nil
            return
        }
        guard sinceCompletion >= 100, let focus = frame.focus, focus.focusDriving != true,
              let primary = focus.boxes.first else { return }
        pendingOffset = nil
        guard let index = history.firstIndex(where: { $0.id == request.row.id }) else { return }
        let box = viewport.box(x: primary.centerX, y: primary.centerY,
                               width: primary.width, height: primary.height)
        history[index].afOffset = viewport.offset(from: point, to: box, sampleMS: elapsed,
                                                  count: focus.boxes.count)
        history[index].afBoxCount = focus.boxes.count
        persist()
    }

    func updateMovie() {
        guard let transport, movieUpdate == nil else { return }
        movieUpdate = Task {
            let state = await transport.movieState
            let own = await transport.ownsMovie
            guard self.transport === transport else { return }
            if recording != state { recording = state }
            if ownsMovie != own { ownsMovie = own }
            movieUpdate = nil
        }
    }

    private func record(_ outcome: ControlRecord.Outcome) -> ControlRecord {
        ControlRecord(sessionID: transport?.sessionID, route: route, previewID: previewID,
                      mode: mode, ms: transport.map { milliseconds(since: $0.connectedAt) } ?? 0,
                      outcome: outcome)
    }

    // Keep the verdict visible after grading. An older pending row, especially
    // one from another connection, must not replace the action just tested.
    var currentBodyTrial: ControlRecord? {
        history.first {
            $0.body != nil && $0.sessionID == transport?.sessionID &&
                $0.previewID == previewID && $0.mode == mode
        }
    }

    func mark(_ action: BodyAction) {
        var row = record(.marked)
        row.body = action
        marker = action
        markerID = row.id
        save(row)
    }

    func grade(_ id: UUID, _ result: ControlRecord.Outcome) {
        guard let index = history.firstIndex(where: { $0.id == id && $0.body != nil }) else { return }
        history[index].outcome = result
        if id == markerID { marker = nil }
        persist()
    }

    func noteLoss(_ loss: PreviewLoss, trace: ControlTrail) {
        var row = record(.disconnected)
        row.loss = loss
        row.trace = trace
        save(row)
    }

    func stopWork() {
        accepting = false
        showFocusNotice(nil)
        pendingOffset = nil
        touchEnabled = false
        if let settling {
            var row = settling.request.row
            row.outcome = .interrupted
            row.elapsedMS = milliseconds(since: settling.request.began)
            save(row)
            self.settling = nil
            working = false
        }
        task?.cancel()
    }

    func drain() async { await task?.value }

    // A tap landing during the short DeviceReady transaction must have the
    // same chance to replace a wait as one arriving between two polls.
    func finishFocusPoll() async {
        if pollingFocus { await task?.value }
    }

    func endPreview() {
        pendingOffset = nil
        previewID = nil
        lastFrame = nil
        marker = nil
        accepting = true
    }

    func detach() {
        movieUpdate?.cancel()
        movieUpdate = nil
        transport = nil
        session = nil
        route = nil
        recording = nil
        ownsMovie = false
        marker = nil
        mode = .tether
    }

    @discardableResult
    func request(_ action: CameraAction, point: FocusGrid.Point? = nil, displayed: FocusGrid? = nil,
                 viewport: FocusViewport? = nil, hiddenControls: Bool = false,
                 preserveFocus: Bool = false) -> Bool {
        guard accepting, session != nil, transport != nil,
              previewID == nil || lastFrame != nil,
              mode == .remote || action == .inspect else { return false }
        guard !preserveFocus || (action == .release && canPreserveFocus) else { return false }
        if action == .focus {
            guard previewID != nil, touchEnabled, point != nil, displayed != nil,
                  grid == displayed, viewport == nil || viewport?.grid == displayed,
                  recording != true else { return false }
            // Supersede only an AF completion wait, never an in-flight
            // transaction, a release, or a recording command.
            if task == nil, let check = settling, check.request.row.action == .focus {
                var previous = check.request.row
                previous.outcome = .superseded
                previous.elapsedMS = milliseconds(since: check.request.began)
                previous.afBoxCount = boxCount
                save(previous)
                settling = nil
                working = false
            }
        }
        guard !working else { return false }
        pendingOffset = nil
        var row = record(.interrupted)
        row.action = action
        if action == .focus, let point {
            showFocusNotice(nil)
            row.afTap = viewport?.describe(point, hiddenControls: hiddenControls)
        }
        if action == .release { row.preserveFocus = preserveFocus }
        let request = Request(row: row, point: point, grid: grid, viewport: viewport)
        working = true
        // Queue immediately behind any in-flight PTP/IP transaction, without
        // waiting for JPEG decode and another prefetch to finish first.
        launch(request)
        return true
    }

    // The SDK serializes wire transactions. Yield to the next picture between
    // readiness polls, never replaying the activation (AF drive or shutter).
    func safePoint() async {
        guard accepting, !Task.isCancelled else { return }
        // Keep consuming frames while the AF task measures camera feedback.
        if placingFocus { return }
        if task != nil { await drain(); return }
        guard let check = settling, ContinuousClock.now >= check.nextPoll else { return }
        settling = nil
        launch(check.request, checking: check)
        await drain()
    }

    private func launch(_ request: Request, checking: Settlement? = nil) {
        guard let session, let transport else { working = false; return }
        placingFocus = request.row.action == .focus && checking == nil
        pollingFocus = request.row.action == .focus && checking != nil
        task = Task(priority: .userInitiated) {
            var row = request.row
            defer { task = nil; placingFocus = false; pollingFocus = false }
            do {
                if var check = checking {
                    try Task.checkCancellation()
                    let limit = row.action == .focus ? 5000 : 2000
                    guard milliseconds(since: check.started) < limit else {
                        throw ControlRecord.Outcome.unconfirmed
                    }
                    let state = try await session.pollStillReleaseReadiness()
                    try Task.checkCancellation()
                    switch state {
                    case .inProgress, .openShutterInProgress:
                        check.nextPoll = ContinuousClock.now + .milliseconds(40)
                        settling = check
                        return
                    case .failed(let response):
                        throw NativeCameraSessionError.operationRejected(.deviceReady, response)
                    case .complete: break
                    }
                } else {
                    try await perform(request, session, transport, row: &row)
                    if row.previewID != nil && (row.action == .release || row.afDriveMS != nil) {
                        try Task.checkCancellation()
                        var activated = request
                        activated.row = row
                        settling = Settlement(request: activated)
                        return
                    }
                }
            } catch let result as ControlRecord.Outcome {
                row.outcome = result
            } catch NativeCameraSessionError.operationRejected(let op, let response) {
                row.response = response.rawValue
                if op == .deviceReady && row.afDriveMS != nil && response == .outOfFocus {
                    row.outcome = .outOfFocus
                } else {
                    row.outcome = response == .deviceBusy ? .busy : .refused
                }
            } catch is CancellationError { row.outcome = .interrupted }
            catch { row.outcome = .unconfirmed }
            if row.requested != nil && row.outcome != .restored { row.outcome = .checkSetting }
            row.elapsedMS = milliseconds(since: request.began)
            row.trace = await transport.trace
            if row.action == .focus, accepting {
                row.afBoxCount = boxCount
                switch row.outcome {
                case .moved:
                    if (boxCount ?? 0) == 0 { showFocusNotice("ZR から AF 枠を取得できません") }
                case .outOfFocus: showFocusNotice("ピントが合いませんでした")
                case .busy: showFocusNotice("ZR が処理中です。もう一度タップしてください")
                case .unconfirmed: showFocusNotice("AF の結果を確認できませんでした")
                case .blocked: showFocusNotice("映像と AF モードを確認してください")
                default: showFocusNotice(row.ackMS == nil ? "AF 位置を変更できません" : "AF を駆動できません")
                }
            }
            save(row)
            if accepting, request.viewport != nil, row.action == .focus,
               row.outcome == .moved || row.outcome == .outOfFocus {
                var completed = request
                completed.row = row
                pendingOffset = completed
            }
            working = false
            updateMovie()
        }
    }

    // In landscape the same camera step spans more screen points. Only
    // correct a small miss confirmed by two NEW frames before the AF drive.
    private func correctedPosition(_ request: Request, previous: FocusGrid.Area,
                                   row: inout ControlRecord) async throws -> FocusGrid.Point? {
        guard let view = request.viewport, let target = request.point else { return nil }
        stableFrames = 0
        let deadline = ContinuousClock.now + .milliseconds(140)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            guard accepting, touchEnabled, recording != true, view.grid == grid,
                  let area = singleArea, area.width == previous.width, area.height == previous.height
            else { return nil }
            guard stableFrames >= 2 else { continue }
            guard let point = area.correction(for: target, on: view.grid) else { return nil }
            guard area != previous else { continue } // possibly a prefetched frame
            let box = view.box(x: area.x, y: area.y, width: area.width, height: area.height)
            row.afBeforeCorrection = view.offset(from: target, to: box,
                                                  sampleMS: milliseconds(since: request.began), count: 1)
            return point
        }
        return nil
    }

    private func perform(_ request: Request, _ session: NativeCameraSession,
                         _ wire: IdentifiedTransport, row: inout ControlRecord) async throws {
        typealias Outcome = ControlRecord.Outcome
        guard let action = row.action else { throw Outcome.blocked }
        func checkFresh() throws {
            try Task.checkCancellation()
            guard accepting, transport === wire, milliseconds(since: request.began) <= 2000 else {
                throw Outcome.interrupted
            }
        }
        func read(_ property: PTPPropertyCode, bytes: Int) async throws -> UInt32 {
            try Task.checkCancellation()
            let data = try await session.readCameraProperty(property)
            guard data.count == bytes else { throw Outcome.blocked }
            return data.reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        func requireReady() async throws {
            try Task.checkCancellation()
            switch try await session.pollStillReleaseReadiness() {
            case .complete: break
            case .inProgress, .openShutterInProgress: throw Outcome.busy
            case .failed(let response): throw NativeCameraSessionError.operationRejected(.deviceReady, response)
            }
        }
        func waitForCompletion() async throws {
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(100))
                do { try await requireReady(); return }
                catch Outcome.busy { continue }
            }
            throw Outcome.unconfirmed
        }

        try checkFresh()
        if action == .movieStop {
            guard await wire.ownsMovie else { throw Outcome.blocked }
            try checkFresh()
            row.commandStartMS = milliseconds(since: request.began)
            try await session.stopRecording()
            row.ackMS = milliseconds(since: request.began)
            row.outcome = .complete
            return
        }
        guard !(await wire.recording) else { throw Outcome.blocked }
        let selector = UInt8(try await read(.liveViewSelector, bytes: 1))
        row.selector = selector
        guard selector <= 1 else { throw Outcome.blocked }
        let photo = selector == 0
        let aperture: PTPPropertyCode = photo ? .fNumber : .movieFNumber
        if action == .inspect || action == .release {
            if photo {
                row.drive = UInt16(try await read(.stillCaptureMode, bytes: 2))
                row.shutter = try await read(.stillShutterSpeed, bytes: 4)
            }
            if action == .inspect {
                row.before = UInt16(try await read(aperture, bytes: 2))
                row.outcome = .complete
                return
            }
        }
        // DeviceReady can report the previous drive's outOfFocus. For a
        // new tap, let OpenCine handle busy while moving the area instead.
        if action != .focus { try await requireReady() }
        try checkFresh()
        switch action {
        case .inspect, .movieStop: return
        case .release:
            guard ControlPolicy.single(selector: row.selector, drive: row.drive, shutter: row.shutter)
            else { throw Outcome.blocked }
            row.commandStartMS = milliseconds(since: request.began)
            try await session.initiateStillCapture(preserveFocus: row.preserveFocus == true)
            row.ackMS = milliseconds(since: request.began)
            if row.previewID == nil { try await waitForCompletion() }
        case .focus:
            guard let p = request.point, let lastFrame, milliseconds(since: lastFrame) < 1000,
                  request.grid == grid, touchEnabled else { throw Outcome.blocked }
            let value = UInt8(try await read(photo ? .stillFocusMode : .movieFocusMode, bytes: 1))
            let mode = photo ? PTPCameraPropertyDecoders.stillFocusModeD061(value)
                             : PTPCameraPropertyDecoders.movieFocusMode(value)
            guard ["AF-S","AF-C","AF-A","AF-F"].contains(mode) else { throw Outcome.blocked }
            row.afMode = mode
            try checkFresh()
            guard request.grid == grid, touchEnabled else { throw Outcome.blocked }
            // OpenCine converts magnified picture points to sensor coordinates.
            let previous = singleArea
            row.commandStartMS = milliseconds(since: request.began)
            try await session.changeAfArea(x: p.x, y: p.y)
            row.ackMS = milliseconds(since: request.began)
            if StillCapturePolicy.focusPointNeedsAutofocusDrive(focusMode: mode, photography: photo) {
                if photo, mode == "AF-S", row.afTap?.landscape == true, let previous,
                   let adjusted = try await correctedPosition(request, previous: previous, row: &row) {
                    try checkFresh()
                    do {
                        try await session.changeAfArea(x: adjusted.x, y: adjusted.y)
                        row.afCorrectionMS = milliseconds(since: request.began)
                    } catch NativeCameraSessionError.operationRejected(.changeAfArea, let response) {
                        // The original position was accepted. A refused fine
                        // adjustment must not suppress the requested AF drive.
                        row.afCorrectionResponse = response.rawValue
                    }
                }
                try checkFresh()
                guard request.grid == grid, touchEnabled, recording != true else { throw Outcome.blocked }
                row.afDriveStartMS = milliseconds(since: request.began)
                try await session.afDrive()
                row.afDriveMS = milliseconds(since: request.began)
            }
            row.outcome = .moved
            return
        case .movieStart:
            guard !photo, previewID != nil, let lastFrame, milliseconds(since: lastFrame) < 1000,
                  await wire.movieState == false,
                  try await read(.movieRecProhibitionCondition, bytes: 4) == 0 else { throw Outcome.blocked }
            try checkFresh()
            row.commandStartMS = milliseconds(since: request.began)
            try await session.startRecording()
            row.ackMS = milliseconds(since: request.began)
        case .aperture:
            let observation = await session.observeCameraPropertyDescriptor(aperture, valueByteCount: 2)
            guard let descriptor = observation.descriptor, descriptor.writable,
                  case .enumeration(let values) = descriptor.form else { throw Outcome.blocked }
            func scalar(_ bytes: [UInt8]) -> UInt16 { UInt16(bytes[0]) | UInt16(bytes[1]) << 8 }
            let original = scalar(descriptor.currentValue)
            row.before = original
            guard let next = ControlPolicy.nextAperture(original, options: values.map(scalar)),
                  try await read(aperture, bytes: 2) == original else { throw Outcome.blocked }
            try checkFresh()
            row.requested = next
            let value = Data([UInt8(truncatingIfNeeded: next), UInt8(next >> 8)])
            row.commandStartMS = milliseconds(since: request.began)
            try await session.writeCameraProperty(PTPCameraPropertyWrite(property: aperture, data: value))
            row.ackMS = milliseconds(since: request.began)
            row.readback = UInt16(try await read(aperture, bytes: 2))
            guard row.readback == next, try await read(.liveViewSelector, bytes: 1) == selector,
                  try await read(aperture, bytes: 2) == next else { throw Outcome.checkSetting }
            try Task.checkCancellation()
            try await session.writeCameraProperty(PTPCameraPropertyWrite(
                property: aperture, data: Data(descriptor.currentValue)))
            row.after = UInt16(try await read(aperture, bytes: 2))
            row.outcome = row.after == original ? .restored : .checkSetting
            return
        }
        row.outcome = .complete
    }

    private func save(_ row: ControlRecord) {
        history = Array(([row] + history).prefix(100))
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(history) else {
            historySaveFailed = true
            return
        }
        defaults.set(data, forKey: "controlHistory")
        historySaveFailed = defaults.data(forKey: "controlHistory") != data
    }

    func clear() {
        pendingOffset = nil
        history = []
        marker = nil
        historySaveFailed = false
        defaults.removeObject(forKey: "controlHistory")
    }
    var report: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return history.reversed().compactMap {
            try? String(decoding: encoder.encode($0), as: UTF8.self)
        }.joined(separator: "\n")
    }
}
