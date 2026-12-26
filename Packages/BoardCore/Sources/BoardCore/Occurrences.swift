import Foundation

/// One time a repeating item falls on the calendar. A one-off event has exactly one.
public struct OccurrenceSpan: Hashable, Sendable {
    /// Where the rule puts it. Names the occurrence when one is deleted or moved.
    public let slot: Date
    public let start: Date
    public let end: Date

    public init(slot: Date, start: Date, end: Date) {
        self.slot = slot
        self.start = start
        self.end = end
    }
}

/// Works out the dates of repeating events and tasks. Nothing is stored per occurrence:
/// the board holds the first date (event) or the current one (task) and the rule.
public enum Occurrences {
    /// The occurrences of an event that touch `interval`, in order. A one-off event gives itself.
    public static func of(_ event: some ScheduleAttributes & AllDayAttributes, overlapping interval: DateInterval,
                          calendar: Calendar = .current) -> [OccurrenceSpan] {
        guard event.role == .event, let start = event.startDate else { return [] }
        let end = max(event.endDate ?? start, start)
        func touches(_ span: OccurrenceSpan) -> Bool {
            span.start < interval.end && (span.end > interval.start || span.start >= interval.start)
        }
        guard let rule = event.recurrence else {
            let only = OccurrenceSpan(slot: start, start: start, end: end)
            return touches(only) ? [only] : []
        }
        let length = end.timeIntervalSince(start)
        let excluded = Set(rule.excluded ?? [])
        return dates(from: start, rule: rule, after: interval.start.addingTimeInterval(-length - 86400), before: interval.end, calendar: calendar)
            .filter { !excluded.contains($0) }
            .map { span(at: $0, of: event, first: start, end: end, calendar: calendar) }
            .filter(touches)
    }

    /// The occurrence running on `day` or the first one after it. `nil` once the series is over.
    public static func next(of event: some ScheduleAttributes & AllDayAttributes, onOrAfter day: Date,
                            calendar: Calendar = .current) -> OccurrenceSpan? {
        // Widen step by step: most rules repeat within weeks, yearly ones within years.
        for days in [40.0, 400, 4000, 12000] {
            let window = DateInterval(start: day, duration: days * 86400)
            if let first = of(event, overlapping: window, calendar: calendar).first { return first }
            if event.recurrence == nil { return nil }
        }
        return nil
    }

    /// When an open repeating task comes back after its current due date, inside `interval`.
    /// Dates before today are left out: finishing late skips them (`TaskRules.nextDueDate`).
    public static func upcoming(of task: some ScheduleAttributes, in interval: DateInterval,
                                now: Date = Date(), calendar: Calendar = .current) -> [Date] {
        guard task.role == .task, !task.isCompleted, let due = task.dueDate, let rule = task.recurrence else { return [] }
        let earliest = max(interval.start, calendar.startOfDay(for: now))
        return dates(from: due, rule: rule, after: earliest, before: interval.end, calendar: calendar)
            .filter { $0 > due && $0 >= earliest }
    }

    /// Dates of the series from around `lower` up to `upper`. May start a little before `lower`.
    private static func dates(from first: Date, rule: Recurrence, after lower: Date, before upper: Date, calendar: Calendar) -> [Date] {
        let rule = rule.anchored(to: first, calendar: calendar)
        var date = skipAhead(from: first, rule: rule, to: lower, calendar: calendar)
        var result: [Date] = []
        // The skip lands before `lower`, where a date is only a stepping stone.
        if date == first { result.append(first) }
        for _ in 0..<2000 {
            guard date < upper, let next = rule.nextOccurrence(after: date, calendar: calendar), next > date, next < upper else { break }
            result.append(next)
            date = next
        }
        return result.filter { $0 < upper }
    }

    /// Jumps whole periods, so a daily event started years ago doesn't walk through every day since.
    private static func skipAhead(from first: Date, rule: Recurrence, to lower: Date, calendar: Calendar) -> Date {
        let period: Int
        switch rule.frequency {
        case .daily: period = max(1, rule.interval)
        case .weekly: period = 7 * max(1, rule.interval)
        case .monthly, .yearly: return first
        }
        let days = calendar.dateComponents([.day], from: first, to: lower).day ?? 0
        let periods = days / period - 1
        guard periods > 0 else { return first }
        return calendar.date(byAdding: .day, value: periods * period, to: first) ?? first
    }

    private static func span(at slot: Date, of event: some AllDayAttributes, first: Date, end: Date, calendar: Calendar) -> OccurrenceSpan {
        let moved = EventTiming.moving(start: first, end: end, to: slot, allDay: event.isAllDay, calendar: calendar)
        return OccurrenceSpan(slot: slot, start: moved.start, end: moved.end)
    }
}

/// Whether an event covers whole days.
public protocol AllDayAttributes {
    var isAllDay: Bool { get }
}

public extension Recurrence {
    /// The rule after its series moved from `old` to `new`: weekdays turn with it, the day of the
    /// month follows, and deleted occurrences stay deleted.
    func moved(from old: Date, to new: Date, calendar: Calendar = .current) -> Recurrence {
        var copy = self
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: old), to: calendar.startOfDay(for: new)).day ?? 0
        if days != 0 {
            copy.weekdays = Set(weekdays.map { (($0 - 1 + days) % 7 + 7) % 7 + 1 })
            if anchorDay != nil, workday == nil { copy.anchorDay = calendar.component(.day, from: new) }
        }
        let time = calendar.dateComponents([.hour, .minute, .second], from: new)
        copy.excluded = excluded?.map { date in
            let day = calendar.date(byAdding: .day, value: days, to: date) ?? date
            return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day) ?? day
        }
        return copy
    }
}
