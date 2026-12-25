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
    @State private var pendingQuick = false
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
            if DeviceClass.current == .phone, SaveStatus.shared.issue != nil {
                SaveNotice().listRowInsets(EdgeInsets())
            }
            if let selected = selectedSchedule {
                Section {
                    sectionHeader("미리보기", rule: false)
                    ScheduleInspector(board: selected, actions: actions)
                        .padding(.vertical, metrics.spacing.xs)
                        .listRowInsets(rowInsets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                .listSectionSeparator(.hidden)
            } else if let preview = selectedPreview {
                Section {
                    sectionHeader("미리보기", rule: false)
                    CardPreview(card: preview, actions: actions)
                        .padding(.bottom, metrics.spacing.l)
                        .listRowInsets(rowInsets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                .listSectionSeparator(.hidden)
            }

            Section {
                quickInput
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }
            .listSectionSeparator(.hidden)

            Section {
                sectionHeader("이 보드") {
                    Button {
                        withAnimation(Motion.standard) { showCompleted.toggle() }
                    } label: {
                        Text(showCompleted ? "완료 숨기기" : "완료 보기")
                            .typed(.meta)
                            .foregroundStyle(Palette.ink2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if panel.own.isEmpty {
                    Text("이 보드에 태스크나 일정이 없어요")
                        .typed(.meta)
                        .foregroundStyle(Palette.ink3)
                        .padding(.vertical, metrics.spacing.s)
                        .listRowInsets(rowInsets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                ForEach(panel.own) { item in
                    row(item)
                }
            }
            .listSectionSeparator(.hidden)

            let subs = board.subBoards
            if !subs.isEmpty {
                // One list of sub-boards. A row opens the board; its count expands the tasks inside.
                Section {
                    sectionHeader("하위 보드")
                    ForEach(subs) { sub in
                        let items = panel.groups.first { $0.board.id == sub.id }?.items ?? []
                        subBoardLabel(sub, count: items.isEmpty ? nil : items.count)
                        if !items.isEmpty && openGroups.contains(sub.id) {
                            ForEach(items) { item in row(item, relativeTo: sub, extraIndent: 1) }
                        }
                    }
                }
                .listSectionSeparator(.hidden)
            }

            let backlinks = LinkCache.shared.backlinks(to: board, in: context)
            if !backlinks.isEmpty {
                Section {
                    sectionHeader("연결됨")
                    ForEach(backlinks) { source in
                        Button { actions.select(source.id) } label: {
                            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                                Text(source.displayTitle)
                                    .typed(.row)
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(1)
                                Text(source.breadcrumb.replacingOccurrences(of: " › ", with: " / "))
                                    .typed(.meta)
                                    .foregroundStyle(Palette.ink3)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(.vertical, metrics.rowVerticalPadding)
                            .frame(maxWidth: .infinity, minHeight: metrics.listRowHeight, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(rowInsets)
                        .listRowSeparatorTint(Palette.hairline)
                        .listRowBackground(Color.clear)
                    }
                }
                .listSectionSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Palette.surface)
        .environment(\.defaultMinListRowHeight, 1)
        .tint(Palette.ink)
        .animation(Motion.standard, value: showCompleted)
        .animation(Motion.standard, value: openGroups)
    }

    /// Horizontal inset of every row: `s4` from the panel edge.
    private var rowInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: metrics.spacing.l, bottom: 0, trailing: metrics.spacing.l)
    }

    /// Swiss section rule (1pt, full panel width) above a tracked label, with an optional trailing control.
    private func sectionHeader<Trailing: View>(_ title: String, rule: Bool = true, @ViewBuilder trailing: () -> Trailing) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.s) {
            if rule {
                Rectangle().fill(Palette.hairlineStrong).frame(height: 1)
            }
            HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
                Text(title)
                    .typed(.label)
                    .tracking(title.isHangul ? 0.3 : 0)
                    .foregroundStyle(Palette.ink3)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                trailing()
            }
            .padding(.horizontal, metrics.spacing.l)
        }
        .padding(.top, rule ? metrics.spacing.xl : metrics.spacing.l)
        .padding(.bottom, metrics.spacing.s)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func sectionHeader(_ title: String, rule: Bool = true) -> some View {
        sectionHeader(title, rule: rule) { EmptyView() }
    }

    private func row(_ item: Board, relativeTo base: Board? = nil, extraIndent: Int = 0) -> some View {
        let indent = max(0, item.depth - (base ?? board).depth - 1) + extraIndent
        let markColumn = metrics.minHitTarget
        return ScheduleRow(board: item, indent: min(indent, 4), toggle: actions.toggleTask,
                           preview: { selection = item.id }, open: { actions.select(item.id) })
            .alignmentGuide(.listRowSeparatorLeading) { _ in CGFloat(min(indent, 4)) * 16 + markColumn + metrics.spacing.m }
            .listRowInsets(rowInsets)
            .listRowSeparatorTint(Palette.hairline)
            .listRowBackground(selection == item.id ? Palette.fill : Color.clear)
            .contextMenu {
                Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(item.id) }
                Button("이름 변경", systemImage: "pencil") { actions.rename(item) }
                Button("이동…", systemImage: "folder") { actions.move(item) }
                Divider()
                Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(item) }
            }
    }

    /// Board title opens the board; the trailing count + chevron expands its tasks and events.
    private func subBoardLabel(_ sub: Board, count: Int?) -> some View {
        let open = openGroups.contains(sub.id)
        return HStack(spacing: metrics.spacing.s) {
            Button { actions.select(sub.id) } label: {
                Text(sub.displayTitle)
                    .typed(.row)
                    .foregroundStyle(sub.title.isEmpty ? Palette.ink3 : Palette.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: metrics.listRowHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(count.map { "태스크·일정 \($0)개" } ?? "")
            if let count {
                Button {
                    withAnimation(Motion.standard) {
                        if open { openGroups.remove(sub.id) } else { openGroups.insert(sub.id) }
                    }
                } label: {
                    HStack(spacing: metrics.spacing.xs) {
                        Text("\(count)").typed(.index).foregroundStyle(Palette.ink3)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Palette.ink4)
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .frame(minWidth: metrics.minHitTarget, minHeight: metrics.listRowHeight, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(sub.displayTitle) 태스크·일정 \(count)개")
                .accessibilityValue(open ? "펼침" : "접힘")
                .accessibilityHint(open ? "접기" : "펼치기")
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.ink4)
                    .accessibilityHidden(true)
            }
        }
        .listRowInsets(rowInsets)
        .listRowSeparatorTint(Palette.hairline)
        .listRowBackground(Color.clear)
    }

    /// One line, no box: `태스크 | 일정` toggle, then the field, with a pixel rule beneath.
    private var quickInput: some View {
        HStack(spacing: metrics.spacing.m) {
            #if os(macOS)
            Picker("추가 유형", selection: $quickRole) {
                Text("태스크").tag(BoardRole.task)
                Text("일정").tag(BoardRole.event)
            }.labelsHidden().pickerStyle(.menu).fixedSize().help("태스크 또는 일정 선택")
            #else
            HStack(spacing: metrics.spacing.xs) {
                roleToggle("태스크", .task)
                Text("|").typed(.meta).foregroundStyle(Palette.ink4).accessibilityHidden(true)
                roleToggle("일정", .event)
            }
            .fixedSize()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(quickRole == .task ? "태스크로 추가 중, 바꾸기" : "일정으로 추가 중, 바꾸기")
            #endif
            TextField(quickRole == .task ? "태스크 추가" : "일정 추가", text: $quickText)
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
            }
        }
        .padding(.horizontal, metrics.spacing.l)
        .frame(minHeight: metrics.listRowHeight)
        .overlay(alignment: .bottom) { Hairline(color: quickFocused ? Palette.ink : Palette.hairline) }
        .listRowBackground(Color.clear)
    }

    private func roleToggle(_ title: String, _ role: BoardRole) -> some View {
        let active = quickRole == role
        return Button {
            withAnimation(Motion.quick) { quickRole = role }
        } label: {
            Text(title)
                .typed(.meta)
                .foregroundStyle(active ? Palette.ink : Palette.ink3)
                .frame(minHeight: metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// Goes to the board's "미배치" tray; drag it onto the canvas whenever.
    private func addQuick() {
        let title = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pendingQuick, !title.isEmpty else { return }
        let item = store.createChild(title: title, in: board, role: quickRole)
        if quickRole == .event {
            let start = EventTiming.suggestedStart()
            item.startDate = start
            item.endDate = start.addingTimeInterval(3600)
        }
        guard SaveStatus.shared.flush(store) else { pendingQuick = true; return }
        quickText = ""
        quickFocused = true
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
                Text(board.displayTitle)
                    .typed(.title)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                let open = board.treeChildren.filter { $0.role == .task && !$0.isCompleted }
                if open.isEmpty && (board.items ?? []).isEmpty && (board.children ?? []).isEmpty {
                    Text("아직 비어 있어요").typed(.meta).foregroundStyle(Palette.ink3)
                }
                ForEach(open.prefix(5)) { task in
                    HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
                        Checkbox(done: false, overdue: TaskQuery.isOverdue(task), size: 12)
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                        Text(task.displayTitle).typed(.row).foregroundStyle(Palette.ink2).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
                Button("보드 열기") { actions.select(board.id) }
                    .buttonStyle(.text(Palette.accent))
                    .padding(.top, metrics.spacing.xs)
            case .item(let item):
                Text(item.markdown.firstLine ?? "문서")
                    .typed(.title)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                if item.markdown.isEmpty {
                    Text("아직 비어 있어요").typed(.meta).foregroundStyle(Palette.ink3)
                } else {
                    MarkdownText(markdown: String(item.markdown.prefix(600)), baseSize: 14)
                        .lineLimit(12)
                }
                Text("두 번 눌러 문서 열기").typed(.caption).foregroundStyle(Palette.ink3)
            }
            Rectangle().fill(Palette.hairlineStrong).frame(height: 1).padding(.top, metrics.spacing.s)
        }
    }
}
