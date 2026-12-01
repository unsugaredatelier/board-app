import SwiftUI
import BoardCore
import BoardData

/// Cards and arrows drawn over the drawing surface, following its scroll and zoom.
/// Empty areas let touches through to the surface, so scrolling and ink work everywhere else.
struct CardLayer: View {
    let cards: [CanvasCard]
    let arrows: [CanvasItem]
    let viewport: CanvasViewport
    @Binding var selection: UUID?
    @Binding var editing: UUID?
    @Binding var connectingFrom: UUID?
    let interaction: CardInteraction

    var body: some View {
        let zoom = viewport.zoom
        let visible = viewport.visibleWorldRect.insetBy(dx: -400, dy: -400)
        let frames = Dictionary(cards.map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })

        ZStack(alignment: .topLeading) {
            ArrowsView(arrows: arrows, frames: frames, viewport: viewport)
                .allowsHitTesting(false)

            ForEach(cards.filter { $0.frame.intersects(visible) }.sorted { $0.z < $1.z }) { card in
                PlacedCard(
                    card: card,
                    viewport: viewport,
                    isSelected: selection == card.id,
                    isEditing: editing == card.id,
                    isConnectTarget: connectingFrom != nil && connectingFrom != card.id,
                    interaction: interaction
                )
                .environment(\.canvasScale, zoom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// What a card can ask the canvas to do.
struct CardInteraction {
    var tap: (CanvasCard) -> Void
    var toggle: (Board) -> Void
    var doubleTap: (CanvasCard) -> Void
    var moved: (CanvasCard, CGRect) -> Void
    var menu: (CanvasCard) -> AnyView
}

/// One card at its place, with drag-to-move and a resize handle when selected.
private struct PlacedCard: View {
    let card: CanvasCard
    let viewport: CanvasViewport
    let isSelected: Bool
    let isEditing: Bool
    let isConnectTarget: Bool
    let interaction: CardInteraction

    @State private var dragOffset: CGSize = .zero
    @State private var resizeDelta: CGSize = .zero
    @State private var isHovered = false
    @Environment(\.metrics) private var metrics

    private static let minSize = CGSize(width: 80, height: 44)

    var body: some View {
        let zoom = viewport.zoom
        let frame = card.frame
        let origin = viewport.screen(frame.origin)
        let width = max(Self.minSize.width, frame.width + resizeDelta.width / zoom) * zoom
        let height = max(Self.minSize.height, frame.height + resizeDelta.height / zoom) * zoom

        CardContent(card: card, isEditing: isEditing, toggle: interaction.toggle)
            .frame(width: width, height: height)
            .overlay {
                RoundedRectangle(cornerRadius: metrics.cardCornerRadius * zoom, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: isSelected || isConnectTarget ? 2 : 0)
                    .opacity(isConnectTarget ? 0.5 : 1)
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelected && !isEditing { resizeHandle }
            }
            .contentShape(Rectangle())
            #if os(iOS)
            .hoverEffect(.highlight)
            #else
            .overlay {
                if isHovered && !isSelected {
                    RoundedRectangle(cornerRadius: metrics.cardCornerRadius * zoom, style: .continuous)
                        .strokeBorder(.separator, lineWidth: 1)
                }
            }
            .onHover { isHovered = $0 }
            #endif
            // Select at once; waiting to rule out a double tap made every selection feel slow.
            .onTapGesture(count: 2) { interaction.doubleTap(card) }
            .simultaneousGesture(TapGesture().onEnded { interaction.tap(card) })
            .gesture(moveGesture, including: isEditing ? .subviews : .all)
            .contextMenu { interaction.menu(card) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(card.accessibilityDescription)
            .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            .accessibilityAction(named: "열기") { interaction.doubleTap(card) }
            .offset(x: origin.x + dragOffset.width, y: origin.y + dragOffset.height)
            .shadow(color: .black.opacity(dragOffset == .zero ? 0.08 : 0.18), radius: dragOffset == .zero ? 3 : 12, y: dragOffset == .zero ? 1 : 6)
            .animation(.snappy(duration: 0.15), value: dragOffset == .zero)
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { dragOffset = $0.translation }
            .onEnded { value in
                let zoom = viewport.zoom
                var frame = card.frame
                frame.origin.x += value.translation.width / zoom
                frame.origin.y += value.translation.height / zoom
                dragOffset = .zero
                interaction.moved(card, frame)
            }
    }

    private var resizeHandle: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(Color.accentColor, in: Circle())
            .offset(x: 9, y: 9)
            .frame(width: metrics.minHitTarget, height: metrics.minHitTarget, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { resizeDelta = $0.translation }
                    .onEnded { value in
                        let zoom = viewport.zoom
                        var frame = card.frame
                        frame.size.width = max(Self.minSize.width, frame.width + value.translation.width / zoom)
                        frame.size.height = max(Self.minSize.height, frame.height + value.translation.height / zoom)
                        resizeDelta = .zero
                        interaction.moved(card, frame)
                    }
            )
            .accessibilityLabel("크기 조절")
    }
}

/// Arrows between card edges, with heads.
private struct ArrowsView: View {
    let arrows: [CanvasItem]
    let frames: [UUID: CGRect]
    let viewport: CanvasViewport

    var body: some View {
        Canvas { context, _ in
            for arrow in arrows {
                guard let fromID = arrow.fromID, let toID = arrow.toID,
                      let from = frames[fromID], let to = frames[toID] else { continue }
                let a = viewport.screen(edgePoint(of: from, toward: center(to)))
                let b = viewport.screen(edgePoint(of: to, toward: center(from)))
                var line = Path()
                line.move(to: a)
                line.addLine(to: b)
                let width = max(1.2, 2 * viewport.zoom)
                context.stroke(line, with: .color(.secondary), style: StrokeStyle(lineWidth: width, lineCap: .round))

                let angle = atan2(b.y - a.y, b.x - a.x)
                let size = max(7, 12 * viewport.zoom)
                var head = Path()
                head.move(to: b)
                head.addLine(to: CGPoint(x: b.x - size * cos(angle - .pi / 7), y: b.y - size * sin(angle - .pi / 7)))
                head.addLine(to: CGPoint(x: b.x - size * cos(angle + .pi / 7), y: b.y - size * sin(angle + .pi / 7)))
                head.closeSubpath()
                context.fill(head, with: .color(.secondary))
            }
        }
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    /// Where the line from the middle of `rect` toward `target` leaves the rectangle.
    private func edgePoint(of rect: CGRect, toward target: CGPoint) -> CGPoint {
        let c = center(rect)
        let dx = target.x - c.x, dy = target.y - c.y
        guard dx != 0 || dy != 0 else { return c }
        let sx = dx == 0 ? .infinity : (rect.width / 2) / abs(dx)
        let sy = dy == 0 ? .infinity : (rect.height / 2) / abs(dy)
        let s = min(sx, sy)
        return CGPoint(x: c.x + dx * s, y: c.y + dy * s)
    }
}

/// Faint dot grid that moves with the canvas, so position and zoom are always readable.
struct DotGrid: View {
    let viewport: CanvasViewport

    var body: some View {
        Canvas { context, size in
            var spacing: CGFloat = 32 * viewport.zoom
            while spacing < 14 { spacing *= 2 }
            let start = viewport.screen(.zero)
            let x0 = start.x.truncatingRemainder(dividingBy: spacing) - spacing
            let y0 = start.y.truncatingRemainder(dividingBy: spacing) - spacing
            let dot = max(1, 1.4 * min(viewport.zoom, 1.5))
            var path = Path()
            var y = y0
            while y < size.height + spacing {
                var x = x0
                while x < size.width + spacing {
                    path.addEllipse(in: CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot))
                    x += spacing
                }
                y += spacing
            }
            context.fill(path, with: .color(.secondary.opacity(0.22)))
        }
        .allowsHitTesting(false)
    }
}
