import Foundation
import Combine
import OpenCineNikon

enum WiFiRoute: String, Codable, CaseIterable {
    case camera = "カメラ AP"
    case router = "ルーター"
    case hotspot = "iPhone 共有"
}

struct CameraProfile: Codable {
    let host: String
    let route: WiFiRoute
    let body: Data
    let verified: Bool
}

/// Deliberately closed fields. Never export the host, PIN, camera name, body key or SDK errors.
struct ConnectionAttempt: Identifiable, Codable {
    enum Kind: String, Codable {
        case discovery, pairing, restore, apReturn, verification, reconnect, recovery
    }
    let id: UUID
    let date: Date
    let route: WiFiRoute
    let kind: Kind
    let elapsedMS: Int
    let approvalMS: Int
    let outcome: String
    let stage: LinkStage?
    var sessionID: UUID?
    var loss: PreviewLoss?
    var endMS: Int?
    var wifi: WiFiObservation.Sample?
    var signals: CaptureSignals?
    var cards: CardAudit?
    var lastEventPollMS: Int?
    var lastEventPollRTT: Int?

    enum CodingKeys: String, CodingKey {
        case id = "run_id"
        case date, route, kind, elapsedMS, approvalMS, outcome, stage
        case sessionID, loss, endMS, wifi, signals, cards, lastEventPollMS, lastEventPollRTT
    }
}

@MainActor
final class ConnectionModel: ObservableObject {
    enum Phase: Equatable {
        case idle, searching, connecting, approval(String?), restarting, reading
        case waitingForAP(Bool), ready(CameraInfo), closing, failed(LinkFailure)

        var canStart: Bool {
            switch self {
            case .idle, .failed: return true
            default: return false
            }
        }
    }

    @Published var host: String
    @Published var useExistingSetup = false {
        didSet {
            if useExistingSetup != oldValue {
                search = nil
                if phase.canStart { phase = .idle }
            }
        }
    }
    @Published var route: WiFiRoute {
        didSet {
            if oldValue != route { useExistingSetup = false; search = nil; host = "" }
        }
    }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var search: CameraSearch?
    @Published private(set) var profile: CameraProfile?
    @Published private(set) var attempts: [ConnectionAttempt]
    let preview: LivePreview
    private let camera: WiFiCamera
    private let defaults: UserDefaults
    private let guid: Data
    private let restartDelay: Duration
    private let timeout: Duration
    private let network: CameraNetwork
    private var verifyRequested = false
    private var operation: Task<Void, Never>?
    private var eventReader: Task<Void, Never>?
    private var linkLoss: PreviewLoss?
    private var timer: Task<Void, Never>?
    private var approval: CheckedContinuation<Bool, Never>?
    private var approvalMS = 0
    private var stopReason: LinkFailure?
    private var resumeOnActive = false
    private var background = false

    init(defaults: UserDefaults = .standard, camera: WiFiCamera = WiFiCamera(),
         restartDelay: Duration = .seconds(5), timeout: Duration = .seconds(60),
         network: CameraNetwork = CameraNetwork()) {
        self.defaults = defaults
        preview = LivePreview(defaults: defaults)
        self.camera = camera
        self.restartDelay = restartDelay
        self.timeout = timeout
        self.network = network
        guid = PTPIPInitiator.resolvedAppGUID(persistedGUID: defaults.data(forKey: "initiator"))
        defaults.set(guid, forKey: "initiator")
        let saved = defaults.data(forKey: "zrProfile").flatMap {
            try? JSONDecoder().decode(CameraProfile.self, from: $0)
        }
        profile = saved
        host = saved?.host ?? ""
        route = saved?.route ?? .camera
        attempts = defaults.data(forKey: "wifiAttempts").flatMap {
            try? JSONDecoder().decode([ConnectionAttempt].self, from: $0)
        } ?? []
    }

    func discover() {
        guard phase.canStart, !background else { return }
        search = nil
        phase = .searching
        let route = self.route
        let preferred = profile?.route == route ? profile?.host : nil
        approvalMS = 0
        operation = Task {
            let began = ContinuousClock.now
            let date = Date()
            let result = await network.find(route, preferred)
            guard !Task.isCancelled, !background else { finish(.idle); return }
            record(.discovery, route, date, began, result.status.rawValue)
            if route == .camera, result.rows.count == 1,
               let address = CameraCandidate.localAddress(result.rows[0].host) {
                host = address
                start(address, route: route, kind: nextKind)
                return
            }
            search = result
            finish(.idle)
        }
    }

    func connect() {
        guard phase.canStart, !background, let address = CameraCandidate.localAddress(host) else { return }
        host = address
        start(address, route: route, kind: nextKind)
    }

    private var nextKind: ConnectionAttempt.Kind {
        if let profile { return profile.verified ? .reconnect : .verification }
        return route == .camera && useExistingSetup ? .restore : .pairing
    }

    private func start(_ address: String, route: WiFiRoute, kind: ConnectionAttempt.Kind) {
        phase = .connecting
        search = nil
        operation = Task {
            await run(address, route: route, kind: kind)
        }
    }

    private func run(_ address: String, route: WiFiRoute, kind: ConnectionAttempt.Kind) async {
        let began = ContinuousClock.now
        let date = Date()
        approvalMS = 0
        timer = Task {
            do { try await Task.sleep(for: timeout) } catch { return }
            stop(.timeout)
        }
        var link: NativeCameraSession?
        do {
            try Task.checkCancellation()
            let intent: WiFiCamera.Intent
            if let profile {
                intent = .registered(profile.body)
            } else if kind == .restore && route == .camera {
                intent = .restore
            } else {
                intent = .pair
            }
            let result = try await open(address, intent: intent)
            switch result {
            case .paired(let body):
                try Task.checkCancellation()
                save(CameraProfile(host: address, route: route, body: body, verified: false))
                timer?.cancel()
                record(kind, route, date, began, "confirmed")
                if route == .camera {
                    await waitForAP(address)
                    return
                }
                phase = .restarting
                do { try await Task.sleep(for: restartDelay) } catch {
                    finish(.idle)
                    return
                }
                guard !Task.isCancelled else { finish(.idle); return }
                start(address, route: route, kind: .verification)
                return
            case .connected(let session, let transport, let body):
                link = session
                try Task.checkCancellation()
                phase = .reading
                let snapshot = try await WiFiCamera.snapshot(session)
                try Task.checkCancellation()
                save(CameraProfile(host: address, route: route, body: body, verified: true))
                timer?.cancel()
                record(kind, route, date, began, "ready", sessionID: transport.sessionID)
                preview.attach(session, transport: transport, route: route)
                phase = .ready(snapshot)
                await monitor(session, transport, address: address, route: route,
                              mayRecover: kind != .recovery)
            }
        } catch {
            timer?.cancel()
            if let link { await shutdown(link) }
            let reason = stopReason ?? LinkFailure.classify(error)
            let stage = (error as? LinkIssue)?.stage ?? (link == nil ? .handshake : .snapshot)
            record(kind, route, date, began, reason.rawValue, stage: stage)
            finish(reason == .cancelled ? .idle : .failed(reason))
        }
    }

    private func open(_ address: String, intent: WiFiCamera.Intent) async throws -> WiFiCamera.Result {
        let approve: WiFiCamera.Approval = { [weak self] pin in
            await self?.requestApproval(pin) ?? false
        }
        do {
            return try await camera.open(host: address, guid: guid, intent: intent, approve: approve)
        } catch {
            guard case .registered = intent, !Task.isCancelled else { throw error }
            let delay: Duration
            switch LinkFailure.classify(error) {
            case .busy: delay = restartDelay
            case .network, .timeout, .dropped, .notListening: delay = network.interval
            default: throw error
            }
            try await Task.sleep(for: delay)
            try Task.checkCancellation()
            return try await camera.open(host: address, guid: guid, intent: intent, approve: approve)
        }
    }

    func verifyNow() {
        if case .waitingForAP = phase { verifyRequested = true }
    }

    // ConfirmPairing proves the old endpoint was up. Wait for it to stop
    // answering and come back before sending another PTP/IP Init.
    private func waitForAP(_ address: String) async {
        let began = ContinuousClock.now
        let date = Date()
        let deadline = began + network.limit
        approvalMS = 0
        verifyRequested = false
        var wentAway = false
        phase = .waitingForAP(false)
        while !Task.isCancelled && ContinuousClock.now < deadline {
            if !background {
                let reply = await network.probe(address)
                guard !Task.isCancelled, ContinuousClock.now < deadline else { break }
                if !background {
                    switch reply {
                    case .denied:
                        record(.apReturn, .camera, date, began, LinkFailure.permission.rawValue, stage: .restart)
                        finish(.failed(.permission))
                        return
                    case .refused, .noNetwork, .noRoute, .timeout:
                        wentAway = true
                        phase = .waitingForAP(true)
                    default: break
                    }
                    if verifyRequested || (wentAway && reply == .open) {
                        record(.apReturn, .camera, date, began, verifyRequested ? "manual" : "returned")
                        start(address, route: .camera, kind: .verification)
                        return
                    }
                }
            }
            do { try await Task.sleep(for: network.interval) } catch { break }
        }
        let reason: LinkFailure = Task.isCancelled ? .cancelled : .restartTimeout
        record(.apReturn, .camera, date, began, reason.rawValue, stage: .restart)
        finish(Task.isCancelled ? .idle : .failed(reason))
    }

    // Drain the event socket so that the SDK can answer camera liveness probes.
    // LivePreview owns the separate GetEventEx queue for this connection.
    private func monitor(_ session: NativeCameraSession, _ wire: IdentifiedTransport,
                         address: String, route: WiFiRoute, mayRecover: Bool) async {
        let readyAt = ContinuousClock.now
        let wifi = WiFiObservation()
        wifi.start(since: wire.connectedAt)
        linkLoss = nil
        // Interrupt only the blocking event read on a command failure. The
        // connection owner must stay alive to drain the link and recover.
        preview.onLinkLost = { [weak self] loss in
            guard let self, linkLoss == nil, stopReason == nil else { return }
            linkLoss = loss
            eventReader?.cancel()
        }
        let reader = Task {
            while !Task.isCancelled {
                do {
                    let event = try await session.nextEvent()
                    guard !Task.isCancelled else { return }
                    preview.receive(event, pushed: true)
                } catch NativeCameraSessionError.timeout { continue }
                catch {
                    if !Task.isCancelled { linkLoss = .event }
                    return
                }
            }
        }
        eventReader = reader
        await reader.value
        eventReader = nil
        preview.onLinkLost = nil
        wifi.stop()
        let stable = milliseconds(since: readyAt) >= 60_000
        let endMS = milliseconds(since: wire.connectedAt)
        let loss = linkLoss
        phase = .closing
        await preview.detach(loss: loss)
        let lastPoll = await wire.lastEventPollMS
        let rtt = await wire.lastEventPollRTT
        if let index = attempts.firstIndex(where: { $0.sessionID == wire.sessionID }) {
            var row = attempts[index]
            row.loss = loss
            row.endMS = endMS
            row.wifi = wifi.sample
            row.signals = preview.signals
            row.cards = preview.cards
            row.lastEventPollMS = lastPoll
            row.lastEventPollRTT = rtt
            attempts[index] = row
            defaults.set(try? JSONEncoder().encode(attempts), forKey: "wifiAttempts")
        }
        await shutdown(session)
        // Never retry a capture. Resume in Tether with LV off. A second
        // immediate drop requires operator input to avoid a reconnect loop.
        if loss != nil, !Task.isCancelled, !background,
           mayRecover || stable {
            phase = .restarting
            do { try await Task.sleep(for: restartDelay) } catch { finish(.idle); return }
            if !Task.isCancelled {
                start(address, route: route, kind: .recovery)
                return
            }
        }
        finish(Task.isCancelled ? .idle : .failed(.dropped))
    }

    private func shutdown(_ session: NativeCameraSession) async {
        // CloseSession must run even if the previous read task was cancelled.
        await Task { await session.shutdown() }.value
    }

    private func requestApproval(_ pin: String?) async -> Bool {
        guard !Task.isCancelled, phase == .connecting, approval == nil else { return false }
        let began = ContinuousClock.now
        phase = .approval(pin)
        let accepted = await withCheckedContinuation { approval = $0 }
        approvalMS = Self.elapsed(began)
        return accepted && !Task.isCancelled
    }

    func respond(_ accept: Bool) {
        guard let pending = approval else { return }
        approval = nil
        if case .approval = phase { phase = .connecting }
        pending.resume(returning: accept)
    }

    func disconnect() {
        resumeOnActive = false
        stop(.cancelled)
    }

    private func stop(_ reason: LinkFailure) {
        guard let operation, stopReason == nil else { return }
        stopReason = reason
        phase = .closing
        preview.controls.stopWork()
        preview.stop(background ? .background : .disconnected)
        timer?.cancel()
        operation.cancel()
        eventReader?.cancel()
        respond(false)
    }

    func setBackground(_ value: Bool) {
        background = value
        if value {
            search = nil
            if case .waitingForAP = phase { return }
            if case .ready = phase { resumeOnActive = true }
            if phase == .restarting { resumeOnActive = true }
            stop(.cancelled)
        } else {
            resumeIfNeeded()
        }
    }

    private func resumeIfNeeded() {
        guard resumeOnActive, !background, operation == nil, let profile else { return }
        resumeOnActive = false
        start(profile.host, route: profile.route, kind: .recovery)
    }

    private func finish(_ next: Phase) {
        timer?.cancel()
        timer = nil
        operation = nil
        stopReason = nil
        phase = next
        resumeIfNeeded()
    }

    private func save(_ value: CameraProfile) {
        profile = value
        defaults.set(try? JSONEncoder().encode(value), forKey: "zrProfile")
    }

    func forget() {
        guard phase.canStart else { return }
        defaults.removeObject(forKey: "zrProfile")
        preview.clearHistory()
        preview.controls.clear()
        preview.review.clearHistory()
        profile = nil
        useExistingSetup = false
        host = ""
        search = nil
        phase = .idle
        clearAttempts()
    }

    private static func elapsed(_ start: ContinuousClock.Instant) -> Int {
        let d = start.duration(to: .now).components
        return Int(d.seconds * 1000 + d.attoseconds / 1_000_000_000_000_000)
    }

    private func record(_ kind: ConnectionAttempt.Kind, _ route: WiFiRoute, _ date: Date,
                        _ began: ContinuousClock.Instant, _ outcome: String, stage: LinkStage? = nil,
                        sessionID: UUID? = nil) {
        let attempt = ConnectionAttempt(id: UUID(), date: date, route: route, kind: kind,
                                        elapsedMS: Self.elapsed(began), approvalMS: approvalMS, outcome: outcome,
                                        stage: stage, sessionID: sessionID)
        attempts = Array(([attempt] + attempts).prefix(100))
        defaults.set(try? JSONEncoder().encode(attempts), forKey: "wifiAttempts")
    }

    // Keep the row of a live connection. Its loss and counts are added at the end.
    func clearAttempts() {
        attempts = preview.attached ? Array(attempts.prefix(1)) : []
        if attempts.isEmpty { defaults.removeObject(forKey: "wifiAttempts") }
        else { defaults.set(try? JSONEncoder().encode(attempts), forKey: "wifiAttempts") }
    }

    var reports: [(kind: ReportFile.Kind, contents: String)] {
        [(.wifi, report), (.controls, preview.controls.report),
         (.liveView, preview.report), (.review, preview.review.report)]
    }

    /// Test records only. The registration and settings stay.
    func clearReports() {
        guard !preview.active, !preview.controls.working else { return }
        preview.clearHistory()
        preview.controls.clear()
        preview.review.clearHistory()
        clearAttempts()
    }

    var report: String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return attempts.reversed().compactMap { stored in
            var attempt = stored
            if attempt.sessionID != nil, attempt.endMS == nil, preview.attached,
               attempt.id == attempts.first?.id {
                attempt.signals = preview.signals
                attempt.cards = preview.cards
            }
            return try? String(decoding: encoder.encode(attempt), as: UTF8.self)
        }.joined(separator: "\n")
    }
}
