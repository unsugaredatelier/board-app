import XCTest
import SwiftData
import BoardCore
@testable import BoardData

@MainActor
final class BoardToolsTests: XCTestCase {
    private var container: ModelContainer!
    private var store: BoardStore!
    private var tools: BoardTools!
    private var shop: UUID!
    private var project: Board!

    /// Wednesday 30 December 2026, 10:00 in Seoul.
    private let now = ISO8601DateFormatter().date(from: "2026-12-30T01:00:00Z")!

    override func setUp() async throws {
        container = try Persistence.makeInMemoryContainer()
        store = BoardStore(context: container.mainContext)
        tools = BoardTools(store: store, now: now, timeZone: TimeZone(identifier: "Asia/Seoul")!)
        shop = try store.addAffiliation(name: "가게").id
        project = try store.createRoot(title: "이사 준비", in: .projects)
        store.setAffiliations([shop], for: project)
        try store.save()
    }

    private func id(_ item: [String: Any]) -> String { item["id"] as? String ?? "" }

    private func assertFails(_ name: String, _ arguments: [String: Any], _ part: String, line: UInt = #line) {
        XCTAssertThrowsError(try tools.call(name, arguments), line: line) {
            XCTAssertTrue($0.localizedDescription.contains(part), $0.localizedDescription, line: line)
        }
        XCTAssertFalse(store.context.hasChanges, "실패한 호출은 아무것도 바꾸지 않음", line: line)
    }

    func testListsAndReads() throws {
        let old = try store.createRoot(title: "지난 일", in: .archives)
        let card = store.addItem(.document, to: project)
        card.markdown = String(repeating: "가", count: 25_000) + "\n열쇠는 서랍에"
        try store.save()

        let all = try tools.call("list_boards", [:])
        XCTAssertEqual(all["now"] as? String, "2026-12-30 10:00")
        XCTAssertEqual((all["boards"] as? [[String: Any]])?.map { $0["path"] as? String }, ["Projects › 이사 준비"])
        XCTAssertEqual((try tools.call("list_boards", ["area": "archives"])["boards"] as? [[String: Any]])?.map(id), [old.id.uuidString])

        let cards = try tools.call("get_board", ["id": project.id.uuidString])["cards"] as? [[String: Any]]
        XCTAssertEqual((cards?.first?["text"] as? String)?.count, 4_000)
        XCTAssertNotNil(cards?.first?["truncated"])
        let page = try tools.call("get_card", ["id": card.id.uuidString, "offset": 20_000])
        XCTAssertTrue((page["text"] as? String)?.hasSuffix("열쇠는 서랍에") == true)
        XCTAssertNil(page["next_offset"])
        let found = try tools.call("search", ["query": "서랍"])["cards"] as? [[String: Any]]
        XCTAssertEqual(found?.map(id), [card.id.uuidString])
    }

    func testCreatingFollowsTheAffiliationRule() throws {
        assertFails("create_item", ["kind": "board", "title": "새 일", "area": "projects"], "가게")
        assertFails("create_item", ["kind": "board", "title": "새 일", "area": "projects", "affiliations": ["없는 곳"]], "없는 곳")
        let made = try tools.call("create_item", ["kind": "board", "title": "새 일", "area": "projects", "affiliations": ["가게"], "note": "메모"])
        let board = try XCTUnwrap(try store.board(id: XCTUnwrap(UUID(uuidString: id(made)))))
        XCTAssertEqual(board.affiliations, [shop])
        XCTAssertEqual(board.items?.first?.markdown, "메모")
        let inside = try tools.call("create_item", ["kind": "task", "title": "포장", "board_id": project.id.uuidString])
        XCTAssertEqual(inside["affiliations"] as? [String], ["가게"])
        let loose = try tools.call("create_item", ["kind": "task", "title": "우유"])
        XCTAssertEqual(loose["path"] as? String, "수집함 › 우유")
        assertFails("move_item", ["id": id(loose), "area": "chores"], "가게")
        XCTAssertEqual(try tools.call("move_item", ["id": id(loose), "area": "chores", "affiliations": ["가게"]])["path"] as? String, "잡무 › 우유")
        assertFails("move_item", ["id": project.id.uuidString, "board_id": id(inside)], "inside itself")
    }

    func testDatesAreChecked() throws {
        assertFails("create_item", ["kind": "event", "title": "회의"], "date")
        assertFails("create_item", ["kind": "task", "title": "a", "date": "2026-02-30"], "real date")
        assertFails("create_item", ["kind": "event", "title": "a", "date": "2026-12-31", "time": "15:00", "end_time": "14:00"], "not after")
        assertFails("create_item", ["kind": "task", "title": "a", "due": "2026-12-31"], "no argument")
        assertFails("list_tasks", ["status": "late"], "one of")
        assertFails("delete_item", ["id": project.id.uuidString], "no tool")
    }

    func testTaskDatesAndCompletion() throws {
        let task = try tools.call("create_item", ["kind": "task", "title": "정산", "date": "2026-12-29", "time": "09:00", "repeat": "weekly:TU", "alarm_minutes_before": 30])
        XCTAssertEqual(task["overdue"] as? Bool, true)
        XCTAssertEqual(task["has_alarm"] as? Bool, true)
        let done = try tools.call("complete_task", ["id": id(task)])
        XCTAssertEqual(done["date"] as? String, "2027-01-05")
        XCTAssertEqual(done["done"] as? Bool, false)

        let whole = try tools.call("update_item", ["id": id(task), "time": NSNull(), "title": "월말 정산"])
        XCTAssertNil(whole["time"])
        XCTAssertEqual(whole["title"] as? String, "월말 정산")
        XCTAssertEqual(whole["repeat"] as? String, "weekly:TU")
        let cleared = try tools.call("update_item", ["id": id(task), "date": NSNull()])
        XCTAssertNil(cleared["date"])
        XCTAssertNil(cleared["repeat"])
        assertFails("update_item", ["id": id(task), "time": "10:00"], "needs a `date`")

        _ = try tools.call("create_item", ["kind": "task", "title": "영수증", "board_id": id(task)])
        assertFails("complete_task", ["id": id(task)], "1 open tasks")
        XCTAssertEqual(try tools.call("complete_task", ["id": id(task), "include_subtasks": true])["done"] as? Bool, true)
        XCTAssertEqual((try tools.call("list_tasks", [:])["tasks"] as? [Any])?.count, 0)
        XCTAssertEqual((try tools.call("list_tasks", ["status": "done"])["tasks"] as? [Any])?.count, 2)
    }

    func testMovingAnEventKeepsItsLength() throws {
        let event = try tools.call("create_item", ["kind": "event", "title": "미팅", "date": "2026-12-31", "time": "14:00", "end_time": "16:00"])
        let moved = try tools.call("update_item", ["id": id(event), "date": "2027-01-02", "time": "10:00"])
        XCTAssertEqual([moved["date"], moved["time"], moved["end_time"]] as? [String], ["2027-01-02", "10:00", "12:00"])
        let allDay = try tools.call("update_item", ["id": id(event), "time": NSNull(), "end_date": "2027-01-03"])
        XCTAssertEqual([allDay["date"], allDay["end_date"]] as? [String], ["2027-01-02", "2027-01-03"])
        XCTAssertNil(allDay["time"])
        let timed = try tools.call("update_item", ["id": id(event), "time": "09:00"])
        XCTAssertEqual([timed["end_date"], timed["end_time"]] as? [String], ["2027-01-02", "10:00"])
    }

    func testMovingOneOccurrence() throws {
        let event = try tools.call("create_item", ["kind": "event", "title": "주간 회의", "date": "2027-01-04", "time": "10:00", "repeat": "weekly"])
        assertFails("update_item", ["id": id(event), "date": "2027-01-12"], "repeats")
        assertFails("update_item", ["id": id(event), "date": "2027-01-12", "occurrence_date": "2027-01-10", "scope": "this"], "does not take place")
        let single = try tools.call("update_item", ["id": id(event), "date": "2027-01-12", "occurrence_date": "2027-01-11", "scope": "this"])
        XCTAssertNotEqual(id(single), id(event))
        XCTAssertNil(single["repeat"])
        func dates() throws -> [String] {
            (try tools.call("list_events", ["from": "2027-01-01", "to": "2027-01-20"])["events"] as? [[String: Any]])?.compactMap { $0["date"] as? String } ?? []
        }
        XCTAssertEqual(try dates(), ["2027-01-04", "2027-01-12", "2027-01-18"])
        _ = try tools.call("update_item", ["id": id(event), "repeat": NSNull()])
        XCTAssertEqual(try dates(), ["2027-01-04", "2027-01-12"])
    }

    func testCards() throws {
        let made = try tools.call("add_card", ["board_id": project.id.uuidString, "text": "하나\n둘\n둘"])
        assertFails("edit_card", ["id": id(made), "old_text": "둘", "new_text": "셋"], "2 times")
        assertFails("edit_card", ["id": id(made), "old_text": "넷", "new_text": "셋"], "not in the card")
        XCTAssertEqual(try tools.call("edit_card", ["id": id(made), "old_text": "하나\n", "new_text": ""])["text"] as? String, "둘\n둘")
        XCTAssertEqual(try tools.call("edit_card", ["id": id(made), "append": "끝"])["text"] as? String, "둘\n둘\n끝")
        XCTAssertEqual(project.items?.first?.isPlaced, false)
        assertFails("add_card", ["board_id": project.id.uuidString, "kind": "link", "url": "javascript:alert(1)"], "http")
    }
}
