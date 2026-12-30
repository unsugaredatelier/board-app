import XCTest
import SwiftData
import BoardCore
@testable import BoardData

@MainActor
final class CaptureStoreTests: XCTestCase {
    private var container: ModelContainer!
    private var store: BoardStore!

    override func setUp() async throws {
        container = try Persistence.makeInMemoryContainer()
        store = BoardStore(context: container.mainContext)
    }

    func testSavingAndTakingBack() throws {
        let shop = try store.addAffiliation(name: "가게").id
        let old = try store.createRoot(title: "예전 보드", in: .areas)
        let project = Board(title: "구정 준비"), task = Board(title: "포장재 주문", role: .task), inside = Board(title: "점검", role: .task)
        // The inner one comes first on purpose.
        let receipt = try store.add([
            CapturedItem(board: task, place: .captured(project)),
            CapturedItem(board: project, note: "작년보다 일찍", place: .category(.projects), affiliations: [shop]),
            CapturedItem(board: inside, place: .board(old), affiliations: [shop]),
        ])
        try store.save()

        XCTAssertEqual(project.category, .projects)
        XCTAssertTrue(task.parent === project)
        XCTAssertEqual(task.affiliations, [shop])
        XCTAssertNil(task.ownAffiliations)
        XCTAssertEqual(project.items?.first?.markdown, "작년보다 일찍")
        XCTAssertEqual(old.ownAffiliations, [shop], "소속이 없던 보드도 정해짐")

        XCTAssertTrue(try store.undo(receipt))
        try store.save()
        XCTAssertEqual(try store.allBoards().map(\.title), ["예전 보드"])
    }

    func testUndoKeepsWhatWasUsedSince() throws {
        let project = Board(title: "A")
        let receipt = try store.add([CapturedItem(board: project, place: .category(.inbox))])
        store.createChild(title: "B", in: project, role: .task)
        try store.save()
        XCTAssertFalse(try store.undo(receipt))
        XCTAssertEqual(try store.allBoards().count, 2)
    }
}
