import Combine
import Foundation
import Darwin
import ImageIO
import OpenCineNikon
import UIKit

// Event counts are evidence, not a catalog. A pair can produce two
// ObjectAdded events and CaptureComplete can fire per destination.
struct CaptureSignals: Codable {
    var polling = false
    var additions = 0
    var duplicates = 0
    var missingHandle = 0
    var completions = 0
    var pushed = 0
    var polled = 0
    var firstMS: Int?
    var lastMS: Int?
}

struct PreviewRun: Codable {
    enum Result: String, Codable {
        case interrupted, stopped, background, disconnected, startFailed, lost, thermal, memory, battery
    }

    var run_id = UUID().uuidString
    var build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    var route: WiFiRoute
    var requestedSize: UInt8
    var requestedCompression: UInt8
    var acceptedSize: UInt8?
    var acceptedCompression: UInt8?
    var sample = PreviewSample()
    var width = 0
    var height = 0
    var dimensionChanges = 0
    var rotation = 0
    var recordingSeen = false
    var recordingAtStop = false
    var repeated = 0
    var unreadable = 0
    var restarts = 0
    var peakThermal = 0
    var initialMemoryMiB: Int?
    var peakMemoryMiB: Int?
    var finalMemoryMiB: Int?
    var cleanupConfirmed = false
    var result = Result.interrupted
    var mode: TestMode?
    var bodyAction: BodyAction?
    var sessionID: UUID?
    var startMS: Int?
    var loss: PreviewLoss?
    var trace: ControlTrail?
    var lastImageMS: Int?
    var layoutChanges: Int?
    var phoneLandscape: Bool?

    mutating func measureResources() {
        peakThermal = max(peakThermal, ProcessInfo.processInfo.thermalState.rawValue)
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        if status == KERN_SUCCESS {
            let current = Int(info.phys_footprint / 1_048_576)
            if initialMemoryMiB == nil { initialMemoryMiB = current }
            finalMemoryMiB = current
            peakMemoryMiB = max(peakMemoryMiB ?? 0, current)
        }
    }
}

struct PreviewPicture {
    let image: UIImage
    let grid: FocusGrid?
    var focus: PTPLiveViewFocusInfo?
    let sequence: Int
    let receivedMS: Int
}

private enum JPEGDecoder {
    // One awaited decode with bounded input, never an unbounded queue of frames.
    static func decode(_ jpeg: Data) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            autoreleasepool { () -> CGImage? in
                guard jpeg.count <= 8_388_608,
                      let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = props[kCGImagePropertyPixelWidth] as? Int,
                      let height = props[kCGImagePropertyPixelHeight] as? Int,
                      (1...4096).contains(width), (1...4096).contains(height),
                      width * height <= 4_194_304 else { return nil }
                let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                return CGImageSourceCreateImageAtIndex(source, 0, options)
            }
        }.value
    }
}

@MainActor
final class LivePreview: ObservableObject {
    enum Phase { case idle, opening, playing, restarting, stopping }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var current: PreviewRun?
    @Published private(set) var history: [PreviewRun]
    @Published private(set) var attached = false
    @Published private(set) var busy = false
    @Published var size: LiveViewStreamPreset {
        didSet { defaults.set(size.rawValue, forKey: "previewSize") }
    }
    @Published var compression: LiveViewQualityBias {
        didSet { defaults.set(compression.rawValue, forKey: "previewCompression") }
    }
    /// 400 ms was the 0.6.0 interval. ZR dropped some sounds in that build.
    @Published var fastPoll: Bool {
        didSet {
            defaults.set(fastPoll, forKey: "fastEventPoll")
            review.pollMS = idleInterval
        }
    }
    private var idleInterval: Int { fastPoll ? 400 : 750 }
    private(set) var picture: PreviewPicture?
    private var lastJPEG: Data?
    var redraw: (() -> Void)?
    var onLinkLost: ((PreviewLoss) -> Void)?
    @Published private(set) var signals = CaptureSignals()
    private var handles = Set<UInt32>()
    @Published private(set) var cards = CardAudit()
    @Published private(set) var scanning = false
    private var ledger = CardLedger()
    private var scan: Task<Void, Never>?
    private var nextScan = ContinuousClock.now
    private var wantedScan: ContinuousClock.Instant?
    private var idlePolling: Task<Void, Never>?
    private var poll: Task<Void, Never>?
    private var nextPoll = ContinuousClock.now
    var active: Bool { phase != .idle }

    let controls: CameraControls
    let review: ShotReview
    private let defaults: UserDefaults
    private var session: NativeCameraSession?
    private var transport: IdentifiedTransport?
    private var route = WiFiRoute.camera
    private var runtime: NikonMonitorRuntime?
    private var timer: Task<Void, Never>?
    private var cleanup: Task<Void, Never>?
    private var meter = PreviewMeter()
    private var run: PreviewRun?
    private var began = ContinuousClock.now
    private var savedIdleTimer = false
    private var savedBatteryMonitoring = false
    private var previousCheckpoint = 0

    init(defaults: UserDefaults) {
        controls = CameraControls(defaults: defaults)
        review = ShotReview(defaults: defaults)
        self.defaults = defaults
        fastPoll = defaults.bool(forKey: "fastEventPoll")
        size = LiveViewStreamPreset(rawValue: defaults.string(forKey: "previewSize") ?? "") ?? .balanced
        compression = LiveViewQualityBias(rawValue: defaults.string(forKey: "previewCompression") ?? "") ?? .balanced
        history = defaults.data(forKey: "previewHistory").flatMap {
            try? JSONDecoder().decode([PreviewRun].self, from: $0)
        } ?? []
    }

    func attach(_ session: NativeCameraSession, transport: IdentifiedTransport, route: WiFiRoute) {
        self.session = session
        self.transport = transport
        self.route = route
        controls.attach(session, transport, route)
        attached = true
        handles.removeAll()
        signals = CaptureSignals(polling: session.operationPolicy.supports(.getEventEx))
        nextPoll = .now
        ledger = CardLedger()
        cards = CardAudit()
        nextScan = .now
        wantedScan = nil
        review.pollMS = idleInterval
        review.attach(session, transport, route) { [weak self] in self?.linkIsFree == true }
        idlePolling = Task { [weak self] in
            while !Task.isCancelled {
                let pause = self?.idleInterval ?? 750
                do { try await Task.sleep(for: .milliseconds(pause)) } catch { return }
                if self?.active == false {
                    self?.pollIfDue()
                    self?.scanIfDue()
                    self?.review.pump()
                }
            }
        }
    }

    func receive(_ event: PTPEvent, pushed: Bool) {
        guard attached, let transport else { return }
        if event.inferredRecordState != nil { controls.updateMovie() }
        let ms = milliseconds(since: transport.connectedAt)
        switch event.eventCode {
        case .objectAdded:
            if let handle = event.parameters.first, handle != 0, handle != UInt32.max {
                if handles.insert(handle).inserted { signals.additions += 1 }
                else { signals.duplicates += 1 }
                ledger.announce(handle, at: ms)
                review.note(handle, at: ms, announced: true)
                cards = ledger.audit
            } else { signals.missingHandle += 1 }
        case .captureComplete: signals.completions += 1
        default: return
        }
        if pushed { signals.pushed += 1 } else { signals.polled += 1 }
        // Let a burst settle. The periodic listing still runs during a long one.
        wantedScan = .now + .milliseconds(1500)
        if signals.firstMS == nil { signals.firstMS = ms }
        signals.lastMS = ms
    }

    // One queue reader for this link. During LV only schedule it at a
    // frame boundary. Leave shutter, AF and movie commands first in line.
    private func pollIfDue() {
        guard attached, signals.polling, poll == nil, !controls.working,
              phase == .idle || phase == .playing, ContinuousClock.now >= nextPoll,
              let session, let transport else { return }
        poll = Task {
            defer { poll = nil }
            guard !Task.isCancelled, !controls.working else { return }
            let events = await session.pollDeviceEvents()
            let lost = await transport.eventPollLostLink
            let rtt = await transport.lastEventPollRTT ?? 0
            guard !Task.isCancelled, attached else { return }
            nextPoll = .now + .milliseconds(max(400, min(2000, rtt * 12)))
            if lost {
                onLinkLost?(.command)
                return
            }
            for event in events { receive(event, pushed: false) }
        }
    }

    func requestScan() {
        guard attached else { return }
        wantedScan = .now
        scanIfDue()
    }

    private var linkIsFree: Bool {
        attached && phase == .idle && !controls.working && controls.recording != true
    }

    // Stop between PTP transactions when a control, LV or movie needs the link.
    private func admitScan() throws {
        guard !Task.isCancelled, linkIsFree else { throw CancellationError() }
    }

    // Read-only listing, with LV off. Notifications can be lost, so a periodic
    // difference runs even when nothing was announced.
    private func scanIfDue() {
        let due = min(wantedScan ?? nextScan, nextScan)
        guard linkIsFree, scan == nil, ContinuousClock.now >= due,
              let session, let transport else { return }
        wantedScan = nil
        scanning = true
        scan = Task {
            defer {
                scan = nil
                scanning = false
            }
            do {
                let start = milliseconds(since: transport.connectedAt)
                let snapshot = try await session.mediaHandleSnapshot { [weak self] in
                    guard let self else { throw CancellationError() }
                    try await self.admitScan()
                }
                let failed = snapshot.failedStorages.subtracting(await transport.emptyStores)
                let complete = snapshot.storageListAuthoritative && failed.isEmpty
                try Task.checkCancellation()
                let end = milliseconds(since: transport.connectedAt)
                var listing: [UInt32: Set<UInt32>] = [:]
                for storage in snapshot.authoritativeStorages { listing[storage] = [] }
                for item in snapshot.handles { listing[item.storageID]?.insert(item.handle) }
                ledger.absorb(listing, complete: complete, startMS: start, endMS: end)
                cards = ledger.audit
                // Large cards take longer. Keep listings under about 5% of the time.
                let pause = max(complete ? 10_000 : 30_000, (end - start) * 20)
                nextScan = .now + .milliseconds(pause)
                // Already announced files are ignored here.
                for location in ledger.unread {
                    review.note(location.handle, at: end, announced: false)
                }
                for location in ledger.unread.prefix(50) {
                    try admitScan()
                    guard let info = try? await session.getObjectInfo(handle: location.handle) else { continue }
                    ledger.classify(location, as: CardLedger.kind(format: info.objectFormat, filename: info.filename))
                }
                cards = ledger.audit
            } catch {
                cards = ledger.audit
                wantedScan = .now
            }
        }
    }

    func detach(loss: PreviewLoss?) async {
        attached = false
        controls.stopWork()
        idlePolling?.cancel()
        idlePolling = nil
        poll?.cancel()
        scan?.cancel()
        if let loss, let transport, !active {
            controls.noteLoss(loss, trace: await transport.trace)
        }
        if let loss { run?.loss = loss }
        stop(.lost)
        await poll?.value
        await scan?.value
        await review.detach()
        await cleanup?.value
        handles.removeAll()
        await controls.drain()
        controls.detach()
        session = nil
        transport = nil
    }

    func start() {
        guard attached, !active, !controls.working, let session, let transport else { return }
        phase = .opening
        busy = false
        meter = PreviewMeter()
        began = .now
        previousCheckpoint = 0
        let demand = NikonPreviewDemand(mode: .picture, size: size.liveViewImageSize,
                                        compression: compression.liveViewImageCompression)
        run = PreviewRun(route: route, requestedSize: demand.size, requestedCompression: demand.compression)
        savedIdleTimer = UIApplication.shared.isIdleTimerDisabled
        if let id = run?.run_id { controls.beginPreview(id) }
        run?.mode = controls.mode
        run?.sessionID = transport.sessionID
        run?.startMS = milliseconds(since: transport.connectedAt)
        UIApplication.shared.isIdleTimerDisabled = true
        savedBatteryMonitoring = UIDevice.current.isBatteryMonitoringEnabled
        UIDevice.current.isBatteryMonitoringEnabled = true
        let engine = NikonMonitorRuntime(link: session, ownsLink: false)
        runtime = engine
        tick()
        guard phase == .opening else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                self?.tick()
            }
        }
        engine.startPreview(
            bootstrap: { await transport.preparePreview(session) },
            demand: { demand },
            consume: { [weak self] frame, _ in
                await self?.consume(frame) ?? false
            },
            safePoint: { [weak self] _, _ in
                await self?.controls.safePoint()
                self?.pollIfDue()
            },
            applied: { _ in }, resetCadence: {},
            health: { [weak self] health in
                if self?.busy != health.bodyBusy { self?.busy = health.bodyBusy }
            },
            event: { [weak self] event in
                guard let self else { return }
                switch event {
                case .opening: break
                case .restart:
                    run?.restarts += 1
                    phase = .restarting
                case .reconnect, .reconnectReady:
                    stop(.startFailed)
                case .recover(let reason):
                    let loss = PreviewLoss.classify(reason)
                    run?.loss = loss
                    stop(.lost)
                    onLinkLost?(loss)
                }
            })
    }

    private var elapsed: Int {
        let delta = began.duration(to: .now).components
        return Int(delta.seconds * 1000 + delta.attoseconds / 1_000_000_000_000_000)
    }

    private func consume(_ frame: PTPLiveViewFrame) async -> Bool {
        guard runtime != nil else { return false }
        let grid = controls.observeFrame(frame)
        let received = elapsed
        let sequence = meter.receive(at: received)
        if frame.isRecording == true { run?.recordingSeen = true }
        // Count repeated wire deliveries, but a cached JPEG is not a new
        // drawing. Let OpenCine's watchdog decide whether to restart.
        let rotation = Int(frame.rotation.displayDegreesClockwise)
        if run?.rotation == rotation, lastJPEG == frame.jpeg, picture?.grid == grid {
            run?.repeated += 1
            // AF metadata can change while the JPEG stays the same.
            if picture?.focus != frame.focus {
                picture?.focus = frame.focus
                if controls.touchEnabled { redraw?() }
            }
            return true
        }
        let decoded = await JPEGDecoder.decode(frame.jpeg)
        // No new runtime can start until retirement has drained this callback.
        guard runtime != nil else { return false }
        guard let decoded else {
            run?.unreadable += 1
            return false
        }
        let orientation: UIImage.Orientation
        switch frame.rotation {
        case .portraitGripDown: orientation = .right
        case .portraitGripUp: orientation = .left
        case .upsideDown: orientation = .down
        default: orientation = .up
        }
        if let previous = run, previous.width > 0,
           previous.width != decoded.width || previous.height != decoded.height {
            run?.dimensionChanges += 1
        }
        run?.width = decoded.width
        run?.height = decoded.height
        run?.rotation = rotation
        lastJPEG = frame.jpeg
        picture = PreviewPicture(image: UIImage(cgImage: decoded, scale: 1, orientation: orientation),
                                 grid: grid, focus: frame.focus, sequence: sequence, receivedMS: received)
        if phase != .playing { phase = .playing }
        redraw?()
        return true
    }

    func didDraw(_ frame: PreviewPicture) {
        guard runtime != nil, picture?.image === frame.image else { return }
        meter.draw(sequence: frame.sequence, receivedMS: frame.receivedMS, at: elapsed)
    }

    func layout(landscape: Bool) {
        guard active else { return }
        if let prior = run?.phoneLandscape, prior != landscape {
            let count = run?.layoutChanges ?? 0
            run?.layoutChanges = count + 1
        }
        run?.phoneLandscape = landscape
    }

    private func tick() {
        guard runtime != nil else { return }
        let time = elapsed
        run?.sample = meter.sample(at: time)
        run?.measureResources()
        current = run
        if time - previousCheckpoint >= 15_000, let run {
            previousCheckpoint = time
            store(run)
        }
        if ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
            stop(.thermal)
        } else if UIDevice.current.batteryState == .unplugged,
                  (0...0.05).contains(UIDevice.current.batteryLevel) {
            stop(.battery)
        }
    }

    func stop(_ reason: PreviewRun.Result = .stopped) {
        guard let runtime, let session, let transport, var finished = run else { return }
        phase = .stopping
        self.runtime = nil
        timer?.cancel()
        timer = nil
        UIApplication.shared.isIdleTimerDisabled = savedIdleTimer
        UIDevice.current.isBatteryMonitoringEnabled = savedBatteryMonitoring
        picture = nil
        lastJPEG = nil
        redraw?()
        busy = false
        finished.sample = meter.sample(at: elapsed)
        finished.measureResources()
        finished.bodyAction = controls.marker
        controls.stopWork()
        finished.result = reason
        current = finished
        store(finished)
        let retirement = runtime.stopPreview()
        cleanup = Task {
            await retirement?.value
            await controls.drain()
            let applied = await transport.applied
            finished.acceptedSize = applied[PTPPropertyCode.liveViewImageSize.rawValue]?.first
            finished.acceptedCompression = applied[PTPPropertyCode.liveViewImageCompression.rawValue]?.first
            finished.recordingAtStop = await transport.recording
            if reason != .lost && !finished.recordingAtStop {
                if await transport.previewStarted { await session.stopLiveView() }
                if !(await transport.previewStarted) {
                    finished.cleanupConfirmed = await transport.restorePreview(session)
                }
            }
            finished.trace = await transport.trace
            finished.lastImageMS = await transport.lastImageMS
            if let loss = finished.loss, let trace = finished.trace {
                controls.noteLoss(loss, trace: trace)
            }
            controls.endPreview()
            store(finished)
            current = finished
            run = nil
            cleanup = nil
            phase = .idle
        }
    }

    private func store(_ value: PreviewRun) {
        history = Array(([value] + history.filter { $0.run_id != value.run_id }).prefix(20))
        defaults.set(try? JSONEncoder().encode(history), forKey: "previewHistory")
    }

    func clearHistory() {
        guard !active else { return }
        current = nil
        history = []
        defaults.removeObject(forKey: "previewHistory")
    }

    var report: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return history.reversed().compactMap {
            try? String(decoding: encoder.encode($0), as: UTF8.self)
        }.joined(separator: "\n")
    }
}
