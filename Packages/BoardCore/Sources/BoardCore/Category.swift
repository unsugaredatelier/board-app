import Foundation

/// Where a board tree hangs. Six fixed areas, plus the inbox for whatever has no area yet.
public enum BoardCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Not an area: things nobody has sorted yet. Leaving it means moving to an area or a board.
    case inbox
    case projects
    case areas
    case resources
    case archives
    case worries
    case chores

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .inbox: "수집함"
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

    /// The six areas a person files things under, in sidebar order. The inbox is not one of them.
    public static let sections: [BoardCategory] = allCases.filter { $0 != .inbox }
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
