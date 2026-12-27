import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// The inbox: tasks, events and boards nobody has sorted yet. Filing one under an area or a
/// board takes it off this list. 잡무 is one of those areas, not part of the inbox.
struct InboxView: View {
    let actions: BoardActions

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics

    private static let inInbox: Predicate<Board> = #Predicate<Board> { $0.categoryRaw == "inbox" }
    private static let plainBoards: Predicate<Board> = #Predicate<Board> { $0.roleRaw == "board" }
    @Query(filter: inInbox, sort: [SortDescriptor(\Board.createdAt, order: .reverse)]) private var inbox: [Board]
    @Query(filter: plainBoards, sort: [SortDescriptor(\Board.sortIndex), SortDescriptor(\Board.createdAt)]) private var boards: [Board]

    private struct Filed {
        let token = UUID()
        let id: UUID
        /// The affiliation it had in the inbox, to put back.
        let affiliations: String?
        let message: String
    }

    @AffiliationLens private var lens
    @State private var selection: UUID?
    @State private var picking: Board?
    @State private var filed: Filed?
    @State private var draft = ""
    @State private var pending = false
    @State private var failure: String?
    @FocusState private var adding: Bool

    private var store: BoardStore { BoardStore(context: context) }
    private var items: [Board] { inbox.filter(\.isUnsorted) }
    private var title: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var selected: Board? { items.first { $0.id == selection } }

    var body: some View {
        let items = items
        List {
            Group {
                quickAdd
                if items.isEmpty {
                    EmptyNote(title: "수집함이 비어 있어요", message: "떠오르는 일을 적어 두고 나중에 분류하세요.")
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            ForEach(items) { item in
                row(item)
                    .listRowInsets(EdgeInsets(top: 0, leading: metrics.margin, bottom: 0, trailing: metrics.margin))
                    .listRowSeparatorTint(Palette.hairline)
                    .listRowBackground(selection == item.id ? Palette.fill : Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .tint(Palette.ink)
        .safeAreaInset(edge: .top, spacing: 0) { header(items.count) }
        .safeAreaInset(edge: .bottom, spacing: 0) { undoBar }
        .frame(maxWidth: metrics.column)
        .frame(maxWidth: .infinity)
        .background(Palette.paper)
        .navigationTitle("수집함")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .inspector(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selection = nil } })) {
            Group {
                if let selected {
                    Form { ScheduleInspector(board: selected, actions: actions) }
                        .scrollContentBackground(.hidden)
                } else {
                    Color.clear
                }
            }
            .background(Palette.surface)
            .presentationDetents([.medium, .large])
            .inspectorColumnWidth(min: 280, ideal: max(metrics.panelWidth, 300), max: 420)
        }
        .sheet(item: $picking) { item in
            MoveSheet(board: item, boards: boards) { file(item, to: $0, afterSheet: true) }
        }
        .onChange(of: SaveStatus.shared.issue) { _, issue in
            if issue == nil && pending { pending = false; draft = "" }
        }
        .alert("저장하지 못했어요", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("확인", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func header(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
                Text("수집함").typed(.display).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                if count > 0 { Text("\(count)").typed(.numeral).foregroundStyle(Palette.ink3) }
            }
            Text("아직 분류하지 않은 항목").typed(.meta).foregroundStyle(Palette.ink3)
        }
        .padding(.horizontal, metrics.margin)
        .padding(.top, metrics.spacing.l)
        .padding(.bottom, metrics.spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.paper)
    }

    private var quickAdd: some View {
        HStack(spacing: metrics.spacing.m) {
            Image(systemName: "plus")
                .imageScale(.small)
                .foregroundStyle(Palette.ink3)
                .frame(width: metrics.minHitTarget)
                .accessibilityHidden(true)
            TextField("수집함에 태스크 추가", text: $draft)
                .textFieldStyle(.plain)
                .typed(.row)
                .foregroundStyle(Palette.ink)
                .disabled(pending)
                .focused($adding)
                .onSubmit(add)
                .submitLabel(.done)
            if !pending && !title.isEmpty {
                Button("추가", action: add)
                    .buttonStyle(.text(Palette.accent))
                    .frame(minHeight: metrics.minHitTarget)
            }
        }
        .padding(.horizontal, metrics.margin)
        .frame(minHeight: metrics.listRowHeight)
        .overlay(alignment: .bottom) {
            Hairline(color: adding ? Palette.ink : Palette.hairline).padding(.horizontal, metrics.margin)
        }
    }

    // MARK: Rows

    private func row(_ item: Board) -> some View {
        HStack(spacing: metrics.spacing.m) {
            if item.role == .task {
                Button { actions.toggleTask(item) } label: {
                    Checkbox(done: item.isCompleted, overdue: TaskQuery.isOverdue(item))
                        .frame(width: metrics.minHitTarget, height: metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("완료")
            } else {
                Image(systemName: item.role == .event ? "calendar" : "square.on.square")
                    .imageScale(.small)
                    .foregroundStyle(Palette.ink3)
                    .frame(width: metrics.minHitTarget, height: metrics.minHitTarget)
                    .accessibilityLabel(item.role == .event ? "일정" : "보드")
            }
            Button { open(item) } label: {
                VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                    Text(item.displayTitle)
                        .typed(.row)
                        .foregroundStyle(item.title.isEmpty ? Palette.ink3 : Palette.ink)
                        .lineLimit(2)
                    if let detail = ScheduleFormat.detail(for: item) {
                        Text(detail).typed(.meta)
                            .foregroundStyle(TaskQuery.isOverdue(item) ? Palette.accent : Palette.ink2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu { destinations(item) } label: {
                Text("분류").typed(.button).foregroundStyle(Palette.accent)
                    .frame(minWidth: metrics.minHitTarget, minHeight: metrics.minHitTarget)
                    .contentShape(Rectangle())
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            #endif
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(item.displayTitle) 분류")
        }
        .padding(.vertical, metrics.spacing.xs)
        .frame(minHeight: metrics.listRowHeight)
        .draggable(item.id.uuidString)
        .contextMenu {
            Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(item.id) }
            Menu("분류", systemImage: "folder") { destinations(item) }
            Divider()
            Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(item) }
        }
    }

    @ViewBuilder
    private func destinations(_ item: Board) -> some View {
        ForEach(BoardCategory.sections) { category in
            Button(category.displayName, systemImage: category.symbol) { file(item, to: .category(category)) }
        }
        Divider()
        Button("보드 안으로…", systemImage: "square.on.square") { picking = item }
    }

    private func open(_ item: Board) {
        if item.role.isSchedule { selection = item.id } else { actions.select(item.id) }
    }

    // MARK: Undo

    @ViewBuilder
    private var undoBar: some View {
        if let filed {
            HStack(spacing: metrics.spacing.m) {
                Text(filed.message).typed(.meta).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 0)
                Button("되돌리기") { undo(filed) }
                    .buttonStyle(.text(Palette.accent))
                    .fixedSize()
            }
            .padding(.horizontal, metrics.spacing.l)
            .frame(minHeight: metrics.listRowHeight)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: metrics.rowRadius))
            .overlay { RoundedRectangle(cornerRadius: metrics.rowRadius).strokeBorder(Palette.hairline) }
            .padding(.horizontal, metrics.margin)
            .padding(.bottom, metrics.spacing.m)
            .task(id: filed.token) {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled, self.filed?.token == filed.token else { return }
                withAnimation(Motion.quick) { self.filed = nil }
            }
        }
    }

    // MARK: Changes

    private func add() {
        guard !pending, !title.isEmpty else { return }
        do {
            let task = try store.createFromCollection(title: title, role: .task)
            store.setAffiliations(lens.scope.map { [$0] }, for: task)
        }
        catch { failure = error.localizedDescription; return }
        // Saving failed: keep the text until the save notice's retry succeeds, never insert twice.
        guard SaveStatus.shared.flush(store) else { pending = true; return }
        draft = ""
        adding = true
    }

    /// The top of an area needs an affiliation; a board brings its own.
    private func file(_ item: Board, to destination: BoardStore.Destination, afterSheet: Bool = false) {
        guard case .category(let category) = destination, category != .inbox, category != .archives, !lens.isDecided(item) else {
            return file(item, to: destination, affiliations: nil)
        }
        actions.askAffiliation("‘\(item.displayTitle)’의 소속", afterSheet) { file(item, to: destination, affiliations: $0) }
    }

    private func file(_ item: Board, to destination: BoardStore.Destination, affiliations: Set<UUID>?) {
        let previous = item.affiliationsRaw
        let name = switch destination {
        case .category(let category): category.displayName
        case .board(let board): board.displayTitle
        }
        withAnimation(Motion.quick) {
            do {
                try store.move(item, to: destination)
                if let affiliations { store.setAffiliations(affiliations, for: item) }
            }
            catch { failure = error.localizedDescription; return }
            guard SaveStatus.shared.flush(store) else { return }
            if selection == item.id { selection = nil }
            filed = Filed(id: item.id, affiliations: previous, message: "‘\(name)’에 분류했어요")
        }
    }

    private func undo(_ filed: Filed) {
        withAnimation(Motion.quick) {
            self.filed = nil
            do {
                guard let item = try store.board(id: filed.id) else { return }
                try store.move(item, to: .category(.inbox))
                item.affiliationsRaw = filed.affiliations
                SaveStatus.shared.flush(store)
            } catch { failure = error.localizedDescription }
        }
    }
}
