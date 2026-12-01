import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// The side panel of a board: selected task/event, quick input, this board's tasks and events,
/// sub-board groups (collapsed), sub-boards and backlinks.
struct BoardPanel: View {
    let board: Board
    let actions: BoardActions
    @Binding var selection: UUID?

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @AppStorage("panel.showCompleted") private var showCompleted = false
    @State private var quickText = ""
    @State private var quickRole: BoardRole = .task
    @State private var openGroups: Set<UUID> = []
    @FocusState private var quickFocused: Bool

    private var store: BoardStore { BoardStore(context: context) }

    private var selectedSchedule: Board? {
        guard let id = selection else { return nil }
        return board.descendants.first { $0.id == id && $0.role.isSchedule }
    }

    /// A sub-board or document card selected on the canvas: previewed here, beside the canvas.
    private var selectedPreview: CanvasCard? {
        guard let id = selection else { return nil }
        if let child = board.children?.first(where: { $0.id == id && $0.role == .board }) { return .board(child) }
        if let item = board.items?.first(where: { $0.id == id && $0.kind == .document }) { return .item(item) }
        return nil
    }

    var body: some View {
        let panel = Panel.contents(for: board, hideCompleted: !showCompleted)
        List {
            if let selected = selectedSchedule {
                Section("미리보기") {
                    ScheduleInspector(board: selected, actions: actions)
                        .padding(.vertical, metrics.spacing.xs)
                }
            } else if let preview = selectedPreview {
                Section("미리보기") {
                    CardPreview(card: preview, actions: actions)
                        .padding(.vertical, metrics.spacing.xs)
                }
            }

            Section {
                quickInput
            }

            Section {
                if panel.own.isEmpty {
                    Text("이 보드에 태스크나 일정이 없어요")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(panel.own) { item in
                    row(item)
                }
            } header: {
                HStack {
                    Text("이 보드")
                    Spacer()
                    Button(showCompleted ? "완료 숨기기" : "완료 보기") {
                        withAnimation { showCompleted.toggle() }
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
            }

            let subs = board.subBoards
            if !subs.isEmpty {
                // One list of sub-boards. A row opens the board; its count expands the tasks inside.
                Section("하위 보드") {
                    ForEach(subs) { sub in
                        let items = panel.groups.first { $0.board.id == sub.id }?.items ?? []
                        if items.isEmpty {
                            subBoardLabel(sub, count: nil)
                        } else {
                            DisclosureGroup(isExpanded: groupBinding(sub.id)) {
                                ForEach(items) { item in row(item, relativeTo: sub) }
                            } label: {
                                subBoardLabel(sub, count: items.count)
                            }
                        }
                    }
                }
            }

            let backlinks = LinkCache.shared.backlinks(to: board, in: context)
            if !backlinks.isEmpty {
                Section("이 보드를 링크한 곳") {
                    ForEach(backlinks) { source in
                        Button { actions.select(source.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(source.displayTitle, systemImage: "link")
                                Text(source.breadcrumb).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        #if os(macOS)
        .listStyle(.sidebar)
        #else
        .listStyle(.insetGrouped)
        #endif
        .animation(.snappy, value: showCompleted)
    }

    private func row(_ item: Board, relativeTo base: Board? = nil) -> some View {
        let indent = max(0, item.depth - (base ?? board).depth - 1)
        return ScheduleRow(board: item, indent: indent, toggle: actions.toggleTask)
            .listRowBackground(selection == item.id ? Color.accentColor.opacity(0.12) : nil)
            .onTapGesture(count: 2) { actions.select(item.id) }
            .simultaneousGesture(TapGesture().onEnded { selection = item.id })
            .contextMenu {
                Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(item.id) }
                Button("이름 변경", systemImage: "pencil") { actions.rename(item) }
                Button("이동…", systemImage: "folder") { actions.move(item) }
                Divider()
                Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(item) }
            }
    }

    private func subBoardLabel(_ sub: Board, count: Int?) -> some View {
        Button { actions.select(sub.id) } label: {
            HStack {
                Label {
                    Text(sub.displayTitle).foregroundStyle(.primary)
                } icon: {
                    Image(systemName: sub.subBoards.isEmpty ? "square.on.square" : "square.on.square.fill")
                        .foregroundStyle(board.category?.tint ?? .secondary)
                }
                Spacer()
                if let count {
                    Text("\(count)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(count.map { "태스크·일정 \($0)개" } ?? "")
    }

    private var quickInput: some View {
        HStack(spacing: metrics.spacing.s) {
            Menu {
                Picker("종류", selection: $quickRole) {
                    Label("태스크", systemImage: "checkmark.circle").tag(BoardRole.task)
                    Label("일정", systemImage: "calendar").tag(BoardRole.event)
                }
            } label: {
                Image(systemName: quickRole == .task ? "checkmark.circle" : "calendar")
                    .imageScale(.large)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel(quickRole == .task ? "태스크로 추가 중, 바꾸기" : "일정으로 추가 중, 바꾸기")
            TextField(quickRole == .task ? "태스크 추가" : "일정 추가", text: $quickText)
                .textFieldStyle(.plain)
                .focused($quickFocused)
                .onSubmit(addQuick)
                .submitLabel(.done)
            if !quickText.isEmpty {
                Button("추가", systemImage: "arrow.up.circle.fill", action: addQuick)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .imageScale(.large)
            }
        }
    }

    /// Goes to the board's "미배치" tray; drag it onto the canvas whenever.
    private func addQuick() {
        let title = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let item = store.createChild(title: title, in: board, role: quickRole)
        if quickRole == .event {
            let start = Calendar.current.nextDate(after: .now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .now
            item.startDate = start
            item.endDate = start.addingTimeInterval(3600)
        }
        try? store.save()
        quickText = ""
        quickFocused = true
    }

    private func groupBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { openGroups.contains(id) }, set: { if $0 { openGroups.insert(id) } else { openGroups.remove(id) } })
    }
}

/// Preview of a sub-board or document card selected on the canvas, with a way in.
private struct CardPreview: View {
    let card: CanvasCard
    let actions: BoardActions
    @Environment(\.metrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.s) {
            switch card {
            case .board(let board):
                Label(board.displayTitle, systemImage: "square.on.square")
                    .font(.headline)
                let open = board.treeChildren.filter { $0.role == .task && !$0.isCompleted }
                if open.isEmpty && (board.items ?? []).isEmpty && (board.children ?? []).isEmpty {
                    Text("아직 비어 있어요").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(open.prefix(5)) { task in
                    Label(task.displayTitle, systemImage: "circle").font(.callout).foregroundStyle(.secondary)
                }
                Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(board.id) }
                    .buttonStyle(.bordered)
            case .item(let item):
                Label(item.markdown.firstLine ?? "문서", systemImage: "doc.richtext")
                    .font(.headline)
                    .lineLimit(2)
                if item.markdown.isEmpty {
                    Text("아직 비어 있어요").font(.callout).foregroundStyle(.secondary)
                } else {
                    MarkdownText(markdown: String(item.markdown.prefix(600)), baseSize: 14)
                        .lineLimit(12)
                }
                Text("두 번 눌러 문서 열기").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
