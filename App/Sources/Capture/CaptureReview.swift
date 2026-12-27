import Foundation
import BoardCore
import BoardData

/// One suggested item on the review page. Its dates and alarms live on a board that isn't stored
/// yet, so the same fields edit it as everywhere else.
@MainActor @Observable
final class CaptureRow: Identifiable, Hashable {
    nonisolated let id: UUID
    let original: CaptureDraft
    let board: Board
    private(set) var draft: CaptureDraft
    var title: String
    var note: String
    var keep = true
    private(set) var answer: CaptureDraft.Option?
    /// Sorted differently from the suggestion, which the next request mentions.
    private(set) var corrected = false

    init(_ draft: CaptureDraft) {
        id = draft.id
        original = draft
        self.draft = draft
        title = draft.title
        note = draft.note
        board = Board(title: draft.title, role: draft.kind)
        applyTiming()
    }

    nonisolated static func == (a: CaptureRow, b: CaptureRow) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var kind: BoardRole { board.role }
    var place: CaptureDraft.Place { draft.place }
    var affiliations: Set<UUID> { draft.affiliations }

    func choose(_ option: CaptureDraft.Option) {
        // Dates and alarms set by hand stay unless the question is about them.
        let changesDates = original.options.flatMap(\.changes).contains { change in
            switch change {
            case .place, .affiliations: false
            default: true
            }
        }
        answer = option
        draft = draft.answered(option, original: original)
        if changesDates { applyTiming() }
    }

    func move(to place: CaptureDraft.Place) {
        guard place != draft.place else { return }
        draft.place = place
        corrected = true
    }

    func toggle(_ affiliation: UUID) {
        if draft.affiliations.remove(affiliation) == nil { draft.affiliations.insert(affiliation) }
    }

    /// The time chosen so far carries over to the other kind.
    func change(to kind: BoardRole) {
        guard kind != board.role else { return }
        switch kind {
        case .event:
            let start = board.dueDate ?? board.startDate ?? EventTiming.suggestedStart()
            let allDay = board.dueDate != nil && !board.hasDueTime
            board.startDate = start
            board.endDate = allDay ? EventTiming.allDay(from: start, through: start).end : start.addingTimeInterval(3600)
            board.isAllDay = allDay
        case .task:
            if let start = board.startDate {
                board.dueDate = board.isAllDay ? Calendar.current.startOfDay(for: start) : start
                board.hasDueTime = !board.isAllDay
            }
        case .board:
            break
        }
        board.role = kind
        draft.kind = kind
        corrected = true
    }

    private func applyTiming() {
        let timing = draft.timing()
        board.role = draft.kind
        board.dueDate = nil
        board.hasDueTime = false
        board.startDate = nil
        board.endDate = nil
        board.isAllDay = false
        switch draft.kind {
        case .board: break
        case .task:
            board.dueDate = timing.start
            board.hasDueTime = timing.start != nil && !timing.allDay
        case .event:
            board.startDate = timing.start
            board.endDate = timing.end
            board.isAllDay = timing.allDay
        }
        board.recurrence = timing.recurrence
        board.reminders = timing.reminders
    }

    /// Leaves only what belongs to the chosen kind.
    func finish() {
        board.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if board.role != .task { board.dueDate = nil; board.hasDueTime = false }
        if board.role != .event { board.startDate = nil; board.endDate = nil; board.isAllDay = false }
        if board.role == .board { board.recurrence = nil; board.reminders = [] }
    }
}

/// Everything on the review page, and where each item ends up.
@MainActor
struct CaptureReview {
    let rows: [CaptureRow]
    /// Every board that can hold something.
    let boards: [Board]
    let lens: AffiliationLens

    var kept: [CaptureRow] { rows.filter(\.keep) }
    var canSave: Bool { !kept.isEmpty && kept.allSatisfy { !isUntitled($0) && !needsAffiliation($0) } }

    func isUntitled(_ row: CaptureRow) -> Bool { row.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// New boards other items can go into: not inside another one themselves.
    func holders(for row: CaptureRow) -> [CaptureRow] {
        guard !rows.contains(where: { $0.place == .draft(row.id) }) else { return [] }
        return kept.filter { other in
            if case .draft = other.place { return false }
            return other !== row && other.kind == .board
        }
    }

    private func holder(_ id: CaptureDraft.ID) -> CaptureRow? { rows.first { $0.id == id } }

    /// Where it really goes: what was meant for a new board that isn't saved goes where that board would have.
    func place(of row: CaptureRow) -> CaptureDraft.Place {
        guard case .draft(let id) = row.place else { return row.place }
        guard let holder = holder(id) else { return .area(.inbox) }
        return holder.keep ? row.place : holder.place
    }

    func affiliations(of row: CaptureRow) -> Set<UUID> {
        guard row.affiliations.isEmpty, case .draft(let id) = row.place, let holder = holder(id), !holder.keep else { return row.affiliations }
        return holder.affiliations
    }

    func board(_ id: UUID) -> Board? { boards.first { $0.id == id } }

    /// Whether the affiliation is chosen here, rather than followed from the board it goes into.
    func choosesAffiliation(_ row: CaptureRow) -> Bool {
        switch place(of: row) {
        case .area(let area): area != .inbox && area != .archives
        case .board(let id): board(id).map { !lens.isDecided($0) && $0.category != .inbox && $0.category != .archives } ?? false
        case .draft: false
        }
    }

    func needsAffiliation(_ row: CaptureRow) -> Bool {
        choosesAffiliation(row) && !lens.all.contains { affiliations(of: row).contains($0.id) }
    }

    func placeName(of row: CaptureRow) -> String {
        switch place(of: row) {
        case .area(let area): area.displayName
        case .board(let id): board(id)?.displayTitle ?? BoardCategory.inbox.displayName
        case .draft(let id): holder(id)?.title ?? BoardCategory.inbox.displayName
        }
    }

    func items() -> [CapturedItem] {
        kept.map { row in
            row.finish()
            let place: CapturedItem.Place = switch place(of: row) {
            case .area(let area): .category(area)
            case .board(let id): board(id).map { .board($0) } ?? .category(.inbox)
            case .draft(let id): holder(id).map { .captured($0.board) } ?? .category(.inbox)
            }
            return CapturedItem(board: row.board, note: row.note.trimmingCharacters(in: .whitespacesAndNewlines),
                                place: place, affiliations: choosesAffiliation(row) ? affiliations(of: row) : [])
        }
    }

    /// How the person sorted what the model had put elsewhere or asked about.
    func corrections() -> [CaptureContext.Correction] {
        kept.filter { $0.corrected || $0.answer != nil }.map {
            CaptureContext.Correction(title: $0.title, kind: $0.kind, place: placeName(of: $0))
        }
    }
}

extension CaptureContext {
    /// What the model gets to know: names of boards in use, most recently used first.
    @MainActor
    init(boards: [BoardData.Board], lens: AffiliationLens, settings: CaptureSettings) {
        let open = boards.filter { board in
            !board.title.trimmingCharacters(in: .whitespaces).isEmpty && board.category != .archives && board.category != nil
        }
        let recent = open.sorted { $0.updatedAt > $1.updatedAt }.prefix(300)
        self.init(
            boards: recent.map { board in
                let ids = board.affiliations
                return .init(id: board.id, path: [board.locationPath, board.displayTitle].compactMap { $0 }.joined(separator: " › "),
                             affiliations: lens.all.filter { ids.contains($0.id) }.map(\.name))
            },
            affiliations: lens.all.map { .init(id: $0.id, name: $0.name) },
            hints: settings.hints, corrections: settings.corrections)
    }
}
