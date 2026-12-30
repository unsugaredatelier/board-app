import Foundation
import BoardCore

/// How a list of boards can be put in order at once. It rewrites the order by hand rather than
/// staying switched on, so boards can still be dragged afterwards.
public enum BoardSort: String, CaseIterable, Identifiable, Sendable {
    case name, edited, created
    public var id: String { rawValue }
}

/// The order of boards in the sidebar: inside an area, or inside another board.
extension BoardStore {
    public enum Side: Sendable { case before, after }

    public struct OrderReceipt {
        fileprivate let before: [UUID: Double]
        fileprivate let after: [UUID: Double]
    }

    /// Boards next to each other in the sidebar. Tasks and events have their own lists.
    public func boards(in place: Destination) throws -> [Board] {
        switch place {
        case .category(let category): try roots(in: category).filter { $0.role == .board }
        case .board(let parent): parent.treeChildren.filter { $0.role == .board }
        }
    }

    /// Puts boards right before or after `target`, moving them to its area or board if they're elsewhere.
    public func place(_ moving: [Board], _ side: Side, _ target: Board) throws {
        let moving = moving.filter { $0 !== target }
        guard !moving.isEmpty else { return }
        let destination: Destination
        if let parent = target.parent {
            destination = .board(parent)
        } else if let category = target.rootCategory {
            destination = .category(category)
        } else {
            return
        }
        try move(moving, to: destination)
        let siblings = try boards(in: destination)
        let placed = moving.filter { board in siblings.contains { $0 === board } }
        var order = siblings.filter { board in !placed.contains { $0 === board } }
        guard let index = order.firstIndex(where: { $0 === target }) else { return }
        order.insert(contentsOf: placed, at: side == .before ? index : index + 1)
        renumber(order)
    }

    @discardableResult
    public func sort(_ place: Destination, by sort: BoardSort) throws -> OrderReceipt {
        let boards = try boards(in: place)
        let before = Self.indexes(boards)
        switch sort {
        case .name:
            // Untitled boards go last. Equal names keep their order (the sort is stable).
            renumber(boards.sorted { a, b in
                if a.title.isEmpty || b.title.isEmpty { return !a.title.isEmpty && b.title.isEmpty }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            })
        case .edited:
            let dates = Dictionary(boards.map { ($0.id, $0.lastEdited) }, uniquingKeysWith: max)
            renumber(boards.sorted { dates[$0.id]! > dates[$1.id]! })
        case .created:
            renumber(boards.sorted { $0.createdAt < $1.createdAt })
        }
        return OrderReceipt(before: before, after: Self.indexes(boards))
    }

    /// Puts the old order back, unless a board was moved, reordered or deleted since.
    public func undo(_ receipt: OrderReceipt) throws -> Bool {
        var targets: [(Board, Double)] = []
        for (id, index) in receipt.after {
            guard let board = try board(id: id), board.sortIndex == index, let old = receipt.before[id] else { return false }
            targets.append((board, old))
        }
        for (board, old) in targets where board.sortIndex != old { board.sortIndex = old }
        return true
    }

    /// Writes only what changed, so little has to sync. `updatedAt` stays: a new place isn't an edit.
    private func renumber(_ boards: [Board]) {
        for (index, board) in boards.enumerated() where board.sortIndex != Double(index) {
            board.sortIndex = Double(index)
        }
    }

    private static func indexes(_ boards: [Board]) -> [UUID: Double] {
        Dictionary(boards.map { ($0.id, $0.sortIndex) }, uniquingKeysWith: { first, _ in first })
    }
}

extension Board {
    /// The latest change to the board, its cards or anything inside it.
    var lastEdited: Date {
        ([self] + descendants).reduce(.distantPast) { latest, board in
            (board.items ?? []).reduce(max(latest, board.updatedAt)) { max($0, $1.updatedAt) }
        }
    }
}
