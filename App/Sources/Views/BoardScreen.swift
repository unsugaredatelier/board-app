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

struct BoardCard: View {
    let board: Board
    @Environment(\.metrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.s) {
            Capsule()
                .fill(board.category?.tint ?? .secondary)
                .frame(width: 28, height: 4)
            Text(board.displayTitle)
                .font(.headline)
                .foregroundStyle(board.title.isEmpty ? .secondary : .primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            HStack(spacing: metrics.spacing.m) {
                let subs = board.subBoards.count
                let tasks = board.descendants.filter { $0.role == .task && !$0.isCompleted }.count
                if subs > 0 { Label("\(subs)", systemImage: "square.on.square") }
                if tasks > 0 { Label("\(tasks)", systemImage: "checklist") }
                Spacer(minLength: 0)
                Text(board.updatedAt, format: .relative(presentation: .named))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(metrics.spacing.m)
        .frame(maxWidth: .infinity, minHeight: metrics.defaultCardSize.height * 0.7, alignment: .topLeading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct NewBoardCard: View {
    @Environment(\.metrics) private var metrics

    var body: some View {
        Label("새 하위 보드", systemImage: "plus")
            .font(.headline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: metrics.defaultCardSize.height * 0.7)
            .overlay(
                RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .foregroundStyle(.tertiary)
            )
            .contentShape(RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous))
    }
}

/// Subtle press and hover feedback for cards.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
            #if os(iOS)
            .hoverEffect(.lift)
            #endif
    }
}
