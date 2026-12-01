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

    /// A board inside `parent`. With a position it is placed on the canvas;
    /// without one it waits in the parent's "미배치" tray (quick input).
    @discardableResult
    public func createChild(title: String, in parent: Board, role: BoardRole = .board, at position: (x: Double, y: Double)? = nil) -> Board {
        let board = Board(title: title, role: role)
        board.sortIndex = Double(parent.children?.count ?? 0)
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
    /// They become top-level boards under 잡무 and can be moved later.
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

    // MARK: Moving

    public enum Destination {
        /// Top level of a category.
        case category(BoardCategory)
        /// Inside another board; lands in its "미배치" tray.
        case board(Board)
    }

    /// Moves a board with everything under it.
    public func move(_ board: Board, to destination: Destination) throws {
        switch destination {
        case .category(let category):
            board.parent = nil
            board.categoryRaw = category.rawValue
            board.sortIndex = try nextRootSortIndex(in: category)
        case .board(let newParent):
            try TreeRules.validateMove(board, under: newParent)
            board.categoryRaw = nil
            board.parent = newParent
            board.sortIndex = Double(newParent.children?.count ?? 0)
        }
        board.isPlaced = false
        board.updatedAt = Date()
    }

    /// Moves a card to another board. The card keeps its id, so shortcuts to it keep working.
    public func move(_ item: CanvasItem, to board: Board) {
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

    public func reopen(_ task: Board) {
        task.isCompleted = false
        task.completedAt = nil
        task.updatedAt = Date()
    }

    private func markCompleted(_ task: Board, now: Date, calendar: Calendar) {
        task.updatedAt = now
        task.completedAt = now
        if let next = TaskRules.nextDueDate(current: task.dueDate, recurrence: task.recurrence, now: now, calendar: calendar) {
            task.dueDate = next
            task.isCompleted = false
        } else {
            task.isCompleted = true
        }
    }

    // MARK: Deleting

    /// Deletes the board and everything inside it.
    public func delete(_ board: Board) {
        context.delete(board)
    }

    public func delete(_ item: CanvasItem) {
        context.delete(item)
    }

    public func save() throws {
        if context.hasChanges { try context.save() }
    }

    private func nextRootSortIndex(in category: BoardCategory) throws -> Double {
        (try roots(in: category).map(\.sortIndex).max() ?? -1) + 1
    }
}
