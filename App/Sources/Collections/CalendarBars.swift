import SwiftUI
import BoardCore
import BoardData

/// What the calendar's grids call back with.
struct CalendarHandlers {
    /// The board (and occurrence) whose details are open.
    var isSelected: (CalendarEntry) -> Bool
    var select: (CalendarEntry) -> Void
    var open: (CalendarEntry) -> Void
    var toggle: (CalendarEntry) -> Void
    /// Start a new item over this time; whole days when `allDay`.
    var compose: (DateInterval, _ allDay: Bool) -> Void
    var showDay: (Date) -> Void
    var drop: (CalendarEntry, CalendarDrag.Target) -> Void
    var resize: (CalendarEntry, _ end: Date) -> Void
    var menu: (CalendarEntry) -> AnyView
}

/// Rows of bars over a run of days: the whole-day row of the timeline and each week of the month.
/// Bars that share a day stack; a day with more than fit shows "+N".
struct CalendarBars: View {
    let entries: [CalendarEntry]
    let days: [Date]
    let width: CGFloat
    let capacity: Int
    let rowHeight: CGFloat
    let handlers: CalendarHandlers
    let drag: CalendarDrag

    var body: some View {
        let placed = entries.compactMap { entry in entry.columns(in: days).map { (entry: entry, span: $0) } }
        let spans = placed.map(\.span)
        let lanes = CalendarLayout.lanes(spans)
        let fold = CalendarLayout.fold(spans, lanes: lanes, days: days.count, capacity: capacity)
        let column = width / CGFloat(max(1, days.count))
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: width, height: CGFloat(Self.rows(spans, lanes, capacity)) * rowHeight).allowsHitTesting(false)
            ForEach(placed.indices, id: \.self) { i in
                if fold.visible[i] {
                    let span = spans[i]
                    CalendarBar(entry: placed[i].entry, width: column * CGFloat(span.count) - 4,
                                startsHere: startsHere(placed[i].entry), handlers: handlers, drag: drag)
                        .frame(width: max(0, column * CGFloat(span.count) - 4), height: rowHeight - 2)
                        .offset(x: column * CGFloat(span.lowerBound) + 2, y: CGFloat(lanes[i]) * rowHeight)
                }
            }
            ForEach(days.indices, id: \.self) { day in
                if fold.hidden[day] > 0 {
                    Button { handlers.showDay(days[day]) } label: {
                        Text(verbatim: "+\(fold.hidden[day])")
                            .typed(.index)
                            .foregroundStyle(Palette.ink2)
                            .padding(.leading, 6)
                            .frame(width: max(0, column - 4), height: rowHeight - 2, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(fold.hidden[day])개 더 보기")
                    .offset(x: column * CGFloat(day) + 2, y: CGFloat(capacity - 1) * rowHeight)
                }
            }
        }
    }

    private func startsHere(_ entry: CalendarEntry) -> Bool {
        days.first.map { entry.start >= Calendar.current.startOfDay(for: $0) } ?? true
    }

    private static func rows(_ spans: [ClosedRange<Int>], _ lanes: [Int], _ capacity: Int) -> Int {
        min(capacity, (lanes.max() ?? -1) + 1)
    }

    /// Rows these entries need, up to `capacity`.
    static func rows(_ entries: [CalendarEntry], days: [Date], capacity: Int) -> Int {
        let spans = entries.compactMap { $0.columns(in: days) }
        return rows(spans, CalendarLayout.lanes(spans), capacity)
    }
}

/// One line. Whole-day events are a quiet filled bar, timed ones a rule and the hour,
/// tasks a checkbox circle.
private struct CalendarBar: View {
    let entry: CalendarEntry
    let width: CGFloat
    let startsHere: Bool
    let handlers: CalendarHandlers
    let drag: CalendarDrag

    var body: some View {
        let selected = handlers.isSelected(entry)
        HStack(spacing: 4) {
            if entry.isTask {
                CalendarCheck(entry: entry, size: 10, toggle: handlers.toggle)
            } else if startsHere {
                Rectangle().fill(entry.outside == nil ? Palette.ink : Palette.ink3).frame(width: 2)
            }
            if !entry.fillsDays, !entry.allDay, width > 104 {
                Text(CalendarClock.text(entry.start)).typed(.meta).foregroundStyle(Palette.ink2).fixedSize()
            }
            Text(entry.displayTitle)
                .typed(.meta)
                .strikethrough(entry.done, color: Palette.ink3)
                .foregroundStyle(entry.done || entry.projected || entry.outside != nil ? Palette.ink2 : Palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.leading, entry.isTask ? 3 : (startsHere ? 0 : 6))
        .padding(.trailing, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(selected ? Palette.accentWash : (entry.fillsDays && !entry.isTask ? Palette.fillStrong : Color.clear))
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { handlers.open(entry) }
        .simultaneousGesture(TapGesture().onEnded { handlers.select(entry) })
        .calendarFaded(entry)
        .calendarDraggable(entry, drag, menu: handlers.menu)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.accessibilityText)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { handlers.select(entry) }
    }
}

/// A task's circle, small enough for the grid. Tapping it checks the task off.
struct CalendarCheck: View {
    let entry: CalendarEntry
    let size: CGFloat
    let toggle: (CalendarEntry) -> Void

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(entry.overdue ? Palette.accent : (entry.projected ? Palette.ink3 : Palette.ink2),
                              style: StrokeStyle(lineWidth: 1.2, dash: entry.projected ? [2, 1.5] : []))
            if entry.done {
                Circle().fill(Palette.ink3)
                Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(Palette.surface)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle().inset(by: -5))
        .highPriorityGesture(TapGesture().onEnded { if !entry.projected { toggle(entry) } })
        .accessibilityHidden(true)
    }
}

/// Weekday over the day number, today in accent, with the name of a public holiday.
struct CalendarDayHead: View {
    let day: Date
    let holiday: String?
    /// One line ("금 25") where height is short.
    let alignment: HorizontalAlignment

    var body: some View {
        let today = Calendar.current.isDateInToday(day)
        VStack(alignment: alignment, spacing: 1) {
            Text(day, format: .dateTime.weekday(.abbreviated))
                .typed(.label)
                .foregroundStyle(today ? Palette.accent : Palette.ink2)
            Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                .typed(.title)
                .monospacedDigit()
                .foregroundStyle(today ? Palette.accent : Palette.ink)
            Text(holiday ?? " ")
                .typed(.caption)
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([day.formatted(.dateTime.month(.wide).day().weekday(.wide)), holiday].compactMap { $0 }.joined(separator: ", "))
    }
}
