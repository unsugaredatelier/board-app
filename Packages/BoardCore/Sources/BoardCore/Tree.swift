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
    /// Parent first, top-level board last. Stops at a repeat, so a parent cycle that sync
    /// produced (two devices moving boards under each other offline) can't hang the app.
    var ancestors: [Self] {
        var result: [Self] = []
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(self)]
        var current = treeParent
        while let node = current, seen.insert(ObjectIdentifier(node)).inserted {
            result.append(node)
            current = node.treeParent
        }
        return result
    }

    /// True when following parents from here comes back to a board already passed.
    var isInParentCycle: Bool {
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(self)]
        var current = treeParent
        while let node = current {
            if !seen.insert(ObjectIdentifier(node)).inserted { return true }
            current = node.treeParent
        }
        return false
    }

    var root: Self { ancestors.last ?? self }

    var category: BoardCategory? { root.rootCategory }

    /// Top-level board first, this board last.
    var path: [Self] { ancestors.reversed() + [self] }

    var depth: Int { ancestors.count }

    func isDescendant(of other: Self) -> Bool {
        ancestors.contains { $0 === other }
    }

    /// Depth-first, pre-order, excluding self. Each board is visited once even if sync left a cycle.
    var descendants: [Self] {
        var result: [Self] = []
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(self)]
        var stack = Array(treeChildren.reversed())
        while let node = stack.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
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

    private static func entry<Node: BoardTreeNode>(for node: Node, keep: (Node) -> Bool, depth: Int = 0) -> TreeEntry<Node>? {
        guard depth < 256 else { return nil }
        let children = node.treeChildren.compactMap { entry(for: $0, keep: keep, depth: depth + 1) }
        guard keep(node) || !children.isEmpty else { return nil }
        return TreeEntry(node: node, children: children)
    }
}
