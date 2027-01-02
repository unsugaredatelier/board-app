import SwiftUI
import Combine
import SwiftData
import BoardCore
import BoardData

struct Sidebar: View {
    let boards: [Board]
    @Binding var selection: Destination?
    @Binding var expanded: Set<UUID>
    let actions: BoardActions

    @Environment(SyncMonitor.self) private var sync
    @Environment(ChromeLayout.self) private var chrome
    @Environment(\.metrics) private var metrics
    private static let openTaskFilter: Predicate<Board> = #Predicate<Board> { board in
        board.roleRaw == "task" && board.isCompleted == false
    }
    @Query(filter: openTaskFilter) private var openTasks: [Board]

    private static let inboxFilter: Predicate<Board> = #Predicate<Board> { $0.categoryRaw == "inbox" }
    @Query(filter: inboxFilter) private var inbox: [Board]

    @State private var drag = SidebarDrag()
    /// iPhone and iPad: rows show handles to put them in order. A long press there opens the menu,
    /// so it can't also pick a row up.
    @State private var ordering = false
    @AffiliationLens private var lens
    @State private var now = Date.now
    #if os(macOS)
    @FocusState private var focused: Bool
    #endif

    private var unsortedCount: Int { inbox.filter(\.isUnsorted).count }

    /// Tasks due today or overdue, outside Archives.
    private var todayCount: Int {
        let query = TaskQuery(dateFilter: .today)
        return openTasks.filter { lens.shows($0) }.filter { query.matches($0, category: $0.category, now: now) || TaskQuery.isOverdue($0, now: now) && $0.category != .archives }.count
    }

    private var overdueCount: Int {
        openTasks.filter { lens.shows($0) && TaskQuery.isOverdue($0, now: now) && $0.category != .archives }.count
    }

    private func open(_ board: Board) {
        selection = .board(board.id)
        #if os(macOS)
        focused = true // the arrow keys go on from here
        #endif
    }

    var body: some View {
        let names = AffiliationNames(lens.all)
        let undecided = lens.all.isEmpty ? [] : lens.undecided(in: boards)
        List(selection: $selection) {
            Section {
                Group {
                    if lens.all.isEmpty {
                        Button("소속 만들기") { actions.editAffiliations() }
                            .buttonStyle(.text(Palette.accent))
                    } else {
                        AffiliationSwitch(edit: actions.editAffiliations)
                    }
                    if !undecided.isEmpty {
                        Button("소속을 정할 보드 \(undecided.count)") { actions.editAffiliations() }
                            .buttonStyle(.text(Palette.accent))
                            .accessibilityIdentifier("affiliation.undecided")
                    }
                }
                .selectionDisabled()
                if DeviceClass.current != .phone {
                    Button { actions.capture() } label: { DestinationRow(title: "등록", symbol: "text.badge.plus") }
                        .buttonStyle(.plain)
                        .help("막 적으면 알아서 분류해요 (⌥⌘N)")
                        .accessibilityIdentifier("capture.open")
                        .selectionDisabled()
                }
                DestinationRow(title: "태스크", symbol: "checklist", count: todayCount, urgent: overdueCount > 0)
                    .tag(Destination.tasks)
                    .sidebarSelection(selection == .tasks)
                DestinationRow(title: "수집함", symbol: "tray", count: unsortedCount)
                    .tag(Destination.inbox)
                    .sidebarSelection(selection == .inbox)
                DestinationRow(title: "캘린더", symbol: "calendar")
                    .tag(Destination.calendar)
                    .sidebarSelection(selection == .calendar)
                DestinationRow(title: "그래프", symbol: "point.3.connected.trianglepath.dotted")
                    .tag(Destination.graph)
                    .sidebarSelection(selection == .graph)
            }
            ForEach(BoardCategory.sections) { category in
                let roots = boards.filter { $0.parent == nil && $0.rootCategory == category && lens.showsBranch($0) }
                Section {
                    if ordering {
                        // One plain row per board: sub-boards stay folded and go along.
                        ForEach(roots) { board in
                            Text(board.displayTitle)
                                .typed(.row)
                                .lineLimit(1)
                                .foregroundStyle(board.title.isEmpty ? Palette.ink3 : Palette.ink)
                        }
                        .onMove { from, to in
                            guard let last = roots.last else { return }
                            let moved = from.map { roots[$0].id.uuidString }
                            if to < roots.count {
                                _ = actions.place(moved, .before, roots[to])
                            } else {
                                _ = actions.place(moved, .after, last)
                            }
                        }
                    } else {
                        ForEach(roots) { board in
                            SidebarNode(board: board, siblings: roots, selection: selection, open: open, expanded: $expanded, actions: actions, drag: drag, lens: lens, names: names)
                        }
                    }
                } header: {
                    CategoryHeader(
                        category: category,
                        sort: roots.count > 1 && !ordering ? { actions.sort(.category(category), $0) } : nil,
                        reorder: { withAnimation(Motion.standard) { ordering = true } }
                    ) {
                        actions.newBoard(category)
                    }
                        .dropDestination(for: String.self) { items, _ in
                            actions.drop(items, .category(category))
                        }
                }
            }
        }
        .tint(Palette.ink)
        #if os(iOS)
        .environment(\.editMode, .constant(ordering ? .active : .inactive))
        .onChange(of: selection) { ordering = false }
        #endif
        #if os(macOS)
        .focused($focused)
        .background(PlainTableSelection(selection: selection))
        #endif
        .environment(\.defaultMinListRowHeight, metrics.sidebarRowHeight)
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { now = $0 }
        .listStyle(.sidebar)
        #if os(iOS)
        .listSectionSpacing(DeviceClass.current == .phone ? .compact : .default)
        #endif
        .navigationTitle("보드")
        .toolbar {
            #if os(iOS)
            if DeviceClass.current == .pad {
                // Replaces the system toggle, which could go missing once the sidebar was hidden.
                ToolbarItem(placement: .topBarLeading) {
                    Button("사이드바 숨기기", systemImage: "sidebar.left") { actions.toggleSidebar() }
                        .help("사이드바 숨기기 (⌃⌘S)")
                }
            }
            #endif
            ToolbarItem(placement: .primaryAction) {
                if ordering {
                    Button("완료") { withAnimation(Motion.standard) { ordering = false } }
                } else if DeviceClass.current == .phone {
                    Menu {
                        ForEach(BoardCategory.sections) { category in
                            Button(category.displayName, systemImage: category.symbol) { actions.newBoard(category) }
                        }
                    } label: {
                        Label("새 보드", systemImage: "square.and.pencil")
                    } primaryAction: {
                        actions.newBoard(nil)
                    }
                } else {
                    Button("새 보드", systemImage: "square.and.pencil") { actions.newBoard(nil) }
                        .help("새 보드 (⌘N)")
                }
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if DeviceClass.current != .phone { chrome.sidebar = frame }
        }
        .onDisappear { chrome.sidebar = .zero }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Hairline()
                HStack(spacing: metrics.spacing.m) {
                    SyncStatusBadge(sync: sync)
                    if AnywhereSync.shared.isAvailable {
                        Button { actions.showAnywhere() } label: {
                            Image(systemName: "link.icloud").typed(.caption).foregroundStyle(Palette.ink3)
                                .frame(minWidth: metrics.minHitTarget * 0.8, minHeight: metrics.minHitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("어디서나 클로드")
                        .accessibilityIdentifier("anywhere.open")
                        .help("어디서나 클로드")
                    }
                    if DeviceClass.current == .phone {
                        CaptureButton(actions: actions)
                            .buttonStyle(.text(Palette.accent))
                            .fixedSize()
                    }
                }
                    .padding(.horizontal, metrics.spacing.l)
                    .padding(.vertical, metrics.spacing.m)
            }
            #if os(iOS)
            // Without it the headers scrolling past show through the status text.
            .background(DeviceClass.current == .phone ? Color(uiColor: .systemGroupedBackground) : .clear)
            #else
            // The same for boards: they showed through and looked clickable there.
            .background(.bar)
            #endif
        }
    }
}

private extension View {
    /// The Mac's own highlight is a solid vermilion that ink and accent text sink into, so the
    /// selected row gets the quiet graphite fill instead. It looks the same in an inactive window.
    @ViewBuilder
    func sidebarSelection(_ selected: Bool) -> some View {
        #if os(macOS)
        listRowBackground(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selected ? Palette.fillStrong : Color.clear)
                .padding(.horizontal, 10)
        )
        #else
        self
        #endif
    }
}

#if os(macOS)
/// Turns off the highlight AppKit draws in the sidebar's table; SwiftUI has no setting for it.
/// Selection itself, including the arrow keys, stays the list's own.
private struct PlainTableSelection: NSViewRepresentable {
    /// Only here so a change of selection checks the table again.
    let selection: Destination?

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            // The table may not exist until the list has laid out.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                var ancestor = self.superview
                while let view = ancestor {
                    if let table = Self.table(in: view) {
                        if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
                        return
                    }
                    ancestor = view.superview
                }
            }
        }

        private static func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews {
                if let table = table(in: child) { return table }
            }
            return nil
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.apply() }
}
#endif

private struct CategoryHeader: View {
    let category: BoardCategory
    /// `nil` when there is nothing to put in order.
    let sort: ((BoardSort) -> Void)?
    /// Starts putting boards in order by hand (iPhone and iPad; on the Mac they are just dragged).
    let reorder: () -> Void
    let add: () -> Void
    @State private var hovering = false
    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
            Text(category.index)
                .typed(.index)
                .foregroundStyle(Palette.ink3)
            Text(category.displayName)
                .typed(.label)
                .tracking(category.displayName.isHangul ? 0.3 : 0)
                .foregroundStyle(Palette.ink2)
            Spacer()
            #if !os(iOS)
            if let sort { sortMenu(sort).opacity(hovering ? 1 : 0.72) }
            addButton.opacity(hovering ? 1 : 0.72)
            #else
            // Always there, so a finger can reach them (hover only exists with a Pencil or pointer).
            if let sort { sortMenu(sort) }
            addButton
            #endif
        }
        .padding(.top, metrics.spacing.l)
        .padding(.bottom, metrics.spacing.xxs)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: hovering)
    }

    private func sortMenu(_ sort: @escaping (BoardSort) -> Void) -> some View {
        let phone = DeviceClass.current == .phone
        let touch = DeviceClass.current != .mac
        return Menu {
            #if os(iOS)
            Button("직접 순서 바꾸기", systemImage: "line.3.horizontal", action: reorder)
            Divider()
            #endif
            BoardSortButtons(sort: sort)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: phone ? 13 : touch ? 12 : 10, weight: .medium))
                .foregroundStyle(touch ? Palette.ink2 : Palette.ink3)
                .frame(width: touch ? 44 : 20, height: DeviceClass.current == .pad ? 44 : 20)
                .contentShape(Rectangle().inset(by: phone ? -12 : 0))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("\(category.displayName) 정렬")
        .accessibilityLabel("\(category.displayName) 정렬")
    }

    private var addButton: some View {
        let phone = DeviceClass.current == .phone
        let touch = DeviceClass.current != .mac
        // On iPhone the button takes less height than its 44pt touch area, so six empty areas
        // still fit on the first screen.
        let height: CGFloat = DeviceClass.current == .pad ? 44 : 20
        return Button(action: add) {
            Image(systemName: "plus")
                .font(.system(size: phone ? 16 : touch ? 14 : 12, weight: .medium))
                .foregroundStyle(hovering ? Palette.accent : touch ? Palette.ink2 : Palette.ink3)
                .frame(width: touch ? 44 : 20, height: height)
                .contentShape(Rectangle().inset(by: phone ? -12 : touch ? -8 : 0))
        }
        .buttonStyle(.plain)
        .padding(.trailing, phone ? -8 : 0) // in line with the rows' chevrons
        .help("\(category.displayName)에 새 보드")
        .accessibilityLabel("\(category.displayName)에 새 보드")
    }
}

/// Tasks, calendar, graph: the only rows with icons.
private struct DestinationRow: View {
    let title: String
    let symbol: String
    var count: Int = 0
    var urgent = false
    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(spacing: metrics.spacing.s) {
            Image(systemName: symbol)
                .imageScale(.medium)
                .foregroundStyle(Palette.ink2)
                .frame(width: DeviceClass.current == .mac ? 20 : 28)
            Text(title).typed(.row).foregroundStyle(Palette.ink)
            Spacer(minLength: 0)
            if count > 0 {
                Text("\(count)").typed(.index).foregroundStyle(urgent ? Palette.accent : Palette.ink3)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sidebar.\(symbol)")
    }
}

/// One board in the sidebar, with its sub-boards nested below.
struct SidebarNode: View {
    let board: Board
    /// The boards on its level, itself included, as shown.
    let siblings: [Board]
    let selection: Destination?
    /// The Mac's way to select a board with a click; see `row`.
    let open: (Board) -> Void
    @Binding var expanded: Set<UUID>
    let actions: BoardActions
    let drag: SidebarDrag
    let lens: AffiliationLens
    let names: AffiliationNames
    var depth = 0
    #if os(macOS)
    @State private var rowHeight: CGFloat = 0
    #endif

    var body: some View {
        let children = board.subBoards.filter { lens.showsBranch($0) }
        #if os(iOS)
        // On iPhone and iPad a DisclosureGroup row only expands when tapped, so a board with
        // sub-boards could not be opened from the sidebar. The row opens the board; the chevron expands.
        row
            .padding(.leading, CGFloat(depth) * 16)
            .overlay(alignment: .trailing) {
                if !children.isEmpty { chevron }
            }
        if !children.isEmpty, expanded.contains(board.id) {
            ForEach(children) { child in
                SidebarNode(board: child, siblings: children, selection: selection, open: open, expanded: $expanded, actions: actions, drag: drag, lens: lens, names: names, depth: depth + 1)
            }
        }
        #else
        if children.isEmpty {
            row
        } else {
            DisclosureGroup(isExpanded: isExpanded) {
                ForEach(children) { child in
                    SidebarNode(board: child, siblings: children, selection: selection, open: open, expanded: $expanded, actions: actions, drag: drag, lens: lens, names: names)
                }
            } label: {
                row
            }
        }
        #endif
    }

    private var hasChevron: Bool { board.subBoards.contains { lens.showsBranch($0) } }

    private var chevron: some View {
        let open = expanded.contains(board.id)
        return Button {
            withAnimation(Motion.quick) { isExpanded.wrappedValue.toggle() }
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.ink3)
                .rotationEffect(.degrees(open ? 90 : 0))
                .frame(width: 44, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(open ? "\(board.displayTitle) 접기" : "\(board.displayTitle) 펼치기")
    }

    private var isExpanded: Binding<Bool> {
        Binding(
            get: { expanded.contains(board.id) },
            set: { open in
                if open { expanded.insert(board.id) } else { expanded.remove(board.id) }
            }
        )
    }

    /// Marked where the affiliation is set. While one is shown, only boards shared with another are.
    private var marked: Bool {
        board.ownAffiliations != nil && (lens.scope == nil || board.affiliations.count > 1)
    }

    private var row: some View {
        #if os(macOS)
        // On the Mac `.onDrag` and `.onDrop` each keep a click from reaching the list, so the row
        // selects its board itself. The tag and background sit outside them, or the list loses both.
        content
            .contentShape(Rectangle())
            .onDrag { drag.begin(board) } preview: { dragPreview }
            // Rows leave a gap between their texts. Reaching into it lets a board be dropped between two others.
            .padding(.vertical, Self.dropReach)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeight = $0 }
            .overlay { dropMark }
            .onDrop(of: [.text], delegate: SidebarDropDelegate(
                drag: drag, board: board, height: rowHeight,
                opensBelow: expanded.contains(board.id) && hasChevron, actions: actions
            ))
            .simultaneousGesture(TapGesture().onEnded { open(board) })
            .padding(.vertical, -Self.dropReach)
            .tag(Destination.board(board.id))
            .sidebarSelection(selection == .board(board.id))
            .contextMenu { BoardMenuItems(board: board, actions: actions, siblings: siblings) }
            .swipeActions(edge: .trailing) { swipeButtons }
        #else
        content
            .padding(.trailing, hasChevron ? 40 : 0)
            // The empty part next to a short title opens the menu and drags too.
            .contentShape(Rectangle())
            .tag(Destination.board(board.id))
            .contextMenu { BoardMenuItems(board: board, actions: actions, siblings: siblings) }
            .onDrag { drag.begin(board) } preview: { dragPreview }
            .dropDestination(for: String.self) { items, _ in
                actions.drop(items, .board(board))
            }
            .swipeActions(edge: .trailing) { swipeButtons }
        #endif
    }

    private var content: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(board.displayTitle)
                .typed(.row)
                .lineLimit(1)
                .foregroundStyle(board.title.isEmpty ? Palette.ink3 : Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if marked { AffiliationTag(board: board, names: names) }
        }
    }

    @ViewBuilder
    private var swipeButtons: some View {
        Button(role: .destructive) { actions.delete(board) } label: { Label("삭제", systemImage: "trash") }
        Button { actions.move(board) } label: { Label("이동", systemImage: "folder") }
            .tint(Palette.ink2)
    }
}

extension SidebarNode {
    private var dragPreview: some View {
        Text(board.displayTitle)
            .typed(.rowStrong)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairlineStrong, lineWidth: 1))
    }

    #if os(macOS)
    /// Rows meet without a gap: a drop exactly between two of them must count too.
    private static var dropReach: CGFloat { 8 }

    /// Where the dragged board would land: a line between two rows, or a frame around the board it goes into.
    @ViewBuilder
    private var dropMark: some View {
        if drag.target?.board == board.id {
            switch drag.target?.spot {
            case .before: dropLine.frame(maxHeight: .infinity, alignment: .top)
            case .after: dropLine.frame(maxHeight: .infinity, alignment: .bottom)
            default:
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Palette.accent, lineWidth: 1.5)
                    .padding(.horizontal, -6)
                    .allowsHitTesting(false)
            }
        }
    }

    private var dropLine: some View {
        Capsule().fill(Palette.accent).frame(height: 2).allowsHitTesting(false)
    }
    #endif
}

/// The board being dragged in the sidebar and where it would land.
@Observable
final class SidebarDrag {
    enum Spot { case before, inside, after }
    struct Target: Equatable {
        let board: UUID
        let spot: Spot
    }

    @ObservationIgnored fileprivate var dragged: UUID?
    @ObservationIgnored private var landed = false
    fileprivate(set) var target: Target?

    func begin(_ board: Board) -> NSItemProvider {
        dragged = board.id
        target = nil
        landed = false
        return NSItemProvider(object: board.id.uuidString as NSString)
    }

    fileprivate func mark(_ next: Target?) {
        guard !landed, target != next else { return }
        target = next
    }

    /// The rows move as the drop lands, and the one now under the pointer reports the drag once more.
    /// Without the pause its mark would stay behind.
    fileprivate func land() {
        dragged = nil
        target = nil
        landed = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            landed = false
        }
    }
}

#if os(macOS)
/// A sidebar board dropped on a row's upper or lower third goes next to it, in the middle inside it.
/// Anything else dragged here (from the inbox) always goes inside.
private struct SidebarDropDelegate: DropDelegate {
    let drag: SidebarDrag
    let board: Board
    let height: CGFloat
    /// Its sub-boards are listed right below, so "after it" can't be shown there.
    let opensBelow: Bool
    let actions: BoardActions

    func dropEntered(info: DropInfo) { follow(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        follow(info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        // The next row may already have taken over.
        if drag.target?.board == board.id { drag.target = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        // Land where the mark is.
        let spot = drag.target?.board == board.id ? drag.target!.spot : spot(info)
        let dragged = drag.dragged
        drag.land()
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { text, _ in
            guard let id = text as? String else { return }
            Task { @MainActor in
                // An abandoned sidebar drag leaves its id behind, so what was really dropped decides.
                let own = id == dragged?.uuidString
                if own, id == board.id.uuidString { return }
                switch own ? spot : .inside {
                case .before: _ = actions.place([id], .before, board)
                case .after: _ = actions.place([id], .after, board)
                case .inside: _ = actions.drop([id], .board(board))
                }
            }
        }
        return true
    }

    private func follow(_ info: DropInfo) {
        drag.mark(drag.dragged == board.id ? nil : SidebarDrag.Target(board: board.id, spot: spot(info)))
    }

    private func spot(_ info: DropInfo) -> SidebarDrag.Spot {
        guard drag.dragged != nil, height > 0 else { return .inside }
        if info.location.y < height / 3 { return .before }
        if info.location.y > height * 2 / 3, !opensBelow { return .after }
        return .inside
    }
}
#endif

struct SyncStatusBadge: View {
    let sync: SyncMonitor
    @State private var showingDetails = false

    var body: some View {
        Button {
            if sync.issue != nil { showingDetails = true }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(sync.summary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if sync.issue != nil {
                    Image(systemName: "info.circle")
                }
            }
            .typed(.caption)
            .foregroundStyle(isFailed ? Palette.accent : Palette.ink3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sync.issue == nil)
        .accessibilityElement(children: .combine)
        .accessibilityHint(sync.issue != nil ? "자세히 보기" : "")
        .popover(isPresented: $showingDetails, arrowEdge: .top) {
            if let issue = sync.issue {
                SyncIssueDetails(issue: issue)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private var isFailed: Bool {
        if case .failed = sync.state { true } else { false }
    }

    private var symbol: String {
        switch sync.state {
        case .idle: "icloud"
        case .syncing: "arrow.triangle.2.circlepath.icloud"
        case .succeeded: "checkmark.icloud"
        case .waiting: "icloud.slash"
        case .failed: "exclamationmark.icloud"
        }
    }
}

/// What a sync problem means and what to do, with CloudKit's own detail to copy for the developer.
private struct SyncIssueDetails: View {
    let issue: SyncIssue
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(issue.message)
                    .typed(.title)
                    .foregroundStyle(Palette.ink)
                Text(issue.advice)
                    .typed(.row)
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Hairline()
                Text("자세한 내용")
                    .typed(.label)
                    .foregroundStyle(Palette.ink3)
                Text(issue.detail)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Palette.ink2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Button(copied ? "복사했어요" : "자세한 내용 복사", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    copy(issue.detail)
                    copied = true
                }
                .typed(.button)
                .foregroundStyle(Palette.ink)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(idealWidth: 360, maxWidth: 420, idealHeight: 320)
        .background(Palette.surface)
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
