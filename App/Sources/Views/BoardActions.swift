import SwiftUI
import BoardCore
import BoardData

/// Everything a board can do, shared by the sidebar, the board screen, context menus
/// and the Mac / iPad keyboard menu so all of them behave the same.
/// What the main area shows.
enum Destination: Hashable {
    case tasks
    case inbox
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
    /// Dropped board ids right before or after a board, in its area or board.
    var place: ([String], BoardStore.Side, Board) -> Bool = { _, _, _ in false }
    /// Puts the boards of an area, or inside a board, in order once.
    var sort: (BoardStore.Destination, BoardSort) -> Void = { _, _ in }
    var select: (UUID?) -> Void
    /// "등록": type anything and have it sorted.
    var capture: () -> Void = {}
    /// Checks or unchecks a task; asks about open subtasks first.
    var toggleTask: (Board) -> Void
    /// Asks which affiliation something new belongs to, or answers at once with the one being shown.
    /// `afterSheet`: a sheet is closing, so wait for it.
    var askAffiliation: (_ title: String, _ afterSheet: Bool, _ done: @escaping (Set<UUID>) -> Void) -> Void = { _, _, done in done([]) }
    /// Runs `then` once the board belongs somewhere, asking first if it doesn't yet.
    var ensureAffiliation: (Board, _ then: @escaping () -> Void) -> Void = { _, then in then() }
    /// Lets the user change a board's affiliation.
    var changeAffiliation: (Board) -> Void = { _ in }
    /// Shows the page with the affiliations' names and every board's own.
    var editAffiliations: () -> Void = {}
    /// Shows the page that lets Claude read the boards from anywhere.
    var showAnywhere: () -> Void = {}
    /// Shows the task list, the calendar, the graph or a board.
    var show: (Destination) -> Void = { _ in }
    /// iPad: shows or hides the sidebar (the system toggle is replaced by ours so it never goes missing).
    var toggleSidebar: () -> Void = {}
}

/// What the open board's canvas can do from the menu bar and the iPad keyboard menu.
struct CanvasCommands {
    var zoomIn: () -> Void
    var zoomOut: () -> Void
    var fit: () -> Void
    var togglePanel: () -> Void
    var localGraph: () -> Void
    /// iPad only: shows or hides the Pencil tool palette.
    var togglePen: (() -> Void)?
    var add: (CanvasItemKind) -> Void
    var addChild: (BoardRole) -> Void
}

private struct CanvasCommandsKey: FocusedValueKey {
    typealias Value = CanvasCommands
}

private struct BoardActionsKey: FocusedValueKey {
    typealias Value = BoardActions
}

extension FocusedValues {
    var boardActions: BoardActions? {
        get { self[BoardActionsKey.self] }
        set { self[BoardActionsKey.self] = newValue }
    }

    var canvasCommands: CanvasCommands? {
        get { self[CanvasCommandsKey.self] }
        set { self[CanvasCommandsKey.self] = newValue }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

extension Board {
    var displayTitle: String { title.isEmpty ? "제목 없음" : title }

    /// Child boards shown in the sidebar and as cards (tasks and events live in the panel).
    var subBoards: [Board] { treeChildren.filter { $0.role == .board } }

    /// Where it lives, without its own name: "Projects › 이사 준비". `nil` at the top of a category.
    var locationPath: String? {
        let parts = [category?.displayName].compactMap { $0 } + ancestors.reversed().map(\.displayTitle)
        return parts.isEmpty ? nil : parts.joined(separator: " › ")
    }
}

/// "등록", the same button on every screen.
struct CaptureButton: View {
    let actions: BoardActions

    var body: some View {
        Button("등록", systemImage: "text.badge.plus") { actions.capture() }
            .help("막 적으면 알아서 분류해요 (⌥⌘N)")
            .accessibilityIdentifier("capture.open")
    }
}

extension View {
    /// iPhone: "등록" in the thumb zone of a list screen. iPad and Mac have it in the sidebar.
    @ViewBuilder
    func captureBar(_ actions: BoardActions) -> some View {
        #if os(iOS)
        if DeviceClass.current == .phone {
            toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Spacer()
                    CaptureButton(actions: actions)
                }
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// The same menu everywhere a board is shown.
struct BoardMenuItems: View {
    let board: Board
    let actions: BoardActions
    /// The boards shown next to it, where their order can be seen (the sidebar).
    var siblings: [Board] = []

    var body: some View {
        Button("새 하위 보드", systemImage: "plus.square.on.square") { actions.newChild(board) }
        Button("이름 변경", systemImage: "pencil") { actions.rename(board) }
        Button("이동…", systemImage: "folder") { actions.move(board) }
        Button("소속…", systemImage: "building.2") { actions.changeAffiliation(board) }
        if board.category != .archives {
            Button("Archives로 보내기", systemImage: "archivebox") { actions.archive(board) }
        }
        if board.subBoards.count > 1 {
            Menu("하위 보드 정렬", systemImage: "arrow.up.arrow.down") {
                BoardSortButtons { actions.sort(.board(board), $0) }
            }
        }
        if let index = siblings.firstIndex(where: { $0.id == board.id }), siblings.count > 1 {
            Divider()
            if index > 0 {
                Button("위로 옮기기", systemImage: "arrow.up") { _ = actions.place([board.id.uuidString], .before, siblings[index - 1]) }
            }
            if index < siblings.count - 1 {
                Button("아래로 옮기기", systemImage: "arrow.down") { _ = actions.place([board.id.uuidString], .after, siblings[index + 1]) }
            }
        }
        Divider()
        Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(board) }
    }
}

struct BoardSortButtons: View {
    let sort: (BoardSort) -> Void

    var body: some View {
        ForEach(BoardSort.allCases) { order in
            Button(order.displayName) { sort(order) }
        }
    }
}

extension BoardSort {
    var displayName: String {
        switch self {
        case .name: "이름순"
        case .edited: "최근 수정순"
        case .created: "만든 순"
        }
    }
}

/// Mac menu bar and iPad hardware-keyboard shortcuts.
struct BoardCommands: Commands {
    @FocusedValue(\.boardActions) private var actions
    @FocusedValue(\.canvasCommands) private var canvas

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("태스크") { actions?.show(.tasks) }
                .keyboardShortcut("1")
                .disabled(actions == nil)
            Button("캘린더") { actions?.show(.calendar) }
                .keyboardShortcut("2")
                .disabled(actions == nil)
            Button("그래프") { actions?.show(.graph) }
                .keyboardShortcut("3")
                .disabled(actions == nil)
            Button("수집함") { actions?.show(.inbox) }
                .keyboardShortcut("4")
                .disabled(actions == nil)
            #if os(iOS)
            // No ⌃⌘S here: the system's own sidebar command already owns it, and two key commands
            // with the same keys make UIKit throw while building the menu (the app quit on launch
            // with a hardware keyboard, or when the on-screen keyboard came up).
            Button("사이드바 보기/숨기기") { actions?.toggleSidebar() }
                .disabled(actions == nil)
            #endif
            Divider()
            Button("확대") { canvas?.zoomIn() }
                .keyboardShortcut("=")
                .disabled(canvas == nil)
            Button("축소") { canvas?.zoomOut() }
                .keyboardShortcut("-")
                .disabled(canvas == nil)
            Button("전체 보기") { canvas?.fit() }
                .keyboardShortcut("0")
                .disabled(canvas == nil)
            Divider()
            Button("태스크·일정 패널") { canvas?.togglePanel() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(canvas == nil)
            Button("로컬 그래프") { canvas?.localGraph() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(canvas == nil)
            if let togglePen = canvas?.togglePen {
                Button("펜 도구") { togglePen() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
            }
        }
        CommandMenu("삽입") {
            Group {
            Button("포스트잇") { canvas?.add(.sticky) }
                .keyboardShortcut("1", modifiers: [.command, .option])
            Button("텍스트") { canvas?.add(.text) }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Button("문서") { canvas?.add(.document) }
                .keyboardShortcut("3", modifiers: [.command, .option])
            Button("링크") { canvas?.add(.link) }
                .keyboardShortcut("4", modifiers: [.command, .option])
            Divider()
            Button("하위 보드") { canvas?.addChild(.board) }
                .keyboardShortcut("b", modifiers: [.command, .option])
            Button("태스크") { canvas?.addChild(.task) }
                .keyboardShortcut("t", modifiers: [.command, .option])
            Button("일정") { canvas?.addChild(.event) }
                .keyboardShortcut("e", modifiers: [.command, .option])
            }
            .disabled(canvas == nil)
        }
        CommandGroup(replacing: .newItem) {
            Button("등록…") { actions?.capture() }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(actions == nil)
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
            Button("소속…") { if let board = actions?.selected { actions?.changeAffiliation(board) } }
                .disabled(actions?.selected == nil)
            Button("소속 편집…") { actions?.editAffiliations() }
                .disabled(actions == nil)
            if AnywhereSync.shared.isAvailable {
                Button("어디서나 클로드…") { actions?.showAnywhere() }
                    .disabled(actions == nil)
            }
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
