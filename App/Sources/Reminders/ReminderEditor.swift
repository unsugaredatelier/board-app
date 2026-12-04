import SwiftUI
import BoardCore
import BoardData

/// "알림" rows in the task/event inspector: the alarms set on it, and a menu to add one.
/// Whole-day items ring at a time of day (default 09:00) that each row can change.
struct ReminderEditor: View {
    @Bindable var board: Board
    /// Whether the item is a whole day (task without a time, or an all-day event).
    let allDay: Bool

    @Environment(\.metrics) private var metrics
    @Environment(\.scenePhase) private var scenePhase
    private var scheduler: ReminderScheduler { .shared }

    var body: some View {
        let reminders = board.reminders
        VStack(alignment: .leading, spacing: metrics.spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text("알림")
                Spacer(minLength: metrics.spacing.m)
                addMenu(existing: reminders)
            }
            ForEach(reminders, id: \.self) { reminder in
                row(reminder)
            }
            if !reminders.isEmpty, scheduler.authorization == .denied {
                HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
                    Text("이 기기에서 알림이 꺼져 있어요")
                        .typed(.meta)
                        .foregroundStyle(Palette.accent)
                    Button("설정 열기") { scheduler.openSystemSettings() }
                        .buttonStyle(.text(Palette.ink))
                }
            }
        }
        .task { await scheduler.refreshAuthorization() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await scheduler.refreshAuthorization() } }
        }
    }

    private func addMenu(existing: [Reminder]) -> some View {
        let presets = (allDay ? Reminder.allDayPresets : Reminder.timedPresets)
        let taken = Set(existing.map { ReminderFormat.offsetKey($0) })
        return Menu {
            ForEach(presets, id: \.self) { preset in
                Button(ReminderFormat.label(preset)) { add(preset) }
                    .disabled(taken.contains(ReminderFormat.offsetKey(preset)))
            }
        } label: {
            Text(existing.isEmpty ? "없음" : "추가")
                .typed(.row)
                .foregroundStyle(Palette.ink2)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("알림 추가")
    }

    @ViewBuilder
    private func row(_ reminder: Reminder) -> some View {
        HStack(alignment: .center, spacing: metrics.spacing.s) {
            Image(systemName: "bell")
                .font(.system(size: 11))
                .foregroundStyle(Palette.ink3)
                .accessibilityHidden(true)
            if case .daysBefore(let days, let minuteOfDay) = reminder {
                Text(ReminderFormat.dayLabel(days))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: metrics.spacing.s)
                DatePicker("시각", selection: Binding(
                    get: { ReminderFormat.date(minuteOfDay: minuteOfDay) },
                    set: { replace(reminder, with: .daysBefore(days, minuteOfDay: ReminderFormat.minuteOfDay($0))) }
                ), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .fixedSize()
            } else {
                Text(ReminderFormat.label(reminder))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: metrics.spacing.s)
            }
            Button { remove(reminder) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Palette.ink3)
                    .frame(width: metrics.minHitTarget * 0.7, height: metrics.minHitTarget * 0.7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(ReminderFormat.label(reminder)) 알림 삭제")
        }
        .frame(minHeight: metrics.minHitTarget * 0.7)
    }

    private func add(_ reminder: Reminder) {
        withAnimation(Motion.quick) { board.reminders = board.reminders + [reminder] }
        touch()
        Task { await scheduler.requestAuthorizationIfNeeded() }
    }

    private func remove(_ reminder: Reminder) {
        withAnimation(Motion.quick) { board.reminders = board.reminders.filter { $0 != reminder } }
        touch()
    }

    private func replace(_ old: Reminder, with new: Reminder) {
        board.reminders = board.reminders.filter { $0 != old } + [new]
        touch()
    }

    private func touch() { board.updatedAt = .now }
}

enum ReminderFormat {
    /// "정시", "10분 전", "1시간 30분 전", "1일 전", "1주 전", or for whole days "당일 오전 9:00".
    static func label(_ reminder: Reminder) -> String {
        switch reminder {
        case .minutesBefore(let m):
            if m <= 0 { return "정시" }
            if m % 10080 == 0 { return "\(m / 10080)주 전" }
            if m % 1440 == 0 { return "\(m / 1440)일 전" }
            if m < 60 { return "\(m)분 전" }
            return m % 60 == 0 ? "\(m / 60)시간 전" : "\(m / 60)시간 \(m % 60)분 전"
        case .daysBefore(let days, let minuteOfDay):
            return dayLabel(days) + " " + date(minuteOfDay: minuteOfDay).formatted(date: .omitted, time: .shortened)
        }
    }

    static func dayLabel(_ days: Int) -> String {
        switch days {
        case 0: "당일"
        case let d where d % 7 == 0: "\(d / 7)주 전"
        default: "\(days)일 전"
        }
    }

    /// Presets that differ only in time of day count as the same choice in the add menu.
    static func offsetKey(_ reminder: Reminder) -> String {
        switch reminder {
        case .minutesBefore(let m): "m\(m)"
        case .daysBefore(let d, _): "d\(d)"
        }
    }

    static func date(minuteOfDay: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .minute, value: minuteOfDay, to: calendar.startOfDay(for: .now)) ?? .now
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 9) * 60 + (parts.minute ?? 0)
    }

    /// Text under the title in the notification, read when it rings:
    /// "마감 · 오늘 오후 3:00", "마감 · 내일", "오늘 오후 3:00–오후 4:00", "내일 · 종일".
    static func notificationBody(for reminder: PlannedReminder) -> String {
        let day = ScheduleFormat.relativeDay(reminder.anchor, now: reminder.fireDate)
        let time = reminder.anchor.formatted(date: .omitted, time: .shortened)
        switch reminder.role {
        case .task:
            return reminder.allDay ? "마감 · \(day)" : "마감 · \(day) \(time)"
        case .event, .board:
            if reminder.allDay { return "\(day) · 종일" }
            let end = reminder.end.map { "–" + $0.formatted(date: .omitted, time: .shortened) } ?? ""
            return "\(day) \(time)\(end)"
        }
    }
}
