import SwiftUI
import BoardCore
import BoardData

/// The hours of one or more days: what is on top of what, how long it takes, and where there is
/// room. Drag things to another time, drag an event's lower edge to change its length, tap an
/// empty spot (or drag over it on the Mac) to add something there.
struct CalendarTimeline: View {
    let days: [Date]
    let entries: [CalendarEntry]
    let holidays: (Date) -> String?
    let handlers: CalendarHandlers
    let drag: CalendarDrag

    @Environment(\.metrics) private var metrics
    @ScaledMetric(relativeTo: .caption) private var barHeight: CGFloat = 22

    private let calendar = Calendar.current

    private var hourHeight: CGFloat {
        switch DeviceClass.current {
        case .mac: 48
        case .pad: 60
        case .phone: 58
        }
    }
    private var gutter: CGFloat { DeviceClass.current == .phone ? 44 : 56 }
    private var barCapacity: Int { days.count == 1 ? 8 : 4 }

    var body: some View {
        GeometryReader { proxy in
            let width = max(0, proxy.size.width - gutter)
            let whole = entries.filter(\.fillsDays)
            let timed = entries.filter { !$0.fillsDays }
            VStack(spacing: 0) {
                heads(width: width)
                wholeDays(whole, width: width)
                Rectangle().fill(Palette.hairlineStrong).frame(height: 1)
                hours(timed, width: width)
            }
        }
    }

    // MARK: Above the hours

    private func heads(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            ForEach(days, id: \.self) { day in
                Button { handlers.showDay(day) } label: {
                    CalendarDayHead(day: day, holiday: holidays(day), alignment: .leading)
                        .padding(.leading, 6)
                        .frame(width: width / CGFloat(max(1, days.count)), alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, metrics.spacing.xs)
    }

    private func wholeDays(_ whole: [CalendarEntry], width: CGFloat) -> some View {
        let rows = CalendarBars.rows(whole, days: days, capacity: barCapacity)
        let column = width / CGFloat(max(1, days.count))
        return HStack(alignment: .top, spacing: 0) {
            Text("종일")
                .typed(.caption)
                .foregroundStyle(Palette.ink3)
                .frame(width: gutter - 8, height: barHeight, alignment: .trailing)
                .padding(.trailing, 8)
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { place in
                        guard let day = days[safe: Int(place.x / max(1, column))] else { return }
                        handlers.compose(EventTiming.allDay(from: day, through: day), true)
                    }
                DayTargetMark(days: days, column: column, drag: drag)
                CalendarBars(entries: whole, days: days, width: width, capacity: barCapacity,
                             rowHeight: barHeight, handlers: handlers, drag: drag)
            }
            // Always a little room to drop on or tap, even with nothing planned.
            .frame(width: width, height: CGFloat(max(1, rows)) * barHeight + 4)
            .calendarDrop(drag, target: { place in
                days[safe: Int(place.x / max(1, column))].map { .day($0, keepsTime: false) }
            }, commit: handlers.drop)
        }
    }

    // MARK: The hours

    private func hours(_ timed: [CalendarEntry], width: CGFloat) -> some View {
        let column = width / CGFloat(max(1, days.count))
        return ScrollViewReader { scroller in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    HourLines(hourHeight: hourHeight, gutter: gutter)
                    HStack(spacing: 0) {
                        ForEach(days, id: \.self) { day in
                            DayColumn(day: day, entries: timed.filter { $0.occurs(on: day) }, width: column,
                                      hourHeight: hourHeight, handlers: handlers, drag: drag)
                        }
                    }
                    .padding(.leading, gutter)
                    TimeTargetMark(days: days, column: column, hourHeight: hourHeight, drag: drag)
                        .padding(.leading, gutter)
                    NowLine(days: days, column: column, hourHeight: hourHeight, gutter: gutter)
                }
                .frame(height: 24 * hourHeight, alignment: .topLeading)
                .calendarDrop(drag, scroll: { shown, down in
                    let hour = down ? Int(shown.upperBound / hourHeight) : Int((shown.lowerBound / hourHeight).rounded(.up)) - 1
                    withAnimation(.linear(duration: 0.3)) {
                        scroller.scrollTo(min(23, max(0, hour)), anchor: down ? .bottom : .top)
                    }
                }, target: { target(at: $0, column: column) }, commit: handlers.drop)
                .padding(.vertical, 8)
            }
            .onAppear { scroller.scrollTo(openingHour(timed), anchor: .top) }
            .onChange(of: days) { _, _ in
                withAnimation(Motion.standard) { scroller.scrollTo(openingHour(timed), anchor: .top) }
            }
        }
    }

    /// The finger holds an item near its top, so it lands a quarter hour above the finger.
    private func target(at place: CGPoint, column: CGFloat) -> CalendarDrag.Target? {
        let index = Int((place.x - gutter) / max(1, column))
        guard place.x >= gutter, let day = days[safe: index] else { return nil }
        let minutes = Double(place.y / hourHeight) * 60 - 7.5
        return .time(CalendarLayout.time(on: day, minutes: minutes, calendar: calendar))
    }

    /// Just before now when today is shown and the day has begun, otherwise just before the first
    /// thing planned, and the morning at the latest: never a screen of empty night hours.
    private func openingHour(_ timed: [CalendarEntry]) -> Int {
        let now = calendar.component(.hour, from: .now)
        if now >= 7, days.contains(where: calendar.isDateInToday) { return now - 2 }
        // Something that began the day before is already running at midnight.
        let first = timed.filter { entry in days.contains { calendar.isDate($0, inSameDayAs: entry.start) } }
            .map { calendar.component(.hour, from: $0.start) }.min() ?? 8
        return max(0, min(first, 9) - 1)
    }
}

/// Hour labels and lines. Each hour has its number as id, for scrolling.
private struct HourLines: View {
    let hourHeight: CGFloat
    let gutter: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                ZStack(alignment: .topLeading) {
                    Hairline().padding(.leading, gutter)
                    if hour > 0 {
                        Text(verbatim: String(format: "%02d:00", hour))
                            .typed(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink3)
                            .fixedSize()
                            .frame(width: gutter - 8, height: 14, alignment: .trailing)
                            .offset(y: -7)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: hourHeight, maxHeight: hourHeight, alignment: .topLeading)
                .id(hour)
            }
        }
    }
}

/// One day's hours: an empty area that adds things, with the day's items over it.
private struct DayColumn: View {
    let day: Date
    let entries: [CalendarEntry]
    let width: CGFloat
    let hourHeight: CGFloat
    let handlers: CalendarHandlers
    let drag: CalendarDrag

    @State private var drawn: DateInterval?
    private let calendar = Calendar.current

    var body: some View {
        let columns = CalendarLayout.columns(entries.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) },
                                             minimum: CalendarEntry.shortest)
        let usable = max(0, width - 6)
        ZStack(alignment: .topLeading) {
            emptyArea
            if let drawn {
                NewItemMark(span: drawn)
                    .frame(width: usable, height: height(drawn.duration))
                    .offset(x: 2, y: y(drawn.start))
            }
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                if let minutes = CalendarLayout.minutes(of: DateInterval(start: entry.start, end: max(entry.start, entry.end)), on: day) {
                    let slot = columns[i]
                    let share = usable / CGFloat(slot.count)
                    TimelineBlock(entry: entry, endsHere: minutes.upperBound < 1440 || calendar.isDate(entry.end, inSameDayAs: day),
                                  baseHeight: max(hourHeight / 2, CGFloat(minutes.upperBound - minutes.lowerBound) / 60 * hourHeight) - 2,
                                  hourHeight: hourHeight, handlers: handlers, drag: drag)
                        .frame(width: max(0, share * CGFloat(slot.span) - 2))
                        .offset(x: 2 + share * CGFloat(slot.index), y: CGFloat(minutes.lowerBound) / 60 * hourHeight + 1)
                }
            }
        }
        .frame(width: width, height: 24 * hourHeight, alignment: .topLeading)
        .overlay(alignment: .leading) { Hairline(vertical: true) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(day.formatted(.dateTime.month(.wide).day().weekday(.wide)))
    }

    private var emptyArea: some View {
        Rectangle()
            .fill(Color.clear)
            .contentShape(Rectangle())
            .onTapGesture { place in
                let start = time(at: place.y, step: 30)
                handlers.compose(DateInterval(start: start, duration: 3600), false)
            }
            #if os(macOS)
            // Scrolling is done with two fingers there, so a plain drag is free to draw a time.
            .gesture(DragGesture(minimumDistance: 6).onChanged { value in
                let from = time(at: min(value.startLocation.y, value.location.y), step: 15)
                let to = time(at: max(value.startLocation.y, value.location.y) + hourHeight / 4, step: 15)
                drawn = DateInterval(start: from, end: max(to, from.addingTimeInterval(900)))
            }.onEnded { _ in
                if let drawn { handlers.compose(drawn, false) }
                drawn = nil
            })
            #endif
            .accessibilityElement()
            .accessibilityLabel("새로 추가")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { handlers.compose(DateInterval(start: EventTiming.suggestedStart(on: day), duration: 3600), false) }
            .accessibilityIdentifier("calendar.empty.\(calendar.component(.day, from: day))")
    }

    private func time(at y: CGFloat, step: Int) -> Date {
        CalendarLayout.time(on: day, minutes: Double(y / hourHeight) * 60, step: step)
    }
    private func y(_ date: Date) -> CGFloat {
        CGFloat(date.timeIntervalSince(calendar.startOfDay(for: day)) / 3600) * hourHeight
    }
    private func height(_ duration: TimeInterval) -> CGFloat { CGFloat(duration / 3600) * hourHeight }
}

/// A timed event or task at its hours.
private struct TimelineBlock: View {
    let entry: CalendarEntry
    /// The end is on this day, so the lower edge can be dragged.
    let endsHere: Bool
    let baseHeight: CGFloat
    let hourHeight: CGFloat
    let handlers: CalendarHandlers
    let drag: CalendarDrag

    @State private var stretch: CGFloat = 0
    @State private var hovering = false

    private var resizable: Bool { entry.canMove && !entry.isTask && endsHere }

    /// Quarter hours added or taken by the current stretch.
    private var stretchedEnd: Date {
        let quarters = (stretch / (hourHeight / 4)).rounded()
        return max(entry.start.addingTimeInterval(900), entry.end.addingTimeInterval(Double(quarters) * 900))
    }

    var body: some View {
        let selected = handlers.isSelected(entry)
        let height = max(hourHeight / 4, baseHeight + stretch)
        let roomy = height > 36
        HStack(alignment: .top, spacing: 6) {
            if entry.isTask {
                CalendarCheck(entry: entry, size: 12, toggle: handlers.toggle).padding(.leading, 5).padding(.top, 4)
            } else {
                Rectangle().fill(entry.outside == nil ? Palette.ink : Palette.ink3).frame(width: 3)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.displayTitle)
                    .typed(.meta)
                    .fontWeight(.medium)
                    .strikethrough(entry.done, color: Palette.ink3)
                    .foregroundStyle(entry.done || entry.projected || entry.outside != nil ? Palette.ink2 : Palette.ink)
                    .lineLimit(roomy ? 2 : 1)
                if roomy {
                    // Whole times only: beside another event there may be room for the start, or nothing.
                    ViewThatFits(in: .horizontal) {
                        times(timeText)
                        times(CalendarClock.text(entry.start))
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .typed(.caption)
                    .foregroundStyle(Palette.ink2)
                }
            }
            .padding(.vertical, 3)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: height, alignment: .topLeading)
        .background(selected ? Palette.accentWash : Color.clear)
        .background(entry.outside == nil && !entry.projected ? Palette.surface : Palette.paper)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(selected ? Palette.accent : Palette.hairlineStrong,
                              style: StrokeStyle(lineWidth: 1, dash: entry.projected ? [3, 2] : []))
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { handlers.open(entry) }
        .simultaneousGesture(TapGesture().onEnded { handlers.select(entry) })
        .calendarDraggable(entry, drag, menu: handlers.menu)
        .overlay(alignment: .bottom) { if resizable, selected || hovering { edge } }
        .onHover { hovering = $0 }
        .zIndex(selected || stretch != 0 ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.accessibilityText)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { handlers.select(entry) }
        .accessibilityAdjustableAction { direction in
            guard resizable else { return }
            let change: TimeInterval = direction == .increment ? 900 : -900
            handlers.resize(entry, max(entry.start.addingTimeInterval(900), entry.end.addingTimeInterval(change)))
        }
    }

    private func times(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1).fixedSize()
            if entry.repeats { Image(systemName: "repeat").imageScale(.small).accessibilityHidden(true) }
        }
    }

    private var timeText: String {
        if entry.isTask { return CalendarClock.text(entry.start) }
        return CalendarClock.text(entry.start) + "–" + CalendarClock.text(stretch == 0 ? entry.end : stretchedEnd)
    }

    private var edge: some View {
        Capsule()
            .fill(Palette.ink2)
            .frame(width: 24, height: 3)
            .padding(.bottom, 3)
            .frame(maxWidth: .infinity, minHeight: DeviceClass.current == .mac ? 9 : 20, alignment: .bottom)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { stretch = max(hourHeight / 4 - baseHeight, $0.translation.height) }
                .onEnded { _ in
                    let end = stretchedEnd
                    stretch = 0
                    if end != entry.end { handlers.resize(entry, end) }
                })
            .accessibilityHidden(true)
    }
}

// MARK: Marks

/// The current time across today's column.
private struct NowLine: View {
    let days: [Date]
    let column: CGFloat
    let hourHeight: CGFloat
    let gutter: CGFloat

    var body: some View {
        TimelineView(.everyMinute) { context in
            let calendar = Calendar.current
            if let index = days.firstIndex(where: { calendar.isDate($0, inSameDayAs: context.date) }) {
                let parts = calendar.dateComponents([.hour, .minute], from: context.date)
                let y = CGFloat((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) / 60 * hourHeight
                Rectangle()
                    .fill(Palette.accent)
                    .frame(width: column, height: 1.5)
                    .overlay(alignment: .leading) { Circle().fill(Palette.accent).frame(width: 7, height: 7).offset(x: -3.5) }
                    .offset(x: gutter + column * CGFloat(index), y: y - 0.75)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Where the dragged item would land, with the time it would get.
private struct TimeTargetMark: View {
    let days: [Date]
    let column: CGFloat
    let hourHeight: CGFloat
    let drag: CalendarDrag

    var body: some View {
        if case .time(let start) = drag.target, let entry = drag.entry,
           let index = days.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: start) }) {
            let span = CalendarView.span(moving: entry, to: start)
            let midnight = Calendar.current.startOfDay(for: start)
            let y = CGFloat(start.timeIntervalSince(midnight) / 3600) * hourHeight
            NewItemMark(span: span)
                .frame(width: max(0, column - 6),
                       height: min(24 * hourHeight - y, max(hourHeight / 2, CGFloat(span.duration / 3600) * hourHeight)))
                .offset(x: column * CGFloat(index) + 2, y: y)
                .allowsHitTesting(false)
        }
    }
}

/// An accent outline with its times.
private struct NewItemMark: View {
    let span: DateInterval

    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Palette.accentWash)
            .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.accent, lineWidth: 1) }
            .overlay(alignment: .topLeading) {
                Text(CalendarClock.text(span.start) + "–" + CalendarClock.text(span.end))
                    .typed(.caption)
                    .foregroundStyle(Palette.accent)
                    .lineLimit(1)
                    .padding(4)
            }
            .accessibilityHidden(true)
    }
}

/// Tints the day a dragged item would land on.
struct DayTargetMark: View {
    let days: [Date]
    let column: CGFloat
    var rowHeight: CGFloat? = nil
    let drag: CalendarDrag

    var body: some View {
        if case .day(let day, _) = drag.target, let index = days.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: day) }) {
            let perRow = rowHeight == nil ? days.count : 7
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Palette.accentWash)
                .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.accent, lineWidth: 1) }
                .frame(width: column, height: rowHeight)
                .offset(x: column * CGFloat(index % perRow), y: CGFloat(index / perRow) * (rowHeight ?? 0))
                .allowsHitTesting(false)
        }
    }
}
