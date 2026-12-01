import SwiftUI
import BoardCore
import BoardData

/// One task or event in a list: checkbox or calendar mark, title, due/time, 📝 when it has notes.
/// Used by the board panel and, later, the task list and calendar.
struct ScheduleRow: View {
    let board: Board
    var indent: Int = 0
    let toggle: (Board) -> Void

    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.s) {
            if board.role == .task {
                Button { toggle(board) } label: {
                    Image(systemName: board.isCompleted ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(board.isCompleted ? Color.accentColor : .secondary)
                        .imageScale(.large)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(board.isCompleted ? "완료 취소" : "완료")
            } else {
                Image(systemName: "calendar")
                    .foregroundStyle(board.category?.tint ?? .secondary)
                    .imageScale(.large)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(board.displayTitle)
                        .strikethrough(board.isCompleted)
                        .foregroundStyle(board.isCompleted || board.title.isEmpty ? .secondary : .primary)
                        .lineLimit(2)
                    if board.hasNotes { Text("📝").font(.caption) }
                    if board.recurrence != nil {
                        Image(systemName: "repeat").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let detail = ScheduleFormat.detail(for: board) {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(TaskQuery.isOverdue(board) ? .red : .secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(indent) * metrics.spacing.l)
        .padding(.vertical, metrics.rowVerticalPadding)
        .contentShape(Rectangle())
    }
}

enum ScheduleFormat {
    static func detail(for board: Board, now: Date = .now) -> String? {
        switch board.role {
        case .board:
            return nil
        case .task:
            guard let due = board.dueDate else { return nil }
            return relativeDay(due, now: now) + (board.hasDueTime ? " " + due.formatted(date: .omitted, time: .shortened) : "")
        case .event:
            guard let start = board.startDate else { return nil }
            if board.isAllDay { return relativeDay(start, now: now) + " 종일" }
            let end = board.endDate.map { "–" + $0.formatted(date: .omitted, time: .shortened) } ?? ""
            return relativeDay(start, now: now) + " " + start.formatted(date: .omitted, time: .shortened) + end
        }
    }

    static func relativeDay(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "오늘" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "내일" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "어제" }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return date.formatted(.dateTime.month(.abbreviated).day().weekday(.abbreviated).year(sameYear ? .omitted : .defaultDigits))
    }
}
