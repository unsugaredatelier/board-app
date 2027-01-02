import XCTest
import SwiftData
import BoardCore
@testable import BoardData

@MainActor
final class BoardStoreTests: XCTestCase {
    var container: ModelContainer!
    var store: BoardStore!

    override func setUp() async throws {
        container = try Persistence.makeInMemoryContainer()
        store = BoardStore(context: container.mainContext)
    }

    override func tearDown() async throws {
        store = nil
        container = nil
    }

    func testTextCardsBecomeDocuments() throws {
        let board = try store.createRoot(title: "A", in: .projects)
        let label = store.addItem(.text, to: board, at: (x: 10, y: 20))
        label.text = "할 일 모음"
        let note = store.addItem(.text, to: board)
        note.text = "메모"
        let long = store.addItem(.text, to: board, at: (x: 0, y: 0))
        long.text = "하나\n둘"
        let sticky = store.addItem(.sticky, to: board)
        sticky.text = "그대로"
        try store.save()

        XCTAssertEqual(try store.adoptTexts { _, _ in 90 }, 3)
        XCTAssertEqual([label, note, long].map(\.kind), [.document, .document, .document])
        XCTAssertEqual([label, note, long].map(\.markdown), ["# 할 일 모음", "메모", "하나\n둘"])
        XCTAssertEqual([label.x, label.y, label.height], [10, 20, 90])
        XCTAssertEqual(sticky.kind, .sticky)
        XCTAssertEqual(sticky.text, "그대로")
        XCTAssertEqual(try store.adoptTexts { _, _ in 90 }, 0)
    }

    func testRejectedBatchLeavesPlacementAndArrowsIntact() throws {
        let root = try store.createRoot(title: "A", in: .projects)
        let a = store.createChild(title: "B", in: root, at: (1, 2))
        let b = store.createChild(title: "C", in: root, at: (3, 4))
        let child = store.createChild(title: "D", in: b)
        let arrow = store.addItem(.arrow, to: root)
        arrow.fromID = a.id
        arrow.toID = b.id
        try store.save()
        XCTAssertThrowsError(try store.move([a, b], to: .board(child)))
        try store.save()
        XCTAssertTrue(a.parent === root && b.parent === root)
        XCTAssertTrue(a.isPlaced && b.isPlaced)
        XCTAssertEqual(root.items?.count, 1)
        try store.move(a, to: .board(root))
        XCTAssertTrue(a.isPlaced)
    }

    func testPictureRotationIsStoredOnPicturesOnly() throws {
        let root = try store.createRoot(title: "A", in: .projects)
        let picture = store.addItem(.image, to: root, at: (0, 0))
        XCTAssertEqual(picture.rotation, 0)
        picture.rotation = 270
        try store.save()
        XCTAssertEqual(picture.rotation, -90)
        picture.rotation = 12.5
        XCTAssertEqual(picture.rotation, 12.5)
        picture.rotation = 360
        XCTAssertNil(picture.urlString)

        let link = store.addItem(.link, to: root, at: (0, 0))
        link.urlString = "https://example.com/?rotation=90"
        link.rotation = 45
        XCTAssertEqual(link.rotation, 0)
        XCTAssertEqual(link.urlString, "https://example.com/?rotation=90")
    }

    func testMovingParentWithChildKeepsHierarchy() throws {
        let root = try store.createRoot(title: "A", in: .projects)
        let child = store.createChild(title: "B", in: root)
        try store.move([child, root, child], to: .category(.areas))
        XCTAssertTrue(child.parent === root)
        XCTAssertEqual(child.category, .areas)
    }

    // MARK: Order in the sidebar

    private func titles(_ place: BoardStore.Destination) throws -> [String] {
        try store.boards(in: place).map(\.title)
    }

    func testPlacingBoardsInAnArea() throws {
        let a = try store.createRoot(title: "A", in: .projects)
        let b = try store.createRoot(title: "B", in: .projects)
        let c = try store.createRoot(title: "C", in: .projects)
        try store.place([c], .before, a)
        XCTAssertEqual(try titles(.category(.projects)), ["C", "A", "B"])
        try store.place([c], .after, b)
        XCTAssertEqual(try titles(.category(.projects)), ["A", "B", "C"])
        try store.place([a], .after, a)
        XCTAssertEqual(try titles(.category(.projects)), ["A", "B", "C"])
        // Boards that got the same index on two devices still go where they were put.
        a.sortIndex = 1; b.sortIndex = 1; c.sortIndex = 1
        try store.place([c], .before, b)
        XCTAssertEqual(try titles(.category(.projects)), ["A", "C", "B"])
        try store.createRoot(title: "D", in: .projects)
        XCTAssertEqual(try titles(.category(.projects)), ["A", "C", "B", "D"])
    }

    func testPlacingFromElsewhereMovesTheBoard() throws {
        let a = try store.createRoot(title: "A", in: .projects)
        let b = try store.createRoot(title: "B", in: .projects)
        let other = try store.createRoot(title: "X", in: .areas)
        try store.place([other], .before, b)
        XCTAssertEqual(try titles(.category(.projects)), ["A", "X", "B"])
        XCTAssertEqual(other.category, .projects)

        let one = store.createChild(title: "1", in: a, at: (5, 6))
        store.createChild(title: "task", in: a, role: .task)
        let two = store.createChild(title: "2", in: a)
        try store.place([two], .before, one)
        XCTAssertEqual(try titles(.board(a)), ["2", "1"])
        XCTAssertTrue(one.isPlaced, "순서만 바꾸면 캔버스의 카드는 그대로")
        try store.place([one], .after, b)
        XCTAssertNil(one.parent)
        XCTAssertEqual(try titles(.category(.projects)), ["A", "X", "B", "1"])
        XCTAssertThrowsError(try store.place([a], .before, two), "자기 하위 보드 옆으로는 못 감")
        XCTAssertEqual(try titles(.category(.projects)), ["A", "X", "B", "1"])
    }

    func testSortingAndUndo() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        for (offset, title) in ["푸딩 출시", "", "계획 10", "계획 2"].enumerated() {
            let board = try store.createRoot(title: title, in: .projects)
            board.createdAt = start.addingTimeInterval(Double(offset))
            board.updatedAt = start
        }
        let boards = try store.boards(in: .category(.projects))
        try store.sort(.category(.projects), by: .name)
        XCTAssertEqual(try titles(.category(.projects)), ["계획 2", "계획 10", "푸딩 출시", ""])

        // A change on a card inside counts as a change to the board.
        let note = store.addItem(.sticky, to: boards[2], at: (0, 0))
        boards[2].updatedAt = start
        note.updatedAt = start.addingTimeInterval(60)
        let receipt = try store.sort(.category(.projects), by: .edited)
        XCTAssertEqual(try titles(.category(.projects)).first, "계획 10")
        XCTAssertEqual(boards[2].updatedAt, start)
        XCTAssertTrue(try store.undo(receipt))
        XCTAssertEqual(try titles(.category(.projects)), ["계획 2", "계획 10", "푸딩 출시", ""])

        let second = try store.sort(.category(.projects), by: .created)
        XCTAssertEqual(try titles(.category(.projects)), ["푸딩 출시", "", "계획 10", "계획 2"])
        try store.place([boards[3]], .before, boards[0])
        XCTAssertFalse(try store.undo(second), "그사이 순서를 바꿨으면 되돌리지 않음")
    }

    func testMovingCardCleansOnlyItsConnectors() throws {
        let a = try store.createRoot(title: "A", in: .projects)
        let b = try store.createRoot(title: "B", in: .areas)
        let card = store.addItem(.sticky, to: a)
        let arrow = store.addItem(.arrow, to: a)
        arrow.toID = card.id
        let other = store.addItem(.arrow, to: a)
        let id = other.id
        try store.save()
        store.move(card, to: b)
        try store.save()
        XCTAssertEqual(a.items?.map(\.id), [id])
        XCTAssertTrue(card.board === b)
    }

    func testGroupUndoAndConcurrentChange() throws {
        let task = try store.createRoot(title: "A", in: .projects, role: .task)
        let sub = store.createChild(title: "B", in: task, role: .task)
        task.dueDate = .now
        task.recurrence = Recurrence(frequency: .monthly)
        let original = task.dueDate
        let receipt = store.completeWithUndo(task, includingSubtasks: true)
        try store.save()
        XCTAssertTrue(try store.undoCompletion(receipt))
        XCTAssertFalse(sub.isCompleted)
        XCTAssertEqual(task.dueDate, original)
        let second = store.completeWithUndo(task, includingSubtasks: true)
        sub.dueDate = .now
        XCTAssertFalse(try store.undoCompletion(second))
        XCTAssertTrue(sub.isCompleted)
        XCTAssertNotEqual(task.dueDate, original)
    }

    func testTreeAndCategoryInheritance() throws {
        let move = try store.createRoot(title: "이사 준비", in: .projects)
        let compare = store.createChild(title: "업체 비교", in: move, at: (x: 10, y: 20))
        let call = store.createChild(title: "전화하기", in: compare, role: .task)
        try store.save()

        XCTAssertEqual(call.category, .projects)
        XCTAssertNil(call.categoryRaw)
        XCTAssertEqual(call.breadcrumb, "Projects › 이사 준비 › 업체 비교 › 전화하기")
        XCTAssertTrue(compare.isPlaced)
        XCTAssertFalse(call.isPlaced, "quick input waits in the tray")
        XCTAssertEqual(try store.roots(in: .projects).map(\.title), ["이사 준비"])
        XCTAssertEqual(try store.roots(in: .areas), [])
    }

    func testMoveToArchivesCarriesSubtree() throws {
        let project = try store.createRoot(title: "P", in: .projects)
        let sub = store.createChild(title: "sub", in: project)
        let task = store.createChild(title: "t", in: sub, role: .task)
        try store.move(project, to: .category(.archives))
        try store.save()

        XCTAssertEqual(task.category, .archives)
        XCTAssertEqual(try store.roots(in: .projects), [])
        XCTAssertEqual(try store.tasks(matching: TaskQuery()), [])
        XCTAssertEqual(try store.tasks(matching: TaskQuery(includeArchives: true)).map(\.title), ["t"])
    }

    func testMoveBetweenBoardsAndCycleGuard() throws {
        let a = try store.createRoot(title: "A", in: .areas)
        let b = store.createChild(title: "B", in: a)
        let c = try store.createRoot(title: "C", in: .resources)

        XCTAssertThrowsError(try store.move(a, to: .board(b)))
        try store.move(c, to: .board(b))
        try store.save()
        XCTAssertNil(c.categoryRaw)
        XCTAssertEqual(c.category, .areas)
        XCTAssertEqual(try store.roots(in: .resources), [])

        try store.move(b, to: .category(.worries))
        XCTAssertEqual(c.category, .worries)
        XCTAssertNil(b.parent)
        XCTAssertEqual(a.children?.count, 0)
    }

    func testCollectionItemsWaitInInboxApartFromChores() throws {
        let chore = try store.createRoot(title: "분리수거", in: .chores, role: .task)
        let task = try store.createFromCollection(title: "우유 사기", role: .task)
        let event = try store.createEvent(title: "치과", start: .now, end: .now, allDay: false)
        XCTAssertEqual(task.category, .inbox)
        XCTAssertEqual(event.category, .inbox)
        XCTAssertEqual(try store.roots(in: .chores).map(\.title), ["분리수거"])
        XCTAssertEqual(Set(try store.unsorted().map(\.title)), ["우유 사기", "치과"])

        try store.move(task, to: .category(.chores))
        try store.save()
        XCTAssertEqual(try store.unsorted().map(\.title), ["치과"])
        XCTAssertEqual(try store.repairTree(), 0, "neither the inbox nor 잡무 needs repair")
        XCTAssertEqual(chore.category, .chores)

        try store.move(chore, to: .category(.inbox))
        store.complete(chore, includingSubtasks: false)
        XCTAssertEqual(try store.unsorted().map(\.title), ["치과"], "finished tasks need no sorting")
    }

    func testCompletionWithSubtasks() throws {
        let parent = try store.createRoot(title: "parent", in: .projects, role: .task)
        let sub1 = store.createChild(title: "s1", in: parent, role: .task)
        let sub2 = store.createChild(title: "s2", in: parent, role: .task)
        XCTAssertEqual(store.completionPlan(for: parent), .askAboutSubtasks(count: 2))

        store.complete(parent, includingSubtasks: false)
        XCTAssertTrue(parent.isCompleted)
        XCTAssertFalse(sub1.isCompleted)

        store.reopen(parent)
        store.complete(parent, includingSubtasks: true)
        XCTAssertTrue(parent.isCompleted && sub1.isCompleted && sub2.isCompleted)
    }

    func testRepeatingTaskKeepsItsBoard() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let due = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let task = try store.createRoot(title: "물 주기", in: .areas, role: .task)
        task.dueDate = due
        task.recurrence = Recurrence(frequency: .daily, interval: 3)
        let note = store.addItem(.sticky, to: task, at: (x: 0, y: 0))

        store.complete(task, includingSubtasks: false, now: due, calendar: calendar)
        XCTAssertFalse(task.isCompleted)
        XCTAssertEqual(task.dueDate, calendar.date(byAdding: .day, value: 3, to: due))
        XCTAssertEqual(task.items?.first?.id, note.id)
        XCTAssertEqual(task.recurrence?.interval, 3)
        XCTAssertTrue(task.hasNotes)
    }

    func testEventsInRange() throws {
        let board = try store.createRoot(title: "B", in: .projects)
        let meeting = store.createChild(title: "회의", in: board, role: .event)
        let now = Date()
        meeting.startDate = now
        meeting.endDate = now.addingTimeInterval(3600)
        let archived = try store.createRoot(title: "old", in: .archives, role: .event)
        archived.startDate = now
        try store.save()

        let today = DateInterval(start: now.addingTimeInterval(-60), duration: 7200)
        XCTAssertEqual(try store.events(in: today).map(\.title), ["회의"])
        XCTAssertEqual(try store.events(in: today, includeArchives: true).count, 2)
        XCTAssertEqual(try store.events(in: DateInterval(start: now.addingTimeInterval(7200), duration: 60)), [])
    }

    func testLinksAndBacklinks() throws {
        let a = try store.createRoot(title: "A", in: .projects)
        let b = store.createChild(title: "B", in: a)
        let target = try store.createRoot(title: "목표", in: .resources)
        let doc = store.addItem(.document, to: b, at: (x: 0, y: 0))
        doc.markdown = "관련: [[목표]]"
        let shortcut = store.addItem(.shortcut, to: a, at: (x: 0, y: 0))
        shortcut.targetBoardID = target.id
        try store.save()

        let backlinks = try store.backlinks(to: target)
        XCTAssertEqual(Set(backlinks.map(\.title)), ["A", "B"])
        XCTAssertTrue(try store.links().contains(BoardLink(from: a.id, to: b.id, kind: .hierarchy)))
    }

    func testDeletingBoardDeletesEverythingInside() throws {
        let root = try store.createRoot(title: "R", in: .projects)
        let child = store.createChild(title: "C", in: root, role: .task)
        store.addItem(.sticky, to: child)
        try store.save()

        store.delete(root)
        try store.save()
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Board>()), 0)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<CanvasItem>()), 0)
    }

    func testMovingCardKeepsIdentity() throws {
        let a = try store.createRoot(title: "A", in: .projects)
        let b = try store.createRoot(title: "B", in: .projects)
        let card = store.addItem(.sticky, to: a, at: (x: 1, y: 1))
        let id = card.id
        store.move(card, to: b)
        try store.save()
        XCTAssertEqual(b.items?.map(\.id), [id])
        XCTAssertEqual(a.items?.count, 0)
    }

    func testRepairBreaksParentCycleFromSync() throws {
        let x = try store.createRoot(title: "X", in: .projects)
        let y = try store.createRoot(title: "Y", in: .projects)
        let task = store.createChild(title: "t", in: x, role: .task)
        // What two offline moves can leave behind once both sync.
        x.categoryRaw = nil; y.categoryRaw = nil
        x.parent = y; y.parent = x
        XCTAssertNil(task.category) // terminates instead of looping

        XCTAssertGreaterThan(try store.repairTree(), 0)
        XCTAssertEqual(task.category, .inbox)
        XCTAssertFalse(x.isInParentCycle || y.isInParentCycle)
        XCTAssertEqual(try store.repairTree(), 0)
    }

    func testRepairGivesOrphanRootsACategory() throws {
        let orphan = Board(title: "lost")
        container.mainContext.insert(orphan)
        XCTAssertEqual(try store.repairTree(), 1)
        XCTAssertEqual(orphan.category, .inbox)
    }

    func testMovingBoardRemovesItsArrowsOnTheOldCanvas() throws {
        let a = try store.createRoot(title: "A", in: .projects)
        let b = store.createChild(title: "B", in: a, at: (x: 0, y: 0))
        let c = store.createChild(title: "C", in: a, at: (x: 0, y: 0))
        let arrow = store.addItem(.arrow, to: a, at: (x: 0, y: 0))
        arrow.fromID = b.id; arrow.toID = c.id
        try store.save()

        try store.move(b, to: .category(.resources))
        try store.save()
        XCTAssertEqual(a.items?.count, 0)
        XCTAssertFalse(try store.links().contains { $0.kind == .arrow })
    }

    func testRemindersPersistAndFollowCompletion() throws {
        let task = try store.createRoot(title: "보고서", in: .projects, role: .task)
        task.dueDate = Date().addingTimeInterval(86_400)
        task.hasDueTime = true
        task.reminders = [.minutesBefore(10), .minutesBefore(60), .minutesBefore(10)]
        try store.save()

        let fetched = try XCTUnwrap(try store.board(id: task.id))
        XCTAssertEqual(fetched.reminders, [.minutesBefore(60), .minutesBefore(10)], "deduplicated, earliest first")
        XCTAssertTrue(fetched.hasActiveReminders)
        XCTAssertEqual(ReminderPlanner.plan([fetched]).count, 2)

        store.complete(fetched, includingSubtasks: false)
        XCTAssertFalse(fetched.hasActiveReminders)
        XCTAssertTrue(ReminderPlanner.plan([fetched]).isEmpty)

        fetched.reminders = []
        XCTAssertNil(fetched.remindersData)
    }

    func testDraftFilledInBeforeItIsAddedKeepsItsFields() throws {
        let parent = try store.createRoot(title: "보드", in: .projects)
        let draft = Board(title: "", role: .task)
        draft.dueDate = Date(timeIntervalSince1970: 1_800_000_000)
        draft.hasDueTime = true
        draft.recurrence = Recurrence(frequency: .monthly, anchorDay: 16, workday: .onOrAfterDay)
        draft.reminders = [.minutesBefore(10)]
        XCTAssertEqual(try store.scheduleBoards().count, 0)
        draft.title = "월세"
        store.add(draft, to: parent)
        try store.save()

        let saved = try XCTUnwrap(store.board(id: draft.id))
        XCTAssertEqual(saved.parent?.id, parent.id)
        XCTAssertEqual(saved.title, "월세")
        XCTAssertEqual(saved.dueDate, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(saved.recurrence, Recurrence(frequency: .monthly, anchorDay: 16, workday: .onOrAfterDay))
        XCTAssertEqual(saved.reminders, [.minutesBefore(10)])
        XCTAssertFalse(saved.isPlaced)
    }

    func testChosenAlarmTimeNeedsNoDueDateAndFollowsRepeats() throws {
        let calendar = Calendar.current
        let ring = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: .now))!.addingTimeInterval(9.5 * 3600)
        let loose = try store.createRoot(title: "날짜 없는 일", in: .projects, role: .task)
        loose.reminders = [.at(ring)]
        try store.save()
        XCTAssertEqual(try store.board(id: loose.id)?.reminders, [.at(ring)])
        XCTAssertTrue(loose.hasActiveReminders)
        XCTAssertEqual(ReminderPlanner.plan([loose]).map(\.fireDate), [ring])

        let weekly = try store.createRoot(title: "주간 정리", in: .areas, role: .task)
        weekly.dueDate = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: .now))
        weekly.recurrence = Recurrence(frequency: .weekly)
        weekly.reminders = [.at(ring)]
        let receipt = store.completeWithUndo(weekly, includingSubtasks: false)
        XCTAssertEqual(weekly.reminders, [.at(calendar.date(byAdding: .day, value: 7, to: ring)!)])
        XCTAssertTrue(try store.undoCompletion(receipt))
        XCTAssertEqual(weekly.reminders, [.at(ring)])
    }

    // MARK: Repeating events

    private func weeklyEvent(in parent: Board? = nil) throws -> (Board, Calendar, (Int, Int) -> Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
        let event = Board(title: "주간 회의", role: .event)
        event.startDate = at(7, 10); event.endDate = at(7, 11)
        event.recurrence = Recurrence(frequency: .weekly)
        event.reminders = [.minutesBefore(10)]
        if let parent { store.add(event, to: parent) } else { try store.add(event, in: .inbox) }
        return (event, calendar, at)
    }

    private func starts(_ event: Board, _ calendar: Calendar) -> [Int] {
        let month = calendar.dateInterval(of: .month, for: event.startDate!)!
        return Occurrences.of(event, overlapping: month, calendar: calendar).map { calendar.component(.day, from: $0.start) }
    }

    func testMovingOneOccurrenceLeavesTheSeries() throws {
        let project = try store.createRoot(title: "프로젝트", in: .projects)
        let (event, calendar, at) = try weeklyEvent(in: project)
        let receipt = try store.reschedule(event, slot: at(14, 10), to: DateInterval(start: at(15, 15), end: at(15, 16)), allDay: false, scope: .this)
        XCTAssertEqual(starts(event, calendar), [7, 21, 28])
        let single = try XCTUnwrap(store.board(id: receipt.result))
        XCTAssertEqual(single.startDate, at(15, 15))
        XCTAssertNil(single.recurrence)
        XCTAssertEqual(single.parent?.id, project.id)
        XCTAssertEqual(single.reminders, [.minutesBefore(10)])
        XCTAssertTrue(try store.undo(receipt))
        XCTAssertEqual(starts(event, calendar), [7, 14, 21, 28])
        try store.save()
        XCTAssertEqual(try store.scheduleBoards().count, 1)
    }

    func testMovingFollowingSplitsTheSeries() throws {
        let (event, calendar, at) = try weeklyEvent()
        let receipt = try store.reschedule(event, slot: at(21, 10), to: DateInterval(start: at(22, 9), end: at(22, 10)), allDay: false, scope: .following)
        XCTAssertEqual(starts(event, calendar), [7, 14])
        let rest = try XCTUnwrap(store.board(id: receipt.result))
        XCTAssertEqual(starts(rest, calendar), [22, 29])
        XCTAssertEqual(rest.category, .inbox)
    }

    func testMovingAllShiftsEveryOccurrence() throws {
        let (event, calendar, at) = try weeklyEvent()
        let receipt = try store.reschedule(event, slot: at(21, 10), to: DateInterval(start: at(22, 9), end: at(22, 11)), allDay: false, scope: .all)
        XCTAssertEqual(starts(event, calendar), [8, 15, 22, 29])
        XCTAssertEqual(event.startDate, at(8, 9))
        XCTAssertEqual(event.endDate, at(8, 11))
        event.startDate = at(9, 9)
        XCTAssertFalse(try store.undo(receipt), "그사이 바뀌었으면 되돌리지 않음")
    }

    func testRemovingOccurrences() throws {
        let (event, calendar, at) = try weeklyEvent()
        XCTAssertNotNil(store.remove(slot: at(14, 10), from: event, following: false))
        XCTAssertEqual(starts(event, calendar), [7, 21, 28])
        XCTAssertNotNil(store.remove(slot: at(28, 10), from: event, following: true))
        XCTAssertEqual(starts(event, calendar), [7, 21])
        XCTAssertNil(store.remove(slot: at(7, 10), from: event, following: true), "첫 회부터 모두 = 전체 삭제")
    }

    func testReschedulingATaskAndBack() throws {
        let task = try store.createFromCollection(title: "보고서", role: .task)
        let calendar = Calendar.current
        let nine = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: .now)!
        let receipt = store.reschedule(task, due: nine, timed: true)
        XCTAssertEqual(task.dueDate, nine)
        XCTAssertTrue(task.hasDueTime)
        store.reschedule(task, due: nine, timed: false)
        XCTAssertEqual(task.dueDate, calendar.startOfDay(for: nine))
        XCTAssertFalse(try store.undo(receipt))
    }
}
