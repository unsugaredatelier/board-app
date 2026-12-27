import Foundation

/// An event from outside the app (the device's calendars) that belongs in the morning summary.
public struct DigestEvent: Sendable {
    public let title: String
    public let start: Date
    public let end: Date?
    public let isAllDay: Bool

    public init(title: String, start: Date, end: Date?, isAllDay: Bool) {
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
    }
}

/// One morning's summary notification.
public struct DailyDigest: Hashable, Sendable {
    /// Named after the day, so planning again replaces that morning's summary.
    public let identifier: String
    public let fireDate: Date
    public let title: String
    public let body: String
}

/// Writes the 07:00 summary of each of the coming days.
///
/// A local notification can't read data when it rings, so its text is fixed when it is planned.
/// Several mornings are planned at once and planned again whenever something changes.
public enum DailyDigestPlanner {
    public static let prefix = "digest."
    public static let hour = 7
    /// Mornings planned ahead: how long summaries keep coming if the app never gets to run.
    public static let daysAhead = 14
    /// Lines listed before the rest becomes "외 N개".
    static let maxLines = 8

    /// - Parameters:
    ///   - mark: a short note after an item's title, such as the business it belongs to.
    ///   - time: formats a time of day for the text ("오전 10:00").
    public static func plan<Item: ReminderAttributes>(
        _ items: [Item], external: [DigestEvent] = [],
        now: Date = Date(), calendar: Calendar = .current, days: Int = daysAhead,
        mark: (Item) -> String? = { _ in nil }, time: (Date) -> String
    ) -> [DailyDigest] {
        let tasks = items.filter { $0.role == .task && !$0.isCompleted && $0.dueDate != nil }
        let today = calendar.startOfDay(for: now)
        let window = DateInterval(start: today, end: calendar.date(byAdding: .day, value: days + 1, to: today) ?? today)
        let events = external + items.flatMap { item in
            Occurrences.of(item, overlapping: window, calendar: calendar).map {
                DigestEvent(title: marked(item, mark), start: $0.start, end: $0.end, isAllDay: item.isAllDay)
            }
        }
        return (0...days).compactMap { offset -> DailyDigest? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let fire = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day), fire > now
            else { return nil }
            return digest(day: day, fire: fire, tasks: tasks, events: events, calendar: calendar, mark: mark, time: time)
        }
        .prefix(days).map { $0 }
    }

    private static func digest<Item: ReminderAttributes>(
        day: Date, fire: Date, tasks: [Item], events: [DigestEvent],
        calendar: Calendar, mark: (Item) -> String?, time: (Date) -> String
    ) -> DailyDigest? {
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }

        let todaysEvents = events
            .filter { $0.start < dayEnd && ($0.start >= day || ($0.end ?? $0.start) > day) }
            .sorted { ($0.isAllDay ? 0 : 1, $0.start, $0.title) < ($1.isAllDay ? 0 : 1, $1.start, $1.title) }
        let dueToday = tasks
            .filter { ($0.dueDate ?? .distantPast) >= day && ($0.dueDate ?? .distantFuture) < dayEnd }
            .sorted { ($0.hasDueTime ? 0 : 1, $0.dueDate ?? day, $0.title) < ($1.hasDueTime ? 0 : 1, $1.dueDate ?? day, $1.title) }
        let overdue = tasks.filter { ($0.dueDate ?? .distantFuture) < day }.count

        var lines = todaysEvents.map { event in
            let when = event.isAllDay ? "종일" : event.start < day ? "계속" : time(event.start)
            return "\(when) \(named(event.title))"
        }
        lines += dueToday.map { task in
            let when = task.hasDueTime ? task.dueDate.map { time($0) + " " } ?? "" : ""
            return "○ \(when)\(marked(task, mark))"
        }
        if lines.count > maxLines {
            lines = Array(lines.prefix(maxLines - 1)) + ["외 \(lines.count - maxLines + 1)개"]
        }
        if overdue > 0 { lines.append("밀린 태스크 \(overdue)개") }

        var counts: [String] = []
        if !todaysEvents.isEmpty { counts.append("일정 \(todaysEvents.count)개") }
        if !dueToday.isEmpty { counts.append("태스크 \(dueToday.count)개") }

        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return DailyDigest(
            identifier: "\(prefix)\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)",
            fireDate: fire,
            title: counts.isEmpty ? "오늘은 예정된 일정과 태스크가 없어요" : "오늘 " + counts.joined(separator: ", "),
            body: lines.joined(separator: "\n")
        )
    }

    private static func marked<Item: ReminderAttributes>(_ item: Item, _ mark: (Item) -> String?) -> String {
        named(item.title) + (mark(item).map { " · \($0)" } ?? "")
    }

    private static func named(_ title: String) -> String { title.isEmpty ? "제목 없음" : title }
}
