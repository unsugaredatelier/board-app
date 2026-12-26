import Foundation

/// When a task is due, coarse enough to group a short list. In display order.
public enum DueBucket: Int, CaseIterable, Sendable {
    case overdue, today, tomorrow, week, later, undated

    public static func of(_ item: some ScheduleAttributes, now: Date = Date(), calendar: Calendar = .current) -> DueBucket {
        guard let due = item.dueDate else { return .undated }
        if TaskQuery.isOverdue(item, now: now, calendar: calendar) { return .overdue }
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: due)).day ?? 0
        switch days {
        case ...0: return .today
        case 1: return .tomorrow
        case 2..<7: return .week
        default: return .later
        }
    }
}

/// One line of the task list: subtasks sit under their parent task, one level deeper.
public struct PanelTask<Node: AnyObject> {
    public let node: Node
    public let depth: Int
}

/// A board's own tasks: open ones grouped by due date, finished ones apart.
public struct PanelTasks<Node: AnyObject> {
    public let sections: [(bucket: DueBucket, tasks: [PanelTask<Node>])]
    public let completed: [Node]
    public var openCount: Int { sections.reduce(0) { $0 + $1.tasks.count } }
}

/// A board's own events by day. An event already running is listed under today.
public struct PanelAgenda<Node: AnyObject> {
    public let days: [(day: Date, events: [Node])]
    public let undated: [Node]
    /// Over before today, most recent first.
    public let past: [Node]
    public var upcomingCount: Int { undated.count + days.reduce(0) { $0 + $1.events.count } }
}

extension Panel {
    public static func tasks<Node: BoardTreeNode & ScheduleAttributes>(
        of board: Node, now: Date = Date(), calendar: Calendar = .current
    ) -> PanelTasks<Node> {
        var families: [[PanelTask<Node>]] = []
        var completed: [Node] = []
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(board)]

        // `depth` is nil outside any open task: the next open task there starts its own family.
        func visit(_ node: Node, depth: Int?) {
            guard seen.insert(ObjectIdentifier(node)).inserted else { return }
            var below = depth
            if node.role == .task {
                if node.isCompleted {
                    completed.append(node)
                } else {
                    let level = depth.map { $0 + 1 } ?? 0
                    let line = PanelTask(node: node, depth: level)
                    if level == 0 { families.append([line]) } else { families[families.count - 1].append(line) }
                    below = level
                }
            }
            node.treeChildren.forEach { visit($0, depth: below) }
        }
        board.treeChildren.filter(\.role.isSchedule).forEach { visit($0, depth: nil) }

        let grouped = Dictionary(grouping: families.enumerated()) { DueBucket.of($0.element[0].node, now: now, calendar: calendar) }
        let sections = DueBucket.allCases.compactMap { bucket -> (bucket: DueBucket, tasks: [PanelTask<Node>])? in
            guard let group = grouped[bucket] else { return nil }
            let sorted = group.sorted {
                let a = $0.element[0].node.dueDate ?? .distantFuture, b = $1.element[0].node.dueDate ?? .distantFuture
                return (a, $0.offset) < (b, $1.offset)
            }
            return (bucket, sorted.flatMap(\.element))
        }
        return PanelTasks(sections: sections, completed: completed)
    }

    public static func agenda<Node: BoardTreeNode & ScheduleAttributes & AllDayAttributes>(
        of board: Node, now: Date = Date(), calendar: Calendar = .current
    ) -> PanelAgenda<Node> {
        let events = board.treeChildren.filter(\.role.isSchedule)
            .flatMap { [$0] + $0.descendants }
            .filter { $0.role == .event }
        let today = calendar.startOfDay(for: now)
        var byDay: [Date: [(start: Date, event: Node)]] = [:]
        var undated: [Node] = [], past: [Node] = []
        for event in events {
            guard let start = event.startDate else { undated.append(event); continue }
            // A repeating event is listed once, under its next occurrence.
            if let next = event.recurrence.flatMap({ _ in Occurrences.next(of: event, onOrAfter: today, calendar: calendar) }) {
                byDay[max(today, calendar.startOfDay(for: next.start)), default: []].append((next.start, event))
            } else if EventTiming.lastDay(start: start, end: event.endDate, calendar: calendar) < today {
                past.append(event)
            } else {
                byDay[max(today, calendar.startOfDay(for: start)), default: []].append((start, event))
            }
        }
        func start(_ node: Node) -> Date { node.startDate ?? .distantPast }
        return PanelAgenda(
            days: byDay.keys.sorted().map { day in (day, (byDay[day] ?? []).sorted { $0.start < $1.start }.map(\.event)) },
            undated: undated,
            past: past.sorted { start($0) > start($1) }
        )
    }
}
