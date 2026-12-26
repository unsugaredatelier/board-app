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

    @State private var now = Date.now

    private var unsortedCount: Int { inbox.filter(\.isUnsorted).count }

    /// Tasks due today or overdue, outside Archives.
    private var todayCount: Int {
        let query = TaskQuery(dateFilter: .today)
        return openTasks.filter { query.matches($0, category: $0.category, now: now) || TaskQuery.isOverdue($0, now: now) && $0.category != .archives }.count
    }

    private var overdueCount: Int {
        openTasks.filter { TaskQuery.isOverdue($0, now: now) && $0.category != .archives }.count
    }

    var body: some View {
        List(selection: $selection) {
            Section {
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
                let roots = boards.filter { $0.parent == nil && $0.rootCategory == category }
                Section {
                    ForEach(roots) { board in
                        SidebarNode(board: board, selection: selection, expanded: $expanded, actions: actions)
                    }
                } header: {
                    CategoryHeader(category: category) { actions.newBoard(category) }
                        .dropDestination(for: String.self) { items, _ in
                            actions.drop(items, .category(category))
                        }
                }
            }
        }
        .tint(Palette.ink)
        #if os(macOS)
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
                if DeviceClass.current == .phone {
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
                SyncStatusBadge(sync: sync)
                    .padding(.horizontal, metrics.spacing.l)
                    .padding(.vertical, metrics.spacing.m)
            }
            #if os(iOS)
            // Without it the headers scrolling past show through the status text.
            .background(DeviceClass.current == .phone ? Color(uiColor: .systemGroupedBackground) : .clear)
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
            addButton.opacity(hovering ? 1 : 0.72)
            #else
            // Always there, so a finger can add a board (hover only exists with a Pencil or pointer).
            addButton
            #endif
        }
        .padding(.top, metrics.spacing.l)
        .padding(.bottom, metrics.spacing.xxs)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: hovering)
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
    let selection: Destination?
    @Binding var expanded: Set<UUID>
    let actions: BoardActions
    var depth = 0

    var body: some View {
        let children = board.subBoards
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
                SidebarNode(board: child, selection: selection, expanded: $expanded, actions: actions, depth: depth + 1)
            }
        }
        #else
        if children.isEmpty {
            row
        } else {
            DisclosureGroup(isExpanded: isExpanded) {
                ForEach(children) { child in
                    SidebarNode(board: child, selection: selection, expanded: $expanded, actions: actions)
                }
            } label: {
                row
            }
        }
        #endif
    }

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

    private var row: some View {
        Text(board.displayTitle)
            .typed(.row)
            .lineLimit(1)
            .foregroundStyle(board.title.isEmpty ? Palette.ink3 : Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tag(Destination.board(board.id))
            .sidebarSelection(selection == .board(board.id))
        .contextMenu { BoardMenuItems(board: board, actions: actions) }
        .draggable(board.id.uuidString) {
            Text(board.displayTitle)
                .typed(.rowStrong)
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairlineStrong, lineWidth: 1))
        }
        .dropDestination(for: String.self) { items, _ in
            actions.drop(items, .board(board))
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { actions.delete(board) } label: { Label("삭제", systemImage: "trash") }
            Button { actions.move(board) } label: { Label("이동", systemImage: "folder") }
                .tint(Palette.ink2)
        }
    }
}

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
