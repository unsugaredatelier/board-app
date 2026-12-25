import XCTest
import Foundation
@testable import BoardCore

final class TaskLensTests: XCTestCase {
    func testSmartLists() {
        let c = Calendar.test, t = Node("t", role: .task)
        let now = c.at(2026, 12, 31, 12)
        func inList(_ lens: TaskLens, _ category: BoardCategory = .inbox) -> Bool {
            lens.includes(t, category: category, now: now, calendar: c)
        }
        XCTAssertTrue(inList(.undated))
        XCTAssertTrue(inList(.inbox))
        XCTAssertFalse(inList(.inbox, .projects))
        XCTAssertFalse(inList(.inbox, .chores), "잡무 is an area, not the inbox")
        XCTAssertEqual(BoardCategory.sections, [.projects, .areas, .resources, .archives, .worries, .chores])
        XCTAssertFalse(inList(.all, .archives))
        t.dueDate = c.at(2026,12,30)
        XCTAssertTrue(inList(.today))
        XCTAssertFalse(inList(.week))
        t.dueDate = c.at(2026,12,31)
        XCTAssertFalse(inList(.overdue))
        t.hasDueTime = true
        XCTAssertTrue(inList(.overdue))
        t.dueDate = c.at(2027,1,1,9,45)
        XCTAssertTrue(inList(.tomorrow))
        XCTAssertFalse(inList(.today))
        XCTAssertEqual(TaskLens.moving(t, to: now, calendar: c), c.at(2026,12,31,9,45))
        t.dueDate = c.at(2027,1,6,23,59)
        XCTAssertTrue(inList(.week))
        t.dueDate = c.at(2027,1,7)
        XCTAssertFalse(inList(.week))
        t.isCompleted = true
        XCTAssertTrue(inList(.completed))
        XCTAssertFalse(inList(.all))
        t.role = .event
        XCTAssertFalse(inList(.completed))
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
