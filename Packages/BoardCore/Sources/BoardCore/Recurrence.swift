import Foundation

/// Repeat rule for a task or event. All occurrences share one board. Completing a task's occurrence
/// moves its due date forward; an event keeps its first date and the rest are worked out (`Occurrences`).
public struct Recurrence: Codable, Hashable, Sendable {
    public enum Frequency: String, Codable, Sendable, CaseIterable {
        case daily, weekly, monthly, yearly
    }

    /// Monthly only: which working day (not a weekend, not a Korean public holiday) it falls on.
    public enum WorkdayRule: String, Codable, Sendable, CaseIterable {
        /// The first working day on or after `anchorDay`. Can run into the next month.
        case onOrAfterDay
        /// The last working day on or before `anchorDay`. Can run back into the month before.
        case onOrBeforeDay
        case firstOfMonth
        case lastOfMonth

        /// Whether it counts from `anchorDay`.
        public var usesDay: Bool { self == .onOrAfterDay || self == .onOrBeforeDay }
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
    /// Builds before this field read the rule as plain monthly.
    public var workday: WorkdayRule?
    /// Events only: starts of occurrences that were deleted or taken out of the series.
    public var excluded: [Date]?

    public init(frequency: Frequency, interval: Int = 1, weekdays: Set<Int> = [], endDate: Date? = nil, anchorDay: Int? = nil, workday: WorkdayRule? = nil) {
        self.frequency = frequency
        self.interval = interval
        self.weekdays = weekdays
        self.endDate = endDate
        self.anchorDay = anchorDay
        self.workday = workday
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
        case .monthly where workday != nil:
            next = nextWorkday(after: date, step: step, calendar: calendar)
        case .monthly:
            next = calendar.date(byAdding: .month, value: step, to: date).map { reanchored($0, calendar: calendar) }
        case .yearly:
            next = calendar.date(byAdding: .year, value: step, to: date).map { reanchored($0, calendar: calendar) }
        }
        guard let next else { return nil }
        if let endDate, next > endDate { return nil }
        return next
    }

    /// The first date the rule falls on, on or after the day of `date`. `date` itself unless there
    /// is a working-day rule: only those choose dates of their own.
    public func firstOccurrence(onOrAfter date: Date, calendar: Calendar = .current) -> Date {
        guard frequency == .monthly, workday != nil else { return date }
        let day = calendar.startOfDay(for: date)
        return (-1...2).compactMap { occurrence(monthOffset: $0, from: date, calendar: calendar) }.first { $0 >= day } ?? date
    }

    /// Where a new series starts when `date` was chosen: the first of its weekdays or working days from there on.
    public func firstDate(from date: Date, calendar: Calendar = .current) -> Date {
        var date = date
        if frequency == .weekly, !weekdays.isEmpty {
            date = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: date) }
                .first { weekdays.contains(calendar.component(.weekday, from: $0)) } ?? date
        }
        return firstOccurrence(onOrAfter: date, calendar: calendar)
    }

    /// The rule as short text, such as "weekly:MO,WE/2". `CaptureReply.recurrence` reads it back.
    public var code: String {
        var text = frequency.rawValue
        if frequency == .weekly, !weekdays.isEmpty {
            let codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
            text += ":" + weekdays.sorted().filter { (1...7).contains($0) }.map { codes[$0 - 1] }.joined(separator: ",")
        } else if frequency == .monthly, let workday {
            let suffix = switch workday {
            case .firstOfMonth: ":first_workday"
            case .lastOfMonth: ":last_workday"
            case .onOrBeforeDay: ":workday_on_or_before"
            case .onOrAfterDay: ":workday_on_or_after"
            }
            text += suffix
        }
        return interval > 1 ? text + "/\(interval)" : text
    }

    private func nextWorkday(after date: Date, step: Int, calendar: Calendar) -> Date? {
        // An occurrence can sit in a neighbouring month: count from the month it belongs to.
        for offset in -1...1 {
            if let own = occurrence(monthOffset: offset, from: date, calendar: calendar), calendar.isDate(own, inSameDayAs: date) {
                return occurrence(monthOffset: offset + step, from: date, calendar: calendar)
            }
        }
        // The date was moved by hand: fall back in with the rule.
        return calendar.date(byAdding: .day, value: 1, to: date).map { firstOccurrence(onOrAfter: $0, calendar: calendar) }
    }

    /// The working day that belongs to the month `monthOffset` away from `date`, at its time of day.
    private func occurrence(monthOffset: Int, from date: Date, calendar: Calendar) -> Date? {
        guard let workday,
              let thisMonth = calendar.dateInterval(of: .month, for: date)?.start,
              let month = calendar.date(byAdding: .month, value: monthOffset, to: thisMonth),
              let length = calendar.range(of: .day, in: .month, for: month)?.count else { return nil }
        let start: Int
        switch workday {
        case .firstOfMonth: start = 1
        case .lastOfMonth: start = length
        case .onOrAfterDay, .onOrBeforeDay: start = min(max(1, anchorDay ?? calendar.component(.day, from: date)), length)
        }
        let direction = workday == .onOrAfterDay || workday == .firstOfMonth ? 1 : -1
        for step in 0..<31 {
            guard let day = calendar.date(byAdding: .day, value: start - 1 + step * direction, to: month) else { return nil }
            guard KoreanHolidays.isWorkday(day, calendar: calendar) else { continue }
            let time = calendar.dateComponents([.hour, .minute, .second], from: date)
            return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day)
        }
        return nil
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
