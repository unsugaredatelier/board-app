import Foundation
import SwiftData
import CoreData
import Observation
import BoardData
#if os(iOS)
import UIKit
#endif

/// "어디서나 클로드": keeps a text copy of the boards on the person's own server (`server/`), where
/// Claude on the phone and the web can read it. iCloud stays the original, and nothing here changes a board.
@MainActor
@Observable
final class AnywhereSync {
    static let shared = AnywhereSync()

    /// What the server last said. `nil` until it has been asked.
    private(set) var state: CopyServerState?
    private(set) var problem: String?
    private(set) var isUploading = false
    /// A change the person made on the page is on its way.
    private(set) var isWorking = false
    private(set) var pairing: CopyPairingCode?

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var changedMeanwhile = false
    #if os(iOS)
    @ObservationIgnored private var assertion = UIBackgroundTaskIdentifier.invalid
    #endif

    /// Set for TestFlight builds only. Without it nothing of this shows.
    private let server: URL? = (Bundle.main.object(forInfoDictionaryKey: "BoardServerURL") as? String)
        .flatMap { $0.isEmpty ? nil : URL(string: $0) }

    /// UI tests: the page works without a server.
    #if DEBUG
    private let isScripted = UserDefaults.standard.bool(forKey: "anywhere.scripted")
    #else
    private let isScripted = false
    #endif

    var isAvailable: Bool { server != nil || isScripted }
    var isOn: Bool { state?.on == true }

    private static let ledgerURL = URL.applicationSupportDirectory.appending(path: "Anywhere/sent.json")

    // MARK: Uploading

    /// Call once at launch, with the synced store only.
    func start(container: ModelContainer) {
        guard server != nil, self.container == nil else { return }
        self.container = container
        observers.append(NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.boardsChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import, event.endDate != nil, event.succeeded else { return }
            MainActor.assumeIsolated { self?.boardsChanged() }
        })
    }

    /// Another device may have turned it on or off.
    func appBecameActive() {
        guard container != nil else { return }
        schedule(after: .seconds(3))
    }

    /// iOS stops the app soon after it is left: send what is waiting now.
    func appLeft() {
        guard pending != nil || isUploading else { return }
        #if os(iOS)
        guard assertion == .invalid else { return }
        assertion = UIApplication.shared.beginBackgroundTask(withName: "Board copy") { [weak self] in
            MainActor.assumeIsolated { self?.endAssertion() }
        }
        #endif
        Task {
            await upload()
            #if os(iOS)
            endAssertion()
            #endif
        }
    }

    #if os(iOS)
    private func endAssertion() {
        guard assertion != .invalid else { return }
        UIApplication.shared.endBackgroundTask(assertion)
        assertion = .invalid
    }
    #endif

    /// While it is off, edits don't need to ask the server about it.
    private func boardsChanged() {
        guard state?.on != false else { return }
        schedule(after: .seconds(10))
    }

    private func schedule(after delay: Duration) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            // From here on a new edit must not cancel the requests.
            self?.pending = nil
            Task { await self?.upload() }
        }
    }

    /// Sends what changed. One run at a time; what changes during a run gets a run of its own.
    func upload() async {
        guard let container, let client = client() else { return }
        pending?.cancel()
        pending = nil
        guard !isUploading else { changedMeanwhile = true; return }
        isUploading = true
        defer { isUploading = false }
        repeat {
            changedMeanwhile = false
            do {
                let sync = CopySync(store: BoardStore(context: container.mainContext), client: client, ledgerURL: Self.ledgerURL)
                state = try await sync.run()
                if isOn { state = try await client.state() }
                problem = nil
            } catch {
                report(error)
                return
            }
        } while changedMeanwhile
    }

    // MARK: The page

    /// What the page shows when it opens.
    func refresh() async {
        if isScripted { state = state ?? CopyServerState(on: false); return }
        guard let client = client() else {
            if problem == nil { state = CopyServerState(on: false) }
            return
        }
        do {
            state = try await client.state()
            problem = nil
        } catch { report(error) }
    }

    func turnOn() async {
        await change(scripted: CopyServerState(on: true, epoch: "1", rev: 0, excluded: [], connections: 0,
                                               asOf: Date().timeIntervalSince1970 * 1000, mcpURL: "https://board.example.com/mcp")) { server in
            // Kept as the person's key only once the server took it: one from another device may
            // still be on its way, and a new one must not replace it.
            let known = try AnywhereKey.read(.shared)
            let key = try known ?? AnywhereKey.read(.candidate) ?? CopyClient.newKey()
            if known == nil { try AnywhereKey.write(key, .candidate) }
            let state = try await CopyClient(base: server, key: key).turnOn()
            if known == nil {
                try AnywhereKey.write(key, .shared)
                try? AnywhereKey.remove(.candidate)
            }
            return state
        }
        if isOn { Task { await upload() } }
    }

    /// Also removes the copy from the server.
    func turnOff() async {
        pairing = nil
        await change(scripted: CopyServerState(on: false)) { try await Self.known($0).turnOff() }
    }

    func exclude(_ ids: Set<UUID>) async {
        var scripted = state
        scripted?.excluded = ids.map(\.uuidString)
        await change(scripted: scripted) { try await Self.known($0).exclude(ids) }
        if isOn { Task { await upload() } }
    }

    func disconnect() async {
        pairing = nil
        var scripted = state
        scripted?.connections = 0
        await change(scripted: scripted) { try await Self.known($0).disconnect() }
    }

    func makeCode() async {
        if isScripted {
            pairing = CopyPairingCode(code: "12345678", expires: Date().addingTimeInterval(600).timeIntervalSince1970 * 1000)
            return
        }
        guard let client = client() else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            pairing = try await client.pair()
            problem = nil
        } catch { report(error) }
    }

    func forgetCode() { pairing = nil }

    private func change(scripted: CopyServerState?, _ action: (URL) async throws -> CopyServerState) async {
        if isScripted { state = scripted; return }
        guard let server else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            state = try await action(server)
            problem = nil
        } catch { report(error) }
    }

    private static func known(_ server: URL) throws -> CopyClient {
        guard let key = try AnywhereKey.read(.shared) else { throw CopyError.notOwner }
        return CopyClient(base: server, key: key)
    }

    /// `nil` when it was never turned on, as far as this device knows.
    private func client() -> CopyClient? {
        guard let server else { return nil }
        do {
            return try AnywhereKey.read(.shared).map { CopyClient(base: server, key: $0) }
        } catch {
            report(error)
            return nil
        }
    }

    private func report(_ error: Error) {
        switch error {
        case is CancellationError: return
        case CopyError.off:
            state = CopyServerState(on: false)
            problem = nil
        case CopyError.offline:
            problem = "서버에 연결하지 못했어요. 인터넷에 연결되면 다시 해 볼게요."
        case CopyError.notOwner:
            problem = "다른 기기에서 이미 켜 두었어요. 두 기기 모두 설정에서 iCloud 키체인을 켜 두면 잠시 뒤 여기서도 쓸 수 있어요."
        case CopyError.changed:
            problem = "다른 기기에서 설정을 바꾸고 있어요. 잠시 뒤 다시 해 볼게요."
        case CopyError.server(let status):
            problem = "서버에 문제가 있어요. 잠시 뒤 다시 해 볼게요. (\(status))"
        case let failure as AnywhereKey.Failure:
            problem = "키체인을 쓰지 못했어요. (\(failure.status))"
        default:
            problem = "올리지 못했어요. (\(error.localizedDescription))"
        }
    }
}
