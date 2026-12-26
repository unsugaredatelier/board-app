import SwiftUI
import BoardCore
import BoardData

/// "알림" rows in the task/event inspector: the alarms set on it, and a menu to add one.
/// An alarm either follows the item's date ("30분 전", "1일 전 오전 9:00") or rings at a date and
/// time of its own, which also works for a task without a due date.
struct ReminderEditor: View {
    @Bindable var board: Board
    /// Relative choices that fit the item. Empty when it has no date to count from.
    let presets: [Reminder]

    /// One alarm on screen. Its id outlives edits: rows keyed by the alarm itself would be
    /// replaced on every change and close the date picker under the finger.
    private struct Row: Identifiable {
        let id = UUID()
        var reminder: Reminder
    }

    @State private var rows: [Row] = []
    @Environment(\.metrics) private var metrics
    @Environment(\.scenePhase) private var scenePhase
    private var scheduler: ReminderScheduler { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xs) {
            HStack(alignment: .center) {
                InspectorLabel(title: "알림", symbol: "bell")
                Spacer(minLength: metrics.spacing.m)
                addMenu
            }
            .frame(minHeight: metrics.minHitTarget)
            ForEach(rows) { row($0) }
            if !rows.isEmpty, scheduler.authorization == .denied {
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
        .onChange(of: board.id, initial: true) { _, _ in load() }
        // Changed elsewhere: another device, or a date switched to a whole day. Edits made here
        // already match, so the rows stay as they are.
        .onChange(of: board.remindersData) { _, _ in
            if Set(board.reminders) != Set(rows.map(\.reminder)) { load() }
        }
    }

    private var addMenu: some View {
        let taken = Set(rows.map { ReminderFormat.offsetKey($0.reminder) })
        return Menu {
            Button("날짜·시간 직접 지정", systemImage: "calendar.badge.clock") {
                add(.at(Reminder.suggestedTime(anchor: board.role == .task ? board.dueDate : board.startDate)))
            }
            if !presets.isEmpty { Divider() }
            ForEach(presets, id: \.self) { preset in
                Button(ReminderFormat.label(preset)) { add(preset) }
                    .disabled(taken.contains(ReminderFormat.offsetKey(preset)))
            }
        } label: {
            Text(rows.isEmpty ? "없음" : "추가")
                .typed(.row)
                .foregroundStyle(Palette.ink2)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("알림 추가")
    }

    @ViewBuilder
    private func row(_ row: Row) -> some View {
        HStack(alignment: .center, spacing: metrics.spacing.s) {
            Color.clear.frame(width: metrics.checkbox, height: 1).accessibilityHidden(true)
            switch row.reminder {
            case .minutesBefore:
                Text(ReminderFormat.label(row.reminder))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: metrics.spacing.s)
            case .daysBefore(let days, let minuteOfDay):
                Text(ReminderFormat.dayLabel(days))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: metrics.spacing.s)
                picker("시각", .hourAndMinute, Binding(
                    get: { ReminderFormat.date(minuteOfDay: minuteOfDay) },
                    set: { replace(row, with: .daysBefore(days, minuteOfDay: ReminderFormat.minuteOfDay($0))) }
                ))
            case .at(let date):
                let selection = Binding(get: { date }, set: { replace(row, with: .at($0)) })
                VStack(alignment: .leading, spacing: metrics.spacing.xs) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: metrics.spacing.s) {
                            picker("알림 날짜", .date, selection)
                            picker("알림 시각", .hourAndMinute, selection)
                        }
                        VStack(alignment: .leading, spacing: metrics.spacing.xs) {
                            picker("알림 날짜", .date, selection)
                            picker("알림 시각", .hourAndMinute, selection)
                        }
                    }
                    if date <= .now {
                        Text("이미 지난 시각이에요")
                            .typed(.meta)
                            .foregroundStyle(Palette.accent)
                    }
                }
                Spacer(minLength: 0)
            }
            Button { remove(row) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Palette.ink3)
                    .frame(width: metrics.minHitTarget * 0.7, height: metrics.minHitTarget * 0.7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(ReminderFormat.label(row.reminder)) 알림 삭제")
        }
        .frame(minHeight: metrics.minHitTarget * 0.7)
    }

    private func picker(_ title: String, _ parts: DatePickerComponents, _ selection: Binding<Date>) -> some View {
        DatePicker(title, selection: selection, displayedComponents: parts)
            .datePickerStyle(.compact)
            .labelsHidden()
            .fixedSize()
    }

    private func load() { rows = board.reminders.map { Row(reminder: $0) } }

    private func add(_ reminder: Reminder) {
        guard !rows.contains(where: { $0.reminder == reminder }) else { return }
        withAnimation(Motion.quick) { rows.append(Row(reminder: reminder)) }
        store()
        Task { await scheduler.requestAuthorizationIfNeeded() }
    }

    private func remove(_ row: Row) {
        withAnimation(Motion.quick) { rows.removeAll { $0.id == row.id } }
        store()
    }

    private func replace(_ row: Row, with reminder: Reminder) {
        guard let index = rows.firstIndex(where: { $0.id == row.id }), rows[index].reminder != reminder else { return }
        rows[index].reminder = reminder
        store()
    }

    private func store() {
        board.reminders = rows.map(\.reminder)
        board.updatedAt = .now
    }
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
        case .at(let date):
            return date.formatted(date: .abbreviated, time: .shortened)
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
        case .at(let date): "at\(date.timeIntervalSince1970)"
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
    /// A task without a due date just says "태스크".
    static func notificationBody(for reminder: PlannedReminder) -> String {
        guard let anchor = reminder.anchor else { return reminder.role == .task ? "태스크" : "일정" }
        let day = ScheduleFormat.relativeDay(anchor, now: reminder.fireDate)
        let time = anchor.formatted(date: .omitted, time: .shortened)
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
