import Foundation
import SwiftData
import BoardCore

/// All writes to the board tree go through here so the tree rules hold:
/// - every record is inside some board
/// - only top-level boards carry a category
/// - a card lives on exactly one board
@MainActor
public struct BoardStore {
    public let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    // MARK: Reading

    /// Top-level boards of a category, in sidebar order.
    public func roots(in category: BoardCategory) throws -> [Board] {
        let raw: String? = category.rawValue
        let descriptor = FetchDescriptor<Board>(
            predicate: #Predicate { $0.categoryRaw == raw },
            sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)]
        )
        return try context.fetch(descriptor)
    }

    /// Everything waiting in the inbox, newest first.
    public func unsorted() throws -> [Board] {
        try roots(in: .inbox).filter(\.isUnsorted).sorted { $0.createdAt > $1.createdAt }
    }

    public func board(id: UUID) throws -> Board? {
        var descriptor = FetchDescriptor<Board>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    public func allBoards() throws -> [Board] {
        try context.fetch(FetchDescriptor<Board>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    /// All task and event boards, from every board. Feeds the task list and the calendar.
    public func scheduleBoards() throws -> [Board] {
        let plain = BoardRole.board.rawValue
        return try context.fetch(FetchDescriptor<Board>(predicate: #Predicate { $0.roleRaw != plain }))
    }

    public func tasks(matching query: TaskQuery, now: Date = Date(), calendar: Calendar = .current) throws -> [Board] {
        try scheduleBoards().filter { query.matches($0, category: $0.category, now: now, calendar: calendar) }
    }

    /// Events overlapping `interval`. Archived ones are left out unless asked for.
    public func events(in interval: DateInterval, includeArchives: Bool = false) throws -> [Board] {
        try scheduleBoards().filter { board in
            guard board.role == .event, let start = board.startDate else { return false }
            if !includeArchives, board.category?.isHiddenByDefault == true { return false }
            let end = max(board.endDate ?? start, start)
            return start < interval.end && end >= interval.start
        }
        .sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }
    }

    /// Every link between boards: hierarchy, arrows, `[[links]]`, shortcuts.
    public func links() throws -> [BoardLink] {
        let boards = try allBoards().map(\.ref)
        let items = try context.fetch(FetchDescriptor<CanvasItem>()).compactMap(\.ref)
        return LinkIndex.links(boards: boards, items: items)
    }

    public func backlinks(to board: Board) throws -> [Board] {
        try LinkIndex.backlinks(to: board.id, in: links()).compactMap { try self.board(id: $0) }
    }

    // MARK: Creating

    /// A new top-level board in a category.
    @discardableResult
    public func createRoot(title: String, in category: BoardCategory, role: BoardRole = .board) throws -> Board {
        let board = Board(title: title, role: role, category: category)
        board.sortIndex = try nextRootSortIndex(in: category)
        context.insert(board)
        return board
    }

    /// Puts a board that was filled in before it existed at the top of a category.
    @discardableResult
    public func add(_ board: Board, in category: BoardCategory) throws -> Board {
        board.categoryRaw = category.rawValue
        board.createdAt = Date()
        board.updatedAt = Date()
        board.sortIndex = try nextRootSortIndex(in: category)
        context.insert(board)
        return board
    }

    /// A board inside `parent`. With a position it is placed on the canvas;
    /// without one it waits in the parent's "미배치" tray (quick input).
    @discardableResult
    public func createChild(title: String, in parent: Board, role: BoardRole = .board, at position: (x: Double, y: Double)? = nil) -> Board {
        add(Board(title: title, role: role), to: parent, at: position)
    }

    /// Puts a board that was filled in before it existed (the panel's add form) inside `parent`.
    @discardableResult
    public func add(_ board: Board, to parent: Board, at position: (x: Double, y: Double)? = nil) -> Board {
        board.createdAt = Date()
        board.updatedAt = Date()
        board.sortIndex = ((parent.children ?? []).map(\.sortIndex).max() ?? -1) + 1
        if let position {
            board.isPlaced = true
            board.canvasX = position.x
            board.canvasY = position.y
        }
        context.insert(board)
        board.parent = parent
        parent.updatedAt = Date()
        return board
    }

    /// For tasks and events created straight in the task list or calendar.
    /// They wait unsorted in the inbox (수집함) until moved to an area or a board.
    @discardableResult
    public func createFromCollection(title: String, role: BoardRole) throws -> Board {
        try createRoot(title: title, in: .inbox, role: role)
    }

    @discardableResult
    public func addItem(_ kind: CanvasItemKind, to board: Board, at position: (x: Double, y: Double)? = nil) -> CanvasItem {
        let item = CanvasItem(kind: kind)
        if let position {
            item.x = position.x
            item.y = position.y
        } else {
            item.isPlaced = false
        }
        context.insert(item)
        item.board = board
        board.updatedAt = Date()
        return item
    }

    public func createEvent(title: String, start: Date, end: Date, allDay: Bool, externalID: String? = nil) throws -> Board {
        let event = try createFromCollection(title: title, role: .event)
        event.startDate = start
        event.endDate = max(start, end)
        event.isAllDay = allDay
        event.externalEventID = externalID
        return event
    }

    // MARK: Moving

    public enum Destination {
        /// Top level of a category.
        case category(BoardCategory)
        /// Inside another board; lands in its "미배치" tray.
        case board(Board)
    }

    /// Moves a board with everything under it.
    public func move(_ board: Board, to destination: Destination) throws {
        try move([board], to: destination)
    }

    /// Validate the entire drop before mutating any card or connector.
    public func move(_ boards: [Board], to destination: Destination) throws {
        var seen = Set<UUID>()
        let unique = boards.filter { seen.insert($0.id).inserted }
        let roots = unique.filter { !$0.ancestors.contains { seen.contains($0.id) } }
        let firstIndex: Double
        switch destination {
        case .category(let category):
            firstIndex = try nextRootSortIndex(in: category)
        case .board(let parent):
            for board in unique { try TreeRules.validateMove(board, under: parent) }
            firstIndex = ((parent.children ?? []).map(\.sortIndex).max() ?? -1) + 1
        }
        for (index, board) in roots.enumerated() {
            switch destination {
            case .category(let category):
                if board.parent == nil && board.rootCategory == category { continue }
                removeArrows(touching: board, on: board.parent)
                // Taken out of a board, it keeps the affiliation it followed there.
                if board.ownAffiliations == nil { board.ownAffiliations = board.affiliations }
                board.parent = nil
                board.categoryRaw = category.rawValue
            case .board(let parent):
                if board.parent === parent { continue }
                removeArrows(touching: board, on: board.parent)
                // Filed from the inbox, or already the same: it follows its new board from now on.
                let above = parent.affiliations
                if !above.isEmpty, board.rootCategory == .inbox || board.ownAffiliations == above {
                    board.ownAffiliations = nil
                }
                board.categoryRaw = nil
                board.parent = parent
            }
            board.sortIndex = firstIndex + Double(index)
            board.isPlaced = false
            board.updatedAt = Date()
        }
    }

    public func move(_ item: CanvasItem, to board: Board) {
        guard item.board !== board, item.kind != .arrow else { return }
        removeArrows(id: item.id, on: item.board)
        item.board = board
        item.isPlaced = false
        item.updatedAt = Date()
    }

    // MARK: Tasks

    public func completionPlan(for task: Board) -> CompletionPlan {
        TaskRules.completionPlan(for: task)
    }

    /// Completes a task. A repeating task moves to its next occurrence instead,
    /// keeping the same board.
    public func complete(_ task: Board, includingSubtasks: Bool, now: Date = Date(), calendar: Calendar = .current) {
        if includingSubtasks {
            for subtask in TaskRules.openSubtasks(of: task) { markCompleted(subtask, now: now, calendar: calendar) }
        }
        markCompleted(task, now: now, calendar: calendar)
    }

    public struct CompletionReceipt {
        fileprivate struct State: Equatable {
            let id: UUID
            let completed: Bool
            let completedAt: Date?
            let due: Date?
            let recurrence: Data?
            let timed: Bool
            let reminders: Data?

            init(_ board: Board) {
                id = board.id
                completed = board.isCompleted
                completedAt = board.completedAt
                due = board.dueDate
                recurrence = board.recurrenceData
                timed = board.hasDueTime
                reminders = board.remindersData
            }
        }
        fileprivate let before: [State]
        fileprivate let after: [State]
    }

    public func completeWithUndo(_ task: Board, includingSubtasks: Bool) -> CompletionReceipt {
        let affected = [task] + (includingSubtasks ? TaskRules.openSubtasks(of: task) : [])
        let before = affected.map(CompletionReceipt.State.init)
        complete(task, includingSubtasks: includingSubtasks)
        return CompletionReceipt(before: before, after: affected.map(CompletionReceipt.State.init))
    }

    /// Do not overwrite another window's edits or restore only part of a group.
    public func undoCompletion(_ receipt: CompletionReceipt) throws -> Bool {
        var targets: [Board] = []
        for state in receipt.after {
            guard let current = try board(id: state.id), current.role == .task,
                  CompletionReceipt.State(current) == state else { return false }
            targets.append(current)
        }
        for (target, previous) in zip(targets, receipt.before) {
            target.isCompleted = previous.completed
            target.completedAt = previous.completedAt
            target.dueDate = previous.due
            target.recurrenceData = previous.recurrence
            target.remindersData = previous.reminders
            target.updatedAt = .now
        }
        return true
    }

    public func reopen(_ task: Board) {
        task.isCompleted = false
        task.completedAt = nil
        task.updatedAt = Date()
    }

    private func markCompleted(_ task: Board, now: Date, calendar: Calendar) {
        task.updatedAt = now
        task.completedAt = now
        if let rule = task.recurrence,
           let next = TaskRules.nextDueDate(current: task.dueDate, recurrence: rule, now: now, calendar: calendar) {
            let anchored = rule.anchored(to: task.dueDate ?? now, calendar: calendar)
            if anchored != rule { task.recurrence = anchored }
            if let due = task.dueDate, task.reminders.contains(where: \.isAbsolute) {
                task.reminders = task.reminders.map { $0.moved(from: due, to: next, calendar: calendar) }
            }
            task.dueDate = next
            task.isCompleted = false
        } else {
            task.isCompleted = true
        }
    }

    // MARK: Deleting

    /// Deletes the board and everything inside it.
    public func delete(_ board: Board) {
        removeArrows(touching: board, on: board.parent)
        context.delete(board)
    }

    public func delete(_ item: CanvasItem) {
        removeArrows(id: item.id, on: item.board)
        context.delete(item)
    }

    private func removeArrows(touching board: Board, on canvas: Board?) {
        removeArrows(id: board.id, on: canvas)
    }

    private func removeArrows(id: UUID, on canvas: Board?) {
        guard let canvas else { return }
        for arrow in canvas.items ?? [] where arrow.kind == .arrow && (arrow.fromID == id || arrow.toID == id) {
            context.delete(arrow)
        }
    }

    // MARK: Repair

    /// Fixes tree shapes that per-device rules can't prevent once sync merges edits:
    /// - a parent cycle (device A moved X under Y while device B moved Y under X)
    /// - a top-level board with no category (e.g. its parent was deleted on another device)
    /// Each affected board goes to the inbox (수집함), so nothing is lost or hidden.
    /// Returns how many boards it changed. Cheap when nothing is wrong; run after each sync import.
    @discardableResult
    public func repairTree() throws -> Int {
        var fixed = 0
        for board in try allBoards() {
            if board.isInParentCycle {
                board.parent = nil
                board.categoryRaw = BoardCategory.inbox.rawValue
                board.sortIndex = try nextRootSortIndex(in: .inbox)
                fixed += 1
            } else if board.parent == nil, board.rootCategory == nil {
                board.categoryRaw = BoardCategory.inbox.rawValue
                board.sortIndex = try nextRootSortIndex(in: .inbox)
                fixed += 1
            }
        }
        fixed += try mergeAffiliations()
        if fixed > 0 { try save() }
        return fixed
    }

    /// Text cards were folded into documents (January 2027): turns the ones already on boards, or still
    /// arriving from a device with an older version, into documents with the same words. A single line on
    /// a board was a big label, so it becomes a heading. Returns how many it changed.
    @discardableResult
    public func adoptTexts(height: (_ markdown: String, _ width: Double) -> Double) throws -> Int {
        let kind = CanvasItemKind.text.rawValue
        let texts = try context.fetch(FetchDescriptor<CanvasItem>(predicate: #Predicate { $0.kindRaw == kind }))
        for item in texts {
            let words = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let isLabel = item.isPlaced && !words.contains("\n") && LiveMarkdown.lines(words)[0].kind == .paragraph
            if item.markdown.isEmpty { item.markdown = isLabel ? "# " + words : item.text }
            item.text = ""
            item.kind = .document
            item.width = max(item.width, 200)
            item.height = height(item.markdown, item.width)
        }
        if !texts.isEmpty { try save() }
        return texts.count
    }

    /// The event imported from an outside calendar, if it was imported before.
    public func importedEvent(externalID: String) throws -> Board? {
        let id: String? = externalID
        var descriptor = FetchDescriptor<Board>(predicate: #Predicate { $0.externalEventID == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// Ids of all imported outside events, to hide them from the gray outside list.
    public func importedExternalIDs() throws -> Set<String> {
        let descriptor = FetchDescriptor<Board>(predicate: #Predicate { $0.externalEventID != nil })
        return Set(try context.fetch(descriptor).compactMap(\.externalEventID))
    }

    public func save() throws {
        if context.hasChanges { try context.save() }
    }

    private func nextRootSortIndex(in category: BoardCategory) throws -> Double {
        (try roots(in: category).map(\.sortIndex).max() ?? -1) + 1
    }
}
