import Foundation

/// One alarm on a task (relative to its due date) or an event (relative to its start).
/// Stored on the board and synced, so every device schedules the same alarms for itself.
public enum Reminder: Hashable, Codable, Sendable {
    /// For an item with a time: this many minutes before it. `0` = at the time.
    case minutesBefore(Int)
    /// For a whole-day item: this many days before, at `minuteOfDay` (minutes after midnight).
    case daysBefore(Int, minuteOfDay: Int)

    /// 09:00, the time an all-day alarm rings unless changed.
    public static let defaultMinuteOfDay = 9 * 60

    /// Choices offered when adding an alarm.
    public static let timedPresets: [Reminder] = [
        .minutesBefore(0), .minutesBefore(5), .minutesBefore(10), .minutesBefore(15), .minutesBefore(30),
        .minutesBefore(60), .minutesBefore(120), .minutesBefore(1440), .minutesBefore(2880), .minutesBefore(10080),
    ]
    public static let allDayPresets: [Reminder] = [0, 1, 2, 7].map { .daysBefore($0, minuteOfDay: defaultMinuteOfDay) }

    /// When it rings for an item at `anchor`. `allDay` means `anchor` is a whole day.
    /// A reminder made for the other mode still works: a timed item treats `daysBefore`
    /// as that many days before at the given time, a whole-day item treats `minutesBefore`
    /// as before 09:00 of that day.
    public func fireDate(anchor: Date, allDay: Bool, calendar: Calendar = .current) -> Date? {
        switch self {
        case .minutesBefore(let minutes):
            let base = allDay
                ? calendar.date(byAdding: .minute, value: Self.defaultMinuteOfDay, to: calendar.startOfDay(for: anchor))
                : anchor
            return base.map { $0.addingTimeInterval(TimeInterval(-minutes * 60)) }
        case .daysBefore(let days, let minuteOfDay):
            guard let day = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: anchor)) else { return nil }
            return calendar.date(byAdding: .minute, value: minuteOfDay, to: day)
        }
    }

    /// Whether it belongs with whole-day items in the editor.
    public var isAllDayKind: Bool {
        if case .daysBefore = self { return true }
        return false
    }

    /// Ordering for display: earliest-ringing last, like the system calendar ("1일 전" above "정시").
    public var sortKey: Int {
        switch self {
        case .minutesBefore(let m): m
        case .daysBefore(let d, let minuteOfDay): d * 1440 + (1440 - minuteOfDay)
        }
    }

    /// The same alarm moved to the other mode, so switching 종일/시간 지정 keeps it meaningful.
    public func converted(toAllDay allDay: Bool) -> Reminder {
        switch (self, allDay) {
        case (.minutesBefore(let m), true):
            // "30분 전" becomes the morning of the day; whole days stay whole days.
            return .daysBefore(max(0, m / 1440), minuteOfDay: Self.defaultMinuteOfDay)
        case (.daysBefore(let d, _), false):
            return .minutesBefore(d * 1440)
        default:
            return self
        }
    }
}

/// What the reminder planner reads from a task or event.
public protocol ReminderAttributes: ScheduleAttributes {
    var id: UUID { get }
    var title: String { get }
    var isAllDay: Bool { get }
    var reminders: [Reminder] { get }
}

/// One local notification to schedule on this device.
public struct PlannedReminder: Hashable, Sendable {
    public let boardID: UUID
    public let role: BoardRole
    public let title: String
    public let fireDate: Date
    /// Due date of the task or start of the event.
    public let anchor: Date
    public let allDay: Bool
    /// Event end, for the notification text.
    public let end: Date?

    /// Stable across launches and devices: the same alarm always gets the same id, so
    /// scheduling it again replaces it instead of adding a second notification.
    public var identifier: String {
        "\(ReminderPlanner.prefix)\(boardID.uuidString).\(Int(fireDate.timeIntervalSince1970))"
    }

    /// The board id inside a notification id made by `identifier`.
    public static func boardID(fromIdentifier identifier: String) -> UUID? {
        guard identifier.hasPrefix(ReminderPlanner.prefix) else { return nil }
        let rest = identifier.dropFirst(ReminderPlanner.prefix.count)
        return rest.split(separator: ".").first.flatMap { UUID(uuidString: String($0)) }
    }
}

public enum ReminderPlanner {
    public static let prefix = "reminder."
    /// iOS keeps at most 64 pending notifications per app; leave room for snoozes.
    public static let defaultLimit = 56

    /// The alarms that should be waiting on a device right now, soonest first.
    /// Completed tasks, items without a date, and alarms already past are left out.
    /// A repeating task rings for its current occurrence; completing it moves the due date,
    /// and the next plan picks up the new one.
    public static func plan(_ items: [some ReminderAttributes], now: Date = Date(), calendar: Calendar = .current, limit: Int = defaultLimit) -> [PlannedReminder] {
        var seen = Set<String>()
        var result: [PlannedReminder] = []
        for item in items where !item.reminders.isEmpty {
            let anchor: Date
            let allDay: Bool
            var end: Date? = nil
            switch item.role {
            case .board:
                continue
            case .task:
                guard !item.isCompleted, let due = item.dueDate else { continue }
                anchor = due
                allDay = !item.hasDueTime
            case .event:
                guard let start = item.startDate else { continue }
                anchor = start
                allDay = item.isAllDay
                end = item.endDate
            }
            for reminder in item.reminders {
                guard let fire = reminder.fireDate(anchor: anchor, allDay: allDay, calendar: calendar), fire > now else { continue }
                let planned = PlannedReminder(boardID: item.id, role: item.role, title: item.title,
                                              fireDate: fire, anchor: anchor, allDay: allDay, end: end)
                // Two alarms landing on the same minute ring once.
                if seen.insert(planned.identifier).inserted { result.append(planned) }
            }
        }
        result.sort { ($0.fireDate, $0.identifier) < ($1.fireDate, $1.identifier) }
        return Array(result.prefix(limit))
    }
}
