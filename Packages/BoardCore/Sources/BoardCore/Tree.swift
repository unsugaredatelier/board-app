import Foundation

/// A board in the tree. Only top-level boards carry a category; everything below inherits it,
/// so moving a board moves its whole subtree with no extra bookkeeping.
public protocol BoardTreeNode: AnyObject {
    var treeParent: Self? { get }
    var treeChildren: [Self] { get }
    /// Set on top-level boards only.
    var rootCategory: BoardCategory? { get }
}

public extension BoardTreeNode {
    /// Parent first, top-level board last.
    var ancestors: [Self] {
        var result: [Self] = []
        var current = treeParent
        while let node = current {
            result.append(node)
            current = node.treeParent
        }
        return result
    }

    var root: Self { ancestors.last ?? self }

    var category: BoardCategory? { root.rootCategory }

    /// Top-level board first, this board last.
    var path: [Self] { ancestors.reversed() + [self] }

    var depth: Int { ancestors.count }

    func isDescendant(of other: Self) -> Bool {
        ancestors.contains { $0 === other }
    }

    /// Depth-first, pre-order, excluding self.
    var descendants: [Self] {
        var result: [Self] = []
        var stack = Array(treeChildren.reversed())
        while let node = stack.popLast() {
            result.append(node)
            stack.append(contentsOf: node.treeChildren.reversed())
        }
        return result
    }
}

public enum MoveError: Error, Equatable {
    /// A board can't go inside itself or one of its own descendants.
    case wouldCreateCycle
}

public enum TreeRules {
    /// Checks that `node` may move under `newParent` (`nil` = top level of a category).
    public static func validateMove<Node: BoardTreeNode>(_ node: Node, under newParent: Node?) throws {
        guard let newParent else { return }
        if newParent === node || newParent.isDescendant(of: node) {
            throw MoveError.wouldCreateCycle
        }
    }
}

/// A node kept by a tree filter, with its kept children. Filtering never flattens the tree,
/// so an item's place (category › board › sub-board) stays visible.
public struct TreeEntry<Node: AnyObject> {
    public let node: Node
    public let children: [TreeEntry<Node>]
}

public enum TreeFilter {
    /// Keeps nodes where `keep` is true, plus every ancestor needed to reach them.
    public static func prune<Node: BoardTreeNode>(_ roots: [Node], keep: (Node) -> Bool) -> [TreeEntry<Node>] {
        roots.compactMap { entry(for: $0, keep: keep) }
    }

    private static func entry<Node: BoardTreeNode>(for node: Node, keep: (Node) -> Bool) -> TreeEntry<Node>? {
        let children = node.treeChildren.compactMap { entry(for: $0, keep: keep) }
        guard keep(node) || !children.isEmpty else { return nil }
        return TreeEntry(node: node, children: children)
    }
}
