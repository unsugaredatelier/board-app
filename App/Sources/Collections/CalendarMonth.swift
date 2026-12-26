import SwiftUI
import BoardCore
import BoardData

/// A month on a wide screen: weeks share the full height, and things that last several days run
/// across them as one bar.
struct CalendarMonth: View {
    let days: [Date]
    let month: Date
    let selectedDay: Date
    let entries: [CalendarEntry]
    let holidays: (Date) -> String?
    let handlers: CalendarHandlers
    let drag: CalendarDrag
    let selectDay: (Date) -> Void

    @Environment(\.metrics) private var metrics
    @ScaledMetric(relativeTo: .caption) private var barHeight: CGFloat = 20
    @ScaledMetric(relativeTo: .callout) private var headHeight: CGFloat = 28

    private let calendar = Calendar.current

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { day in
                    Text(day, format: .dateTime.weekday(.abbreviated))
                        .typed(.label)
                        .foregroundStyle(Palette.ink2)
                        .padding(.leading, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, metrics.spacing.s)
            .accessibilityHidden(true)
            GeometryReader { proxy in
                let weeks = max(1, days.count / 7)
                let height = max(72, proxy.size.height / CGFloat(weeks))
                let column = proxy.size.width / 7
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(0..<weeks, id: \.self) { week in
                            row(Array(days[(week * 7)..<(week * 7 + 7)]), width: proxy.size.width, height: height)
                        }
                    }
                    DayTargetMark(days: days, column: column, rowHeight: height, drag: drag)
                }
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairlineStrong).frame(height: 1) }
                .calendarDrop(drag, target: { place in
                    let index = Int(place.y / height) * 7 + min(6, max(0, Int(place.x / max(1, column))))
                    return days[safe: index].map { .day($0, keepsTime: true) }
                }, commit: handlers.drop)
            }
        }
    }

    private func row(_ week: [Date], width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(week.indices, id: \.self) { i in cell(week[i], first: i == 0, width: width / 7, height: height) }
            }
            CalendarBars(entries: entries, days: week, width: width,
                         capacity: max(1, Int((height - headHeight - 4) / barHeight)),
                         rowHeight: barHeight, handlers: handlers, drag: drag)
                .offset(y: headHeight)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }

    private func cell(_ day: Date, first: Bool, width: CGFloat, height: CGFloat) -> some View {
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let isToday = calendar.isDateInToday(day)
        let isSelected = calendar.isDate(day, inSameDayAs: selectedDay)
        let holiday = holidays(day)
        let count = entries.filter { $0.occurs(on: day) }.count
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: "\(calendar.component(.day, from: day))")
                .fontWeight(isToday ? .semibold : nil)
                .typed(.numeral)
                .foregroundStyle(isToday ? Palette.accent : (inMonth ? Palette.ink : Palette.ink3))
                .fixedSize()
            // A narrow cell has no room for more than the date; the day's list names the holiday.
            if let holiday, width >= 56 {
                Text(holiday).typed(.caption).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .frame(width: width, height: height, alignment: .top)
        .background(isSelected ? Palette.accentWash : Color.clear)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairlineStrong).frame(height: 1) }
        .overlay(alignment: .top) {
            if isToday { Rectangle().fill(Palette.accent).frame(height: 2) }
            else if isSelected { Rectangle().fill(Palette.ink2).frame(height: 2) }
        }
        .overlay(alignment: .leading) { if !first { Hairline(vertical: true) } }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { handlers.compose(DateInterval(start: EventTiming.suggestedStart(on: day), duration: 3600), false) }
        .simultaneousGesture(TapGesture().onEnded { selectDay(day) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CalendarCompactMonth.label(day, holiday: holiday, count: count))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selectDay(day) }
    }
}

/// A month small enough for the iPhone and the side column: numbers, with short bars under the
/// days that have something.
struct CalendarCompactMonth: View {
    let days: [Date]
    let month: Date
    let selectedDay: Date
    /// Days the main view shows, marked in the small month beside it.
    var shown: [Date] = []
    let entries: [CalendarEntry]
    let holidays: (Date) -> String?
    let drag: CalendarDrag
    let rowHeight: CGFloat
    let selectDay: (Date) -> Void
    let drop: (CalendarEntry, CalendarDrag.Target) -> Void

    @Environment(\.metrics) private var metrics
    @State private var width: CGFloat = 0
    private let calendar = Calendar.current

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { day in
                    Text(day, format: .dateTime.weekday(.narrow)).typed(.label).foregroundStyle(Palette.ink2).frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, metrics.spacing.s)
            .accessibilityHidden(true)
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(0..<max(1, days.count / 7), id: \.self) { week in
                        HStack(spacing: 0) {
                            ForEach(days[(week * 7)..<(week * 7 + 7)], id: \.self) { cell($0) }
                        }
                    }
                }
                DayTargetMark(days: days, column: width / 7, rowHeight: rowHeight, drag: drag)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .calendarDrop(drag, target: { place in
                let index = Int(place.y / rowHeight) * 7 + min(6, max(0, Int(place.x / max(1, width / 7))))
                return days[safe: index].map { .day($0, keepsTime: true) }
            }, commit: drop)
        }
    }

    private func cell(_ day: Date) -> some View {
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let isToday = calendar.isDateInToday(day)
        let isSelected = calendar.isDate(day, inSameDayAs: selectedDay)
        let holiday = holidays(day)
        let today = entries.filter { $0.occurs(on: day) }
        return VStack(spacing: 4) {
            Text(verbatim: "\(calendar.component(.day, from: day))")
                .fontWeight(isToday || holiday != nil ? .semibold : nil)
                .typed(.numeral)
                .foregroundStyle(isToday ? Palette.accent : (inMonth ? Palette.ink : Palette.ink4))
            HStack(spacing: 2) {
                ForEach(today.prefix(3)) { entry in
                    Rectangle()
                        .fill(entry.overdue ? Palette.accent : (entry.outside != nil || entry.projected || entry.done || entry.faded ? Palette.ink4 : Palette.ink))
                        .frame(width: 6, height: 2)
                }
            }
            .frame(height: 2)
        }
        .padding(.top, 5)
        .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .top)
        .background(isSelected ? Palette.accentWash : (shown.contains { calendar.isDate($0, inSameDayAs: day) } ? Palette.fill : Color.clear))
        .overlay(alignment: .top) { Hairline(color: Palette.hairlineStrong) }
        .overlay(alignment: .top) {
            if isToday { Rectangle().fill(Palette.accent).frame(height: 2) }
            else if isSelected { Rectangle().fill(Palette.ink2).frame(height: 2) }
        }
        .contentShape(Rectangle())
        .onTapGesture { selectDay(day) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.label(day, holiday: holiday, count: today.count))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    static func label(_ day: Date, holiday: String?, count: Int) -> String {
        [day.formatted(.dateTime.month(.wide).day().weekday(.wide)), holiday, count == 0 ? nil : "일정 \(count)개"]
            .compactMap { $0 }.joined(separator: ", ")
    }
}
