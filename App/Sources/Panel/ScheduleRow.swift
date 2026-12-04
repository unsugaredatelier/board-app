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
        let overdue = TaskQuery.isOverdue(board)
        HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
            if board.role == .task {
                Button { toggle(board) } label: {
                    Checkbox(done: board.isCompleted, overdue: overdue)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                }
                .buttonStyle(.plain)
                .frame(minWidth: metrics.minHitTarget * 0.6)
                .accessibilityLabel(board.isCompleted ? "완료 취소" : "완료")
            } else {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Palette.ink)
                    .frame(width: 8, height: 8)
                    .frame(width: metrics.checkbox)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.xs) {
                    Text(board.displayTitle)
                        .typed(.row)
                        .strikethrough(board.isCompleted, color: Palette.ink4)
                        .foregroundStyle(board.isCompleted || board.title.isEmpty ? Palette.ink3 : Palette.ink)
                        .lineLimit(2)
                    if board.recurrence != nil {
                        Image(systemName: "repeat").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                    }
                    if board.hasActiveReminders {
                        Image(systemName: "bell").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                            .accessibilityLabel("알림")
                    }
                    if board.hasNotes {
                        Image(systemName: "text.alignleft").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                            .accessibilityLabel("메모 있음")
                    }
                }
                if let detail = ScheduleFormat.detail(for: board) {
                    Text(detail)
                        .typed(.meta)
                        .foregroundStyle(overdue ? Palette.accent : Palette.ink2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(indent) * 16)
        .padding(.vertical, metrics.rowVerticalPadding)
        .frame(minHeight: metrics.listRowHeight)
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
