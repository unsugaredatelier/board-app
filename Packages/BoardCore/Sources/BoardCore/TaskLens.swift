import Foundation

public enum TaskLens: String, CaseIterable, Sendable {
    case today, tomorrow, week, inbox, all, undated, overdue, completed

    public func includes(_ task: some ScheduleAttributes, category: BoardCategory?, now: Date,
                         calendar: Calendar = .current, archives: Bool = false) -> Bool {
        guard task.role == .task, archives || category != .archives else { return false }
        if self == .completed { return task.isCompleted }
        guard !task.isCompleted else { return false }
        switch self {
        case .inbox: return category == .chores
        case .undated: return task.dueDate == nil
        case .overdue: return TaskQuery.isOverdue(task, now: now, calendar: calendar)
        case .all: return true
        default:
            guard let date = task.dueDate else { return false }
            let start = calendar.startOfDay(for: now)
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: start)!
            switch self {
            case .today: return date < tomorrow
            case .tomorrow: return calendar.isDate(date, inSameDayAs: tomorrow)
            case .week: return date >= start && date < calendar.date(byAdding: .day, value: 7, to: start)!
            default: return false
            }
        }
    }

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
