import SwiftUI
import SwiftData
import BoardCore
import BoardData

struct Sidebar: View {
    let boards: [Board]
    @Binding var selection: Destination?
    @Binding var expanded: Set<UUID>
    let actions: BoardActions

    @Environment(SyncMonitor.self) private var sync
    @Environment(ChromeLayout.self) private var chrome
    @Environment(\.metrics) private var metrics
    private static let openTaskFilter: Predicate<Board> = #Predicate<Board> { board in
        board.roleRaw == "task" && board.isCompleted == false
    }
    @Query(filter: openTaskFilter) private var openTasks: [Board]

    /// Tasks due today or overdue, outside Archives.
    private var todayCount: Int {
        let query = TaskQuery(dateFilter: .today)
        return openTasks.filter { query.matches($0, category: $0.category) || TaskQuery.isOverdue($0) && $0.category != .archives }.count
    }

    var body: some View {
        List(selection: $selection) {
            Section {
                Label("태스크", systemImage: "checklist")
                    .badge(todayCount)
                    .tag(Destination.tasks)
                Label("캘린더", systemImage: "calendar")
                    .tag(Destination.calendar)
                Label("그래프", systemImage: "point.3.connected.trianglepath.dotted")
                    .tag(Destination.graph)
            }
            ForEach(BoardCategory.allCases) { category in
                let roots = boards.filter { $0.parent == nil && $0.rootCategory == category }
                Section {
                    ForEach(roots) { board in
                        SidebarNode(board: board, expanded: $expanded, actions: actions)
                    }
                    if roots.isEmpty {
                        Text("비어 있음")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                    }
                } header: {
                    CategoryHeader(category: category) { actions.newBoard(category) }
                        .dropDestination(for: String.self) { items, _ in
                            actions.drop(items, .category(category))
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("보드")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("새 보드", systemImage: "square.and.pencil") { actions.newBoard(nil) }
                    .help("새 보드 (⌘N)")
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if DeviceClass.current != .phone { chrome.sidebar = frame }
        }
        .onDisappear { chrome.sidebar = .zero }
        .safeAreaInset(edge: .bottom) {
            SyncStatusBadge(sync: sync)
                .padding(.horizontal, metrics.spacing.l)
                .padding(.vertical, metrics.spacing.s)
                .background(.bar)
        }
    }
}

private struct CategoryHeader: View {
    let category: BoardCategory
    let add: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: category.symbol)
                .foregroundStyle(category.tint)
                .imageScale(.small)
            Text(category.displayName)
            Spacer()
            Button(action: add) {
                Image(systemName: "plus")
                    .imageScale(.small)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("\(category.displayName)에 새 보드")
            .accessibilityLabel("\(category.displayName)에 새 보드")
        }
    }
}

/// One board in the sidebar, with its sub-boards nested below.
struct SidebarNode: View {
    let board: Board
    @Binding var expanded: Set<UUID>
    let actions: BoardActions

    var body: some View {
        let children = board.subBoards
        if children.isEmpty {
            row
        } else {
            DisclosureGroup(isExpanded: isExpanded) {
                ForEach(children) { child in
                    SidebarNode(board: child, expanded: $expanded, actions: actions)
                }
            } label: {
                row
            }
        }
    }

    private var isExpanded: Binding<Bool> {
        Binding(
            get: { expanded.contains(board.id) },
            set: { open in
                if open { expanded.insert(board.id) } else { expanded.remove(board.id) }
            }
        )
    }

    private var row: some View {
        Label {
            Text(board.displayTitle)
                .lineLimit(1)
                .foregroundStyle(board.title.isEmpty ? .secondary : .primary)
        } icon: {
            Image(systemName: "square.on.square")
                .foregroundStyle(board.category?.tint ?? .secondary)
        }
        .tag(Destination.board(board.id))
        .contextMenu { BoardMenuItems(board: board, actions: actions) }
        .draggable(board.id.uuidString) {
            Label(board.displayTitle, systemImage: "square.on.square")
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        }
        .dropDestination(for: String.self) { items, _ in
            actions.drop(items, .board(board))
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { actions.delete(board) } label: { Label("삭제", systemImage: "trash") }
            Button { actions.move(board) } label: { Label("이동", systemImage: "folder") }
                .tint(.indigo)
        }
    }
}

struct SyncStatusBadge: View {
    let sync: SyncMonitor

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
            Text(sync.summary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch sync.state {
        case .idle: "icloud"
        case .syncing: "arrow.triangle.2.circlepath.icloud"
        case .succeeded: "checkmark.icloud"
        case .failed: "exclamationmark.icloud"
        }
    }

    private var tint: Color {
        switch sync.state {
        case .failed: .orange
        case .succeeded: .green
        default: .secondary
        }
    }
}
