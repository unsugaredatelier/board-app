import Foundation

/// The six fixed top-level categories. Every board tree hangs off exactly one of them.
public enum BoardCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case projects
    case areas
    case resources
    case archives
    case worries
    case chores

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .projects: "Projects"
        case .areas: "Areas"
        case .resources: "Resources"
        case .archives: "Archives"
        case .worries: "Worries"
        case .chores: "잡무"
        }
    }

    /// Archived trees are hidden from the task list, calendar and graph unless a filter turns them on.
    public var isHiddenByDefault: Bool { self == .archives }

    /// Where tasks and events created directly in the task list or calendar are stored.
    /// Rule: every record lives inside some board.
    public static let inbox: BoardCategory = .chores
}

/// What a board carries besides its canvas.
///
/// This is not a board "type": every board has the same canvas, panel and children.
/// A task board just also has a checkbox and due date; an event board also has a time range.
public enum BoardRole: String, CaseIterable, Codable, Sendable {
    case board
    case task
    case event

    public var isSchedule: Bool { self != .board }
}

/// Things that can sit on a board's canvas other than child boards.
/// Child boards (including task and event boards) appear on the canvas as cards themselves.
public enum CanvasItemKind: String, CaseIterable, Codable, Sendable {
    case sticky
    case text
    case image
    case file
    case link
    /// Markdown document card. Checkboxes inside are plain checklists, never tasks.
    case document
    /// Points at a board or a card that lives on another board.
    case shortcut
    case arrow
}
