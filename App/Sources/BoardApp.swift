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
            DataCheckView()
                .environment(sync)
                .deviceMetrics()
        }
        .modelContainer(container)
    }

    private static func makeContainer() throws -> ModelContainer {
        // Unit tests and SwiftUI previews never touch iCloud.
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            return try Persistence.makeInMemoryContainer()
        }
        return try Persistence.makeSyncedContainer()
    }
}
