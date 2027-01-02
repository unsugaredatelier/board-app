import XCTest
import SwiftData
import BoardCore
@testable import BoardData

@MainActor
final class BoardCopyTests: XCTestCase {
    private var container: ModelContainer!
    private var store: BoardStore!
    private var shop: UUID!
    private var home: UUID!
    private var project: Board!
    private let now = ISO8601DateFormatter().date(from: "2026-12-30T01:00:00Z")!
    private let seoul = TimeZone(identifier: "Asia/Seoul")!

    override func setUp() async throws {
        container = try Persistence.makeInMemoryContainer()
        store = BoardStore(context: container.mainContext)
        shop = try store.addAffiliation(name: "가게").id
        home = try store.addAffiliation(name: "집").id
        project = try store.createRoot(title: "이사 준비", in: .projects)
        store.setAffiliations([shop], for: project)
        try store.save()
    }

    private func records(excluded: Set<UUID> = [], at date: Date? = nil) throws -> [BoardCopy.Record] {
        try BoardCopy(store: store, excluded: excluded, now: date ?? now, timeZone: seoul).records()
    }

    private func object(_ id: UUID, in records: [BoardCopy.Record]) throws -> [String: Any] {
        let record = try XCTUnwrap(records.first { $0.id == id.uuidString })
        return try XCTUnwrap(JSONSerialization.jsonObject(with: record.json) as? [String: Any])
    }

    func testPicturesAndFilesStayHere() throws {
        let picture = store.addItem(.image, to: project)
        picture.fileName = "영수증.png"
        picture.assetData = Data("PICTURE-BYTES".utf8)
        project.drawingData = Data("DRAWING-BYTES".utf8)
        let all = try records()
        let text = all.map { String(decoding: $0.json, as: UTF8.self) }.joined()
        XCTAssertTrue(text.contains("영수증.png"))
        for secret in ["PICTURE-BYTES", "DRAWING-BYTES"] {
            XCTAssertFalse(text.contains(secret))
            XCTAssertFalse(text.contains(Data(secret.utf8).base64EncodedString()))
        }
    }

    func testOnlyWhatChangedGetsAnotherHash() throws {
        let card = store.addItem(.document, to: project)
        card.markdown = "처음"
        let before = Dictionary(uniqueKeysWithValues: try records().map { ($0.id, $0.hash) })
        // The next day nothing is different.
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: try records(at: now.addingTimeInterval(86_400)).map { ($0.id, $0.hash) }), before)
        card.markdown = "나중"
        let after = Dictionary(uniqueKeysWithValues: try records().map { ($0.id, $0.hash) })
        XCTAssertEqual(after.filter { before[$0.key] != $0.value }.map(\.key), [card.id.uuidString])
    }

    func testExcludedAffiliations() throws {
        let private1 = try store.createRoot(title: "집 보드", in: .areas)
        store.setAffiliations([home], for: private1)
        let inside = store.createChild(title: "집 안 보드", in: private1)
        let card = store.addItem(.sticky, to: inside)
        card.text = "비밀"
        let both = try store.createRoot(title: "둘 다", in: .areas)
        store.setAffiliations([home, shop], for: both)
        let unsorted = try store.createRoot(title: "미분류", in: .inbox)

        let kept = try records(excluded: [home])
        let ids = Set(kept.map(\.id))
        for gone in [private1.id, inside.id, card.id] { XCTAssertFalse(ids.contains(gone.uuidString)) }
        for stays in [project.id, both.id, unsorted.id] { XCTAssertTrue(ids.contains(stays.uuidString)) }
        let text = kept.map { String(decoding: $0.json, as: UTF8.self) }.joined()
        XCTAssertFalse(text.contains("\"집\""), "뺀 소속의 이름도 보내지 않음")
        XCTAssertTrue(try records().contains { $0.id == card.id.uuidString })
    }

    func testLongCardsAreCut() throws {
        let card = store.addItem(.document, to: project)
        card.markdown = String(repeating: "가", count: BoardCopy.cardLimit + 5)
        let object = try object(card.id, in: try records())
        XCTAssertEqual((object["body"] as? String)?.count, BoardCopy.cardLimit)
        XCTAssertNotNil(((object["data"] as? [String: Any])?["out"] as? [String: Any])?["cut_off"])
    }

    func testKeys() {
        let key = CopyClient.newKey()
        XCTAssertEqual(key.count, 64)
        XCTAssertTrue(key.allSatisfy { "0123456789abcdef".contains($0) })
        XCTAssertNotEqual(key, CopyClient.newKey())
    }
}

/// Runs against a real server on this computer, started by `server/test/parity.mjs`.
@MainActor
final class CopyParityTests: XCTestCase {
    private let shop = "가게"
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func testSameAnswersAsOnThisComputer() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let base = environment["BOARD_SERVER"].flatMap(URL.init(string:)), let file = environment["BOARD_PARITY_FILE"] else {
            throw XCTSkip("서버 없이 도는 테스트")
        }
        let now = Date(), seoul = TimeZone(identifier: "Asia/Seoul")!
        let container = try Persistence.makeInMemoryContainer()
        let store = BoardStore(context: container.mainContext)
        let home = try store.addAffiliation(name: "집").id
        try store.addAffiliation(name: shop)
        try store.save()
        let tools = BoardTools(store: store, now: now, timeZone: seoul)
        func day(_ days: Int) -> String { tools.day(now.addingTimeInterval(Double(days) * 86_400)) }
        @discardableResult func make(_ kind: String, _ title: String, _ more: [String: Any]) throws -> String {
            try XCTUnwrap(try tools.call("create_item", ["kind": kind, "title": title].merging(more) { $1 })["id"] as? String)
        }
        func board(_ id: String) throws -> Board { try XCTUnwrap(try store.board(id: XCTUnwrap(UUID(uuidString: id)))) }

        // Something of everything.
        let move = try make("board", "이사 준비", ["area": "projects", "affiliations": [shop]])
        let sub = try make("board", "짐 싸기", ["board_id": move])
        let old = try make("board", "지난 일", ["area": "archives", "affiliations": ["집", shop]])
        let quote = try make("task", "견적 받기", ["board_id": move, "date": day(-2), "note": "세 곳에서 받기"])
        try make("task", "상자 사기", ["board_id": sub, "date": day(3), "time": "15:00", "repeat": "weekly"])
        try make("task", "전화하기", ["board_id": quote])
        try make("task", "지난 태스크", ["board_id": old, "date": day(1)])
        let done = try make("task", "끝난 일", ["board_id": move, "date": day(-5)])
        _ = try tools.call("complete_task", ["id": done])
        let weekly = try make("event", "주간 회의", ["board_id": move, "date": day(-20), "time": "10:00", "repeat": "weekly"])
        _ = try tools.call("update_item", ["id": weekly, "occurrence_date": day(1), "scope": "this", "time": "14:00"])
        try make("event", "여행", ["board_id": sub, "date": day(2), "end_date": day(6)])
        try make("event", "밤샘", ["board_id": sub, "date": day(4), "time": "22:00", "end_date": day(5), "end_time": "02:00"])
        try make("event", "월급날", ["board_id": move, "date": day(-40), "repeat": "monthly:workday_on_or_before"])
        try make("board", "집 보드", ["area": "areas", "affiliations": ["집"], "note": "집에만 있는 글"])
        _ = try tools.call("add_card", ["board_id": sub, "text": "# 목록\n\n[[이사 준비]] 참고\n" + String(repeating: "긴 글 ", count: 9_000) + "\nKey는 서랍에"])
        _ = try tools.call("add_card", ["board_id": move, "kind": "sticky", "text": "우유 2개"])
        _ = try tools.call("add_card", ["board_id": move, "kind": "link", "text": "업체", "url": "https://example.com/a?b=1&c=2"])
        try board(old).drawingData = Data([1])
        try board(old).drawingText = "손으로 쓴 우유"
        let picture = store.addItem(.image, to: try board(move))
        picture.fileName = "방.png"
        picture.y = 900
        let items = try board(move).items ?? []
        let arrow = store.addItem(.arrow, to: try board(move))
        arrow.fromID = items.first?.id
        arrow.toID = picture.id
        try store.save()

        // The first device turns it on, another one joins with the same key.
        let key = CopyClient.newKey()
        let client = CopyClient(base: base, key: key)
        let before = try await client.state()
        XCTAssertFalse(before.on)
        let on = try await client.turnOn()
        XCTAssertTrue(on.on)
        XCTAssertEqual(on.mcpURL, base.absoluteString + "/mcp")
        let sync = CopySync(store: store, client: client, ledgerURL: folder.appending(path: "a.json"))
        try await sync.run(now: now, timeZone: seoul)
        let sent = sync.ledger
        XCTAssertGreaterThan(sent.sent.count, 15)

        // Left out, and back in.
        _ = try await client.exclude([home])
        try await sync.run(now: now, timeZone: seoul)
        XCTAssertLessThan(sync.ledger.sent.count, sent.sent.count)
        _ = try await client.exclude([])
        let again = CopySync(store: store, client: client, ledgerURL: folder.appending(path: "a.json"))
        XCTAssertEqual(again.ledger, sync.ledger, "앱을 다시 열어도 이어서")
        try await again.run(now: now, timeZone: seoul)
        XCTAssertEqual(again.ledger.sent, sent.sent)

        // A device that has nothing yet empties nothing.
        let emptyContainer = try Persistence.makeInMemoryContainer()
        let empty = BoardStore(context: emptyContainer.mainContext)
        try await CopySync(store: empty, client: client, ledgerURL: folder.appending(path: "b.json")).run(now: now, timeZone: seoul)
        do {
            _ = try await CopyClient(base: base, key: CopyClient.newKey()).turnOn()
            XCTFail("다른 열쇠를 받아 줌")
        } catch { XCTAssertEqual(error as? CopyError, .notOwner) }

        // Changed and deleted after the first upload.
        let gone = try make("board", "곧 지울 보드", ["board_id": move])
        try await again.run(now: now, timeZone: seoul)
        store.delete(try board(gone))
        _ = try tools.call("update_item", ["id": quote, "title": "견적 다시 받기"])
        try await again.run(now: now, timeZone: seoul)

        let longCard = try XCTUnwrap(try board(sub).items?.first { $0.kind == .document }).id.uuidString
        let calls: [(String, [String: Any])] = [
            ("list_boards", [:]), ("list_boards", ["include_archives": true]), ("list_boards", ["area": "archives"]),
            ("get_board", ["id": move]), ("get_board", ["id": sub]), ("get_board", ["id": old]), ("get_board", ["id": quote]), ("get_board", ["id": weekly]),
            ("get_card", ["id": longCard]), ("get_card", ["id": longCard, "offset": 20_000]),
            ("search", ["query": "우유"]), ("search", ["query": "key는"]), ("search", ["query": "이사"]), ("search", ["query": "곧 지울"]), ("search", ["query": "example.com"]),
            ("list_tasks", [:]), ("list_tasks", ["status": "all", "include_archives": true]), ("list_tasks", ["status": "done"]),
            ("list_tasks", ["due_from": day(-3), "due_to": day(2)]), ("list_tasks", ["board_id": move]),
            ("list_events", ["from": day(-30), "to": day(60)]), ("list_events", ["from": day(5), "to": day(5)]),
        ]
        let expected = try calls.map { ["name": $0.0, "arguments": $0.1, "answer": try tools.call($0.0, $0.1)] as [String: Any] }
        try JSONSerialization.data(withJSONObject: ["key": key, "calls": expected]).write(to: URL(filePath: file))
    }
}
