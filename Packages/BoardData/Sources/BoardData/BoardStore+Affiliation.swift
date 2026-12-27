import Foundation
import SwiftData
import BoardCore

extension BoardStore {
    /// Every affiliation, in display order.
    public func affiliations() throws -> [Affiliation] {
        try context.fetch(FetchDescriptor<Affiliation>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)]))
    }

    @discardableResult
    public func addAffiliation(name: String, id: UUID = UUID()) throws -> Affiliation {
        let affiliation = Affiliation(name: name, id: id)
        affiliation.sortIndex = (try affiliations().map(\.sortIndex).max() ?? -1) + 1
        context.insert(affiliation)
        return affiliation
    }

    /// Removes an affiliation. Boards that had only this one are left undecided.
    public func delete(_ affiliation: Affiliation) throws {
        let id = affiliation.id
        for board in try allBoards() {
            guard let own = board.ownAffiliations, own.contains(id) else { continue }
            board.ownAffiliations = own.subtracting([id])
        }
        context.delete(affiliation)
    }

    /// Says what a board belongs to. `nil`, or the same as the board above, makes it follow that board.
    public func setAffiliations(_ ids: Set<UUID>?, for board: Board) {
        let next = ids == board.parent?.affiliations ? nil : ids
        guard board.ownAffiliations != next else { return }
        board.ownAffiliations = next
        board.updatedAt = Date()
    }

    /// Two devices can each add the same name before they sync. The oldest stays and takes over
    /// the boards of the others. Returns how many were removed.
    func mergeAffiliations() throws -> Int {
        let all = try affiliations().sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        var kept: [Affiliation] = []
        var replaced: [UUID: UUID] = [:]
        var removed = 0
        for affiliation in all {
            let name = affiliation.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let twin = kept.first {
                $0.id == affiliation.id
                    || !name.isEmpty && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name
            }
            guard let twin else { kept.append(affiliation); continue }
            if twin.id != affiliation.id { replaced[affiliation.id] = twin.id }
            context.delete(affiliation)
            removed += 1
        }
        guard !replaced.isEmpty else { return removed }
        for board in try allBoards() {
            guard let own = board.ownAffiliations, !own.isDisjoint(with: replaced.keys) else { continue }
            board.ownAffiliations = Set(own.map { replaced[$0] ?? $0 })
        }
        return removed
    }
}
