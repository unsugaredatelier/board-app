import Foundation
import SwiftData
import CryptoKit
import BoardCore

/// The text of the boards as the board server (`server/`) keeps it, for Claude to read from anywhere.
/// Pictures, files and drawings are never part of it. What needs the app's own rules (repeats,
/// working days, links between boards) is worked out here, so the server only has to look it up.
@MainActor
public struct BoardCopy {
    /// One board, card or arrow, ready to send.
    public struct Record {
        public let id: String
        /// When the person last changed it, in milliseconds.
        public let updated: Int
        /// The whole record as JSON, the same bytes for the same content.
        public let json: Data
        public let hash: String
    }

    /// Longer cards are cut: one record has to fit in one row of the server's database.
    static let cardLimit = 200_000

    private let store: BoardStore
    private let tools: BoardTools
    private let now: Date
    /// Boards that belong only to these stay here, with everything inside them.
    private let excluded: Set<UUID>

    public init(store: BoardStore, excluded: Set<UUID> = [], now: Date = Date(), timeZone: TimeZone = .current) {
        self.store = store
        self.excluded = excluded
        self.now = now
        tools = BoardTools(store: store, now: now, timeZone: timeZone)
    }

    public func records() throws -> [Record] {
        let names = try tools.affiliationNames()
        let boards = try store.allBoards().filter { !isLeftOut($0) }
        let kept = Set(boards.map(\.id))
        var linked: [UUID: [String]] = [:]
        for link in try store.links() where link.kind != .hierarchy && kept.contains(link.from) {
            let from = link.from.uuidString
            if linked[link.to]?.contains(from) != true { linked[link.to, default: []].append(from) }
        }
        let window = window()
        var result = [try info(names: names, window: window)]
        for board in boards {
            result.append(try record(of: board, names: names, linkedFrom: linked[board.id] ?? [], window: window))
            for item in board.items ?? [] {
                if let record = try record(of: item, on: board) { result.append(record) }
            }
        }
        return result
    }

    private func isLeftOut(_ board: Board) -> Bool {
        guard !excluded.isEmpty else { return false }
        return ([board] + board.ancestors).contains { each in
            let own = each.affiliations
            return !own.isEmpty && own.isSubset(of: excluded)
        }
    }

    /// Repeating events are sent with their dates from a year back to two years ahead. Whole
    /// months, so the records change once a month and not every day.
    private func window() -> DateInterval {
        let calendar = tools.calendar
        let month = calendar.dateInterval(of: .month, for: now)?.start ?? calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .month, value: -12, to: month) ?? month
        let end = calendar.date(byAdding: .month, value: 25, to: month) ?? month
        return DateInterval(start: start, end: max(start, end))
    }

    private func info(names: [UUID: String], window: DateInterval) throws -> Record {
        let lastDay = tools.calendar.date(byAdding: .day, value: -1, to: window.end) ?? window.end
        return try record(id: "info", type: "info", parent: nil, updated: .distantPast, [
            "data": [
                "time_zone": tools.calendar.timeZone.identifier,
                "affiliations": try store.affiliations().filter { !excluded.contains($0.id) }.map(\.name),
                "areas": BoardCategory.allCases.map { ["id": $0.rawValue, "name": $0.displayName, "hidden": $0.isHiddenByDefault] },
                "window": [tools.day(window.start), tools.day(lastDay)],
            ] as [String: Any],
        ])
    }

    private func record(of board: Board, names: [UUID: String], linkedFrom: [String], window: DateInterval) throws -> Record {
        var out = tools.summary(board, names, withPath: false)
        out["id"] = nil
        // The server knows what time it is when Claude asks.
        out["overdue"] = nil
        var data: [String: Any] = ["out": out, "sort": board.sortIndex, "created": milliseconds(board.createdAt)]
        let affiliations = board.affiliations.subtracting(excluded).compactMap { names[$0] }.sorted()
        if !affiliations.isEmpty { data["affiliations"] = affiliations }
        if board.parent == nil, let area = board.rootCategory { data["area"] = area.rawValue }
        if board.role == .task, let due = board.dueDate { data["due"] = milliseconds(due) }

        var extra: [String: Any] = [:]
        if board.drawingData != nil {
            extra["handwriting"] = board.drawingText.isEmpty ? "(handwriting that was not recognized as text)" : board.drawingText
        }
        if !linkedFrom.isEmpty { extra["links"] = linkedFrom }
        if board.role == .event, board.recurrence != nil {
            extra["spans"] = Occurrences.of(board, overlapping: window, calendar: tools.calendar).map { span -> [String] in
                let times = tools.times(span.start, span.end, allDay: board.isAllDay)
                return [tools.day(span.slot)] + ["date", "time", "end_date", "end_time"].map { times[$0] as? String ?? "" }
            }
        }
        var fields: [String: Any] = ["data": data, "search": searchable([board.title, board.drawingText])]
        if !extra.isEmpty { fields["extra"] = extra }
        return try record(id: board.id.uuidString, type: "board", parent: board.parent?.id, updated: board.updatedAt, fields)
    }

    private func record(of item: CanvasItem, on board: Board) throws -> Record? {
        let position: [Any] = [item.y, item.x, milliseconds(item.createdAt)]
        if item.kind == .arrow {
            guard let from = item.fromID, let to = item.toID else { return nil }
            let data: [String: Any] = ["out": ["from": from.uuidString, "to": to.uuidString], "at": position]
            return try record(id: item.id.uuidString, type: "arrow", parent: board.id, updated: item.updatedAt, ["data": data])
        }
        var out = tools.card(item)
        for key in ["id", "text", "truncated"] { out[key] = nil }
        let whole = tools.body(of: item)
        let text = String(whole.prefix(Self.cardLimit)).precomposedStringWithCanonicalMapping
        if whole.count > Self.cardLimit { out["cut_off"] = "Only the first \(Self.cardLimit) characters are in the copy." }
        // Pictures keep their angle in `urlString`.
        let link = item.kind == .image ? "" : item.urlString ?? ""
        return try record(id: item.id.uuidString, type: "card", parent: board.id, updated: item.updatedAt, [
            "data": ["out": out, "at": position] as [String: Any],
            "body": text,
            // The card's own text comes first: the server finds the place of a match that way.
            "search": searchable([text, link, item.fileName ?? ""]),
        ])
    }

    private func searchable(_ texts: [String]) -> String {
        texts.filter { !$0.isEmpty }.joined(separator: "\n").precomposedStringWithCanonicalMapping.lowercased()
    }

    private func milliseconds(_ date: Date) -> Int { Int((date.timeIntervalSince1970 * 1000).rounded()) }

    private func record(id: String, type: String, parent: UUID?, updated: Date, _ fields: [String: Any]) throws -> Record {
        let updated = updated == .distantPast ? 0 : milliseconds(updated)
        var object = fields
        object["id"] = id
        object["type"] = type
        object["updated"] = updated
        if let parent { object["parent"] = parent.uuidString }
        let json = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        let hash = SHA256.hash(data: json).map { String(format: "%02x", $0) }.joined()
        return Record(id: id, updated: updated, json: json, hash: hash)
    }
}
