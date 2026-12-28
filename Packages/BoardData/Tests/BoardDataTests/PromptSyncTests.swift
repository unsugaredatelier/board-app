import XCTest
import SwiftData
@testable import BoardData

@MainActor
final class PromptSyncTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    func testSavesOnceEditingPauses() {
        var pacer = SavePacer(quiet: 1, limit: 8)
        XCTAssertFalse(pacer.shouldSave(pending: 1, now: start))
        XCTAssertFalse(pacer.shouldSave(pending: 2, now: start + 0.9))
        XCTAssertFalse(pacer.shouldSave(pending: 2, now: start + 1.5))
        XCTAssertTrue(pacer.shouldSave(pending: 2, now: start + 2))
    }

    func testNonstopEditingStillSaves() {
        var pacer = SavePacer(quiet: 1, limit: 8)
        var saves: [Int] = []
        for tick in 0...40 where pacer.shouldSave(pending: tick, now: start + Double(tick) / 2) {
            saves.append(tick)
            pacer.saved(successfully: true)
        }
        XCTAssertEqual(saves, [16, 33])
    }

    func testFailedSaveWaitsForANewEdit() {
        var pacer = SavePacer(quiet: 1, limit: 8)
        _ = pacer.shouldSave(pending: 1, now: start)
        XCTAssertTrue(pacer.shouldSave(pending: 1, now: start + 1))
        pacer.saved(successfully: false)
        XCTAssertFalse(pacer.shouldSave(pending: 1, now: start + 60))
        XCTAssertFalse(pacer.shouldSave(pending: 2, now: start + 61))
        XCTAssertTrue(pacer.shouldSave(pending: 2, now: start + 62))
    }

    func testPendingEditsFollowTheText() throws {
        // The context doesn't keep its container alive.
        let container = try Persistence.makeInMemoryContainer()
        defer { withExtendedLifetime(container) {} }
        let store = BoardStore(context: container.mainContext)
        XCTAssertNil(store.pendingEdits)
        let board = try store.createRoot(title: "보드", in: .inbox)
        try store.save()
        XCTAssertNil(store.pendingEdits)
        board.title = "보드 1"
        let first = store.pendingEdits
        XCTAssertNotNil(first)
        XCTAssertEqual(store.pendingEdits, first)
        board.title = "보드 12"
        XCTAssertNotEqual(store.pendingEdits, first)
        try store.save()
        store.delete(board)
        XCTAssertNotNil(store.pendingEdits)
    }

    func testUnsentUntilAnUploadThatStartedAfterTheSave() {
        let monitor = SyncMonitor()
        XCTAssertFalse(monitor.hasUnsentChanges)
        monitor.noteSave(at: start + 10)
        XCTAssertTrue(monitor.hasUnsentChanges)
        monitor.handle(type: .export, issue: nil, started: start + 5, ended: start + 11)
        XCTAssertTrue(monitor.hasUnsentChanges)
        monitor.handle(type: .import, issue: nil, started: start + 12, ended: start + 13)
        XCTAssertTrue(monitor.hasUnsentChanges)
        monitor.handle(type: .export, issue: nil, started: start + 12, ended: start + 13)
        XCTAssertFalse(monitor.hasUnsentChanges)
    }
}
