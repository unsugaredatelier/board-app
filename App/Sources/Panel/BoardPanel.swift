import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// The side panel of a board. Tasks and events each have their own tab: tasks grouped by due date,
/// events as an agenda by day. Selecting one (here or on the canvas) shows its details in place of
/// the lists, with a way back; a sub-board or document is previewed under them.
struct BoardPanel: View {
    let board: Board
    let actions: BoardActions
    @Binding var selection: UUID?
    var openDocument: (CanvasItem) -> Void = { _ in }

    enum Tab: String { case tasks, events }

    /// What the add field will create. `item` is a real board that isn't stored until it is added,
    /// so the form is the very card used for editing.
    private struct Draft {
        var text = ""
        var item: Board

        init(_ tab: Tab) {
            item = Board(title: "", role: tab == .tasks ? .task : .event)
            if tab == .events {
                let start = EventTiming.suggestedStart()
                item.startDate = start
                item.endDate = start.addingTimeInterval(3600)
            }
        }
    }

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @AppStorage("panel.tab") private var tab: Tab = .tasks
    @AppStorage("panel.showCompleted") private var showCompleted = false
    @State private var showPast = false
    /// The add form, kept per tab so switching never loses a half-filled one.
    @State private var drafts: [Tab: Draft] = [:]
    /// Whether the add form shows its dates, repeat and alarms.
    @State private var addingFields = false
    /// The tab whose new item is waiting for a failed save to be retried.
    @State private var pending: Tab?
    @State private var openGroups: Set<UUID> = []
    @FocusState private var quickFocused: Bool

    private var store: BoardStore { BoardStore(context: context) }
    private var role: BoardRole { tab == .tasks ? .task : .event }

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
        VStack(spacing: 0) {
            if DeviceClass.current == .phone, SaveStatus.shared.issue != nil { SaveNotice() }
            if let selected = selectedSchedule {
                detail(selected.role == .task ? "태스크" : "일정", of: selected) {
                    ScheduleInspector(board: selected, actions: actions)
                }
                .id(selected.id)
            } else {
                lists
                // The lists stay put; the canvas card is previewed under them. On iPhone the sheet is
                // opened for the lists alone.
                if DeviceClass.current != .phone, !quickFocused, !addingFields, let preview = selectedPreview {
                    VStack(spacing: 0) {
                        Hairline()
                        CardPreview(card: preview, actions: actions, openDocument: openDocument)
                            .padding(metrics.spacing.l)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        // The panel is as tall as the window, whatever it holds.
        .frame(minHeight: 0, idealHeight: 480, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity)
        .background(Palette.surface)
        .tint(Palette.ink)
        .onChange(of: selection) {
            // Going back lands on the list the item belongs to.
            if let role = selectedSchedule?.role { tab = role == .task ? .tasks : .events }
        }
        .onChange(of: SaveStatus.shared.issue) { _, issue in
            guard issue == nil, let done = pending else { return }
            pending = nil
            finishAdding(done)
        }
        .onChange(of: quickFocused) { _, focused in
            if focused { openFields() }
        }
        .onAppear { if DemoData.opensAddForm { openDemoForm() } }
        .onChange(of: tab) { if addingFields || quickFocused { openFields() } }
    }

    // MARK: Details

    private func detail<Content: View>(_ back: String, of item: Board, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: metrics.spacing.s) {
                Button { withAnimation(Motion.quick) { selection = nil } } label: {
                    HStack(spacing: metrics.spacing.xs) {
                        Image(systemName: "chevron.left").imageScale(.small)
                        Text(back)
                    }
                    .frame(minHeight: metrics.minHitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.text(Palette.ink2))
                .accessibilityLabel("목록으로")
                .accessibilityIdentifier("panel.back")
                Spacer(minLength: 0)
                Menu { menuItems(item) } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Palette.ink2)
                        .frame(width: metrics.minHitTarget, height: metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("항목 작업")
            }
            .padding(.horizontal, metrics.spacing.l)
            .padding(.top, topPadding)
            ScrollView {
                content()
                    .padding(.horizontal, metrics.spacing.l)
                    .padding(.vertical, metrics.spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // MARK: Lists

    /// Clears the grabber of the iPhone sheet.
    private var topPadding: CGFloat { DeviceClass.current == .phone ? metrics.spacing.xl : metrics.spacing.m }

    private var lists: some View {
        let tasks = Panel.tasks(of: board)
        let agenda = Panel.agenda(of: board)
        return VStack(spacing: 0) {
            VStack(spacing: metrics.spacing.m) {
                PanelTabs(tab: $tab, tasks: tasks.openCount, events: agenda.upcomingCount)
                PanelQuickAdd(role: role, text: draftText, expanded: addingFields,
                              focused: $quickFocused, disabled: pending != nil, toggleFields: toggleFields, submit: addQuick)
            }
            .padding(.horizontal, metrics.spacing.l)
            .padding(.top, topPadding)
            .padding(.bottom, metrics.spacing.xs)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if addingFields, pending == nil, let draft = drafts[tab] {
                        ScheduleFields(board: draft.item)
                            .id(draft.item.id)
                            .padding(.horizontal, metrics.spacing.l)
                            .padding(.top, metrics.spacing.xs)
                            .transition(.opacity)
                    }
                    if tab == .tasks { taskList(tasks) } else { eventList(agenda) }
                    subBoards
                    backlinks
                }
                .padding(.bottom, metrics.spacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            // Opening the form or adding an item starts from the top, where it shows.
            .id(addingFields)
        }
    }

    @ViewBuilder
    private func taskList(_ tasks: PanelTasks<Board>) -> some View {
        if tasks.sections.isEmpty {
            emptyNote("할 일이 없어요", "위 칸에 적고 리턴을 누르면 바로 추가돼요.")
        }
        ForEach(tasks.sections, id: \.bucket) { section in
            header(section.bucket.panelTitle, count: section.tasks.count,
                   color: section.bucket == .overdue ? Palette.accent : Palette.ink)
            ForEach(section.tasks, id: \.node.id) { line in
                taskRow(line.node, depth: line.depth, bucket: section.bucket)
            }
        }
        if !tasks.completed.isEmpty {
            foldHeader("완료", count: tasks.completed.count, open: $showCompleted)
            if showCompleted {
                ForEach(tasks.completed.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }) { task in
                    taskRow(task)
                }
            }
        }
    }

    @ViewBuilder
    private func eventList(_ agenda: PanelAgenda<Board>) -> some View {
        if agenda.upcomingCount == 0 {
            emptyNote("다가오는 일정이 없어요", "위 칸에 적고 날짜와 시간을 고르면 돼요.")
        }
        ForEach(Array(agenda.days.enumerated()), id: \.element.day) { index, group in
            if index == 0 || !Calendar.current.isDate(group.day, equalTo: agenda.days[index - 1].day, toGranularity: .month) {
                header(monthTitle(group.day), count: nil)
            }
            HStack(alignment: .top, spacing: metrics.spacing.m) {
                AgendaDate(day: group.day)
                VStack(spacing: metrics.spacing.s) {
                    ForEach(group.events) { event in eventRow(event) }
                }
            }
            .padding(.horizontal, metrics.spacing.l)
            .padding(.bottom, metrics.spacing.m)
        }
        if !agenda.undated.isEmpty {
            header("날짜 없음", count: agenda.undated.count)
            eventStack(agenda.undated)
        }
        if !agenda.past.isEmpty {
            foldHeader("지난 일정", count: agenda.past.count, open: $showPast)
            if showPast { eventStack(agenda.past, past: true) }
        }
    }

    private func eventStack(_ events: [Board], past: Bool = false) -> some View {
        VStack(spacing: metrics.spacing.s) {
            ForEach(events) { event in eventRow(event, past: past, showsDay: true) }
        }
        .padding(.horizontal, metrics.spacing.l)
    }

    private func monthTitle(_ day: Date) -> String {
        let sameYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        return sameYear ? day.formatted(.dateTime.month(.wide)) : day.formatted(.dateTime.year().month(.wide))
    }

    // MARK: Sub-boards and links

    /// One list of sub-boards. A row opens the board; its count expands what the current tab shows.
    @ViewBuilder
    private var subBoards: some View {
        let subs = board.subBoards
        if !subs.isEmpty {
            let groups = Panel.contents(for: board).groups
            header("하위 보드", count: nil)
            ForEach(subs) { sub in
                let items = (groups.first { $0.board.id == sub.id }?.items ?? []).filter { $0.role == role }
                subBoardLabel(sub, count: items.count)
                if !items.isEmpty && openGroups.contains(sub.id) {
                    if tab == .tasks {
                        ForEach(items) { item in taskRow(item, depth: max(1, item.depth - sub.depth)) }
                    } else {
                        eventStack(items).padding(.bottom, metrics.spacing.s)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var backlinks: some View {
        let links = LinkCache.shared.backlinks(to: board, in: context)
        if !links.isEmpty {
            header("연결된 보드", count: nil)
            ForEach(links) { source in
                Button { actions.select(source.id) } label: {
                    HStack(spacing: metrics.spacing.s) {
                        rowIcon("link")
                        VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                            Text(source.displayTitle).typed(.row).foregroundStyle(Palette.ink)
                            Text(source.breadcrumb.replacingOccurrences(of: " › ", with: " / "))
                                .typed(.meta)
                                .foregroundStyle(Palette.ink2)
                                .truncationMode(.middle)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, metrics.rowVerticalPadding)
                    .padding(.horizontal, metrics.spacing.l - metrics.spacing.s)
                    .frame(minHeight: metrics.listRowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .panelRowHighlight()
                .padding(.horizontal, metrics.spacing.s)
            }
        }
    }

    /// Board title opens the board; the trailing count + chevron expands its items.
    private func subBoardLabel(_ sub: Board, count: Int) -> some View {
        let open = openGroups.contains(sub.id)
        let noun = tab == .tasks ? "태스크" : "일정"
        return HStack(spacing: metrics.spacing.s) {
            Button { actions.select(sub.id) } label: {
                HStack(spacing: metrics.spacing.s) {
                    rowIcon("square.on.square")
                    Text(sub.displayTitle)
                        .typed(.row)
                        .foregroundStyle(sub.title.isEmpty ? Palette.ink3 : Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: metrics.listRowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(count > 0 ? "\(noun) \(count)개" : "")
            if count > 0 {
                Button {
                    withAnimation(Motion.standard) {
                        if open { openGroups.remove(sub.id) } else { openGroups.insert(sub.id) }
                    }
                } label: {
                    HStack(spacing: metrics.spacing.xs) {
                        Text("\(count)").typed(.meta).foregroundStyle(Palette.ink2)
                        chevron(open: open)
                    }
                    .frame(minWidth: metrics.minHitTarget, minHeight: metrics.listRowHeight, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(sub.displayTitle) \(noun) \(count)개")
                .accessibilityValue(open ? "펼침" : "접힘")
                .accessibilityHint(open ? "접기" : "펼치기")
            }
        }
        .padding(.horizontal, metrics.spacing.l - metrics.spacing.s)
        .panelRowHighlight()
        .padding(.horizontal, metrics.spacing.s)
    }

    private func rowIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: DeviceClass.current == .mac ? 12 : 15))
            .foregroundStyle(Palette.ink2)
            .frame(width: metrics.checkbox)
            .accessibilityHidden(true)
    }

    private func chevron(open: Bool) -> some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Palette.ink2)
            .rotationEffect(.degrees(open ? 90 : 0))
            .accessibilityHidden(true)
    }

    // MARK: Pieces

    private func header(_ title: String, count: Int?, color: Color = Palette.ink) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.xs + 2) {
            Text(title).typed(.meta).fontWeight(.semibold).foregroundStyle(color)
            if let count { Text("\(count)").typed(.meta).foregroundStyle(Palette.ink2) }
        }
        .padding(.horizontal, metrics.spacing.l)
        .padding(.top, metrics.spacing.l)
        .padding(.bottom, metrics.spacing.xs + 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func foldHeader(_ title: String, count: Int, open: Binding<Bool>) -> some View {
        Button { withAnimation(Motion.standard) { open.wrappedValue.toggle() } } label: {
            HStack(spacing: metrics.spacing.xs + 2) {
                Text(title).typed(.meta).fontWeight(.semibold)
                Text("\(count)").typed(.meta)
                chevron(open: open.wrappedValue)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.ink2)
            .frame(minHeight: metrics.minHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, metrics.spacing.l)
        .padding(.top, metrics.spacing.m)
        .accessibilityValue(open.wrappedValue ? "펼침" : "접힘")
    }

    private func emptyNote(_ title: String, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xs) {
            Text(title).typed(.rowStrong).foregroundStyle(Palette.ink)
            Text(message).typed(.meta).foregroundStyle(Palette.ink2)
        }
        .padding(.horizontal, metrics.spacing.l)
        .padding(.vertical, metrics.spacing.l)
    }

    private func taskRow(_ task: Board, depth: Int = 0, bucket: DueBucket? = nil) -> some View {
        PanelTaskRow(task: task, depth: depth, bucket: bucket, toggle: { task in
            withAnimation(Motion.standard) { actions.toggleTask(task) }
        }, preview: { selection = task.id }, open: { actions.select(task.id) })
            .padding(.horizontal, metrics.spacing.s)
            .contextMenu { menuItems(task) }
    }

    private func eventRow(_ event: Board, past: Bool = false, showsDay: Bool = false) -> some View {
        PanelEventRow(event: event, past: past, showsDay: showsDay,
                      preview: { selection = event.id }, open: { actions.select(event.id) })
            .contextMenu { menuItems(event) }
    }

    @ViewBuilder
    private func menuItems(_ item: Board) -> some View {
        if item.role == .task && !item.isCompleted {
            Button("오늘", systemImage: "sun.max") { reschedule(item, 0) }
            Button("내일", systemImage: "sunrise") { reschedule(item, 1) }
            Button("일주일 뒤", systemImage: "calendar") { reschedule(item, 7) }
            Divider()
        }
        Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(item.id) }
        Button("이름 변경", systemImage: "pencil") { actions.rename(item) }
        Button("이동…", systemImage: "folder") { actions.move(item) }
        Divider()
        Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(item) }
    }

    // MARK: Changes

    private func reschedule(_ task: Board, _ offset: Int) {
        guard let day = Calendar.current.date(byAdding: .day, value: offset, to: .now) else { return }
        withAnimation(Motion.standard) { task.dueDate = TaskDates.moving(task, to: day) }
        task.updatedAt = .now
        SaveStatus.shared.flush(store)
    }

    private var draftText: Binding<String> {
        Binding(get: { drafts[tab]?.text ?? "" }, set: { new in
            if drafts[tab] == nil { drafts[tab] = Draft(tab) }
            // After an item is added the form is folded; typing the next one brings it back.
            if drafts[tab]?.text.isEmpty == true, !new.isEmpty { openFields() }
            drafts[tab]?.text = new
        })
    }

    private func openFields() {
        if let draft = drafts[tab] {
            // An untouched event form left open for hours would start in the past.
            if tab == .events, draft.text.isEmpty, (draft.item.startDate ?? .now) < .now { drafts[tab] = Draft(tab) }
        } else {
            drafts[tab] = Draft(tab)
        }
        withAnimation(Motion.quick) { addingFields = true }
    }

    private func openDemoForm() {
        var draft = Draft(tab)
        draft.text = tab == .tasks ? "월세 보내기" : "킥오프 미팅"
        if tab == .tasks {
            let rule = Recurrence(frequency: .monthly, anchorDay: 25, workday: .onOrAfterDay)
            draft.item.dueDate = rule.firstOccurrence(onOrAfter: Calendar.current.startOfDay(for: .now))
            draft.item.recurrence = rule
        }
        drafts[tab] = draft
        addingFields = true
    }

    private func toggleFields() {
        guard addingFields else { return openFields() }
        withAnimation(Motion.quick) { addingFields = false }
        if drafts[tab]?.text.isEmpty == true {
            // Folded with nothing typed: called off.
            drafts[tab] = nil
            quickFocused = false
        }
    }

    /// Goes to the board's "미배치" tray; drag it onto the canvas whenever.
    private func addQuick() {
        guard pending == nil, let draft = drafts[tab] else { return }
        let title = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        draft.item.title = title
        store.add(draft.item, to: board)
        guard SaveStatus.shared.flush(store) else { pending = tab; return }
        finishAdding(tab)
        quickFocused = true
    }

    /// The form folds so the new item is in view; the field keeps the keyboard for the next one.
    private func finishAdding(_ tab: Tab) {
        drafts[tab] = nil
        withAnimation(Motion.standard) { addingFields = false }
    }
}

extension DueBucket {
    var panelTitle: String {
        switch self {
        case .overdue: "기한 지남"
        case .today: "오늘"
        case .tomorrow: "내일"
        case .week: "다음 7일"
        case .later: "이후"
        case .undated: "날짜 없음"
        }
    }
}

/// "태스크 2 | 일정 2": two equal halves, the open one lifted.
private struct PanelTabs: View {
    @Binding var tab: BoardPanel.Tab
    let tasks: Int
    let events: Int

    @Environment(\.metrics) private var metrics
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            half(.tasks, "태스크", "checkmark.circle", tasks)
            half(.events, "일정", "calendar", events)
        }
        .padding(3)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: metrics.rowRadius + 3, style: .continuous))
    }

    private func half(_ value: BoardPanel.Tab, _ title: String, _ symbol: String, _ count: Int) -> some View {
        let active = tab == value
        return Button { withAnimation(Motion.quick) { tab = value } } label: {
            HStack(spacing: metrics.spacing.xs + 2) {
                Image(systemName: symbol).imageScale(.small)
                Text(title).fontWeight(active ? .semibold : .regular)
                if count > 0 { Text("\(count)").foregroundStyle(Palette.ink2) }
            }
            .typed(.meta)
            .foregroundStyle(active ? Palette.ink : Palette.ink2)
            .frame(maxWidth: .infinity, minHeight: DeviceClass.current == .mac ? 26 : 38)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous)
                        .fill(Palette.segment)
                        .shadow(color: Palette.lifted, radius: 2, y: 1)
                        .matchedGeometryEffect(id: "active", in: space)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue("\(count)개")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("panel.tab.\(value.rawValue)")
    }
}

/// The date column of the agenda: weekday over a large day number, today in accent.
private struct AgendaDate: View {
    let day: Date

    var body: some View {
        let today = Calendar.current.isDateInToday(day)
        VStack(spacing: 0) {
            Text(today ? "오늘" : day.formatted(.dateTime.weekday(.abbreviated)))
                .typed(.caption)
                .foregroundStyle(today ? Palette.accent : Palette.ink2)
            Text("\(Calendar.current.component(.day, from: day))")
                .typed(.title)
                .monospacedDigit()
                .foregroundStyle(today ? Palette.accent : Palette.ink)
        }
        .frame(width: DeviceClass.current == .mac ? 28 : 36)
        .padding(.top, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ScheduleFormat.relativeDay(day))
    }
}

/// Preview of a sub-board or document card selected on the canvas, with a way in.
private struct CardPreview: View {
    let card: CanvasCard
    let actions: BoardActions
    let openDocument: (CanvasItem) -> Void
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
                    .buttonStyle(PanelChipStyle())
                    .padding(.top, metrics.spacing.s)
            case .item(let item):
                let parts = DocumentContent.split(item.markdown)
                if let title = parts.title {
                    Text(title)
                        .typed(.title)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2)
                }
                if item.markdown.isEmpty {
                    Text("아직 비어 있어요").typed(.meta).foregroundStyle(Palette.ink3)
                } else if !parts.body.isEmpty {
                    documentBody(parts.body)
                }
                Button("크게 열기") { openDocument(item) }
                    .buttonStyle(PanelChipStyle())
                    .padding(.top, metrics.spacing.s)
            }
        }
    }

    /// As tall as a short text; a longer one scrolls in the half of the panel the lists leave it.
    @ViewBuilder
    private func documentBody(_ markdown: String) -> some View {
        let scrolling = ScrollView {
            MarkdownText(markdown: markdown, baseSize: 14, lazy: true)
                .padding(.bottom, metrics.spacing.s)
        }
        if markdown.utf8.count > 3000 {
            scrolling
                .id(card.id)
                .frame(maxHeight: 420)
        } else {
            ViewThatFits(in: .vertical) {
                MarkdownText(markdown: markdown, baseSize: 14)
                scrolling
            }
            .id(card.id)
        }
    }
}
