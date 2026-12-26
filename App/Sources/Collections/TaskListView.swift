import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// Keep both choices visible even when the list is empty.
struct TaskGroupingPicker: View {
    @Binding var byBoard: Bool

    var body: some View {
        Picker("묶어 보기", selection: $byBoard) {
            Text("날짜별").tag(false)
            Text("보드별").tag(true)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .accessibilityIdentifier("tasks.grouping")
    }
}

/// Which due dates to show; the same four choices on every device.
struct TaskPeriodPicker: View {
    @Binding var filter: TaskDateFilter

    var body: some View {
        Picker("기간", selection: $filter) {
            Text("전체").tag(TaskDateFilter.all)
            Text("오늘").tag(TaskDateFilter.today)
            Text("이번 주").tag(TaskDateFilter.thisWeek)
            Text("기한 지남").tag(TaskDateFilter.overdue)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .accessibilityIdentifier("tasks.period")
    }
}

struct TaskListView: View {
    let actions: BoardActions

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @Query(sort: [SortDescriptor(\Board.sortIndex), SortDescriptor(\Board.createdAt)]) private var boards: [Board]

    @AppStorage("tasks.filter") private var filter: TaskDateFilter = .all
    @AppStorage("tasks.hideCompleted") private var hideCompleted = true
    @AppStorage("tasks.includeArchives") private var includeArchives = false
    @AffiliationLens private var lens
    @State private var byBoard = false
    @State private var selection: UUID?
    @State private var quickText = ""
    @State private var pendingQuick = false
    @State private var creationError: String?
    @State private var inspectorOpen = false
    @FocusState private var quickFocused: Bool

    private var store: BoardStore { BoardStore(context: context) }
    private var query: TaskQuery { TaskQuery(dateFilter: filter, hideCompleted: hideCompleted, includeArchives: includeArchives) }

    var body: some View {
        let now = Date.now
        let rows = byBoard ? flattenedRows(now: now) : []
        let dates = byBoard ? [] : dateSections(now: now)
        List(selection: $selection) {
            quickAdd
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            if rows.isEmpty && dates.isEmpty {
                EmptyNote(title: emptyTitle, message: "보드 캔버스나 위 칸에서 태스크를 만들 수 있어요.")
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            HiddenOverdueNote(boards: boards)
                .listRowInsets(rowInsets)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            if byBoard {
                boardSections(rows)
            } else {
                ForEach(dates) { group in
                    Section {
                        SectionLabel(text: group.title, trailing: String(group.tasks.count))
                            .padding(.top, metrics.spacing.l)
                            .listRowInsets(rowInsets)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                        ForEach(group.tasks) { task in
                            lineView(Line(id: task.id, kind: .task(task), indent: 0))
                        }
                    }
                    .listSectionSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .tint(Palette.ink)
        // The filter sits above the list, not in the toolbar: a segmented control in the
        // split view's toolbar could leave the whole screen blank on iPad.
        .safeAreaInset(edge: .top, spacing: 0) {
            header
        }
        .frame(maxWidth: metrics.column)
        .frame(maxWidth: .infinity)
        .background(Palette.paper)
        .navigationTitle("태스크")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Toggle("완료 숨기기", isOn: $hideCompleted)
                    Toggle("Archives 포함", isOn: $includeArchives)
                } label: {
                    Label("보기 옵션", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .inspector(isPresented: $inspectorOpen) {
            Group {
                if let id = selection, let task = boards.first(where: { $0.id == id }) {
                    Form { ScheduleInspector(board: task, actions: actions) }
                        .scrollContentBackground(.hidden)
                        .background(Palette.surface)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        EmptyNote(title: "태스크를 선택하세요")
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Palette.surface)
                }
            }
            .presentationDetents([.medium, .large])
            .inspectorColumnWidth(min: 280, ideal: max(metrics.panelWidth, 300), max: 420)
        }
        .onChange(of: inspectorOpen) { _, open in if !open { selection = nil } }
        .onChange(of: selection) { _, new in
            inspectorOpen = new.map { id in boards.contains { $0.id == id && $0.role.isSchedule } } ?? false
        }
        .alert("태스크를 만들지 못했어요", isPresented: Binding(get: { creationError != nil }, set: { if !$0 { creationError = nil } })) {
            Button("확인", role: .cancel) {}
        } message: { Text(creationError ?? "") }
        .animation(Motion.standard, value: filter)
        .animation(Motion.standard, value: hideCompleted)
    }

    private var rowInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: metrics.margin, bottom: 0, trailing: metrics.margin)
    }

    // MARK: Header

    /// `display` title with today/overdue summary on its baseline, then the date filter.
    private var taskHeading: some View {
        Text("태스크").typed(.display).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.m) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
                    taskHeading.fixedSize()
                    Spacer(minLength: 0)
                    summary.fixedSize()
                }
                VStack(alignment: .leading, spacing: metrics.spacing.xs) {
                    taskHeading
                    summary
                }
            }
            HStack(spacing: metrics.spacing.m) {
                TaskGroupingPicker(byBoard: $byBoard)
                    .frame(maxWidth: 240, alignment: .leading)
                AffiliationMenu()
            }
            TaskPeriodPicker(filter: $filter)
            .frame(maxWidth: 480, alignment: .leading)
        }
        .padding(.horizontal, metrics.margin)
        .padding(.top, metrics.spacing.l)
        .padding(.bottom, metrics.spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.paper)
    }

    /// "오늘 3 · 지남 1", the overdue number in accent. Archives are left out unless shown.
    private var summary: some View {
        let now = Date()
        let open = boards.filter { board in
            board.role == .task && !board.isCompleted && lens.shows(board)
                && (includeArchives || board.category?.isHiddenByDefault != true)
        }
        let overdue = open.filter { TaskQuery.isOverdue($0, now: now) }.count
        let today = open.filter { task in
            guard let due = task.dueDate else { return false }
            return Calendar.current.isDate(due, inSameDayAs: now) && !TaskQuery.isOverdue(task, now: now)
        }.count
        let spoken: String = overdue > 0 ? "오늘 \(today)개, 기한 지남 \(overdue)개" : "오늘 \(today)개"
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("오늘 \(today)").foregroundStyle(Palette.ink2)
            if overdue > 0 {
                Text(" · 지남 ").foregroundStyle(Palette.ink2)
                Text("\(overdue)").foregroundStyle(Palette.accent)
            }
        }
        .typed(.meta)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var emptyTitle: String {
        switch filter {
        case .all: "할 일이 없어요"
        case .today: "오늘 할 일이 없어요"
        case .thisWeek: "이번 주 할 일이 없어요"
        case .overdue: "기한 지난 일이 없어요"
        }
    }

    // MARK: Rows

    @ViewBuilder private func boardSections(_ rows: [Row]) -> some View {
        ForEach(BoardCategory.allCases) { category in
            let categoryRows = rows.filter { $0.category == category }
            if !categoryRows.isEmpty {
                Section {
                    SectionLabel(text: category.displayName, index: category == .inbox ? nil : category.index,
                                 trailing: "\(categoryRows.filter { $0.board.role == .task }.count)")
                        .padding(.top, metrics.spacing.xl)
                        .padding(.bottom, metrics.spacing.xs)
                        .listRowInsets(rowInsets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    ForEach(lines(categoryRows)) { line in
                        lineView(line)
                    }
                }
                .listSectionSeparator(.hidden)
            }
        }
    }

    private struct DayGroup: Identifiable {
        let id: Date?
        let title: String
        let tasks: [Board]
    }

    private func dateSections(now: Date) -> [DayGroup] {
        let calendar = Calendar.current
        let matches = boards.filter {
            $0.role == .task && query.matches($0, category: $0.category, now: now) && lens.shows($0)
        }
        let groups = Dictionary(grouping: matches) { task in
            task.dueDate.map { calendar.startOfDay(for: $0) }
        }
        return groups.keys.sorted { ($0 ?? .distantFuture) < ($1 ?? .distantFuture) }.map { day in
            let title: String
            if let day {
                if calendar.isDate(day, inSameDayAs: now) { title = "오늘" }
                else if calendar.isDateInTomorrow(day) { title = "내일" }
                else { title = day.formatted(.dateTime.year().month().day().weekday()) }
            } else { title = "날짜 없음" }
            let tasks = (groups[day] ?? []).sorted {
                ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture)
            }
            return DayGroup(id: day, title: title, tasks: tasks)
        }
    }

    struct Row: Identifiable {
        let board: Board
        let depth: Int
        let category: BoardCategory
        var id: UUID { board.id }
    }

    /// Board tree pruned to matching tasks, flattened with depth for indentation.
    private func flattenedRows(now: Date) -> [Row] {
        var rows: [Row] = []
        for category in BoardCategory.allCases {
            let roots = boards.filter { $0.parent == nil && $0.rootCategory == category }
            let entries = TreeFilter.prune(roots) { $0.role == .task && query.matches($0, category: category, now: now) && lens.shows($0) }
            func walk(_ entry: TreeEntry<Board>, _ depth: Int) {
                rows.append(Row(board: entry.node, depth: depth, category: category))
                entry.children.forEach { walk($0, depth + 1) }
            }
            entries.forEach { walk($0, 0) }
        }
        return rows
    }

    /// One line of the list: a task, or the boards on the way to it collapsed into one slash path.
    struct Line: Identifiable {
        enum Kind {
            case path(Board)
            case task(Board)
        }
        let id: UUID
        let kind: Kind
        let indent: Int
    }

    /// Consecutive board rows become one path line ("이사 준비 / 업체 비교") naming the deepest
    /// board; tasks sit under it, nested only by task depth below that board.
    private func lines(_ rows: [Row]) -> [Line] {
        var result: [Line] = []
        var pendingPath: Row?
        var base = -1
        for row in rows {
            if row.board.role == .task {
                if let path = pendingPath {
                    result.append(Line(id: path.board.id, kind: .path(path.board), indent: 0))
                    base = path.depth
                    pendingPath = nil
                }
                result.append(Line(id: row.board.id, kind: .task(row.board), indent: max(0, row.depth - base - 1)))
            } else {
                pendingPath = row
            }
        }
        if let path = pendingPath {
            result.append(Line(id: path.board.id, kind: .path(path.board), indent: 0))
        }
        return result
    }

    @ViewBuilder
    private func lineView(_ line: Line) -> some View {
        switch line.kind {
        case .task(let task):
            // Only the title and date select the task: checking the box must not also open its
            // details (on iPhone that popped a full-height sheet over the list after every check).
            TaskLine(task: task, indent: line.indent, toggle: actions.toggleTask) { selection = task.id }
                .listRowInsets(rowInsets)
                .listRowSeparatorTint(Palette.hairline)
                .listRowBackground(selection == task.id && DeviceClass.current != .mac ? Palette.fill : Color.clear)
                .tag(task.id)
                // On iPhone and iPad the list's own selection also fires when the checkbox is tapped.
                .selectionDisabled(DeviceClass.current != .mac)
                .contextMenu { menu(task) }
                .onTapGesture(count: 2) { actions.select(task.id) }
        case .path(let board):
            // The boards on the way to a task: shows where the task lives.
            Text(pathText(board))
                .typed(.meta)
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
                .truncationMode(.head)
                .padding(.top, metrics.spacing.m)
                .padding(.bottom, metrics.spacing.xxs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .listRowInsets(rowInsets)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .selectionDisabled()
                .onTapGesture(count: 2) { actions.select(board.id) }
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// "이사 준비 / 업체 비교": from the top of the category down to this board.
    private func pathText(_ board: Board) -> String {
        (board.ancestors.reversed() + [board]).map(\.displayTitle).joined(separator: " / ")
    }

    @ViewBuilder
    private func menu(_ task: Board) -> some View {
        Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(task.id) }
        Button("이동…", systemImage: "folder") { actions.move(task) }
        Button("소속…", systemImage: "building.2") { actions.changeAffiliation(task) }
        Divider()
        Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(task) }
    }

    /// New tasks from here wait unsorted in the inbox.
    private var quickAdd: some View {
        HStack(spacing: metrics.spacing.m) {
            Image(systemName: "plus")
                .imageScale(.small)
                .foregroundStyle(Palette.ink3)
                .frame(width: metrics.minHitTarget)
                .accessibilityHidden(true)
            TextField("수집함에 태스크 추가", text: $quickText)
                .textFieldStyle(.plain)
                .typed(.row)
                .foregroundStyle(Palette.ink)
                .disabled(pendingQuick)
                .onChange(of: SaveStatus.shared.issue) { _, issue in
                    if issue == nil && pendingQuick {
                        pendingQuick = false
                        quickText = ""
                    }
                }
                .focused($quickFocused)
                .onSubmit(addQuick)
                .submitLabel(.done)
            if !pendingQuick && !quickText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("추가", action: addQuick)
                    .buttonStyle(.text(Palette.accent))
                    .frame(minHeight: metrics.minHitTarget)
            }
        }
        .padding(.horizontal, metrics.margin)
        .frame(minHeight: metrics.listRowHeight)
        .overlay(alignment: .bottom) {
            Hairline(color: quickFocused ? Palette.ink : Palette.hairline)
                .padding(.horizontal, metrics.margin)
        }
    }

    private func addQuick() {
        let title = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pendingQuick, !title.isEmpty else { return }
        let task: Board
        do { task = try store.createFromCollection(title: title, role: .task) }
        catch { creationError = error.localizedDescription; return }
        store.setAffiliations(lens.scope.map { [$0] }, for: task)
        let cal = Calendar.current
        switch filter {
        case .today, .overdue: task.dueDate = cal.startOfDay(for: .now)
        case .thisWeek: task.dueDate = cal.startOfDay(for: .now)
        case .all: break
        }
        guard SaveStatus.shared.flush(store) else { pendingQuick = true; return }
        if filter == .overdue { filter = .today }
        quickText = ""
    }
}


/// A task in the list: checkbox, title, and a right-aligned date column. Overdue tasks get an
/// accent dot in the gutter, so titles stay aligned.
struct TaskLine: View {
    let task: Board
    var indent: Int = 0
    let toggle: (Board) -> Void
    var select: () -> Void = {}

    @Environment(\.metrics) private var metrics

    var body: some View {
        let overdue = TaskQuery.isOverdue(task)
        let date = Self.dateLabel(for: task)
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
            Button { toggle(task) } label: {
                Checkbox(done: task.isCompleted, overdue: overdue)
                    .frame(minWidth: metrics.minHitTarget, minHeight: metrics.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            .overlay(alignment: .leading) {
                if overdue {
                    Circle()
                        .fill(Palette.accent)
                        .frame(width: 4, height: 4)
                        .offset(x: -metrics.spacing.s)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(task.isCompleted ? "완료 취소" : "완료")

            HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.xs) {
                Text(task.displayTitle)
                    .typed(.row)
                    .strikethrough(task.isCompleted, color: Palette.ink4)
                    .foregroundStyle(task.isCompleted || task.title.isEmpty ? Palette.ink3 : Palette.ink)
                    .lineLimit(2)
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                if task.recurrence != nil {
                    Image(systemName: "repeat").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                        .accessibilityLabel("반복")
                }
                if task.hasActiveReminders {
                    Image(systemName: "bell").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                        .accessibilityLabel("알림")
                }
                if task.hasNotes {
                    Image(systemName: "text.alignleft").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                        .accessibilityLabel("메모 있음")
                }
            }
            Spacer(minLength: metrics.spacing.s)
            if let date {
                Text(date)
                    .typed(.meta)
                    .foregroundStyle(overdue || date.hasPrefix("오늘") ? Palette.accent : Palette.ink2)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: DeviceClass.current == .mac ? 56 : 72, alignment: .trailing)
            }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { select() })
            .accessibilityAction(named: "미리보기", select)
        }
        .padding(.leading, CGFloat(indent) * 16)
        .padding(.vertical, metrics.spacing.xs)
        .frame(minHeight: metrics.listRowHeight)
        .contentShape(Rectangle())
    }

    /// "오늘", "내일", "어제", "3일 지남", or "12.02 수" ("25.12.02 수" in another year).
    static func dateLabel(for task: Board, now: Date = .now, calendar: Calendar = .current) -> String? {
        guard let due = task.dueDate else { return nil }
        let time = task.hasDueTime ? " " + due.formatted(date: .omitted, time: .shortened) : ""
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day ?? 0
        switch days {
        case 0: return "오늘" + time
        case 1: return "내일" + time
        case -1: return "어제"
        case ..<(-1): return "\(-days)일 지남"
        default:
            let c = calendar.dateComponents([.year, .month, .day, .weekday], from: due)
            let symbols = calendar.shortWeekdaySymbols
            let weekday = c.weekday.flatMap { symbols.indices.contains($0 - 1) ? symbols[$0 - 1] : nil } ?? ""
            let sameYear = c.year == calendar.component(.year, from: now)
            let year = sameYear ? "" : String(format: "%02d.", (c.year ?? 0) % 100)
            return year + String(format: "%02d.%02d", c.month ?? 0, c.day ?? 0) + " " + weekday
        }
    }
}
