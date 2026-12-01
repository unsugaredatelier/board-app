import Foundation
import SwiftData
import CoreData
import Observation
import BoardCore
import BoardData

/// Every link between boards, built once and rebuilt shortly after the data changes
/// (a local save or changes arriving from iCloud), instead of scanning every board and card
/// on each render of the panel or the graph.
@MainActor
@Observable
final class LinkCache {
    static let shared = LinkCache()

    /// Goes up when the links were rebuilt; reading it makes a view follow changes.
    private(set) var version = 0
    @ObservationIgnored private var cached: [BoardLink]?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [ModelContext.didSave, .NSPersistentStoreRemoteChange]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.invalidate() }
            })
        }
    }

    func links(in context: ModelContext) -> [BoardLink] {
        _ = version
        if let cached { return cached }
        let fresh = (try? BoardStore(context: context).links()) ?? []
        cached = fresh
        return fresh
    }

    func backlinks(to board: Board, in context: ModelContext) -> [Board] {
        let store = BoardStore(context: context)
        return LinkIndex.backlinks(to: board.id, in: links(in: context)).compactMap { try? store.board(id: $0) }
    }

    /// Drops the cache after a short pause, so a burst of saves (dragging a card) rebuilds once.
    func invalidate() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.cached = nil
            self.version += 1
        }
    }
}
