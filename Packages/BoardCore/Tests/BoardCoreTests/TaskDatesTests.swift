import XCTest
import Foundation
@testable import BoardCore

final class TaskDatesTests: XCTestCase {
    func testInboxIsNotAnArea() {
        XCTAssertEqual(BoardCategory.sections, [.projects, .areas, .resources, .archives, .worries, .chores])
        XCTAssertNotEqual(BoardCategory.inbox.rawValue, BoardCategory.chores.rawValue)
    }

    func testMovingKeepsTimeOfDay() {
        let c = Calendar.test, t = Node("t", role: .task)
        let day = c.at(2026, 12, 31, 12)
        t.dueDate = c.at(2027, 1, 1, 9, 45)
        XCTAssertEqual(TaskDates.moving(t, to: day, calendar: c), c.at(2026, 12, 31))
        t.hasDueTime = true
        XCTAssertEqual(TaskDates.moving(t, to: day, calendar: c), c.at(2026, 12, 31, 9, 45))
    }

    func testZoomSteps() {
        for pct in 20...400 {
            let z = Double(pct) / 100
            let up = ZoomStops.next(z, increasing: true), down = ZoomStops.next(z, increasing: false)
            XCTAssertTrue(up <= 4 && (pct == 400 || up > z))
            XCTAssertTrue(down >= 0.2 && (pct == 20 || down < z))
        }
        XCTAssertEqual(ZoomStops.next(0.9999, increasing: true), 1.1)
    }
}
