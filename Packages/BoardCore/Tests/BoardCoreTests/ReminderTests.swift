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
}
