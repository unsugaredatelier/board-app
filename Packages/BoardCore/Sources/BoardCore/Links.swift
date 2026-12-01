import Foundation

/// Minimal view of a board for building links (graph view, backlinks).
public struct BoardRef: Hashable, Sendable {
    public let id: UUID
    public let title: String
    public let parentID: UUID?
    public init(id: UUID, title: String, parentID: UUID?) {
        self.id = id; self.title = title; self.parentID = parentID
    }
}

/// Minimal view of a canvas item for building links.
public struct ItemRef: Hashable, Sendable {
    public let id: UUID
    public let boardID: UUID
    public let kind: CanvasItemKind
    public let markdown: String
    public let fromID: UUID?
    public let toID: UUID?
    public let targetBoardID: UUID?
    public let targetItemID: UUID?

    public init(id: UUID, boardID: UUID, kind: CanvasItemKind, markdown: String = "",
                fromID: UUID? = nil, toID: UUID? = nil, targetBoardID: UUID? = nil, targetItemID: UUID? = nil) {
        self.id = id; self.boardID = boardID; self.kind = kind; self.markdown = markdown
        self.fromID = fromID; self.toID = toID; self.targetBoardID = targetBoardID; self.targetItemID = targetItemID
    }
}

public struct BoardLink: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        /// Parent → child board. Drawn as a thin line.
        case hierarchy
        /// Arrow drawn on a canvas between two board cards.
        case arrow
        /// `[[title]]` in a document card.
        case wikiLink
        /// Shortcut card pointing at a board or at a card on another board.
        case shortcut
    }
    public let from: UUID
    public let to: UUID
    public let kind: Kind
    public init(from: UUID, to: UUID, kind: Kind) { self.from = from; self.to = to; self.kind = kind }
}

public enum LinkIndex {
    /// Every edge between boards. Links to unknown boards and self-links are dropped.
    /// Titles are matched exactly; with duplicate titles the first board in `boards` wins.
    public static func links(boards: [BoardRef], items: [ItemRef]) -> [BoardLink] {
        let ids = Set(boards.map(\.id))
        var byTitle: [String: UUID] = [:]
        for board in boards where byTitle[board.title] == nil { byTitle[board.title] = board.id }
        let itemBoard = Dictionary(items.map { ($0.id, $0.boardID) }, uniquingKeysWith: { first, _ in first })

        var result: [BoardLink] = []
        var seen = Set<BoardLink>()
        func add(_ from: UUID?, _ to: UUID?, _ kind: BoardLink.Kind) {
            guard let from, let to, from != to, ids.contains(from), ids.contains(to) else { return }
            let link = BoardLink(from: from, to: to, kind: kind)
            if seen.insert(link).inserted { result.append(link) }
        }

        for board in boards { add(board.parentID, board.id, .hierarchy) }
        for item in items {
            switch item.kind {
            case .arrow:
                add(item.fromID, item.toID, .arrow)
            case .document:
                for title in WikiLink.titles(in: item.markdown) { add(item.boardID, byTitle[title], .wikiLink) }
            case .shortcut:
                add(item.boardID, item.targetBoardID ?? item.targetItemID.flatMap { itemBoard[$0] }, .shortcut)
            default:
                break
            }
        }
        return result
    }

    /// Boards that link to `id` (everything except the parent-child line).
    public static func backlinks(to id: UUID, in links: [BoardLink]) -> [UUID] {
        var seen = Set<UUID>()
        return links.filter { $0.to == id && $0.kind != .hierarchy }.map(\.from).filter { seen.insert($0).inserted }
    }

    /// Boards within `hops` links of `id`, in any direction. Used by the local graph.
    public static func neighborhood(of id: UUID, in links: [BoardLink], hops: Int = 1) -> Set<UUID> {
        var adjacency: [UUID: Set<UUID>] = [:]
        for link in links {
            adjacency[link.from, default: []].insert(link.to)
            adjacency[link.to, default: []].insert(link.from)
        }
        var visited: Set<UUID> = [id]
        var frontier: Set<UUID> = [id]
        for _ in 0..<max(0, hops) {
            frontier = Set(frontier.flatMap { adjacency[$0] ?? [] }).subtracting(visited)
            visited.formUnion(frontier)
        }
        return visited
    }
}
