import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// Sidebar of the six categories + the selected board.
/// iPad and Mac show both columns; iPhone collapses into a navigation stack automatically.
struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics

    private static let plainBoards: Predicate<Board> = #Predicate<Board> { board in
        board.roleRaw == "board"
    }
    private static let sidebarOrder: [SortDescriptor<Board>] = [
        SortDescriptor(\Board.sortIndex),
        SortDescriptor(\Board.createdAt),
    ]

    @Query(filter: plainBoards, sort: sidebarOrder) private var boards: [Board]
    @AffiliationLens private var lens
    @State private var asking: AffiliationRequest?
    @State private var editingAffiliations = false
    @State private var showingAnywhere = false
    /// What was being made when the first names had to be written. Goes on once there are some.
    @State private var afterNaming: (() -> Void)?

    /// iPad starts with the sidebar shown and only ever switches between `.all` and `.detailOnly`,
    /// so our own toggle always knows whether the sidebar is out.
    @State private var columns: NavigationSplitViewVisibility = DemoData.isEnabled || DeviceClass.current == .pad ? .all : .automatic
    @State private var destination: Destination?
    /// The open board, if a board is open.
    private var selection: UUID? {
        get { if case .board(let id) = destination { id } else { nil } }
        nonmutating set { destination = newValue.map(Destination.board) }
    }
    @State private var expanded: Set<UUID> = []
    @State private var searchText = ""
    @State private var canvasFocus = CanvasFocus()
    @State private var chrome = ChromeLayout()
    @State private var renaming: Board?
    @State private var renameText = ""
    @State private var moving: Board?
    @State private var capturing = false
    @State private var deleting: Board?
    @State private var completing: Board?
    @State private var errorMessage: String?
    @State private var feedback = 0
    @State private var windowWidth: CGFloat = 0
    @State private var advanced: (token: UUID, message: String, undo: () throws -> Bool)?

    private var store: BoardStore { BoardStore(context: context) }
    /// Any board, including task and event boards opened from a card or a list.
    private var selectedBoard: Board? {
        guard let id = selection else { return nil }
        return boards.first { $0.id == id } ?? (try? store.board(id: id))
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Group {
                if searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                    Sidebar(boards: boards, selection: $destination, expanded: $expanded, actions: actions)
                } else {
                    SearchResultsView(text: searchText, actions: actions)
                        .navigationTitle("검색")
                }
            }
            .searchable(text: $searchText, placement: .sidebar, prompt: "전체 검색")
                .navigationSplitViewColumnWidth(min: 220, ideal: max(metrics.sidebarWidth, 220), max: 380)
                #if os(iOS)
                // iPad: the system toggle could vanish once the sidebar was hidden. Ours stays put.
                .toolbar(removing: DeviceClass.current == .pad ? .sidebarToggle : nil)
                #endif
        } detail: {
            detail
                #if os(iOS)
                .toolbar {
                    if DeviceClass.current == .pad, columns == .detailOnly {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("사이드바 보기", systemImage: "sidebar.left") { toggleSidebar() }
                                .help("사이드바 보기 (⌃⌘S)")
                        }
                        ToolbarItem(placement: .topBarLeading) { CaptureButton(actions: actions) }
                    }
                }
                .overlay(alignment: .leading) { sidebarEdgeSwipe }
                #endif
        }
        .navigationSplitViewStyle(.balanced)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .onChange(of: selection) { _, new in
            // A portrait iPad can't fit sidebar, canvas and panel: give the board the room.
            if new != nil, DeviceClass.current == .pad, windowWidth > 0, windowWidth < 1100, !DemoData.isEnabled {
                columns = .detailOnly
            }
        }
        .focusedSceneValue(\.boardActions, actions)
        .environment(canvasFocus)
        .environment(chrome)
        .overlay(alignment: .bottom) { undoToast }
        .onAppear {
            switch DemoData.initialDestination {
            case "tasks": destination = .tasks
            case "inbox": destination = .inbox
            case "calendar": destination = .calendar
            case "graph": destination = .graph
            default: break
            }
            if destination == nil, let title = DemoData.initialBoardTitle {
                selection = boards.first { $0.title == title }?.id
                expanded = Set(boards.filter { !$0.subBoards.isEmpty }.map(\.id))
            }
            if destination == nil, DeviceClass.current == .mac { destination = .tasks }
        }
        .onChange(of: destination) { _, _ in
            if DeviceClass.current == .mac { searchText = "" }
        }
        .onChange(of: ReminderScheduler.shared.openRequest, initial: true) { _, id in
            // A tapped alarm opens its task or event board.
            guard let id else { return }
            ReminderScheduler.shared.openRequest = nil
            destination = .board(id)
        }
        .onChange(of: ReminderScheduler.shared.openCalendarRequest, initial: true) { _, requested in
            // The tapped morning summary opens the calendar, which starts on today.
            guard requested else { return }
            ReminderScheduler.shared.openCalendarRequest = false
            destination = .calendar
        }
        .sensoryFeedback(.success, trigger: feedback)
        .alert("이름 변경", isPresented: isPresent($renaming)) {
            TextField("제목", text: $renameText)
            Button("취소", role: .cancel) {}
            Button("저장") { commitRename() }
        }
        .confirmationDialog(
            "‘\(deleting?.displayTitle ?? "")’ 삭제",
            isPresented: isPresent($deleting),
            titleVisibility: .visible,
            presenting: deleting
        ) { board in
            Button("삭제", role: .destructive) {
                // Read everything needed before the delete; a deleted model must not be touched.
                let id = board.id
                let parentID = board.parent?.id
                let openIsInside = selectedBoard.map { $0.id == id || $0.ancestors.contains { $0.id == id } } ?? false
                if openIsInside { selection = parentID }
                perform { store.delete(board) }
            }
        } message: { board in
            Text(deleteMessage(for: board))
        }
        .confirmationDialog(
            completingTitle,
            isPresented: isPresent($completing),
            titleVisibility: .visible,
            presenting: completing
        ) { task in
            Button("함께 완료") { complete(task, includingSubtasks: true) }
            Button("이것만 완료") { complete(task, includingSubtasks: false) }
            Button("취소", role: .cancel) {}
        }
        .sheet(item: $moving) { board in
            MoveSheet(board: board, boards: boards) { destination in
                move([board], to: destination, afterSheet: true) { reveal(board) }
            }
        }
        .sheet(isPresented: $capturing) { CaptureSheet(boards: boards, commit: addCaptured) }
        .sheet(item: $asking) { AffiliationPicker(request: $0) }
        .sheet(isPresented: $showingAnywhere) { AnywhereView() }
        .sheet(isPresented: $editingAffiliations, onDismiss: {
            let next = afterNaming
            afterNaming = nil
            if !lens.all.isEmpty { next?() }
        }) { AffiliationEditor() }
        .alert("문제가 생겼어요", isPresented: isPresent($errorMessage)) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func toggleSidebar() {
        withAnimation(Motion.standard) { columns = columns == .detailOnly ? .all : .detailOnly }
    }

    /// iPad: a swipe in from the left edge brings the hidden sidebar back.
    @ViewBuilder
    private var sidebarEdgeSwipe: some View {
        if DeviceClass.current == .pad, columns == .detailOnly {
            Color.clear
                .frame(width: 16)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                    if value.translation.width > 40 { toggleSidebar() }
                })
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var detail: some View {
            if destination == .inbox {
                InboxView(actions: actions).captureBar(actions)
            } else if destination == .tasks {
                #if os(macOS)
                MacTaskDesk(actions: actions)
                #else
                TaskListView(actions: actions).captureBar(actions)
                #endif
            } else if destination == .calendar {
                CalendarView(actions: actions).captureBar(actions)
            } else if destination == .graph {
                GraphView(actions: actions).captureBar(actions)
            } else if let board = selectedBoard {
                BoardCanvasScreen(board: board, actions: actions)
                    .id(board.id)
            } else {
                // Text-only empty state on paper, left-aligned at the content column.
                EmptyNote(
                    title: "보드를 선택하세요",
                    message: "사이드바에서 보드를 고르거나 새로 만드세요.",
                    actionTitle: "새 보드"
                ) {
                    actions.newBoard(nil)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Palette.paper)
            }
    }

    // MARK: Actions

    private var actions: BoardActions {
        BoardActions(
            selected: selectedBoard,
            newBoard: { category in
                // A board made here is deliberate, so it gets an area even next to an unsorted item.
                let current = selectedBoard?.category
                let category = category ?? (current == .inbox ? nil : current) ?? .projects
                askAffiliation("새 보드의 소속") { ids in
                    perform {
                        let board = try store.createRoot(title: "", in: category)
                        store.setAffiliations(ids, for: board)
                        selection = board.id
                    }
                }
            },
            newChild: { parent in
                ensureAffiliation(parent) {
                    perform {
                        let board = store.createChild(title: "", in: parent)
                        expanded.formUnion(parent.path.map(\.id))
                        selection = board.id
                    }
                }
            },
            rename: { board in
                renameText = board.title
                renaming = board
            },
            move: { moving = $0 },
            archive: { board in
                perform { try store.move(board, to: .category(.archives)) }
            },
            delete: { deleting = $0 },
            drop: { ids, destination in
                let dropped = ids.compactMap(UUID.init(uuidString:)).compactMap { id in
                    boards.first { $0.id == id } ?? (try? store.board(id: id))
                }
                guard !dropped.isEmpty else { return false }
                return move(dropped, to: destination) {
                    if case .board(let parent) = destination { expanded.formUnion(parent.path.map(\.id)) }
                }
            },
            place: { ids, side, target in
                let dropped = ids.compactMap(UUID.init(uuidString:)).compactMap { id in
                    boards.first { $0.id == id } ?? (try? store.board(id: id))
                }
                guard !dropped.isEmpty else { return false }
                return place(dropped, side, target)
            },
            sort: { sort($0, by: $1) },
            select: { selection = $0 },
            capture: {
                if lens.all.isEmpty {
                    // Whatever is sorted into an area needs one.
                    afterNaming = { capturing = true }
                    editingAffiliations = true
                } else {
                    capturing = true
                }
            },
            toggleTask: { task in
                if task.isCompleted {
                    perform { store.reopen(task) }
                } else if case .askAboutSubtasks = store.completionPlan(for: task) {
                    completing = task
                } else {
                    complete(task, includingSubtasks: false)
                }
            },
            askAffiliation: { title, afterSheet, done in askAffiliation(title, afterSheet: afterSheet, done) },
            ensureAffiliation: { board, then in ensureAffiliation(board, then) },
            changeAffiliation: { board in
                guard !lens.all.isEmpty else { editingAffiliations = true; return }
                asking = AffiliationRequest(title: "‘\(board.displayTitle)’의 소속", current: board.ownAffiliations ?? [],
                                            canFollow: board.parent.map { !$0.affiliations.isEmpty } ?? false) { ids in
                    perform { store.setAffiliations(ids, for: board) }
                }
            },
            editAffiliations: { editingAffiliations = true },
            showAnywhere: { showingAnywhere = true },
            show: { destination = $0 },
            toggleSidebar: { toggleSidebar() }
        )
    }

    // MARK: Affiliations

    /// Nothing is made or filed without an affiliation. The one being shown is taken without asking.
    private func askAffiliation(_ title: String, message: String? = nil, afterSheet: Bool = false, _ done: @escaping (Set<UUID>) -> Void) {
        if let scope = lens.scope { return done([scope]) }
        let ask = {
            asking = AffiliationRequest(title: title, message: message) { done($0 ?? []) }
        }
        if lens.all.isEmpty { afterNaming = ask }
        let open = { if lens.all.isEmpty { editingAffiliations = true } else { ask() } }
        guard afterSheet else { return open() }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            open()
        }
    }

    /// Boards from before affiliations existed are asked about once, at their top.
    private func ensureAffiliation(_ board: Board, _ then: @escaping () -> Void) {
        guard !lens.isDecided(board) else { return then() }
        let root = board.root
        askAffiliation("‘\(root.displayTitle)’의 소속", message: "안에 만드는 보드도 이 소속을 따라요.") { ids in
            guard perform({ store.setAffiliations(ids, for: root) }) else { return }
            then()
        }
    }

    /// Filing under an area asks for an affiliation when something being filed has none.
    @discardableResult
    private func move(_ moving: [Board], to destination: BoardStore.Destination, afterSheet: Bool = false, then: @escaping () -> Void) -> Bool {
        let undecided = moving.filter { !lens.isDecided($0) }
        guard case .category(let category) = destination, category != .inbox, category != .archives, !undecided.isEmpty else {
            guard perform({ try store.move(moving, to: destination) }) else { return false }
            then()
            return true
        }
        askAffiliation(affiliationTitle(for: undecided), afterSheet: afterSheet) { ids in
            let moved = perform {
                try store.move(moving, to: destination)
                undecided.forEach { store.setAffiliations(ids, for: $0) }
            }
            if moved { then() }
        }
        return true
    }

    /// Reordering never asks. Coming to the top of another area is filing, so it asks like `move`.
    private func place(_ moving: [Board], _ side: BoardStore.Side, _ target: Board) -> Bool {
        let place = { withAnimation(Motion.standard) { perform { try store.place(moving, side, target) } } }
        let filed = moving.filter { $0 !== target && ($0.parent != nil || $0.rootCategory != target.rootCategory) }
        let undecided = filed.filter { !lens.isDecided($0) }
        guard target.parent == nil, let category = target.rootCategory, category != .inbox, category != .archives, !undecided.isEmpty else {
            return place()
        }
        askAffiliation(affiliationTitle(for: undecided)) { ids in
            withAnimation(Motion.standard) {
                _ = perform {
                    try store.place(moving, side, target)
                    undecided.forEach { store.setAffiliations(ids, for: $0) }
                }
            }
        }
        return true
    }

    private func affiliationTitle(for undecided: [Board]) -> String {
        undecided.count == 1 ? "‘\(undecided[0].displayTitle)’의 소속" : "\(undecided.count)개의 소속"
    }

    /// Completes a task. A repeating task moves to its next date instead, which a stray tap
    /// would make hard to notice, so it shows the new date with an undo.
    private func complete(_ task: Board, includingSubtasks: Bool) {
        let repeats = task.recurrence != nil
        let receipt = store.completeWithUndo(task, includingSubtasks: includingSubtasks)
        advanced = nil
        guard SaveStatus.shared.flush(store) else { return }
        feedback += 1
        guard DeviceClass.current == .mac || repeats || includingSubtasks else { return }
        let token = UUID()
        let message = !task.isCompleted ? "다음 회차 " + (task.dueDate.map { ScheduleFormat.relativeDay($0) } ?? "")
            : (includingSubtasks ? "하위 태스크까지 처리했어요" : (repeats ? "반복을 마쳤어요" : "완료했어요"))
        withAnimation(Motion.quick) { advanced = (token, message, { try store.undoCompletion(receipt) }) }
    }

    private func addCaptured(_ items: [CapturedItem]) -> Bool {
        let receipt: BoardStore.CaptureReceipt
        do { receipt = try store.add(items) } catch { return false }
        // The items are in the app either way; a failed write has its own notice and retry.
        if SaveStatus.shared.flush(store) { feedback += 1 }
        withAnimation(Motion.quick) {
            advanced = (UUID(), "\(items.count)개를 등록했어요", { try store.undo(receipt) })
        }
        return true
    }

    /// Sorting replaces an order made by hand, so it can be undone.
    private func sort(_ place: BoardStore.Destination, by order: BoardSort) {
        var receipt: BoardStore.OrderReceipt?
        let sorted = withAnimation(Motion.standard) { perform { receipt = try store.sort(place, by: order) } }
        guard sorted, let receipt else { return }
        withAnimation(Motion.quick) {
            advanced = (UUID(), "\(order.displayName)으로 정렬했어요", { try store.undo(receipt) })
        }
    }

    @ViewBuilder
    private var undoToast: some View {
        if let advanced {
            HStack(spacing: metrics.spacing.m) {
                Text(advanced.message).typed(.meta).foregroundStyle(Palette.ink).lineLimit(2)
                Button("되돌리기") {
                    do {
                        if try advanced.undo() {
                            SaveStatus.shared.flush(store)
                        } else {
                            errorMessage = "그사이 바뀌거나 삭제되어 되돌릴 수 없어요."
                        }
                    } catch { errorMessage = error.localizedDescription }
                    self.advanced = nil
                }
                .buttonStyle(.text(Palette.accent))
                .fixedSize()
            }
            .padding(.horizontal, metrics.spacing.l)
            .frame(minHeight: metrics.listRowHeight)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: metrics.rowRadius))
            .overlay { RoundedRectangle(cornerRadius: metrics.rowRadius).strokeBorder(Palette.hairline) }
            .padding(.bottom, metrics.minHitTarget + metrics.spacing.l)
            .task(id: advanced.token) {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled, self.advanced?.token == advanced.token else { return }
                withAnimation(Motion.quick) { self.advanced = nil }
            }
        }
    }

    private var completingTitle: String {
        guard let task = completing, case .askAboutSubtasks(let count) = store.completionPlan(for: task) else { return "" }
        return "하위 태스크 \(count)개도 함께 완료할까요?"
    }

    private func commitRename() {
        guard let board = renaming else { return }
        perform {
            board.title = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
            board.updatedAt = .now
        }
        renaming = nil
    }

    private func reveal(_ board: Board) {
        expanded.formUnion(board.ancestors.map(\.id))
        selection = board.id
    }

    private func deleteMessage(for board: Board) -> String {
        let inside = board.descendants.count
        return inside == 0
            ? "이 보드와 안의 모든 카드가 삭제돼요."
            : "안에 있는 하위 보드·태스크·일정 \(inside)개와 모든 카드가 함께 삭제돼요."
    }

    /// Runs a change, saves, and shows any error instead of failing silently.
    @discardableResult
    private func perform(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            guard SaveStatus.shared.flush(store) else { return false }
            feedback += 1
            return true
        } catch MoveError.wouldCreateCycle {
            errorMessage = "보드를 자기 자신이나 그 하위 보드 안으로 옮길 수 없어요."
        } catch {
            errorMessage = error.localizedDescription
        }
        return false
    }

    private func isPresent<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}
