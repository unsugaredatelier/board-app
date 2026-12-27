import Foundation
import SwiftData
import CoreData

public enum Persistence {
    /// Must match the iCloud container in the app's entitlements.
    public static let cloudKitContainerID = "iCloud.com.unsugaredatelier.boardapp"

    public static var schema: Schema { Schema(versionedSchema: SchemaV3.self) }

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

    #if DEBUG
    /// Creates every record type and field in the CloudKit Development schema, including fields
    /// that are still nil everywhere (CloudKit only learns a field once a value is saved).
    /// Run once before "Deploy Schema Changes to Production", and again after adding fields:
    /// launch a Debug build with the argument `-initCloudKitSchema YES`.
    public static func initializeCloudKitSchema() throws {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: [Board.self, CanvasItem.self, Affiliation.self]) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SchemaInit-\(UUID().uuidString).store")
        let description = NSPersistentStoreDescription(url: url)
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: cloudKitContainerID)
        description.shouldAddStoreAsynchronously = false
        let container = NSPersistentCloudKitContainer(name: "SchemaInit", managedObjectModel: model)
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        try container.initializeCloudKitSchema()
        for store in container.persistentStoreCoordinator.persistentStores {
            try container.persistentStoreCoordinator.remove(store)
        }
        try? FileManager.default.removeItem(at: url)
    }
    #endif
}
