import XCTest
@testable import NikoSync

final class CardLedgerTests: XCTestCase {
    private func ledger(_ cards: [UInt32: Set<UInt32>] = [1: [10, 11]]) -> CardLedger {
        var ledger = CardLedger()
        ledger.absorb(cards, complete: true, startMS: 0, endMS: 20)
        return ledger
    }

    func testListingSeparatesNotifiedLateAndSilentFiles() {
        var ledger = ledger()
        XCTAssertEqual(ledger.audit.baseline, 2)
        XCTAssertEqual(ledger.audit.added, 0)
        ledger.announce(12, at: 100)
        ledger.announce(12, at: 150)
        ledger.absorb([1: [10, 11, 12, 13, 14]], complete: true, startMS: 200, endMS: 240)
        ledger.announce(13, at: 300)
        let audit = ledger.audit
        XCTAssertEqual(audit.added, 3)
        XCTAssertEqual(audit.notified, 1)
        XCTAssertEqual(audit.maxLagMS, 140)
        XCTAssertEqual(audit.late, 1)
        XCTAssertEqual(audit.silent, 1)
        XCTAssertEqual(audit.unlisted, 0)
        XCTAssertEqual(audit.maxDurationMS, 40)
        // Listing the same files again must not register them twice.
        ledger.absorb([1: [10, 11, 12, 13, 14]], complete: true, startMS: 400, endMS: 410)
        XCTAssertEqual(ledger.audit.added, 3)
    }

    func testFailedListingIsNeverAnEmptyOrCompleteCard() {
        var ledger = ledger([1: [10], 2: [20]])
        ledger.announce(21, at: 50)
        ledger.absorb([1: [10]], complete: false, startMS: 100, endMS: 120)
        XCTAssertEqual(ledger.audit.removed, 0)
        XCTAssertEqual(ledger.audit.cardChanges, 0)
        XCTAssertEqual(ledger.audit.incomplete, 1)
        XCTAssertEqual(ledger.audit.unlisted, 0)
        ledger.absorb([1: [10], 2: [20, 21]], complete: true, startMS: 200, endMS: 220)
        XCTAssertEqual(ledger.audit.added, 1)
        XCTAssertEqual(ledger.audit.notified, 1)
    }

    func testUnlistedNotificationWaitsForACompleteListingStartedLater() {
        var ledger = ledger()
        ledger.announce(12, at: 100)
        ledger.absorb([1: [10, 11]], complete: true, startMS: 90, endMS: 130)
        XCTAssertEqual(ledger.audit.unlisted, 0)
        ledger.absorb([1: [10, 11]], complete: true, startMS: 200, endMS: 210)
        XCTAssertEqual(ledger.audit.unlisted, 1)
        ledger.absorb([1: [10, 11, 12]], complete: true, startMS: 300, endMS: 310)
        XCTAssertEqual(ledger.audit.unlisted, 0)
        ledger.absorb([1: [10, 11]], complete: true, startMS: 400, endMS: 410)
        XCTAssertEqual(ledger.audit.unlisted, 0)
        XCTAssertEqual(ledger.audit.removed, 1)
        XCTAssertEqual(ledger.audit.added, 1)
    }

    func testCaptureDuringBaselineStaysUncertain() {
        var ledger = CardLedger()
        ledger.announce(11, at: 5)
        ledger.absorb([1: [10, 11]], complete: true, startMS: 0, endMS: 20)
        ledger.announce(10, at: 30)
        XCTAssertEqual(ledger.audit.uncertain, 2)
        XCTAssertEqual(ledger.audit.added, 0)
        XCTAssertEqual(ledger.audit.silent, 0)
    }

    func testReturnedCardGetsANewBaseline() {
        var ledger = ledger([1: [10], 2: [20]])
        ledger.absorb([1: [10]], complete: true, startMS: 100, endMS: 110)
        XCTAssertEqual(ledger.audit.cardChanges, 1)
        ledger.absorb([1: [10], 2: [20, 21, 22]], complete: true, startMS: 200, endMS: 210)
        XCTAssertEqual(ledger.audit.added, 0)
        XCTAssertEqual(ledger.audit.baseline, 4)
    }

    func testRawPairCountsTwoFilesAndFoldersAreExcluded() {
        var ledger = ledger()
        ledger.absorb([1: [10, 11, 12, 13, 14]], complete: true, startMS: 100, endMS: 110)
        XCTAssertEqual(ledger.unread.map(\.handle), [12, 13, 14])
        ledger.classify(.init(storage: 1, handle: 12), as: CardLedger.kind(format: 0x3801, filename: "A_0001.JPG"))
        ledger.classify(.init(storage: 1, handle: 13), as: CardLedger.kind(format: 0x3000, filename: "A_0001.NEF"))
        ledger.classify(.init(storage: 1, handle: 14), as: CardLedger.kind(format: 0x3001, filename: "101NZ_R"))
        let audit = ledger.audit
        XCTAssertEqual(audit.added, 2)
        XCTAssertEqual(audit.jpeg, 1)
        XCTAssertEqual(audit.raw, 1)
        XCTAssertEqual(audit.unread, 0)
    }
}
