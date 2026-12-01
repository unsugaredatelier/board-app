import SwiftUI
import BoardCore
import BoardData

/// "PROJECTS / 이사 준비 / 업체 비교" in tracked label type. Each step jumps to that board.
struct Breadcrumb: View {
    let board: Board
    let select: (UUID?) -> Void
    /// Include the board itself as the last segment.
    var includeSelf = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let category = board.category {
                    Text(category.displayName)
                        .typed(.label)
                        .foregroundStyle(Palette.ink3)
                }
                ForEach(board.ancestors.reversed()) { ancestor in
                    separator
                    Button(ancestor.displayTitle) { select(ancestor.id) }
                        .buttonStyle(.plain)
                        .typed(.label)
                        .tracking(0.3)
                        .foregroundStyle(Palette.ink3)
                }
                if includeSelf {
                    separator
                    Text(board.displayTitle).typed(.label).tracking(0.3).foregroundStyle(Palette.ink2)
                }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("위치")
    }

    private var separator: some View {
        Text("/").typed(.label).foregroundStyle(Palette.ink4).accessibilityHidden(true)
    }
}

/// A board as a card: category label, title, counts. Graphite card surface, no tint.
struct BoardCard: View {
    let board: Board
    @Environment(\.metrics) private var metrics
    @Environment(\.displayScale) private var displayScale

    private var summary: String {
        let subs = board.subBoards.count
        let tasks = board.descendants.filter { $0.role == .task && !$0.isCompleted }.count
        var parts: [String] = []
        if subs > 0 { parts.append("보드 \(subs)") }
        if tasks > 0 { parts.append("태스크 \(tasks)") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.s) {
            if let category = board.category {
                Text(category.displayName)
                    .typed(.label)
                    .foregroundStyle(Palette.ink3)
            }
            Text(board.displayTitle)
                .typed(.rowStrong)
                .foregroundStyle(board.title.isEmpty ? Palette.ink3 : Palette.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            HStack(spacing: metrics.spacing.m) {
                if !summary.isEmpty { Text(summary) }
                Spacer(minLength: 0)
                Text(board.updatedAt, format: .relative(presentation: .named))
            }
            .typed(.meta)
            .foregroundStyle(Palette.ink3)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: metrics.defaultCardSize.height * 0.7, alignment: .topLeading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1 / displayScale)
        )
        .contentShape(RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct NewBoardCard: View {
    @Environment(\.metrics) private var metrics

    var body: some View {
        Text("새 하위 보드")
            .typed(.button)
            .foregroundStyle(Palette.ink2)
            .frame(maxWidth: .infinity, minHeight: metrics.defaultCardSize.height * 0.7)
            .overlay(
                RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous)
                    .strokeBorder(Palette.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            .contentShape(RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous))
    }
}

/// Quiet press feedback for cards: no scale, no lift.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}
