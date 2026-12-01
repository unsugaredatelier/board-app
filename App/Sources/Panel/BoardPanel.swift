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

    var body: some View {
        let panel = Panel.contents(for: board, hideCompleted: !showCompleted)
        List {
            if let selected = selectedSchedule {
                Section("미리보기") {
                    ScheduleInspector(board: selected, actions: actions)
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
                        .foregroundStyle(.tertiary)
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

            if !panel.groups.isEmpty {
                Section("하위 보드의 태스크·일정") {
                    ForEach(panel.groups, id: \.board.id) { group in
                        DisclosureGroup(isExpanded: groupBinding(group.board.id)) {
                            ForEach(group.items) { item in row(item, relativeTo: group.board) }
                        } label: {
                            Label {
                                HStack {
                                    Text(group.board.displayTitle)
                                    Spacer()
                                    Text("\(group.items.count)").foregroundStyle(.secondary).monospacedDigit()
                                }
                            } icon: {
                                Image(systemName: "square.on.square").foregroundStyle(board.category?.tint ?? .secondary)
                            }
                        }
                    }
                }
            }

            let subs = board.subBoards
            if !subs.isEmpty {
                Section("하위 보드") {
                    ForEach(subs) { sub in
                        Button { actions.select(sub.id) } label: {
                            Label(sub.displayTitle, systemImage: "square.on.square")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            let backlinks = (try? store.backlinks(to: board)) ?? []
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
            .onTapGesture { selection = item.id }
            .contextMenu {
                Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(item.id) }
                Button("이름 변경", systemImage: "pencil") { actions.rename(item) }
                Button("이동…", systemImage: "folder") { actions.move(item) }
                Divider()
                Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(item) }
            }
    }

    private var quickInput: some View {
        HStack(spacing: metrics.spacing.s) {
            Picker("종류", selection: $quickRole) {
                Image(systemName: "checkmark.circle").tag(BoardRole.task)
                Image(systemName: "calendar").tag(BoardRole.event)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            TextField(quickRole == .task ? "태스크 빠르게 추가" : "일정 빠르게 추가", text: $quickText)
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
