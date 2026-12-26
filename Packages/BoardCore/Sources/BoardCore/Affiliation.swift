import Foundation

/// A board that belongs to one or more affiliations (a business, private life).
/// Only boards that differ from the board above them carry their own.
public protocol AffiliatedNode: BoardTreeNode {
    /// `nil` = the same as the board above.
    var ownAffiliations: Set<UUID>? { get }
}

public extension AffiliatedNode {
    /// Its own affiliations, or those of the nearest board above that has some. Empty = not decided.
    var affiliations: Set<UUID> {
        if let ownAffiliations { return ownAffiliations }
        return ancestors.lazy.compactMap(\.ownAffiliations).first ?? []
    }
}

/// How a board stores its affiliations.
public enum AffiliationIDs {
    /// Private life. The same id on every device, so two devices that add it end up with one.
    public static let personal = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    public static func encode(_ ids: Set<UUID>?) -> String? {
        guard let ids, !ids.isEmpty else { return nil }
        return ids.map(\.uuidString).sorted().joined(separator: ",")
    }

    public static func decode(_ raw: String?) -> Set<UUID>? {
        let ids = Set((raw ?? "").split(separator: ",").compactMap { UUID(uuidString: String($0)) })
        return ids.isEmpty ? nil : ids
    }
}

public enum AffiliationMark {
    /// The shortest beginning of each name that no other name shares, e.g. "가", "W".
    public static func short(_ names: [String]) -> [String] {
        names.enumerated().map { index, name in
            let others = names.enumerated().filter { $0.offset != index }.map { $0.element.lowercased() }
            for length in 1..<max(2, name.count) {
                let start = String(name.prefix(length))
                if !others.contains(where: { $0.hasPrefix(start.lowercased()) }) { return start }
            }
            return name
        }
    }
}
