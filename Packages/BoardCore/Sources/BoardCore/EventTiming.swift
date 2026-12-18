import Foundation

/// All-day ranges store an exclusive end. Date pickers show the last included day.
public enum EventTiming {
    public static func suggestedStart(on day: Date? = nil, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let target = day ?? now
        let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: target) ?? target
        guard calendar.isDate(target, inSameDayAs: now), now >= morning,
              let next = calendar.nextDate(after: now, matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime)
        else { return morning }
        if calendar.isDate(next, inSameDayAs: now), calendar.component(.hour, from: next) <= 21 { return next }
        // An explicit calendar selection must never silently jump to tomorrow.
        if day != nil { return now }
        return calendar.date(byAdding: .day, value: 1, to: morning) ?? next
    }

    public static func lastDay(start: Date, end: Date?, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: max(start, (end ?? start).addingTimeInterval(-1)))
    }

    public static func allDay(from start: Date, through last: Date, calendar: Calendar = .current) -> DateInterval {
        let first = calendar.startOfDay(for: start)
        let final = calendar.startOfDay(for: max(start, last))
        return DateInterval(start: first, end: calendar.dateInterval(of: .day, for: final)?.end ?? final)
    }

    public static func moving(start: Date, end: Date?, to date: Date, allDay: Bool,
                              calendar: Calendar = .current) -> DateInterval {
        if !allDay { return DateInterval(start: date, duration: max(0, (end ?? start).timeIntervalSince(start))) }
        let last = lastDay(start: start, end: end, calendar: calendar)
        let count = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: last).day ?? 0
        return self.allDay(from: date, through: calendar.date(byAdding: .day, value: count, to: date) ?? date, calendar: calendar)
    }
}
