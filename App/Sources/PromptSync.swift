import SwiftUI
import SwiftData
import BoardData

/// Gets edits to the other devices quickly: saves them soon after they are made, and on iPhone and
/// iPad keeps the app running after it is left until iCloud has taken them.
@MainActor
final class PromptSync {
    static let shared = PromptSync()
    private var loop: Task<Void, Never>?
    #if os(iOS)
    private var assertion = UIBackgroundTaskIdentifier.invalid
    private var upload: Task<Void, Never>?
    #endif

    /// Watches for unsaved edits. Safe to call again while already watching.
    func start(_ container: ModelContainer) {
        #if os(iOS)
        endUpload()
        #endif
        guard loop == nil else { return }
        let store = BoardStore(context: container.mainContext)
        loop = Task {
            var pacer = SavePacer()
            while !Task.isCancelled {
                if pacer.shouldSave(pending: store.pendingEdits) {
                    pacer.saved(successfully: SaveStatus.shared.flush(store))
                }
                try? await Task.sleep(for: .milliseconds(500), tolerance: .milliseconds(200))
            }
        }
    }

    /// The app left the screen, with everything saved. iOS suspends it within seconds, which would
    /// hold the last edits back until the app is next opened, so ask for the time to upload them.
    func finishInBackground(_ sync: SyncMonitor) {
        loop?.cancel()
        loop = nil
        #if os(iOS)
        guard sync.hasUnsentChanges, assertion == .invalid else { return }
        assertion = UIApplication.shared.beginBackgroundTask(withName: "iCloud upload") { [weak self] in
            MainActor.assumeIsolated { self?.endUpload() }
        }
        guard assertion != .invalid else { return }
        upload = Task { [weak self] in
            for _ in 0..<50 where sync.hasUnsentChanges {
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return }
            }
            self?.endUpload()
        }
        #endif
    }

    #if os(iOS)
    private func endUpload() {
        upload?.cancel()
        upload = nil
        guard assertion != .invalid else { return }
        UIApplication.shared.endBackgroundTask(assertion)
        assertion = .invalid
    }
    #endif
}
