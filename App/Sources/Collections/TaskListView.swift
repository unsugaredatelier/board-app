import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// Every task from every board, kept in its board tree (category › board › sub-board › task).
struct TaskListView: View {
    let actions: BoardActions

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @Query(sort: [SortDescriptor(\Board.sortIndex), SortDescriptor(\Board.createdAt)]) private var boards: [Board]

    @AppStorage("tasks.filter") private var filter: TaskDateFilter = .all
    @AppStorage("tasks.hideCompleted") private var hideCompleted = true
    @AppStorage("tasks.includeArchives") private var includeArchives = false
    @State private var selection: UUID?
    @State private var quickText = ""
    @State private var inspectorOpen = false

    private var store: BoardStore { BoardStore(context: context) }
    private var query: TaskQuery { TaskQuery(dateFilter: filter, hideCompleted: hideCompleted, includeArchives: includeArchives) }

    var body: some View {
        let rows = flattenedRows()
        List(selection: $selection) {
            Section {
                quickAdd
            }
            if rows.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: "checkmark.circle", description: Text("태스크는 보드 캔버스나 위 칸에서 만들 수 있어요."))
                    .listRowBackground(Color.clear)
            }
            ForEach(BoardCategory.allCases) { category in
                let categoryRows = rows.filter { $0.category == category }
                if !categoryRows.isEmpty {
                    Section {
                        ForEach(categoryRows) { row in
                            rowView(row)
                        }
                    } header: {
                        Label(category.displayName, systemImage: category.symbol)
                            .foregroundStyle(category.tint)
                    }
                }
            }
        }
        // The filter sits above the list, not in the toolbar: a segmented control in the
        // split view's toolbar could leave the whole screen blank on iPad.
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("기간", selection: $filter) {
                Text("전체").tag(TaskDateFilter.all)
                Text("오늘").tag(TaskDateFilter.today)
                Text("이번 주").tag(TaskDateFilter.thisWeek)
                Text("기한 지남").tag(TaskDateFilter.overdue)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 480)
            .padding(.horizontal, metrics.spacing.m)
            .padding(.vertical, metrics.spacing.s)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
        .navigationTitle("태스크")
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
                } else {
                    ContentUnavailableView("태스크를 선택하세요", systemImage: "checklist")
                }
            }
            .inspectorColumnWidth(min: 280, ideal: max(metrics.panelWidth, 300), max: 420)
        }
        .onChange(of: selection) { _, new in
            inspectorOpen = new.map { id in boards.contains { $0.id == id && $0.role.isSchedule } } ?? false
        }
        .animation(.snappy, value: filter)
        .animation(.snappy, value: hideCompleted)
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

    struct Row: Identifiable {
        let board: Board
        let depth: Int
        let category: BoardCategory
        var id: UUID { board.id }
    }

    /// Board tree pruned to matching tasks, flattened with depth for indentation.
    private func flattenedRows() -> [Row] {
        let now = Date()
        var rows: [Row] = []
        for category in BoardCategory.allCases {
            let roots = boards.filter { $0.parent == nil && $0.rootCategory == category }
            let entries = TreeFilter.prune(roots) { $0.role == .task && query.matches($0, category: category, now: now) }
            func walk(_ entry: TreeEntry<Board>, _ depth: Int) {
                rows.append(Row(board: entry.node, depth: depth, category: category))
                entry.children.forEach { walk($0, depth + 1) }
            }
            entries.forEach { walk($0, 0) }
        }
        return rows
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        if row.board.role == .task {
            ScheduleRow(board: row.board, indent: row.depth, toggle: actions.toggleTask)
                .tag(row.board.id)
                .contextMenu { menu(row.board) }
                .onTapGesture(count: 2) { actions.select(row.board.id) }
                .simultaneousGesture(TapGesture().onEnded { selection = row.board.id })
        } else {
            // A board on the way to a task: shows where the task lives.
            Label(row.board.displayTitle, systemImage: row.board.role == .event ? "calendar" : "square.on.square")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.leading, CGFloat(row.depth) * metrics.spacing.l)
                .selectionDisabled()
                .onTapGesture(count: 2) { actions.select(row.board.id) }
        }
    }

    @ViewBuilder
    private func menu(_ task: Board) -> some View {
        Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(task.id) }
        Button("이동…", systemImage: "folder") { actions.move(task) }
        Divider()
        Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(task) }
    }

    /// New tasks from here go to 잡무 (every record lives in some board).
    private var quickAdd: some View {
        HStack {
            Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor).imageScale(.large)
            TextField("잡무에 태스크 추가", text: $quickText)
                .textFieldStyle(.plain)
                .onSubmit(addQuick)
        }
    }

    private func addQuick() {
        let title = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let task = try? store.createFromCollection(title: title, role: .task) else { return }
        let cal = Calendar.current
        switch filter {
        case .today, .overdue: task.dueDate = cal.startOfDay(for: .now)
        case .thisWeek: task.dueDate = cal.startOfDay(for: .now)
        case .all: break
        }
        try? store.save()
        quickText = ""
    }
}

