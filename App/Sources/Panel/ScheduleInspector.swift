import SwiftUI
import BoardCore
import BoardData

/// Preview and edit of a task or event (single tap on its card or row).
struct ScheduleInspector: View {
    @Bindable var board: Board
    let actions: BoardActions

    @Environment(\.metrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.l) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
                if board.role == .task {
                    Button { actions.toggleTask(board) } label: {
                        Checkbox(done: board.isCompleted, overdue: TaskQuery.isOverdue(board))
                            .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                    .accessibilityLabel(board.isCompleted ? "완료 취소" : "완료")
                }
                TextField(board.role == .task ? "태스크" : "일정", text: $board.title, axis: .vertical)
                    .typed(.title)
                    .foregroundStyle(Palette.ink)
                    .textFieldStyle(.plain)
            }

            ScheduleFields(board: board)

            Button { actions.select(board.id) } label: {
                Label(board.hasNotes ? "보드 열기 · 메모 있음" : "보드 열기", systemImage: "arrow.up.forward.square")
            }
            .buttonStyle(PanelChipStyle())
        }
        .onChange(of: board.title) { board.updatedAt = .now }
    }
}

/// The dates, repeat and alarms of a task or event in one card. The same card is used while adding
/// (on a board not stored yet) and while editing.
struct ScheduleFields: View {
    @Bindable var board: Board
    @Environment(\.metrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.s) {
            if board.role == .task { taskFields } else { eventFields }
        }
        .typed(.row)
        .tint(Palette.accent)
        .padding(metrics.spacing.m)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous))
    }

    // MARK: Task

    @ViewBuilder
    private var taskFields: some View {
        InspectorToggle("마감일", symbol: "calendar", isOn: Binding(
            get: { board.dueDate != nil },
            set: { on in
                board.dueDate = on ? Calendar.current.startOfDay(for: .now) : nil
                if !on { board.hasDueTime = false; board.recurrence = nil; board.reminders = board.reminders.filter(\.isAbsolute) }
                touch()
            }
        ))
        if board.dueDate != nil {
            InspectorDate("날짜", selection: dueBinding, parts: board.hasDueTime ? [.date, .hourAndMinute] : [.date])
            InspectorToggle("시간 지정", symbol: "clock", isOn: Binding(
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
            RecurrencePicker(recurrence: Binding(get: { board.recurrence }, set: setRecurrence), due: board.dueDate ?? .now)
        }
        ReminderEditor(board: board, presets: board.dueDate == nil ? [] : board.hasDueTime ? Reminder.timedPresets : Reminder.allDayPresets)
    }

    /// A working-day rule decides the date, so choosing one moves the due date onto it.
    private func setRecurrence(_ rule: Recurrence?) {
        let old = board.recurrence
        board.recurrence = rule
        if let rule, rule.workday != nil, let due = board.dueDate, rule.workday != old?.workday || rule.anchorDay != old?.anchorDay {
            var from = due
            // Another base day of the same rule: look through the whole month again, not only later days.
            if rule.workday == old?.workday, let month = Calendar.current.dateInterval(of: .month, for: due)?.start {
                let time = due.timeIntervalSince(Calendar.current.startOfDay(for: due))
                from = max(month, Calendar.current.startOfDay(for: .now)).addingTimeInterval(time)
            }
            board.dueDate = rule.firstOccurrence(onOrAfter: from)
        }
        touch()
    }

    private var dueBinding: Binding<Date> {
        Binding(get: { board.dueDate ?? .now }, set: { board.dueDate = board.hasDueTime ? $0 : Calendar.current.startOfDay(for: $0); touch() })
    }

    // MARK: Event

    @ViewBuilder
    private var eventFields: some View {
        InspectorToggle("종일", symbol: "sun.max", isOn: Binding(get: { board.isAllDay }, set: { allDay in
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
        InspectorDate("시작", symbol: "calendar", selection: Binding(
            get: { board.startDate ?? .now },
            set: { apply(EventTiming.moving(start: board.startDate ?? $0, end: board.endDate,
                                           to: $0, allDay: board.isAllDay)) }
        ), parts: parts)
        if board.isAllDay {
            let start = Calendar.current.startOfDay(for: board.startDate ?? .now)
            InspectorDate("마지막 날", selection: Binding(
                get: { EventTiming.lastDay(start: start, end: board.endDate) },
                set: { apply(EventTiming.allDay(from: start, through: $0)) }
            ), from: start, parts: .date)
        } else {
            InspectorDate("종료", selection: Binding(
                get: { board.endDate ?? board.startDate ?? .now },
                set: { board.endDate = max($0, board.startDate ?? $0); touch() }
            ), from: board.startDate ?? .distantPast, parts: parts)
        }
        RecurrencePicker(recurrence: Binding(get: { board.recurrence }, set: setEventRecurrence), due: board.startDate ?? .now)
        ReminderEditor(board: board, presets: board.startDate == nil ? [] : board.isAllDay ? Reminder.allDayPresets : Reminder.timedPresets)
    }

    /// A working-day rule decides the dates, so choosing one moves the event onto the first of them.
    private func setEventRecurrence(_ rule: Recurrence?) {
        let old = board.recurrence
        board.recurrence = rule
        if let rule, let start = board.startDate, rule.workday != nil, rule.workday != old?.workday || rule.anchorDay != old?.anchorDay {
            let span = EventTiming.moving(start: start, end: board.endDate, to: rule.firstOccurrence(onOrAfter: start), allDay: board.isAllDay)
            board.startDate = span.start
            board.endDate = span.end
        }
        touch()
    }

    private func apply(_ span: DateInterval) {
        // The rule follows its first date, and occurrences taken out stay out at the new time.
        if let rule = board.recurrence, let old = board.startDate, old != span.start {
            board.recurrence = rule.moved(from: old, to: span.start)
        }
        board.startDate = span.start
        board.endDate = span.end
        touch()
    }

    private func touch() { board.updatedAt = .now }
}

/// Icon column + label shared by every inspector field, so labels line up.
struct InspectorLabel: View {
    let title: String
    var symbol: String? = nil
    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(spacing: metrics.spacing.s) {
            Group {
                if let symbol { Image(systemName: symbol).foregroundStyle(Palette.ink2) } else { Color.clear.frame(height: 1) }
            }
            .imageScale(.small)
            .frame(width: metrics.checkbox)
            .accessibilityHidden(true)
            Text(title).foregroundStyle(Palette.ink).lineLimit(2)
        }
    }
}

/// Label left, value right; the value goes on its own line when both don't fit (portrait iPad).
private struct InspectorRow<Value: View>: View {
    let title: String
    var symbol: String?
    @ViewBuilder let value: Value
    @Environment(\.metrics) private var metrics

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.spacing.s) {
                InspectorLabel(title: title, symbol: symbol).fixedSize()
                Spacer(minLength: metrics.spacing.s)
                value.fixedSize()
            }
            VStack(alignment: .trailing, spacing: metrics.spacing.xs) {
                HStack { InspectorLabel(title: title, symbol: symbol); Spacer(minLength: 0) }
                value
            }
        }
        .frame(minHeight: metrics.minHitTarget)
    }
}

private struct InspectorToggle: View {
    let title: String
    let symbol: String?
    @Binding var isOn: Bool
    @Environment(\.metrics) private var metrics

    init(_ title: String, symbol: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.symbol = symbol
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn.animation(Motion.quick)) {
            InspectorLabel(title: title, symbol: symbol).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        #if os(macOS)
        .controlSize(.mini)
        #endif
        .frame(minHeight: metrics.minHitTarget)
    }
}

/// Label left, date right; under the label when both don't fit, and with date and time on lines of
/// their own in the narrowest panel (portrait iPad).
private struct InspectorDate: View {
    let title: String
    var symbol: String?
    @Binding var selection: Date
    let from: Date
    let parts: DatePickerComponents
    @Environment(\.metrics) private var metrics

    init(_ title: String, symbol: String? = nil, selection: Binding<Date>, from: Date = .distantPast, parts: DatePickerComponents) {
        self.title = title
        self.symbol = symbol
        _selection = selection
        self.from = from
        self.parts = parts
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.spacing.s) {
                InspectorLabel(title: title, symbol: symbol).fixedSize()
                Spacer(minLength: metrics.spacing.s)
                picker(parts)
            }
            VStack(alignment: .trailing, spacing: metrics.spacing.xs) {
                HStack { InspectorLabel(title: title, symbol: symbol); Spacer(minLength: 0) }
                picker(parts)
            }
            VStack(alignment: .trailing, spacing: metrics.spacing.xs) {
                HStack { InspectorLabel(title: title, symbol: symbol); Spacer(minLength: 0) }
                picker(.date)
                if parts.contains(.hourAndMinute) { picker(.hourAndMinute) }
            }
        }
        .frame(minHeight: metrics.minHitTarget)
    }

    private func picker(_ parts: DatePickerComponents) -> some View {
        DatePicker(title, selection: $selection, in: from..., displayedComponents: parts)
            .datePickerStyle(.compact)
            .labelsHidden()
            .fixedSize()
    }
}

struct RecurrencePicker: View {
    @Binding var recurrence: Recurrence?
    /// Gives the base day of a new "특정일" rule.
    let due: Date
    @Environment(\.metrics) private var metrics

    private enum Choice: Hashable {
        case never
        case every(Recurrence.Frequency)
        case workday(Recurrence.WorkdayRule)

        var title: String {
            switch self {
            case .never: "안 함"
            case .every(.daily): "매일"
            case .every(.weekly): "매주"
            case .every(.monthly): "매월"
            case .every(.yearly): "매년"
            case .workday(.onOrAfterDay): "특정일 포함 첫 번째 평일"
            case .workday(.onOrBeforeDay): "특정일 포함 마지막 평일"
            case .workday(.firstOfMonth): "매월 첫 번째 평일"
            case .workday(.lastOfMonth): "매월 마지막 평일"
            }
        }
    }

    private var choice: Choice {
        guard let recurrence else { return .never }
        return recurrence.workday.map(Choice.workday) ?? .every(recurrence.frequency)
    }

    var body: some View {
        InspectorRow(title: "반복", symbol: "repeat") {
            Menu {
                Picker("반복", selection: Binding(get: { choice }, set: choose)) {
                    Text(Choice.never.title).tag(Choice.never)
                    ForEach(Recurrence.Frequency.allCases, id: \.self) { Text(Choice.every($0).title).tag(Choice.every($0)) }
                    Divider()
                    ForEach(Recurrence.WorkdayRule.allCases, id: \.self) { Text(Choice.workday($0).title).tag(Choice.workday($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                menuLabel(choice.title)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel("반복")
            .accessibilityValue(choice.title)
        }
        if let current = recurrence {
            if current.workday?.usesDay == true {
                InspectorRow(title: "특정일") {
                    Menu {
                        Picker("특정일", selection: Binding(get: { current.anchorDay ?? 1 }, set: { recurrence?.anchorDay = $0 })) {
                            ForEach(1...31, id: \.self) { Text("\($0)일").tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        menuLabel("매월 \(current.anchorDay ?? 1)일")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .accessibilityLabel("특정일")
                    .accessibilityValue("매월 \(current.anchorDay ?? 1)일")
                }
            }
            InspectorRow(title: intervalText(current)) {
                Stepper(intervalText(current), value: Binding(get: { current.interval }, set: { recurrence?.interval = max(1, $0) }), in: 1...30)
                    .labelsHidden()
            }
            if current.frequency == .weekly { weekdays(current) }
            InspectorToggle("끝나는 날", isOn: Binding(get: { current.endDate != nil }, set: { on in
                recurrence?.endDate = on ? Self.endOfDay(Calendar.current.date(byAdding: .month, value: 1, to: max(due, .now)) ?? due) : nil
            }))
            if let end = current.endDate {
                InspectorDate("마지막 반복", selection: Binding(get: { end }, set: { recurrence?.endDate = Self.endOfDay($0) }),
                              from: Calendar.current.startOfDay(for: due), parts: .date)
            }
            if current.workday != nil {
                InspectorLabel(title: "주말과 공휴일은 빼고 정해요")
                    .typed(.meta)
                    .opacity(0.7)
            }
        }
    }

    /// "월 화 수 …": the days of a weekly rule. The item's own weekday is always one of them.
    private func weekdays(_ rule: Recurrence) -> some View {
        let calendar = Calendar.current
        let own = calendar.component(.weekday, from: due)
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: metrics.spacing.xs) {
            ForEach(order, id: \.self) { day in
                let on = day == own || rule.weekdays.contains(day)
                Button {
                    var next = rule.weekdays.union([own])
                    if on { next.remove(day) } else { next.insert(day) }
                    // Empty means "the item's own weekday", which then follows it to another date.
                    recurrence?.weekdays = next == [own] ? [] : next
                } label: {
                    Text(calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                        .typed(.meta)
                        .foregroundStyle(on ? Palette.paper : Palette.ink2)
                        .frame(maxWidth: .infinity, minHeight: DeviceClass.current == .mac ? 24 : 34)
                        .background(on ? Palette.ink : Palette.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(day == own)
                .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(minHeight: metrics.minHitTarget)
    }

    /// The chosen day still counts.
    private static func endOfDay(_ date: Date) -> Date {
        (Calendar.current.dateInterval(of: .day, for: date)?.end ?? date).addingTimeInterval(-1)
    }

    /// Long names wrap instead of pushing the panel wider.
    private func menuLabel(_ text: String) -> some View {
        HStack(spacing: metrics.spacing.xs) {
            Text(text).multilineTextAlignment(.trailing).lineLimit(2)
            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
        }
        .foregroundStyle(Palette.ink2)
        .contentShape(Rectangle())
    }

    private func choose(_ new: Choice) {
        guard new != choice else { return }
        let interval = recurrence?.interval ?? 1
        let end = recurrence?.endDate
        switch new {
        case .never:
            recurrence = nil
        case .every(let frequency):
            recurrence = Recurrence(frequency: frequency, interval: interval, endDate: end)
        case .workday(let rule):
            let day = recurrence?.anchorDay ?? Calendar.current.component(.day, from: due)
            recurrence = Recurrence(frequency: .monthly, interval: recurrence?.frequency == .monthly ? interval : 1,
                                    endDate: end, anchorDay: rule.usesDay ? day : nil, workday: rule)
        }
    }

    private func intervalText(_ rule: Recurrence) -> String {
        let unit = switch rule.frequency {
        case .daily: "일"
        case .weekly: "주"
        case .monthly: "개월"
        case .yearly: "년"
        }
        return "\(rule.interval)\(unit)마다"
    }
}
