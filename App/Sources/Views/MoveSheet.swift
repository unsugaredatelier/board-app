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

    var body: some View {
        NavigationStack {
            List {
                ForEach(BoardCategory.allCases) { category in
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
                        Text(category.displayName)
                    }
                }
            }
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
    }

    private func destinationRow(title: String, icon: String, tint: Color, depth: Int, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack {
                Label(title, systemImage: icon)
                    .foregroundStyle(isCurrent ? .secondary : .primary)
                    .symbolRenderingMode(.hierarchical)
                Spacer()
                if isCurrent {
                    Text("현재 위치")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, CGFloat(depth) * 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tint(tint)
        .disabled(isCurrent)
    }
}
