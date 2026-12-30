import Foundation
import SwiftData
import BoardCore

/// One reviewed item from "등록", filled in but not stored yet.
public struct CapturedItem {
    public enum Place {
        /// The top of an area, or the inbox.
        case category(BoardCategory)
        case board(Board)
        /// Inside another item of the same save.
        case captured(Board)
    }

    public let board: Board
    public let note: String
    public let place: Place
    /// Kept on the item itself at the top of an area. For a board that belongs nowhere yet, it is
    /// given to that board's top, as when adding to it anywhere else.
    public let affiliations: Set<UUID>

    public init(board: Board, note: String = "", place: Place, affiliations: Set<UUID> = []) {
        self.board = board
        self.note = note
        self.place = place
        self.affiliations = affiliations
    }
}

extension BoardStore {
    /// What one save made, to take it back.
    public struct CaptureReceipt {
        fileprivate struct State: Equatable {
            let id: UUID
            let updatedAt: Date
            let isCompleted: Bool
            let itemCount: Int
            let hasDrawing: Bool

            init(_ board: Board) {
                id = board.id
                updatedAt = board.updatedAt
                isCompleted = board.isCompleted
                itemCount = board.items?.count ?? 0
                hasDrawing = board.drawingData != nil
            }
        }
        fileprivate let made: [State]
    }

    /// Stores reviewed items: boards that hold others first.
    @discardableResult
    public func add(_ captured: [CapturedItem]) throws -> CaptureReceipt {
        func isInside(_ item: CapturedItem) -> Bool { if case .captured = item.place { true } else { false } }
        for item in captured.filter({ !isInside($0) }) + captured.filter(isInside) {
            let board = item.board
            let own = item.affiliations.isEmpty ? nil : item.affiliations
            switch item.place {
            case .category(let category):
                try add(board, in: category)
                setAffiliations(own, for: board)
            case .board(let parent):
                add(board, to: parent)
                if let own, parent.affiliations.isEmpty { setAffiliations(own, for: parent.root) }
            case .captured(let parent):
                add(board, to: parent)
            }
            if !item.note.isEmpty {
                let card = addItem(.document, to: board, at: (x: 0, y: 0))
                card.markdown = item.note
                card.width = 320
                card.height = 240
            }
        }
        return CaptureReceipt(made: captured.map { .init($0.board) })
    }

    /// Deletes what `receipt` made, unless something was changed or put inside since.
    public func undo(_ receipt: CaptureReceipt) throws -> Bool {
        var boards: [Board] = []
        for state in receipt.made {
            guard let board = try board(id: state.id), CaptureReceipt.State(board) == state else { return false }
            boards.append(board)
        }
        let ids = Set(boards.map(\.id))
        guard boards.allSatisfy({ ($0.children ?? []).allSatisfy { ids.contains($0.id) } }) else { return false }
        // A board takes what is inside with it.
        for board in boards.filter({ $0.parent.map { !ids.contains($0.id) } ?? true }) { delete(board) }
        return true
    }
}
