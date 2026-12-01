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
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)!.start
    @State private var selectedDay = Calendar.current.startOfDay(for: .now)
    @State private var selection: UUID?
    @State private var inspectorOpen = false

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
        Group {
            if sizeClass == .compact {
                ScrollView {
                    VStack(spacing: metrics.spacing.l) {
                        MonthGrid(days: grid, month: month, selectedDay: $selectedDay, items: items, compact: true)
                        agenda(items).padding(.horizontal, metrics.spacing.l)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    MonthGrid(days: grid, month: month, selectedDay: $selectedDay, items: items, compact: false)
                        .padding(metrics.spacing.m)
                    Divider()
                    ScrollView { agenda(items).padding(metrics.spacing.l) }
                        .frame(width: max(metrics.panelWidth, 300))
                }
            }
        }
        .navigationTitle(month.formatted(.dateTime.year().month(.wide)))
        .toolbar { toolbar }
        .inspector(isPresented: $inspectorOpen) {
            if let id = selection, let item = schedule.first(where: { $0.id == id }) {
                Form { ScheduleInspector(board: item, actions: actions) }
                    .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
            }
        }
        .onChange(of: selection) { _, new in inspectorOpen = new != nil }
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
            } label: {
                Label("보기 옵션", systemImage: "line.3.horizontal.decrease.circle")
            }
            Button("새 일정", systemImage: "plus") { addEvent() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
    }

    // MARK: Agenda

    private func agenda(_ items: [Board]) -> some View {
        let dayItems = items.filter { occurs($0, on: selectedDay) }
            .sorted { sortDate($0) < sortDate($1) }
        return VStack(alignment: .leading, spacing: metrics.spacing.m) {
            Text(selectedDay.formatted(.dateTime.month(.wide).day().weekday(.wide)))
                .font(.title3.weight(.semibold))
            if dayItems.isEmpty {
                Text("일정이 없어요")
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, metrics.spacing.l)
            }
            ForEach(dayItems) { item in
                VStack(alignment: .leading, spacing: 2) {
                    ScheduleRow(board: item, toggle: actions.toggleTask)
                    Text(item.breadcrumb)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .padding(.leading, 30)
                }
                .padding(.horizontal, metrics.spacing.s)
                .background(selection == item.id ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .onTapGesture(count: 2) { actions.select(item.id) }
                .onTapGesture { selection = item.id }
                .contextMenu {
                    Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(item.id) }
                    Button("이동…", systemImage: "folder") { actions.move(item) }
                    Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(item) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    /// Six weeks starting on the week that contains the 1st.
    private func monthDays() -> [Date] {
        let firstWeek = calendar.dateInterval(of: .weekOfYear, for: month)?.start ?? month
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: firstWeek) }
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
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(days, id: \.self) { day in
                    DayCell(
                        day: day,
                        inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
                        isSelected: calendar.isDate(day, inSameDayAs: selectedDay),
                        items: items.filter { CalendarView.occurs($0, on: day, calendar: calendar) },
                        compact: compact
                    )
                    .onTapGesture { selectedDay = calendar.startOfDay(for: day) }
                }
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
    let compact: Bool

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        VStack(alignment: compact ? .center : .leading, spacing: 3) {
            Text(day.formatted(.dateTime.day()))
                .font(.callout.weight(isToday ? .bold : .regular))
                .foregroundStyle(isToday ? Color.white : (inMonth ? Color.primary : Color.secondary.opacity(0.5)))
                .frame(width: 28, height: 28)
                .background(isToday ? Color.accentColor : .clear, in: Circle())
            if compact {
                HStack(spacing: 3) {
                    ForEach(items.prefix(3)) { item in
                        Circle().fill(item.category?.tint ?? .secondary).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 6)
            } else {
                ForEach(items.prefix(3)) { item in
                    Text(item.displayTitle)
                        .font(.caption2.weight(.medium))
                        .lineLimit(1)
                        .strikethrough(item.isCompleted)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background((item.category?.tint ?? .gray).opacity(item.role == .event ? 0.22 : 0.1), in: RoundedRectangle(cornerRadius: 4))
                }
                if items.count > 3 {
                    Text("+\(items.count - 3)").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, minHeight: compact ? 46 : 96, alignment: .top)
        .background(isSelected ? Color.accentColor.opacity(0.1) : .clear)
        .overlay(alignment: .top) { if !compact { Divider() } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
