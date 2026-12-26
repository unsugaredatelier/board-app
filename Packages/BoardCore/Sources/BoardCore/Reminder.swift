import Foundation

/// One alarm on a task or an event: relative to its due date or start, or at a moment of its own.
/// Stored on the board and synced, so every device schedules the same alarms for itself.
public enum Reminder: Hashable, Codable, Sendable {
    /// For an item with a time: this many minutes before it. `0` = at the time.
    case minutesBefore(Int)
    /// For a whole-day item: this many days before, at `minuteOfDay` (minutes after midnight).
    case daysBefore(Int, minuteOfDay: Int)
    /// At a chosen date and time, whatever the item's own date is. Works without one, too.
    /// Builds before this case can't read a list that contains it and show no alarms for that item.
    case at(Date)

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
        case .at(let date):
            return date
        }
    }

    /// Whether it has a date of its own instead of following the item's.
    public var isAbsolute: Bool {
        if case .at = self { return true }
        return false
    }

    /// The time a new `.at` alarm starts from: 09:00 on the item's day, or the next full hour
    /// when that has passed or the item has no date.
    public static func suggestedTime(anchor: Date?, now: Date = Date(), calendar: Calendar = .current) -> Date {
        if let anchor, let morning = calendar.date(byAdding: .minute, value: defaultMinuteOfDay, to: calendar.startOfDay(for: anchor)),
           morning > now { return morning }
        return calendar.nextDate(after: now, matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(3600)
    }

    /// For a repeating item that moved from one occurrence to the next: a chosen time moves by as
    /// many days, so it rings for the new occurrence as well. Relative alarms follow by themselves.
    public func moved(from old: Date, to new: Date, calendar: Calendar = .current) -> Reminder {
        guard case .at(let date) = self else { return self }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: old), to: calendar.startOfDay(for: new)).day ?? 0
        return calendar.date(byAdding: .day, value: days, to: date).map(Reminder.at) ?? self
    }

    /// Ordering for display, highest first, like the system calendar ("1일 전" above "정시").
    /// Chosen times come after the relative ones, soonest first.
    public var sortKey: Int {
        switch self {
        case .minutesBefore(let m): m
        case .daysBefore(let d, let minuteOfDay): d * 1440 + (1440 - minuteOfDay)
        case .at(let date): -Int(date.timeIntervalSince1970 / 60)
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
public protocol ReminderAttributes: ScheduleAttributes, AllDayAttributes {
    var id: UUID { get }
    var title: String { get }
    var reminders: [Reminder] { get }
}

/// One local notification to schedule on this device.
public struct PlannedReminder: Hashable, Sendable {
    public let boardID: UUID
    public let role: BoardRole
    public let title: String
    public let fireDate: Date
    /// Due date of the task or start of the event. `nil` for a task without a due date.
    public let anchor: Date?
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
    /// Completed tasks, relative alarms on items without a date, and alarms already past are left out.
    /// A repeating task rings for its current occurrence; completing it moves the due date,
    /// and the next plan picks up the new one.
    public static func plan(_ items: [some ReminderAttributes], now: Date = Date(), calendar: Calendar = .current, limit: Int = defaultLimit) -> [PlannedReminder] {
        var seen = Set<String>()
        var result: [PlannedReminder] = []
        for item in items where !item.reminders.isEmpty {
            var anchors: [(start: Date?, end: Date?)]
            let allDay: Bool
            switch item.role {
            case .board:
                continue
            case .task:
                guard !item.isCompleted else { continue }
                anchors = [(item.dueDate, nil)]
                allDay = !item.hasDueTime
            case .event:
                anchors = [(item.startDate, item.endDate)]
                allDay = item.isAllDay
                if item.recurrence != nil {
                    // Its coming occurrences: enough to keep ringing until the app plans again.
                    let window = DateInterval(start: now, duration: 60 * 86400)
                    anchors = Occurrences.of(item, overlapping: window, calendar: calendar).prefix(12).map { ($0.start, $0.end) }
                }
            }
            for (anchor, end) in anchors {
                for reminder in item.reminders {
                    // Only an alarm with a time of its own can ring for an item without a date.
                    guard anchor != nil || reminder.isAbsolute,
                          let fire = reminder.fireDate(anchor: anchor ?? now, allDay: allDay, calendar: calendar), fire > now
                    else { continue }
                    let planned = PlannedReminder(boardID: item.id, role: item.role, title: item.title,
                                                  fireDate: fire, anchor: anchor, allDay: allDay, end: end)
                    // Two alarms landing on the same minute ring once.
                    if seen.insert(planned.identifier).inserted { result.append(planned) }
                }
            }
        }
        result.sort { ($0.fireDate, $0.identifier) < ($1.fireDate, $1.identifier) }
        return Array(result.prefix(limit))
    }
}
