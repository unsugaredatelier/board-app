import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// Names of the affiliations, and every top-level board with its own, all on one page.
struct AffiliationEditor: View {
    // Typed on their own: inside the macro the compiler gives up on them.
    private static let plainBoards: Predicate<Board> = #Predicate { $0.roleRaw == "board" }
    private static let boardOrder: [SortDescriptor<Board>] = [SortDescriptor(\Board.sortIndex), SortDescriptor(\Board.createdAt)]

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.metrics) private var metrics
    @AffiliationLens private var lens
    @Query(sort: [SortDescriptor(\Affiliation.sortIndex), SortDescriptor(\Affiliation.createdAt)]) private var records: [Affiliation]
    @Query(filter: plainBoards, sort: boardOrder) private var boards: [Board]
    /// Boards that had none when the page opened. They stay on top while they are being decided.
    @State private var undecided: Set<UUID> = []
    @State private var deleting: Affiliation?
    @FocusState private var naming: PersistentIdentifier?

    private var store: BoardStore { BoardStore(context: context) }

    var body: some View {
        NavigationStack {
            page
                .background(Palette.surface)
                .navigationTitle("소속")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("완료") { dismiss() }.accessibilityIdentifier("affiliation.done")
                    }
                }
        }
        .tint(Palette.accent)
        #if os(macOS)
        .frame(width: 520, height: 600)
        #endif
        .presentationDetents([.large])
        .onAppear(perform: start)
        .onDisappear(perform: tidy)
        .confirmationDialog(deletingTitle, isPresented: isDeleting, titleVisibility: .visible, presenting: deleting) { item in
            Button("삭제", role: .destructive) { remove(item) }
            Button("취소", role: .cancel) {}
        } message: { _ in
            Text("보드는 지워지지 않아요. 이 소속만 있던 보드는 소속을 다시 정해야 해요.")
        }
    }

    private var deletingTitle: String { "‘\(deleting?.name ?? "")’ 소속 삭제" }

    private var isDeleting: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                names
                ForEach(groups) { section($0.title, $0.boards) }
            }
            .padding(metrics.margin)
            .frame(maxWidth: metrics.column, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private struct BoardGroup: Identifiable {
        let title: String
        let boards: [Board]
        var id: String { title }
    }

    /// Boards to decide first, then the rest by area.
    private var groups: [BoardGroup] {
        guard !lens.all.isEmpty else { return [] }
        let roots = boards.filter { $0.parent == nil && $0.rootCategory != .inbox }
        var groups = [BoardGroup(title: "소속을 정할 보드", boards: roots.filter { undecided.contains($0.id) })]
        for category in BoardCategory.sections {
            let rows = roots.filter { $0.rootCategory == category && !undecided.contains($0.id) }
            groups.append(BoardGroup(title: category.displayName, boards: rows))
        }
        return groups.filter { !$0.boards.isEmpty }
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("사업 이름처럼 보드를 나눌 기준을 적어 주세요. 새 보드를 만들 때 이 중에서 골라요.")
                .typed(.meta).foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, metrics.spacing.m)
            Hairline(color: Palette.hairlineStrong)
            ForEach(records) { item in
                HStack(spacing: metrics.spacing.s) {
                    TextField("이름", text: Binding(get: { item.name }, set: { item.name = $0 }))
                        .textFieldStyle(.plain).typed(.row).foregroundStyle(Palette.ink)
                        .focused($naming, equals: item.persistentModelID)
                        .submitLabel(.done)
                        .onSubmit { SaveStatus.shared.flush(store) }
                    Button { if item.isBlank { remove(item) } else { deleting = item } } label: {
                        Image(systemName: "minus.circle").foregroundStyle(Palette.ink3)
                            .frame(minWidth: metrics.minHitTarget, minHeight: metrics.minHitTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.name) 삭제")
                }
                .frame(minHeight: metrics.listRowHeight)
                .overlay(alignment: .bottom) { Hairline() }
            }
            Button("소속 추가", action: add)
                .buttonStyle(.text(Palette.accent))
                .frame(minHeight: metrics.listRowHeight)
        }
    }

    private func section(_ title: String, _ rows: [Board]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: title, trailing: "\(rows.count)")
                .padding(.top, metrics.spacing.xl)
                .padding(.bottom, metrics.spacing.xs)
            ForEach(rows) { board in
                VStack(alignment: .leading, spacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: metrics.spacing.m) {
                            name(board).fixedSize()
                            Spacer(minLength: 0)
                            chips(board)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            name(board).padding(.top, metrics.spacing.s)
                            chips(board)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: metrics.listRowHeight, alignment: .leading)
                }
                .overlay(alignment: .bottom) { Hairline() }
            }
        }
    }

    private func name(_ board: Board) -> some View {
        Text(board.displayTitle).typed(.row).foregroundStyle(Palette.ink).lineLimit(1)
    }

    private func chips(_ board: Board) -> some View {
        let ids = board.affiliations
        return HStack(spacing: metrics.spacing.s) {
            ForEach(lens.all) { item in
                let on = ids.contains(item.id)
                Button { toggle(item.id, on: board) } label: {
                    Text(item.name)
                        .typed(.meta)
                        .lineLimit(1)
                        .foregroundStyle(on ? Palette.surface : Palette.ink2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(on ? Palette.ink : Palette.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .frame(minHeight: metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(board.displayTitle), \(item.name)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    // MARK: Changes

    private func start() {
        undecided = Set(lens.undecided(in: boards).map(\.id))
        guard records.isEmpty else { return }
        do {
            let blank = try store.addAffiliation(name: "")
            try store.addAffiliation(name: "개인", id: AffiliationIDs.personal)
            try store.save()
            naming = blank.persistentModelID
        } catch { SaveStatus.shared.report(error) }
    }

    private func add() {
        do {
            let blank = try store.addAffiliation(name: "")
            try store.save()
            naming = blank.persistentModelID
        } catch { SaveStatus.shared.report(error) }
    }

    /// The last one can't be switched off: a decided board always belongs somewhere.
    private func toggle(_ id: UUID, on board: Board) {
        let known = Set(lens.all.map(\.id))
        var ids = board.affiliations.intersection(known)
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        guard !ids.isEmpty else { return }
        store.setAffiliations(ids, for: board)
        SaveStatus.shared.flush(store)
    }

    private func remove(_ item: Affiliation) {
        deleting = nil
        do {
            try store.delete(item)
            SaveStatus.shared.flush(store)
        } catch { SaveStatus.shared.report(error) }
    }

    /// Lines left without a name are dropped.
    private func tidy() {
        for item in records where item.isBlank { try? store.delete(item) }
        SaveStatus.shared.flush(store)
    }
}
