import Foundation
import SwiftData
import BoardCore

// V3 adds `Board.affiliationsRaw` and the `Affiliation` model (which business or part of life a
// board belongs to). Both are additions, so the move from V2 is a lightweight migration.
// CloudKit needs this schema deployed to Production before a build with it goes out.

public enum SchemaV3: VersionedSchema {
    public static let versionIdentifier = Schema.Version(3, 0, 0)
    public static var models: [any PersistentModel.Type] { [Board.self, CanvasItem.self, Affiliation.self] }

    /// An infinite canvas. Every level is the same: a top-level board, a sub-board,
    /// and a task or event opened as a board all have the same canvas, panel and children.
    @Model
    public final class Board {
        public var id: UUID = UUID()
        public var title: String = ""
        public var createdAt: Date = Date()
        public var updatedAt: Date = Date()

        /// Set on top-level boards only. Boards below inherit it through `category`,
        /// so moving a board carries its whole subtree.
        public var categoryRaw: String? = nil
        public var roleRaw: String = BoardRole.board.rawValue

        public var parent: Board? = nil
        @Relationship(deleteRule: .cascade, inverse: \Board.parent)
        public var children: [Board]? = []
        @Relationship(deleteRule: .cascade, inverse: \CanvasItem.board)
        public var items: [CanvasItem]? = []

        // Card on the parent's canvas. Not placed = waiting in the parent's "미배치" tray.
        public var isPlaced: Bool = false
        public var canvasX: Double = 0
        public var canvasY: Double = 0
        public var canvasWidth: Double = 240
        public var canvasHeight: Double = 160
        public var canvasZ: Double = 0
        /// Order in sidebars and lists.
        public var sortIndex: Double = 0

        // Task attributes (role == task)
        public var isCompleted: Bool = false
        public var completedAt: Date? = nil
        /// Start of day when `hasDueTime` is false.
        public var dueDate: Date? = nil
        public var hasDueTime: Bool = false
        /// JSON-encoded `Recurrence`. Every occurrence shares this one board.
        public var recurrenceData: Data? = nil

        // Event attributes (role == event)
        public var startDate: Date? = nil
        public var endDate: Date? = nil
        public var isAllDay: Bool = false
        /// Calendar item id of an event imported from an outside calendar, so it's imported once.
        public var externalEventID: String? = nil

        // Alarms (task or event), added in V2
        /// JSON-encoded `[Reminder]`. Synced, so each device schedules the same local notifications.
        public var remindersData: Data? = nil

        // Added in V3
        /// Ids of `Affiliation`s, comma separated. `nil` = the same as the board above.
        public var affiliationsRaw: String? = nil

        // This board's own canvas
        /// PencilKit drawing of the whole canvas.
        @Attribute(.externalStorage) public var drawingData: Data? = nil
        /// Text recognized from the handwriting, for search.
        public var drawingText: String = ""

        public init(title: String, role: BoardRole = .board, category: BoardCategory? = nil) {
            self.id = UUID()
            self.title = title
            self.roleRaw = role.rawValue
            self.categoryRaw = category?.rawValue
            self.createdAt = Date()
            self.updatedAt = Date()
        }
    }

    /// Anything on a canvas other than a child board. Each item belongs to exactly one board;
    /// to show it elsewhere, place a shortcut item there.
    @Model
    public final class CanvasItem {
        public var id: UUID = UUID()
        public var kindRaw: String = CanvasItemKind.sticky.rawValue
        public var board: Board? = nil
        public var createdAt: Date = Date()
        public var updatedAt: Date = Date()

        public var isPlaced: Bool = true
        public var x: Double = 0
        public var y: Double = 0
        public var width: Double = 200
        public var height: Double = 200
        public var z: Double = 0

        /// Sticky, text, link title.
        public var text: String = ""
        /// Document card body.
        public var markdown: String = ""
        public var colorHex: String? = nil
        public var urlString: String? = nil
        public var fileName: String? = nil
        /// Uniform type identifier of `assetData`.
        public var contentType: String? = nil
        @Attribute(.externalStorage) public var assetData: Data? = nil
        /// Size of `assetData`, so a file card can show it without loading the file.
        public var byteCount: Int = 0

        /// Shortcut target: a board, or a card on another board.
        public var targetBoardID: UUID? = nil
        public var targetItemID: UUID? = nil
        /// Arrow ends: ids of boards (cards of child boards) or of canvas items on the same board.
        public var fromID: UUID? = nil
        public var toID: UUID? = nil

        public init(kind: CanvasItemKind) {
            self.id = UUID()
            self.kindRaw = kind.rawValue
            self.createdAt = Date()
            self.updatedAt = Date()
        }
    }

    /// Something a board can belong to: a business, or private life. Named in the app.
    @Model
    public final class Affiliation {
        public var id: UUID = UUID()
        public var name: String = ""
        public var createdAt: Date = Date()
        /// Order in the switch and the pickers.
        public var sortIndex: Double = 0

        public init(name: String, id: UUID = UUID()) {
            self.id = id
            self.name = name
            self.createdAt = Date()
        }
    }
}

public typealias Board = SchemaV3.Board
public typealias CanvasItem = SchemaV3.CanvasItem
public typealias Affiliation = SchemaV3.Affiliation

public enum BoardMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self, SchemaV3.self] }
    public static var stages: [MigrationStage] {
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self),
         .lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self)]
    }
}
