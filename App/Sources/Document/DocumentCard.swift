import SwiftUI
import BoardCore
import BoardData

/// A document on the board. Text that doesn't fit is cut off at the card's edge, with a way to open it up.
struct DocumentContent: View {
    /// Room between the card's edge and the text, in canvas points.
    static let padding: CGFloat = 16
    static let minHeight: CGFloat = 72

    let item: CanvasItem
    let isEditing: Bool
    var expand: () -> Void = {}
    @Environment(\.canvasScale) private var s
    @Environment(\.metrics) private var metrics
    @Environment(\.displayScale) private var displayScale
    /// In canvas points, so zooming doesn't change the answer.
    @State private var needed: CGFloat = 0

    private var isCutOff: Bool { !isEditing && Double(needed + Self.padding * 2) > item.height + 2 }

    /// How tall a card must be to show all of `markdown`.
    static func height(of markdown: String, width: Double) -> Double {
        let edges: CGFloat = padding * 2
        let text: CGFloat = MarkdownTextCore.height(of: markdown, width: CGFloat(width) - edges, baseSize: 13)
        return Double(max(minHeight, text + edges))
    }

    /// Whether `point` (from the card's corner) is on the "모두 펼치기" strip of a card that is cut off.
    static func isShowAll(_ point: CGPoint, of item: CanvasItem) -> Bool {
        Double(point.y) > item.height - 50 && height(of: item.markdown, width: item.width) > item.height + 2
    }

    /// A leading "# Title" line becomes the card's title; the rest is the body.
    static func split(_ markdown: String) -> (title: String?, body: String) {
        var lines = markdown.components(separatedBy: "\n")
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        guard let first = lines.first?.trimmingCharacters(in: .whitespaces), first.hasPrefix("# ") else {
            return (nil, lines.joined(separator: "\n"))
        }
        lines.removeFirst()
        while let next = lines.first, next.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        return (String(first.dropFirst(2)), lines.joined(separator: "\n"))
    }

    var body: some View {
        CardSurface(padding: Self.padding) {
            // While writing, the editor stands exactly here, over the card (`DocumentWriter`).
            if isEditing {
                Color.clear
            } else if item.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("눌러서 쓰기")
                    .font(CanvasType.body(s))
                    .foregroundStyle(Palette.ink3)
            } else {
                LiveMarkdownView(item: item, zoom: s, onHeight: { needed = $0 })
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    // On the board a tap selects the card.
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { if isCutOff { showAll } }
    }

    private var showAll: some View {
        Button(action: expand) {
            Text("모두 펼치기")
                .font(CanvasType.meta(s).weight(.medium))
                .foregroundStyle(Palette.ink2)
                .padding(.top, 28 * s)
                .padding(.bottom, 10 * s)
                .frame(maxWidth: .infinity)
                .background {
                    LinearGradient(stops: [.init(color: Palette.surface.opacity(0), location: 0),
                                           .init(color: Palette.surface, location: 0.5)],
                                   startPoint: .top, endPoint: .bottom)
                        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: metrics.cardCornerRadius * s,
                                                          bottomTrailingRadius: metrics.cardCornerRadius * s, style: .continuous))
                        // Leaves the card's hairline border showing.
                        .padding([.horizontal, .bottom], 1 / displayScale)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("문서 모두 펼치기")
    }
}

/// Writing on the card itself: no window, no save. The card follows the length of the text.
struct DocumentWriter: View {
    let item: CanvasItem
    let interaction: CardInteraction
    @Environment(\.canvasScale) private var s
    /// The card doesn't get smaller than this: its size before, if that had room to spare.
    @State private var floor: Double?

    var body: some View {
        LiveMarkdownView(item: item, isEditing: true, takesFocus: true, zoom: s, onHeight: follow, onCaret: { rect in
            interaction.caretMoved(item, rect.offsetBy(dx: item.x + DocumentContent.padding, dy: item.y + DocumentContent.padding))
        }, onEnd: { interaction.endWriting(item) })
        .overlay(alignment: .topLeading) {
            if item.markdown.isEmpty {
                Text("바로 쓰세요.  # 제목   - 목록   [] 할 일")
                    .font(CanvasType.body(s))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .padding(DocumentContent.padding * s)
    }

    private func follow(_ text: CGFloat) {
        let edges: CGFloat = DocumentContent.padding * 2
        let needed = Double(text + edges)
        let least = floor ?? (item.height > needed + 2 ? item.height : Double(DocumentContent.minHeight))
        floor = least
        let height = max(least, needed)
        if abs(item.height - height) > 0.5 { item.height = height }
    }
}
