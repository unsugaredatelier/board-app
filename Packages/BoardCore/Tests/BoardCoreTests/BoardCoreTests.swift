import XCTest
@testable import BoardCore

final class TreeTests: XCTestCase {
    func testCategoryIsInheritedFromRoot() {
        let move = Node("이사 준비", category: .projects)
        let compare = move.add(Node("업체 비교"))
        let call = compare.add(Node("전화하기", role: .task))
        XCTAssertEqual(call.category, .projects)
        XCTAssertEqual(call.path.map(\.title), ["이사 준비", "업체 비교", "전화하기"])
        XCTAssertEqual(call.depth, 2)
        XCTAssertTrue(call.isDescendant(of: move))
        XCTAssertFalse(move.isDescendant(of: call))
        XCTAssertEqual(move.descendants.map(\.title), ["업체 비교", "전화하기"])
    }

    func testMovingRootToArchivesMovesWholeSubtree() {
        let project = Node("프로젝트", category: .projects)
        let task = project.add(Node("sub")).add(Node("t", role: .task))
        project.rootCategory = .archives
        XCTAssertEqual(task.category, .archives)
    }

    func testMoveIntoOwnDescendantIsRejected() {
        let a = Node("a", category: .areas)
        let b = a.add(Node("b"))
        let c = b.add(Node("c"))
        XCTAssertThrowsError(try TreeRules.validateMove(a, under: c)) { XCTAssertEqual($0 as? MoveError, .wouldCreateCycle) }
        XCTAssertThrowsError(try TreeRules.validateMove(a, under: a))
        XCTAssertNoThrow(try TreeRules.validateMove(c, under: a))
        XCTAssertNoThrow(try TreeRules.validateMove(b, under: nil))
    }

    func testPruneKeepsAncestorsOfMatches() {
        let root = Node("root", category: .projects)
        let sub = root.add(Node("sub"))
        sub.add(Node("keep", role: .task))
        root.add(Node("empty"))
        let other = Node("other", category: .areas)
        let entries = TreeFilter.prune([root, other]) { $0.role == .task }
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].node.title, "root")
        XCTAssertEqual(entries[0].children.map(\.node.title), ["sub"])
        XCTAssertEqual(entries[0].children[0].children.map(\.node.title), ["keep"])
    }
}

final class RecurrenceTests: XCTestCase {
    let cal = Calendar.test

    func testDailyAndMonthlyKeepTimeOfDay() {
        let start = cal.at(2026, 12, 1, 9, 30)
        XCTAssertEqual(Recurrence(frequency: .daily, interval: 2).nextOccurrence(after: start, calendar: cal), cal.at(2026, 12, 3, 9, 30))
        XCTAssertEqual(Recurrence(frequency: .monthly).nextOccurrence(after: start, calendar: cal), cal.at(2027, 1, 1, 9, 30))
        XCTAssertEqual(Recurrence(frequency: .yearly).nextOccurrence(after: start, calendar: cal), cal.at(2027, 12, 1, 9, 30))
        XCTAssertEqual(Recurrence(frequency: .weekly).nextOccurrence(after: start, calendar: cal), cal.at(2026, 12, 8, 9, 30))
    }

    func testWeeklyOnChosenWeekdays() {
        // 2026-12-01 is a Tuesday. Mon(2) and Thu(5).
        let rule = Recurrence(frequency: .weekly, weekdays: [2, 5])
        let tue = cal.at(2026, 12, 1)
        let thu = rule.nextOccurrence(after: tue, calendar: cal)
        XCTAssertEqual(thu, cal.at(2026, 12, 3))
        XCTAssertEqual(rule.nextOccurrence(after: thu!, calendar: cal), cal.at(2026, 12, 7))
    }

    func testEveryOtherWeekSkipsAWeek() {
        let rule = Recurrence(frequency: .weekly, interval: 2, weekdays: [2, 5])
        let thu = cal.at(2026, 12, 3)
        XCTAssertEqual(rule.nextOccurrence(after: thu, calendar: cal), cal.at(2026, 12, 14))
    }

    func testEndDateStopsSeries() {
        let rule = Recurrence(frequency: .daily, endDate: cal.at(2026, 12, 2, 12))
        XCTAssertNotNil(rule.nextOccurrence(after: cal.at(2026, 12, 1), calendar: cal))
        XCTAssertNil(rule.nextOccurrence(after: cal.at(2026, 12, 2), calendar: cal))
    }

    func testLateCompletionSkipsMissedOccurrences() {
        let due = cal.at(2026, 12, 1, 9)
        let next = TaskRules.nextDueDate(current: due, recurrence: Recurrence(frequency: .daily), now: cal.at(2026, 12, 6, 20), calendar: cal)
        XCTAssertEqual(next, cal.at(2026, 12, 6, 9))
    }

    func testMonthEndKeepsItsDay() {
        let rule = Recurrence(frequency: .monthly).anchored(to: cal.at(2027, 1, 31), calendar: cal)
        let feb = rule.nextOccurrence(after: cal.at(2027, 1, 31), calendar: cal)
        XCTAssertEqual(feb, cal.at(2027, 2, 28))
        XCTAssertEqual(rule.nextOccurrence(after: feb!, calendar: cal), cal.at(2027, 3, 31))
    }

    func testOldRulesWithoutAnchorStillDecode() throws {
        let json = #"{"frequency":"monthly","interval":1,"weekdays":[]}"#
        let rule = try JSONDecoder().decode(Recurrence.self, from: Data(json.utf8))
        XCTAssertNil(rule.anchorDay)
    }

    func testParentCycleDoesNotHang() {
        let a = Node("a"), b = Node("b")
        a.treeParent = b; b.treeParent = a
        a.treeChildren = [b]; b.treeChildren = [a]
        XCTAssertEqual(a.ancestors.count, 1)
        XCTAssertEqual(a.descendants.count, 1)
        XCTAssertTrue(a.isInParentCycle)
        XCTAssertNil(a.category)
    }

    func testCodableRoundTrip() throws {
        let rule = Recurrence(frequency: .weekly, interval: 3, weekdays: [1, 7], endDate: cal.at(2027, 1, 1))
        let decoded = try JSONDecoder().decode(Recurrence.self, from: JSONEncoder().encode(rule))
        XCTAssertEqual(decoded, rule)
    }
}

final class WikiLinkTests: XCTestCase {
    func testParsesTitlesAliasesAndDedupes() {
        let md = "참고: [[이사 준비]], [[ 업체 비교 |업체]] 그리고 다시 [[이사 준비]]. [[]] [[a\nb]] [not]"
        XCTAssertEqual(WikiLink.titles(in: md), ["이사 준비", "업체 비교"])
    }
}

final class ScheduleTests: XCTestCase {
    let cal = Calendar.test
    lazy var now = cal.at(2026, 12, 2, 15) // Wednesday afternoon

    func task(due: Date?, time: Bool = false, done: Bool = false) -> Node {
        let n = Node("t", role: .task)
        n.dueDate = due; n.hasDueTime = time; n.isCompleted = done
        return n
    }

    func testDateFilters() {
        let today = task(due: cal.at(2026, 12, 2))
        let sunday = task(due: cal.at(2026, 12, 6))
        let nextMon = task(due: cal.at(2026, 12, 7))
        let noDue = task(due: nil)
        let q = { (f: TaskDateFilter) in TaskQuery(dateFilter: f) }
        XCTAssertTrue(q(.today).matches(today, category: .projects, now: now, calendar: cal))
        XCTAssertFalse(q(.today).matches(sunday, category: .projects, now: now, calendar: cal))
        XCTAssertTrue(q(.thisWeek).matches(sunday, category: .projects, now: now, calendar: cal))
        XCTAssertFalse(q(.thisWeek).matches(nextMon, category: .projects, now: now, calendar: cal))
        XCTAssertTrue(q(.all).matches(noDue, category: .projects, now: now, calendar: cal))
        XCTAssertFalse(q(.today).matches(noDue, category: .projects, now: now, calendar: cal))
    }

    func testOverdueRespectsWholeDayVsTime() {
        XCTAssertFalse(TaskQuery.isOverdue(task(due: cal.at(2026, 12, 2)), now: now, calendar: cal))
        XCTAssertTrue(TaskQuery.isOverdue(task(due: cal.at(2026, 12, 1)), now: now, calendar: cal))
        XCTAssertTrue(TaskQuery.isOverdue(task(due: cal.at(2026, 12, 2, 9), time: true), now: now, calendar: cal))
        XCTAssertFalse(TaskQuery.isOverdue(task(due: cal.at(2026, 12, 1), done: true), now: now, calendar: cal))
    }

    func testArchivesAndCompletedHiddenByDefault() {
        let t = task(due: nil)
        XCTAssertFalse(TaskQuery().matches(t, category: .archives, now: now, calendar: cal))
        XCTAssertTrue(TaskQuery(includeArchives: true).matches(t, category: .archives, now: now, calendar: cal))
        XCTAssertTrue(TaskQuery().matches(t, category: .worries, now: now, calendar: cal))
        XCTAssertFalse(TaskQuery().matches(task(due: nil, done: true), category: .areas, now: now, calendar: cal))
        XCTAssertFalse(TaskQuery().matches(Node("board"), category: .areas, now: now, calendar: cal))
    }

    func testCompletionPlanCountsOpenSubtasksAtAnyDepth() {
        let parent = Node("parent", role: .task, category: .projects)
        XCTAssertEqual(TaskRules.completionPlan(for: parent), .completeOnly)
        parent.add(Node("a", role: .task))
        let done = parent.add(Node("b", role: .task)); done.isCompleted = true
        parent.add(Node("notes")).add(Node("deep", role: .task))
        parent.add(Node("meeting", role: .event))
        XCTAssertEqual(TaskRules.completionPlan(for: parent), .askAboutSubtasks(count: 2))
    }

    func testRepeatingTaskAdvancesDueDate() {
        let due = cal.at(2026, 12, 1)
        XCTAssertEqual(TaskRules.nextDueDate(current: due, recurrence: Recurrence(frequency: .daily), now: due, calendar: cal), cal.at(2026, 12, 2))
        // An overdue repeating task skips ahead to today, not to a day already past.
        XCTAssertEqual(TaskRules.nextDueDate(current: due, recurrence: Recurrence(frequency: .daily), now: cal.at(2026, 12, 4), calendar: cal), cal.at(2026, 12, 4))
        XCTAssertNil(TaskRules.nextDueDate(current: due, recurrence: nil, calendar: cal))
    }

    func testPanelOwnItemsFirstThenGroupsPerChildBoard() {
        let board = Node("board", category: .projects)
        let t1 = board.add(Node("t1", role: .task))
        t1.add(Node("t1-sub", role: .task))
        board.add(Node("e1", role: .event))
        let finished = board.add(Node("done", role: .task)); finished.isCompleted = true
        let child = board.add(Node("child"))
        child.add(Node("ct", role: .task))
        board.add(Node("emptyChild"))

        let panel = Panel.contents(for: board)
        XCTAssertEqual(panel.own.map(\.title), ["t1", "t1-sub", "e1"])
        XCTAssertEqual(panel.groups.map(\.board.title), ["child"])
        XCTAssertEqual(panel.groups[0].items.map(\.title), ["ct"])
        XCTAssertEqual(Panel.contents(for: board, hideCompleted: false).own.map(\.title), ["t1", "t1-sub", "e1", "done"])
    }
}

final class LinkIndexTests: XCTestCase {
    func testBuildsAllEdgeKindsAndBacklinks() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let boards = [
            BoardRef(id: a, title: "A", parentID: nil),
            BoardRef(id: b, title: "B", parentID: a),
            BoardRef(id: c, title: "C", parentID: a),
            BoardRef(id: d, title: "D", parentID: nil),
        ]
        let cardOnD = UUID()
        let items = [
            ItemRef(id: UUID(), boardID: a, kind: .arrow, fromID: b, toID: c),
            ItemRef(id: UUID(), boardID: b, kind: .document, markdown: "see [[D]] and [[missing]] and [[B]]"),
            ItemRef(id: cardOnD, boardID: d, kind: .sticky),
            ItemRef(id: UUID(), boardID: c, kind: .shortcut, targetItemID: cardOnD),
            ItemRef(id: UUID(), boardID: a, kind: .shortcut, targetBoardID: d),
        ]
        let links = LinkIndex.links(boards: boards, items: items)
        XCTAssertEqual(Set(links), [
            BoardLink(from: a, to: b, kind: .hierarchy),
            BoardLink(from: a, to: c, kind: .hierarchy),
            BoardLink(from: b, to: c, kind: .arrow),
            BoardLink(from: b, to: d, kind: .wikiLink),
            BoardLink(from: c, to: d, kind: .shortcut),
            BoardLink(from: a, to: d, kind: .shortcut),
        ])
        XCTAssertEqual(Set(LinkIndex.backlinks(to: d, in: links)), [a, b, c])
        XCTAssertEqual(LinkIndex.backlinks(to: b, in: links), [])
        XCTAssertEqual(LinkIndex.neighborhood(of: b, in: links, hops: 1), [a, b, c, d])
        XCTAssertEqual(LinkIndex.neighborhood(of: b, in: links, hops: 0), [b])
    }
}
