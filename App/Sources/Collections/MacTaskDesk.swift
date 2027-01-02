#if os(macOS)
import SwiftUI
import SwiftData
import Combine
import BoardCore
import BoardData

private enum DeskGroup {
    static let overdue = "기한 지남"
    static let today = "오늘"
    static let tomorrow = "내일"
    static let undated = "날짜 없음"
    static let completed = "완료됨"
}

/// The Mac's task screen. Grouping and period work as on iPad (same choices, same saved settings);
/// the composer and the inspector beside the list are the Mac's own.
struct MacTaskDesk: View {
    let actions: BoardActions
    @Query(sort: \Board.createdAt, order: .reverse) private var boards: [Board]
    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @AffiliationLens private var lens
    @State private var now = Date.now
    @State private var selection: UUID?
    @State private var query = ""
    @State private var byBoard = false
    @AppStorage("tasks.filter") private var filter: TaskDateFilter = .all
    @AppStorage("tasks.hideCompleted") private var hideCompleted = true
    @AppStorage("tasks.includeArchives") private var includeArchives = false
    @State private var folded = Set<String>()
    @State private var noteDrafts: [UUID: String] = [:]
    @State private var subtaskDrafts: [UUID: String] = [:]
    @State private var draft = ""
    @State private var inserted: UUID?
    @State private var manualDate = false
    @State private var date: Date?
    @State private var parentID: UUID?
    /// Top level of this area when no board is chosen.
    @State private var area = BoardCategory.inbox
    @State private var pickingDay = false
    @State private var pickingBoard = false
    @State private var boardQuery = ""
    @State private var pending = false
    @State private var failure: String?
    @FocusState private var adding: Bool

    private var taskQuery: TaskQuery {
        TaskQuery(dateFilter: filter, hideCompleted: hideCompleted, includeArchives: includeArchives)
    }
    private var store: BoardStore { BoardStore(context: context) }
    private var parent: Board? { boards.first { $0.id == parentID } }
    private var selected: Board? { boards.first { $0.id == selection && $0.role == .task } }
    private var title: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func day(_ offset: Int) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)) ?? now
    }

    private struct SectionData: Identifiable {
        let id: String
        let rows: [Board]
    }

    private func groups() -> [SectionData] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = taskQuery
        let rows = boards.filter {
            matching.matches($0, category: $0.category, now: now) && lens.shows($0)
                && (term.isEmpty || $0.displayTitle.localizedStandardContains(term)
                    || $0.locationPath?.localizedStandardContains(term) == true)
        }.sorted {
            if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
            if $0.isCompleted { return ($0.completedAt ?? $0.updatedAt) > ($1.completedAt ?? $1.updatedAt) }
            return ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture)
        }
        let tomorrow = day(1), later = day(2)
        let buckets = Dictionary(grouping: rows) { task -> String in
            if byBoard { return task.locationPath ?? "기타" }
            if task.isCompleted { return DeskGroup.completed }
            guard let due = task.dueDate else { return DeskGroup.undated }
            if TaskQuery.isOverdue(task, now: now) { return DeskGroup.overdue }
            if due < tomorrow { return DeskGroup.today }
            if due < later { return DeskGroup.tomorrow }
            return due.formatted(.dateTime.year().month().day().weekday())
        }
        func areaOrder(_ key: String) -> Int {
            buckets[key]?.first?.category.flatMap { BoardCategory.allCases.firstIndex(of: $0) } ?? .max
        }
        let keys = buckets.keys.sorted { lhs, rhs in
            if lhs == rhs { return false }
            if byBoard {
                let a = areaOrder(lhs), b = areaOrder(rhs)
                return a == b ? lhs.localizedStandardCompare(rhs) == .orderedAscending : a < b
            }
            for (group, first) in [(DeskGroup.overdue, true), (DeskGroup.completed, false)] {
                if lhs == group { return first }
                if rhs == group { return !first }
            }
            let a = buckets[lhs]?.first?.dueDate ?? .distantFuture
            let b = buckets[rhs]?.first?.dueDate ?? .distantFuture
            return a < b
        }
        return keys.map { SectionData(id: $0, rows: buckets[$0] ?? []) }
    }

    var body: some View {
        let sections = groups()
        GeometryReader { geo in
            let narrow = geo.size.width < 740
            HStack(spacing: 0) {
                VStack(spacing: metrics.spacing.m) {
                    header(sections.reduce(0) { $0 + $1.rows.count })
                    composer
                    HiddenOverdueNote(boards: boards).frame(maxWidth: .infinity, alignment: .leading)
                    if sections.isEmpty {
                        ContentUnavailableView {
                            Label(query.isEmpty ? "태스크가 없어요" : "검색 결과가 없어요", systemImage: "checklist")
                        } description: {
                            Text(query.isEmpty ? "⌘⇧A로 새 태스크를 입력하세요." : "다른 제목이나 보드 이름을 검색하세요.")
                        } actions: {
                            if !query.isEmpty { Button("검색 지우기") { query = "" } }
                        }
                    } else {
                        taskList(sections)
                    }
                }
                .padding(.horizontal, metrics.margin)
                .padding(.top, metrics.spacing.l)
                .frame(maxWidth: 920, maxHeight: .infinity, alignment: .top)
                .frame(maxWidth: .infinity)
                if !narrow, let task = selected {
                    Divider()
                    inspector(task).frame(width: min(400, geo.size.width * 0.42))
                }
            }
            .overlay(alignment: .trailing) {
                if narrow, let task = selected {
                    ZStack(alignment: .trailing) {
                        Palette.ink.opacity(0.12).onTapGesture { selection = nil }
                        inspector(task).frame(width: min(360, geo.size.width))
                            .shadow(color: Palette.lifted, radius: 10)
                    }
                }
            }
        }
        .background(Palette.paper)
        .navigationTitle("태스크")
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { tick in
            let changed = !Calendar.current.isDate(tick, inSameDayAs: now)
            now = tick
            if changed && !manualDate { date = defaultDate }
        }
        .onChange(of: filter, initial: true) { _, _ in
            selection = nil
            folded.removeAll()
            query = ""
            if title.isEmpty { resetDefaults() }
        }
        .onChange(of: SaveStatus.shared.issue) { _, issue in
            if issue == nil && pending { pending = false; draft = "" }
        }
        .alert("태스크를 추가하지 못했어요", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("확인") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    @ViewBuilder private func header(_ count: Int) -> some View {
        HStack(spacing: metrics.spacing.s) {
            Text("태스크").typed(.display).foregroundStyle(Palette.ink).fixedSize()
            Text("\(count)").typed(.numeral).foregroundStyle(Palette.ink3)
            Spacer(minLength: 0)
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("목록 검색", text: $query).textFieldStyle(.plain).foregroundStyle(Palette.ink)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).help("검색 지우기")
                }
            }
            .typed(.row).foregroundStyle(Palette.ink3)
            .padding(metrics.spacing.s).frame(maxWidth: 190)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: metrics.rowRadius))
            Menu {
                Toggle("완료 숨기기", isOn: $hideCompleted)
                Toggle("Archives 포함", isOn: $includeArchives)
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("보기 옵션")
            .help("보기 옵션")
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.spacing.m) {
                grouping
                Spacer(minLength: 0)
                period
            }
            VStack(alignment: .leading, spacing: metrics.spacing.s) {
                grouping
                period
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var grouping: some View {
        TaskGroupingPicker(byBoard: $byBoard)
            .fixedSize()
            .onChange(of: byBoard) { _, _ in folded.removeAll() }
    }

    private var period: some View {
        TaskPeriodPicker(filter: $filter).fixedSize()
    }

    private var composer: some View {
        VStack(spacing: metrics.spacing.s) {
            HStack {
                Button { adding = true } label: { Image(systemName: "plus").foregroundStyle(Palette.accent) }
                    .keyboardShortcut("a", modifiers: [.command, .shift]).help("태스크 입력 (⇧⌘A)")
                TextField("태스크 추가", text: $draft).textFieldStyle(.plain).typed(.row)
                    .focused($adding).onSubmit(add)
                Button(action: add) {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                        .foregroundStyle(title.isEmpty ? Palette.ink4 : Palette.accent)
                }.disabled(title.isEmpty).help("추가 (Return)")
            }
            HStack(spacing: metrics.spacing.m) {
                Button { pickingDay = true } label: {
                    Label(dateLabel, systemImage: "calendar").foregroundStyle(date == nil ? Palette.ink3 : Palette.ink)
                }.fixedSize().popover(isPresented: $pickingDay) { dateOptions }
                Button { boardQuery = ""; pickingBoard = true } label: {
                    Label(parent?.displayTitle ?? area.displayName, systemImage: parent == nil ? area.symbol : "folder")
                        .lineLimit(1).foregroundStyle(Palette.ink2)
                }.popover(isPresented: $pickingBoard) { boardOptions }
                Spacer(minLength: 0)
            }.typed(.meta)
        }
        .buttonStyle(.plain).disabled(pending)
        .padding(metrics.spacing.m)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(adding ? Palette.accent : Palette.hairlineStrong) }
    }

    private var dateLabel: String {
        guard let date else { return "날짜 없음" }
        if date == day(0) { return "오늘" }
        if date == day(1) { return "내일" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private var dateOptions: some View {
        VStack {
            HStack {
                Button("오늘") { date = day(0); manualDate = true; pickingDay = false }
                Button("내일") { date = day(1); manualDate = true; pickingDay = false }
                Button("날짜 없음") { date = nil; manualDate = true; pickingDay = false }
            }
            DatePicker("마감일", selection: Binding(get: { date ?? now }, set: {
                date = Calendar.current.startOfDay(for: $0); manualDate = true; pickingDay = false
            }), displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
        }.padding()
    }

    private var boardOptions: some View {
        VStack(alignment: .leading) {
            TextField("보드 검색", text: $boardQuery)
            ForEach([BoardCategory.inbox] + BoardCategory.sections.filter { $0 != .archives }) { category in
                Button { area = category; parentID = nil; pickingBoard = false } label: {
                    Label(category.displayName, systemImage: category.symbol).typed(.row)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.spacing.s) {
                    ForEach(boards.filter { $0.role == .board && $0.category != .archives &&
                        (boardQuery.isEmpty || $0.displayTitle.localizedStandardContains(boardQuery)) }) { board in
                        Button { parentID = board.id; pickingBoard = false } label: {
                            VStack(alignment: .leading) {
                                Text(board.displayTitle).typed(.row)
                                Text(board.locationPath ?? "").typed(.meta).foregroundStyle(Palette.ink3)
                            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                    }
                }
            }
        }.buttonStyle(.plain).padding().frame(width: 280, height: 420)
    }

    private func taskList(_ sections: [SectionData]) -> some View {
        ScrollViewReader { proxy in
            rows(sections)
                .onChange(of: inserted, initial: true) { _, id in
                    guard let id else { return }
                    proxy.scrollTo(id, anchor: .center)
                    inserted = nil
                }
        }
    }

    private func rows(_ sections: [SectionData]) -> some View {
        List(selection: $selection) {
            ForEach(sections) { group in
                Button {
                    if !folded.insert(group.id).inserted { folded.remove(group.id) }
                } label: {
                    HStack {
                        Image(systemName: folded.contains(group.id) ? "chevron.right" : "chevron.down")
                            .frame(width: 14)
                        Text(group.id).typed(.rowStrong).lineLimit(1).truncationMode(.middle)
                        Text("\(group.rows.count)").typed(.meta).foregroundStyle(Palette.ink3)
                        Spacer()
                    }.foregroundStyle(group.id == DeskGroup.overdue ? Palette.accent : Palette.ink2)
                        .frame(minHeight: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).selectionDisabled().listRowSeparator(.hidden)
                if !folded.contains(group.id) {
                    ForEach(group.rows) { task in
                        row(task).tag(task.id).id(task.id)
                    }
                }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let task = boards.first(where: { ids.contains($0.id) }) { menu(task) }
        } primaryAction: { ids in
            if let id = ids.first { actions.select(id) }
        }
        .id(filter)
    }

    private func row(_ task: Board) -> some View {
        let late = TaskQuery.isOverdue(task, now: now)
        let active = selection == task.id
        return HStack(spacing: metrics.spacing.s) {
            Button { actions.toggleTask(task) } label: {
                Checkbox(done: task.isCompleted, overdue: late)
                    .frame(width: 26, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(task.isCompleted ? "완료 취소" : "완료")
            VStack(alignment: .leading, spacing: metrics.spacing.xs) {
                Text(task.displayTitle).typed(.rowStrong).strikethrough(task.isCompleted).lineLimit(2)
                if !byBoard, let path = task.locationPath {
                    Text(path).typed(.meta).opacity(active ? 0.9 : 0.68).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            if task.hasNotes { Image(systemName: "text.alignleft").help("메모 있음") }
            if task.recurrence != nil { Image(systemName: "repeat").help("반복") }
            if task.hasActiveReminders { Image(systemName: "bell").help("알림") }
            if task.isCompleted {
                if let done = task.completedAt {
                    Text(done.formatted(date: .abbreviated, time: .omitted)).typed(.meta).lineLimit(1)
                }
            } else {
                Menu {
                    dates(task)
                    Divider()
                    Button("상세 편집") { selection = task.id }
                } label: {
                    if let label = TaskLine.dateLabel(for: task, now: now) {
                        Text(label).typed(.meta).lineLimit(1)
                            .foregroundStyle(late && !active ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.primary))
                    } else {
                        Image(systemName: "calendar.badge.plus")
                    }
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("마감일 변경")
            }
        }.imageScale(.small).padding(.vertical, metrics.spacing.xs)
            .frame(minHeight: 42).contentShape(Rectangle()).help("클릭하여 편집 · 두 번 클릭하여 보드 열기")
    }

    @ViewBuilder private func dates(_ task: Board) -> some View {
        Button("오늘", systemImage: "sun.max") { reschedule(task, 0) }
        Button("내일", systemImage: "sunrise") { reschedule(task, 1) }
        Button("일주일 뒤", systemImage: "calendar") { reschedule(task, 7) }
    }

    @ViewBuilder private func menu(_ task: Board) -> some View {
        if !task.isCompleted {
            dates(task)
            Divider()
        }
        Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(task.id) }
        Button("이동…", systemImage: "folder") { actions.move(task) }
        Button("소속…", systemImage: "building.2") { actions.changeAffiliation(task) }
        Button("삭제", systemImage: "trash", role: .destructive) { actions.delete(task) }
    }

    private func draftBinding(_ drafts: Binding<[UUID: String]>, _ id: UUID) -> Binding<String> {
        Binding(get: { drafts.wrappedValue[id] ?? "" }, set: { value in
            drafts.wrappedValue[id] = value.isEmpty ? nil : value
        })
    }

    private func inspector(_ task: Board) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button { actions.move(task) } label: {
                    Label(task.locationPath ?? "이동", systemImage: "folder").lineLimit(1).truncationMode(.middle)
                }.help("다른 보드로 이동")
                Spacer()
                Menu { menu(task) } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("태스크 작업")
                Button { selection = nil } label: {
                    Image(systemName: "xmark").frame(width: 26, height: 26)
                }.keyboardShortcut(.cancelAction).help("상세 닫기 (Esc)")
            }
            .buttonStyle(.plain).typed(.meta).foregroundStyle(Palette.ink2).padding(metrics.spacing.m)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.spacing.l) {
                    ScheduleInspector(board: task, actions: actions)
                    DeskNotes(task: task, draft: draftBinding($noteDrafts, task.id))
                    Divider()
                    DeskSubtasks(task: task, actions: actions, text: draftBinding($subtaskDrafts, task.id))
                }.padding(metrics.spacing.l)
            }
        }
        .background(Palette.surface).id(task.id)
        .onDisappear { _ = SaveStatus.shared.flush(store) }
    }

    private func reschedule(_ task: Board, _ offset: Int) {
        task.dueDate = TaskDates.moving(task, to: day(offset))
        task.updatedAt = .now
        _ = SaveStatus.shared.flush(store)
    }

    private func resetDefaults() {
        parentID = nil
        area = .inbox
        manualDate = false
        date = defaultDate
    }

    private var defaultDate: Date? {
        filter == .all ? nil : day(0)
    }

    /// The top of an area needs an affiliation; a board brings its own and the inbox can wait.
    private func add() {
        guard !pending, !title.isEmpty else { return }
        if parentID == nil, area != .inbox {
            actions.askAffiliation("‘\(title)’의 소속", false) { insert($0) }
        } else {
            insert(lens.scope.map { [$0] })
        }
    }

    private func insert(_ affiliations: Set<UUID>?) {
        let task: Board
        if let parentID {
            guard let parent, parent.id == parentID, parent.category != .archives else {
                failure = "저장할 보드를 다시 선택하세요."
                self.parentID = nil
                return
            }
            task = store.createChild(title: title, in: parent, role: .task)
        } else {
            do {
                task = try store.createRoot(title: title, in: area, role: .task)
                store.setAffiliations(affiliations, for: task)
            }
            catch { failure = error.localizedDescription; return }
        }
        task.dueDate = date
        guard SaveStatus.shared.flush(store) else { pending = true; return }
        draft = ""
        query = ""
        folded.removeAll()
        // A new task is never overdue yet; show the period it landed in.
        if !taskQuery.matches(task, category: task.category, now: now) {
            filter = task.dueDate.map { Calendar.current.isDate($0, inSameDayAs: now) } == true ? .today : .all
        }
        if !lens.shows(task) { AffiliationScope.shared.current = nil }
        inserted = task.id
        adding = true
    }
}

/// Notes are ordinary documents, shared with the canvas.
private struct DeskNotes: View {
    let task: Board
    @Environment(\.modelContext) private var context
    @Binding var draft: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("메모").typed(.rowStrong)
            ForEach((task.items ?? []).filter { $0.kindRaw == CanvasItemKind.document.rawValue }
                .sorted { $0.createdAt < $1.createdAt }) { item in
                TextField("문서", text: Binding(get: { item.markdown }, set: {
                    item.markdown = $0
                    item.updatedAt = .now
                    task.updatedAt = .now
                }), axis: .vertical)
                    .textFieldStyle(.plain).typed(.row)
                    .padding(10).background(Palette.fill, in: RoundedRectangle(cornerRadius: 6))
            }
            HStack {
                TextField("메모 추가", text: $draft, axis: .vertical)
                    .lineLimit(1...6).textFieldStyle(.plain).onSubmit(save)
                Button(action: save) { Image(systemName: "plus.circle") }
                    .buttonStyle(.plain).help("보드에 문서 추가")
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func save() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let store = BoardStore(context: context)
        let note = store.addItem(.document, to: task)
        note.markdown = value
        note.width = CanvasItemKind.document.defaultSize.width
        note.height = CanvasItemKind.document.defaultSize.height
        draft = ""
        _ = SaveStatus.shared.flush(store)
    }
}

private struct DeskSubtasks: View {
    let task: Board
    let actions: BoardActions
    @Environment(\.modelContext) private var context
    @Binding var text: String

    var body: some View {
        let children = task.treeChildren.filter { $0.role == .task }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("하위 태스크").typed(.rowStrong)
                Text("\(children.filter(\.isCompleted).count) / \(children.count)").typed(.meta).foregroundStyle(Palette.ink3)
            }
            ForEach(children) { child in
                HStack {
                    Button { actions.toggleTask(child) } label: {
                        Checkbox(done: child.isCompleted, overdue: TaskQuery.isOverdue(child))
                    }.accessibilityLabel(child.isCompleted ? "완료 취소" : "완료")
                    Button { actions.select(child.id) } label: {
                        Text(child.displayTitle).typed(.row).strikethrough(child.isCompleted)
                            .multilineTextAlignment(.leading)
                    }.help("하위 태스크 보드 열기")
                }.buttonStyle(.plain)
            }
            HStack {
                Image(systemName: "plus").foregroundStyle(Palette.ink3)
                TextField("하위 태스크 추가", text: $text).textFieldStyle(.plain).onSubmit {
                    let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { return }
                    let store = BoardStore(context: context)
                    _ = store.createChild(title: title, in: task, role: .task)
                    text = ""
                    _ = SaveStatus.shared.flush(store)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
