import Foundation
import XCTest
@testable import BoardCore

final class EventTimingTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }
    func testMorningAndNextHour() {
        XCTAssertEqual(EventTiming.suggestedStart(now: date(2, 2), calendar: cal), date(2, 9))
        XCTAssertEqual(EventTiming.suggestedStart(now: date(2, 9, 5), calendar: cal), date(2, 10))
    }
    func testLateQuickAddAndExplicitDay() {
        let now = date(7, 23, 45)
        XCTAssertEqual(EventTiming.suggestedStart(now: now, calendar: cal), date(8, 9))
        XCTAssertEqual(EventTiming.suggestedStart(on: date(7), now: now, calendar: cal), now)
        XCTAssertEqual(EventTiming.suggestedStart(on: date(3), now: now, calendar: cal), date(3, 9))
    }
    func testSingleDayAcrossDST() {
        let span = EventTiming.allDay(from: date(8, 11), through: date(8), calendar: cal)
        XCTAssertEqual(span.start, date(8))
        XCTAssertEqual(span.duration, 23 * 3600)
        XCTAssertEqual(EventTiming.lastDay(start: span.start, end: span.end, calendar: cal), date(8))
    }
    func testMovingMultiDayPreservesDays() {
        let span = EventTiming.moving(start: date(7), end: date(10), to: date(12, 10), allDay: true, calendar: cal)
        XCTAssertEqual(span.start, date(12))
        XCTAssertEqual(span.end, date(15))
    }
    func testMovingTimedPreservesDuration() {
        let span = EventTiming.moving(start: date(7, 23), end: date(8, 4), to: date(12), allDay: false, calendar: cal)
        XCTAssertEqual(span.end, date(12, 4))
    }
}
