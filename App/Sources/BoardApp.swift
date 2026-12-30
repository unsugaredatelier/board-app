import SwiftUI
import SwiftData
import BoardData

@main
struct BoardApp: App {
    let container: ModelContainer
    /// Set when the iCloud store couldn't open. The app then shows what happened instead of crashing.
    let storeError: String?
    @State private var sync = SyncMonitor()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        if Self.preparesSchema {
            do { try Persistence.initializeCloudKitSchema(); print("CloudKit schema initialized") }
            catch { print("CloudKit schema init failed: \(error)") }
        }
        #endif
        do {
            container = try Self.makeContainer()
            storeError = nil
        } catch {
            // An in-memory store keeps the app alive; nothing is written over the real store.
            container = try! Persistence.makeInMemoryContainer()
            storeError = String(describing: error)
        }
        // Alarms only for the real iCloud store: demo, test and fallback stores never ring.
        if storeError == nil, Self.usesSyncedStore {
            ReminderScheduler.shared.start(container: container)
        }
        #if os(macOS)
        if storeError == nil, Self.usesSyncedStore || ClaudeConnector.isTest {
            ClaudeConnector.shared.start(container: container)
        }
        #endif
    }

    /// The build from cloudkit-schema.yml (SCHEMA_INIT), or a debug build started with `-initCloudKitSchema YES`.
    /// It shares the real app's data folder, so it must never open the real store: a double-click once
    /// migrated the store on a Mac to a version the installed app couldn't read.
    private static var preparesSchema: Bool {
        #if SCHEMA_INIT
        return true
        #elseif DEBUG
        return UserDefaults.standard.bool(forKey: "initCloudKitSchema")
        #else
        return false
        #endif
    }

    private static var usesSyncedStore: Bool {
        let env = ProcessInfo.processInfo.environment
        return !preparesSchema && env["XCTestConfigurationFilePath"] == nil && env["XCODE_RUNNING_FOR_PREVIEWS"] != "1"
            && !UserDefaults.standard.bool(forKey: "uitestFreshStore") && !DemoData.isEnabled
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let storeError {
                    StoreErrorView(message: storeError)
                } else {
                    RootView().safeAreaInset(edge: .top, spacing: 0) { SaveNotice() }
                }
            }
            .environment(sync)
            .deviceMetrics()
            #if os(macOS)
            .frame(minWidth: 900, minHeight: 600)
            #endif
            .task { repairTree() }
            .task { PromptSync.shared.start(container) }
            #if DEBUG
            .task { if DemoData.ringsDigest { await ReminderScheduler.shared.requestAuthorizationIfNeeded() } }
            #endif
            .onChange(of: sync.importCount) { repairTree() }
        }
        .modelContainer(container)
        .commands {
            #if os(macOS)
            SidebarCommands()
            #endif
            BoardCommands()
            #if os(macOS)
            ConnectorCommands()
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app: write everything now; iOS may end the process without warning.
            if phase != .active { SaveStatus.shared.flush(BoardStore(context: container.mainContext)) }
            if phase == .active { PromptSync.shared.start(container) }
            if phase == .background { PromptSync.shared.finishInBackground(sync) }
            if phase == .background { AffiliationScope.shared.appLeft() }
            if phase == .active { AffiliationScope.shared.appReturned() }
            if phase == .active { ReminderScheduler.shared.appBecameActive() }
            #if DEBUG
            if phase == .background, DemoData.ringsDigest {
                Task { await ReminderScheduler.shared.previewDigest(container: container) }
            }
            #endif
            #if os(iOS)
            if phase == .background { ReminderScheduler.shared.scheduleBackgroundRefresh() }
            #endif
        }
        #if os(iOS)
        .backgroundTask(.appRefresh(ReminderScheduler.refreshTaskID)) {
            await ReminderScheduler.shared.backgroundRefresh()
        }
        #endif
        #if os(macOS)
        .defaultSize(width: 1200, height: 800)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified(showsTitle: true))
        #endif

        #if os(macOS)
        Window("클로드 연결", id: ConnectorView.windowID) {
            ConnectorView().deviceMetrics()
        }
        .windowResizability(.contentSize)
        .commandsRemoved()
        #endif
    }

    /// Sync can merge edits from two devices into shapes one device would never allow.
    @MainActor private func repairTree() {
        guard storeError == nil else { return }
        do { try BoardStore(context: container.mainContext).repairTree() }
        catch { SaveStatus.shared.report(error) }
    }

    private static func makeContainer() throws -> ModelContainer {
        // Unit tests and SwiftUI previews never touch iCloud.
        let env = ProcessInfo.processInfo.environment
        if preparesSchema || env["XCTestConfigurationFilePath"] != nil || env["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            return try Persistence.makeInMemoryContainer()
        }
        // UI tests start every run on an empty store that never touches iCloud.
        if UserDefaults.standard.bool(forKey: "uitestFreshStore") {
            let container = try Persistence.makeInMemoryContainer()
            DemoData.seedAffiliations(container.mainContext)
            return container
        }
        if DemoData.isEnabled {
            let container = try Persistence.makeInMemoryContainer()
            DemoData.seed(container.mainContext)
            return container
        }
        return try Persistence.makeSyncedContainer()
    }
}

/// Shown when the store can't open (for example after a broken update). Nothing is deleted.
private struct StoreErrorView: View {
    let message: String
    @State private var showDetails = false
    @Environment(\.metrics) private var metrics

    /// Text-only, like every empty state: title, message, one text action. Sync failure = accent.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.spacing.s) {
                Text("보드를 열 수 없어요")
                    .typed(.title)
                    .foregroundStyle(Palette.accent)
                Text("저장된 자료는 그대로 있어요. 앱을 완전히 종료한 뒤 다시 열어 보세요. 계속 이 화면이 보이면 최신 빌드로 업데이트해 주세요.")
                    .typed(.meta)
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Button(showDetails ? "자세한 내용 숨기기" : "자세한 내용") { showDetails.toggle() }
                    .buttonStyle(.text(Palette.ink))
                    .padding(.top, metrics.spacing.xs)
                if showDetails {
                    Text(message)
                        .typed(.index)
                        .foregroundStyle(Palette.ink3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 480, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, metrics.margin)
            .padding(.top, metrics.spacing.xxl)
        }
        .background(Palette.paper)
    }
}
