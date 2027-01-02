import XCTest
import ImageIO
import UIKit
import OpenCineNikon
@testable import NikoSync

/// In-memory PTP responses exercise the pinned OpenCine session, without sockets.
private actor CameraScript {
    var serial = "fixture-01"
    var operations: [PTPOperationCode] = []
    var guids: [Data] = []
    var drop = false
    var refuseFrame = false
    var nextCompletion: [UInt16] = []
    var completion: [UInt16] = []
    func simulateCompletion(_ replies: [UInt16]) { nextCompletion = replies }
    var failFrame = false
    func busyFrame() { refuseFrame = true }
    func breakFrame() { failFrame = true }
    func configurePhoto(drive: UInt8) {
        settings[PTPPropertyCode.liveViewSelector.rawValue] = Data([0])
        settings[PTPPropertyCode.stillCaptureMode.rawValue] = Data([drive,0])
        settings[PTPPropertyCode.stillShutterSpeed.rawValue] = Data([125,0,1,0])
        settings[PTPPropertyCode.fNumber.rawValue] = Data([0x90,1])
        settings[PTPPropertyCode.stillFocusMode.rawValue] = Data([0])
    }
    var frame = Data()
    var settings: [UInt32: Data] = [PTPPropertyCode.liveViewImageSize.rawValue: Data([1]),
                                   PTPPropertyCode.liveViewImageCompression.rawValue: Data([2])]
    func setFrame(_ jpeg: Data) {
        frame = Data(repeating: 0, count: 1024)
        frame[839] = 1
        frame.append(jpeg)
    }
    func enableAF() {
        frame.replaceSubrange(16..<20, with: [0x17, 0x70, 0x0F, 0xA0])
    }
    var focusX: UInt32?
    var areaBias = 0
    func simulateAreaBias() {
        frame[839] = 0
        frame.replaceSubrange(48..<56, with: [0,100,0,80,0x0B,0xB8,0x07,0xD0])
        areaBias = -70
    }
    func previousFocusMissed() { completion = [0xA002] }
    var captureSorts: [UInt32] = []
    var eventQueue: [Data] = []
    var supportsQueue = false
    var files: [UInt32: String] = [1: "A_0001.JPG"]
    var refuseListing = false
    var contents: [UInt32: Data] = [:]
    var thumbs: [UInt32: Data] = [:]
    var dates: [UInt32: String] = [:]
    var partialHandles: [UInt32] = []
    func store(_ handle: UInt32, _ name: String, image: Data = Data(), thumb: Data? = nil, date: String = "") {
        files[handle] = name
        contents[handle] = image
        thumbs[handle] = thumb
        dates[handle] = date
    }
    private func refused(_ code: UInt8) throws -> PTPIPTransactionResult {
        PTPIPTransactionResult(operationResponse: try PTPOperationResponse(payloadBytes: [code,0x20,1,0,0,0]),
                               data: Data())
    }
    var vacant: [UInt32: UInt8] = [:]
    /// Extra storage IDs, refused with 0x20xx like an empty slot on ZR.
    func vacate(_ stores: [UInt32: UInt8]) { vacant = stores }
    func refuseListings(_ value: Bool) { refuseListing = value }
    func enqueue(_ bytes: [UInt8]) {
        supportsQueue = true
        eventQueue.append(Data(bytes))
    }
    var mediaCapture = false
    func advertiseMediaCapture() { mediaCapture = true }
    func showSelectedSubject(rotation: PTPLiveViewRotation) {
        frame[839] = rotation.rawValue
        // AF area at (3000, 2000), selected subject at (1500, 1000).
        frame.replaceSubrange(43..<46, with: [1, 2, 1])
        frame.replaceSubrange(48..<64, with: [0,100,0,80,0x0B,0xB8,0x07,0xD0,
                                               0,40,0,40,0x05,0xDC,0x03,0xE8])
    }
    func magnify() {
        // 3000 x 2000 centred at (3000, 2000) on a 6000 x 4000 sensor.
        frame.replaceSubrange(20..<28, with: [0x0B,0xB8,0x07,0xD0,0x0B,0xB8,0x07,0xD0])
        frame.replaceSubrange(48..<56, with: [0,100,0,80,0x0B,0xB8,0x07,0xD0])
    }
    func confirmFocus() { frame[42] = 2 }
    func configureMovie() {
        settings[PTPPropertyCode.liveViewSelector.rawValue] = Data([1])
        settings[PTPPropertyCode.movieRecProhibitionCondition.rawValue] = Data([0,0,0,0])
    }
    func recordMovie() { frame[828] = 1 }
    func changePreviewSize() { settings[PTPPropertyCode.liveViewImageSize.rawValue] = Data([3]) }
    var observations: [HostProbeVerdict] = [.open, .noRoute, .open]
    var refuseOnce = false
    var refuseControl = false
    var switchOnControl = false
    var wizard = true

    func useExistingSetup(refused: Bool = false, changeBody: Bool = false) {
        wizard = false
        refuseControl = refused
        switchOnControl = changeBody
    }

    func keepOldAP() { observations = [] }
    func observe() -> HostProbeVerdict {
        observations.isEmpty ? .open : observations.removeFirst()
    }
    func dialAfterRestart(_ guid: Data) throws -> ScriptTransport {
        if guids.count == 1 && !refuseOnce {
            refuseOnce = true
            throw NativeCameraSessionError.connectionFailed("No PTP-IP service answered at test host")
        }
        return dial(guid)
    }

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

    func reply(_ op: PTPOperationCode, _ parameters: [UInt32], _ value: Data?) async throws -> PTPIPTransactionResult {
        operations.append(op)
        let key = parameters.first ?? 0
        var data = Data()
        switch op {
        case .getDeviceInfo:
            // Advertise pairing only on the wizard. Both setups offer app control.
            data = Data(repeating: 0, count: 11)
            data += wizard ? Data([2,0,0,0, 0x2B,0x95, 0x35,0x94]) : Data([1,0,0,0, 0x35,0x94])
            if supportsQueue {
                data[11] += 1
                data += Data([0x1C,0x94])
            }
            if mediaCapture {
                data[11] += 1
                data += Data([0x07,0x92])
            }
            data += Data(repeating: 0, count: 16)
            for text in ["Nikon", "ZR", "1.20", serial] {
                data.append(UInt8(text.utf16.count + 1))
                data.append(text.data(using: .utf16LittleEndian)!)
                data += Data([0,0])
            }
        case .getEventEx:
            XCTAssertTrue(supportsQueue)
            data = eventQueue.isEmpty ? Data([0,0,0,0]) : eventQueue.removeFirst()
        case .getPairingInfo: data = Data("PIN 7351".utf8)
        case .getDevicePropValue: data = settings[key] ?? Data([80])
        case .setDevicePropValue:
            XCTAssertNotNil(settings[key])
            settings[key] = value
        case .getLiveViewImageEx:
            try await Task.sleep(for: .milliseconds(12))
            if failFrame { throw NativeCameraSessionError.connectionFailed("private endpoint") }
            if refuseFrame {
                refuseFrame = false
                let busy = try PTPOperationResponse(payloadBytes: [0x19,0x20,1,0,0,0])
                return PTPIPTransactionResult(operationResponse: busy, data: Data())
            }
            data = frame
        case .getDevicePropDescEx:
            data = Data([7,0x50,4,0,1,0x90,1,0x90,1,2,2,0,0x90,1,0x30,2])
        case .initiateCapture, .initiateCaptureRecInMedia, .afDrive:
            if op == .initiateCaptureRecInMedia { captureSorts.append(key) }
            completion = nextCompletion
            nextCompletion = []
        case .changeAfArea:
            focusX = key
            if areaBias != 0 {
                let x = Int(key) + areaBias
                frame[52] = UInt8(x >> 8)
                frame[53] = UInt8(truncatingIfNeeded: x)
            }
        case .deviceReady:
            if !completion.isEmpty {
                let code = completion.removeFirst()
                let result = try PTPOperationResponse(payloadBytes: [UInt8(truncatingIfNeeded: code),
                                                                     UInt8(code >> 8),1,0,0,0])
                return PTPIPTransactionResult(operationResponse: result, data: Data())
            }
        case .startMovieRecInCard: frame[828] = 1
        case .endMovieRec: frame[828] = 0
        case .startLiveView, .endLiveView: break
        case .getStorageIDs: data = Data([1,0,0,0, 1,0,1,0])
        case .getStorageInfo:
            data = Data(repeating: 0, count: 22)
            data[7] = 8
            data[15] = 4
            data += Data([23,0,0,0])
        case .changeApplicationMode:
            if switchOnControl { changeBody() }
            if refuseControl {
                let denied = try PTPOperationResponse(payloadBytes: [0x0F,0x20,1,0,0,0])
                return PTPIPTransactionResult(operationResponse: denied, data: Data())
            }
        case .openSession, .closeSession, .confirmPairing,
             .getVendorPropCodes: break
        case .getVendorStorageIDs:
            data = Data([UInt8(vacant.count),0,0,0])
            for id in vacant.keys.sorted() {
                data += Data([UInt8(id & 0xFF), UInt8(id >> 8 & 0xFF), UInt8(id >> 16 & 0xFF), UInt8(id >> 24)])
            }
        case .getObjectHandles:
            if let code = vacant[key] {
                let absent = try PTPOperationResponse(payloadBytes: [code,0x20,1,0,0,0])
                return PTPIPTransactionResult(operationResponse: absent, data: Data())
            }
            if refuseListing {
                let busy = try PTPOperationResponse(payloadBytes: [0x19,0x20,1,0,0,0])
                return PTPIPTransactionResult(operationResponse: busy, data: Data())
            }
            data = Data([UInt8(files.count),0,0,0])
            for handle in files.keys.sorted() { data += Data([UInt8(handle),0,0,0]) }
        case .getObjectInfo:
            guard let name = files[key] else { return try refused(0x09) }
            data = Data(repeating: 0, count: 52)
            let size = contents[key]?.count ?? 0
            for byte in 0..<4 { data[8 + byte] = UInt8(size >> (8 * byte) & 0xFF) }
            for text in [name, dates[key] ?? ""] {
                guard !text.isEmpty else { data.append(0); continue }
                data.append(UInt8(text.utf16.count + 1))
                data.append(text.data(using: .utf16LittleEndian)!)
                data += Data([0,0])
            }
        case .getThumb:
            guard let thumb = thumbs[key] else { return try refused(0x10) }
            data = thumb
        case .getPartialObject:
            partialHandles.append(key)
            let image = contents[key] ?? Data()
            let start = min(Int(parameters[1]), image.count)
            data = Data(image[start..<min(start + Int(parameters[2]), image.count)])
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
        try await script.reply(operationCode, parameters, dataOut)
    }
}

@MainActor
final class ConnectionTests: XCTestCase {
    func testPairingWizardRequiresPTPResponseBeforeUsingRouter() async {
        let link = CameraAP(address: "192.168.7.9", mask: "255.255.255.0", gateway: "192.168.7.1")
        let result = await CameraSearch.resolve([], route: .camera, wifi: { link }) { hosts in
            XCTAssertEqual(hosts, ["192.168.7.1"])
            return ["192.168.7.1": .open]
        }
        XCTAssertEqual(result.rows.map(\.host), ["192.168.7.1"])
        XCTAssertEqual(result.status, .responder)
        let silent = await CameraSearch.resolve([], route: .camera, wifi: { link }) { _ in [:] }
        XCTAssertTrue(silent.rows.isEmpty)
    }

    func testNoRouterFieldFindsAPWithinActualWiFiPrefix() async {
        let link = CameraAP(address: "192.168.7.132", mask: "255.255.255.192", gateway: nil)
        let result = await CameraSearch.resolve([], route: .camera, wifi: { link }) { hosts in
            for host in hosts {
                let last = Int(host.split(separator: ".").last!)!
                XCTAssertTrue((129...190).contains(last))
                XCTAssertNotEqual(last, 132)
            }
            return hosts.contains("192.168.7.181") ? ["192.168.7.181": .open] : [:]
        }
        XCTAssertEqual(result.rows.map(\.host), ["192.168.7.181"])
    }

    func testSilentAPDoesNotWidenSearchOrOfferUnverifiedAddresses() async {
        let link = CameraAP(address: "10.3.1.7", mask: "255.255.0.0", gateway: "10.3.0.1")
        let held = DiscoveredCamera(ip: "10.3.1.4", source: .heldByAnotherDevice)
        var checked = Set<String>()
        let result = await CameraSearch.resolve([held], route: .camera, wifi: { link }) { hosts in
            XCTAssertLessThanOrEqual(hosts.count, 32)
            checked.formUnion(hosts)
            return Dictionary(uniqueKeysWithValues: hosts.map { ($0, .timeout) })
        }
        XCTAssertEqual(checked.count, 252)
        XCTAssertTrue(checked.allSatisfy { $0.hasPrefix("10.3.1.") })
        XCTAssertTrue(checked.isDisjoint(with: ["10.3.1.4", "10.3.1.7", "10.3.1.0", "10.3.1.255"]))
        XCTAssertEqual(result.status, .unanswered)
        XCTAssertTrue(result.rows.isEmpty)
    }

    func testBonjourAndOtherRoutesDoNotTriggerAPFallback() async {
        let body = DiscoveredCamera(ip: "192.168.7.6", name: "ZR", source: .bonjour)
        let result = await CameraSearch.resolve([body, body], route: .camera, wifi: { nil }) { _ in
            XCTFail("Bonjour already resolved"); return [:]
        }
        XCTAssertEqual(result.rows, [CameraCandidate(host: "192.168.7.6", name: "ZR")])
        for route in [WiFiRoute.router, .hotspot] {
            let empty = await CameraSearch.resolve([], route: route, wifi: {
                XCTFail("Not a camera AP"); return nil
            }) { _ in XCTFail("Not a camera AP"); return [:] }
            XCTAssertEqual(empty.status, .noBonjour)
            XCTAssertTrue(empty.rows.isEmpty)
        }
    }

    func testMissingWiFiDeniedAndChangedLinkNeverProduceCandidates() async {
        let link = CameraAP(address: "10.3.1.5", mask: "255.255.255.0", gateway: nil)
        let missing = await CameraSearch.resolve([], route: .camera, wifi: { nil }) { _ in
            XCTFail("Missing Wi-Fi"); return [:]
        }
        XCTAssertEqual(missing.status, .noWiFi)
        let denied = await CameraSearch.resolve([], route: .camera, wifi: { link }) { _ in
            ["10.3.1.4": .denied]
        }
        XCTAssertEqual(denied.status, .denied)
        XCTAssertTrue(denied.rows.isEmpty)
        var current: CameraAP? = link
        let changed = await CameraSearch.resolve([], route: .camera, wifi: { current }) { _ in
            current = nil
            return ["10.3.1.4": .open]
        }
        XCTAssertEqual(changed.status, .interrupted)
        XCTAssertTrue(changed.rows.isEmpty)
    }

    private func makeModel(_ script: CameraScript, timeout: Duration = .seconds(5)) -> ConnectionModel {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let model = ConnectionModel(defaults: defaults,
                                    camera: WiFiCamera { _, guid in await script.dial(guid) },
                                    restartDelay: .milliseconds(5), timeout: timeout, network: network(script))
        model.host = "192.168.1.1"
        return model
    }

    private func network(_ script: CameraScript) -> CameraNetwork {
        CameraNetwork(find: { _, _ in
            CameraSearch(status: .responder, rows: [CameraCandidate(host: "192.168.7.1", name: "PTP/IP")])
        }, probe: { _ in await script.observe() }, interval: .milliseconds(5), limit: .seconds(1))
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
        try await waitFor(model) { model.profile != nil }
    }

    func testAutomaticDiscoveryApprovalRestartAndTransientRefusal() async throws {
        let script = CameraScript()
        let camera = WiFiCamera { _, guid in try await script.dialAfterRestart(guid) }
        let model = ConnectionModel(defaults: UserDefaults(suiteName: UUID().uuidString)!,
                                    camera: camera, network: network(script))
        model.discover()
        try await waitFor(model) { model.phase == .approval("7351") }
        XCTAssertEqual(model.host, "192.168.7.1")
        model.respond(true)
        try await waitFor(model) { model.profile?.verified == true }
        XCTAssertEqual(model.attempts.reversed().map(\.outcome), ["responder", "confirmed", "returned", "ready"])
        let replied = await script.refuseOnce
        XCTAssertTrue(replied)
        let commands = await script.operations
        XCTAssertEqual(commands.filter { $0 == .confirmPairing }.count, 1)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
    }

    func testUnregisteredAPRequiresExplicitExistingSetupThenRestoresAndReconnects() async throws {
        let script = CameraScript()
        await script.useExistingSetup()
        let store = UserDefaults(suiteName: UUID().uuidString)!
        let camera = WiFiCamera { _, guid in await script.dial(guid) }
        let model = ConnectionModel(defaults: store, camera: camera, network: network(script))
        model.discover()
        try await waitFor(model) { model.phase == .failed(.noChallenge) }
        XCTAssertEqual(model.attempts.first?.stage, .challenge)
        XCTAssertNil(model.profile)
        let before = await script.operations
        XCTAssertFalse(before.contains(.changeApplicationMode))

        model.useExistingSetup = true
        model.discover()
        try await waitFor(model) { model.profile?.verified == true }
        XCTAssertEqual(model.attempts.first?.kind, .restore)
        XCTAssertEqual(model.attempts.first?.outcome, "ready")
        XCTAssertFalse(model.report.contains("fixture-01"))
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        let reopened = ConnectionModel(defaults: store, camera: camera, network: network(script))
        reopened.discover()
        try await waitFor(reopened) { reopened.attempts.first?.kind == .reconnect }
        XCTAssertEqual(reopened.attempts.first?.outcome, "ready")
        let commands = await script.operations
        XCTAssertFalse(commands.contains(.getPairingInfo))
        XCTAssertFalse(commands.contains(.confirmPairing))
        XCTAssertEqual(commands.filter { $0 == .changeApplicationMode }.count, 2)
        reopened.disconnect()
        try await waitFor(reopened) { reopened.phase == .idle }
    }

    func testExistingSetupRequiresCameraAcceptanceAndStableIdentity() async throws {
        for refused in [true, false] {
            let script = CameraScript()
            await script.useExistingSetup(refused: refused, changeBody: !refused)
            let model = makeModel(script)
            model.useExistingSetup = true
            model.discover()
            let reason: LinkFailure = refused ? .profileRequired : .wrongBody
            try await waitFor(model) { model.phase == .failed(reason) }
            XCTAssertNil(model.profile)
            XCTAssertEqual(model.attempts.first?.kind, .restore)
            let commands = await script.operations
            XCTAssertFalse(commands.contains(.confirmPairing))
            XCTAssertFalse(commands.contains(.getStorageIDs))
            model.route = .router
            XCTAssertFalse(model.useExistingSetup)
        }
    }

    func testUnchangedAPCannotStartVerificationAndCancelStopsWatch() async throws {
        let script = CameraScript()
        await script.keepOldAP()
        let model = makeModel(script)
        try await approve(model)
        try await waitFor(model) { model.phase == .waitingForAP(false) }
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        model.setBackground(true)
        model.setBackground(false)
        XCTAssertEqual(model.phase, .idle)
        let count = await script.guids.count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(model.profile?.verified, false)
    }

    func testRestartTimeoutPreservesRegistrationAndSearchCanVerifyIt() async throws {
        let script = CameraScript()
        await script.keepOldAP()
        var path = network(script)
        path.limit = .milliseconds(60)
        let model = ConnectionModel(defaults: UserDefaults(suiteName: UUID().uuidString)!,
                                    camera: WiFiCamera { _, guid in await script.dial(guid) }, network: path)
        model.discover()
        try await waitFor(model) { model.phase == .approval("7351") }
        model.respond(true)
        try await waitFor(model) { model.phase == .failed(.restartTimeout) }
        XCTAssertEqual(model.attempts.first?.stage, .restart)
        XCTAssertEqual(model.profile?.verified, false)
        model.discover()
        try await waitFor(model) { model.profile?.verified == true }
        XCTAssertEqual(model.attempts.first?.kind, .verification)
        let commands = await script.operations
        XCTAssertEqual(commands.filter { $0 == .confirmPairing }.count, 1)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
    }

    func testMultipleCandidatesRequireSelection() async throws {
        let script = CameraScript()
        var path = network(script)
        path.find = { _, _ in
            CameraSearch(status: .bonjour, rows: [
                CameraCandidate(host: "192.168.7.1", name: "A"),
                CameraCandidate(host: "192.168.7.2", name: "B")
            ])
        }
        let model = ConnectionModel(defaults: UserDefaults(suiteName: UUID().uuidString)!,
                                    camera: WiFiCamera { _, guid in await script.dial(guid) }, network: path)
        model.discover()
        try await waitFor(model) { model.phase == .idle }
        XCTAssertEqual(model.search?.rows.count, 2)
        let count = await script.guids.count
        XCTAssertEqual(count, 0)
    }

    func testCameraAPVerificationWaitsForRejoinAndSurvivesFailure() async throws {
        let script = CameraScript()
        let store = UserDefaults(suiteName: UUID().uuidString)!
        let camera = WiFiCamera { _, guid in await script.dial(guid) }
        await script.keepOldAP()
        let first = ConnectionModel(defaults: store, camera: camera, network: network(script))
        first.host = "192.168.7.1"
        try await approve(first)
        first.setBackground(true)
        first.setBackground(false)
        XCTAssertEqual(first.phase, .waitingForAP(false))
        XCTAssertEqual(first.attempts.map(\.outcome), ["confirmed"])
        first.disconnect()
        try await waitFor(first) { first.phase == .idle }

        let offline = ConnectionModel(defaults: store, camera: WiFiCamera { _, _ in
            throw NativeCameraSessionError.connectionFailed("AP restarting")
        })
        offline.connect()
        try await waitFor(offline) { offline.phase == .failed(.network) }
        XCTAssertEqual(offline.attempts.first?.kind, .verification)
        XCTAssertEqual(offline.profile?.verified, false)

        let rejoined = ConnectionModel(defaults: store, camera: camera)
        XCTAssertEqual(rejoined.host, first.host)
        rejoined.connect()
        try await waitFor(rejoined) { rejoined.profile?.verified == true }
        XCTAssertEqual(rejoined.attempts.map(\.outcome), ["ready", "network", "cancelled", "confirmed"])
        let commands = await script.operations
        XCTAssertEqual(commands.filter { $0 == .confirmPairing }.count, 1)
        rejoined.disconnect()
        try await waitFor(rejoined) { rejoined.phase == .idle }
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
        XCTAssertEqual(report.split(separator: "\n").count, 13)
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
        XCTAssertEqual(model.attempts.first?.stage, .identity)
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
        XCTAssertEqual(model.attempts.first?.stage, .challenge)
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

    func testDialRefusalShowsStageWithoutRecordingAddress() async throws {
        let store = UserDefaults(suiteName: UUID().uuidString)!
        let model = ConnectionModel(defaults: store, camera: WiFiCamera { host, _ in
            throw NativeCameraSessionError.connectionFailed("No PTP-IP service answered at \(host):15740.")
        })
        model.host = "192.168.7.1"
        model.connect()
        try await waitFor(model) { model.phase == .failed(.notListening) }
        XCTAssertEqual(model.attempts.first?.stage, .handshake)
        XCTAssertFalse(model.report.contains(model.host))
        XCTAssertFalse(model.report.contains("No PTP-IP"))
        let restored = ConnectionModel(defaults: store)
        XCTAssertEqual(restored.attempts.first?.stage, .handshake)
        XCTAssertEqual(restored.attempts.first?.outcome, "notListening")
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

    private func previewFixture(mediaCapture: Bool = false, events: Bool = false) async throws -> (CameraScript, ConnectionModel) {
        let script = CameraScript()
        if mediaCapture { await script.advertiseMediaCapture() }
        if events { await script.enqueue([0,0,0,0]) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 24), format: format)
        let jpeg = renderer.jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor.cyan.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 24))
        }
        await script.setFrame(jpeg)
        let model = makeModel(script)
        model.preview.start()
        XCTAssertFalse(model.preview.active)
        try await approve(model)
        try await waitFor(model) { model.profile?.verified == true }
        return (script, model)
    }

    func testPreviewSettingsPersistWithoutStartingSession() async {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let first = LivePreview(defaults: defaults)
        first.size = .quality
        first.compression = .latency
        let second = LivePreview(defaults: defaults)
        XCTAssertEqual(second.size, .quality)
        XCTAssertEqual(second.compression, .latency)
        XCTAssertFalse(second.active)
        XCTAssertFalse(second.attached)
    }

    func testLiveViewBorrowsSessionAndRestoresOnlyUnchangedSettings() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        let before = await script.operations
        XCTAssertFalse(before.contains(.startLiveView))
        preview.start()
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        XCTAssertEqual(preview.picture?.image.cgImage?.width, 40)
        XCTAssertEqual(preview.picture?.image.imageOrientation, .left)
        let canvas = PreviewCanvas(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        canvas.preview = preview
        _ = UIGraphicsImageRenderer(size: canvas.bounds.size).image { _ in
            canvas.draw(canvas.bounds)
            canvas.draw(canvas.bounds)
        }
        let applied = await script.settings
        XCTAssertEqual(applied[PTPPropertyCode.liveViewImageSize.rawValue], Data([2]))
        XCTAssertEqual(applied[PTPPropertyCode.liveViewImageCompression.rawValue], Data([3]))
        await script.changePreviewSize()
        preview.stop()
        try await waitFor(model) { !preview.active }
        let restored = await script.settings
        XCTAssertEqual(restored[PTPPropertyCode.liveViewImageSize.rawValue], Data([3]))
        XCTAssertEqual(restored[PTPPropertyCode.liveViewImageCompression.rawValue], Data([2]))
        XCTAssertNil(preview.picture)
        let ops = await script.operations
        XCTAssertEqual(ops.filter { $0 == .startLiveView }.count, 1)
        XCTAssertEqual(ops.filter { $0 == .endLiveView }.count, 1)
        XCTAssertEqual(ops.filter { $0 == .closeSession }.count, 1)
        guard case .ready = model.phase else { return XCTFail("Session closed by preview") }
        XCTAssertEqual(preview.history.first?.width, 40)
        XCTAssertEqual(preview.history.first?.height, 24)
        XCTAssertEqual(preview.history.first?.sample.drawn, 1)
        XCTAssertFalse(preview.report.contains(model.host))
        XCTAssertFalse(preview.report.contains("fixture-01"))
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        let done = await script.operations
        XCTAssertEqual(done.filter { $0 == .endLiveView }.count, 2)
        XCTAssertEqual(done.last, .closeSession)
        XCTAssertFalse(preview.active)
        XCTAssertEqual(preview.history.count, 2)
    }

    func testUnreadablePreviewDoesNotPublishOrCloseControlSession() async throws {
        let (script, model) = try await previewFixture()
        await script.setFrame(Data([0xff, 0xd8, 0xff, 0xd9]))
        model.preview.start()
        try await waitFor(model) { !model.preview.active }
        XCTAssertNil(model.preview.picture)
        XCTAssertEqual(model.preview.history.first?.unreadable, 1)
        XCTAssertEqual(model.preview.history.first?.result, .startFailed)
        XCTAssertTrue(model.profile?.verified == true)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
    }

    func testRepeatedJPEGAndRecordingDoNotTriggerAnotherDrawOrEndLiveView() async throws {
        let (script, model) = try await previewFixture()
        await script.recordMovie()
        let preview = model.preview
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        let first = preview.picture?.image
        try await waitFor(model) { (preview.current?.sample.received ?? 0) > 2 }
        XCTAssertTrue(first === preview.picture?.image)
        preview.stop()
        try await waitFor(model) { !preview.active }
        let ops = await script.operations
        XCTAssertFalse(ops.contains(.endLiveView))
        XCTAssertFalse(ops.contains(.endMovieRec))
        XCTAssertEqual(preview.history.first?.recordingSeen, true)
        XCTAssertEqual(preview.history.first?.cleanupConfirmed, false)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
    }

    func testBackgroundRetiresPreviewBeforeClosing() async throws {
        let (script, model) = try await previewFixture()
        model.preview.start()
        try await waitFor(model) { model.preview.picture != nil }
        model.setBackground(true)
        try await waitFor(model) { model.phase == .idle }
        let ops = await script.operations
        XCTAssertEqual(ops.filter { $0 == .endLiveView }.count, 1)
        XCTAssertEqual(ops.last, .closeSession)
        XCTAssertEqual(model.preview.history.first?.result, .background)
        XCTAssertNil(model.preview.picture)
    }

    func testTransientBodyBusyKeepsPreviewAndSession() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        await script.busyFrame()
        try await waitFor(model) { preview.current?.sample.received ?? 0 > 8 }
        preview.stop()
        try await waitFor(model) { !preview.active }
        let run = try XCTUnwrap(preview.history.first)
        XCTAssertEqual(run.restarts, 0)
        XCTAssertEqual(run.result, .stopped)
        XCTAssertTrue(run.trace?.entries.contains { $0.kind == .busy && $0.response == 0x2019 } == true)
        XCTAssertTrue(run.trace?.entries.contains { $0.kind == .resumed } == true)
        let ops = await script.operations
        XCTAssertEqual(ops.filter { $0 == .startLiveView }.count, 1)
        model.disconnect()
    }

    func testEventDropIsDistinctFromFrameFailure() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        preview.controls.mark(.shutter)
        await script.loseConnection()
        try await waitFor(model) { !preview.active }
        let run = try XCTUnwrap(preview.history.first)
        XCTAssertEqual(run.loss, .event)
        XCTAssertTrue(run.trace?.entries.contains { $0.kind == .eventClosed } == true)
        XCTAssertEqual(run.bodyAction, .shutter)
        let marker = try XCTUnwrap(preview.controls.history.first { $0.body == .shutter })
        XCTAssertEqual(marker.previewID, run.run_id)
        XCTAssertEqual(marker.sessionID, run.sessionID)
        XCTAssertFalse(run.cleanupConfirmed)
        XCTAssertFalse(preview.controls.report.contains(model.host))
        model.disconnect()
    }

    func testWiFiTransitionRecordsOnlyRelativeTimeAndPresence() throws {
        let watch = WiFiObservation()
        let ap = CameraAP(address: "192.168.2.9", mask: "255.255.255.0", gateway: nil)
        watch.observe(ap, at: 5)
        watch.observe(ap, at: 10)
        watch.observe(nil, at: 30)
        watch.observe(ap, at: 45)
        XCTAssertEqual(watch.sample.changes, 2)
        XCTAssertEqual(watch.sample.lastChangeMS, 45)
        XCTAssertEqual(watch.sample.hasLocalIPv4, true)
        let data = try JSONEncoder().encode(watch.sample)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(ap.address))
    }

    func testNikonQueueWithoutLVCountsFilesAndDestinationsSeparately() async throws {
        let script = CameraScript()
        // Completion first, two objects and a duplicate.
        await script.enqueue([4,0,0,0, 13,64,0,0, 2,64,1,0, 17,0,0,0,
                              2,64,1,0, 18,0,0,0, 2,64,1,0, 17,0,0,0])
        let model = makeModel(script)
        try await approve(model)
        let preview = model.preview
        try await waitFor(model) { preview.signals.polled == 4 }
        XCTAssertFalse(preview.active)
        XCTAssertEqual(preview.signals.additions, 2)
        XCTAssertEqual(preview.signals.duplicates, 1)
        XCTAssertEqual(preview.signals.completions, 1)
        preview.receive(PTPEvent(eventCode: 0x4002, parameters: [18]), pushed: true)
        XCTAssertEqual(preview.signals.duplicates, 2)
        XCTAssertEqual(preview.signals.pushed, 1)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        XCTAssertEqual(model.attempts.first?.signals?.additions, 2)
        XCTAssertNotNil(model.attempts.first?.lastEventPollMS)
        XCTAssertFalse(model.report.contains("handles"))
        model.connect()
        try await waitFor(model) { preview.attached }
        XCTAssertEqual(preview.signals.additions, 0)
        model.disconnect()
    }

    func testCardDifferenceRecoversSilentFilesAndKeepsNamesPrivate() async throws {
        let script = CameraScript()
        await script.enqueue([0,0,0,0])
        let model = makeModel(script)
        try await approve(model)
        let preview = model.preview
        try await waitFor(model) { preview.cards.scans == 1 && !preview.scanning }
        XCTAssertEqual(preview.cards.baseline, 1)
        XCTAssertEqual(preview.cards.incomplete, 0)
        await script.store(17, "A_0002.JPG")
        await script.store(18, "A_0002.NEF")
        preview.receive(PTPEvent(eventCode: 0x4002, parameters: [17]), pushed: true)
        preview.requestScan()
        try await waitFor(model) { preview.cards.raw == 1 && !preview.scanning }
        XCTAssertEqual(preview.cards.added, 2)
        XCTAssertEqual(preview.cards.notified, 1)
        XCTAssertEqual(preview.cards.silent, 1)
        XCTAssertEqual(preview.cards.jpeg, 1)
        // A refused listing is not an empty card.
        await script.refuseListings(true)
        preview.requestScan()
        try await waitFor(model) { preview.cards.incomplete == 1 && !preview.scanning }
        XCTAssertEqual(preview.cards.removed, 0)
        XCTAssertEqual(preview.cards.added, 2)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        XCTAssertEqual(model.attempts.first?.cards?.silent, 1)
        XCTAssertFalse(model.report.contains("A_0002"))
    }

    private func jpeg(_ width: Int, _ height: Int, _ color: UIColor = .cyan) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.5) { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func added(_ handle: UInt32) -> PTPEvent { PTPEvent(eventCode: 0x4002, parameters: [handle]) }

    func testReviewPrefersJPEGOfPairThenSwitchesToNextCut() async throws {
        let (script, model) = try await previewFixture(events: true)
        let preview = model.preview, review = preview.review
        try await waitFor(model) { preview.cards.scans == 1 && !preview.scanning }
        await script.store(17, "A_0002.NEF", image: Data(repeating: 1, count: 4096), thumb: jpeg(160, 120))
        await script.store(18, "A_0002.JPG", image: jpeg(2400, 1600), thumb: jpeg(160, 120))
        preview.receive(added(17), pushed: false)
        preview.receive(added(18), pushed: false)
        try await waitFor(model) { review.current?.outcome == .sharp }
        XCTAssertEqual(review.photo?.width, 2400)
        XCTAssertEqual(review.photo?.sharp, true)
        XCTAssertEqual(review.current?.source, .display)
        XCTAssertNotNil(review.current?.thumbnailMS)
        XCTAssertEqual(review.history.count, 1)
        let first = review.current?.run_id
        await script.store(19, "A_0003.JPG", image: jpeg(1600, 2400), thumb: jpeg(120, 160))
        preview.receive(added(19), pushed: false)
        try await waitFor(model) { review.current?.run_id != first && review.current?.outcome == .sharp }
        XCTAssertEqual(review.photo?.height, 2400)
        XCTAssertEqual(review.current?.imagePortrait, true)
        XCTAssertEqual(review.current?.thumbnailPortrait, true)
        // The same file announced again is not a new cut.
        preview.receive(added(18), pushed: false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(review.photo?.height, 2400)
        XCTAssertEqual(review.history.count, 2)
        XCTAssertFalse(review.report.contains("A_000"))
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        XCTAssertNil(review.photo)
    }

    func testReviewNeverCountsThumbnailOrSmallImageAsSharp() async throws {
        let (script, model) = try await previewFixture(events: true)
        let preview = model.preview, review = preview.review
        try await waitFor(model) { preview.cards.scans == 1 && !preview.scanning }
        // A RAW without an embedded preview keeps the camera thumbnail.
        await script.store(17, "A_0002.NEF", image: Data(repeating: 1, count: 4096), thumb: jpeg(160, 120))
        preview.receive(added(17), pushed: false)
        try await waitFor(model) { review.current?.outcome == .thumbnailOnly }
        XCTAssertEqual(review.photo?.sharp, false)
        await script.store(18, "A_0003.JPG", image: jpeg(640, 424), thumb: jpeg(160, 120))
        preview.receive(added(18), pushed: false)
        try await waitFor(model) { review.current?.outcome == .small }
        XCTAssertEqual(review.photo?.sharp, false)
        // With neither image, the previous cut must leave the screen.
        await script.store(19, "A_0004.JPG")
        preview.receive(added(19), pushed: false)
        try await waitFor(model) { review.current?.outcome == .failed }
        XCTAssertNil(review.photo)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
    }

    func testReviewWaitsForLiveViewAndIgnoresOlderSilentFile() async throws {
        let (script, model) = try await previewFixture(events: true)
        let preview = model.preview, review = preview.review
        try await waitFor(model) { preview.cards.scans == 1 && !preview.scanning }
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        await script.store(18, "A_0003.JPG", image: jpeg(2400, 1600), thumb: jpeg(160, 120), date: "20270103T100005")
        preview.receive(added(18), pushed: false)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(review.current)
        var reads = await script.partialHandles
        XCTAssertTrue(reads.isEmpty)
        preview.stop()
        try await waitFor(model) { review.current?.outcome == .sharp }
        let shown = review.current?.run_id
        // Found only by the card difference, but taken before the displayed cut.
        await script.store(17, "A_0002.JPG", image: jpeg(2000, 1000), thumb: jpeg(160, 120), date: "20270103T100001")
        preview.requestScan()
        try await waitFor(model) { preview.cards.silent == 1 && !preview.scanning }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(review.current?.run_id, shown)
        reads = await script.partialHandles
        XCTAssertFalse(reads.contains(17))
        // A newer silent file is shown.
        await script.store(19, "A_0004.JPG", image: jpeg(2000, 1000), thumb: jpeg(160, 120), date: "20270103T100009")
        preview.requestScan()
        try await waitFor(model) { review.photo?.width == 2000 && review.current?.outcome == .sharp }
        XCTAssertEqual(review.current?.announced, false)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
    }

    func testReviewLevelsLimitWhatIsReadAfterAShot() async throws {
        let (script, model) = try await previewFixture(events: true)
        let preview = model.preview, review = preview.review
        XCTAssertFalse(preview.fastPoll)
        try await waitFor(model) { preview.cards.scans == 1 && !preview.scanning }
        let photo = jpeg(2400, 1600), thumb = jpeg(160, 120)
        review.level = .off
        await script.store(17, "A_0002.JPG", image: photo, thumb: thumb)
        preview.receive(added(17), pushed: false)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(review.current)
        var operations = await script.operations
        XCTAssertFalse(operations.contains(.getThumb))
        XCTAssertEqual(preview.signals.additions, 1)
        // Turning it on does not bring back a shot taken while it was off.
        review.level = .thumbnail
        review.pump()
        XCTAssertNil(review.current)
        await script.store(18, "A_0003.JPG", image: photo, thumb: thumb)
        preview.receive(added(18), pushed: false)
        try await waitFor(model) { review.current?.outcome == .thumbnailOnly }
        XCTAssertEqual(review.current?.readBytes, 0)
        XCTAssertEqual(review.current?.level, .thumbnail)
        review.level = .sharp
        review.smallReads = true
        await script.store(19, "A_0004.JPG", image: photo, thumb: thumb)
        preview.receive(added(19), pushed: false)
        try await waitFor(model) { review.current?.outcome == .sharp }
        XCTAssertEqual(review.current?.readBytes, photo.count)
        XCTAssertEqual(review.current?.partBytes, 262_144)
        XCTAssertEqual(review.current?.pollMS, 750)
        operations = await script.operations
        XCTAssertFalse(operations.contains(.setDevicePropValue))
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
    }

    func testClearingAllReportsKeepsRegistrationAndLiveConnection() async throws {
        let (script, model) = try await previewFixture(events: true)
        let preview = model.preview, review = preview.review
        try await waitFor(model) { preview.cards.scans == 1 && !preview.scanning }
        await script.store(17, "A_0002.JPG", image: jpeg(2400, 1600), thumb: jpeg(160, 120))
        preview.receive(added(17), pushed: false)
        try await waitFor(model) { review.current?.outcome == .sharp }
        preview.controls.mark(.half)
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        model.clearReports()
        XCTAssertFalse(review.history.isEmpty)
        preview.stop()
        try await waitFor(model) { !preview.active }
        XCTAssertTrue(model.reports.allSatisfy { !$0.contents.isEmpty })
        XCTAssertGreaterThan(model.attempts.count, 1)
        let live = model.attempts.first?.id
        model.clearReports()
        XCTAssertTrue(review.history.isEmpty)
        XCTAssertTrue(preview.history.isEmpty)
        XCTAssertTrue(preview.controls.history.isEmpty)
        XCTAssertEqual(model.attempts.map(\.id), [try XCTUnwrap(live)])
        XCTAssertEqual(model.profile?.verified, true)
        XCTAssertTrue(preview.attached)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
        XCTAssertNotNil(model.attempts.first?.endMS)
        model.clearReports()
        XCTAssertTrue(model.reports.allSatisfy { $0.contents.isEmpty })
        XCTAssertNotNil(model.profile)
    }

    func testReviewDecoderAppliesOrientationAndLimitsMemory() async throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg(2400, 1600) as CFData, nil))
        let output = NSMutableData()
        let target = try XCTUnwrap(CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImageFromSource(target, source, 0, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        let decoded = await ReviewDecoder.decode(output as Data, limit: 1200)
        let photo = try XCTUnwrap(decoded)
        XCTAssertEqual(photo.width, 1600)
        XCTAssertEqual(photo.height, 2400)
        XCTAssertEqual(photo.image.size, CGSize(width: 800, height: 1200))
        let broken = await ReviewDecoder.decode(Data([0xFF, 0xD8, 1, 2]), limit: 1200)
        XCTAssertNil(broken)
    }

    func testEmptySlotsDoNotMakeListingsIncomplete() async throws {
        let script = CameraScript()
        await script.enqueue([0,0,0,0])
        // ZR returned both refusals on every listing (M05-AP-02).
        await script.vacate([0x0002_0001: 0x13, 0x0003_0001: 0x08])
        let model = makeModel(script)
        try await approve(model)
        let preview = model.preview
        try await waitFor(model) { preview.cards.scans == 1 && !preview.scanning }
        XCTAssertEqual(preview.cards.incomplete, 0)
        XCTAssertEqual(preview.cards.baseline, 1)
        // A complete listing can now tell that an announced file is absent.
        preview.receive(PTPEvent(eventCode: 0x4002, parameters: [99]), pushed: true)
        try await Task.sleep(for: .milliseconds(5))
        preview.requestScan()
        try await waitFor(model) { preview.cards.scans == 2 && !preview.scanning }
        XCTAssertEqual(preview.cards.unlisted, 1)
        // Busy on the real card is still a failure, not a removed card.
        await script.refuseListings(true)
        preview.requestScan()
        try await waitFor(model) { preview.cards.incomplete == 1 && !preview.scanning }
        XCTAssertEqual(preview.cards.cardChanges, 0)
        await script.refuseListings(false)
        await script.vacate([0x0001_0001: 0x13])
        preview.requestScan()
        try await waitFor(model) { preview.cards.cardChanges == 1 && !preview.scanning }
        XCTAssertEqual(preview.cards.incomplete, 1)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
    }

    func testCardListingStaysOffTheLinkDuringLiveView() async throws {
        let (script, model) = try await previewFixture(events: true)
        let preview = model.preview
        try await waitFor(model) { preview.cards.scans == 1 && !preview.scanning }
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        await script.store(7, "A_0002.JPG")
        await script.enqueue([1,0,0,0, 2,64,1,0, 7,0,0,0])
        try await waitFor(model) { preview.signals.additions == 1 }
        preview.requestScan()
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(preview.cards.scans, 1)
        preview.stop()
        try await waitFor(model) { preview.cards.notified == 1 }
        XCTAssertEqual(preview.cards.added, 1)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
    }

    func testNikonQueueCrossesPreviewBoundariesWithoutResettingSession() async throws {
        let (script, model) = try await previewFixture(events: true)
        let preview = model.preview
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        let notification: [UInt8] = [1,0,0,0, 2,64,1,0, 7,0,0,0]
        await script.enqueue(notification)
        try await waitFor(model) { preview.signals.additions == 1 }
        preview.stop()
        try await waitFor(model) { !preview.active }
        await script.enqueue(notification)
        try await waitFor(model) { preview.signals.duplicates == 1 }
        XCTAssertEqual(preview.signals.additions, 1)
        model.disconnect()
        try await waitFor(model) { model.phase == .idle }
    }

    func testCommandFailureRecoversOnceWithoutReplayingLVOrControls() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        preview.controls.touchEnabled = true
        await script.breakFrame()
        try await waitFor(model) { model.attempts.first?.kind == .recovery && preview.attached }
        let run = try XCTUnwrap(preview.history.first)
        XCTAssertEqual(run.loss, .command)
        XCTAssertTrue(run.trace?.entries.contains { $0.kind == .commandNetwork } == true)
        XCTAssertFalse(preview.report.contains("private endpoint"))
        XCTAssertFalse(preview.controls.report.contains("private endpoint"))
        let ops = await script.operations
        XCTAssertFalse(ops.contains(.endLiveView))
        XCTAssertEqual(ops.filter { $0 == .openSession }.count, 3)
        XCTAssertEqual(ops.filter { $0 == .startLiveView }.count, 1)
        XCTAssertFalse(preview.active)
        XCTAssertFalse(preview.controls.touchEnabled)
        XCTAssertEqual(preview.controls.mode, .tether)
        XCTAssertEqual(model.attempts[1].sessionID, run.sessionID)
        XCTAssertEqual(model.attempts[1].loss, .command)
        XCTAssertNotEqual(model.attempts.first?.sessionID, run.sessionID)
        await script.loseConnection()
        try await waitFor(model) { model.phase == .failed(.dropped) }
        XCTAssertEqual(model.attempts.filter { $0.kind == .recovery }.count, 1)
    }

    func testRemoteReleaseRequiresOptInSingleDriveAndDoesNotRepeat() async throws {
        let (script, model) = try await previewFixture()
        let controls = model.preview.controls
        await script.configurePhoto(drive: 1)
        controls.request(.release)
        XCTAssertFalse(controls.working)
        controls.select(.remote)
        XCTAssertFalse(controls.request(.release, preserveFocus: true))
        controls.request(.release)
        controls.request(.release)
        try await waitFor(model) { !controls.working }
        XCTAssertEqual(controls.history.first?.outcome, .complete)
        XCTAssertNotNil(controls.history.first?.ackMS)
        await script.configurePhoto(drive: 2)
        controls.request(.release)
        try await waitFor(model) { !controls.working }
        XCTAssertEqual(controls.history.first?.outcome, .blocked)
        let ops = await script.operations
        XCTAssertEqual(ops.filter { $0 == .initiateCapture || $0 == .initiateCaptureRecInMedia }.count, 1)
        XCTAssertFalse(ops.contains(.changeCameraMode))
        XCTAssertFalse(ops.contains(.startLiveView))
        model.disconnect()
    }

    func testCurrentFocusReleaseIsExplicitAndDoesNotCarryOverOrRetry() async throws {
        let (script, model) = try await previewFixture(mediaCapture: true)
        let controls = model.preview.controls
        controls.select(.remote)
        await script.configurePhoto(drive: 2)
        XCTAssertTrue(controls.request(.release, preserveFocus: true))
        try await waitFor(model) { !controls.working }
        XCTAssertEqual(controls.history.first?.outcome, .blocked)
        await script.configurePhoto(drive: 1)
        for preserve in [true, false] {
            XCTAssertTrue(controls.request(.release, preserveFocus: preserve))
            XCTAssertFalse(controls.request(.release))
            try await waitFor(model) { !controls.working }
            XCTAssertEqual(controls.history.first?.outcome, .complete)
            XCTAssertEqual(controls.history.first?.preserveFocus, preserve)
        }
        let sorts = await script.captureSorts
        XCTAssertEqual(sorts, [0xFFFF_FFFF, 0xFFFF_FFFE])
        model.disconnect()
    }

    func testRemoteApertureUsesDescriptorAndVerifiesRestore() async throws {
        let (script, model) = try await previewFixture()
        let controls = model.preview.controls
        await script.configurePhoto(drive: 1)
        controls.select(.remote)
        controls.request(.aperture)
        try await waitFor(model) { !controls.working }
        let row = try XCTUnwrap(controls.history.first)
        XCTAssertEqual(row.outcome, .restored)
        XCTAssertEqual(row.before, 400)
        XCTAssertEqual(row.readback, 560)
        XCTAssertEqual(row.after, 400)
        let settings = await script.settings
        XCTAssertEqual(settings[PTPPropertyCode.fNumber.rawValue], Data([0x90,1]))
        model.disconnect()
    }

    func testRecordingOnBodyCannotBeStoppedRemotelyOrTriggerRelease() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        await script.configurePhoto(drive: 1)
        await script.recordMovie()
        preview.controls.select(.remote)
        preview.start()
        try await waitFor(model) { preview.controls.recording == true }
        preview.controls.request(.movieStop)
        preview.controls.request(.release)
        try await waitFor(model) { !preview.controls.working }
        preview.stop()
        try await waitFor(model) { !preview.active }
        let ops = await script.operations
        XCTAssertFalse(ops.contains(.endMovieRec))
        XCTAssertFalse(ops.contains(.initiateCapture))
        XCTAssertFalse(ops.contains(.initiateCaptureRecInMedia))
        XCTAssertFalse(ops.contains(.endLiveView))
        model.disconnect()
    }

    func testTouchAFRequiresCurrentDisplayedGridAndRunsAtSafePoint() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        await script.configurePhoto(drive: 1)
        await script.enableAF()
        preview.controls.select(.remote)
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        let grid = try XCTUnwrap(preview.picture?.grid)
        preview.controls.touchEnabled = true
        let point = FocusGrid.Point(x: 2000, y: 1500)
        preview.controls.request(.focus, point: point, displayed: nil)
        XCTAssertFalse(preview.controls.working)
        preview.controls.request(.focus, point: point, displayed: grid)
        try await waitFor(model) { !preview.controls.working }
        XCTAssertEqual(preview.controls.history.first?.outcome, .moved)
        let ops = await script.operations
        XCTAssertEqual(ops.filter { $0 == .changeAfArea || $0 == .afDrive }, [.changeAfArea, .afDrive])
        model.disconnect()
        try await waitFor(model) { !preview.active }
    }

    func testHiddenLandscapeTapDrivesImmediatelyAndRefinesOnlyOnRetap() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        await script.configurePhoto(drive: 1)
        await script.enableAF()
        await script.simulateAreaBias()
        preview.controls.select(.remote)
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        let grid = try XCTUnwrap(preview.picture?.grid)
        let rect = CGRect(x: 0, y: 0, width: 600, height: 400)
        let view = FocusViewport(grid: grid, bounds: rect, image: rect, fill: false)
        preview.controls.touchEnabled = true
        await script.previousFocusMissed()
        XCTAssertTrue(preview.controls.request(.focus, point: .init(x: 4200, y: 2000),
                                               displayed: grid, viewport: view, hiddenControls: true))
        try await waitFor(model) { preview.controls.history.first?.afOffset != nil }
        let first = try XCTUnwrap(preview.controls.history.first)
        XCTAssertNil(first.afCorrectionMS)
        XCTAssertEqual(first.afOffset?.dxPt, -7)
        XCTAssertTrue(preview.controls.request(.focus, point: .init(x: 4200, y: 2000),
                                               displayed: grid, viewport: view, hiddenControls: true, afInputMS: 60))
        try await waitFor(model) { preview.controls.history.first?.id != first.id &&
            preview.controls.history.first?.afOffset != nil }
        let row = try XCTUnwrap(preview.controls.history.first)
        XCTAssertEqual(row.outcome, .moved)
        XCTAssertEqual(row.afTap?.hiddenControls, true)
        XCTAssertEqual(row.afBeforeCorrection?.dxPt, -7)
        XCTAssertEqual(row.afBeforeCorrection?.inside, false)
        XCTAssertNotNil(row.afCorrectionMS)
        XCTAssertEqual(row.afOffset?.dxPt, -2)
        XCTAssertEqual(row.afOffset?.inside, true)
        let x = await script.focusX
        XCTAssertEqual(x, 4250)
        let ops = await script.operations
        XCTAssertEqual(ops.filter { $0 == .changeAfArea || $0 == .afDrive },
                       [.changeAfArea, .afDrive, .changeAfArea, .afDrive])
        XCTAssertEqual(row.afInputMS, 60)
        model.disconnect()
        try await waitFor(model) { !preview.active }
    }

    func testNewTapCanReplaceOnlyAnAFCompletionWait() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        let controls = preview.controls
        await script.configurePhoto(drive: 1)
        await script.enableAF()
        await script.simulateCompletion(Array(repeating: 0x2019, count: 100))
        controls.select(.remote)
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        controls.touchEnabled = true
        let grid = try XCTUnwrap(preview.picture?.grid)
        XCTAssertTrue(controls.request(.focus, point: .init(x: 1500, y: 1000), displayed: grid))
        await controls.drain()
        XCTAssertFalse(controls.request(.release))
        try await waitFor(model) {
            controls.request(.focus, point: .init(x: 3000, y: 2000), displayed: grid)
        }
        try await waitFor(model) { !controls.working }
        XCTAssertEqual(controls.history.prefix(2).map(\.outcome), [.moved, .superseded])
        let ops = await script.operations
        XCTAssertEqual(ops.filter { $0 == .afDrive }.count, 2)
        XCTAssertFalse(ops.contains(.initiateCapture))
        model.disconnect()
        try await waitFor(model) { !preview.active }
    }

    func testAFOffsetUsesPrimaryAreaEvenWhenAnotherSubjectIsSelected() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        await script.configurePhoto(drive: 1)
        await script.enableAF()
        await script.showSelectedSubject(rotation: .landscape)
        preview.controls.select(.remote)
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        XCTAssertEqual(preview.picture?.focus?.selectedBoxIndex, 1)
        let grid = try XCTUnwrap(preview.picture?.grid)
        XCTAssertEqual(grid.rotation, 0)
        let rect = CGRect(x: 0, y: 0, width: 600, height: 400)
        let view = FocusViewport(grid: grid, bounds: rect, image: rect, fill: false)
        preview.controls.touchEnabled = true
        XCTAssertTrue(preview.controls.request(.focus, point: .init(x: 2970, y: 2010),
                                               displayed: grid, viewport: view))
        try await waitFor(model) { preview.controls.history.first?.afOffset != nil }
        let offset = try XCTUnwrap(preview.controls.history.first?.afOffset)
        XCTAssertNil(preview.controls.history.first?.afCorrectionMS)
        XCTAssertTrue(offset.landscape && offset.inside)
        XCTAssertEqual(offset.boxCount, 2)
        XCTAssertEqual(offset.dxPt, 3)
        XCTAssertEqual(offset.dyPt, -1)
        model.disconnect()
        try await waitFor(model) { !preview.active }
    }

    func testMagnifiedAFUsesWindowOnceAndUpdatesOverlayOnRepeatedJPEG() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        await script.configurePhoto(drive: 1)
        await script.enableAF()
        await script.magnify()
        preview.controls.select(.remote)
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        let grid = try XCTUnwrap(preview.picture?.grid)
        XCTAssertEqual(grid.width, 3000)
        XCTAssertEqual(grid.originX, 1500)
        XCTAssertEqual(preview.picture?.focus?.boxes.first?.centerX, 1500)
        preview.controls.touchEnabled = true
        var old = grid
        old.originX = 0
        let point = FocusGrid.Point(x: 1500, y: 1000)
        XCTAssertFalse(preview.controls.request(.focus, point: point, displayed: old))
        XCTAssertTrue(preview.controls.request(.focus, point: point, displayed: grid))
        try await waitFor(model) { !preview.controls.working }
        let x = await script.focusX
        XCTAssertEqual(x, 3000)
        let sequence = preview.picture?.sequence
        await script.confirmFocus()
        try await waitFor(model) { preview.picture?.focus?.focusResult == .focused }
        XCTAssertEqual(preview.picture?.sequence, sequence)
        model.disconnect()
        try await waitFor(model) { !preview.active }
    }

    func testAFDriveMissAndReleaseBusyKeepFetchingFramesWithoutResending() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        let controls = preview.controls
        await script.configurePhoto(drive: 1)
        await script.enableAF()
        controls.select(.remote)
        preview.start()
        try await waitFor(model) { preview.picture != nil }
        controls.touchEnabled = true
        for action in [CameraAction.focus, .release] {
            let terminal: UInt16 = action == .focus ? 0xA002 : 0x2001
            await script.simulateCompletion([0x2019, 0x2019, terminal])
            controls.request(action, point: .init(x: 1500, y: 2000), displayed: preview.picture?.grid)
            controls.request(.release)
            try await waitFor(model) { !controls.working }
            let row = try XCTUnwrap(controls.history.first)
            XCTAssertEqual(row.action, action)
            XCTAssertNotNil(row.ackMS)
            if action == .focus {
                XCTAssertEqual(row.outcome, .outOfFocus)
                XCTAssertEqual(row.response, 0xA002)
                XCTAssertNotNil(row.afDriveMS)
            } else {
                XCTAssertEqual(row.outcome, .complete)
            }
            let ops = await script.operations
            let writes: [PTPOperationCode] = action == .focus ? [.afDrive] : [.initiateCapture, .initiateCaptureRecInMedia]
            XCTAssertEqual(ops.filter { writes.contains($0) }.count, 1)
            let start = try XCTUnwrap(ops.lastIndex(where: { writes.contains($0) }))
            let polls = ops.indices.filter { $0 > start && ops[$0] == .deviceReady }
            XCTAssertEqual(polls.count, 3)
            for (a, b) in zip(polls, polls.dropFirst()) {
                XCTAssertTrue(ops[a..<b].contains(.getLiveViewImageEx))
            }
        }
        model.disconnect()
        try await waitFor(model) { !preview.active }
    }

    func testRemoteRecordingNeedsLiveHeaderAndStopsOwnTakeOnly() async throws {
        let (script, model) = try await previewFixture()
        let preview = model.preview
        await script.configureMovie()
        preview.controls.select(.remote)
        preview.controls.request(.movieStart)
        try await waitFor(model) { !preview.controls.working }
        XCTAssertEqual(preview.controls.history.first?.outcome, .blocked)
        preview.start()
        try await waitFor(model) { preview.controls.recording == false }
        preview.controls.request(.movieStart)
        try await waitFor(model) { preview.controls.ownsMovie && !preview.controls.working }
        preview.controls.request(.movieStop)
        try await waitFor(model) { preview.controls.recording == false && !preview.controls.working }
        let ops = await script.operations
        XCTAssertEqual(ops.filter { $0 == .startMovieRecInCard || $0 == .endMovieRec },
                       [.startMovieRecInCard, .endMovieRec])
        model.disconnect()
        try await waitFor(model) { !preview.active }
    }

    func testInputAndFailureClassification() async {
        XCTAssertEqual(CameraCandidate.localAddress(" 172.20.10.2 "), "172.20.10.2")
        for invalid in ["localhost", "300.1.2.3", "192.168.1.1:80", "8.8.8.8", "127.0.0.1", "10.0.0.01"] {
            XCTAssertNil(CameraCandidate.localAddress(invalid))
        }
        XCTAssertEqual(LinkFailure.classify(NativeCameraSessionError.initFailed(.busy)), .busy)
        XCTAssertEqual(LinkFailure.classify(NativeCameraSessionError.localNetworkPermissionDenied), .permission)
        XCTAssertEqual(LinkFailure.classify(NativeCameraSessionError.savedProfileRequired), .profileRequired)
    }
}
