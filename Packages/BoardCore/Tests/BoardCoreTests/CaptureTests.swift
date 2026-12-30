import XCTest
@testable import BoardCore

final class CaptureTests: XCTestCase {
    private let cal = Calendar.test
    private let home = UUID(), shop = UUID(), app = UUID()

    /// Sunday 27 December 2026, 10:00.
    private var context: CaptureContext {
        CaptureContext(boards: [.init(id: home, path: "Projects › 이사 준비", affiliations: ["개인"])],
                       affiliations: [.init(id: shop, name: "가게"), .init(id: app, name: "Studio")],
                       hints: "냉장 = 매장 냉장고", corrections: [.init(title: "우유", kind: .task, place: "잡무")],
                       now: cal.at(2026, 12, 27, 10), calendar: cal)
    }

    private func item(_ changes: [String: Any] = [:]) -> [String: Any] {
        ["title": "일", "note": "", "kind": "task", "place": "inbox", "affiliations": [String](),
         "date": NSNull(), "time": NSNull(), "end_date": NSNull(), "end_time": NSNull(), "repeat": "none",
         "alarm_minutes_before": NSNull(), "question": NSNull(), "options": [[String: Any]]()].merging(changes) { $1 }
    }

    private func response(_ items: [[String: Any]], status: String = "completed") throws -> Data {
        let answer = String(decoding: try JSONSerialization.data(withJSONObject: ["items": items]), as: UTF8.self)
        return try JSONSerialization.data(withJSONObject: ["status": status, "output": [
            ["type": "reasoning", "summary": [String]()],
            ["type": "message", "content": [["type": "output_text", "text": answer]]],
        ]] as [String: Any])
    }

    private func drafts(_ items: [String: Any]...) throws -> [CaptureDraft] {
        try CaptureReply.drafts(from: response(items), context: context)
    }

    private func option(_ label: String, _ changes: [(String, String)]) -> [String: Any] {
        ["label": label, "changes": changes.map { ["field": $0.0, "value": $0.1] }]
    }

    func testRepeatCodesReadBack() {
        for code in ["daily", "weekly", "weekly:MO,WE/2", "monthly:last_workday", "monthly/3", "yearly"] {
            XCTAssertEqual((CaptureReply.recurrence(code) ?? nil)?.code, code)
        }
    }

    // MARK: Request

    func testRequestCarriesTheContextAndAStrictSchema() throws {
        let data = try CaptureRequest.body(text: "우유 사기", context: context, model: "gpt-6.2-sol")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "gpt-6.2-sol")
        XCTAssertEqual(body["store"] as? Bool, false)
        let input = try XCTUnwrap(body["input"] as? [[String: String]])
        XCTAssertEqual(input.map { $0["role"] }, ["developer", "user"])
        let said = try XCTUnwrap(input[1]["content"])
        for part in ["2026-12-27 (일) 10:00", "2026-12-29 (화)", "b1: Projects › 이사 준비 [개인]", "- 가게", "냉장 = 매장 냉장고", "- 우유 → task, 잡무"] {
            XCTAssertTrue(said.contains(part), part)
        }
        XCTAssertTrue(said.hasSuffix("우유 사기"))
        // The rules never change, so they can be cached.
        XCTAssertEqual(input[0]["content"], CaptureRequest.rules)

        let format = try XCTUnwrap((body["text"] as? [String: Any])?["format"] as? [String: Any])
        XCTAssertEqual(format["strict"] as? Bool, true)
        func check(_ schema: [String: Any]) throws {
            if let properties = schema["properties"] as? [String: [String: Any]] {
                XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
                XCTAssertEqual(schema["required"] as? [String], properties.keys.sorted())
                try properties.values.forEach(check)
            }
            if let items = schema["items"] as? [String: Any] { try check(items) }
        }
        try check(XCTUnwrap(format["schema"] as? [String: Any]))
    }

    // MARK: Reply

    func testPlaces() throws {
        let all = try drafts(
            item(["title": "구정 준비", "kind": "board", "place": "projects", "affiliations": ["가게", "모르는 곳"]]),
            item(["place": "item:0"]),
            item(["place": "b1"]),
            item(["place": "b7"]),      // no such board
            item(["place": "item:1"]),  // a task holds nothing
            item(["place": "chores"]))
        XCTAssertEqual(all.map(\.place), [.area(.projects), .draft(all[0].id), .board(home), .area(.inbox), .area(.inbox), .area(.chores)])
        XCTAssertEqual(all[0].affiliations, [shop])
    }

    func testBoardsNeverHoldEachOther() throws {
        let all = try drafts(
            item(["kind": "board", "place": "item:1"]),
            item(["kind": "board", "place": "projects", "question": "어디에?", "options": [option("앞의 것 안", [("place", "item:0")]), option("위", [])]]),
            item(["kind": "board", "place": "item:2"]))
        XCTAssertEqual(all.map(\.place), [.draft(all[1].id), .area(.projects), .area(.inbox)])
        XCTAssertNil(all[1].question, "답이 하나뿐이면 묻지 않음")
    }

    func testDates() throws {
        let all = try drafts(
            item(["kind": "event", "date": "2026-12-29", "time": "15:30"]),
            item(["kind": "event", "date": "2026-12-30", "end_date": "2027-01-02"]),
            item(["date": "2026-02-30", "time": "25:00"]),
            item(["date": "2026-12-31"]),
            item(["kind": "event"]))
        XCTAssertEqual(all.map(\.kind), [.event, .event, .task, .task, .task])
        let timings = all.map { $0.timing(now: context.now, calendar: cal) }
        XCTAssertEqual(timings[0].start, cal.at(2026, 12, 29, 15, 30))
        XCTAssertEqual(timings[0].end, cal.at(2026, 12, 29, 16, 30))
        XCTAssertFalse(timings[0].allDay)
        XCTAssertEqual(timings[1].start, cal.at(2026, 12, 30))
        XCTAssertEqual(timings[1].end, cal.at(2027, 1, 3))
        XCTAssertNil(timings[2].start)
        XCTAssertEqual(timings[3].start, cal.at(2026, 12, 31))
        XCTAssertTrue(timings[3].allDay)
        XCTAssertNil(timings[4].start)
    }

    func testRepeats() throws {
        let all = try drafts(
            item(["repeat": "weekly:MO,WE/2", "time": "09:00"]),
            item(["repeat": "monthly:last_workday"]),
            item(["repeat": "monthly:workday_on_or_before", "date": "2027-01-10"]),
            item(["repeat": "weekly:XX"]),
            item(["repeat": "yearly", "date": "2027-02-09"]))
        let timings = all.map { $0.timing(now: context.now, calendar: cal) }
        XCTAssertEqual(all[0].recurrence, Recurrence(frequency: .weekly, interval: 2, weekdays: [2, 4]))
        XCTAssertEqual(timings[0].start, cal.at(2026, 12, 28, 9))
        XCTAssertEqual(timings[1].start, cal.at(2026, 12, 31))
        // 10 January 2027 is a Sunday.
        XCTAssertEqual(timings[2].recurrence?.workday, .onOrBeforeDay)
        XCTAssertEqual(timings[2].recurrence?.anchorDay, 10)
        XCTAssertNil(all[3].recurrence)
        XCTAssertEqual(timings[4].recurrence?.anchorDay, 9)
    }

    func testAlarms() throws {
        let all = try drafts(item(["date": "2026-12-29", "time": "15:00", "alarm_minutes_before": 30]),
                             item(["date": "2026-12-29", "alarm_minutes_before": 1440]),
                             item(["alarm_minutes_before": 10]))
        let alarms = all.map { $0.timing(now: context.now, calendar: cal).reminders }
        XCTAssertEqual(alarms, [[.minutesBefore(30)], [.daysBefore(1, minuteOfDay: Reminder.defaultMinuteOfDay)], []])
    }

    // MARK: Questions

    func testAnsweringAgainLeavesNothingBehind() throws {
        let draft = try drafts(item(["title": "월말정산", "place": "areas", "question": "반복할까요?", "options": [
            option("이번만", [("date", "2026-12-31")]),
            option("매달 마지막 평일", [("repeat", "monthly:last_workday"), ("affiliations", "가게|Studio")]),
            option("엉뚱한 답", [("repeat", "가끔")]),
        ]]))[0]
        XCTAssertEqual(draft.options.map(\.label), ["이번만", "매달 마지막 평일"])
        let monthly = draft.answered(draft.options[1], original: draft)
        XCTAssertEqual(monthly.recurrence?.workday, .lastOfMonth)
        XCTAssertEqual(monthly.affiliations, [shop, app])
        let once = monthly.answered(draft.options[0], original: draft)
        XCTAssertNil(once.recurrence)
        XCTAssertEqual(once.affiliations, [])
        XCTAssertEqual(once.day, cal.at(2026, 12, 31))
    }

    func testAnEventWaitingForItsDate() throws {
        let draft = try drafts(item(["kind": "event", "question": "언제예요?", "options": [
            option("내일", [("date", "2026-12-28")]), option("아직 몰라요", []),
        ]]))[0]
        XCTAssertEqual(draft.kind, .task)
        let tomorrow = draft.answered(draft.options[0], original: draft)
        XCTAssertEqual(tomorrow.kind, .event)
        XCTAssertEqual(tomorrow.answered(draft.options[1], original: draft).kind, .task)
    }

    // MARK: Failures

    func testFailures() throws {
        func error(_ status: Int, _ body: String = "{}") -> CaptureError { CaptureReply.error(status: status, data: Data(body.utf8)) }
        XCTAssertEqual(error(401), .badKey)
        XCTAssertEqual(error(404), .noAccess)
        XCTAssertEqual(error(429), .busy)
        XCTAssertEqual(error(503, "<html>"), .busy)
        XCTAssertEqual(error(429, #"{"error":{"message":"m","type":"insufficient_quota","code":"insufficient_quota"}}"#), .outOfCredit)
        XCTAssertEqual(error(400, #"{"error":{"message":"m","type":"invalid_request_error","code":null}}"#), .other("m"))

        func thrown(_ data: Data) -> CaptureError? {
            do { _ = try CaptureReply.drafts(from: data, context: context); return nil } catch { return error as? CaptureError }
        }
        XCTAssertEqual(thrown(try response([item()], status: "incomplete")), .cutOff)
        XCTAssertEqual(thrown(try response([])), .unreadable)
        XCTAssertEqual(thrown(Data("nope".utf8)), .unreadable)
        XCTAssertEqual(thrown(Data(#"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal","refusal":"no"}]}]}"#.utf8)), .refused)
    }
}
