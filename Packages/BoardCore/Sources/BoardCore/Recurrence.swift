import Foundation

/// Repeat rule for a task. All occurrences share one board; completing an occurrence
/// moves the due date forward instead of creating a new board.
public struct Recurrence: Codable, Hashable, Sendable {
    public enum Frequency: String, Codable, Sendable, CaseIterable {
        case daily, weekly, monthly, yearly
    }

    public var frequency: Frequency
    /// Every N days/weeks/months/years. Values below 1 are treated as 1.
    public var interval: Int
    /// Weekly only. Calendar weekday numbers (1 = Sunday ... 7 = Saturday).
    /// Empty means "same weekday as the current occurrence".
    public var weekdays: Set<Int>
    /// No occurrence after this moment.
    public var endDate: Date?
    /// Monthly and yearly: the day of month the series is meant to fall on. Kept so a task due
    /// on the 31st comes back to the 31st after a shorter month instead of drifting to the 28th.
    public var anchorDay: Int?

    public init(frequency: Frequency, interval: Int = 1, weekdays: Set<Int> = [], endDate: Date? = nil, anchorDay: Int? = nil) {
        self.frequency = frequency
        self.interval = interval
        self.weekdays = weekdays
        self.endDate = endDate
        self.anchorDay = anchorDay
    }

    /// The rule with `anchorDay` filled from `date` when it matters and isn't set yet.
    public func anchored(to date: Date, calendar: Calendar = .current) -> Recurrence {
        guard anchorDay == nil, frequency == .monthly || frequency == .yearly else { return self }
        var copy = self
        copy.anchorDay = calendar.component(.day, from: date)
        return copy
    }

    /// The occurrence after `date`, keeping its time of day. `nil` once the rule has ended.
    public func nextOccurrence(after date: Date, calendar: Calendar = .current) -> Date? {
        let step = max(1, interval)
        let next: Date?
        switch frequency {
        case .daily:
            next = calendar.date(byAdding: .day, value: step, to: date)
        case .weekly where !weekdays.isEmpty:
            next = nextWeekday(after: date, step: step, calendar: calendar)
        case .weekly:
            next = calendar.date(byAdding: .weekOfYear, value: step, to: date)
        case .monthly:
            next = calendar.date(byAdding: .month, value: step, to: date).map { reanchored($0, calendar: calendar) }
        case .yearly:
            next = calendar.date(byAdding: .year, value: step, to: date).map { reanchored($0, calendar: calendar) }
        }
        guard let next else { return nil }
        if let endDate, next > endDate { return nil }
        return next
    }

    /// Moves `date` to `anchorDay`, or to the month's last day when the month is shorter.
    private func reanchored(_ date: Date, calendar: Calendar) -> Date {
        guard let anchorDay,
              let days = calendar.range(of: .day, in: .month, for: date)?.count else { return date }
        let day = min(anchorDay, days)
        let current = calendar.component(.day, from: date)
        return calendar.date(byAdding: .day, value: day - current, to: date) ?? date
    }

    private func nextWeekday(after date: Date, step: Int, calendar: Calendar) -> Date? {
        guard let anchorWeek = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return nil }
        // Look far enough ahead to cross one full skipped stretch of weeks.
        for offset in 1...(7 * (step + 1)) {
            guard let candidate = calendar.date(byAdding: .day, value: offset, to: date),
                  weekdays.contains(calendar.component(.weekday, from: candidate)),
                  let candidateWeek = calendar.dateInterval(of: .weekOfYear, for: candidate)?.start
            else { continue }
            let weeks = calendar.dateComponents([.weekOfYear], from: anchorWeek, to: candidateWeek).weekOfYear ?? 0
            if weeks % step == 0 { return candidate }
        }
        return nil
    }
}
