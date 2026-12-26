import Foundation
import BoardCore

extension Board: AffiliatedNode, ScheduleAttributes, ReminderAttributes {
    public var treeParent: Board? { parent }

    /// Children in display order.
    public var treeChildren: [Board] {
        (children ?? []).sorted { ($0.sortIndex, $0.createdAt) < ($1.sortIndex, $1.createdAt) }
    }

    public var rootCategory: BoardCategory? { categoryRaw.flatMap(BoardCategory.init(rawValue:)) }

    /// Set on this board itself; `nil` = the same as the board above.
    public var ownAffiliations: Set<UUID>? {
        get { AffiliationIDs.decode(affiliationsRaw) }
        set { affiliationsRaw = AffiliationIDs.encode(newValue) }
    }

    public var role: BoardRole {
        get { BoardRole(rawValue: roleRaw) ?? .board }
        set { roleRaw = newValue.rawValue }
    }

    public var recurrence: Recurrence? {
        get { recurrenceData.flatMap { try? JSONDecoder().decode(Recurrence.self, from: $0) } }
        set { recurrenceData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    /// Alarms, in display order. Setting an empty list clears the stored field.
    public var reminders: [Reminder] {
        get {
            (remindersData.flatMap { try? JSONDecoder().decode([Reminder].self, from: $0) } ?? [])
                .sorted { $0.sortKey > $1.sortKey }
        }
        set {
            let unique = Array(Set(newValue))
            remindersData = unique.isEmpty ? nil : try? JSONEncoder().encode(unique.sorted { $0.sortKey > $1.sortKey })
        }
    }

    /// Whether an alarm will ring for it: it has alarms and a date (its own or the alarm's),
    /// and isn't a completed task.
    public var hasActiveReminders: Bool {
        guard remindersData != nil else { return false }
        let reminders = reminders
        guard !reminders.isEmpty else { return false }
        let hasOwnTime = reminders.contains(where: \.isAbsolute)
        switch role {
        case .board: return false
        case .task: return !isCompleted && (dueDate != nil || hasOwnTime)
        case .event: return startDate != nil || hasOwnTime
        }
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

    /// How far a picture is turned: degrees clockwise, in (-180, 180]. Always 0 for other cards.
    ///
    /// Kept in `urlString`, which pictures don't otherwise use, as "image:?rotation=90". A new
    /// field would stop every card from syncing until its CloudKit schema is deployed to Production.
    public var rotation: Double {
        get {
            guard kind == .image, let urlString,
                  let value = URLComponents(string: urlString)?.queryItems?.first(where: { $0.name == "rotation" })?.value
            else { return 0 }
            return ImageGeometry.normalized(Double(value) ?? 0)
        }
        set {
            guard kind == .image else { return }
            let degrees = ImageGeometry.normalized(newValue)
            urlString = degrees == 0 ? nil : "image:?rotation=\(degrees)"
        }
    }

    var ref: ItemRef? {
        guard let boardID = board?.id else { return nil }
        return ItemRef(id: id, boardID: boardID, kind: kind, markdown: markdown,
                       fromID: fromID, toID: toID, targetBoardID: targetBoardID, targetItemID: targetItemID)
    }
}

extension Board {
    /// Waiting in the inbox: no area and no parent board yet. A finished task needs no sorting.
    public var isUnsorted: Bool {
        parent == nil && rootCategory == .inbox && !(role == .task && isCompleted)
    }
}
