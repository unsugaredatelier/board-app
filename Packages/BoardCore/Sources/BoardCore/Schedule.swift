import Foundation

/// Task and event attributes, read by filters and the calendar.
public protocol ScheduleAttributes {
    var role: BoardRole { get }
    var isCompleted: Bool { get }
    var dueDate: Date? { get }
    /// `false` means `dueDate` is a whole day (stored at its start).
    var hasDueTime: Bool { get }
    var startDate: Date? { get }
    var endDate: Date? { get }
    var recurrence: Recurrence? { get }
}

public extension ScheduleAttributes {
    var recurrence: Recurrence? { nil }
}

public enum TaskDateFilter: String, CaseIterable, Codable, Sendable {
    case all, today, thisWeek, overdue
}

public struct TaskQuery: Sendable {
    public var dateFilter: TaskDateFilter
    public var hideCompleted: Bool
    public var includeArchives: Bool

    public init(dateFilter: TaskDateFilter = .all, hideCompleted: Bool = true, includeArchives: Bool = false) {
        self.dateFilter = dateFilter
        self.hideCompleted = hideCompleted
        self.includeArchives = includeArchives
    }

    public func matches(_ item: some ScheduleAttributes, category: BoardCategory?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard item.role == .task else { return false }
        if hideCompleted && item.isCompleted { return false }
        if !includeArchives && category?.isHiddenByDefault == true { return false }
        switch dateFilter {
        case .all:
            return true
        case .today:
            guard let due = item.dueDate else { return false }
            return calendar.isDate(due, inSameDayAs: now)
        case .thisWeek:
            guard let due = item.dueDate,
                  let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return false }
            return due >= week.start && due < week.end
        case .overdue:
            return Self.isOverdue(item, now: now, calendar: calendar)
        }
    }

    public static func isOverdue(_ item: some ScheduleAttributes, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard item.role == .task, !item.isCompleted, let due = item.dueDate else { return false }
        return item.hasDueTime ? due < now : due < calendar.startOfDay(for: now)
    }
}

public enum CompletionPlan: Equatable {
    /// Nothing below is open: just complete it.
    case completeOnly
    /// Ask "하위 태스크 N개도 함께 완료할까요?" → [함께 완료 / 이것만 완료].
    case askAboutSubtasks(count: Int)
}

public enum TaskRules {
    /// Open tasks anywhere inside a task's board. Those are its subtasks.
    public static func openSubtasks<Node: BoardTreeNode & ScheduleAttributes>(of task: Node) -> [Node] {
        task.descendants.filter { $0.role == .task && !$0.isCompleted }
    }

    public static func completionPlan<Node: BoardTreeNode & ScheduleAttributes>(for task: Node) -> CompletionPlan {
        let count = openSubtasks(of: task).count
        return count == 0 ? .completeOnly : .askAboutSubtasks(count: count)
    }

    /// For a repeating task: the due date of the next occurrence, or `nil` if the series is over
    /// (then the task is really completed).
    /// Completing late skips the missed occurrences: the next date is never before today.
    public static func nextDueDate(current: Date?, recurrence: Recurrence?, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let recurrence else { return nil }
        let rule = recurrence.anchored(to: current ?? now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        guard var next = rule.nextOccurrence(after: current ?? now, calendar: calendar) else { return nil }
        var steps = 0
        while next < today, steps < 5000 {
            guard let later = rule.nextOccurrence(after: next, calendar: calendar) else { return nil }
            next = later
            steps += 1
        }
        return next
    }

    /// Whether a board shows the 📝 mark: something was written inside it.
    public static func hasNotes(itemCount: Int, childCount: Int, hasDrawing: Bool) -> Bool {
        itemCount > 0 || childCount > 0 || hasDrawing
    }
}

/// The side panel of a board.
public struct PanelContents<Node: AnyObject> {
    /// Tasks and events added directly on this board. Shown first.
    public let own: [Node]
    /// One group per child board that contains tasks or events. Collapsed by default.
    public let groups: [(board: Node, items: [Node])]
}

public enum Panel {
    public static func contents<Node: BoardTreeNode & ScheduleAttributes>(for board: Node, hideCompleted: Bool = true) -> PanelContents<Node> {
        func visible(_ node: Node) -> Bool {
            node.role.isSchedule && !(hideCompleted && node.isCompleted)
        }
        var own: [Node] = []
        var groups: [(board: Node, items: [Node])] = []
        for child in board.treeChildren {
            if child.role.isSchedule {
                // Its own subtasks stay under it (shown indented), so add the whole branch.
                if visible(child) { own.append(child) }
                own.append(contentsOf: child.descendants.filter(visible))
            } else {
                let items = child.descendants.filter(visible)
                if !items.isEmpty { groups.append((child, items)) }
            }
        }
        return PanelContents(own: own, groups: groups)
    }
}
