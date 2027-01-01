import CryptoKit
import Foundation
import OpenCineNikon

struct CameraCandidate: Identifiable, Equatable {
    let host: String
    let name: String
    var id: String { host }

    // PTP/IP is restricted to the selected local IPv4 endpoint. No subnet sweep.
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

enum LinkFailure: String, Error {
    case permission, busy, recording, rejected, noChallenge, noIdentity, wrongBody
    case unsupported, asleep, timeout, network, dropped, cancelled

    static func classify(_ error: Error) -> LinkFailure {
        if let failure = error as? LinkFailure { return failure }
        if error is CancellationError { return .cancelled }
        if error is NikonBodyWake.SilentError { return .asleep }
        guard let native = error as? NativeCameraSessionError else { return .network }
        switch native {
        case .localNetworkPermissionDenied: return .permission
        case .connectionFailed(let message) where message.contains("iOS denied"): return .permission
        case .initFailed(.busy), .operationRejected(_, .deviceBusy),
             .operationRejected(_, .sessionAlreadyOpen): return .busy
        case .cameraRecording: return .recording
        case .pairingChallengeUnavailable: return .noChallenge
        case .pairingRejected, .savedProfileRequired, .initFailed(.rejectedInitiator),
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
private actor IdentifiedTransport: CameraTransport {
    nonisolated let kind = CameraTransportKind.ptpIP
    private let base: any CameraTransport
    private let expected: Data?
    private var body: Data?
    private var identityFailure = LinkFailure.noIdentity
    private var supportsPairing = false
    private var opened = false

    init(_ base: any CameraTransport, expected: Data?) {
        self.base = base
        self.expected = expected
    }

    nonisolated func close() { base.close() }
    nonisolated func nextEvent() async throws -> PTPEvent { try await base.nextEvent() }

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
            if expected == nil {
                guard supportsPairing, op == .getPairingInfo || op == .confirmPairing
                else { throw LinkFailure.noChallenge }
            } else if op == .getPairingInfo || op == .confirmPairing {
                throw LinkFailure.rejected
            }
        }

        let reply = try await base.executeTransaction(
            operationCode: op, transactionID: transactionID, parameters: parameters,
            dataPhase: dataPhase, dataOut: dataOut, deadline: deadline)
        let response = reply.operationResponse.responseCode
        if op == .openSession {
            if response == .sessionAlreadyOpen { throw LinkFailure.busy }
            opened = response == .ok
        }
        if op == .getDeviceInfo {
            body = nil
            guard response == .ok else {
                identityFailure = response == .deviceBusy ? .busy : .noIdentity
                throw identityFailure
            }
            do {
                let info = try PTPDeviceInfo(data: reply.data)
                let key = try Self.bodyKey(model: info.model, manufacturer: info.manufacturer,
                                           serial: info.serialNumber)
                if let expected, key != expected { throw LinkFailure.wrongBody }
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

struct WiFiCamera {
    typealias Dial = @Sendable (String, Data) async throws -> any CameraTransport
    typealias Approval = @Sendable (String?) async -> Bool

    enum Result {
        case paired(Data)
        case connected(NativeCameraSession)
    }

    var dial: Dial = { host, guid in
        try await PTPIPTransport.connect(host: host, guid: guid, friendlyName: "NikoSync")
    }

    static func discover() async -> [CameraCandidate] {
        let source = NikonAppleDiscoverySources()
        defer { source.close() }
        let cameras = await source.bonjour(timeout: .seconds(5))
        var seen = Set<String>()
        return cameras.compactMap { camera in
            guard !camera.isHeldByAnotherDevice, let host = CameraCandidate.localAddress(camera.ip),
                  seen.insert(host).inserted else { return nil }
            return CameraCandidate(host: host, name: camera.name ?? "PTP/IP")
        }
    }

    func open(host: String, guid: Data, expected: Data?, approve: @escaping Approval) async throws -> Result {
        let wire = try await dial(host, guid)
        let transport = IdentifiedTransport(wire, expected: expected)
        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                let session = try await NativeCameraSession.establish(
                    transport: transport, host: host, cameraName: (wire as? PTPIPTransport)?.cameraName,
                    requestPairing: expected == nil,
                    onPairingChallenge: { challenge in await approve(challenge.pin) })
                guard let expected else {
                    await session.shutdown()
                    throw LinkFailure.noChallenge
                }
                let id = session.identity
                let actual = try IdentifiedTransport.bodyKey(
                    model: id.model, manufacturer: id.manufacturer, serial: id.serialNumber)
                guard actual == expected else {
                    await session.shutdown()
                    throw LinkFailure.wrongBody
                }
                return .connected(session)
            } catch let complete as PairingComplete {
                return .paired(complete.body)
            } catch {
                wire.close()
                throw error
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
