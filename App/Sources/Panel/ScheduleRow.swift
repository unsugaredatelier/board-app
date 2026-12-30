import SwiftUI
import BoardCore
import BoardData

/// Rounded highlight behind a panel row: quiet on hover, nothing otherwise.
private struct PanelRowBackground: ViewModifier {
    @Environment(\.metrics) private var metrics
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(hovering ? Palette.fill : .clear, in: RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous))
            .onHover { hovering = $0 }
            .animation(Motion.fade, value: hovering)
    }
}

private extension Board {
    /// Something on its canvas besides subtasks: those are listed right below it.
    var hasWriting: Bool { !(items ?? []).isEmpty || drawingData != nil }
}

extension View {
    func panelRowHighlight() -> some View { modifier(PanelRowBackground()) }
}

/// A task in the board panel: checkbox, title over the full width, and one quiet line beneath
/// for the date and marks. `bucket` is the section it sits in, so the date doesn't repeat the header.
struct PanelTaskRow: View {
    let task: Board
    var depth: Int = 0
    var bucket: DueBucket? = nil
    let toggle: (Board) -> Void
    let preview: () -> Void
    let open: () -> Void

    @Environment(\.metrics) private var metrics

    /// Lines the checkbox circle (not its larger hit area) up with the section titles.
    private var leading: CGFloat {
        max(0, metrics.spacing.l - metrics.spacing.s - (metrics.minHitTarget - metrics.checkbox) / 2)
    }

    private var dateText: String? {
        guard let due = task.dueDate else { return nil }
        // A subtask can be due on another day than the section it is listed in.
        switch DueBucket.of(task) == bucket ? bucket : nil {
        case .today, .tomorrow: return task.hasDueTime ? due.formatted(date: .omitted, time: .shortened) : nil
        case .overdue: return TaskLine.dateLabel(for: task)
        default: return ScheduleFormat.detail(for: task)
        }
    }

    var body: some View {
        let overdue = TaskQuery.isOverdue(task)
        let date = dateText
        let marks = task.recurrence != nil || task.hasActiveReminders || task.hasWriting
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.xs) {
            Button { toggle(task) } label: {
                Checkbox(done: task.isCompleted, overdue: overdue)
                    .frame(width: metrics.minHitTarget, height: metrics.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            .accessibilityLabel(task.isCompleted ? "완료 취소" : "완료")

            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                Text(task.displayTitle)
                    .typed(.row)
                    .strikethrough(task.isCompleted, color: Palette.ink3)
                    .foregroundStyle(task.isCompleted || task.title.isEmpty ? Palette.ink3 : Palette.ink)
                    .lineLimit(3)
                if date != nil || marks {
                    HStack(spacing: metrics.spacing.s) {
                        if let date {
                            Text(date).typed(.meta).foregroundStyle(overdue ? Palette.accent : Palette.ink2)
                        }
                        if task.recurrence != nil { mark("repeat", "반복") }
                        if task.hasActiveReminders { mark("bell", "알림") }
                        if task.hasWriting { mark("text.alignleft", "메모 있음") }
                    }
                }
            }
            .padding(.vertical, metrics.rowVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: open)
            .simultaneousGesture(TapGesture().onEnded { preview() })
            .accessibilityAction(named: "자세히", preview)
            .accessibilityAction(named: "보드 열기", open)
        }
        .padding(.leading, leading + CGFloat(min(depth, 4)) * 20)
        .padding(.trailing, metrics.spacing.s)
        .frame(minHeight: metrics.listRowHeight)
        .panelRowHighlight()
    }

    private func mark(_ symbol: String, _ label: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: DeviceClass.current == .mac ? 10 : 11, weight: .medium))
            .foregroundStyle(Palette.ink2)
            .accessibilityLabel(label)
    }
}

/// An event in the board panel: a tile with a bar, so it never reads as something to check off.
struct PanelEventRow: View {
    let event: Board
    var past = false
    /// Spell the day out, where no date column says it.
    var showsDay = false
    let preview: () -> Void
    let open: () -> Void

    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(spacing: metrics.spacing.s + 2) {
            Capsule()
                .fill(past ? Palette.ink4 : Palette.ink)
                .frame(width: 3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                Text(event.displayTitle)
                    .typed(.rowStrong)
                    .foregroundStyle(past || event.title.isEmpty ? Palette.ink2 : Palette.ink)
                    .lineLimit(2)
                HStack(spacing: metrics.spacing.s) {
                    Text(showsDay ? (ScheduleFormat.detail(for: event) ?? "날짜 없음") : ScheduleFormat.agendaTime(for: event))
                        .typed(.meta)
                        .foregroundStyle(Palette.ink2)
                        .lineLimit(2)
                    if event.recurrence != nil {
                        Image(systemName: "repeat").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.ink2)
                            .accessibilityLabel("반복")
                    }
                    if event.hasActiveReminders {
                        Image(systemName: "bell").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.ink2)
                            .accessibilityLabel("알림")
                    }
                    if event.hasWriting {
                        Image(systemName: "text.alignleft").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.ink2)
                            .accessibilityLabel("메모 있음")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, metrics.spacing.s)
        .padding(.horizontal, metrics.spacing.s + 2)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: open)
        .simultaneousGesture(TapGesture().onEnded { preview() })
        .accessibilityAction(named: "자세히", preview)
        .accessibilityAction(named: "보드 열기", open)
    }
}

enum ScheduleFormat {
    static func detail(for board: Board, now: Date = .now) -> String? {
        switch board.role {
        case .board:
            return nil
        case .task:
            guard let due = board.dueDate else { return nil }
            return relativeDay(due, now: now) + (board.hasDueTime ? " " + due.formatted(date: .omitted, time: .shortened) : "")
        case .event:
            guard let (start, finish) = shownSpan(of: board, now: now) else { return nil }
            if board.isAllDay {
                let last = EventTiming.lastDay(start: start, end: finish)
                let range = Calendar.current.isDate(start, inSameDayAs: last) ? "" : " – " + relativeDay(last, now: now)
                return relativeDay(start, now: now) + range + " 종일"
            }
            let end = finish.map { "–" + $0.formatted(date: .omitted, time: .shortened) } ?? ""
            return relativeDay(start, now: now) + " " + start.formatted(date: .omitted, time: .shortened) + end
        }
    }

    /// The dates to show where there is room for one: a repeating event's running or next occurrence.
    private static func shownSpan(of event: Board, now: Date) -> (start: Date, end: Date?)? {
        guard let start = event.startDate else { return nil }
        if event.recurrence != nil, let next = Occurrences.next(of: event, onOrAfter: Calendar.current.startOfDay(for: now)) {
            return (next.start, next.end)
        }
        return (start, event.endDate)
    }

    /// Under a date column: only the hours, or the span when it runs over several days.
    /// "오후 8:00~9:00", "종일", "12월 30일 – 1월 5일".
    static func agendaTime(for event: Board, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let (start, finish) = shownSpan(of: event, now: now) else { return "날짜 없음" }
        let first = calendar.startOfDay(for: start)
        let last = EventTiming.lastDay(start: start, end: finish, calendar: calendar)
        let days = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        if days > 1 {
            let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
            return first.formatted(style) + " – " + last.formatted(style)
        }
        if event.isAllDay { return "종일" }
        guard let end = finish, end > start else { return start.formatted(date: .omitted, time: .shortened) }
        return (start..<end).formatted(date: .omitted, time: .shortened)
    }

    static func relativeDay(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "오늘" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "내일" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "어제" }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return date.formatted(.dateTime.month(.abbreviated).day().weekday(.abbreviated).year(sameYear ? .omitted : .defaultDigits))
    }
}
