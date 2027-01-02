import Foundation
import SwiftData
import BoardCore

/// What Claude can do with the boards, by name, with plain JSON in and out. The Mac app offers
/// these to the Claude desktop app (`ClaudeConnector`); `connector/server/tools.json` describes them there.
///
/// Nothing here deletes a board or a card. Every call checks everything before it changes anything.
@MainActor
public struct BoardTools {
    /// Why a call did nothing, in words Claude can act on.
    public struct Failure: LocalizedError, Equatable {
        public let message: String
        public var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    public typealias Object = [String: Any]

    private let store: BoardStore
    private let now: Date
    private let calendar: Calendar

    public init(store: BoardStore, now: Date = Date(), timeZone: TimeZone = .current) {
        self.store = store
        self.now = now
        // Dates are "2026-12-29" whatever calendar the device shows.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = Calendar.current.firstWeekday
        self.calendar = calendar
    }

    /// Runs one tool. Changes are saved before it returns.
    public func call(_ name: String, _ arguments: Object) throws -> Object {
        switch name {
        case "list_boards": return try listBoards(Arguments(arguments, ["area", "include_archives"]))
        case "get_board": return try getBoard(Arguments(arguments, ["id"]))
        case "get_card": return try getCard(Arguments(arguments, ["id", "offset"]))
        case "search": return try search(Arguments(arguments, ["query"]))
        case "list_tasks":
            return try listTasks(Arguments(arguments, ["status", "due_from", "due_to", "board_id", "include_archives"]))
        case "list_events": return try listEvents(Arguments(arguments, ["from", "to", "include_archives"]))
        case "create_item":
            return try saving(createItem(Arguments(arguments, ["kind", "title", "note", "area", "board_id", "affiliations", "date", "time",
                                                               "end_date", "end_time", "repeat", "alarm_minutes_before"])))
        case "update_item":
            return try saving(updateItem(Arguments(arguments, ["id", "title", "date", "time", "end_date", "end_time", "repeat",
                                                               "occurrence_date", "scope"])))
        case "complete_task": return try saving(completeTask(Arguments(arguments, ["id", "done", "include_subtasks"])))
        case "move_item": return try saving(moveItem(Arguments(arguments, ["id", "area", "board_id", "affiliations"])))
        case "add_card": return try saving(addCard(Arguments(arguments, ["board_id", "kind", "text", "url"])))
        case "edit_card": return try saving(editCard(Arguments(arguments, ["id", "old_text", "new_text", "append"])))
        default: throw Failure("There is no tool named \(name). The board app may need an update.")
        }
    }

    private func saving(_ result: Object) throws -> Object {
        try store.save()
        return result
    }

    // MARK: Reading

    private static let listLimit = 300
    private static let cardPreview = 4_000
    private static let cardPage = 20_000

    private func listBoards(_ args: Arguments) throws -> Object {
        let area = try args.area("area")
        let archives = try args.bool("include_archives") ?? (area == .archives)
        let names = try affiliationNames()
        let boards = try store.allBoards().filter { board in
            guard board.role == .board else { return false }
            if let area { return board.category == area }
            return archives || board.category?.isHiddenByDefault != true
        }
        .map { (board: $0, path: path($0)) }
        .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let time = calendar.dateComponents([.hour, .minute], from: now)
        return [
            "now": "\(day(now)) \(clock(time.hour ?? 0, time.minute ?? 0))",
            "affiliations": try store.affiliations().map(\.name),
            "areas": BoardCategory.allCases.map { ["id": $0.rawValue, "name": $0.displayName] },
            "boards": boards.map { board, path -> Object in
                var item: Object = ["id": board.id.uuidString, "path": path]
                let own = labels(board, names)
                if !own.isEmpty { item["affiliations"] = own }
                let open = board.descendants.filter { $0.role == .task && !$0.isCompleted }.count
                if open > 0 { item["open_tasks"] = open }
                return item
            },
        ]
    }

    private func getBoard(_ args: Arguments) throws -> Object {
        let board = try findBoard(args.id("id"))
        let names = try affiliationNames()
        var result = summary(board, names)
        var cards: [Object] = [], arrows: [Object] = []
        for item in (board.items ?? []).sorted(by: { ($0.y, $0.x, $0.createdAt) < ($1.y, $1.x, $1.createdAt) }) {
            if item.kind == .arrow {
                if let from = item.fromID, let to = item.toID { arrows.append(["from": from.uuidString, "to": to.uuidString]) }
            } else {
                cards.append(card(item))
            }
        }
        result["cards"] = cards
        if !arrows.isEmpty { result["arrows"] = arrows }
        result["children"] = board.treeChildren.map { summary($0, names, withPath: false) }
        if board.drawingData != nil {
            result["handwriting"] = board.drawingText.isEmpty ? "(handwriting that was not recognized as text)" : board.drawingText
        }
        let backlinks = try store.backlinks(to: board)
        if !backlinks.isEmpty { result["linked_from"] = backlinks.map { ["id": $0.id.uuidString, "path": path($0)] } }
        return result
    }

    private func getCard(_ args: Arguments) throws -> Object {
        let item = try findItem(args.id("id"))
        let offset = max(0, try args.int("offset") ?? 0)
        let text = body(of: item)
        let page = String(text.dropFirst(offset).prefix(Self.cardPage))
        var result = card(item)
        result["truncated"] = nil
        result["text"] = page
        result["length"] = text.count
        if offset + page.count < text.count { result["next_offset"] = offset + page.count }
        if let board = item.board { result["board"] = ["id": board.id.uuidString, "path": path(board)] }
        return result
    }

    private func search(_ args: Arguments) throws -> Object {
        let query = try args.required("query")
        let names = try affiliationNames()
        var boards: [Object] = [], cards: [Object] = []
        for board in try store.allBoards() {
            if board.title.localizedStandardContains(query) {
                boards.append(summary(board, names))
            } else if let found = excerpt(board.drawingText, around: query) {
                var result = summary(board, names)
                result["handwriting"] = found
                boards.append(result)
            }
        }
        for item in try store.context.fetch(FetchDescriptor<CanvasItem>()) where item.kind != .arrow {
            guard let board = item.board else { continue }
            let texts = [body(of: item), item.urlString ?? "", item.fileName ?? ""]
            guard let found = texts.compactMap({ excerpt($0, around: query) }).first else { continue }
            cards.append(["id": item.id.uuidString, "kind": item.kind.rawValue, "excerpt": found,
                          "board": ["id": board.id.uuidString, "path": path(board)]])
        }
        var result: Object = ["boards": Array(boards.prefix(50)), "cards": Array(cards.prefix(50))]
        if boards.count > 50 || cards.count > 50 { result["more"] = "Only the first 50 of each are listed. Use a more exact query." }
        return result
    }

    private func listTasks(_ args: Arguments) throws -> Object {
        let status = try args.choice("status", ["open", "done", "all"]) ?? "open"
        let from = try args.day("due_from", calendar) ?? nil
        let to = try args.day("due_to", calendar) ?? nil
        let end = to.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
        let parent = try args.optionalID("board_id").map { try findBoard($0) }
        let archives = try args.bool("include_archives") ?? (parent != nil)
        let names = try affiliationNames()
        let tasks = try store.scheduleBoards().filter { task in
            guard task.role == .task else { return false }
            if status != "all", task.isCompleted != (status == "done") { return false }
            if !archives, task.category?.isHiddenByDefault == true { return false }
            if let parent, !task.isDescendant(of: parent) { return false }
            if from != nil || end != nil {
                guard let due = task.dueDate else { return false }
                if let from, due < from { return false }
                if let end, due >= end { return false }
            }
            return true
        }
        .sorted { ($0.dueDate ?? .distantFuture, $0.createdAt) < ($1.dueDate ?? .distantFuture, $1.createdAt) }
        return listed("tasks", tasks.map { summary($0, names) })
    }

    private func listEvents(_ args: Arguments) throws -> Object {
        guard let from = try args.day("from", calendar) ?? nil, let to = try args.day("to", calendar) ?? nil else {
            throw Failure("Both `from` and `to` are needed, as YYYY-MM-DD.")
        }
        guard to >= from, let end = calendar.date(byAdding: .day, value: 1, to: to), end.timeIntervalSince(from) <= 400 * 86400 else {
            throw Failure("`to` must be on or after `from`, and at most a year later.")
        }
        let archives = try args.bool("include_archives") ?? false
        let names = try affiliationNames()
        let interval = DateInterval(start: from, end: end)
        let events = try store.scheduleBoards()
            .filter { $0.role == .event && (archives || $0.category?.isHiddenByDefault != true) }
            .flatMap { event in Occurrences.of(event, overlapping: interval, calendar: calendar).map { (event: event, span: $0) } }
            // The interval's end is the first moment of the next day.
            .filter { $0.span.start < end }
            .sorted { $0.span.start < $1.span.start }
        return listed("events", events.map { event, span in
            var item = summary(event, names)
            item.merge(times(span.start, span.end, allDay: event.isAllDay)) { $1 }
            if event.recurrence != nil { item["occurrence_date"] = day(span.slot) }
            return item
        })
    }

    private func listed(_ key: String, _ items: [Object]) -> Object {
        var result: Object = [key: Array(items.prefix(Self.listLimit))]
        if items.count > Self.listLimit { result["more"] = "\(items.count - Self.listLimit) more are not listed. Ask for a shorter period." }
        return result
    }

    // MARK: Creating

    private func createItem(_ args: Arguments) throws -> Object {
        guard let kind = BoardRole(rawValue: try args.required("kind")) else { throw Failure("`kind` is board, task or event.") }
        let title = try args.required("title")
        let place = try findPlace(args)
        let chosen = try findAffiliations(args)
        let target: BoardStore.Destination = place ?? .category(.inbox)
        try checkAffiliations(chosen, for: target, already: [])

        var draft = CaptureDraft(title: title, kind: kind, place: .area(.inbox))
        draft.day = try args.day("date", calendar) ?? nil
        draft.minute = try args.minute("time") ?? nil
        draft.endDay = try args.day("end_date", calendar) ?? nil
        draft.endMinute = try args.minute("end_time") ?? nil
        draft.recurrence = try args.recurrence("repeat") ?? nil
        draft.alarm = try args.int("alarm_minutes_before")
        if let alarm = draft.alarm, !(0...525_600).contains(alarm) { throw Failure("`alarm_minutes_before` is between 0 and 525600.") }
        let hasTiming = draft.minute != nil || draft.endDay != nil || draft.endMinute != nil || draft.recurrence != nil || draft.alarm != nil
        if kind == .board, draft.day != nil || hasTiming { throw Failure("A board has no dates. Make a task or an event for them.") }
        if draft.day == nil, kind == .event || hasTiming { throw Failure("`date` is needed for an event, a time, a repeat or an alarm.") }
        if kind == .task, draft.endDay != nil || draft.endMinute != nil { throw Failure("A task has one due date. Use an event for something with an end.") }
        if let day = draft.day { try checkEnd(day: day, minute: draft.minute, endDay: draft.endDay, endMinute: draft.endMinute) }

        let board = Board(title: title, role: kind)
        let timing = draft.timing(now: now, calendar: calendar)
        if kind == .task {
            board.dueDate = timing.start
            board.hasDueTime = timing.start != nil && !timing.allDay
        } else if kind == .event {
            board.startDate = timing.start
            board.endDate = timing.end
            board.isAllDay = timing.allDay
        }
        board.recurrence = timing.recurrence
        board.reminders = timing.reminders
        let position: CapturedItem.Place = switch target {
        case .category(let category): .category(category)
        case .board(let parent): .board(parent)
        }
        try store.add([CapturedItem(board: board, note: try args.text("note") ?? "", place: position, affiliations: chosen ?? [])])
        return summary(board, try affiliationNames())
    }

    private func addCard(_ args: Arguments) throws -> Object {
        let board = try findBoard(args.id("board_id"))
        let raw = try args.choice("kind", ["sticky", "text", "document", "link"]) ?? "document"
        // "text" cards became documents; older copies of the extension still offer them.
        let kind = raw == "text" ? .document : CanvasItemKind(rawValue: raw) ?? .document
        let text = try args.text("text") ?? ""
        let link = try args.text("url")
        if kind == .link {
            guard let link, let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil else {
                throw Failure("A link card needs `url`, starting with http:// or https://.")
            }
        } else if link != nil {
            throw Failure("`url` is only for a link card.")
        } else if text.isEmpty {
            throw Failure("`text` is needed.")
        }
        let item = store.addItem(kind, to: board)
        switch kind {
        case .document:
            item.markdown = text
            item.width = 320
            item.height = 240
        case .link:
            item.text = text
            item.urlString = link
            item.width = 260
            item.height = 84
        default:
            item.text = text
        }
        var result = card(item)
        result["board"] = ["id": board.id.uuidString, "path": path(board)]
        return result
    }

    // MARK: Changing

    private func editCard(_ args: Arguments) throws -> Object {
        let item = try findItem(args.id("id"))
        guard [.sticky, .text, .document, .link].contains(item.kind) else { throw Failure("Only the text of sticky, document and link cards can be edited.") }
        let current = body(of: item)
        let next: String
        if let addition = try args.text("append", trimmed: false) {
            guard !args.has("old_text"), !args.has("new_text") else { throw Failure("Use either `append`, or `old_text` with `new_text`.") }
            next = current.isEmpty ? addition : current + (current.hasSuffix("\n") ? "" : "\n") + addition
        } else {
            guard let old = try args.text("old_text", trimmed: false), !old.isEmpty, let new = try args.text("new_text", trimmed: false) else {
                throw Failure("Give `append`, or both `old_text` and `new_text`.")
            }
            let count = current.components(separatedBy: old).count - 1
            guard count == 1 else {
                throw Failure(count == 0 ? "`old_text` is not in the card. Read the card again: it may have changed."
                                         : "`old_text` is in the card \(count) times. Include more of the text around it.")
            }
            next = current.replacingOccurrences(of: old, with: new)
        }
        if item.kind == .document { item.markdown = next } else { item.text = next }
        item.updatedAt = Date()
        item.board?.updatedAt = Date()
        return card(item)
    }

    private func completeTask(_ args: Arguments) throws -> Object {
        let task = try findBoard(args.id("id"))
        guard task.role == .task else { throw Failure("This is not a task.") }
        let done = try args.bool("done") ?? true
        let names = try affiliationNames()
        guard done else {
            store.reopen(task)
            return summary(task, names)
        }
        guard !task.isCompleted else { return summary(task, names) }
        let inside = try args.bool("include_subtasks")
        if inside == nil, case .askAboutSubtasks(let count) = store.completionPlan(for: task) {
            throw Failure("\(count) open tasks are inside this one. Ask the person whether to complete them too, then call again with `include_subtasks`.")
        }
        let repeats = task.recurrence != nil
        store.complete(task, includingSubtasks: inside ?? false, now: now, calendar: calendar)
        var result = summary(task, names)
        if repeats, !task.isCompleted { result["note"] = "This occurrence is done. The task repeats, so it now shows its next due date." }
        return result
    }

    private func moveItem(_ args: Arguments) throws -> Object {
        let board = try findBoard(args.id("id"))
        guard let target = try findPlace(args) else { throw Failure("Give `area` or `board_id`.") }
        let chosen = try findAffiliations(args)
        if case .board(let parent) = target {
            guard parent !== board, !parent.isDescendant(of: board) else { throw Failure("A board can't go inside itself.") }
        }
        try checkAffiliations(chosen, for: target, already: board.affiliations)
        try store.move(board, to: target)
        if let chosen {
            switch target {
            case .category: store.setAffiliations(chosen, for: board)
            case .board(let parent): if parent.affiliations.isEmpty { store.setAffiliations(chosen, for: parent.root) }
            }
        }
        return summary(board, try affiliationNames())
    }

    private func updateItem(_ args: Arguments) throws -> Object {
        var board = try findBoard(args.id("id"))
        let title = try args.text("title")
        if args.has("title"), title?.isEmpty != false { throw Failure("`title` can't be empty.") }
        let timeKeys = ["date", "time", "end_date", "end_time", "repeat"]
        let changesTime = timeKeys.contains(where: args.has)
        guard title != nil || changesTime else { throw Failure("There is nothing to change.") }
        if changesTime {
            switch board.role {
            case .board: throw Failure("A board has no dates.")
            case .task: try updateTask(board, args)
            case .event: board = try updateEvent(board, args)
            }
        }
        if let title, title != board.title {
            board.title = title
            board.updatedAt = Date()
        }
        return summary(board, try affiliationNames())
    }

    private func updateTask(_ task: Board, _ args: Arguments) throws {
        if args.has("end_date") || args.has("end_time") { throw Failure("A task has one due date, without an end.") }
        if args.has("occurrence_date") || args.has("scope") { throw Failure("`occurrence_date` and `scope` are only for repeating events.") }
        let newDay = try args.day("date", calendar)
        let newMinute = try args.minute("time")
        let newRule = try args.recurrence("repeat")
        let day = newDay ?? task.dueDate.map { calendar.startOfDay(for: $0) }
        guard let day else {
            if (newMinute ?? nil) != nil || (newRule ?? nil) != nil { throw Failure("A time or a repeat needs a `date`.") }
            // As when the due date is switched off in the app.
            task.dueDate = nil
            task.hasDueTime = false
            task.recurrence = nil
            task.reminders = task.reminders.filter(\.isAbsolute)
            task.updatedAt = Date()
            return
        }
        let minute = newMinute ?? (task.hasDueTime ? task.dueDate.map(minuteOfDay) : nil)
        var due = at(minute, on: day)
        if let newRule {
            if let rule = newRule { due = rule.firstDate(from: due, calendar: calendar) }
            task.recurrence = newRule?.anchored(to: due, calendar: calendar)
        }
        store.reschedule(task, due: due, timed: minute != nil, calendar: calendar)
    }

    /// Returns the board that holds the change: a new one when it left its series.
    private func updateEvent(_ event: Board, _ args: Arguments) throws -> Board {
        let newRule = try args.recurrence("repeat")
        var scope = RepeatScope.all
        var current: OccurrenceSpan?
        if event.recurrence != nil, newRule == nil {
            guard let raw = try args.choice("scope", RepeatScope.allCases.map(\.rawValue)), let chosen = RepeatScope(rawValue: raw),
                  let date = try args.day("occurrence_date", calendar) ?? nil, let next = calendar.date(byAdding: .day, value: 1, to: date) else {
                throw Failure("This event repeats. Give `occurrence_date` (from list_events) and `scope`: this, following or all. Ask the person which one they mean.")
            }
            scope = chosen
            current = Occurrences.of(event, overlapping: DateInterval(start: date, end: next), calendar: calendar)
                .first { calendar.isDate($0.slot, inSameDayAs: date) }
            guard current != nil else { throw Failure("The event does not take place on that `occurrence_date`.") }
        } else {
            if args.has("scope") || args.has("occurrence_date") {
                throw Failure("`scope` and `occurrence_date` are only for moving a repeating event, not for changing `repeat` or a single event.")
            }
            current = event.startDate.map { OccurrenceSpan(slot: $0, start: $0, end: max($0, event.endDate ?? $0)) }
        }

        let newDay = try args.day("date", calendar)
        if case .some(.none) = newDay { throw Failure("An event needs a date.") }
        guard let day = (newDay ?? nil) ?? current.map({ calendar.startOfDay(for: $0.start) }) else { throw Failure("`date` is needed.") }
        let newMinute = try args.minute("time")
        let wasTimed = current != nil && !event.isAllDay
        let minute = newMinute ?? (wasTimed ? current.map { minuteOfDay($0.start) } : nil)
        let allDay = minute == nil
        let start = at(minute, on: day)

        var span: DateInterval
        if args.has("end_date") || args.has("end_time") {
            let givenEnd = try args.day("end_date", calendar) ?? nil
            let givenMinute = try args.minute("end_time") ?? nil
            let days = current.map {
                let last = event.isAllDay ? EventTiming.lastDay(start: $0.start, end: $0.end, calendar: calendar) : $0.end
                return calendar.dateComponents([.day], from: calendar.startOfDay(for: $0.start), to: calendar.startOfDay(for: last)).day ?? 0
            } ?? 0
            let endDay = givenEnd ?? calendar.date(byAdding: .day, value: days, to: day) ?? day
            if allDay {
                try checkEnd(day: day, minute: nil, endDay: endDay, endMinute: givenMinute)
                span = EventTiming.allDay(from: day, through: endDay, calendar: calendar)
            } else {
                guard let endMinute = givenMinute ?? (wasTimed ? current.map { minuteOfDay($0.end) } : nil) else { throw Failure("`end_time` is needed.") }
                try checkEnd(day: day, minute: minute, endDay: endDay, endMinute: endMinute)
                span = DateInterval(start: start, end: at(endMinute, on: endDay))
            }
        } else if let current, allDay == event.isAllDay {
            span = EventTiming.moving(start: current.start, end: current.end, to: start, allDay: allDay, calendar: calendar)
        } else if allDay {
            let days = current.map { calendar.dateComponents([.day], from: calendar.startOfDay(for: $0.start), to: calendar.startOfDay(for: $0.end)).day ?? 0 } ?? 0
            span = EventTiming.allDay(from: day, through: calendar.date(byAdding: .day, value: days, to: day) ?? day, calendar: calendar)
        } else {
            span = DateInterval(start: start, duration: 3600)
        }

        if let newRule {
            // A new rule starts a new series from the event's own date.
            if let rule = newRule {
                let first = rule.firstDate(from: span.start, calendar: calendar)
                span = EventTiming.moving(start: span.start, end: span.end, to: first, allDay: allDay, calendar: calendar)
            }
            event.recurrence = nil
            try store.reschedule(event, slot: span.start, to: span, allDay: allDay, calendar: calendar)
            event.recurrence = newRule?.anchored(to: span.start, calendar: calendar)
            return event
        }
        let receipt = try store.reschedule(event, slot: current?.slot ?? span.start, to: span, allDay: allDay, scope: scope, calendar: calendar)
        return try store.board(id: receipt.result) ?? event
    }

    private func checkEnd(day: Date, minute: Int?, endDay: Date?, endMinute: Int?) throws {
        if minute == nil, endMinute != nil { throw Failure("`end_time` needs a `time`.") }
        if let endDay, endDay < day { throw Failure("The end is before the start.") }
        if let minute, endDay != nil || endMinute != nil {
            guard let endMinute else { throw Failure("`end_time` is needed when an event with a time has `end_date`.") }
            if at(endMinute, on: endDay ?? day) <= at(minute, on: day) { throw Failure("The end is not after the start.") }
        }
    }

    // MARK: Finding

    private func findBoard(_ id: UUID) throws -> Board {
        guard let board = try store.board(id: id) else { throw Failure("There is no board, task or event with the id \(id.uuidString). It may have been deleted.") }
        return board
    }

    private func findItem(_ id: UUID) throws -> CanvasItem {
        var descriptor = FetchDescriptor<CanvasItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let item = try store.context.fetch(descriptor).first else { throw Failure("There is no card with the id \(id.uuidString). It may have been deleted.") }
        return item
    }

    private func findPlace(_ args: Arguments) throws -> BoardStore.Destination? {
        let area = try args.area("area"), id = try args.optionalID("board_id")
        if area != nil, id != nil { throw Failure("Give `area` or `board_id`, not both.") }
        if let id { return .board(try findBoard(id)) }
        return area.map(BoardStore.Destination.category)
    }

    // MARK: Affiliations

    private func affiliationNames() throws -> [UUID: String] {
        Dictionary(try store.affiliations().map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private func labels(_ board: Board, _ names: [UUID: String]) -> [String] {
        board.affiliations.compactMap { names[$0] }.sorted()
    }

    private func findAffiliations(_ args: Arguments) throws -> Set<UUID>? {
        guard let names = try args.strings("affiliations"), !names.isEmpty else { return nil }
        let all = try store.affiliations()
        return Set(try names.map { name in
            guard let match = all.first(where: { $0.name.lowercased() == name.lowercased() }) else {
                throw Failure("There is no affiliation named \(name). There are: \(all.map(\.name).joined(separator: ", ")).")
            }
            return match.id
        })
    }

    /// The app's own rule: nothing is made in or filed under an area without an affiliation, what is
    /// inside a board follows that board, and the inbox isn't asked.
    private func checkAffiliations(_ chosen: Set<UUID>?, for target: BoardStore.Destination, already: Set<UUID>) throws {
        let all = try store.affiliations().map(\.name)
        guard !all.isEmpty else { return }
        let ask = "Ask the person which affiliation it belongs to (\(all.joined(separator: ", "))) and give it in `affiliations`."
        switch target {
        case .category(.inbox): return
        case .category: if chosen == nil, already.isEmpty { throw Failure(ask) }
        case .board(let parent):
            let above = parent.affiliations
            if above.isEmpty {
                // Unsorted things in the inbox wait for theirs.
                if chosen == nil, already.isEmpty, parent.category != .inbox { throw Failure("The board has no affiliation yet. " + ask) }
            } else if let chosen, chosen != above {
                throw Failure("What is inside a board has the affiliation of that board. Leave `affiliations` out.")
            }
        }
    }

    // MARK: Describing

    private func path(_ board: Board) -> String {
        ([board.category?.displayName].compactMap { $0 } + board.path.map { name($0) }).joined(separator: " › ")
    }

    private func name(_ board: Board) -> String { board.title.isEmpty ? "제목 없음" : board.title }

    private func summary(_ board: Board, _ names: [UUID: String], withPath: Bool = true) -> Object {
        var result: Object = ["id": board.id.uuidString, "kind": board.role.rawValue, "title": name(board)]
        if withPath {
            result["path"] = path(board)
            let own = labels(board, names)
            if !own.isEmpty { result["affiliations"] = own }
        }
        if board.hasNotes { result["has_contents"] = true }
        switch board.role {
        case .board: break
        case .task:
            result["done"] = board.isCompleted
            if let due = board.dueDate {
                result["date"] = day(due)
                if board.hasDueTime { result["time"] = clock(due) }
                if TaskQuery.isOverdue(board, now: now, calendar: calendar) { result["overdue"] = true }
            }
            if board.isCompleted, let completed = board.completedAt { result["completed_on"] = day(completed) }
        case .event:
            if let start = board.startDate { result.merge(times(start, max(start, board.endDate ?? start), allDay: board.isAllDay)) { $1 } }
        }
        if let rule = board.recurrence {
            result["repeat"] = rule.code
            if let end = rule.endDate { result["repeat_until"] = day(end) }
        }
        if board.hasActiveReminders { result["has_alarm"] = true }
        return result
    }

    private func times(_ start: Date, _ end: Date, allDay: Bool) -> Object {
        if allDay { return ["date": day(start), "end_date": day(EventTiming.lastDay(start: start, end: end, calendar: calendar))] }
        return ["date": day(start), "time": clock(start), "end_date": day(end), "end_time": clock(end)]
    }

    private func card(_ item: CanvasItem) -> Object {
        var result: Object = ["id": item.id.uuidString, "kind": item.kind.rawValue]
        let text = body(of: item)
        if !text.isEmpty { result["text"] = String(text.prefix(Self.cardPreview)) }
        if text.count > Self.cardPreview { result["truncated"] = "Read the rest with get_card." }
        // Pictures keep their angle in `urlString`.
        if item.kind == .link, let url = item.urlString { result["url"] = url }
        if let file = item.fileName { result["file_name"] = file }
        if let target = item.targetBoardID { result["target_board_id"] = target.uuidString }
        if let target = item.targetItemID { result["target_card_id"] = target.uuidString }
        return result
    }

    private func body(of item: CanvasItem) -> String { item.kind == .document ? item.markdown : item.text }

    /// Some text around the first match, on one line.
    private func excerpt(_ text: String, around query: String) -> String? {
        guard let match = text.localizedStandardRange(of: query) else { return nil }
        let from = text.index(match.lowerBound, offsetBy: -80, limitedBy: text.startIndex) ?? text.startIndex
        let to = text.index(match.upperBound, offsetBy: 160, limitedBy: text.endIndex) ?? text.endIndex
        return (from > text.startIndex ? "…" : "") + text[from..<to].split(whereSeparator: \.isNewline).joined(separator: " ")
            + (to < text.endIndex ? "…" : "")
    }

    // MARK: Dates

    private func day(_ date: Date) -> String { CaptureRequest.dayText(date, calendar) }
    private func clock(_ hour: Int, _ minute: Int) -> String { String(format: "%02d:%02d", hour, minute) }
    private func clock(_ date: Date) -> String { clock(minuteOfDay(date) / 60, minuteOfDay(date) % 60) }

    private func minuteOfDay(_ date: Date) -> Int {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }

    private func at(_ minute: Int?, on day: Date) -> Date {
        guard let minute else { return calendar.startOfDay(for: day) }
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
    }
}

/// The arguments of one call, checked as they are read. For dates, times and repeats the outer
/// `nil` means "not given" and the inner one "cleared" (null or "").
private struct Arguments {
    typealias Failure = BoardTools.Failure
    private let values: [String: Any]

    init(_ values: [String: Any], _ known: Set<String>) throws {
        if let unknown = values.keys.sorted().first(where: { !known.contains($0) }) { throw Failure("There is no argument named `\(unknown)`.") }
        self.values = values
    }

    func has(_ key: String) -> Bool { values[key] != nil }

    func text(_ key: String, trimmed: Bool = true) throws -> String? {
        guard let value = values[key], !(value is NSNull) else { return nil }
        guard let text = value as? String else { throw Failure("`\(key)` must be text.") }
        return trimmed ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }

    func required(_ key: String) throws -> String {
        guard let text = try text(key), !text.isEmpty else { throw Failure("`\(key)` is needed.") }
        return text
    }

    func bool(_ key: String) throws -> Bool? {
        guard let value = values[key], !(value is NSNull) else { return nil }
        guard let flag = value as? Bool else { throw Failure("`\(key)` must be true or false.") }
        return flag
    }

    func int(_ key: String) throws -> Int? {
        guard let value = values[key], !(value is NSNull) else { return nil }
        guard let number = value as? Int else { throw Failure("`\(key)` must be a whole number.") }
        return number
    }

    func strings(_ key: String) throws -> [String]? {
        guard let value = values[key], !(value is NSNull) else { return nil }
        guard let list = value as? [String] else { throw Failure("`\(key)` must be a list of texts.") }
        return list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func choice(_ key: String, _ choices: [String]) throws -> String? {
        guard let text = try text(key) else { return nil }
        guard choices.contains(text) else { throw Failure("`\(key)` is one of: \(choices.joined(separator: ", ")).") }
        return text
    }

    func area(_ key: String) throws -> BoardCategory? {
        try choice(key, BoardCategory.allCases.map(\.rawValue)).flatMap(BoardCategory.init)
    }

    func id(_ key: String) throws -> UUID {
        guard let id = UUID(uuidString: try required(key)) else { throw Failure("`\(key)` must be an id from another tool.") }
        return id
    }

    func optionalID(_ key: String) throws -> UUID? { try text(key) == nil ? nil : id(key) }

    func day(_ key: String, _ calendar: Calendar) throws -> Date?? {
        try cleared(key) { text in
            guard let day = CaptureReply.day(text, calendar) else { throw Failure("`\(key)` must be a real date, as YYYY-MM-DD.") }
            return day
        }
    }

    func minute(_ key: String) throws -> Int?? {
        try cleared(key) { text in
            guard let minute = CaptureReply.minute(text) else { throw Failure("`\(key)` must be a 24-hour time, as HH:MM.") }
            return minute
        }
    }

    func recurrence(_ key: String) throws -> Recurrence?? {
        try cleared(key) { text in
            guard let rule = CaptureReply.recurrence(text) else { throw Failure("`\(key)` can't be read. Examples: daily, weekly:MO,WE, monthly, yearly, none.") }
            return rule
        }
    }

    private func cleared<Value>(_ key: String, _ read: (String) throws -> Value?) throws -> Value?? {
        guard has(key) else { return .none }
        guard let text = try text(key), !text.isEmpty else { return .some(nil) }
        return .some(try read(text))
    }
}
