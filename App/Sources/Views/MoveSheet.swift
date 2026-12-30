import SwiftUI
import BoardCore
import BoardData

/// Pick where a board goes: the top of a category, or inside another board.
/// The board itself and its own sub-boards are not offered.
struct MoveSheet: View {
    let board: Board
    let boards: [Board]
    let onMove: (BoardStore.Destination) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                destinationRow(
                    title: "수집함 (미분류)",
                    icon: BoardCategory.inbox.symbol,
                    tint: BoardCategory.inbox.tint,
                    depth: 0,
                    isCurrent: board.parent == nil && board.rootCategory == .inbox
                ) { onMove(.category(.inbox)) }
                ForEach(BoardCategory.sections) { category in
                    Section {
                        destinationRow(
                            title: "\(category.displayName) 맨 위",
                            icon: category.symbol,
                            tint: category.tint,
                            depth: 0,
                            isCurrent: board.parent == nil && board.rootCategory == category
                        ) { onMove(.category(category)) }

                        ForEach(candidates(in: category)) { target in
                            destinationRow(
                                title: target.displayTitle,
                                icon: "square.on.square",
                                tint: category.tint,
                                depth: target.depth + 1,
                                isCurrent: board.parent === target
                            ) { onMove(.board(target)) }
                        }
                    } header: {
                        HStack(spacing: 8) {
                            Text(category.index).typed(.index).foregroundStyle(Palette.ink3)
                            Text(category.displayName).typed(.label).foregroundStyle(Palette.ink2)
                        }
                    }
                }
            }
            .listStyle(.plain)
            #if os(macOS)
            .searchable(text: $query, prompt: "이동할 보드 검색")
            #endif
            .scrollContentBackground(.hidden)
            .background(Palette.surface)
            .tint(Palette.ink)
            .navigationTitle("‘\(board.displayTitle)’ 이동")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 480)
        #endif
        .presentationDetents([.medium, .large])
    }

    /// Boards of a category in tree order, minus the moving board's own subtree.
    private func candidates(in category: BoardCategory) -> [Board] {
        let roots = boards.filter { $0.parent == nil && $0.rootCategory == category }
        return roots.flatMap { [$0] + $0.descendants.filter { $0.role == .board } }
            .filter { $0 !== board && !$0.isDescendant(of: board) }
            .filter { query.isEmpty || $0.displayTitle.localizedStandardContains(query) }
    }

    private func destinationRow(title: String, icon: String, tint: Color, depth: Int, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack {
                if depth == 0 {
                    Image(systemName: icon).imageScale(.small).foregroundStyle(Palette.ink3)
                }
                Text(title)
                    .typed(depth == 0 ? .rowStrong : .row)
                    .foregroundStyle(isCurrent ? Palette.ink3 : Palette.ink)
                Spacer()
                if isCurrent {
                    Text("현재").typed(.meta).foregroundStyle(Palette.ink3)
                }
            }
            .padding(.leading, CGFloat(min(depth, 6)) * 16)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isCurrent)
    }
}
