import SwiftUI
import BoardCore
import BoardData

/// What the composer starts from: a time picked on the calendar.
struct CalendarDraft: Identifiable {
    let id = UUID()
    let span: DateInterval
    let allDay: Bool
}

/// Adds an event or a task to any board. The fields are the same card an existing item shows,
/// on a board that isn't stored until the user confirms.
struct EventComposer: View {
    /// Plain boards, for choosing where it goes.
    let boards: [Board]
    /// Open tasks without a date: one of them can take the picked time instead of a new one.
    let undated: [Board]
    let commit: (Board, BoardStore.Destination) -> Bool
    let schedule: (Board, _ due: Date, _ timed: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.metrics) private var metrics
    @FocusState private var focused: Bool
    @State private var draft: Board
    @State private var title = ""
    @State private var category: BoardCategory = .inbox
    @State private var parent: Board?
    @State private var failed = false
    @State private var asking: AffiliationRequest?
    @State private var naming = false
    @AffiliationLens private var lens

    init(draft start: CalendarDraft, boards: [Board], undated: [Board],
         commit: @escaping (Board, BoardStore.Destination) -> Bool, schedule: @escaping (Board, Date, Bool) -> Void) {
        self.boards = boards
        self.undated = undated
        self.commit = commit
        self.schedule = schedule
        let board = Board(title: "", role: .event)
        board.startDate = start.span.start
        board.endDate = start.span.end
        board.isAllDay = start.allDay
        board.dueDate = start.span.start
        board.hasDueTime = !start.allDay
        _draft = State(initialValue: board)
    }

    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var placeName: String {
        parent.map { ([$0.category?.displayName].compactMap { $0 } + $0.path.map(\.displayTitle)).joined(separator: " / ") } ?? category.displayName
    }

    private var suggestions: [Board] {
        guard draft.role == .task, draft.dueDate != nil else { return [] }
        return Array(undated.filter { name.isEmpty || $0.displayTitle.localizedStandardContains(name) }.prefix(4))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.spacing.l) {
                    Picker("종류", selection: Binding(get: { draft.role }, set: switchKind)) {
                        Text("일정").tag(BoardRole.event)
                        Text("태스크").tag(BoardRole.task)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("composer.kind")
                    TextField(draft.role == .event ? "일정 제목" : "태스크 제목", text: $title)
                        .accessibilityIdentifier("composer.title")
                        .textFieldStyle(.plain).typed(.title).focused($focused)
                        .onSubmit(submit).submitLabel(.done)
                        .padding(.bottom, metrics.spacing.s)
                        .overlay(alignment: .bottom) { Hairline() }
                    if failed { Text("추가하지 못했어요. 다시 시도해 주세요.").typed(.meta).foregroundStyle(Palette.accent) }
                    if !suggestions.isEmpty { existing }
                    ScheduleFields(board: draft)
                    place
                }
                .padding(metrics.margin)
            }
            .background(Palette.surface)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() }.accessibilityIdentifier("composer.cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("추가", action: submit).disabled(name.isEmpty).accessibilityIdentifier("composer.save")
                }
            }
        }
        .tint(Palette.accent)
        .onAppear { focused = true }
        .sheet(item: $asking) { AffiliationPicker(request: $0) }
        .sheet(isPresented: $naming) { AffiliationEditor() }
        .interactiveDismissDisabled(!name.isEmpty)
        #if os(macOS)
        .frame(width: 460, height: 560)
        #endif
        .presentationDetents([.large])
    }

    /// "날짜 없는 태스크에서 고르기": plan something already written down.
    private var existing: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("날짜 없는 태스크에서 고르기").typed(.label).tracking(0.3).foregroundStyle(Palette.ink2)
                .padding(.bottom, metrics.spacing.xs)
            ForEach(suggestions) { task in
                Button {
                    schedule(task, draft.dueDate ?? .now, draft.hasDueTime)
                    dismiss()
                } label: {
                    HStack(spacing: metrics.spacing.s) {
                        Checkbox(done: false)
                        Text(task.displayTitle).typed(.row).foregroundStyle(Palette.ink).lineLimit(1)
                        Spacer(minLength: metrics.spacing.s)
                        Text(task.locationPath?.components(separatedBy: " › ").last ?? "")
                            .typed(.meta).foregroundStyle(Palette.ink2).lineLimit(1)
                    }
                    .frame(minHeight: metrics.listRowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .bottom) { Hairline() }
            }
        }
    }

    private var place: some View {
        NavigationLink {
            BoardPlaceList(boards: boards, parent: $parent, category: $category)
        } label: {
            HStack(spacing: metrics.spacing.s) {
                InspectorLabel(title: "저장할 곳", symbol: "folder").fixedSize()
                Spacer(minLength: metrics.spacing.s)
                Text(placeName).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.head)
                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Palette.ink3)
            }
            .typed(.row)
            .frame(minHeight: metrics.minHitTarget)
            .padding(.horizontal, metrics.spacing.m)
            .padding(.vertical, metrics.spacing.xs)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("composer.place")
    }

    /// The time chosen so far carries over to the other kind.
    private func switchKind(_ role: BoardRole) {
        guard role != draft.role else { return }
        if role == .task {
            draft.dueDate = draft.startDate
            draft.hasDueTime = !draft.isAllDay
        } else if let due = draft.dueDate {
            let allDay = !draft.hasDueTime
            let length = draft.isAllDay == allDay ? (draft.endDate ?? due).timeIntervalSince(draft.startDate ?? due) : 3600
            draft.startDate = due
            draft.endDate = allDay ? EventTiming.allDay(from: due, through: due).end : due.addingTimeInterval(max(900, length))
            draft.isAllDay = allDay
        }
        draft.role = role
    }

    private func submit() {
        guard !name.isEmpty else { return }
        // The top of an area needs an affiliation; a board brings its own and the inbox can wait.
        if parent == nil, category != .inbox, category != .archives, lens.scope == nil, draft.ownAffiliations == nil {
            if lens.all.isEmpty { naming = true; return }
            asking = AffiliationRequest(title: "‘\(name)’의 소속") { ids in
                draft.ownAffiliations = ids
                save()
            }
            return
        }
        save()
    }

    private func save() {
        if parent != nil { draft.ownAffiliations = nil }
        let board = draft
        board.title = name
        // Keep only what belongs to the chosen kind.
        if board.role == .event {
            board.dueDate = nil
            board.hasDueTime = false
        } else {
            board.startDate = nil
            board.endDate = nil
            board.isAllDay = false
        }
        if commit(board, parent.map { .board($0) } ?? .category(category)) { dismiss() } else { failed = true }
    }
}

/// Every place an item can go: the inbox, an area, or a board.
private struct BoardPlaceList: View {
    let boards: [Board]
    @Binding var parent: Board?
    @Binding var category: BoardCategory

    @Environment(\.dismiss) private var dismiss
    @Environment(\.metrics) private var metrics
    @State private var query = ""

    var body: some View {
        List {
            if query.isEmpty { row(BoardCategory.inbox.displayName, depth: 0, chosen: parent == nil && category == .inbox) { choose(nil, .inbox) } }
            ForEach(BoardCategory.sections) { area in
                let inside = candidates(in: area)
                if query.isEmpty || !inside.isEmpty {
                    if query.isEmpty {
                        row(area.displayName, depth: 0, chosen: parent == nil && category == area) { choose(nil, area) }
                    }
                    ForEach(inside) { board in
                        row(board.displayTitle, depth: board.depth + 1, chosen: parent === board) { choose(board, area) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, prompt: "보드 검색")
        .scrollContentBackground(.hidden)
        .background(Palette.surface)
        .tint(Palette.ink)
        .navigationTitle("저장할 곳")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func candidates(in area: BoardCategory) -> [Board] {
        boards.filter { $0.parent == nil && $0.rootCategory == area }
            .flatMap { [$0] + $0.descendants.filter { $0.role == .board } }
            .filter { query.isEmpty || $0.displayTitle.localizedStandardContains(query) }
    }

    private func choose(_ board: Board?, _ area: BoardCategory) {
        parent = board
        category = area
        dismiss()
    }

    private func row(_ title: String, depth: Int, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).typed(depth == 0 ? .rowStrong : .row).foregroundStyle(Palette.ink)
                Spacer()
                if chosen { Image(systemName: "checkmark").foregroundStyle(Palette.accent) }
            }
            .padding(.leading, CGFloat(min(depth, 6)) * 16)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
