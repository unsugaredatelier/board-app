import XCTest
@testable import BoardCore

final class WorkdayRuleTests: XCTestCase {
    private let cal = Calendar.test

    /// Weekday holidays only: the others don't change what a working day is.
    private func weekdayHolidays(_ year: Int) -> [Int] {
        KoreanHolidays.days(in: year).keys.filter { code in
            let weekday = cal.component(.weekday, from: cal.at(year, code / 100, code % 100))
            return weekday != 1 && weekday != 7
        }.sorted()
    }

    func testHolidaysWithSubstituteDays() {
        XCTAssertEqual(weekdayHolidays(2027), [101, 208, 209, 301, 503, 505, 513, 719, 816, 914, 915, 916, 1004, 1011, 1227])
        // 2028: 개천절 falls inside 추석, and there is an election on 12 April.
        XCTAssertEqual(weekdayHolidays(2028), [126, 127, 128, 301, 412, 501, 502, 505, 606, 717, 815, 1002, 1003, 1004, 1005, 1009, 1225])
        XCTAssertEqual(weekdayHolidays(2029), [101, 212, 213, 214, 301, 501, 507, 521, 606, 717, 815, 921, 924, 1003, 1009, 1225])
        XCTAssertFalse(KoreanHolidays.isWorkday(cal.at(2027, 2, 9, 15), calendar: cal))
        XCTAssertTrue(KoreanHolidays.isWorkday(cal.at(2027, 2, 10), calendar: cal))
        XCTAssertFalse(KoreanHolidays.isWorkday(cal.at(2027, 2, 13), calendar: cal))
    }

    func testHolidayNames() {
        XCTAssertEqual(KoreanHolidays.name(of: cal.at(2026, 12, 25, 18), calendar: cal), "성탄절")
        XCTAssertEqual(KoreanHolidays.name(of: cal.at(2027, 2, 9), calendar: cal), "대체공휴일(설날)")
        XCTAssertEqual(KoreanHolidays.name(of: cal.at(2027, 9, 14), calendar: cal), "추석 연휴")
        XCTAssertNil(KoreanHolidays.name(of: cal.at(2027, 9, 17), calendar: cal))
    }

    private func series(_ rule: Recurrence, from start: Date, count: Int) -> [Date] {
        var dates = [rule.firstOccurrence(onOrAfter: start, calendar: cal)]
        while dates.count < count, let next = rule.nextOccurrence(after: dates[dates.count - 1], calendar: cal) { dates.append(next) }
        return dates
    }

    func testFirstAndLastWorkdayOfTheMonth() {
        let first = Recurrence(frequency: .monthly, workday: .firstOfMonth)
        // 1 January is a holiday, 1 March too, 1 May is a Saturday with 3 May its substitute.
        XCTAssertEqual(series(first, from: cal.at(2026, 12, 29, 9, 30), count: 5),
                       [cal.at(2027, 1, 4, 9, 30), cal.at(2027, 2, 1, 9, 30), cal.at(2027, 3, 2, 9, 30),
                        cal.at(2027, 4, 1, 9, 30), cal.at(2027, 5, 4, 9, 30)])
        let last = Recurrence(frequency: .monthly, workday: .lastOfMonth)
        XCTAssertEqual(series(last, from: cal.at(2026, 12, 26), count: 3),
                       [cal.at(2026, 12, 31), cal.at(2027, 1, 29), cal.at(2027, 2, 26)])
    }

    func testWorkdayFromAChosenDay() {
        let after = Recurrence(frequency: .monthly, anchorDay: 16, workday: .onOrAfterDay)
        // 16 January 2027 is a Saturday, 16 February a Tuesday; 16 August is a substitute holiday.
        XCTAssertEqual(series(after, from: cal.at(2027, 1, 16), count: 2), [cal.at(2027, 1, 18), cal.at(2027, 2, 16)])
        XCTAssertEqual(after.firstOccurrence(onOrAfter: cal.at(2027, 8, 1), calendar: cal), cal.at(2027, 8, 17))
        let before = Recurrence(frequency: .monthly, anchorDay: 16, workday: .onOrBeforeDay)
        XCTAssertEqual(series(before, from: cal.at(2027, 1, 1), count: 2), [cal.at(2027, 1, 15), cal.at(2027, 2, 16)])
    }

    func testCrossingIntoTheNeighbouringMonthSkipsNothing() {
        // 31 January 2027 is a Sunday, so January's day is 1 February; February's own comes next.
        let after = Recurrence(frequency: .monthly, anchorDay: 31, workday: .onOrAfterDay)
        XCTAssertEqual(series(after, from: cal.at(2027, 1, 10), count: 3), [cal.at(2027, 2, 1), cal.at(2027, 3, 2), cal.at(2027, 3, 31)])
        // 1 May 2027 is a Saturday: the last working day before it is 30 April.
        let before = Recurrence(frequency: .monthly, anchorDay: 1, workday: .onOrBeforeDay)
        XCTAssertEqual(series(before, from: cal.at(2027, 4, 1), count: 3), [cal.at(2027, 4, 1), cal.at(2027, 4, 30), cal.at(2027, 6, 1)])
    }

    func testIntervalAndDatesMovedByHand() {
        let rule = Recurrence(frequency: .monthly, interval: 2, workday: .firstOfMonth)
        XCTAssertEqual(rule.nextOccurrence(after: cal.at(2027, 2, 1), calendar: cal), cal.at(2027, 4, 1))
        // Moved to the 10th: the next one is the coming first working day.
        XCTAssertEqual(rule.nextOccurrence(after: cal.at(2027, 2, 10), calendar: cal), cal.at(2027, 3, 2))
        // Completed months late: never in the past.
        XCTAssertEqual(TaskRules.nextDueDate(current: cal.at(2027, 2, 1), recurrence: Recurrence(frequency: .monthly, workday: .firstOfMonth),
                                             now: cal.at(2027, 5, 20), calendar: cal), cal.at(2027, 6, 1))
    }

    func testOlderStoredRulesStillDecode() throws {
        let old = try JSONDecoder().decode(Recurrence.self, from: Data(#"{"frequency":"monthly","interval":1,"weekdays":[],"anchorDay":5}"#.utf8))
        XCTAssertNil(old.workday)
        let rule = Recurrence(frequency: .monthly, anchorDay: 16, workday: .onOrBeforeDay)
        XCTAssertEqual(try JSONDecoder().decode(Recurrence.self, from: JSONEncoder().encode(rule)), rule)
    }
}
