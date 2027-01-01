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
        case pairing, verification, reconnect, recovery
    }
    let id: UUID
    let date: Date
    let route: WiFiRoute
    let kind: Kind
    let elapsedMS: Int
    let approvalMS: Int
    let outcome: String
    let stage: LinkStage?

    enum CodingKeys: String, CodingKey {
        case id = "run_id"
        case date, route, kind, elapsedMS, approvalMS, outcome, stage
    }
}

@MainActor
final class ConnectionModel: ObservableObject {
    enum Phase: Equatable {
        case idle, searching, connecting, approval(String?), restarting, reading
        case ready(CameraInfo), closing, failed(LinkFailure)

        var canStart: Bool {
            switch self {
            case .idle, .failed: return true
            default: return false
            }
        }
    }

    @Published var host: String
    @Published var route: WiFiRoute {
        didSet {
            if oldValue != route { search = nil; host = "" }
        }
    }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var search: CameraSearch?
    @Published private(set) var profile: CameraProfile?
    @Published private(set) var attempts: [ConnectionAttempt]
    private let camera: WiFiCamera
    private let defaults: UserDefaults
    private let guid: Data
    private let restartDelay: Duration
    private let timeout: Duration
    private var operation: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var approval: CheckedContinuation<Bool, Never>?
    private var approvalMS = 0
    private var stopReason: LinkFailure?
    private var resumeOnActive = false
    private var background = false

    init(defaults: UserDefaults = .standard, camera: WiFiCamera = WiFiCamera(),
         restartDelay: Duration = .seconds(5), timeout: Duration = .seconds(60)) {
        self.defaults = defaults
        self.camera = camera
        self.restartDelay = restartDelay
        self.timeout = timeout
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
        operation = Task {
            let result = await WiFiCamera.discover(route: route)
            if !Task.isCancelled { search = result }
            finish(.idle)
        }
    }

    func connect() {
        guard phase.canStart, !background, let address = CameraCandidate.localAddress(host) else { return }
        host = address
        let kind: ConnectionAttempt.Kind = profile == nil ? .pairing :
            (profile?.verified == true ? .reconnect : .verification)
        start(address, route: route, kind: kind)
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
            let result = try await camera.open(host: address, guid: guid, expected: profile?.body) {
                [weak self] pin in
                await self?.requestApproval(pin) ?? false
            }
            switch result {
            case .paired(let body):
                try Task.checkCancellation()
                save(CameraProfile(host: address, route: route, body: body, verified: false))
                timer?.cancel()
                record(kind, route, date, began, "confirmed")
                // A camera AP restarts after the operator finishes the wizard
                // on the body. A fixed delay cannot establish Wi-Fi membership.
                if route == .camera {
                    finish(.idle)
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
            case .connected(let session):
                link = session
                try Task.checkCancellation()
                phase = .reading
                let snapshot = try await WiFiCamera.snapshot(session)
                try Task.checkCancellation()
                guard let body = profile?.body else { throw LinkFailure.noIdentity }
                save(CameraProfile(host: address, route: route, body: body, verified: true))
                timer?.cancel()
                record(kind, route, date, began, "ready")
                phase = .ready(snapshot)
                await monitor(session, address: address, route: route, mayRecover: kind != .recovery)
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

    // Drain the event socket so that the SDK can answer camera liveness probes.
    // GetEventEx is reserved for the single capture-event owner in M0-5.
    private func monitor(_ session: NativeCameraSession, address: String,
                         route: WiFiRoute, mayRecover: Bool) async {
        while !Task.isCancelled {
            do { _ = try await session.nextEvent() }
            catch NativeCameraSessionError.timeout { continue }
            catch { break }
        }
        phase = .closing
        await shutdown(session)
        if mayRecover && !Task.isCancelled && !background {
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
        timer?.cancel()
        operation.cancel()
        respond(false)
    }

    func setBackground(_ value: Bool) {
        background = value
        if value {
            search = nil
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
        profile = nil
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
                        _ began: ContinuousClock.Instant, _ outcome: String, stage: LinkStage? = nil) {
        let attempt = ConnectionAttempt(id: UUID(), date: date, route: route, kind: kind,
                                        elapsedMS: Self.elapsed(began), approvalMS: approvalMS, outcome: outcome,
                                        stage: stage)
        attempts = Array(([attempt] + attempts).prefix(100))
        defaults.set(try? JSONEncoder().encode(attempts), forKey: "wifiAttempts")
    }

    func clearAttempts() {
        attempts = []
        defaults.removeObject(forKey: "wifiAttempts")
    }

    var report: String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return attempts.reversed().compactMap { attempt in
            try? String(decoding: encoder.encode(attempt), as: UTF8.self)
        }.joined(separator: "\n")
    }
}
