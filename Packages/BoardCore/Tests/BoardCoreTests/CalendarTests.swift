import XCTest
@testable import BoardCore

final class OccurrenceTests: XCTestCase {
    private let cal = Calendar.test

    private func event(_ start: Date, _ end: Date, allDay: Bool = false, _ rule: Recurrence?) -> Node {
        let node = Node("회의", role: .event)
        node.startDate = start; node.endDate = end; node.isAllDay = allDay; node.recurrence = rule
        return node
    }

    private func week(_ y: Int, _ m: Int, _ d: Int) -> DateInterval {
        DateInterval(start: cal.at(y, m, d), end: cal.date(byAdding: .day, value: 7, to: cal.at(y, m, d))!)
    }

    func testOneOffEventAppearsOnlyWhereItRuns() {
        let trip = event(cal.at(2026, 12, 30), cal.at(2027, 1, 3), allDay: true, nil)
        XCTAssertEqual(Occurrences.of(trip, overlapping: week(2026, 12, 28), calendar: cal).count, 1)
        XCTAssertEqual(Occurrences.of(trip, overlapping: week(2027, 1, 3), calendar: cal).count, 0, "끝은 포함하지 않음")
    }

    func testWeeklyEventStartedYearsAgo() {
        let rule = Recurrence(frequency: .weekly, weekdays: [2, 5])
        let standup = event(cal.at(2019, 1, 7, 10), cal.at(2019, 1, 7, 11), rule)
        let spans = Occurrences.of(standup, overlapping: week(2026, 12, 21), calendar: cal)
        XCTAssertEqual(spans.map(\.start), [cal.at(2026, 12, 21, 10), cal.at(2026, 12, 24, 10)])
        XCTAssertEqual(spans.last?.end, cal.at(2026, 12, 24, 11))
    }

    func testEverySecondWeekKeepsItsRhythmAfterSkippingAhead() {
        let biweekly = event(cal.at(2026, 1, 5, 9), cal.at(2026, 1, 5, 10), Recurrence(frequency: .weekly, interval: 2))
        var walked: [Date] = []
        var date = cal.at(2026, 1, 5, 9)
        while date < cal.at(2027, 1, 1) { walked.append(date); date = cal.date(byAdding: .day, value: 14, to: date)! }
        let all = Occurrences.of(biweekly, overlapping: DateInterval(start: cal.at(2026, 11, 1), end: cal.at(2027, 1, 1)), calendar: cal)
        XCTAssertEqual(all.map(\.start), walked.filter { $0 >= cal.at(2026, 11, 1) })
    }

    func testMonthlyOnThe31stAndSpansOverMidnight() {
        let monthly = event(cal.at(2026, 1, 31, 22), cal.at(2026, 2, 1, 1), Recurrence(frequency: .monthly))
        let spans = Occurrences.of(monthly, overlapping: DateInterval(start: cal.at(2026, 2, 28), end: cal.at(2026, 4, 1)), calendar: cal)
        XCTAssertEqual(spans.map(\.start), [cal.at(2026, 2, 28, 22), cal.at(2026, 3, 31, 22)])
        // The day after midnight still shows it.
        XCTAssertEqual(Occurrences.of(monthly, overlapping: DateInterval(start: cal.at(2026, 3, 1), end: cal.at(2026, 3, 2)), calendar: cal).count, 1)
    }

    func testExcludedAndEndedOccurrencesAreGone() {
        var rule = Recurrence(frequency: .daily, endDate: cal.at(2026, 12, 25, 23, 59))
        rule.excluded = [cal.at(2026, 12, 23, 8)]
        let run = event(cal.at(2026, 12, 21, 8), cal.at(2026, 12, 21, 9), rule)
        XCTAssertEqual(Occurrences.of(run, overlapping: week(2026, 12, 21), calendar: cal).map { cal.component(.day, from: $0.start) }, [21, 22, 24, 25])
        XCTAssertNil(Occurrences.next(of: run, onOrAfter: cal.at(2026, 12, 26), calendar: cal))
        XCTAssertEqual(Occurrences.next(of: run, onOrAfter: cal.at(2026, 12, 23), calendar: cal)?.start, cal.at(2026, 12, 24, 8))
    }

    func testAllDaySpanKeepsItsDays() {
        let trip = event(cal.at(2026, 1, 1), cal.at(2026, 1, 3), allDay: true, Recurrence(frequency: .yearly))
        let next = Occurrences.next(of: trip, onOrAfter: cal.at(2026, 12, 26), calendar: cal)
        XCTAssertEqual(next?.start, cal.at(2027, 1, 1))
        XCTAssertEqual(next?.end, cal.at(2027, 1, 3))
    }

    func testRepeatingTaskShowsComingDatesButNotMissedOnes() {
        let task = Node("운동", role: .task)
        task.dueDate = cal.at(2026, 12, 21)
        task.recurrence = Recurrence(frequency: .daily)
        let days = Occurrences.upcoming(of: task, in: week(2026, 12, 21), now: cal.at(2026, 12, 25, 12), calendar: cal)
        XCTAssertEqual(days, [cal.at(2026, 12, 25), cal.at(2026, 12, 26), cal.at(2026, 12, 27)])
        task.isCompleted = true
        XCTAssertTrue(Occurrences.upcoming(of: task, in: week(2026, 12, 21), now: cal.at(2026, 12, 25), calendar: cal).isEmpty)
    }

    func testMovingASeriesTurnsItsRule() {
        var rule = Recurrence(frequency: .weekly, weekdays: [1, 7])
        rule.excluded = [cal.at(2026, 12, 26, 9)]
        let moved = rule.moved(from: cal.at(2026, 12, 26, 9), to: cal.at(2026, 12, 27, 14), calendar: cal)
        XCTAssertEqual(moved.weekdays, [2, 1])
        XCTAssertEqual(moved.excluded, [cal.at(2026, 12, 27, 14)])
        XCTAssertEqual(Recurrence(frequency: .monthly, anchorDay: 26).moved(from: cal.at(2026, 12, 26), to: cal.at(2026, 12, 3), calendar: cal).anchorDay, 3)
    }

    func testAlarmsDigestAndPanelFollowTheSeries() {
        struct Item: ReminderAttributes {
            let id = UUID(); let title = "회의"; let role = BoardRole.event; let isCompleted = false
            let dueDate: Date? = nil; let hasDueTime = false; let isAllDay = false
            var startDate: Date?; var endDate: Date?; let reminders: [Reminder] = [.minutesBefore(10)]; var recurrence: Recurrence?
        }
        let now = cal.at(2026, 12, 25, 12)
        let item = Item(startDate: cal.at(2026, 12, 7, 10), endDate: cal.at(2026, 12, 7, 11), recurrence: Recurrence(frequency: .weekly))
        XCTAssertEqual(ReminderPlanner.plan([item], now: now, calendar: cal).prefix(2).map(\.fireDate), [cal.at(2026, 12, 28, 9, 50), cal.at(2027, 1, 4, 9, 50)])
        let digests = DailyDigestPlanner.plan([item], now: now, calendar: cal, days: 3) { _ in "10시" }
        XCTAssertEqual(digests.map(\.body), ["", "", "10시 회의"])

        let board = Node("보드")
        board.add(event(cal.at(2026, 12, 7, 10), cal.at(2026, 12, 7, 11), Recurrence(frequency: .weekly)))
        let agenda = Panel.agenda(of: board, now: now, calendar: cal)
        XCTAssertEqual(agenda.days.map(\.day), [cal.at(2026, 12, 28)])
        XCTAssertTrue(agenda.past.isEmpty)
    }
}

final class CalendarLayoutTests: XCTestCase {
    private let cal = Calendar.test
    private func at(_ from: Double, _ to: Double) -> DateInterval {
        DateInterval(start: cal.at(2026, 12, 25).addingTimeInterval(from * 3600), end: cal.at(2026, 12, 25).addingTimeInterval(to * 3600))
    }

    func testOverlappingItemsShareTheWidth() {
        let columns = CalendarLayout.columns([at(9, 11), at(10, 12), at(11, 12), at(13, 14)])
        XCTAssertEqual(columns, [.init(index: 0, count: 2, span: 1), .init(index: 1, count: 2, span: 1),
                                 .init(index: 0, count: 2, span: 1), .init(index: 0, count: 1, span: 1)])
    }

    func testItemWidensWhereNothingIsBeside() {
        let columns = CalendarLayout.columns([at(9, 12), at(9, 10), at(9, 10), at(10, 12)])
        XCTAssertEqual(columns[3], .init(index: 1, count: 3, span: 2))
        XCTAssertEqual(columns[2].span, 1)
    }

    func testShortItemsCountAtTheirDrawnHeight() {
        XCTAssertEqual(CalendarLayout.columns([at(9, 9), at(9.25, 10)], minimum: 1800).map(\.count), [2, 2])
        XCTAssertEqual(CalendarLayout.columns([at(9, 9), at(9.25, 10)]).map(\.count), [1, 1])
        XCTAssertEqual(CalendarLayout.columns([]), [])
    }

    func testBarsStackAndFold() {
        let spans = [0...3, 2...5, 4...4, 3...3, 3...3]
        let lanes = CalendarLayout.lanes(spans)
        XCTAssertEqual(lanes, [0, 1, 0, 2, 3])
        let roomy = CalendarLayout.fold(spans, lanes: lanes, days: 7, capacity: 4)
        XCTAssertEqual(roomy.visible, [true, true, true, true, true])
        XCTAssertEqual(roomy.hidden, [0, 0, 0, 0, 0, 0, 0])
        let tight = CalendarLayout.fold(spans, lanes: lanes, days: 7, capacity: 3)
        XCTAssertEqual(tight.visible, [true, true, true, false, false], "넘치는 날은 마지막 줄을 +N에 내줌")
        XCTAssertEqual(tight.hidden, [0, 0, 0, 2, 0, 0, 0])
    }

    func testPointingAtATimeSnapsInsideTheDay() {
        let day = cal.at(2026, 12, 25)
        XCTAssertEqual(CalendarLayout.time(on: day, minutes: 608, calendar: cal), cal.at(2026, 12, 25, 10))
        XCTAssertEqual(CalendarLayout.time(on: day, minutes: -30, calendar: cal), day)
        XCTAssertEqual(CalendarLayout.time(on: day, minutes: 2000, calendar: cal), cal.at(2026, 12, 25, 23, 45))
    }

    func testTimesAcrossMidnightAreCutToTheDay() {
        let late = DateInterval(start: cal.at(2026, 12, 25, 22), end: cal.at(2026, 12, 26, 1, 30))
        XCTAssertEqual(CalendarLayout.minutes(of: late, on: cal.at(2026, 12, 25), calendar: cal), 1320...1440)
        XCTAssertEqual(CalendarLayout.minutes(of: late, on: cal.at(2026, 12, 26), calendar: cal), 0...90)
        XCTAssertNil(CalendarLayout.minutes(of: late, on: cal.at(2026, 12, 27), calendar: cal))
    }
}
