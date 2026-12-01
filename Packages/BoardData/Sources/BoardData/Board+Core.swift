import Foundation
import BoardCore

extension Board: BoardTreeNode, ScheduleAttributes {
    public var treeParent: Board? { parent }

    /// Children in display order.
    public var treeChildren: [Board] {
        (children ?? []).sorted { ($0.sortIndex, $0.createdAt) < ($1.sortIndex, $1.createdAt) }
    }

    public var rootCategory: BoardCategory? { categoryRaw.flatMap(BoardCategory.init(rawValue:)) }

    public var role: BoardRole {
        get { BoardRole(rawValue: roleRaw) ?? .board }
        set { roleRaw = newValue.rawValue }
    }

    public var recurrence: Recurrence? {
        get { recurrenceData.flatMap { try? JSONDecoder().decode(Recurrence.self, from: $0) } }
        set { recurrenceData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    /// Shows 📝 when something was written inside.
    public var hasNotes: Bool {
        TaskRules.hasNotes(itemCount: items?.count ?? 0, childCount: children?.count ?? 0, hasDrawing: drawingData != nil)
    }

    /// e.g. "Projects › 이사 준비 › 업체 비교"
    public var breadcrumb: String {
        ([category?.displayName].compactMap { $0 } + path.map(\.title)).joined(separator: " › ")
    }

    var ref: BoardRef { BoardRef(id: id, title: title, parentID: parent?.id) }
}

extension CanvasItem {
    public var kind: CanvasItemKind {
        get { CanvasItemKind(rawValue: kindRaw) ?? .sticky }
        set { kindRaw = newValue.rawValue }
    }

    var ref: ItemRef? {
        guard let boardID = board?.id else { return nil }
        return ItemRef(id: id, boardID: boardID, kind: kind, markdown: markdown,
                       fromID: fromID, toID: toID, targetBoardID: targetBoardID, targetItemID: targetItemID)
    }
}
