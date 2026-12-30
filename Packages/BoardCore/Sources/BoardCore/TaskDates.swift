import Foundation

/// Moving a task to another day keeps its time of day.
public enum TaskDates {
    public static func moving(_ item: some ScheduleAttributes, to day: Date, calendar: Calendar = .current) -> Date {
        guard item.hasDueTime, let due = item.dueDate else { return calendar.startOfDay(for: day) }
        return calendar.date(bySettingHour: calendar.component(.hour, from: due),
                             minute: calendar.component(.minute, from: due), second: 0, of: day)
            ?? calendar.startOfDay(for: day)
    }
}

public enum ZoomStops {
    public static let values = [20, 25, 33, 40, 50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300, 350, 400]
    public static func next(_ scale: Double, increasing: Bool) -> Double {
        let current = (scale * 100).rounded()
        let pct = increasing ? values.first { Double($0) > current } ?? 400 : values.last { Double($0) < current } ?? 20
        return Double(pct) / 100
    }
}
