import SwiftUI
import BoardCore
import BoardData

/// "등록": type anything, see how it was sorted, save. Nothing is stored before "저장".
struct CaptureSheet: View {
    let boards: [Board]
    /// Stores the items. Returns whether they are in the app.
    let commit: ([CapturedItem]) -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.metrics) private var metrics
    @FocusState private var focused: Bool
    @AffiliationLens private var lens
    private let settings = CaptureSettings.shared

    @State private var text = CaptureSettings.shared.draft
    @State private var rows: [CaptureRow] = []
    @State private var sorting: Task<Void, Never>?
    @State private var problem: CaptureError?
    @State private var tooLong = false
    @State private var saveFailed = false
    @State private var showingSettings = false
    @State private var placing: CaptureRow?
    @State private var opened: UUID?

    private var review: CaptureReview { CaptureReview(rows: rows, boards: boards, lens: lens) }
    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Group {
                if rows.isEmpty { writing } else { reviewing }
            }
            .background(Palette.surface)
            .navigationTitle(rows.isEmpty ? "등록" : "이렇게 저장할까요?")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
            .navigationDestination(isPresented: $showingSettings) { CaptureSettingsView() }
            .navigationDestination(item: $placing) { row in
                BoardPlaceList(boards: boards, parent: parent(of: row), category: area(of: row))
            }
        }
        .tint(Palette.accent)
        .interactiveDismissDisabled(!rows.isEmpty || sorting != nil)
        .onDisappear { sorting?.cancel() }
        #if os(macOS)
        .frame(width: 540, height: 620)
        #endif
        .presentationDetents([.large])
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if rows.isEmpty {
                Button("취소") { dismiss() }.accessibilityIdentifier("capture.cancel")
            } else {
                Button("다시 쓰기") { rows = [] }.accessibilityIdentifier("capture.back")
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if !rows.isEmpty {
                Button("\(review.kept.count)개 저장", action: save)
                    .disabled(!review.canSave)
                    .accessibilityIdentifier("capture.save")
            } else if sorting != nil {
                ProgressView().controlSize(.small)
            } else {
                Button("분류", action: sort)
                    .disabled(isEmpty || !settings.hasKey)
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityIdentifier("capture.sort")
            }
        }
    }

    // MARK: Writing

    private var writing: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.m) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .typed(.row)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .disabled(sorting != nil)
                    .accessibilityLabel("등록할 내용")
                    .accessibilityIdentifier("capture.text")
                if text.isEmpty {
                    Text("생각나는 대로 적으세요.\n예: 다음 주 화요일 3시 위생점검, 포장재 주문해야 함")
                        .typed(.row)
                        .foregroundStyle(Palette.ink3)
                        .padding(.horizontal, 5)
                        .padding(.vertical, DeviceClass.current == .mac ? 0 : 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            if let message {
                Text(message).typed(.meta).foregroundStyle(Palette.accent)
                    .fixedSize(horizontal: false, vertical: true)
            } else if sorting != nil {
                Text("분류하고 있어요. 몇십 초 걸릴 수 있어요.").typed(.meta).foregroundStyle(Palette.ink2)
            }
            Hairline()
            HStack {
                Button("수집함에 그대로 넣기", action: saveUnsorted)
                    .buttonStyle(.text(isEmpty || sorting != nil ? Palette.ink4 : Palette.ink))
                    .disabled(isEmpty || sorting != nil)
                    .help("분류하지 않고 한 줄에 하나씩 수집함에 넣어요")
                    .accessibilityIdentifier("capture.inbox")
                Spacer(minLength: metrics.spacing.m)
                Button("설정") { showingSettings = true }
                    .buttonStyle(.text(settings.hasKey && problem?.needsSettings != true ? Palette.ink2 : Palette.accent))
                    .accessibilityIdentifier("capture.settings")
            }
            .frame(minHeight: metrics.minHitTarget)
        }
        .padding(metrics.margin)
        .onAppear {
            settings.refreshKey()
            focused = true
        }
        .onChange(of: text) { _, new in
            settings.draft = new
            problem = nil
            tooLong = false
        }
    }

    private var message: String? {
        if saveFailed { return "저장하지 못했어요. 다시 시도해 주세요." }
        if tooLong { return "한 번에 \(CaptureRequest.maxLength.formatted())자까지 분류할 수 있어요. 나눠서 등록해 주세요." }
        if let problem { return problem.message }
        return settings.hasKey ? nil : "자동 분류를 쓰려면 설정에서 API 키를 넣어 주세요."
    }

    private func sort() {
        guard sorting == nil, !isEmpty else { return }
        guard text.count <= CaptureRequest.maxLength else { tooLong = true; return }
        problem = nil
        saveFailed = false
        focused = false
        let text = text
        let context = CaptureContext(boards: boards, lens: lens, settings: settings)
        let model = settings.model.rawValue
        sorting = Task {
            defer { sorting = nil }
            do {
                let drafts = try await CaptureClient.sort(text, context: context, model: model)
                guard !Task.isCancelled else { return }
                let scope = lens.scope
                rows = drafts.map { draft in
                    var draft = draft
                    // Looking at one affiliation, a new item belongs to it unless the text says otherwise.
                    if draft.affiliations.isEmpty, let scope { draft.affiliations = [scope] }
                    return CaptureRow(draft)
                }
            } catch is CancellationError {
            } catch {
                problem = error as? CaptureError ?? .other(error.localizedDescription)
            }
        }
    }

    /// Works without a key or a connection: each line waits in the inbox as a task.
    private func saveUnsorted() {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        finish(lines.map { CapturedItem(board: Board(title: $0, role: .task), place: .category(.inbox)) }, corrections: [])
    }

    private func save() {
        guard review.canSave else { return }
        finish(review.items(), corrections: review.corrections())
    }

    private func finish(_ items: [CapturedItem], corrections: [CaptureContext.Correction]) {
        guard commit(items) else { saveFailed = true; return }
        settings.remember(corrections)
        text = ""
        settings.draft = ""
        dismiss()
    }

    // MARK: Reviewing

    private var reviewing: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if saveFailed {
                    Text("저장하지 못했어요. 다시 시도해 주세요.").typed(.meta).foregroundStyle(Palette.accent)
                }
                ForEach(rows) { row in
                    CaptureRowView(row: row, review: review, isOpen: opened == row.id,
                                   toggleOpen: { withAnimation(Motion.quick) { opened = opened == row.id ? nil : row.id } },
                                   pickBoard: { placing = row })
                        .padding(.vertical, metrics.spacing.m)
                        .overlay(alignment: .bottom) { Hairline() }
                }
            }
            .padding(.horizontal, metrics.margin)
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
    }

    // The place list sets the board first and then its area.
    private func parent(of row: CaptureRow) -> Binding<Board?> {
        Binding(get: { if case .board(let id) = row.place { review.board(id) } else { nil } },
                set: { if let board = $0 { row.move(to: .board(board.id)) } else { row.move(to: .area(.inbox)) } })
    }

    private func area(of row: CaptureRow) -> Binding<BoardCategory> {
        Binding(get: { if case .area(let area) = row.place { area } else { .inbox } },
                set: { area in
                    if case .board = row.place { return }
                    row.move(to: .area(area))
                })
    }
}

private struct CaptureRowView: View {
    @Bindable var row: CaptureRow
    let review: CaptureReview
    let isOpen: Bool
    let toggleOpen: () -> Void
    let pickBoard: () -> Void

    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
            Button { withAnimation(Motion.quick) { row.keep.toggle() } } label: {
                Image(systemName: row.keep ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(row.keep ? Palette.ink : Palette.ink3)
                    .contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.title)
            .accessibilityValue(row.keep ? "저장함" : "저장 안 함")
            .accessibilityIdentifier("capture.keep.\(row.original.title)")
            // The menus and the date line bring their own touch height, so no extra space here.
            VStack(alignment: .leading, spacing: DeviceClass.current == .mac ? metrics.spacing.xs : 0) {
                TextField("제목", text: $row.title, axis: .vertical)
                    .textFieldStyle(.plain)
                    .typed(.rowStrong)
                    .foregroundStyle(row.keep ? Palette.ink : Palette.ink3)
                if row.keep { details }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var details: some View {
        if let question = row.original.question { ask(question).padding(.top, metrics.spacing.xs) }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.spacing.l) { choices }
            VStack(alignment: .leading, spacing: 0) { choices }
        }
        if row.kind != .board {
            Button(action: toggleOpen) {
                HStack(spacing: metrics.spacing.xs) {
                    Text(schedule).foregroundStyle(Palette.ink2).multilineTextAlignment(.leading)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").imageScale(.small).foregroundStyle(Palette.ink3)
                }
                .typed(.meta)
                .frame(minHeight: metrics.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("capture.schedule.\(row.original.title)")
            if isOpen { ScheduleFields(board: row.board) }
        }
        if !row.original.note.isEmpty {
            TextField("메모", text: $row.note, axis: .vertical)
                .textFieldStyle(.plain)
                .typed(.meta)
                .foregroundStyle(Palette.ink2)
        }
    }

    private func ask(_ question: String) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xs) {
            Text(question).typed(.row).foregroundStyle(row.answer == nil ? Palette.accent : Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: metrics.spacing.s) { options }.fixedSize()
                VStack(spacing: metrics.spacing.xs) { options }
            }
        }
    }

    private var options: some View {
        ForEach(row.original.options) { option in
            let chosen = row.answer == option
            Button { row.choose(option) } label: {
                Text(option.label)
                    .typed(.meta)
                    .foregroundStyle(chosen ? Palette.surface : Palette.ink)
                    .padding(.horizontal, metrics.spacing.m)
                    .frame(maxWidth: .infinity, minHeight: DeviceClass.current == .mac ? 26 : 40)
                    .background(chosen ? Palette.ink : Palette.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }

    // MARK: Kind, place, affiliation

    @ViewBuilder
    private var choices: some View {
        Menu {
            Picker("종류", selection: Binding(get: { row.kind }, set: { row.change(to: $0) })) {
                ForEach([BoardRole.task, .event, .board], id: \.self) { Text($0.captureName).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: { label(row.kind.captureName) }
        .accessibilityLabel("종류, \(row.kind.captureName)")
        .accessibilityIdentifier("capture.kind.\(row.original.title)")

        Menu {
            Button("보드 고르기…", systemImage: "square.on.square", action: pickBoard)
            let holders = review.holders(for: row)
            if !holders.isEmpty {
                Section("함께 만드는 보드") {
                    ForEach(holders) { holder in
                        Button(holder.title) { row.move(to: .draft(holder.id)) }
                    }
                }
            }
            Section("영역") {
                ForEach(BoardCategory.allCases) { area in
                    Button(area.displayName, systemImage: area.symbol) { row.move(to: .area(area)) }
                }
            }
        } label: { label(review.placeName(of: row)) }
        .accessibilityLabel("저장할 곳, \(review.placeName(of: row))")
        .accessibilityIdentifier("capture.place.\(row.original.title)")

        if review.choosesAffiliation(row) {
            let ids = review.affiliations(of: row)
            let names = review.lens.all.filter { ids.contains($0.id) }.map(\.name).joined(separator: " · ")
            Menu {
                ForEach(review.lens.all) { item in
                    Toggle(item.name, isOn: Binding(get: { row.affiliations.contains(item.id) }, set: { _ in row.toggle(item.id) }))
                }
            } label: { label(names.isEmpty ? "소속 고르기" : names, color: names.isEmpty ? Palette.accent : Palette.ink) }
            .accessibilityLabel(names.isEmpty ? "소속 고르기" : "소속, \(names)")
            .accessibilityIdentifier("capture.affiliation.\(row.original.title)")
        }
    }

    private func label(_ text: String, color: Color = Palette.ink) -> some View {
        HStack(spacing: metrics.spacing.xxs) {
            Text(text).lineLimit(1).truncationMode(.middle).foregroundStyle(color)
            Image(systemName: "chevron.up.chevron.down").imageScale(.small).foregroundStyle(Palette.ink3)
        }
        .typed(.meta)
        .frame(minHeight: metrics.minHitTarget)
        .contentShape(Rectangle())
    }

    /// "내일 오후 3:00 · 매주 · 알림"
    private var schedule: String {
        var parts = [ScheduleFormat.detail(for: row.board) ?? "날짜 없음"]
        if let rule = row.board.recurrence { parts.append(rule.captureName) }
        if !row.board.reminders.isEmpty { parts.append("알림") }
        return parts.joined(separator: " · ")
    }
}

private extension BoardRole {
    var captureName: String {
        switch self {
        case .task: "태스크"
        case .event: "일정"
        case .board: "보드"
        }
    }
}

private extension Recurrence {
    var captureName: String {
        let (one, unit) = switch frequency {
        case .daily: ("매일", "일")
        case .weekly: ("매주", "주")
        case .monthly: ("매월", "개월")
        case .yearly: ("매년", "년")
        }
        let every = interval > 1 ? "\(interval)\(unit)마다" : one
        switch workday {
        case .firstOfMonth: return every + " 첫 평일"
        case .lastOfMonth: return every + " 마지막 평일"
        case .onOrAfterDay, .onOrBeforeDay: return every + " \(anchorDay ?? 1)일 기준 평일"
        case nil: break
        }
        guard frequency == .weekly, !weekdays.isEmpty else { return every }
        let names = ["일", "월", "화", "수", "목", "금", "토"]
        // Monday first.
        return every + " " + weekdays.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.compactMap { names[safe: $0 - 1] }.joined(separator: "·")
    }
}
