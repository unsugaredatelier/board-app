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
    @State private var importedIDs: Set<String> = []

    private let calendar = Calendar.current
    private var store: BoardStore { BoardStore(context: context) }

    init(actions: BoardActions) {
        self.actions = actions
        let plain = BoardRole.board.rawValue
        _schedule = Query(filter: #Predicate<Board> { $0.roleRaw != plain })
    }

    var body: some View {
        let grid = monthDays()
        let items = visibleItems()
        let outside = externalEvents(grid)
        Group {
            if sizeClass == .compact {
                ScrollView {
                    VStack(spacing: metrics.spacing.m) {
                        monthHeader(compact: true)
                        MonthGrid(days: grid, month: month, selectedDay: $selectedDay, items: items, external: outside, compact: true)
                        agenda(items, outside).padding(.horizontal, metrics.spacing.l)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        monthHeader(compact: false)
                        MonthGrid(days: grid, month: month, selectedDay: $selectedDay, items: items, external: outside, compact: false)
                            .padding([.horizontal, .bottom], metrics.spacing.m)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    Divider()
                    ScrollView { agenda(items, outside).padding(metrics.spacing.l) }
                        .frame(width: max(metrics.panelWidth, 300))
                }
            }
        }
        .navigationTitle("캘린더")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .inspector(isPresented: $inspectorOpen) {
            Group {
                if let id = selection, let item = schedule.first(where: { $0.id == id }) {
                    Form { ScheduleInspector(board: item, actions: actions) }
                } else {
                    ContentUnavailableView("일정을 선택하세요", systemImage: "calendar")
                }
            }
            .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
        }
        .onChange(of: selection) { _, new in inspectorOpen = new != nil }
        .task(id: schedule.count) { importedIDs = (try? store.importedExternalIDs()) ?? [] }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("이전 달", systemImage: "chevron.left") { shift(-1) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button("오늘") {
                month = calendar.dateInterval(of: .month, for: .now)!.start
                selectedDay = calendar.startOfDay(for: .now)
            }
            .keyboardShortcut("t", modifiers: .command)
            Button("다음 달", systemImage: "chevron.right") { shift(1) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Menu {
                Toggle("마감일 있는 태스크 보기", isOn: $showTasks)
                Toggle("Archives 포함", isOn: $includeArchives)
                Toggle("다른 캘린더 보기 (구글·애플)", isOn: $showExternal)
            } label: {
                Label("보기 옵션", systemImage: "line.3.horizontal.decrease.circle")
            }
            Button("새 일정", systemImage: "plus") { addEvent() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
    }

    private func monthHeader(compact: Bool) -> some View {
        Text(month, format: .dateTime.year().month(.wide))
            .font((compact ? Font.title3 : .title2).bold())
            .contentTransition(.numericText())
            .animation(.snappy, value: month)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, metrics.spacing.l)
            .padding(.top, metrics.spacing.s)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Agenda

    private func agenda(_ items: [Board], _ outside: [ExternalCalendar.Event]) -> some View {
        let dayItems = items.filter { occurs($0, on: selectedDay) }
            .sorted { sortDate($0) < sortDate($1) }
        let dayOutside = outside.filter { ExternalCalendar.occurs($0, on: selectedDay) }.sorted { $0.start < $1.start }
        return VStack(alignment: .leading, spacing: metrics.spacing.m) {
            Text(selectedDay.formatted(.dateTime.month(.wide).day().weekday(.wide)))
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if dayItems.isEmpty && dayOutside.isEmpty {
                Text("일정이 없어요")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, metrics.spacing.l)
            }
            ForEach(dayItems) { item in
                VStack(alignment: .leading, spacing: 2) {
                    ScheduleRow(board: item, toggle: actions.toggleTask)
                    if let place = item.locationPath {
                        Text(place)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.leading, 30)
                    }
                }
                .padding(.horizontal, metrics.spacing.s)
                .background(selection == item.id ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .onTapGesture(count: 2) { actions.select(item.id) }
                .simultaneousGesture(TapGesture().onEnded { selection = item.id })
                .contextMenu {
                    Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(item.id) }
                    Button("이동…", systemImage: "folder") { actions.move(item) }
                    Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(item) }
                }
            }
            ForEach(dayOutside) { event in
                ExternalEventRow(event: event) { importEvent(event) }
                    .padding(.horizontal, metrics.spacing.s)
                    .onTapGesture(count: 2) { importEvent(event) }
            }
            if showExternal && external.access == .denied {
                Text("설정 › 개인정보 보호 › 캘린더에서 접근을 허용하면 다른 캘린더 일정이 보여요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: showExternal) {
            if showExternal && external.access == .unknown { await external.requestAccess() }
        }
    }

    /// Copies an outside event into this app as an event board under 잡무. Importing the
    /// same event again opens the board made the first time.
    private func importEvent(_ event: ExternalCalendar.Event) {
        if let existing = try? store.importedEvent(externalID: event.id) {
            actions.select(existing.id)
            return
        }
        guard let board = try? store.createFromCollection(title: event.title, role: .event) else { return }
        board.startDate = event.start
        board.endDate = event.end
        board.isAllDay = event.isAllDay
        board.externalEventID = event.id
        try? store.save()
        importedIDs.insert(event.id)
        actions.select(board.id)
    }

    /// Outside events, minus the ones already imported (their board shows instead).
    private func externalEvents(_ grid: [Date]) -> [ExternalCalendar.Event] {
        guard showExternal, let first = grid.first, let last = grid.last,
              let end = calendar.date(byAdding: .day, value: 1, to: last) else { return [] }
        return external.events(in: DateInterval(start: first, end: end)).filter { !importedIDs.contains($0.id) }
    }

    // MARK: Data

    private func visibleItems() -> [Board] {
        schedule.filter { item in
            if !includeArchives, item.category?.isHiddenByDefault == true { return false }
            switch item.role {
            case .event: return item.startDate != nil
            case .task: return showTasks && item.dueDate != nil
            case .board: return false
            }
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
        if let next = calendar.date(byAdding: .month, value: months, to: month) {
            withAnimation(.snappy) { month = next }
            selectedDay = next
        }
    }

    /// Events made here are stored under 잡무, like everything made outside a board.
    private func addEvent() {
        guard let event = try? store.createFromCollection(title: "", role: .event) else { return }
        let start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: selectedDay) ?? selectedDay
        event.startDate = start
        event.endDate = start.addingTimeInterval(3600)
        try? store.save()
        selection = event.id
    }
}

private struct MonthGrid: View {
    let days: [Date]
    let month: Date
    @Binding var selectedDay: Date
    let items: [Board]
    var external: [ExternalCalendar.Event] = []
    let compact: Bool

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 6)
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
            ForEach(days, id: \.self) { day in
                DayCell(
                    day: day,
                    inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
                    isSelected: calendar.isDate(day, inSameDayAs: selectedDay),
                    items: items.filter { CalendarView.occurs($0, on: day, calendar: calendar) },
                    external: external.filter { ExternalCalendar.occurs($0, on: day, calendar: calendar) },
                    compact: compact,
                    height: rowHeight
                )
                .onTapGesture { selectedDay = calendar.startOfDay(for: day) }
                .accessibilityAddTraits(.isButton)
            }
        }
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }
}

private struct DayCell: View {
    let day: Date
    let inMonth: Bool
    let isSelected: Bool
    let items: [Board]
    let external: [ExternalCalendar.Event]
    let compact: Bool
    var height: CGFloat? = nil

    @ScaledMetric(relativeTo: .callout) private var dayDiameter: CGFloat = 30

    /// Chips that fit in the cell's height; the rest become "+N".
    private var chipLimit: Int {
        guard let height else { return 3 }
        return max(1, Int((height - dayDiameter - 14) / 20))
    }

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        VStack(alignment: compact ? .center : .leading, spacing: 3) {
            Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                .font(.callout.weight(isToday || (compact && isSelected) ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isToday ? Color.white : (inMonth ? Color.primary : Color.secondary.opacity(0.6)))
                .frame(width: compact ? 36 : dayDiameter, height: compact ? 36 : dayDiameter)
                .background {
                    if isToday {
                        Circle().fill(Color.accentColor)
                    } else if compact && isSelected {
                        Circle().fill(Color.accentColor.opacity(0.15))
                    }
                }
            if compact {
                HStack(spacing: 3) {
                    ForEach(items.prefix(3)) { item in
                        Circle().fill(item.category?.tint ?? .secondary).frame(width: 6, height: 6)
                    }
                    if items.count < 3 && !external.isEmpty {
                        Circle().fill(Color.gray.opacity(0.5)).frame(width: 6, height: 6)
                    }
                }
                .frame(height: 6)
            } else {
                let limit = chipLimit
                ForEach(items.prefix(limit)) { item in chip(item) }
                ForEach(external.prefix(max(0, limit - items.count))) { event in
                    Text(event.title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                }
                if items.count + external.count > limit {
                    Text("+\(items.count + external.count - limit)").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(compact ? 2 : 4)
        .frame(maxWidth: .infinity, minHeight: compact ? 50 : 72, alignment: .top)
        .frame(height: height, alignment: .top)
        .background(!compact && isSelected ? Color.accentColor.opacity(0.08) : .clear)
        .overlay(alignment: .top) { if !compact { Divider() } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Events: tinted fill with a bar on the left. Tasks: a circle, no fill. Easy to tell apart.
    @ViewBuilder
    private func chip(_ item: Board) -> some View {
        let tint = item.category?.tint ?? .gray
        if item.role == .event {
            Text(item.displayTitle)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .padding(.leading, 6)
                .padding(.trailing, 4)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                .overlay(alignment: .leading) {
                    UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4).fill(tint).frame(width: 3)
                }
        } else {
            HStack(spacing: 3) {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(tint)
                Text(item.displayTitle)
                    .font(.caption2.weight(.medium))
                    .strikethrough(item.isCompleted)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var accessibilityText: String {
        let date = day.formatted(.dateTime.month(.wide).day().weekday(.wide))
        let count = items.count + external.count
        return count == 0 ? date : "\(date), 일정 \(count)개"
    }
}

/// An event from another calendar: gray, read-only, with an import button.
private struct ExternalEventRow: View {
    let event: ExternalCalendar.Event
    let importAction: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "calendar").foregroundStyle(.gray).imageScale(.large)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).foregroundStyle(.secondary)
                Text(time + " · " + event.calendarTitle).font(.caption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            Button("가져오기", action: importAction)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("이 앱의 일정 보드로 가져오기 (잡무에 저장)")
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var time: String {
        event.isAllDay ? "종일" : event.start.formatted(date: .omitted, time: .shortened) + "–" + event.end.formatted(date: .omitted, time: .shortened)
    }
}
