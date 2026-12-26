import Foundation
import SwiftData
import BoardCore

/// Which occurrences of a repeating event a change is for.
public enum RepeatScope: String, CaseIterable, Sendable {
    case this, following, all
}

/// What a calendar change did, so it can be taken back.
public struct CalendarReceipt {
    fileprivate struct State: Equatable {
        let id: UUID
        let start: Date?, end: Date?, allDay: Bool
        let due: Date?, timed: Bool
        let recurrence: Data?, reminders: Data?

        init(_ board: Board) {
            id = board.id
            start = board.startDate; end = board.endDate; allDay = board.isAllDay
            due = board.dueDate; timed = board.hasDueTime
            recurrence = board.recurrenceData; reminders = board.remindersData
        }
    }

    fileprivate let before: State
    fileprivate let after: State
    /// The board split off the series, if the change made one.
    fileprivate let created: State?
    /// The board that now holds the changed occurrence.
    public let result: UUID
}

extension BoardStore {
    // MARK: Moving in time

    /// Moves one occurrence of an event to `span`, or the series with it.
    ///
    /// - this: the occurrence leaves the series and becomes an event board of its own.
    /// - following: the series ends before it, and a new one goes on from the new time.
    /// - all: every occurrence moves by the same distance.
    @discardableResult
    public func reschedule(_ event: Board, slot: Date, to span: DateInterval, allDay: Bool,
                           scope: RepeatScope = .all, calendar: Calendar = .current) throws -> CalendarReceipt {
        let before = CalendarReceipt.State(event)
        guard let rule = event.recurrence, let first = event.startDate else {
            place(event, at: span, allDay: allDay)
            return CalendarReceipt(before: before, after: .init(event), created: nil, result: event.id)
        }
        switch scope {
        case .this:
            exclude(slot, from: event, rule: rule)
            let single = try copy(of: event)
            place(single, at: span, allDay: allDay)
            return CalendarReceipt(before: before, after: .init(event), created: .init(single), result: single.id)
        case .following where slot > first:
            let rest = try copy(of: event)
            end(event, rule: rule, before: slot)
            var next = rule
            next.excluded = rule.excluded?.filter { $0 > slot }
            let start = seriesStart(moving: slot, by: slot, to: span.start, rule: rule, calendar: calendar)
            rest.recurrence = next.moved(from: slot, to: start, calendar: calendar)
            place(rest, at: DateInterval(start: start, duration: span.duration), allDay: allDay)
            return CalendarReceipt(before: before, after: .init(event), created: .init(rest), result: rest.id)
        case .following, .all:
            let start = seriesStart(moving: first, by: slot, to: span.start, rule: rule, calendar: calendar)
            event.recurrence = rule.moved(from: first, to: start, calendar: calendar)
            place(event, at: DateInterval(start: start, duration: span.duration), allDay: allDay)
            return CalendarReceipt(before: before, after: .init(event), created: nil, result: event.id)
        }
    }

    /// Gives a task a new date, with a time of day or for the whole day.
    @discardableResult
    public func reschedule(_ task: Board, due: Date, timed: Bool, calendar: Calendar = .current) -> CalendarReceipt {
        let before = CalendarReceipt.State(task)
        if task.hasDueTime != timed { task.reminders = task.reminders.map { $0.converted(toAllDay: !timed) } }
        task.dueDate = timed ? due : calendar.startOfDay(for: due)
        task.hasDueTime = timed
        task.updatedAt = Date()
        return CalendarReceipt(before: before, after: .init(task), created: nil, result: task.id)
    }

    // MARK: Taking occurrences out

    /// Makes one occurrence an event of its own, at the same time, so it can be edited alone.
    @discardableResult
    public func detach(_ span: OccurrenceSpan, from event: Board) throws -> CalendarReceipt {
        try reschedule(event, slot: span.slot, to: DateInterval(start: span.start, end: span.end), allDay: event.isAllDay, scope: .this)
    }

    /// Takes one occurrence, or it and every later one, out of a series. The board stays: the
    /// whole series is removed with `delete`. Returns `nil` when nothing earlier would be left,
    /// which is deleting the whole series.
    @discardableResult
    public func remove(slot: Date, from event: Board, following: Bool, calendar: Calendar = .current) -> CalendarReceipt? {
        guard let rule = event.recurrence, let first = event.startDate, !(following && slot <= first) else { return nil }
        let before = CalendarReceipt.State(event)
        if following {
            end(event, rule: rule, before: slot)
        } else {
            exclude(slot, from: event, rule: rule)
        }
        return CalendarReceipt(before: before, after: .init(event), created: nil, result: event.id)
    }

    /// Takes a change back. Refuses when the item changed since, here or on another device.
    public func undo(_ receipt: CalendarReceipt) throws -> Bool {
        guard let target = try board(id: receipt.before.id), CalendarReceipt.State(target) == receipt.after else { return false }
        var made: Board?
        if let created = receipt.created {
            // Something written in the split-off board must not vanish with it.
            guard let board = try board(id: created.id), CalendarReceipt.State(board) == created, !board.hasNotes else { return false }
            made = board
        }
        let old = receipt.before
        target.startDate = old.start; target.endDate = old.end; target.isAllDay = old.allDay
        target.dueDate = old.due; target.hasDueTime = old.timed
        target.recurrenceData = old.recurrence; target.remindersData = old.reminders
        target.updatedAt = Date()
        if let made { delete(made) }
        return true
    }

    // MARK: Parts

    private func place(_ event: Board, at span: DateInterval, allDay: Bool) {
        if event.isAllDay != allDay { event.reminders = event.reminders.map { $0.converted(toAllDay: allDay) } }
        event.startDate = span.start
        event.endDate = span.end
        event.isAllDay = allDay
        event.updatedAt = Date()
    }

    private func exclude(_ slot: Date, from event: Board, rule: Recurrence) {
        var rule = rule
        rule.excluded = (rule.excluded ?? []) + [slot]
        event.recurrence = rule
        event.updatedAt = Date()
    }

    private func end(_ event: Board, rule: Recurrence, before slot: Date) {
        var rule = rule
        rule.endDate = slot.addingTimeInterval(-1)
        event.recurrence = rule
        event.updatedAt = Date()
    }

    /// Where the series starts when its occurrence at `slot` goes to `target`. A working-day rule
    /// picks its own dates, so only the time of day changes there.
    private func seriesStart(moving first: Date, by slot: Date, to target: Date, rule: Recurrence, calendar: Calendar) -> Date {
        let days = rule.workday != nil ? 0
            : calendar.dateComponents([.day], from: calendar.startOfDay(for: slot), to: calendar.startOfDay(for: target)).day ?? 0
        let time = calendar.dateComponents([.hour, .minute, .second], from: target)
        let day = calendar.date(byAdding: .day, value: days, to: first) ?? first
        return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day) ?? day
    }

    /// A one-off twin next to the event: same name and alarms, none of what is written inside.
    private func copy(of event: Board) throws -> Board {
        let twin = Board(title: event.title, role: .event)
        twin.isAllDay = event.isAllDay
        twin.affiliationsRaw = event.affiliationsRaw
        twin.reminders = event.reminders.filter { !$0.isAbsolute }
        if let parent = event.parent { return add(twin, to: parent) }
        return try add(twin, in: event.category ?? .inbox)
    }
}
