import SwiftUI
import BoardCore
import BoardData

/// Preview and edit of a task or event (single tap on its card or row).
struct ScheduleInspector: View {
    @Bindable var board: Board
    let actions: BoardActions

    @Environment(\.metrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
                if board.role == .task {
                    Button { actions.toggleTask(board) } label: {
                        Checkbox(done: board.isCompleted, overdue: TaskQuery.isOverdue(board))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(board.isCompleted ? "완료 취소" : "완료")
                } else {
                    Text("일정").typed(.label).foregroundStyle(Palette.ink3)
                }
                TextField(board.role == .task ? "태스크" : "일정", text: $board.title, axis: .vertical)
                    .typed(.title)
                    .foregroundStyle(Palette.ink)
                    .textFieldStyle(.plain)
            }

            VStack(alignment: .leading, spacing: metrics.spacing.s) {
                if board.role == .task { taskFields } else { eventFields }
            }
            .typed(.row)
            .tint(Palette.accent)

            HStack(spacing: metrics.spacing.l) {
                Button("보드 열기") { actions.select(board.id) }
                    .buttonStyle(.text(Palette.accent))
                if board.hasNotes {
                    Label("메모 있음", systemImage: "text.alignleft")
                        .typed(.meta).foregroundStyle(Palette.ink3)
                }
            }
            Rectangle().fill(Palette.hairlineStrong).frame(height: 1)
        }
        .onChange(of: board.title) { board.updatedAt = .now }
    }

    // MARK: Task

    @ViewBuilder
    private var taskFields: some View {
        Toggle("마감일", isOn: Binding(
            get: { board.dueDate != nil },
            set: { on in
                board.dueDate = on ? Calendar.current.startOfDay(for: .now) : nil
                if !on { board.hasDueTime = false; board.recurrence = nil; board.reminders = [] }
                touch()
            }
        ))
        if board.dueDate != nil {
            DatePicker("날짜", selection: dueBinding, displayedComponents: board.hasDueTime ? [.date, .hourAndMinute] : [.date])
            Toggle("시간 지정", isOn: Binding(
                get: { board.hasDueTime },
                set: { on in
                    board.hasDueTime = on
                    board.reminders = board.reminders.map { $0.converted(toAllDay: !on) }
                    if let due = board.dueDate {
                        board.dueDate = on
                            ? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: due)
                            : Calendar.current.startOfDay(for: due)
                    }
                    touch()
                }
            ))
            RecurrencePicker(recurrence: Binding(get: { board.recurrence }, set: { board.recurrence = $0; touch() }))
            ReminderEditor(board: board, allDay: !board.hasDueTime)
        }
    }

    private var dueBinding: Binding<Date> {
        Binding(get: { board.dueDate ?? .now }, set: { board.dueDate = board.hasDueTime ? $0 : Calendar.current.startOfDay(for: $0); touch() })
    }

    // MARK: Event

    @ViewBuilder
    private var eventFields: some View {
        Toggle("종일", isOn: Binding(get: { board.isAllDay }, set: { allDay in
            let start = board.startDate ?? .now
            let last = EventTiming.lastDay(start: start, end: board.endDate)
            if allDay {
                apply(EventTiming.allDay(from: start, through: last))
            } else {
                let calendar = Calendar.current
                let first = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: start) ?? start
                let end = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: last) ?? first.addingTimeInterval(3600)
                apply(DateInterval(start: first, end: max(first, end)))
            }
            board.isAllDay = allDay
            board.reminders = board.reminders.map { $0.converted(toAllDay: allDay) }
            touch()
        }))
        let parts: DatePickerComponents = board.isAllDay ? [.date] : [.date, .hourAndMinute]
        DatePicker("시작", selection: Binding(
            get: { board.startDate ?? .now },
            set: { apply(EventTiming.moving(start: board.startDate ?? $0, end: board.endDate,
                                           to: $0, allDay: board.isAllDay)) }
        ), displayedComponents: parts)
        if board.isAllDay {
            let start = Calendar.current.startOfDay(for: board.startDate ?? .now)
            DatePicker("마지막 날", selection: Binding(
                get: { EventTiming.lastDay(start: start, end: board.endDate) },
                set: { apply(EventTiming.allDay(from: start, through: $0)) }
            ), in: start..., displayedComponents: .date)
        } else {
            DatePicker("종료", selection: Binding(
                get: { board.endDate ?? board.startDate ?? .now },
                set: { board.endDate = max($0, board.startDate ?? $0); touch() }
            ), in: (board.startDate ?? .distantPast)..., displayedComponents: parts)
        }
        if board.startDate != nil {
            ReminderEditor(board: board, allDay: board.isAllDay)
        }
    }

    private func apply(_ span: DateInterval) {
        board.startDate = span.start
        board.endDate = span.end
        touch()
    }

    private func touch() { board.updatedAt = .now }
}

struct RecurrencePicker: View {
    @Binding var recurrence: Recurrence?

    var body: some View {
        Picker("반복", selection: Binding(
            get: { recurrence?.frequency },
            set: { frequency in
                recurrence = frequency.map { Recurrence(frequency: $0, interval: recurrence?.interval ?? 1) }
            }
        )) {
            Text("안 함").tag(Recurrence.Frequency?.none)
            ForEach(Recurrence.Frequency.allCases, id: \.self) { frequency in
                Text(name(frequency)).tag(Optional(frequency))
            }
        }
        if let current = recurrence {
            Stepper(value: Binding(get: { current.interval }, set: { recurrence?.interval = max(1, $0) }), in: 1...30) {
                Text(intervalText(current))
            }
        }
    }

    private func name(_ frequency: Recurrence.Frequency) -> String {
        switch frequency {
        case .daily: "매일"
        case .weekly: "매주"
        case .monthly: "매월"
        case .yearly: "매년"
        }
    }

    private func intervalText(_ rule: Recurrence) -> String {
        let unit = switch rule.frequency {
        case .daily: "일"
        case .weekly: "주"
        case .monthly: "개월"
        case .yearly: "년"
        }
        return rule.interval == 1 ? "\(name(rule.frequency))" : "\(rule.interval)\(unit)마다"
    }
}
