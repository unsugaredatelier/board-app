import SwiftUI
import BoardCore
import BoardData

/// Everything a board can do, shared by the sidebar, the board screen, context menus
/// and the Mac / iPad keyboard menu so all of them behave the same.
/// What the main area shows.
enum Destination: Hashable {
    case tasks
    case calendar
    case graph
    case board(UUID)
}

struct BoardActions {
    var selected: Board?
    /// `nil` = the selected board's category, or Projects.
    var newBoard: (BoardCategory?) -> Void
    var newChild: (Board) -> Void
    var rename: (Board) -> Void
    var move: (Board) -> Void
    var archive: (Board) -> Void
    var delete: (Board) -> Void
    /// Dropped board ids (as strings) onto a destination. Returns whether anything moved.
    var drop: ([String], BoardStore.Destination) -> Bool
    var select: (UUID?) -> Void
    /// Checks or unchecks a task; asks about open subtasks first.
    var toggleTask: (Board) -> Void
}

private struct BoardActionsKey: FocusedValueKey {
    typealias Value = BoardActions
}

extension FocusedValues {
    var boardActions: BoardActions? {
        get { self[BoardActionsKey.self] }
        set { self[BoardActionsKey.self] = newValue }
    }
}

extension Board {
    var displayTitle: String { title.isEmpty ? "제목 없음" : title }

    /// Child boards shown in the sidebar and as cards (tasks and events live in the panel).
    var subBoards: [Board] { treeChildren.filter { $0.role == .board } }
}

/// The same menu everywhere a board is shown.
struct BoardMenuItems: View {
    let board: Board
    let actions: BoardActions

    var body: some View {
        Button("새 하위 보드", systemImage: "plus.square.on.square") { actions.newChild(board) }
        Button("이름 변경", systemImage: "pencil") { actions.rename(board) }
        Button("이동…", systemImage: "folder") { actions.move(board) }
        if board.category != .archives {
            Button("Archives로 보내기", systemImage: "archivebox") { actions.archive(board) }
        }
        Divider()
        Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(board) }
    }
}

/// Mac menu bar and iPad hardware-keyboard shortcuts.
struct BoardCommands: Commands {
    @FocusedValue(\.boardActions) private var actions

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("새 보드") { actions?.newBoard(nil) }
                .keyboardShortcut("n")
                .disabled(actions == nil)
            Button("새 하위 보드") { if let board = actions?.selected { actions?.newChild(board) } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(actions?.selected == nil)
        }
        CommandMenu("보드") {
            Button("이름 변경") { if let board = actions?.selected { actions?.rename(board) } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(actions?.selected == nil)
            Button("이동…") { if let board = actions?.selected { actions?.move(board) } }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(actions?.selected == nil)
            Button("Archives로 보내기") { if let board = actions?.selected { actions?.archive(board) } }
                .keyboardShortcut("a", modifiers: [.command, .control])
                .disabled(actions?.selected == nil)
            Divider()
            Button("상위 보드로") { actions?.select(actions?.selected?.parent?.id) }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(actions?.selected?.parent == nil)
            Divider()
            Button("삭제") { if let board = actions?.selected { actions?.delete(board) } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(actions?.selected == nil)
        }
    }
}
