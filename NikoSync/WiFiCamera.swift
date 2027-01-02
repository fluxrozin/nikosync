import CryptoKit
import Darwin
import Foundation
import Network
import OpenCineNikon

struct CameraCandidate: Identifiable, Equatable {
    let host: String
    let name: String
    var id: String { host }

    // Only local, unambiguous numeric IPv4 endpoints are eligible.
    static func localAddress(_ input: String) -> String? {
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let octets = address.split(separator: ".", omittingEmptySubsequences: false)
        let bytes = octets.compactMap { UInt8($0) }
        guard bytes.count == 4, bytes.map({ String($0) }).joined(separator: ".") == address,
              bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1]))
                || (bytes[0] == 192 && bytes[1] == 168) || (bytes[0] == 169 && bytes[1] == 254)
        else { return nil }
        return address
    }
}

struct CameraAP: Equatable {
    let address: String
    let mask: String
    let gateway: String?

    // Stay inside the actual prefix, capped at the phone's own /24. A camera
    // network may omit its default route because it provides no Internet.
    var hosts: [String] {
        guard CameraDiscovery.isPrivateIPv4(address),
              let prefix = SubnetScanPlan.prefixLength(netmask: mask), (1...30).contains(prefix),
              let last = address.split(separator: ".").last.flatMap({ Int($0) }),
              let base = CameraDiscovery.subnetBase(for: address) else { return [] }
        let size = 1 << (32 - max(prefix, 24))
        let network = last / size * size
        return ((network + 1)..<(network + size - 1)).compactMap {
            $0 == last ? nil : "\(base).\($0)"
        }
    }
}

struct CameraSearch {
    enum Status: String { case bonjour, responder, noBonjour, noWiFi, denied, unanswered, interrupted }
    let status: Status
    var rows: [CameraCandidate] = []

    static func resolve(_ cameras: [DiscoveredCamera], route: WiFiRoute, preferred: String? = nil,
                        wifi: () -> CameraAP?,
                        check: ([String]) async -> [String: HostProbeVerdict]) async -> Self {
        let held = Set(cameras.filter(\.isHeldByAnotherDevice).map(\.ip))
        var seen = held
        let rows = cameras.compactMap { camera -> CameraCandidate? in
            guard let host = CameraCandidate.localAddress(camera.ip),
                  seen.insert(host).inserted else { return nil }
            return CameraCandidate(host: host, name: camera.name ?? "PTP/IP")
        }
        guard rows.isEmpty else { return Self(status: .bonjour, rows: rows) }
        guard route == .camera else { return Self(status: .noBonjour) }
        guard let link = wifi(), !link.hosts.isEmpty else { return Self(status: .noWiFi) }

        // A network address alone is never a discovery. Check known endpoints
        // first, then the remaining on-link hosts. Identity is read in the
        // actual session, avoiding a second Init on the camera's pairing screen.
        var pending = link.hosts.filter { !held.contains($0) }
        var priority: [String] = []
        for host in [preferred, link.gateway].compactMap({ $0 }) where pending.contains(host) {
            priority.append(host)
            pending.removeAll { $0 == host }
        }
        while !priority.isEmpty || !pending.isEmpty {
            let batch: [String]
            if priority.isEmpty {
                batch = Array(pending.prefix(32))
                pending.removeFirst(batch.count)
            } else {
                batch = [priority.removeFirst()]
            }
            guard !Task.isCancelled, wifi() == link else { return Self(status: .interrupted) }
            let replies = await check(batch)
            guard !Task.isCancelled, wifi() == link else { return Self(status: .interrupted) }
            let hits = batch.filter { replies[$0] == .open }
            if !hits.isEmpty {
                return Self(status: .responder, rows: hits.map {
                    CameraCandidate(host: $0, name: "PTP/IP 候補（機種未確認）")
                })
            }
            if replies.values.contains(.denied) { return Self(status: .denied) }
        }
        return Self(status: .unanswered)
    }
}

private extension CameraAP {
    static func current(_ path: NWPath) -> Self? {
        let names = Set(path.availableInterfaces.filter { $0.type == .wifi }.map(\.name))
        let gateway = path.gateways.compactMap { endpoint -> String? in
            guard case .hostPort(.ipv4(let ip), _) = endpoint else { return nil }
            return ip.rawValue.map { String($0) }.joined(separator: ".")
        }.first

        // The SDK's private-address filter also rejects 255.x netmasks.
        // Read the Wi-Fi address and mask together to honor small AP networks.
        func ipv4(_ socket: UnsafeMutablePointer<sockaddr>?) -> String? {
            guard let socket else { return nil }
            var value = UnsafeRawPointer(socket).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &value, &buffer, socklen_t(buffer.count)) != nil else { return nil }
            return String(cString: buffer)
        }
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(first) }
        var cursor = list
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            let name = String(cString: item.ifa_name)
            // A manually joined, Internet-less AP can have no usable default
            // path. Still check the iPhone's active Wi-Fi interface.
            guard names.contains(name) || (names.isEmpty && name == "en0"),
                  item.ifa_flags & UInt32(IFF_UP) != 0,
                  item.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET),
                  let address = ipv4(item.ifa_addr), CameraDiscovery.isPrivateIPv4(address),
                  let mask = ipv4(item.ifa_netmask) else { continue }
            return Self(address: address, mask: mask, gateway: gateway)
        }
        return nil
    }
}

// An Internet-less AP may have an unsatisfied system path even while
// camera traffic works. Observe the local interface, never gate on it.
@MainActor
final class WiFiObservation {
    struct Sample: Codable {
        var hasLocalIPv4: Bool?
        var changes = 0
        var lastChangeMS: Int?
    }

    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var previous: CameraAP?
    private(set) var sample = Sample()

    func start(since connected: ContinuousClock.Instant) {
        monitor.pathUpdateHandler = { [weak self] path in
            let link = CameraAP.current(path)
            let ms = milliseconds(since: connected)
            Task { @MainActor in self?.observe(link, at: ms) }
        }
        monitor.start(queue: DispatchQueue(label: "NikoSync.Link"))
    }

    func observe(_ link: CameraAP?, at ms: Int) {
        if sample.hasLocalIPv4 != nil, previous != link {
            sample.changes += 1
            sample.lastChangeMS = ms
        }
        previous = link
        sample.hasLocalIPv4 = link != nil
    }

    func stop() { monitor.cancel() }
}

struct CameraInfo: Equatable {
    struct Card: Identifiable, Equatable {
        let id: UInt32
        let free: UInt64?
        let frames: Int?
    }
    let model: String
    let firmware: String
    let properties: Int
    let vendorProperties: Int
    let battery: Int?
    let cards: [Card]
}

enum LinkStage: String, Codable {
    case restart, handshake, session, identity, challenge, confirmation, control, snapshot
}

struct LinkIssue: Error {
    let stage: LinkStage
    let failure: LinkFailure
}

enum LinkFailure: String, Error {
    case permission, busy, recording, rejected, noChallenge, noIdentity, wrongBody
    case unsupported, asleep, timeout, network, dropped, cancelled
    case notListening, profileRequired, handshakeRejected
    case restartTimeout

    static func classify(_ error: Error) -> LinkFailure {
        if let issue = error as? LinkIssue { return issue.failure }
        if let failure = error as? LinkFailure { return failure }
        if error is CancellationError { return .cancelled }
        if error is NikonBodyWake.SilentError { return .asleep }
        guard let native = error as? NativeCameraSessionError else { return .network }
        switch native {
        case .localNetworkPermissionDenied: return .permission
        case .connectionFailed(let message) where message.contains("iOS denied"): return .permission
        // Pinned PTPIPTransport maps ECONNREFUSED to this prefix. Never store
        // the full diagnostic: it contains the endpoint.
        case .connectionFailed(let message) where message.hasPrefix("No PTP-IP service answered at "):
            return .notListening
        case .initFailed(.busy), .operationRejected(_, .deviceBusy),
             .operationRejected(_, .sessionAlreadyOpen): return .busy
        case .cameraRecording: return .recording
        case .pairingChallengeUnavailable: return .noChallenge
        case .savedProfileRequired: return .profileRequired
        case .initFailed: return .handshakeRejected
        case .pairingRejected,
             .operationRejected(_, .accessDenied), .operationRejected(.confirmPairing, _): return .rejected
        case .timeout: return .timeout
        case .connectionClosed: return .dropped
        default: return .network
        }
    }
}

// A successful ConfirmPairing ends the temporary connection. Do not send the
// normal app-control switch on this socket while the camera AP is restarting.
private struct PairingComplete: Error {
    let body: Data
}

/// NativeCameraSession probes GetDeviceInfo before switching control mode, but
/// tolerates a failed probe. Fail closed here, *before* sending any control write.
actor IdentifiedTransport: CameraTransport {
    nonisolated let kind = CameraTransportKind.ptpIP
    private let base: any CameraTransport
    private let intent: WiFiCamera.Intent
    private(set) var body: Data?
    private var identityFailure = LinkFailure.noIdentity
    private var supportsPairing = false
    private var opened = false
    private(set) var stage = LinkStage.session
    private(set) var previewStarted = false
    private var recordingEvent = false
    private var recordingHeader = false
    private var recordingQueue = false
    private var recordingKnown = false
    private var startedHere = false
    private var awaitingStart = false
    private(set) var trace = ControlTrail()
    nonisolated let connectedAt = ContinuousClock.now
    nonisolated let sessionID = UUID()
    private var clockMS: Int { milliseconds(since: connectedAt) }
    private(set) var lastImageMS: Int?
    private(set) var eventPollLostLink = false
    /// Storage IDs the body lists but answers as holding no card. ZR reports
    /// such IDs on every listing. Busy or failed replies never belong here.
    private(set) var emptyStores = Set<UInt32>()
    private(set) var lastEventPollMS: Int?
    private(set) var lastEventPollRTT: Int?
    var movieState: Bool? { recording ? true : (recordingKnown ? false : nil) }
    var ownsMovie: Bool { startedHere && (recordingHeader || recordingEvent) }

    private func failure(_ error: Error, operation: PTPOperationCode?) {
        let event = operation == nil
        let kind: ControlTrail.Kind
        switch error {
        case is CancellationError: return
        case NativeCameraSessionError.connectionClosed: kind = event ? .eventClosed : .commandClosed
        case NativeCameraSessionError.timeout:
            if event { return } // Idle event reads time out normally.
            kind = .commandTimeout
        case NativeCameraSessionError.connectionFailed, is POSIXError:
            kind = event ? .eventNetwork : .commandNetwork
        case NativeCameraSessionError.invalidPacketLength, NativeCameraSessionError.unexpectedPacket:
            kind = event ? .eventPacket : .commandPacket
        default: kind = event ? .eventOther : .commandOther
        }
        trace.note(kind, at: clockMS, code: operation?.rawValue)
    }

    var recording: Bool { recordingEvent || recordingHeader || recordingQueue || awaitingStart }
    private var originals: [UInt32: Data] = [:]
    private(set) var applied: [UInt32: Data] = [:]
    private static let previewKeys: [PTPPropertyCode] = [.liveViewImageSize, .liveViewImageCompression]

    func preparePreview(_ session: NativeCameraSession) async {
        originals.removeAll()
        applied.removeAll()
        for key in Self.previewKeys {
            if let data = try? await session.readCameraProperty(key), data.count == 1 {
                originals[key.rawValue] = data
            }
        }
    }

    // Leave camera-side changes alone, including changes made during a test.
    func restorePreview(_ session: NativeCameraSession) async -> Bool {
        var restored = true
        for key in Self.previewKeys {
            guard let original = originals[key.rawValue], let sent = applied[key.rawValue],
                  sent != original else { continue }
            do {
                guard try await session.readCameraProperty(key) == sent else { continue }
                try await session.writeCameraProperty(PTPCameraPropertyWrite(property: key, data: original))
            } catch { restored = false }
        }
        return restored
    }

    init(_ base: any CameraTransport, intent: WiFiCamera.Intent) {
        self.base = base
        self.intent = intent
    }

    nonisolated func close() { base.close() }
    nonisolated func nextEvent() async throws -> PTPEvent {
        do {
            let event = try await base.nextEvent()
            await observe(event.eventCode)
            return event
        } catch {
            // The SDK interrupts a cancelled event read with shutdown().
            // Its resulting EOF is not a second camera-side failure.
            if Task.isCancelled { await noteReaderCancellation() }
            else { await failure(error, operation: nil) }
            throw error
        }
    }

    private func noteReaderCancellation() {
        trace.note(.readerCancelled, at: clockMS)
    }

    private func observe(_ code: PTPEventCode) {
        trace.note(.event, at: clockMS, code: code.rawValue)
        switch code {
        case .movieRecordStarted:
            recordingEvent = true
            recordingKnown = true
            awaitingStart = false
        case .movieRecordComplete, .movieRecordInterrupted:
            recordingEvent = false
            recordingHeader = false
            recordingKnown = true
            startedHere = false
            awaitingStart = false
        default: break
        }
    }

    static func bodyKey(model: String, manufacturer: String, serial: String) throws -> Data {
        let name = model.uppercased().filter { !$0.isWhitespace }
        guard ["ZR", "NIKONZR"].contains(name),
              manufacturer.uppercased().contains("NIKON") else { throw LinkFailure.unsupported }
        let value = serial.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.allSatisfy({ $0 == "0" }) else { throw LinkFailure.noIdentity }
        return Data(SHA256.hash(data: Data("NikoSync/ZR/\(value)".utf8)))
    }

    func executeTransaction(
        operationCode op: PTPOperationCode, transactionID: UInt32?, parameters: [UInt32],
        dataPhase: PTPDataPhase, dataOut: Data?, deadline: Duration?
    ) async throws -> PTPIPTransactionResult {
        switch op {
        case .openSession, .getDeviceInfo: break
        case .closeSession:
            guard opened else { throw LinkFailure.busy }
        default:
            guard body != nil else { throw identityFailure }
            if intent == .pair {
                guard supportsPairing, op == .getPairingInfo || op == .confirmPairing
                else {
                    stage = .challenge
                    throw LinkFailure.noChallenge
                }
            } else if op == .getPairingInfo || op == .confirmPairing {
                throw LinkFailure.rejected
            }
        }

        // Ignore the SDK's best-effort CloseSession on the failure path.
        switch op {
        case .openSession: stage = .session
        case .getDeviceInfo: stage = .identity
        case .getPairingInfo: stage = .challenge
        case .confirmPairing: stage = .confirmation
        case .closeSession: break
        default: stage = .control
        }
        // OpenCine requests the stream preset on each start. If a byte could
        // not be backed up, leave that setting untouched and use the body's preset.
        if op == .setDevicePropValue, let key = parameters.first,
           Self.previewKeys.contains(where: { $0.rawValue == key }) {
            if recording { throw NativeCameraSessionError.cameraRecording }
            guard originals[key] != nil else {
                throw NativeCameraSessionError.operationRejected(op, .devicePropNotSupported)
            }
        }
        // Guard the wire too: OpenCine may request EndLiveView on a failed
        // first picture, and a final in-flight frame may report a new take.
        if recording || awaitingStart {
            switch op {
            case .startLiveView, .endLiveView, .setDevicePropValue, .initiateCapture,
                 .initiateCaptureRecInMedia, .afDrive, .changeAfArea, .startMovieRecInCard:
                throw NativeCameraSessionError.cameraRecording
            default: break
            }
        }
        if op == .endMovieRec && !ownsMovie { throw LinkFailure.rejected }
        if op == .startMovieRecInCard && (!previewStarted || movieState != false) {
            throw NativeCameraSessionError.cameraRecording
        }
        guard op != .endLiveView || previewStarted else { throw LinkFailure.busy }
        let start = clockMS
        var retries = 0
        let reply: PTPIPTransactionResult
        while true {
            let result: PTPIPTransactionResult
            do {
                result = try await base.executeTransaction(
                    operationCode: op, transactionID: transactionID, parameters: parameters,
                    dataPhase: dataPhase, dataOut: dataOut, deadline: deadline)
            } catch {
                if op == .getEventEx, !Task.isCancelled {
                    eventPollLostLink = true
                }
                failure(error, operation: op)
                throw error
            }
            let answer = result.operationResponse
            // A busy reply is a completed transaction. Only retry a read on the
            // established stream, with a fresh ID allocated by PTPIPTransport.
            if op == .getLiveViewImageEx, transactionID == nil, previewStarted,
               [.deviceBusy, .silentReleaseBusy, .movieFrameReleaseBusy].contains(answer.responseCode),
               retries < 4, clockMS - start < 600 {
                if retries == 0 { trace.note(.busy, at: clockMS, code: op.rawValue, response: answer.rawResponseCode) }
                retries += 1
                try await Task.sleep(for: .milliseconds(100))
                continue
            }
            reply = result
            break
        }
        let response = reply.operationResponse.responseCode
        let duration = clockMS - start
        var emptyStore = false
        if op == .getObjectHandles, let storage = parameters.first {
            // Store_Not_Available and Invalid_StorageID.
            emptyStore = [0x2013, 0x2008].contains(reply.operationResponse.rawResponseCode)
            if emptyStore { emptyStores.insert(storage) } else { emptyStores.remove(storage) }
        }
        if emptyStore {
            // Expected on every listing. Keep room in the short trail.
        } else if response != .ok {
            trace.note(.refused, at: clockMS, code: op.rawValue,
                       response: reply.operationResponse.rawResponseCode, durationMS: duration)
        } else if retries > 0 {
            trace.note(.resumed, at: clockMS, code: op.rawValue, durationMS: duration)
        } else if duration >= 750 {
            trace.note(.slow, at: clockMS, code: op.rawValue, durationMS: duration)
        }
        if response == .ok {
            switch op {
            case .initiateCapture, .initiateCaptureRecInMedia, .afDrive, .changeAfArea,
                 .startMovieRecInCard, .endMovieRec, .setDevicePropValue, .startLiveView, .endLiveView:
                trace.note(.control, at: clockMS, code: op.rawValue, durationMS: duration)
            default: break
            }
            if op == .getEventEx {
                lastEventPollMS = clockMS
                lastEventPollRTT = duration
                // Apply recording protection before releasing the transaction.
                for event in PTPNikonEventList.parse(Array(reply.data)) {
                    // A queued completion may predate a newer frame or push.
                    // Queue events can block writes but never grant ownership
                    // or clear a recording guard supplied by another channel.
                    trace.note(.event, at: clockMS, code: event.eventCode.rawValue)
                    if let state = event.inferredRecordState { recordingQueue = state == .recording }
                }
            }
            if op == .startMovieRecInCard {
                startedHere = true
                awaitingStart = !recording
            }
            if op == .endMovieRec { startedHere = false }
            if op == .getLiveViewImageEx {
                lastImageMS = clockMS
                if let state = PTPLiveViewObject.recordingState(from: reply.data) {
                    if recordingHeader != state {
                        trace.note(state ? .recordOn : .recordOff, at: clockMS)
                        if !state { startedHere = false }
                    }
                    recordingKnown = true
                    recordingQueue = false
                    recordingHeader = state
                    if state { awaitingStart = false }
                }
            }
            if op == .startLiveView { previewStarted = true }
            if op == .endLiveView { previewStarted = false }
            if op == .setDevicePropValue, let key = parameters.first, originals[key] != nil {
                applied[key] = dataOut
            }
        }
        if op == .openSession {
            if response == .sessionAlreadyOpen { throw LinkFailure.busy }
            opened = response == .ok
        }
        if op == .getDeviceInfo {
            // During restoration the pre-control probe pins the body for this
            // session only. A registered camera must also match the stored key.
            let previous = body
            body = nil
            guard response == .ok else {
                identityFailure = response == .deviceBusy ? .busy : .noIdentity
                throw identityFailure
            }
            do {
                let info = try PTPDeviceInfo(data: reply.data)
                let key = try Self.bodyKey(model: info.model, manufacturer: info.manufacturer,
                                           serial: info.serialNumber)
                if let previous, previous != key { throw LinkFailure.wrongBody }
                if case .registered(let expected) = intent, key != expected { throw LinkFailure.wrongBody }
                supportsPairing = info.supports(.getPairingInfo)
                body = key
            } catch {
                identityFailure = error as? LinkFailure ?? .noIdentity
                throw identityFailure
            }
        }
        if op == .confirmPairing, response == .ok, let body {
            // establish() performs its bounded shutdown on this exit as well.
            throw PairingComplete(body: body)
        }
        return reply
    }
}

struct CameraNetwork {
    var find: @Sendable (WiFiRoute, String?) async -> CameraSearch = { route, saved in
        await WiFiCamera.discover(route: route, preferred: saved)
    }
    var probe: @Sendable (String) async -> HostProbeVerdict = { host in
        await PTPIPTransport.probePort(host: host, timeoutMilliseconds: 1_500)
    }
    var interval: Duration = .seconds(1)
    var limit: Duration = .seconds(90)
}

struct WiFiCamera {
    typealias Dial = @Sendable (String, Data) async throws -> any CameraTransport
    typealias Approval = @Sendable (String?) async -> Bool

    enum Intent: Equatable {
        case pair, restore, registered(Data)
    }

    enum Result {
        case paired(Data)
        case connected(NativeCameraSession, IdentifiedTransport, Data)
    }

    var dial: Dial = { host, guid in
        try await PTPIPTransport.connect(host: host, guid: guid, friendlyName: "NikoSync")
    }

    static func discover(route: WiFiRoute, preferred: String?) async -> CameraSearch {
        let source = NikonAppleDiscoverySources()
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor.start(queue: DispatchQueue(label: "NikoSync.WiFi"))
        defer { monitor.cancel(); source.close() }
        let deadline = ContinuousClock.now + .seconds(45)
        var result = CameraSearch(status: .interrupted)
        // A saved setup can answer even when the AP supplies no usable
        // interface metadata or Bonjour announcement after re-association.
        if route == .camera, let preferred, let host = CameraCandidate.localAddress(preferred),
           !Task.isCancelled {
            let reply = await PTPIPTransport.probePort(host: host, timeoutMilliseconds: 1_500)
            if reply == .open {
                return CameraSearch(status: .responder, rows: [CameraCandidate(host: host, name: "保存先")])
            }
            if reply == .denied { return CameraSearch(status: .denied) }
        }
        repeat {
            guard !Task.isCancelled else { return CameraSearch(status: .interrupted) }
            let cameras = await source.bonjour(timeout: route == .camera ? .milliseconds(1_400) : .seconds(5))
            guard !Task.isCancelled else { return CameraSearch(status: .interrupted) }
            result = await CameraSearch.resolve(cameras, route: route, preferred: preferred, wifi: {
                CameraAP.current(monitor.currentPath)
            }) { hosts in
                guard ContinuousClock.now < deadline else { return [:] }
                return await PTPIPTransport.scanPorts(hosts: hosts, width: 32, timeoutMilliseconds: 1_500)
            }
            if route != .camera || !result.rows.isEmpty || result.status == .denied { break }
            do { try await Task.sleep(for: .milliseconds(850)) } catch { break }
        } while ContinuousClock.now < deadline
        return result
    }

    func open(host: String, guid: Data, intent: Intent, approve: @escaping Approval) async throws -> Result {
        let wire = try await dial(host, guid)
        let transport = IdentifiedTransport(wire, intent: intent)
        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                let session = try await NativeCameraSession.establish(
                    transport: transport, host: host, cameraName: (wire as? PTPIPTransport)?.cameraName,
                    requestPairing: intent == .pair,
                    onPairingChallenge: { challenge in await approve(challenge.pin) })
                guard intent != .pair else {
                    await session.shutdown()
                    throw LinkFailure.noChallenge
                }
                let id = session.identity
                guard let body = await transport.body,
                      let actual = try? IdentifiedTransport.bodyKey(model: id.model,
                          manufacturer: id.manufacturer, serial: id.serialNumber) else {
                    await session.shutdown()
                    throw LinkFailure.noIdentity
                }
                guard actual == body else {
                    await session.shutdown()
                    throw LinkFailure.wrongBody
                }
                return .connected(session, transport, body)
            } catch let complete as PairingComplete {
                return .paired(complete.body)
            } catch {
                wire.close()
                throw LinkIssue(stage: await transport.stage, failure: LinkFailure.classify(error))
            }
        } onCancel: {
            wire.close()
        }
    }

    static func snapshot(_ session: NativeCameraSession) async throws -> CameraInfo {
        let storage = await session.readAllStorageInfo()
        try Task.checkCancellation()
        var battery: Int?
        if session.supportsProperty(.batteryLevel) {
            do {
                let value = try await session.readCameraProperty(.batteryLevel)
                if let level = value.first, level <= 100 { battery = Int(level) }
            } catch NativeCameraSessionError.operationRejected(_, .devicePropNotSupported) {
                battery = nil
            }
        }
        let cards = storage.map { slot in
            let free = slot.info.freeSpaceBytes
            return CameraInfo.Card(id: slot.id, free: free == UInt64.max ? nil : free,
                                   frames: slot.info.freeSpaceInImages)
        }
        return CameraInfo(model: session.identity.model, firmware: session.identity.deviceVersion,
                          properties: session.propertiesSupported.count,
                          vendorProperties: session.vendorPropertiesSupported.count,
                          battery: battery, cards: cards)
    }
}
