import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// Events from every board in a month grid, with the selected day's agenda.
/// Tasks with a due date can be shown too.
struct CalendarView: View {
    let actions: BoardActions

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query private var schedule: [Board]

    @AppStorage("calendar.showTasks") private var showTasks = true
    @AppStorage("calendar.includeArchives") private var includeArchives = false
    @AppStorage("calendar.showExternal") private var showExternal = false
    @State private var external = ExternalCalendar()
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)!.start
    @State private var selectedDay = Calendar.current.startOfDay(for: .now)
    @State private var selection: UUID?
    @State private var inspectorOpen = false
    @State private var composing = false
    @State private var importError: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var availableWidth: CGFloat = 0
    @State private var hovered: UUID?

    private let calendar = Calendar.current
    private var store: BoardStore { BoardStore(context: context) }

    init(actions: BoardActions) {
        self.actions = actions
        let plain = BoardRole.board.rawValue
        _schedule = Query(filter: #Predicate<Board> { $0.roleRaw != plain })
    }

    var body: some View {
        let grid = monthDays()
        let items = visibleItems(in: grid)
        let outside = externalEvents(grid)
        Group {
            if sizeClass == .compact || (availableWidth > 0 && availableWidth < 700) {
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.spacing.l) {
                        monthHeader(compact: true)
                        MonthGrid(days: grid, month: month, selectedDay: $selectedDay, items: items, external: outside, compact: true)
                            .padding(.horizontal, metrics.spacing.s)
                            .simultaneousGesture(DragGesture(minimumDistance: 32).onEnded { value in
                                let delta = value.translation
                                guard abs(delta.width) > 50, abs(delta.width) > 2 * abs(delta.height) else { return }
                                shift(delta.width < 0 ? 1 : -1)
                            })
                        agenda(items, outside, compact: true).padding(.horizontal, metrics.margin)
                    }
                    .padding(.bottom, metrics.spacing.xl)
                }
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        monthHeader(compact: false)
                        MonthGrid(days: grid, month: month, selectedDay: $selectedDay, items: items, external: outside, compact: false)
                            .padding(.horizontal, metrics.margin)
                            .padding(.bottom, metrics.spacing.l)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    Hairline(vertical: true)
                    ScrollView {
                        agenda(items, outside, compact: false)
                            .padding(.horizontal, metrics.spacing.l)
                            .padding(.vertical, metrics.spacing.xl)
                    }
                    .frame(width: max(metrics.panelWidth, 300))
                }
            }
        }
        .background(Palette.paper)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
        .navigationTitle("캘린더")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .inspector(isPresented: $inspectorOpen) {
            Group {
                if let id = selection, let item = schedule.first(where: { $0.id == id }) {
                    Form { ScheduleInspector(board: item, actions: actions) }
                        .scrollContentBackground(.hidden)
                        .background(Palette.surface)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        EmptyNote(title: "일정을 선택하세요")
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Palette.surface)
                }
            }
            .presentationDetents([.medium, .large])
            .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
        }
        .onChange(of: inspectorOpen) { _, open in if !open { selection = nil } }
        .onChange(of: selection) { _, new in inspectorOpen = new != nil }
        .sheet(isPresented: $composing) { EventComposer(day: selectedDay, commit: addEvent) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { external.refresh() } }
        .onChange(of: selectedDay) { _, day in
            if !calendar.isDate(day, equalTo: month, toGranularity: .month),
               let first = calendar.dateInterval(of: .month, for: day)?.start { month = first }
            selection = nil
        }
        .alert("가져오지 못했어요", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("확인", role: .cancel) {}
        } message: { Text(importError ?? "") }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        // iPhone: five buttons squeeze the title to "캘…"; the month heading already says where you are.
        if DeviceClass.current == .phone {
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
        }
        #endif
        ToolbarItemGroup(placement: .primaryAction) {
            Button("이전 달", systemImage: "chevron.left") { shift(-1) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .help("이전 달 (⌘←)")
            Button("오늘") {
                month = calendar.dateInterval(of: .month, for: .now)!.start
                selectedDay = calendar.startOfDay(for: .now)
            }
            .keyboardShortcut("t", modifiers: .command)
                .help("오늘로 이동 (⌘T)")
            Button("다음 달", systemImage: "chevron.right") { shift(1) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .help("다음 달 (⌘→)")
            Menu {
                Toggle("마감일 있는 태스크 보기", isOn: $showTasks)
                Toggle("Archives 포함", isOn: $includeArchives)
                Toggle("다른 캘린더 보기 (구글·애플)", isOn: $showExternal)
                Divider()
                Button("기본 보기로 복원") {
                    showTasks = true
                    includeArchives = false
                    showExternal = false
                }
            } label: {
                Label("보기 옵션", systemImage: !showTasks || includeArchives || showExternal ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            Button("새 일정", systemImage: "plus") { composing = true }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
    }

    /// "12월" in `display` with the year in `title` `ink3` on the same baseline.
    private func monthHeader(compact: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
            Text(month, format: .dateTime.month(.wide))
                .typed(.display)
                .foregroundStyle(Palette.ink)
                .contentTransition(.numericText())
            Text(verbatim: String(calendar.component(.year, from: month)))
                .typed(.title)
                .foregroundStyle(Palette.ink2)
                .contentTransition(.numericText())
        }
        .animation(Motion.respecting(reduceMotion, Motion.standard), value: month)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, metrics.margin)
        .padding(.top, compact ? metrics.spacing.s : metrics.spacing.l)
        .padding(.bottom, compact ? 0 : metrics.spacing.m)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(month.formatted(.dateTime.year().month(.wide)))
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Agenda

    private func agenda(_ items: [Board], _ outside: [ExternalCalendar.Event], compact: Bool) -> some View {
        let dayItems = items.filter { occurs($0, on: selectedDay) }
        let dayOutside = outside.filter { ExternalCalendar.occurs($0, on: selectedDay) }.sorted { $0.start < $1.start }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.spacing.s) {
                agendaHeader
                Button("일정 추가") { composing = true }
                    .accessibilityIdentifier("calendar.compose")
                    .buttonStyle(.text(Palette.accent))
                    .frame(minHeight: metrics.minHitTarget)
                    .fixedSize()
            }
            .padding(.bottom, metrics.spacing.m)
            Rectangle().fill(Palette.hairlineStrong).frame(height: 1)
            if dayItems.isEmpty && dayOutside.isEmpty {
                Text("일정이 없어요")
                    .typed(.meta)
                    .foregroundStyle(Palette.ink3)
                    .padding(.vertical, metrics.spacing.l)
            }
            ForEach(dayItems) { item in
                AgendaLine(item: item, day: selectedDay,
                           showPath: compact || selection == item.id || hovered == item.id,
                           toggle: actions.toggleTask, preview: { selection = item.id },
                           open: { actions.select(item.id) })
                    .padding(.horizontal, metrics.spacing.s)
                    .background(selection == item.id ? Palette.fill : Color.clear,
                                in: RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous))
                    .overlay(alignment: .bottom) { Hairline().padding(.leading, metrics.spacing.s) }
                    .onHover { inside in
                        if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
                    }
                    .contextMenu {
                        Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(item.id) }
                        Button("이동…", systemImage: "folder") { actions.move(item) }
                        Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(item) }
                    }
            }
            ForEach(dayOutside) { event in
                ExternalEventRow(event: event, day: selectedDay) { importEvent(event) }
                    .padding(.horizontal, metrics.spacing.s)
                    .overlay(alignment: .bottom) { Hairline().padding(.leading, metrics.spacing.s) }
                    .onTapGesture(count: 2) { importEvent(event) }
            }
            if showExternal && external.access == .denied {
                Text("설정 › 개인정보 보호 › 캘린더에서 접근을 허용하면 다른 캘린더 일정이 보여요.")
                    .typed(.caption)
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, metrics.spacing.m)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: showExternal) {
            if showExternal && external.access == .unknown { await external.requestAccess() }
            // The morning summary lists the same outside events as the calendar.
            ReminderScheduler.shared.setNeedsReschedule()
        }
    }

    /// Big day numeral with the month label and weekday stacked beside it.
    private var agendaHeader: some View {
        HStack(alignment: .center, spacing: metrics.spacing.m) {
            Text(verbatim: "\(calendar.component(.day, from: selectedDay))")
                .typed(.numeralDisplay)
                .foregroundStyle(calendar.isDateInToday(selectedDay) ? Palette.accent : Palette.ink)
            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                Text(selectedDay, format: .dateTime.month(.abbreviated))
                    .typed(.label)
                    .foregroundStyle(Palette.ink3)
                Text(selectedDay, format: .dateTime.weekday(.wide))
                    .typed(.title)
                    .foregroundStyle(Palette.ink)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(selectedDay.formatted(.dateTime.month(.wide).day().weekday(.wide)))
        .accessibilityAddTraits(.isHeader)
    }

    /// Copies an outside event into this app as an event board in the inbox (수집함). Importing the
    /// same event again opens the board made the first time.
    private func importEvent(_ event: ExternalCalendar.Event) {
        do {
            if let existing = try store.importedEvent(externalID: event.id) {
                actions.select(existing.id)
                return
            }
            let board = try store.createEvent(title: event.title, start: event.start, end: event.end,
                                              allDay: event.isAllDay, externalID: event.id)
            SaveStatus.shared.flush(store)
            actions.select(board.id)
        } catch { importError = error.localizedDescription }
    }

    /// Outside events, minus the ones already imported (their board shows instead).
    private func externalEvents(_ grid: [Date]) -> [ExternalCalendar.Event] {
        guard showExternal, let first = grid.first, let last = grid.last,
              let end = calendar.date(byAdding: .day, value: 1, to: last) else { return [] }
        let importedIDs = Set(schedule.compactMap(\.externalEventID))
        return external.events(in: DateInterval(start: first, end: end)).filter { !importedIDs.contains($0.id) }
    }

    // MARK: Data

    private func visibleItems(in grid: [Date]) -> [Board] {
        guard let first = grid.first, let last = grid.last,
              let limit = calendar.date(byAdding: .day, value: 1, to: last) else { return [] }
        return schedule.filter { item in
            switch item.role {
            case .event:
                guard let start = item.startDate, start < limit,
                      start >= first || (item.endDate ?? start) > first else { return false }
            case .task:
                guard showTasks, let due = item.dueDate, due >= first, due < limit else { return false }
            case .board: return false
            }
            return includeArchives || item.category?.isHiddenByDefault != true
        }.sorted {
            (sortDate($0), $0.createdAt) < (sortDate($1), $1.createdAt)
        }
    }

    func occurs(_ item: Board, on day: Date) -> Bool {
        Self.occurs(item, on: day, calendar: calendar)
    }

    static func occurs(_ item: Board, on day: Date, calendar: Calendar) -> Bool {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return false }
        switch item.role {
        case .task:
            guard let due = item.dueDate else { return false }
            return due >= start && due < end
        case .event:
            guard let s = item.startDate else { return false }
            let e = max(item.endDate ?? s, s)
            return s < end && (e > start || s >= start)
        case .board:
            return false
        }
    }

    private func sortDate(_ item: Board) -> Date {
        if item.role == .event, item.isAllDay { return .distantPast }
        return item.startDate ?? item.dueDate ?? .distantFuture
    }

    /// Whole weeks from the week that contains the 1st to the week that contains the last day.
    private func monthDays() -> [Date] {
        let firstWeek = calendar.dateInterval(of: .weekOfYear, for: month)?.start ?? month
        let days = (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: firstWeek) }
        // Drop trailing weeks that are entirely next month.
        var weeks = 6
        while weeks > 4, let firstOfWeek = days[safe: (weeks - 1) * 7],
              !calendar.isDate(firstOfWeek, equalTo: month, toGranularity: .month) {
            weeks -= 1
        }
        return Array(days.prefix(weeks * 7))
    }

    private func shift(_ months: Int) {
        guard let next = calendar.date(byAdding: .month, value: months, to: selectedDay),
              let first = calendar.dateInterval(of: .month, for: next)?.start else { return }
        withAnimation(Motion.respecting(reduceMotion, Motion.standard)) {
            month = first
            selectedDay = next
        }
    }

    private func addEvent(_ title: String, _ span: DateInterval, _ allDay: Bool) -> Bool {
        do {
            _ = try store.createEvent(title: title, start: span.start, end: span.end, allDay: allDay)
            SaveStatus.shared.flush(store)
            selectedDay = calendar.startOfDay(for: span.start)
            return true
        } catch { return false }
    }
}

private struct MonthGrid: View {
    let days: [Date]
    let month: Date
    @Binding var selectedDay: Date
    let items: [Board]
    var external: [ExternalCalendar.Event] = []
    let compact: Bool

    @Environment(\.metrics) private var metrics
    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { column in
                    Text(weekdaySymbol(column))
                        .typed(.label)
                        .foregroundStyle(isSunday(column) ? Palette.ink : Palette.ink2)
                        .padding(.horizontal, compact ? 0 : 6)
                        .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
                }
            }
            .padding(.vertical, metrics.spacing.s)
            .accessibilityHidden(true)
            if compact {
                grid(rowHeight: nil)
            } else {
                // Rows share the full height, so the month fills the screen on iPad and Mac.
                GeometryReader { proxy in
                    grid(rowHeight: max(72, proxy.size.height / CGFloat(max(1, days.count / 7))))
                }
            }
        }
    }

    private func grid(rowHeight: CGFloat?) -> some View {
        LazyVGrid(columns: columns, spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element) { index, day in
                DayCell(
                    day: day,
                    inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
                    isSelected: calendar.isDate(day, inSameDayAs: selectedDay),
                    items: items.filter { CalendarView.occurs($0, on: day, calendar: calendar) },
                    external: external.filter { ExternalCalendar.occurs($0, on: day, calendar: calendar) },
                    compact: compact,
                    height: rowHeight,
                    firstColumn: index % 7 == 0,
                    lastRow: index >= days.count - 7
                )
                .onTapGesture { selectedDay = calendar.startOfDay(for: day) }
                .accessibilityAddTraits(.isButton)
            }
        }
    }

    /// Column `i` counted from the locale's first weekday.
    private func weekday(_ column: Int) -> Int {
        (calendar.firstWeekday - 1 + column) % 7
    }

    private func weekdaySymbol(_ column: Int) -> String {
        let symbols = calendar.veryShortWeekdaySymbols
        let i = weekday(column)
        return symbols.indices.contains(i) ? symbols[i] : ""
    }

    private func isSunday(_ column: Int) -> Bool { weekday(column) == 0 }
}

/// One day of the Swiss grid: pixel vertical rules, 1pt week rules, numeral top-left.
private struct DayCell: View {
    let day: Date
    let inMonth: Bool
    let isSelected: Bool
    let items: [Board]
    let external: [ExternalCalendar.Event]
    let compact: Bool
    var height: CGFloat? = nil
    var firstColumn = false
    var lastRow = false

    @Environment(\.metrics) private var metrics
    @ScaledMetric(relativeTo: .callout) private var numeralHeight: CGFloat = 22
    @ScaledMetric(relativeTo: .caption) private var chipHeight: CGFloat = 18

    /// Lines that fit in the cell's height; the rest become "+N".
    private var chipLimit: Int {
        guard let height else { return 3 }
        return max(1, min(3, Int((height - numeralHeight - 16) / chipHeight)))
    }

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        VStack(alignment: compact ? .center : .leading, spacing: compact ? metrics.spacing.xs : 3) {
            Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                .fontWeight(isToday ? .semibold : nil)
                .typed(.numeral)
                .foregroundStyle(isToday ? Palette.accent : (inMonth ? Palette.ink : Palette.ink4))
                .frame(minHeight: numeralHeight)
                .padding(.horizontal, compact ? 0 : 2)
            if compact {
                bars
            } else {
                let limit = chipLimit
                let overflow = items.count + external.count - limit
                let shownItems = overflow > 0 ? max(0, limit - 1) : limit
                ForEach(items.prefix(shownItems)) { item in chip(item) }
                ForEach(external.prefix(max(0, shownItems - items.count))) { event in externalChip(event) }
                if overflow > 0 {
                    Text(verbatim: "+\(items.count + external.count - shownItems)")
                        .typed(.index)
                        .foregroundStyle(Palette.ink3)
                        .padding(.leading, 2)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, compact ? 2 : 4)
        .padding(.top, compact ? metrics.spacing.xs : 6)
        .padding(.bottom, compact ? metrics.spacing.s : 4)
        .frame(maxWidth: .infinity, minHeight: compact ? 52 : 72, alignment: compact ? .top : .topLeading)
        .frame(height: height, alignment: .top)
        .background(isSelected ? Palette.accentWash : Color.clear)
        .overlay(alignment: .top) {
            Rectangle().fill(Palette.hairlineStrong).frame(height: 1)
        }
        .overlay(alignment: .top) {
            if isToday { Rectangle().fill(Palette.accent).frame(height: 2) }
            else if isSelected { Rectangle().fill(Palette.ink2).frame(height: 2) }
        }
        .overlay(alignment: .leading) {
            if !firstColumn { Hairline(vertical: true) }
        }
        .overlay(alignment: .bottom) {
            if lastRow { Rectangle().fill(Palette.hairlineStrong).frame(height: 1) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// iPhone: up to three 2pt bars under the numeral. Own items `ink` (overdue `accent`), outside `ink4`.
    private var bars: some View {
        let own = items.prefix(3).map { TaskQuery.isOverdue($0) ? Palette.accent : Palette.ink }
        let outside = Array(repeating: Palette.ink4, count: min(external.count, max(0, 3 - own.count)))
        let colors = Array(own) + outside
        return HStack(spacing: 2) {
            ForEach(colors.indices, id: \.self) { i in
                Rectangle().fill(colors[i]).frame(width: 6, height: 2)
            }
        }
        .frame(height: 2)
    }

    /// One line, no fill. Events: 2pt `ink` bar. Tasks: 6pt circle (accent when overdue).
    @ViewBuilder
    private func chip(_ item: Board) -> some View {
        HStack(spacing: 4) {
            if item.role == .event {
                Rectangle().fill(Palette.ink).frame(width: 2).frame(maxHeight: .infinity)
            } else {
                Circle()
                    .strokeBorder(TaskQuery.isOverdue(item) ? Palette.accent : (item.isCompleted ? Palette.ink4 : Palette.ink2),
                                  lineWidth: 1)
                    .frame(width: 6, height: 6)
            }
            Text(item.displayTitle)
                .typed(.meta)
                .strikethrough(item.isCompleted, color: Palette.ink4)
                .foregroundStyle(item.isCompleted ? Palette.ink2 : Palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func externalChip(_ event: ExternalCalendar.Event) -> some View {
        HStack(spacing: 4) {
            Rectangle().fill(Palette.ink4).frame(width: 2).frame(maxHeight: .infinity)
            Text(event.title)
                .typed(.meta)
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var accessibilityText: String {
        let date = day.formatted(.dateTime.month(.wide).day().weekday(.wide))
        let count = items.count + external.count
        return count == 0 ? date : "\(date), 일정 \(count)개"
    }
}

/// "19:00" or "종일" for the agenda's time column.
private enum AgendaTime {
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

/// An agenda row: task row layout (4.7) with a time column in place of the date.
private struct AgendaLine: View {
    let item: Board
    let day: Date
    let showPath: Bool
    let toggle: (Board) -> Void
    let preview: () -> Void
    let open: () -> Void

    @Environment(\.metrics) private var metrics
    private let calendar = Calendar.current

    var body: some View {
        let overdue = TaskQuery.isOverdue(item)
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
            if item.role == .task {
                Button { toggle(item) } label: {
                    Checkbox(done: item.isCompleted, overdue: overdue)
                        .frame(minWidth: metrics.minHitTarget, minHeight: metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                .accessibilityLabel(item.isCompleted ? "완료 취소" : "완료")
            } else {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Palette.ink)
                    .frame(width: 8, height: 8)
                    .frame(width: metrics.minHitTarget)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    .accessibilityHidden(true)
            }
            HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
                VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                    HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.xs) {
                        Text(item.displayTitle)
                            .typed(.row)
                            .strikethrough(item.isCompleted, color: Palette.ink4)
                            .foregroundStyle(item.isCompleted || item.title.isEmpty ? Palette.ink3 : Palette.ink)
                            .lineLimit(2)
                        if item.recurrence != nil {
                            Image(systemName: "repeat").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                                .accessibilityLabel("반복")
                        }
                        if item.hasActiveReminders {
                            Image(systemName: "bell").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                                .accessibilityLabel("알림")
                        }
                        if item.hasNotes {
                            Image(systemName: "text.alignleft").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                                .accessibilityLabel("메모 있음")
                        }
                    }
                    if showPath, let place = item.locationPath {
                        Text(place.replacingOccurrences(of: " › ", with: " / "))
                            .typed(.meta)
                            .foregroundStyle(Palette.ink2)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: metrics.spacing.s)
                timeColumn(overdue: overdue)
            }
            .frame(minHeight: metrics.minHitTarget)
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: open)
            .simultaneousGesture(TapGesture().onEnded { preview() })
            .accessibilityAction(named: "미리보기", preview)
            .accessibilityAction(named: "보드 열기", open)
        }
        .padding(.vertical, metrics.spacing.s)
        .frame(minHeight: metrics.listRowHeight)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func timeColumn(overdue: Bool) -> some View {
        let pair = times
        if let first = pair.0 {
            let second = pair.1
            Text(second.map { first + "–" + $0 } ?? first)
                .foregroundStyle(overdue ? Palette.accent : Palette.ink2)
            .typed(.meta)
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: DeviceClass.current == .mac ? 56 : 72, alignment: .trailing)
        }
    }

    /// Start (and end) for timed events, "종일" for all-day or spanning days, due time for tasks.
    private var times: (String?, String?) {
        switch item.role {
        case .task:
            guard item.hasDueTime, let due = item.dueDate else { return (nil, nil) }
            return (AgendaTime.clock(due), nil)
        case .event:
            guard let start = item.startDate else { return (nil, nil) }
            if item.isAllDay { return ("종일", nil) }
            let startsToday = calendar.isDate(start, inSameDayAs: day)
            let end = item.endDate
            let endsToday = end.map { calendar.isDate($0, inSameDayAs: day) } ?? true
            switch (startsToday, endsToday) {
            case (true, true): return (AgendaTime.clock(start), end.map { AgendaTime.clock($0) })
            case (true, false): return (AgendaTime.clock(start), nil)
            case (false, true): return ("~" + AgendaTime.clock(end ?? start), nil)
            case (false, false): return ("종일", nil)
            }
        case .board:
            return (nil, nil)
        }
    }
}

/// An event from another calendar: `ink3`, read-only, with an import text button.
private struct ExternalEventRow: View {
    let event: ExternalCalendar.Event
    let day: Date
    let importAction: () -> Void

    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
            Rectangle()
                .fill(Palette.ink4)
                .frame(width: 2, height: 14)
                .frame(width: metrics.checkbox)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                Text(event.title).typed(.row).foregroundStyle(Palette.ink3).lineLimit(2)
                HStack(spacing: metrics.spacing.m) {
                    if !event.calendarTitle.isEmpty {
                        Text(event.calendarTitle).typed(.meta).foregroundStyle(Palette.ink3).lineLimit(1)
                    }
                    Button("가져오기", action: importAction)
                        .buttonStyle(.text(Palette.ink2))
                        .help("이 앱의 일정 보드로 가져오기 (수집함에 저장)")
                }
            }
            Spacer(minLength: metrics.spacing.s)
            Text(time)
                .typed(.meta)
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: DeviceClass.current == .mac ? 56 : 72, alignment: .trailing)
        }
        .padding(.vertical, metrics.spacing.s)
        .frame(minHeight: metrics.listRowHeight)
        .contentShape(Rectangle())
    }

    private var time: String {
        if event.isAllDay { return "종일" }
        let calendar = Calendar.current
        if !calendar.isDate(event.start, inSameDayAs: day) {
            return calendar.isDate(event.end, inSameDayAs: day) ? "~" + AgendaTime.clock(event.end) : "종일"
        }
        return AgendaTime.clock(event.start) + "–" + AgendaTime.clock(event.end)
    }
}
