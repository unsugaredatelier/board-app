import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// Everything with a date, from every board: events, tasks on their due dates, and optionally
/// the device's other calendars. Shown as a day, a week, a month or a list.
struct CalendarView: View {
    let actions: BoardActions

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var schedule: [Board]
    @Query private var boards: [Board]

    @AppStorage("calendar.mode") private var mode = CalendarMode.month
    @AppStorage("calendar.showTasks") private var showTasks = true
    @AppStorage("calendar.showCompleted") private var showCompleted = true
    @AppStorage("calendar.showHolidays") private var showHolidays = true
    @AppStorage("calendar.includeArchives") private var includeArchives = false
    @AppStorage("calendar.showExternal") private var showExternal = false
    /// Raw values of the areas switched off, comma separated.
    @AppStorage("calendar.hiddenCategories") private var hiddenCategories = ""

    @AffiliationLens private var lens
    @State private var external = ExternalCalendar()
    @State private var selectedDay = Calendar.current.startOfDay(for: .now)
    @State private var selection: Selection?
    @State private var draft: CalendarDraft?
    @State private var asking: Question?
    @State private var done: Done?
    @State private var importError: String?
    @State private var pickingDate = false
    @State private var size: CGSize = .zero
    @State private var listDays = Self.listStep
    @State private var drag = CalendarDrag()

    private let calendar = Calendar.current
    private var store: BoardStore { BoardStore(context: context) }
    private static let listStep = 60

    /// The open item. A repeating event also remembers which occurrence was tapped.
    private struct Selection: Equatable {
        let board: UUID
        let span: OccurrenceSpan
        let repeats: Bool
    }

    /// A change to a repeating event, waiting for "이 일정만 / 이후 / 모두".
    private struct Question: Identifiable {
        enum Change {
            case move(DateInterval, allDay: Bool)
            case delete
        }
        let id = UUID()
        let entry: CalendarEntry
        let change: Change
        /// Where it was dropped, in the window.
        var place: CGPoint? = nil
        var deletes: Bool { if case .delete = change { true } else { false } }
    }

    private struct Done {
        let token = UUID()
        let message: String
        let receipt: CalendarReceipt
    }

    init(actions: BoardActions) {
        self.actions = actions
        let plain = BoardRole.board.rawValue
        _schedule = Query(filter: #Predicate<Board> { $0.roleRaw != plain })
        _boards = Query(filter: #Predicate<Board> { $0.roleRaw == plain }, sort: [SortDescriptor(\Board.sortIndex), SortDescriptor(\Board.createdAt)])
    }

    // MARK: Layout

    private var compact: Bool { DeviceClass.current == .phone || (size.width > 0 && size.width < 700) }
    /// An upright iPad with the sidebar open: a side column would crush the days, so it goes below.
    private var stacked: Bool { !compact && size.width < 860 && size.height > size.width }
    /// Room for the column with the small month, the tray and an item's details.
    private var showsSide: Bool { !compact && !stacked && (size.width >= 860 || mode == .month || mode == .day) }

    var body: some View {
        let days = shownDays
        let small = mode.isTimeline || mode == .list ? monthDays() : []
        let entries = makeEntries(from: min(days.first ?? selectedDay, small.first ?? .distantFuture),
                                  through: max(days.last ?? selectedDay, small.last ?? .distantPast))
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                main(days, entries)
                if stacked, mode == .month || (mode.isTimeline && !(overdueTasks.isEmpty && undatedTasks.isEmpty)) { below(entries) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if showsSide {
                Hairline(vertical: true)
                side(entries, shown: days, small: small)
                    .frame(width: max(metrics.panelWidth, 300))
            }
        }
        .background(Palette.paper)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .navigationTitle("캘린더")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .background { modeShortcuts }
        .overlay(alignment: .bottom) { undoBar }
        .calendarCarried(drag)
        .sheet(isPresented: Binding(get: { !showsSide && selectedBoard != nil }, set: { if !$0 { selection = nil } })) {
            ScrollView { detail.padding(metrics.margin) }
                .background(Palette.surface)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $draft) { draft in
            EventComposer(draft: draft, boards: boards, undated: undatedTasks, commit: add) { task, due, timed in
                finish("‘\(task.displayTitle)’ 계획했어요", store.reschedule(task, due: due, timed: timed))
            }
        }
        .overlay { question }
        .onChange(of: scenePhase) { _, phase in if phase == .active { external.refresh() } }
        .task(id: showExternal) {
            if showExternal && external.access == .unknown { await external.requestAccess() }
            // The morning summary lists the same outside events as the calendar.
            ReminderScheduler.shared.setNeedsReschedule()
        }
        .alert("완료하지 못했어요", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("확인", role: .cancel) {}
        } message: { Text(importError ?? "") }
    }

    /// Asks which occurrences a change is for. The question points at where the item
    /// was dropped, so it hangs on a spot there.
    private var question: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let place = asking?.place.map { CGPoint(x: $0.x - frame.minX, y: $0.y - frame.minY) }
            Color.clear
                .frame(width: 1, height: 1)
                .confirmationDialog(asking?.deletes == true ? "반복 일정 삭제" : "반복 일정 변경",
                                    isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                    titleVisibility: .visible, presenting: asking) { question in
                    Button("이 일정만", role: question.deletes ? .destructive : nil) { answer(question, .this) }
                    if question.entry.slot > (question.entry.board?.startDate ?? .distantFuture) {
                        Button("이 일정과 이후 모두", role: question.deletes ? .destructive : nil) { answer(question, .following) }
                    }
                    Button("전체 반복 일정", role: question.deletes ? .destructive : nil) { answer(question, .all) }
                    Button("취소", role: .cancel) {}
                } message: { question in
                    Text("‘\(question.entry.displayTitle)’ · \(question.entry.start.formatted(.dateTime.month().day().weekday(.abbreviated)))")
                }
                .position(place ?? CGPoint(x: frame.width / 2, y: frame.height / 2))
        }
    }

    @ViewBuilder
    private func main(_ days: [Date], _ entries: [CalendarEntry]) -> some View {
        switch mode {
        case .day, .week:
            CalendarTimeline(days: days, entries: entries, holidays: holiday, handlers: handlers, drag: drag)
                .padding(.trailing, compact ? 0 : metrics.spacing.l)
                .padding(.leading, compact ? 0 : metrics.margin - 8)
                .simultaneousGesture(pageSwipe)
        case .month where compact:
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.spacing.l) {
                    CalendarCompactMonth(days: days, month: selectedDay, selectedDay: selectedDay, entries: entries, holidays: holiday,
                                         drag: drag, rowHeight: 48, selectDay: { selectedDay = calendar.startOfDay(for: $0) }, drop: drop)
                        .padding(.horizontal, metrics.spacing.s)
                        .simultaneousGesture(pageSwipe)
                    VStack(alignment: .leading, spacing: metrics.spacing.xl) {
                        agenda(entries)
                        CalendarTray(overdue: overdueTasks, undated: undatedTasks, handlers: handlers, drag: drag)
                    }
                    .padding(.horizontal, metrics.margin)
                }
                .padding(.bottom, metrics.spacing.xl)
            }
        case .month:
            CalendarMonth(days: days, month: selectedDay, selectedDay: selectedDay, entries: entries, holidays: holiday,
                          handlers: handlers, drag: drag) { day in
                selectedDay = calendar.startOfDay(for: day)
                selection = nil
            }
            .padding(.horizontal, metrics.margin)
            .padding(.bottom, metrics.spacing.l)
        case .list:
            ScrollView {
                if !showsSide {
                    CalendarTray(overdue: overdueTasks, undated: undatedTasks, handlers: handlers, drag: drag, aboveList: true)
                        .padding(.horizontal, metrics.margin)
                        .padding(.bottom, metrics.spacing.s)
                }
                CalendarList(days: days, entries: entries, holidays: holiday, handlers: handlers, drag: drag,
                             importEvent: importEvent) { listDays += Self.listStep }
            }
        }
    }

    /// Details of the open item, or what helps with planning.
    private func side(_ entries: [CalendarEntry], shown: [Date], small: [Date]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.spacing.xl) {
                if selectedBoard != nil {
                    detail
                } else {
                    if mode == .month {
                        agenda(entries)
                    } else {
                        CalendarCompactMonth(days: small, month: selectedDay, selectedDay: selectedDay,
                                             shown: mode == .week ? shown : [], entries: entries, holidays: holiday, drag: drag,
                                             rowHeight: DeviceClass.current == .mac ? 34 : 42,
                                             selectDay: { selectedDay = calendar.startOfDay(for: $0) }, drop: drop)
                    }
                    CalendarTray(overdue: overdueTasks, undated: undatedTasks, handlers: handlers, drag: drag)
                }
            }
            .padding(.horizontal, metrics.spacing.l)
            .padding(.vertical, metrics.spacing.l)
        }
    }

    /// The side column's content under the grid.
    private func below(_ entries: [CalendarEntry]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.spacing.xl) {
                if mode == .month { agenda(entries) }
                CalendarTray(overdue: overdueTasks, undated: undatedTasks, handlers: handlers, drag: drag)
            }
            .padding(.horizontal, metrics.margin)
            .padding(.vertical, metrics.spacing.l)
        }
        .frame(height: size.height * (mode == .month ? 0.4 : 0.26))
        .overlay(alignment: .top) { Hairline(color: Palette.hairlineStrong) }
    }

    // MARK: Header and toolbar

    private var header: some View {
        HStack(alignment: .center, spacing: metrics.spacing.m) {
            Button { pickingDate = true } label: {
                HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
                    Text(selectedDay, format: .dateTime.month(.wide))
                        .typed(.display)
                        .foregroundStyle(Palette.ink)
                    Text(verbatim: String(calendar.component(.year, from: selectedDay)))
                        .typed(compact ? .meta : .title)
                        .foregroundStyle(Palette.ink2)
                }
                .lineLimit(1)
                .contentTransition(.numericText())
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(selectedDay.formatted(.dateTime.year().month(.wide)))
            .accessibilityHint("날짜로 이동")
            .accessibilityAddTraits(.isHeader)
            .popover(isPresented: $pickingDate) {
                DatePicker("날짜로 이동", selection: Binding(get: { selectedDay }, set: {
                    go(to: $0)
                    pickingDate = false
                }), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(Palette.accent)
                .padding()
                .frame(minWidth: 300)
                .presentationCompactAdaptation(.popover)
            }
            Spacer(minLength: 0)
            CalendarModeSwitch(mode: $mode, compact: compact)
        }
        .animation(Motion.respecting(reduceMotion, Motion.standard), value: selectedDay)
        .padding(.horizontal, metrics.margin)
        .padding(.top, compact ? metrics.spacing.s : metrics.spacing.l)
        .padding(.bottom, compact ? metrics.spacing.s : metrics.spacing.m)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        // iPhone: five buttons squeeze the title to "캘…"; the month heading already says where you are.
        if DeviceClass.current == .phone {
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
        }
        #endif
        ToolbarItemGroup(placement: .primaryAction) {
            Button("이전", systemImage: "chevron.left") { shift(-1) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .help("이전 (⌘←)")
            Button("오늘") { go(to: .now) }
                .keyboardShortcut("t", modifiers: .command)
                .help("오늘로 이동 (⌘T)")
            Button("다음", systemImage: "chevron.right") { shift(1) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .help("다음 (⌘→)")
            Menu {
                if !lens.all.isEmpty { AffiliationOptions(lens: lens) }
                Section("영역") {
                    ForEach(BoardCategory.allCases.filter { !$0.isHiddenByDefault }) { category in
                        Toggle(category.displayName, isOn: Binding(get: { !hidden.contains(category.rawValue) }, set: { show in
                            var next = hidden
                            if show { next.remove(category.rawValue) } else { next.insert(category.rawValue) }
                            hiddenCategories = next.sorted().joined(separator: ",")
                        }))
                    }
                    Toggle("Archives", isOn: $includeArchives)
                }
                Section {
                    Toggle("태스크", isOn: $showTasks)
                    Toggle("완료한 태스크", isOn: $showCompleted).disabled(!showTasks)
                    Toggle("공휴일", isOn: $showHolidays)
                    Toggle("다른 캘린더 (구글·애플)", isOn: $showExternal)
                }
                if showExternal && external.access == .denied {
                    Text("설정 › 개인정보 보호 › 캘린더에서 접근을 허용하면 보여요")
                }
                Button("기본 보기로 복원") {
                    hiddenCategories = ""
                    AffiliationScope.shared.current = nil
                    showTasks = true; showCompleted = true; showHolidays = true
                    includeArchives = false; showExternal = false
                }
            } label: {
                Label("보기 옵션", systemImage: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            Button("새 일정", systemImage: "plus") { compose() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .help("새 일정·태스크 (⇧⌘E)")
        }
    }

    /// ⌃⌘1–4 switch between the views.
    private var modeShortcuts: some View {
        ForEach(Array(CalendarMode.allCases.enumerated()), id: \.element) { i, value in
            Button(value.title(compact: compact)) { mode = value }
                .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.command, .control])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var hidden: Set<String> { Set(hiddenCategories.split(separator: ",").map(String.init)) }
    private var isFiltered: Bool {
        lens.scope != nil || !hidden.isEmpty || !showTasks || !showCompleted || !showHolidays || includeArchives || showExternal
    }

    // MARK: The selected day

    private func agenda(_ entries: [CalendarEntry]) -> some View {
        let today = entries.filter { $0.occurs(on: selectedDay) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: metrics.spacing.s) {
                agendaHeader
                Button("추가") { compose() }
                    .accessibilityLabel("일정 추가")
                    .accessibilityIdentifier("calendar.compose")
                    .buttonStyle(.text(Palette.accent))
                    .frame(minHeight: metrics.minHitTarget)
                    .fixedSize()
            }
            .padding(.bottom, metrics.spacing.m)
            Rectangle().fill(Palette.hairlineStrong).frame(height: 1)
            if today.isEmpty {
                Text("일정이 없어요")
                    .typed(.meta)
                    .foregroundStyle(Palette.ink2)
                    .padding(.vertical, metrics.spacing.l)
            }
            ForEach(today) { entry in
                AgendaLine(entry: entry, day: selectedDay, handlers: handlers, drag: drag, importEvent: importEvent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Big day numeral with the weekday and holiday beside it.
    private var agendaHeader: some View {
        HStack(alignment: .center, spacing: metrics.spacing.m) {
            Text(verbatim: "\(calendar.component(.day, from: selectedDay))")
                .typed(.numeralDisplay)
                .foregroundStyle(calendar.isDateInToday(selectedDay) ? Palette.accent : Palette.ink)
            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                Text(selectedDay, format: .dateTime.weekday(.wide)).typed(.title).foregroundStyle(Palette.ink)
                Text(holiday(selectedDay) ?? selectedDay.formatted(.dateTime.year().month(.wide)))
                    .typed(.meta).foregroundStyle(Palette.ink2).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([selectedDay.formatted(.dateTime.month(.wide).day().weekday(.wide)), holiday(selectedDay)].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Details

    private var selectedBoard: Board? {
        selection.flatMap { open in schedule.first { $0.id == open.board } }
    }

    @ViewBuilder
    private var detail: some View {
        if let board = selectedBoard, let selection {
            VStack(alignment: .leading, spacing: metrics.spacing.l) {
                Button { self.selection = nil } label: {
                    Label(showsSide ? "뒤로" : "닫기", systemImage: showsSide ? "chevron.left" : "xmark")
                }
                .buttonStyle(.text(Palette.ink2))
                .frame(minHeight: metrics.minHitTarget)
                .keyboardShortcut(.cancelAction)
                ScheduleInspector(board: board, actions: actions)
                if board.role == .event, board.recurrence != nil {
                    VStack(alignment: .leading, spacing: metrics.spacing.s) {
                        Text("반복 일정이라 위에서 고치면 모든 회차가 바뀌어요.")
                            .typed(.meta).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                        if selection.repeats {
                            Button("\(selection.span.start.formatted(.dateTime.month().day())) 일정만 따로 고치기") {
                                attempt {
                                    let receipt = try store.detach(selection.span, from: board)
                                    finish("이 날만 따로 떼어냈어요", receipt)
                                    self.selection = Selection(board: receipt.result, span: selection.span, repeats: false)
                                }
                            }
                            .buttonStyle(PanelChipStyle())
                        }
                    }
                }
                HStack(spacing: metrics.spacing.xl) {
                    Button("이동…") { afterClosingDetails { actions.move(board) } }
                    Button("삭제", role: .destructive) { delete(.event(board, selection.span)) }
                }
                .buttonStyle(.text(Palette.ink2))
                .frame(minHeight: metrics.minHitTarget)
            }
            .id(board.id)
        }
    }

    // MARK: Handlers

    private var handlers: CalendarHandlers {
        CalendarHandlers(
            isSelected: { entry in
                guard let selection, entry.board?.id == selection.board else { return false }
                return !selection.repeats || entry.isTask || entry.slot == selection.span.slot
            },
            select: { entry in
                if let board = entry.board {
                    selection = Selection(board: board.id, span: entry.span, repeats: entry.repeats && !entry.isTask)
                } else if mode != .month {
                    // An outside event has no details here; the day's list offers to import it.
                    go(to: entry.start)
                    mode = .month
                }
            },
            open: { entry in
                if let board = entry.board { actions.select(board.id) } else if let event = entry.outside { importEvent(event) }
            },
            toggle: { if let board = $0.board, !$0.projected { actions.toggleTask(board) } },
            compose: { span, allDay in draft = CalendarDraft(span: span, allDay: allDay) },
            showDay: { day in
                selectedDay = calendar.startOfDay(for: day)
                // The month already lists the day beside or below it.
                if mode != .month { mode = .day } else { selection = nil }
            },
            drop: drop,
            resize: { entry, end in change(entry, to: DateInterval(start: entry.start, end: max(entry.start, end)), allDay: false) },
            menu: { AnyView(menu($0)) }
        )
    }

    @ViewBuilder
    private func menu(_ entry: CalendarEntry) -> some View {
        if let board = entry.board {
            Button("보드 열기", systemImage: "arrow.up.forward.square") { actions.select(board.id) }
            Button("이동…", systemImage: "folder") { actions.move(board) }
            Button("삭제", systemImage: "trash", role: .destructive) { delete(entry) }
        } else if let event = entry.outside {
            Button("이 앱으로 가져오기", systemImage: "square.and.arrow.down") { importEvent(event) }
        }
    }

    /// Adds on the selected day, or around now when nothing says otherwise.
    private func compose() {
        draft = CalendarDraft(span: DateInterval(start: EventTiming.suggestedStart(on: selectedDay), duration: 3600), allDay: false)
    }

    private func add(_ board: Board, to destination: BoardStore.Destination) -> Bool {
        do {
            switch destination {
            case .category(let category):
                if board.ownAffiliations == nil { board.ownAffiliations = lens.scope.map { [$0] } }
                try store.add(board, in: category)
            case .board(let parent): store.add(board, to: parent)
            }
            guard SaveStatus.shared.flush(store) else { return false }
            if let day = board.startDate ?? board.dueDate, !shownDays.contains(where: { calendar.isDate($0, inSameDayAs: day) }) || mode == .month {
                selectedDay = calendar.startOfDay(for: day)
            }
            return true
        } catch { return false }
    }

    // MARK: Moving

    /// The time `entry` takes when dropped at `start`: a whole-day event becomes an hour long.
    static func span(moving entry: CalendarEntry, to start: Date) -> DateInterval {
        let length = entry.isTask ? CalendarEntry.shortest : (entry.allDay ? 3600 : max(0, entry.end.timeIntervalSince(entry.start)))
        return DateInterval(start: start, duration: length)
    }

    private func drop(_ entry: CalendarEntry, _ target: CalendarDrag.Target) {
        guard let board = entry.board, entry.canMove else { return }
        if entry.isTask {
            let due: Date, timed: Bool
            switch target {
            case .time(let date): (due, timed) = (date, true)
            case .day(let day, let keepsTime):
                timed = keepsTime && board.hasDueTime
                due = timed ? TaskDates.moving(board, to: day) : calendar.startOfDay(for: day)
            }
            guard due != board.dueDate || timed != board.hasDueTime else { return }
            finish("‘\(entry.displayTitle)’ → " + Self.describe(due, timed: timed), store.reschedule(board, due: due, timed: timed))
            return
        }
        switch target {
        case .time(let date):
            change(entry, to: Self.span(moving: entry, to: date), allDay: false)
        case .day(let day, let keepsTime):
            let allDay = entry.allDay || !keepsTime
            let start = allDay ? calendar.startOfDay(for: day) : calendar.date(
                bySettingHour: calendar.component(.hour, from: entry.start), minute: calendar.component(.minute, from: entry.start), second: 0, of: day) ?? day
            change(entry, to: EventTiming.moving(start: entry.start, end: entry.end, to: start, allDay: allDay), allDay: allDay)
        }
    }

    /// Gives an event a new time. A repeating one asks first which occurrences it is for.
    private func change(_ entry: CalendarEntry, to span: DateInterval, allDay: Bool) {
        guard let board = entry.board, span.start != entry.start || span.end != entry.end || allDay != entry.allDay else { return }
        if entry.repeats {
            asking = Question(entry: entry, change: .move(span, allDay: allDay), place: drag.takeLanding())
        } else {
            move(board, entry, span, allDay, .all)
        }
    }

    private func move(_ board: Board, _ entry: CalendarEntry, _ span: DateInterval, _ allDay: Bool, _ scope: RepeatScope) {
        attempt {
            let receipt = try store.reschedule(board, slot: entry.slot, to: span, allDay: allDay, scope: scope)
            if selection?.board == board.id { selection = nil }
            finish("‘\(entry.displayTitle)’ → " + Self.describe(span.start, timed: !allDay), receipt)
        }
    }

    private func delete(_ entry: CalendarEntry) {
        guard let board = entry.board else { return }
        afterClosingDetails {
            if board.role == .event, board.recurrence != nil {
                asking = Question(entry: entry, change: .delete)
            } else {
                actions.delete(board)
            }
        }
    }

    /// A question can't open over the details sheet, nor while another one is closing.
    private func afterClosingDetails(wait: Bool = false, _ work: @escaping @MainActor () -> Void) {
        let covered = !showsSide && selection != nil
        selection = nil
        guard covered || wait else { return work() }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            work()
        }
    }

    private func answer(_ question: Question, _ scope: RepeatScope) {
        guard let board = question.entry.board else { return }
        switch question.change {
        case .move(let span, let allDay):
            move(board, question.entry, span, allDay, scope)
        case .delete:
            selection = nil
            if scope != .all, let receipt = store.remove(slot: question.entry.slot, from: board, following: scope == .following) {
                finish(scope == .this ? "이 일정만 지웠어요" : "이후 일정을 모두 지웠어요", receipt)
            } else {
                afterClosingDetails(wait: true) { actions.delete(board) }
            }
        }
    }

    private static func describe(_ date: Date, timed: Bool) -> String {
        ScheduleFormat.relativeDay(date) + (timed ? " " + CalendarClock.text(date) : "")
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { importError = error.localizedDescription }
    }

    /// Saves a change and offers to take it back.
    private func finish(_ message: String, _ receipt: CalendarReceipt) {
        guard SaveStatus.shared.flush(store) else { return }
        withAnimation(Motion.quick) { done = Done(message: message, receipt: receipt) }
    }

    @ViewBuilder
    private var undoBar: some View {
        if let done {
            HStack(spacing: metrics.spacing.m) {
                Text(done.message).typed(.meta).foregroundStyle(Palette.ink).lineLimit(2)
                Button("되돌리기") {
                    attempt {
                        if try store.undo(done.receipt) {
                            selection = nil
                            SaveStatus.shared.flush(store)
                        } else {
                            importError = "그사이 내용이 바뀌어서 되돌릴 수 없어요."
                        }
                    }
                    self.done = nil
                }
                .buttonStyle(.text(Palette.accent))
                .fixedSize()
            }
            .padding(.horizontal, metrics.spacing.l)
            .frame(minHeight: metrics.listRowHeight)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: metrics.rowRadius))
            .overlay { RoundedRectangle(cornerRadius: metrics.rowRadius).strokeBorder(Palette.hairline) }
            .padding(.horizontal, metrics.margin)
            .padding(.bottom, metrics.spacing.l)
            .task(id: done.token) {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled, self.done?.token == done.token else { return }
                withAnimation(Motion.quick) { self.done = nil }
            }
        }
    }

    // MARK: Getting around

    private func go(to date: Date) {
        withAnimation(Motion.respecting(reduceMotion, Motion.standard)) { selectedDay = calendar.startOfDay(for: date) }
        listDays = Self.listStep
    }

    private func shift(_ step: Int) {
        let next: Date? = switch mode {
        case .day: calendar.date(byAdding: .day, value: step, to: selectedDay)
        case .week: calendar.date(byAdding: .day, value: step * (compact ? 3 : 7), to: selectedDay)
        case .month: calendar.date(byAdding: .month, value: step, to: selectedDay)
        case .list: calendar.date(byAdding: .day, value: step * 7, to: selectedDay)
        }
        if let next { go(to: next) }
    }

    private var pageSwipe: some Gesture {
        DragGesture(minimumDistance: 32).onEnded { value in
            // Not while something is being dragged to another time.
            guard !drag.isBusy else { return }
            let delta = value.translation
            guard abs(delta.width) > 60, abs(delta.width) > 2 * abs(delta.height) else { return }
            shift(delta.width < 0 ? 1 : -1)
        }
    }

    private var shownDays: [Date] {
        switch mode {
        case .day: return [selectedDay]
        case .week:
            if compact { return Self.run(from: selectedDay, count: 3, calendar) }
            return Self.run(from: calendar.dateInterval(of: .weekOfYear, for: selectedDay)?.start ?? selectedDay, count: 7, calendar)
        case .month: return monthDays()
        case .list: return Self.run(from: selectedDay, count: listDays, calendar)
        }
    }

    private static func run(from day: Date, count: Int, _ calendar: Calendar) -> [Date] {
        (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: day) }
    }

    /// Whole weeks from the week that contains the 1st to the week that contains the last day.
    private func monthDays() -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: selectedDay),
              let first = calendar.dateInterval(of: .weekOfYear, for: month.start)?.start,
              let last = calendar.dateInterval(of: .weekOfYear, for: month.end.addingTimeInterval(-1))?.end else { return Self.run(from: selectedDay, count: 7, calendar) }
        let count = calendar.dateComponents([.day], from: first, to: last).day ?? 42
        return Self.run(from: first, count: count, calendar)
    }

    private func holiday(_ day: Date) -> String? {
        showHolidays ? KoreanHolidays.name(of: day, calendar: calendar) : nil
    }

    // MARK: Data

    private func isShown(_ board: Board) -> Bool {
        guard let category = board.category else { return true }
        return category.isHiddenByDefault ? includeArchives : !hidden.contains(category.rawValue)
    }

    private func makeEntries(from first: Date, through last: Date) -> [CalendarEntry] {
        guard let end = calendar.date(byAdding: .day, value: 1, to: last), first < end else { return [] }
        let interval = DateInterval(start: first, end: end)
        var result: [CalendarEntry] = []
        for board in schedule where isShown(board) {
            switch board.role {
            case .event:
                result += Occurrences.of(board, overlapping: interval, calendar: calendar).map {
                    var entry = CalendarEntry.event(board, $0)
                    entry.faded = !lens.shows(board)
                    return entry
                }
            case .task:
                guard showTasks, lens.shows(board), showCompleted || !board.isCompleted, let due = board.dueDate else { continue }
                if due >= interval.start, due < interval.end { result.append(.task(board, due: due, projected: false)) }
                result += Occurrences.upcoming(of: board, in: interval, calendar: calendar).map { .task(board, due: $0, projected: true) }
            case .board:
                continue
            }
        }
        if showExternal {
            let imported = Set(schedule.compactMap(\.externalEventID))
            result += external.events(in: interval).filter { !imported.contains($0.id) }.map(CalendarEntry.outside)
        }
        return result.sorted(by: CalendarEntry.before)
    }

    private var overdueTasks: [Board] {
        guard showTasks else { return [] }
        return schedule.filter { TaskQuery.isOverdue($0) && isShown($0) && lens.shows($0) }
            .sorted { ($0.dueDate ?? .distantPast) < ($1.dueDate ?? .distantPast) }
    }

    private var undatedTasks: [Board] {
        guard showTasks else { return [] }
        return schedule.filter { $0.role == .task && !$0.isCompleted && $0.dueDate == nil && isShown($0) && lens.shows($0) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Copies an outside event into this app as an event board in the inbox. Importing the
    /// same event again opens the board made the first time.
    private func importEvent(_ event: ExternalCalendar.Event) {
        attempt {
            if let existing = try store.importedEvent(externalID: event.id) {
                actions.select(existing.id)
                return
            }
            let board = try store.createEvent(title: event.title, start: event.start, end: event.end,
                                              allDay: event.isAllDay, externalID: event.id)
            store.setAffiliations(lens.scope.map { [$0] }, for: board)
            SaveStatus.shared.flush(store)
            actions.select(board.id)
        }
    }
}

/// 일 · 주 · 월 · 목록.
private struct CalendarModeSwitch: View {
    @Binding var mode: CalendarMode
    let compact: Bool

    @Environment(\.metrics) private var metrics
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(CalendarMode.allCases, id: \.self) { value in
                let active = mode == value
                Button { withAnimation(Motion.quick) { mode = value } } label: {
                    Text(value.title(compact: compact))
                        .fontWeight(active ? .semibold : .regular)
                        .typed(.meta)
                        .foregroundStyle(active ? Palette.ink : Palette.ink2)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, DeviceClass.current == .mac ? 12 : (compact ? 11 : 16))
                        .frame(minHeight: DeviceClass.current == .mac ? 24 : 36)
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
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("calendar.mode.\(value.rawValue)")
            }
        }
        .padding(3)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: metrics.rowRadius + 3, style: .continuous))
    }
}
