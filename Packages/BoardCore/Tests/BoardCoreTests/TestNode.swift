import Foundation
@testable import BoardCore

final class Node: BoardTreeNode, ScheduleAttributes, AllDayAttributes {
    let title: String
    weak var treeParent: Node?
    var treeChildren: [Node] = []
    var rootCategory: BoardCategory?
    var role: BoardRole
    var isCompleted = false
    var dueDate: Date?
    var hasDueTime = false
    var startDate: Date?
    var endDate: Date?
    var isAllDay = false
    var recurrence: Recurrence?

    init(_ title: String, role: BoardRole = .board, category: BoardCategory? = nil) {
        self.title = title
        self.role = role
        self.rootCategory = category
    }

    @discardableResult
    func add(_ child: Node) -> Node {
        child.treeParent = self
        treeChildren.append(child)
        return child
    }

    func detach() {
        treeParent?.treeChildren.removeAll { $0 === self }
        treeParent = nil
    }
}

extension Calendar {
    static let test: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        calendar.firstWeekday = 2 // Monday
        return calendar
    }()

    func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
}
