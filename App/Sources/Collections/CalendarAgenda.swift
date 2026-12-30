import SwiftUI
import BoardCore
import BoardData

/// One entry as a line: checkbox or mark, title, where it lives, time.
struct AgendaLine: View {
    let entry: CalendarEntry
    let day: Date
    var showPath = true
    let handlers: CalendarHandlers
    let drag: CalendarDrag
    var importEvent: ((ExternalCalendar.Event) -> Void)? = nil

    @Environment(\.metrics) private var metrics

    var body: some View {
        let selected = handlers.isSelected(entry)
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
            mark
            HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
                VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                    HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.xs) {
                        Text(entry.displayTitle)
                            .typed(.row)
                            .strikethrough(entry.done, color: Palette.ink4)
                            .foregroundStyle(entry.done || entry.projected || entry.outside != nil ? Palette.ink2 : Palette.ink)
                            .lineLimit(2)
                        if entry.repeats { symbol("repeat", "반복") }
                        if entry.board?.hasActiveReminders == true { symbol("bell", "알림") }
                        if entry.board?.hasNotes == true { symbol("text.alignleft", "메모 있음") }
                    }
                    if let event = entry.outside {
                        HStack(spacing: metrics.spacing.m) {
                            if !event.calendarTitle.isEmpty {
                                Text(event.calendarTitle).typed(.meta).foregroundStyle(Palette.ink2).lineLimit(1)
                            }
                            if let importEvent {
                                Button("가져오기") { importEvent(event) }
                                    .buttonStyle(.text(Palette.ink2))
                                    .help("이 앱의 일정 보드로 가져오기 (수집함에 저장)")
                            }
                        }
                    } else if showPath, let place = entry.board?.locationPath {
                        Text(place.replacingOccurrences(of: " › ", with: " / "))
                            .typed(.meta)
                            .foregroundStyle(Palette.ink2)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: metrics.spacing.s)
                time
            }
            .frame(minHeight: metrics.minHitTarget)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { handlers.open(entry) }
            .simultaneousGesture(TapGesture().onEnded { handlers.select(entry) })
            .accessibilityAction(named: "미리보기") { handlers.select(entry) }
            .accessibilityAction(named: "보드 열기") { handlers.open(entry) }
        }
        .padding(.vertical, metrics.spacing.xs)
        .background(selected ? Palette.fill : Color.clear, in: RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous))
        .calendarFaded(entry)
        .calendarDraggable(entry, drag, menu: handlers.menu)
        .overlay(alignment: .bottom) { Hairline() }
    }

    @ViewBuilder
    private var mark: some View {
        if entry.isTask, let board = entry.board {
            Button { handlers.toggle(entry) } label: {
                Checkbox(done: board.isCompleted && !entry.projected, overdue: entry.overdue)
                    .opacity(entry.projected ? 0.4 : 1)
                    .frame(minWidth: metrics.minHitTarget, minHeight: metrics.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(entry.projected)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            .accessibilityLabel(board.isCompleted ? "완료 취소" : "완료")
        } else {
            Capsule()
                .fill(entry.outside == nil ? Palette.ink : Palette.ink4)
                .frame(width: 3, height: 18)
                .frame(width: metrics.minHitTarget)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                .accessibilityHidden(true)
        }
    }

    private var time: some View {
        let (first, second) = entry.times(on: day)
        return VStack(alignment: .trailing, spacing: metrics.spacing.xxs) {
            if let first { Text(first).foregroundStyle(entry.overdue ? Palette.accent : Palette.ink) }
            if let second { Text(second).foregroundStyle(Palette.ink2) }
        }
        .typed(.meta)
        .lineLimit(1)
        .fixedSize()
    }

    private func symbol(_ name: String, _ label: String) -> some View {
        Image(systemName: name).font(.system(size: 10)).foregroundStyle(Palette.ink2).accessibilityLabel(label)
    }
}

/// The list view: each day with something on it, date on the left.
struct CalendarList: View {
    let days: [Date]
    let entries: [CalendarEntry]
    let holidays: (Date) -> String?
    let handlers: CalendarHandlers
    let drag: CalendarDrag
    let importEvent: (ExternalCalendar.Event) -> Void
    let more: () -> Void

    @Environment(\.metrics) private var metrics
    private let calendar = Calendar.current

    var body: some View {
        // Days without anything are skipped, except today: it says "nothing planned".
        let shown = days.compactMap { day -> (day: Date, items: [CalendarEntry], holiday: String?)? in
            let items = entries.filter { $0.occurs(on: day) }
            let holiday = holidays(day)
            guard !items.isEmpty || holiday != nil || calendar.isDateInToday(day) else { return nil }
            return (day, items, holiday)
        }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(shown, id: \.day) { section in
                VStack(alignment: .leading, spacing: 0) {
                    if section.day == shown.first?.day || calendar.component(.day, from: section.day) == 1 || newMonth(section.day, shown.map(\.day)) {
                        Text(section.day, format: .dateTime.year().month(.wide))
                            .typed(.label)
                            .foregroundStyle(Palette.ink2)
                            .padding(.top, metrics.spacing.m)
                            .padding(.bottom, metrics.spacing.s)
                    }
                    Rectangle().fill(Palette.hairlineStrong).frame(height: 1)
                    HStack(alignment: .top, spacing: metrics.spacing.m) {
                        CalendarDayHead(day: section.day, holiday: nil, alignment: .center)
                            .frame(width: 44)
                            .padding(.top, metrics.spacing.s)
                        VStack(alignment: .leading, spacing: 0) {
                            if let holiday = section.holiday {
                                Text(holiday).typed(.meta).foregroundStyle(Palette.ink2)
                                    .padding(.vertical, metrics.spacing.s).padding(.leading, metrics.spacing.s)
                            }
                            if section.items.isEmpty, section.holiday == nil {
                                Text("예정 없음").typed(.meta).foregroundStyle(Palette.ink3)
                                    .frame(minHeight: metrics.listRowHeight).padding(.leading, metrics.spacing.s)
                            }
                            ForEach(section.items) { entry in
                                AgendaLine(entry: entry, day: section.day, handlers: handlers, drag: drag, importEvent: importEvent)
                            }
                        }
                    }
                    .padding(.bottom, metrics.spacing.s)
                }
            }
            Button("더 보기", action: more)
                .buttonStyle(.text(Palette.ink2))
                .frame(minHeight: metrics.minHitTarget)
                .padding(.top, metrics.spacing.s)
        }
        .frame(maxWidth: metrics.column, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, metrics.margin)
        .padding(.bottom, metrics.spacing.xl)
    }

    private func newMonth(_ day: Date, _ shown: [Date]) -> Bool {
        guard let index = shown.firstIndex(of: day), let before = shown[safe: index - 1] else { return false }
        return !calendar.isDate(day, equalTo: before, toGranularity: .month)
    }
}

/// Open tasks that still need a time: overdue ones, then ones without a date. Dragging one onto
/// the calendar plans it.
struct CalendarTray: View {
    let overdue: [Board]
    let undated: [Board]
    let handlers: CalendarHandlers
    let drag: CalendarDrag
    /// Above the list there is nowhere to drop a task, and the list itself should stay in view.
    var aboveList = false

    @AppStorage("calendar.trayOpen") private var isOpen = true
    @State private var showsAll = false
    @Environment(\.metrics) private var metrics

    private var few: Int { aboveList ? 3 : 6 }

    var body: some View {
        let all = overdue + undated
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(Palette.hairlineStrong).frame(height: 1)
                Button { withAnimation(Motion.quick) { isOpen.toggle() } } label: {
                    HStack(spacing: metrics.spacing.s) {
                        Text("계획할 태스크").typed(.label).tracking(0.3).foregroundStyle(Palette.ink2)
                        Text(verbatim: "\(all.count)").typed(.index).foregroundStyle(Palette.ink3)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(Palette.ink3)
                            .rotationEffect(.degrees(isOpen ? 0 : -90))
                    }
                    .frame(minHeight: metrics.minHitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("계획할 태스크 \(all.count)개")
                .accessibilityValue(isOpen ? "펼침" : "접힘")
                if isOpen {
                    Text(aboveList ? "눌러서 날짜를 정하세요" : "캘린더로 끌어다 놓으면 그 시간에 넣어요")
                        .typed(.caption).foregroundStyle(Palette.ink2).padding(.bottom, metrics.spacing.xs)
                    ForEach(showsAll ? all : Array(all.prefix(few))) { task in
                        row(task)
                    }
                    if all.count > few {
                        Button(showsAll ? "줄이기" : "\(all.count - few)개 더 보기") { showsAll.toggle() }
                            .buttonStyle(.text(Palette.ink2))
                            .frame(minHeight: metrics.minHitTarget)
                    }
                }
            }
            .accessibilityIdentifier("calendar.tray")
        }
    }

    private func row(_ task: Board) -> some View {
        let entry = CalendarEntry.task(task, due: task.dueDate ?? Calendar.current.startOfDay(for: .now), projected: false)
        return HStack(spacing: metrics.spacing.s) {
            CalendarCheck(entry: entry, size: metrics.checkbox * 0.8, toggle: handlers.toggle)
                .frame(width: metrics.checkbox)
            Text(task.displayTitle).typed(.row).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: metrics.spacing.s)
            if let label = TaskLine.dateLabel(for: task) {
                Text(label).typed(.meta).foregroundStyle(entry.overdue ? Palette.accent : Palette.ink2).fixedSize()
            }
        }
        .frame(minHeight: metrics.listRowHeight)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { handlers.open(entry) }
        .simultaneousGesture(TapGesture().onEnded { handlers.select(entry) })
        .calendarFaded(entry)
        .calendarDraggable(entry, drag, menu: handlers.menu)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.accessibilityText)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { handlers.select(entry) }
    }
}
