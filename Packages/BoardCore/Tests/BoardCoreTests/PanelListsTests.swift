import XCTest
@testable import BoardCore

final class PanelListsTests: XCTestCase {
    private let cal = Calendar.test
    private var now: Date { cal.at(2026, 12, 25, 15) }

    private func task(_ title: String, due: Date? = nil, timed: Bool = false, done: Bool = false) -> Node {
        let node = Node(title, role: .task)
        node.dueDate = due; node.hasDueTime = timed; node.isCompleted = done
        return node
    }

    private func event(_ title: String, _ start: Date?, _ end: Date? = nil) -> Node {
        let node = Node(title, role: .event)
        node.startDate = start; node.endDate = end
        return node
    }

    func testDueBuckets() {
        func bucket(_ due: Date?, timed: Bool = false) -> DueBucket {
            DueBucket.of(task("t", due: due, timed: timed), now: now, calendar: cal)
        }
        XCTAssertEqual(bucket(nil), .undated)
        XCTAssertEqual(bucket(cal.at(2026, 12, 24)), .overdue)
        XCTAssertEqual(bucket(cal.at(2026, 12, 25)), .today)
        XCTAssertEqual(bucket(cal.at(2026, 12, 25, 9), timed: true), .overdue)
        XCTAssertEqual(bucket(cal.at(2026, 12, 25, 18), timed: true), .today)
        XCTAssertEqual(bucket(cal.at(2026, 12, 26, 9), timed: true), .tomorrow)
        XCTAssertEqual(bucket(cal.at(2026, 12, 31)), .week)
        XCTAssertEqual(bucket(cal.at(2027, 1, 1)), .later)
    }

    func testTasksLeaveEventsOutAndKeepSubtasksWithTheirParent() {
        let board = Node("board", category: .projects)
        board.add(task("undated"))
        let parent = board.add(task("tomorrow", due: cal.at(2026, 12, 26)))
        // Its own date is earlier, but it stays with its parent.
        parent.add(task("sub", due: cal.at(2026, 12, 25))).add(task("subsub"))
        parent.add(task("sub done", done: true))
        board.add(event("event", now)).add(task("in event", due: cal.at(2026, 12, 20)))
        board.add(task("done", done: true)).add(task("open under done"))
        board.add(Node("child")).add(task("elsewhere"))

        let tasks = Panel.tasks(of: board, now: now, calendar: cal)
        XCTAssertEqual(tasks.sections.map(\.bucket), [.overdue, .tomorrow, .undated])
        XCTAssertEqual(tasks.sections.map { $0.tasks.map(\.node.title) },
                       [["in event"], ["tomorrow", "sub", "subsub"], ["undated", "open under done"]])
        XCTAssertEqual(tasks.sections[1].tasks.map(\.depth), [0, 1, 2])
        XCTAssertEqual(tasks.completed.map(\.title), ["sub done", "done"])
        XCTAssertEqual(tasks.openCount, 6)
    }

    func testAgendaGroupsByDayWithRunningEventsTodayAndPastApart() {
        let board = Node("board", category: .projects)
        board.add(task("task", due: now))
        board.add(event("later", cal.at(2026, 12, 29, 20), cal.at(2026, 12, 29, 21)))
        board.add(event("running", cal.at(2026, 12, 23), cal.at(2026, 12, 27)))
        board.add(event("this morning", cal.at(2026, 12, 25, 9), cal.at(2026, 12, 25, 10)))
        // All-day on the 24th: its stored end is the start of the 25th.
        board.add(event("yesterday", cal.at(2026, 12, 24), cal.at(2026, 12, 25)))
        board.add(event("last week", cal.at(2026, 12, 18, 9), cal.at(2026, 12, 18, 10)))
        board.add(event("no date", nil))

        let agenda = Panel.agenda(of: board, now: now, calendar: cal)
        XCTAssertEqual(agenda.days.map(\.day), [cal.at(2026, 12, 25), cal.at(2026, 12, 29)])
        XCTAssertEqual(agenda.days.map { $0.events.map(\.title) }, [["running", "this morning"], ["later"]])
        XCTAssertEqual(agenda.past.map(\.title), ["yesterday", "last week"])
        XCTAssertEqual(agenda.undated.map(\.title), ["no date"])
        XCTAssertEqual(agenda.upcomingCount, 4)
    }
}
