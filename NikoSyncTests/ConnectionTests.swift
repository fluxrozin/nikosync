import XCTest
import OpenCineNikon
@testable import NikoSync

/// In-memory PTP responses exercise the pinned OpenCine session, without sockets.
private actor CameraScript {
    var serial = "fixture-01"
    var operations: [PTPOperationCode] = []
    var guids: [Data] = []
    var drop = false

    func changeBody() { serial = "fixture-02" }
    func loseConnection() { drop = true }
    func dial(_ guid: Data) -> ScriptTransport {
        guids.append(guid)
        return ScriptTransport(script: self)
    }

    func event() async throws -> PTPEvent {
        while !drop { try await Task.sleep(for: .milliseconds(10)) }
        drop = false
        throw NativeCameraSessionError.connectionClosed
    }

    func reply(_ op: PTPOperationCode) throws -> PTPIPTransactionResult {
        operations.append(op)
        var data = Data()
        switch op {
        case .getDeviceInfo:
            // PTP header, two operations, empty events/properties/format arrays.
            data = Data(repeating: 0, count: 11)
            data += Data([2,0,0,0, 0x2B,0x95, 0x35,0x94])
            data += Data(repeating: 0, count: 16)
            for text in ["Nikon", "ZR", "1.20", serial] {
                data.append(UInt8(text.utf16.count + 1))
                data.append(text.data(using: .utf16LittleEndian)!)
                data += Data([0,0])
            }
        case .getPairingInfo: data = Data("PIN 7351".utf8)
        case .getDevicePropValue: data = Data([80])
        case .getStorageIDs: data = Data([1,0,0,0, 1,0,1,0])
        case .getStorageInfo:
            data = Data(repeating: 0, count: 22)
            data[7] = 8
            data[15] = 4
            data += Data([23,0,0,0])
        case .openSession, .closeSession, .confirmPairing, .changeApplicationMode,
             .getVendorStorageIDs, .getVendorPropCodes: break
        default: XCTFail("Unexpected operation: \(op)")
        }
        let reply = try PTPOperationResponse(payloadBytes: [1,0x20,1,0,0,0])
        return PTPIPTransactionResult(operationResponse: reply, data: data)
    }
}

private struct ScriptTransport: CameraTransport {
    let script: CameraScript
    let kind = CameraTransportKind.ptpIP
    func close() {}
    func nextEvent() async throws -> PTPEvent { try await script.event() }
    func executeTransaction(operationCode: PTPOperationCode, transactionID: UInt32?,
                            parameters: [UInt32], dataPhase: PTPDataPhase, dataOut: Data?,
                            deadline: Duration?) async throws -> PTPIPTransactionResult {
        try await script.reply(operationCode)
    }
}

@MainActor
final class ConnectionTests: XCTestCase {
    private func makeModel(_ script: CameraScript, timeout: Duration = .seconds(5)) -> ConnectionModel {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let model = ConnectionModel(defaults: defaults,
                                    camera: WiFiCamera { _, guid in await script.dial(guid) },
                                    restartDelay: .milliseconds(5), timeout: timeout)
        model.host = "192.168.1.1"
        return model
    }

    private func waitFor(_ model: ConnectionModel, _ condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(3)
        while !condition() {
            if ContinuousClock.now >= end {
                XCTFail("Unexpected phase: \(model.phase)")
                model.disconnect()
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func approve(_ model: ConnectionModel) async throws {
        model.connect()
        try await waitFor(model) { model.phase == .approval("7351") }
        XCTAssertNil(model.profile)
        model.respond(true)
    }

    func testPairThenVerifyAndReconnectTenTimes() async throws {
        let script = CameraScript()
        let model = makeModel(script)
        try await approve(model)
        try await waitFor(model) { model.profile?.verified == true }
        guard case .ready(let info) = model.phase else { return XCTFail("Not connected") }
        XCTAssertEqual(info.firmware, "1.20")
        XCTAssertEqual(info.battery, 80)
        XCTAssertEqual(info.cards.first?.frames, 23)
        XCTAssertEqual(info.cards.first?.free, 1024)
        for _ in 0..<10 {
            model.disconnect()
            try await waitFor(model) { model.phase == .idle }
            model.connect()
            model.connect()
            try await waitFor(model) { model.phase == .ready(info) }
        }
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        let commands = await script.operations
        let guids = await script.guids
        XCTAssertEqual(guids.count, 12)
        XCTAssertEqual(Set(guids).count, 1)
        XCTAssertEqual(Array(commands.prefix(5)), [.openSession, .getDeviceInfo, .getPairingInfo, .confirmPairing, .closeSession])
        XCTAssertEqual(commands.filter { $0 == .confirmPairing }.count, 1)
        XCTAssertEqual(commands.filter { $0 == .changeApplicationMode }.count, 11)
        XCTAssertEqual(model.attempts.filter { $0.kind == .reconnect && $0.outcome == "ready" }.count, 10)
        let report = model.report
        for secret in ["\"7351\"", "fixture-01", model.host] { XCTAssertFalse(report.contains(secret)) }
        XCTAssertEqual(report.split(separator: "\n").count, 12)
        model.forget()
        XCTAssertNil(model.profile)
        XCTAssertTrue(model.attempts.isEmpty)
    }

    func testDifferentBodyAtSavedAddressNeverEntersControlMode() async throws {
        let script = CameraScript()
        let model = makeModel(script)
        try await approve(model)
        try await waitFor(model) { model.profile?.verified == true }
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        let body = model.profile?.body
        await script.changeBody()
        model.connect()
        try await waitFor(model) { model.phase == .failed(.wrongBody) }
        let commands = await script.operations
        XCTAssertEqual(commands.filter { $0 == .changeApplicationMode }.count, 1)
        XCTAssertEqual(body, model.profile?.body)
    }

    func testRejectCancelAndTimeoutDoNotConfirm() async throws {
        let script = CameraScript()
        let model = makeModel(script, timeout: .seconds(1))
        model.connect()
        try await waitFor(model) { model.phase == .approval("7351") }
        model.respond(false)
        try await waitFor(model) { model.phase == .failed(.rejected) }
        model.connect()
        try await waitFor(model) { model.phase == .approval("7351") }
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        model.connect()
        try await waitFor(model) { model.phase == .failed(.timeout) }
        model.respond(true)
        let commands = await script.operations
        XCTAssertFalse(commands.contains(.confirmPairing))
        XCTAssertNil(model.profile)
    }

    func testDropRecoveryAndBackgroundRespectManualDisconnect() async throws {
        let script = CameraScript()
        let model = makeModel(script)
        try await approve(model)
        try await waitFor(model) { model.profile?.verified == true }
        await script.loseConnection()
        try await waitFor(model) { model.attempts.first?.kind == .recovery }
        model.setBackground(true)
        try await waitFor(model) { model.phase == .idle }
        model.setBackground(false)
        try await waitFor(model) { model.attempts.filter { $0.kind == .recovery }.count == 2 }
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        model.setBackground(true)
        model.setBackground(false)
        XCTAssertEqual(model.phase, .idle)
        let count = await script.guids.count
        XCTAssertEqual(count, 4)
    }

    func testInputAndFailureClassification() async {
        XCTAssertEqual(CameraCandidate.localAddress(" 172.20.10.2 "), "172.20.10.2")
        for invalid in ["localhost", "300.1.2.3", "192.168.1.1:80", "8.8.8.8", "127.0.0.1", "10.0.0.01"] {
            XCTAssertNil(CameraCandidate.localAddress(invalid))
        }
        XCTAssertEqual(LinkFailure.classify(NativeCameraSessionError.initFailed(.busy)), .busy)
        XCTAssertEqual(LinkFailure.classify(NativeCameraSessionError.localNetworkPermissionDenied), .permission)
    }
}
