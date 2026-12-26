import XCTest
@testable import BoardCore

private struct Item: ReminderAttributes {
    var id = UUID()
    var title = "항목"
    var role: BoardRole = .task
    var isCompleted = false
    var dueDate: Date? = nil
    var hasDueTime = false
    var startDate: Date? = nil
    var endDate: Date? = nil
    var isAllDay = false
    var reminders: [Reminder] = []
    var recurrence: Recurrence? = nil
}

final class ReminderTests: XCTestCase {
    let cal = Calendar.test

    func testTimedOffsets() {
        let due = cal.at(2026, 12, 10, 15, 0)
        XCTAssertEqual(Reminder.minutesBefore(0).fireDate(anchor: due, allDay: false, calendar: cal), due)
        XCTAssertEqual(Reminder.minutesBefore(30).fireDate(anchor: due, allDay: false, calendar: cal), cal.at(2026, 12, 10, 14, 30))
        XCTAssertEqual(Reminder.minutesBefore(1440).fireDate(anchor: due, allDay: false, calendar: cal), cal.at(2026, 12, 9, 15, 0))
    }

    func testAllDayOffsets() {
        let day = cal.at(2026, 12, 10)
        XCTAssertEqual(Reminder.daysBefore(0, minuteOfDay: 540).fireDate(anchor: day, allDay: true, calendar: cal), cal.at(2026, 12, 10, 9, 0))
        XCTAssertEqual(Reminder.daysBefore(1, minuteOfDay: 20 * 60).fireDate(anchor: day, allDay: true, calendar: cal), cal.at(2026, 12, 9, 20, 0))
        // A timed-style alarm on an all-day item counts back from 09:00.
        XCTAssertEqual(Reminder.minutesBefore(60).fireDate(anchor: day, allDay: true, calendar: cal), cal.at(2026, 12, 10, 8, 0))
    }

    func testConversionBetweenModes() {
        XCTAssertEqual(Reminder.minutesBefore(30).converted(toAllDay: true), .daysBefore(0, minuteOfDay: 540))
        XCTAssertEqual(Reminder.minutesBefore(1440).converted(toAllDay: true), .daysBefore(1, minuteOfDay: 540))
        XCTAssertEqual(Reminder.minutesBefore(0).converted(toAllDay: true), .daysBefore(0, minuteOfDay: 540))
        XCTAssertEqual(Reminder.daysBefore(2, minuteOfDay: 600).converted(toAllDay: false), .minutesBefore(2880))
        XCTAssertEqual(Reminder.minutesBefore(15).converted(toAllDay: false), .minutesBefore(15))
    }

    func testRemindersRoundTripThroughJSON() throws {
        let list: [Reminder] = [.minutesBefore(10), .daysBefore(1, minuteOfDay: 540)]
        let data = try JSONEncoder().encode(list)
        XCTAssertEqual(try JSONDecoder().decode([Reminder].self, from: data), list)
    }

    func testPlanSkipsCompletedUndatedAndPast() {
        let now = cal.at(2026, 12, 10, 12, 0)
        let open = Item(title: "열림", dueDate: cal.at(2026, 12, 10, 15, 0), hasDueTime: true, reminders: [.minutesBefore(30), .minutesBefore(240)])
        let done = Item(isCompleted: true, dueDate: cal.at(2026, 12, 11, 15, 0), hasDueTime: true, reminders: [.minutesBefore(0)])
        let undated = Item(reminders: [.minutesBefore(0)])
        let event = Item(title: "회의", role: .event, startDate: cal.at(2026, 12, 11, 10, 0), endDate: cal.at(2026, 12, 11, 11, 0), reminders: [.minutesBefore(10)])
        let plain = Item(role: .board, dueDate: cal.at(2026, 12, 11), reminders: [.minutesBefore(0)])

        let plan = ReminderPlanner.plan([event, open, done, undated, plain], now: now, calendar: cal)
        XCTAssertEqual(plan.map(\.fireDate), [cal.at(2026, 12, 10, 14, 30), cal.at(2026, 12, 11, 9, 50)])
        XCTAssertEqual(plan.map(\.title), ["열림", "회의"])
        XCTAssertEqual(plan.last?.end, cal.at(2026, 12, 11, 11, 0))
    }

    func testSameMinuteRingsOnceAndLimitKeepsSoonest() {
        let now = cal.at(2026, 12, 1)
        let twin = Item(dueDate: cal.at(2026, 12, 2), hasDueTime: false,
                        reminders: [.daysBefore(0, minuteOfDay: 540), .minutesBefore(0)])
        XCTAssertEqual(ReminderPlanner.plan([twin], now: now, calendar: cal).count, 1)

        let many = (1...10).map { Item(dueDate: cal.at(2026, 12, 1 + $0, 9, 0), hasDueTime: true, reminders: [.minutesBefore(0)]) }
        let limited = ReminderPlanner.plan(Array(many.reversed()), now: now, calendar: cal, limit: 3)
        XCTAssertEqual(limited.map(\.fireDate), [cal.at(2026, 12, 2, 9, 0), cal.at(2026, 12, 3, 9, 0), cal.at(2026, 12, 4, 9, 0)])
    }

    func testIdentifierIsStableAndCarriesBoardID() {
        let item = Item(dueDate: cal.at(2026, 12, 20, 9, 0), hasDueTime: true, reminders: [.minutesBefore(5)])
        let a = ReminderPlanner.plan([item], now: cal.at(2026, 12, 1), calendar: cal)
        let b = ReminderPlanner.plan([item], now: cal.at(2026, 12, 2), calendar: cal)
        XCTAssertEqual(a.map(\.identifier), b.map(\.identifier))
        XCTAssertEqual(a.first.flatMap { PlannedReminder.boardID(fromIdentifier: $0.identifier) }, item.id)
        XCTAssertNil(PlannedReminder.boardID(fromIdentifier: "snooze.x"))
    }

    func testChosenTimeIgnoresTheItemsDate() {
        let now = cal.at(2026, 12, 10, 12, 0)
        let ring = cal.at(2026, 12, 11, 18, 20)
        let undated = Item(title: "날짜 없음", reminders: [.at(ring), .at(cal.at(2026, 12, 10, 11, 0)), .minutesBefore(5)])
        let plan = ReminderPlanner.plan([undated], now: now, calendar: cal)
        XCTAssertEqual(plan.map(\.fireDate), [ring], "past and relative alarms are left out")
        XCTAssertNil(plan.first?.anchor)

        XCTAssertEqual(Reminder.at(ring).fireDate(anchor: cal.at(2027, 1, 1), allDay: true, calendar: cal), ring)
        XCTAssertEqual(Reminder.at(ring).converted(toAllDay: true), .at(ring))
        XCTAssertTrue(ReminderPlanner.plan([Item(isCompleted: true, reminders: [.at(ring)])], now: now, calendar: cal).isEmpty)
    }

    func testChosenTimeFollowsARepeatingItem() {
        let old = cal.at(2026, 12, 10, 15, 0), new = cal.at(2026, 12, 17, 15, 0)
        XCTAssertEqual(Reminder.at(cal.at(2026, 12, 9, 20, 0)).moved(from: old, to: new, calendar: cal), .at(cal.at(2026, 12, 16, 20, 0)))
        XCTAssertEqual(Reminder.minutesBefore(5).moved(from: old, to: new, calendar: cal), .minutesBefore(5))
    }

    func testSuggestedTime() {
        let now = cal.at(2026, 12, 10, 12, 20)
        XCTAssertEqual(Reminder.suggestedTime(anchor: cal.at(2026, 12, 12, 15, 0), now: now, calendar: cal), cal.at(2026, 12, 12, 9, 0))
        XCTAssertEqual(Reminder.suggestedTime(anchor: cal.at(2026, 12, 10), now: now, calendar: cal), cal.at(2026, 12, 10, 13, 0))
        XCTAssertEqual(Reminder.suggestedTime(anchor: nil, now: now, calendar: cal), cal.at(2026, 12, 10, 13, 0))
    }

    // MARK: Morning summary

    private func digests(_ items: [Item], external: [DigestEvent] = [], now: Date, days: Int = 3) -> [DailyDigest] {
        DailyDigestPlanner.plan(items, external: external, now: now, calendar: cal, days: days) {
            let parts = self.cal.dateComponents([.hour, .minute], from: $0)
            return "\(parts.hour!):\(parts.minute!)"
        }
    }

    func testDigestRingsAtSevenStartingWithTheNextMorning() {
        XCTAssertEqual(digests([], now: cal.at(2026, 12, 10, 6, 59)).map(\.fireDate),
                       [10, 11, 12].map { cal.at(2026, 12, $0, 7, 0) })
        let after = digests([], now: cal.at(2026, 12, 10, 7, 0))
        XCTAssertEqual(after.map(\.fireDate), [11, 12, 13].map { cal.at(2026, 12, $0, 7, 0) })
        XCTAssertEqual(after.first?.identifier, "digest.2026-12-11")
        XCTAssertEqual(after.first?.title, "오늘은 예정된 일정과 태스크가 없어요")
        XCTAssertEqual(after.first?.body, "")
    }

    func testDigestListsThatDay() {
        let items = [
            Item(title: "보고서", dueDate: cal.at(2026, 12, 11)),
            Item(title: "전화", dueDate: cal.at(2026, 12, 11, 9, 30), hasDueTime: true),
            Item(title: "끝난 일", isCompleted: true, dueDate: cal.at(2026, 12, 11)),
            Item(title: "어제 일", dueDate: cal.at(2026, 12, 10)),
            Item(title: "날짜 없음"),
            Item(title: "회의", role: .event, startDate: cal.at(2026, 12, 11, 10, 0), endDate: cal.at(2026, 12, 11, 11, 0)),
            // Whole days end at midnight after the last day: this one is over by the 11th.
            Item(title: "어제 휴가", role: .event, startDate: cal.at(2026, 12, 10), endDate: cal.at(2026, 12, 11), isAllDay: true),
            Item(title: "출장", role: .event, startDate: cal.at(2026, 12, 10, 14, 0), endDate: cal.at(2026, 12, 12, 9, 0)),
        ]
        let holiday = DigestEvent(title: "기념일", start: cal.at(2026, 12, 11), end: cal.at(2026, 12, 12), isAllDay: true)
        let plan = digests(items, external: [holiday], now: cal.at(2026, 12, 10, 20, 0))
        XCTAssertEqual(plan[0].title, "오늘 일정 3개, 태스크 2개")
        XCTAssertEqual(plan[0].body, "종일 기념일\n계속 출장\n10:0 회의\n○ 9:30 전화\n○ 보고서\n밀린 태스크 1개")
        XCTAssertEqual(plan[1].title, "오늘 일정 1개")
        XCTAssertEqual(plan[1].body, "계속 출장\n밀린 태스크 3개")
    }

    func testDigestShortensLongDays() {
        let items = (1...12).map { Item(title: "일 \($0)", dueDate: cal.at(2026, 12, 11)) }
        let lines = digests(items, now: cal.at(2026, 12, 10, 20, 0))[0].body.split(separator: "\n")
        XCTAssertEqual(lines.count, 8)
        XCTAssertEqual(lines.last, "외 5개")
    }
}
