import SwiftUI
import SwiftData
import BoardData

@main
struct BoardApp: App {
    let container: ModelContainer
    @State private var sync = SyncMonitor()

    init() {
        do {
            container = try Self.makeContainer()
        } catch {
            fatalError("저장소를 열 수 없어요: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(sync)
                .deviceMetrics()
        }
        .modelContainer(container)
        .commands { BoardCommands() }
        #if os(macOS)
        .defaultSize(width: 1200, height: 800)
        #endif
    }

    private static func makeContainer() throws -> ModelContainer {
        // Unit tests and SwiftUI previews never touch iCloud.
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            return try Persistence.makeInMemoryContainer()
        }
        if DemoData.isEnabled {
            let container = try Persistence.makeInMemoryContainer()
            DemoData.seed(container.mainContext)
            return container
        }
        return try Persistence.makeSyncedContainer()
    }
}
