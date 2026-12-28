import Foundation
import SwiftData

/// Decides when unsaved edits are written. iCloud only sends what is saved, and SwiftData's own
/// autosave picks its moment freely, so waiting for it delays every other device.
///
/// Saves soon after an edit settles, and every `limit` during nonstop editing. Not on every
/// keystroke: each save asks for an upload, and iOS holds back an app that asks too often.
public struct SavePacer {
    public var quiet: TimeInterval
    public var limit: TimeInterval
    private var firstSeen: Date?
    private var lastChange = Date.distantPast
    private var lastSeen: Int?
    private var failed: Int?

    public init(quiet: TimeInterval = 1, limit: TimeInterval = 8) {
        self.quiet = quiet
        self.limit = limit
    }

    /// `pending` identifies the unsaved edits (`nil` = nothing unsaved). Returns whether to save now.
    public mutating func shouldSave(pending: Int?, now: Date = Date()) -> Bool {
        guard let pending else {
            firstSeen = nil
            lastSeen = nil
            failed = nil
            return false
        }
        // A save that failed is tried again once there is something new, not in a loop.
        if pending == failed { return false }
        if pending != lastSeen {
            lastSeen = pending
            lastChange = now
        }
        let first = firstSeen ?? now
        firstSeen = first
        return now.timeIntervalSince(lastChange) >= quiet || now.timeIntervalSince(first) >= limit
    }

    public mutating func saved(successfully: Bool) {
        failed = successfully ? nil : lastSeen
        firstSeen = nil
        lastSeen = nil
    }
}

extension BoardStore {
    /// Changes whenever the unsaved edits change; `nil` when everything is saved.
    /// Leaves out pictures and ink themselves: both come with a new `updatedAt`.
    public var pendingEdits: Int? {
        guard context.hasChanges else { return nil }
        var hasher = Hasher()
        for model in context.insertedModelsArray + context.changedModelsArray {
            hasher.combine(model.persistentModelID)
            switch model {
            case let board as Board:
                hasher.combine(board.updatedAt)
                hasher.combine(board.title)
                hasher.combine(board.canvasX)
                hasher.combine(board.canvasY)
                hasher.combine(board.canvasWidth)
                hasher.combine(board.canvasHeight)
                hasher.combine(board.sortIndex)
            case let item as CanvasItem:
                hasher.combine(item.updatedAt)
                hasher.combine(item.text)
                hasher.combine(item.markdown)
                hasher.combine(item.x)
                hasher.combine(item.y)
                hasher.combine(item.width)
                hasher.combine(item.height)
            case let affiliation as Affiliation:
                hasher.combine(affiliation.name)
                hasher.combine(affiliation.sortIndex)
            default:
                break
            }
        }
        for model in context.deletedModelsArray { hasher.combine(model.persistentModelID) }
        return hasher.finalize()
    }
}
