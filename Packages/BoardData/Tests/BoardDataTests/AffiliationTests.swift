import XCTest
import SwiftData
import BoardCore
@testable import BoardData

@MainActor
final class AffiliationStoreTests: XCTestCase {
    private var container: ModelContainer!
    private var store: BoardStore!

    override func setUp() async throws {
        container = try Persistence.makeInMemoryContainer()
        store = BoardStore(context: container.mainContext)
    }

    func testMovesCarryOrFollow() throws {
        let shop = try store.addAffiliation(name: "가게").id, app = try store.addAffiliation(name: "서비스").id
        let root = try store.createRoot(title: "A", in: .projects)
        store.setAffiliations([shop], for: root)
        let child = store.createChild(title: "B", in: root)
        XCTAssertEqual(child.affiliations, [shop])

        // Out to the top of an area: keeps what it followed.
        try store.move(child, to: .category(.areas))
        XCTAssertEqual(child.ownAffiliations, [shop])

        // Back under a board with the same one: follows again, so a later change reaches it.
        try store.move(child, to: .board(root))
        XCTAssertNil(child.ownAffiliations)
        store.setAffiliations([app], for: root)
        XCTAssertEqual(child.affiliations, [app])

        // From the inbox into a board: the board decides.
        let task = try store.createFromCollection(title: "t", role: .task)
        store.setAffiliations([shop], for: task)
        try store.move(task, to: .board(root))
        XCTAssertEqual(task.affiliations, [app])

        // Set on purpose, it stays through a move.
        let other = try store.createRoot(title: "C", in: .areas)
        store.setAffiliations([shop], for: other)
        try store.move(other, to: .board(root))
        XCTAssertEqual(other.affiliations, [shop])
        store.setAffiliations(nil, for: other)
        XCTAssertEqual(other.affiliations, [app])
    }

    func testDeletingLeavesTheOthers() throws {
        let shop = try store.addAffiliation(name: "가게"), app = try store.addAffiliation(name: "서비스")
        let both = try store.createRoot(title: "A", in: .projects), one = try store.createRoot(title: "B", in: .projects)
        store.setAffiliations([shop.id, app.id], for: both)
        store.setAffiliations([shop.id], for: one)
        let kept = app.id
        try store.delete(shop)
        try store.save()
        XCTAssertEqual(both.affiliations, [kept])
        XCTAssertEqual(one.affiliations, [])
        XCTAssertEqual(try store.affiliations().map(\.name), ["서비스"])
    }

    func testSameNameFromTwoDevicesBecomesOne() throws {
        let first = try store.addAffiliation(name: "가게"), second = try store.addAffiliation(name: "가게 ")
        second.createdAt = first.createdAt.addingTimeInterval(5)
        let board = try store.createRoot(title: "A", in: .projects)
        store.setAffiliations([second.id], for: board)
        let kept = first.id
        XCTAssertEqual(try store.repairTree(), 1)
        XCTAssertEqual(try store.affiliations().map(\.id), [kept])
        XCTAssertEqual(board.affiliations, [kept])
    }

    /// A store written by the previous build opens with every board still there.
    func testOpensStoreFromV2() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("V2-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let schema = Schema(versionedSchema: SchemaV2.self)
            let old = try ModelContainer(for: schema, configurations: ModelConfiguration("Boards", schema: schema, url: url, cloudKitDatabase: .none))
            let root = SchemaV2.Board(title: "예전 보드", category: .projects)
            let child = SchemaV2.Board(title: "안의 태스크", role: .task)
            old.mainContext.insert(root)
            old.mainContext.insert(child)
            child.parent = root
            try old.mainContext.save()
        }
        let schema = Persistence.schema
        let new = try ModelContainer(for: schema, migrationPlan: BoardMigrationPlan.self,
                                     configurations: ModelConfiguration("Boards", schema: schema, url: url, cloudKitDatabase: .none))
        let boards = try BoardStore(context: new.mainContext).allBoards()
        XCTAssertEqual(Set(boards.map(\.title)), ["예전 보드", "안의 태스크"])
        XCTAssertEqual(boards.first { $0.role == .task }?.parent?.title, "예전 보드")
        XCTAssertTrue(boards.allSatisfy { $0.affiliations.isEmpty })
    }
}
