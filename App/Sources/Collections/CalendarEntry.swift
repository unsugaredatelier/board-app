import SwiftUI
import BoardCore
import BoardData

/// How much time the calendar shows at once.
enum CalendarMode: String, CaseIterable {
    case day, week, month, list

    /// On a narrow screen seven columns can't hold a title, so the week becomes three days.
    func title(compact: Bool) -> String {
        switch self {
        case .day: "일"
        case .week: compact ? "3일" : "주"
        case .month: "월"
        case .list: "목록"
        }
    }

    var isTimeline: Bool { self == .day || self == .week }
}

/// One thing drawn on the calendar: an occurrence of an event, a task on its due date, or an
/// event from the device's other calendars.
struct CalendarEntry: Identifiable {
    enum Source {
        case board(Board)
        case outside(ExternalCalendar.Event)
    }

    let id: String
    let source: Source
    let title: String
    /// Where the repeat rule puts this occurrence.
    let slot: Date
    let start: Date
    let end: Date
    let allDay: Bool
    let isTask: Bool
    let done: Bool
    let overdue: Bool
    let repeats: Bool
    /// A date a repeating task will come back to. There to see, not yet to check off or move.
    let projected: Bool
    /// Belongs to another affiliation than the one shown: there so its time isn't given away.
    var faded = false

    /// Drawn height of a task or a very short event, in seconds.
    static let shortest: TimeInterval = 30 * 60

    var board: Board? { if case .board(let board) = source { board } else { nil } }
    var outside: ExternalCalendar.Event? { if case .outside(let event) = source { event } else { nil } }
    /// Sits in the row above the hours instead of among them.
    var fillsDays: Bool { allDay || end.timeIntervalSince(start) >= 86400 }
    var canMove: Bool { board != nil && !projected }
    var span: OccurrenceSpan { OccurrenceSpan(slot: slot, start: start, end: end) }

    var displayTitle: String { title.isEmpty ? "제목 없음" : title }

    // MARK: Making them

    static func event(_ board: Board, _ span: OccurrenceSpan) -> CalendarEntry {
        CalendarEntry(id: "\(board.id.uuidString)@\(span.slot.timeIntervalSince1970)", source: .board(board), title: board.title,
                      slot: span.slot, start: span.start, end: span.end, allDay: board.isAllDay,
                      isTask: false, done: false, overdue: false, repeats: board.recurrence != nil, projected: false)
    }

    static func task(_ board: Board, due: Date, projected: Bool) -> CalendarEntry {
        let timed = board.hasDueTime
        let end = timed ? due.addingTimeInterval(shortest) : Calendar.current.date(byAdding: .day, value: 1, to: due) ?? due
        return CalendarEntry(id: "\(board.id.uuidString)@\(projected ? due.timeIntervalSince1970 : 0)", source: .board(board), title: board.title,
                             slot: due, start: due, end: end, allDay: !timed, isTask: true, done: board.isCompleted,
                             overdue: !projected && TaskQuery.isOverdue(board), repeats: board.recurrence != nil, projected: projected)
    }

    static func outside(_ event: ExternalCalendar.Event) -> CalendarEntry {
        CalendarEntry(id: "outside:" + event.id, source: .outside(event), title: event.title, slot: event.start,
                      start: event.start, end: max(event.end, event.start), allDay: event.isAllDay,
                      isTask: false, done: false, overdue: false, repeats: false, projected: false)
    }

    /// Whole days first, longest first, then by time: the order things stack in a day.
    static func before(_ a: CalendarEntry, _ b: CalendarEntry) -> Bool {
        if a.fillsDays != b.fillsDays { return a.fillsDays }
        if a.isTask != b.isTask, a.fillsDays { return !a.isTask }
        if a.start != b.start { return a.start < b.start }
        if a.end != b.end { return a.end > b.end }
        return a.id < b.id
    }

    // MARK: Days

    /// Whether any of it falls on `day`.
    func occurs(on day: Date, calendar: Calendar = .current) -> Bool {
        let first = calendar.startOfDay(for: day)
        guard let last = calendar.date(byAdding: .day, value: 1, to: first) else { return false }
        if isTask { return start >= first && start < last }
        return start < last && (end > first || start >= first)
    }

    /// Its days as indexes into `days` (consecutive days), or `nil` when it touches none.
    /// An evening that runs past midnight counts as its first day only.
    func columns(in days: [Date], calendar: Calendar = .current) -> ClosedRange<Int>? {
        guard let first = days.first else { return nil }
        let from = calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: start)).day ?? 0
        let lastDay = fillsDays && !isTask ? EventTiming.lastDay(start: start, end: end, calendar: calendar) : start
        let to = calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: lastDay)).day ?? 0
        guard from < days.count, to >= 0 else { return nil }
        return max(0, from)...min(days.count - 1, max(from, to))
    }

    /// Start (and end) as the agenda's time column shows them on `day`.
    func times(on day: Date, calendar: Calendar = .current) -> (String?, String?) {
        if isTask { return (allDay ? nil : CalendarClock.text(start), nil) }
        if allDay { return ("종일", nil) }
        switch (calendar.isDate(start, inSameDayAs: day), calendar.isDate(end, inSameDayAs: day)) {
        case (true, true): return (CalendarClock.text(start), end > start ? CalendarClock.text(end) : nil)
        case (true, false): return (CalendarClock.text(start), nil)
        case (false, true): return ("~" + CalendarClock.text(end), nil)
        case (false, false): return ("종일", nil)
        }
    }

    var accessibilityText: String {
        var parts = [isTask ? "태스크" : "일정", displayTitle]
        if !allDay { parts.append(start.formatted(date: .omitted, time: .shortened)) }
        if done { parts.append("완료") }
        if overdue { parts.append("기한 지남") }
        if faded { parts.append("다른 소속") }
        if projected { parts.append("다음 반복") } else if repeats { parts.append("반복") }
        return parts.joined(separator: ", ")
    }
}

/// "19:00".
enum CalendarClock {
    static func text(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

/// What is being dragged and where it would land. Kept outside the views' own state so that
/// following the pointer redraws the landing mark only, not the whole calendar.
@MainActor
@Observable
final class CalendarDrag {
    enum Target: Equatable {
        /// A time of day.
        case time(Date)
        /// A whole day; `keepsTime` in the month, where only the day changes.
        case day(Date, keepsTime: Bool)
    }

    @ObservationIgnored var entry: CalendarEntry?
    var target: Target?
    /// Where the finger is while an item is carried on iPhone or iPad, in the window.
    var finger: CGPoint?
    @ObservationIgnored fileprivate var zones: [ObjectIdentifier: CalendarDropZone] = [:]
    @ObservationIgnored private var ended = Date.distantPast
    /// Where the last item was let go, for a question about it to point at.
    @ObservationIgnored private var landing: CGPoint?
    /// Being dragged, or let go a moment ago: the same movement is not also a swipe.
    var isBusy: Bool { entry != nil && target != nil || finger != nil || Date.now.timeIntervalSince(ended) < 0.5 }

    func begin(_ entry: CalendarEntry) -> NSItemProvider {
        self.entry = entry
        return NSItemProvider(object: entry.id as NSString)
    }

    func finish() {
        entry = nil
        target = nil
        finger = nil
    }

    // MARK: Carrying on iPhone and iPad

    fileprivate func carry(_ entry: CalendarEntry, to point: CGPoint) {
        self.entry = entry
        finger = point
        follow()
    }

    /// Moves the mark to what is under the finger, also when the hours scroll beneath it.
    fileprivate func follow() {
        guard let finger else { return }
        let next = zone(at: finger).flatMap { $0.target($0.local(finger)) }
        if target != next { target = next }
    }

    /// The place of the last drop, once.
    func takeLanding() -> CGPoint? {
        defer { landing = nil }
        return landing
    }

    fileprivate func letGo(at point: CGPoint) {
        let entry = self.entry, zone = self.zone(at: point)
        let target = zone.flatMap { $0.target($0.local(point)) }
        ended = .now
        finish()
        if let entry, let zone, let target {
            landing = point
            zone.commit(entry, target)
            landing = nil
        }
    }

    fileprivate func cancel() {
        ended = .now
        finish()
    }

    /// The smallest one wins where they overlap, such as the all-day row over the scrolled hours.
    private func zone(at point: CGPoint) -> CalendarDropZone? {
        zones.values.filter { $0.visible.contains(point) }
            .min { $0.visible.width * $0.visible.height < $1.visible.width * $1.visible.height }
    }
}

/// A part of the calendar that takes items, with its place in the window.
@MainActor
private final class CalendarDropZone {
    var frame = CGRect.zero
    /// The part not scrolled out of sight.
    var visible = CGRect.zero
    var target: (CGPoint) -> CalendarDrag.Target? = { _ in nil }
    var commit: (CalendarEntry, CalendarDrag.Target) -> Void = { _, _ in }

    func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - frame.minX, y: point.y - frame.minY) }
}

extension View {
    /// Quiet, but still readable and tappable.
    func calendarFaded(_ entry: CalendarEntry) -> some View { opacity(entry.faded ? 0.38 : 1) }

    /// Makes an entry draggable when it can move, with a menu of what else can be done.
    /// On iPhone and iPad a long press picks it up. A menu there would open on the same press and
    /// catch the finger, so what can be dragged has none: its details offer the same actions.
    @ViewBuilder
    func calendarDraggable(_ entry: CalendarEntry, _ drag: CalendarDrag,
                           menu: @escaping (CalendarEntry) -> AnyView) -> some View {
        #if os(macOS)
        if entry.canMove {
            contextMenu { menu(entry) }.calendarLift(entry, drag)
        } else {
            contextMenu { menu(entry) }
        }
        #else
        if entry.canMove {
            gesture(CalendarCarry(entry: entry, drag: drag))
        } else {
            contextMenu { menu(entry) }
        }
        #endif
    }

    #if os(macOS)
    private func calendarLift(_ entry: CalendarEntry, _ drag: CalendarDrag) -> some View {
        onDrag { drag.begin(entry) } preview: { CarriedTitle(entry: entry) }
    }
    #endif

    /// Draws the title of the item carried on iPhone or iPad above the finger.
    func calendarCarried(_ drag: CalendarDrag) -> some View { overlay { CarriedMark(drag: drag) } }

    /// Accepts dragged entries. `target` turns a position in this view into where they'd land.
    func calendarDrop(_ drag: CalendarDrag, target: @escaping (CGPoint) -> CalendarDrag.Target?,
                      commit: @escaping (CalendarEntry, CalendarDrag.Target) -> Void) -> some View {
        modifier(CalendarDropArea(drag: drag, target: target, commit: commit))
    }
}

private struct CalendarDropArea: ViewModifier {
    let drag: CalendarDrag
    let target: (CGPoint) -> CalendarDrag.Target?
    let commit: (CalendarEntry, CalendarDrag.Target) -> Void

    #if os(macOS)
    func body(content: Content) -> some View {
        content.onDrop(of: [.text], delegate: CalendarDropDelegate(drag: drag, target: target, commit: commit))
    }
    #else
    @State private var zone = CalendarDropZone()

    func body(content: Content) -> some View {
        // The shown days change without this view going away, so the closures are kept current.
        keep()
        return content
            .onGeometryChange(for: [CGRect].self) { proxy in
                let frame = proxy.frame(in: .global)
                let shown = proxy.bounds(of: .scrollView)?.offsetBy(dx: frame.minX, dy: frame.minY)
                return [frame, shown.map(frame.intersection) ?? frame]
            } action: { places in
                zone.frame = places[0]
                zone.visible = places[1]
                drag.follow()
            }
            .onAppear { drag.zones[ObjectIdentifier(zone)] = zone }
            .onDisappear { drag.zones[ObjectIdentifier(zone)] = nil }
    }

    private func keep() {
        zone.target = target
        zone.commit = commit
    }
    #endif
}

/// The title that follows the finger or pointer.
private struct CarriedTitle: View {
    let entry: CalendarEntry

    var body: some View {
        Text(entry.displayTitle)
            .typed(.meta)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: 220)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct CarriedMark: View {
    let drag: CalendarDrag

    var body: some View {
        GeometryReader { proxy in
            if let finger = drag.finger, let entry = drag.entry {
                let origin = proxy.frame(in: .global).origin
                CarriedTitle(entry: entry)
                    .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairlineStrong) }
                    .fixedSize(horizontal: false, vertical: true)
                    .position(x: finger.x - origin.x, y: finger.y - origin.y - 36)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#if os(iOS)
/// Hold, then move. The system's drag and drop sometimes never told the calendar that the item
/// was let go, so the finger is followed here. A long press leaves scrolling alone until it has
/// been held.
private struct CalendarCarry: UIGestureRecognizerRepresentable {
    let entry: CalendarEntry
    let drag: CalendarDrag

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.35
        return press
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> CalendarEdgeScroller { CalendarEdgeScroller() }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = context.converter.location(in: .global)
        switch recognizer.state {
        case .began:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            drag.carry(entry, to: point)
            context.coordinator.follow(recognizer)
        case .changed:
            if let carried = drag.entry { drag.carry(carried, to: point) }
            context.coordinator.follow(recognizer)
        case .ended:
            context.coordinator.stop()
            drag.letGo(at: point)
        case .cancelled, .failed:
            context.coordinator.stop()
            drag.cancel()
        default:
            break
        }
    }
}

/// Scrolls what is under the finger while an item is held near its upper or lower end.
@MainActor
final class CalendarEdgeScroller {
    private var running: Task<Void, Never>?
    private weak var press: UIGestureRecognizer?
    private var start: CGPoint?

    func follow(_ press: UIGestureRecognizer) {
        self.press = press
        if start == nil { start = press.location(in: press.view?.window) }
        guard running == nil, reach() != nil else { return }
        running = Task { @MainActor [weak self] in
            // A moment's wait, so passing over the edge does not scroll.
            try? await Task.sleep(for: .milliseconds(250))
            while !Task.isCancelled, let (view, step) = self?.reach() {
                let end = max(-view.adjustedContentInset.top, view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height)
                view.contentOffset.y = min(end, max(-view.adjustedContentInset.top, view.contentOffset.y + step))
                try? await Task.sleep(for: .milliseconds(16))
            }
            if !Task.isCancelled { self?.running = nil }
        }
    }

    func stop() {
        running?.cancel()
        running = nil
        press = nil
        start = nil
    }

    /// The scrolling view to move and by how much, faster closer to its end.
    private func reach() -> (UIScrollView, CGFloat)? {
        guard let press, let window = press.view?.window else { return nil }
        let point = press.location(in: window)
        // Picking up something that is near an end should not scroll by itself.
        guard let start, hypot(point.x - start.x, point.y - start.y) > 12 else { return nil }
        var under = window.hitTest(point, with: nil)
        while let view = under, !(view is UIScrollView) { under = view.superview }
        guard let view = under as? UIScrollView else { return nil }
        let shown = view.convert(view.bounds.inset(by: view.adjustedContentInset), to: window)
        let near: CGFloat = 56
        if point.y < shown.minY + near, view.contentOffset.y > -view.adjustedContentInset.top {
            return (view, -min(9, max(2, (shown.minY + near - point.y) / 6)))
        }
        if point.y > shown.maxY - near, view.contentOffset.y + view.bounds.height - view.adjustedContentInset.bottom < view.contentSize.height {
            return (view, min(9, max(2, (point.y - shown.maxY + near) / 6)))
        }
        return nil
    }
}
#endif

#if os(macOS)
private struct CalendarDropDelegate: DropDelegate {
    let drag: CalendarDrag
    let target: (CGPoint) -> CalendarDrag.Target?
    let commit: (CalendarEntry, CalendarDrag.Target) -> Void

    func validateDrop(info: DropInfo) -> Bool { drag.entry != nil }

    func dropEntered(info: DropInfo) { follow(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        follow(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { drag.target = nil }

    func performDrop(info: DropInfo) -> Bool {
        // Land where the mark is: on iPad the location given at the drop itself can be off.
        let entry = drag.entry, landing = drag.target ?? target(info.location)
        drag.finish()
        guard let entry, let landing else { return false }
        commit(entry, landing)
        return true
    }

    private func follow(_ info: DropInfo) {
        let next = target(info.location)
        if drag.target != next { drag.target = next }
    }
}
#endif
