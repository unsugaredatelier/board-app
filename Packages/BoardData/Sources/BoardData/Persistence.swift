import Foundation
import SwiftData

public enum Persistence {
    /// Must match the iCloud container in the app's entitlements.
    public static let cloudKitContainerID = "iCloud.com.unsugaredatelier.boardapp"

    public static var schema: Schema { Schema(versionedSchema: SchemaV1.self) }

    /// The app's store, synced through the user's own iCloud (CloudKit private database).
    public static func makeSyncedContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "Boards",
            schema: schema,
            cloudKitDatabase: .private(cloudKitContainerID)
        )
        return try ModelContainer(for: schema, migrationPlan: BoardMigrationPlan.self, configurations: configuration)
    }

    /// Local only, for previews and tests.
    public static func makeInMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "Preview",
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, migrationPlan: BoardMigrationPlan.self, configurations: configuration)
    }
}
