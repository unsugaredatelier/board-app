import SwiftUI
import BoardCore
import BoardData
#if os(iOS)
import UIKit
#endif

/// Cards and arrows drawn over the drawing surface, following its scroll and zoom.
/// Empty areas let touches through to the surface, so scrolling and ink work everywhere else.
///
/// Performance: cards are laid out once per zoom level in a single container, and scrolling only
/// moves that container. A card's body runs again only when its own data, the zoom or its
/// selection changes, not on every scroll frame.
struct CardLayer: View {
    let cards: [CanvasCard]
    let arrows: [CanvasItem]
    let viewport: CanvasViewport
    @Binding var selection: UUID?
    @Binding var editing: UUID?
    @Binding var connectingFrom: UUID?
    let interaction: CardInteraction

    /// Culling works in tiles, so the set of cards on screen changes only when a tile edge is crossed.
    private static let tile: CGFloat = 1024

    var body: some View {
        let offset = viewport.offset
        let frames = Dictionary(cards.map { ($0.id, $0.bounds) }, uniquingKeysWith: { a, _ in a })

        ZStack(alignment: .topLeading) {
            ArrowsView(arrows: arrows, frames: frames, viewport: viewport)
                .allowsHitTesting(false)

            PlacedCards(
                cards: cards,
                zoom: viewport.zoom,
                window: Self.tiledWindow(viewport.visibleWorldRect),
                selection: selection,
                editing: editing,
                connectingFrom: connectingFrom,
                interaction: interaction
            )
            .equatable()
            .offset(x: -offset.x, y: -offset.y)
        }
        // Zero minimums: a card bigger than the screen must not stretch the board, and the window with it.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The visible world area grown by a margin and snapped outward to whole tiles.
    private static func tiledWindow(_ visible: CGRect) -> CGRect {
        let grown = visible.insetBy(dx: -400, dy: -400)
        let minX = (grown.minX / tile).rounded(.down) * tile
        let minY = (grown.minY / tile).rounded(.down) * tile
        let maxX = (grown.maxX / tile).rounded(.up) * tile
        let maxY = (grown.maxY / tile).rounded(.up) * tile
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// All cards in the culled window, laid out at the current zoom in unscrolled coordinates.
private struct PlacedCards: View, Equatable {
    let cards: [CanvasCard]
    let zoom: CGFloat
    let window: CGRect
    let selection: UUID?
    let editing: UUID?
    let connectingFrom: UUID?
    let interaction: CardInteraction

    /// Closures never compare equal, so compare what changes the picture. Card contents are
    /// observed by each card itself and update on their own.
    static func == (a: PlacedCards, b: PlacedCards) -> Bool {
        a.zoom == b.zoom && a.window == b.window && a.selection == b.selection
            && a.editing == b.editing && a.connectingFrom == b.connectingFrom
            && a.cards.map(\.id) == b.cards.map(\.id)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(cards.filter { $0.bounds.intersects(window) || $0.id == editing }.sorted { $0.z < $1.z }) { card in
                PlacedCard(
                    card: card,
                    zoom: zoom,
                    isSelected: selection == card.id,
                    isEditing: editing == card.id,
                    isConnectTarget: connectingFrom != nil && connectingFrom != card.id,
                    interaction: interaction
                )
                .equatable()
                .environment(\.canvasScale, zoom)
            }
        }
        // Zero minimums: a card bigger than the screen must not stretch the board, and the window with it.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// What a card can ask the canvas to do.
struct CardInteraction {
    /// With the place of the tap, in canvas points from the card's corner.
    var tap: (CanvasCard, CGPoint) -> Void
    var toggle: (Board) -> Void
    /// `nil` place: opened without touching a particular spot.
    var doubleTap: (CanvasCard, CGPoint?) -> Void
    /// Makes a document card tall enough for all of its text.
    var expand: (CanvasItem) -> Void
    /// The caret of the document being written, in board coordinates.
    var caretMoved: (CanvasItem, CGRect) -> Void
    var endWriting: (CanvasItem) -> Void
    var moved: (CanvasCard, CGRect) -> Void
    var rotated: (CanvasCard, Double) -> Void
    var menu: (CanvasCard) -> AnyView
    /// The board is being scrolled or pinched.
    var isNavigating: () -> Bool
}

/// Where a selected card and its handles take touches.
enum CardGrip {
    /// Selection and state outlines sit this far outside the card (screen points).
    static let outlineGap: CGFloat = 2
    static let outlineWidth: CGFloat = 1.5

    /// Middle of the rotation handle, above the picture's top edge. The touch area clears the
    /// picture, so moving it by its top edge still works.
    static func rotationGap(_ hitTarget: CGFloat) -> CGFloat { hitTarget / 2 + 8 }

    /// Whether `point` (screen) is on a card drawn at `frame` (screen, unrotated) or on its handles.
    static func contains(_ point: CGPoint, frame: CGRect, rotation: Double, handles: Bool, turns: Bool, hitTarget: CGFloat) -> Bool {
        // Into the card's own upright coordinates.
        let r = -rotation * .pi / 180
        let dx = point.x - frame.midX, dy = point.y - frame.midY
        let p = CGPoint(x: frame.midX + dx * cos(r) - dy * sin(r), y: frame.midY + dx * sin(r) + dy * cos(r))
        if frame.contains(p) { return true }
        guard handles else { return false }
        func handle(_ x: CGFloat, _ y: CGFloat) -> Bool {
            abs(p.x - x) <= hitTarget / 2 && abs(p.y - y) <= hitTarget / 2
        }
        let corner = outlineGap + outlineWidth / 2
        return handle(frame.maxX + corner, frame.maxY + corner)
            || (turns && handle(frame.midX, frame.minY - rotationGap(hitTarget)))
    }
}

/// One card at its place, with drag-to-move and a resize handle when selected.
/// Pictures also get a rotation handle, and keep their proportions when resized.
private struct PlacedCard: View, Equatable {
    let card: CanvasCard
    let zoom: CGFloat
    let isSelected: Bool
    let isEditing: Bool
    let isConnectTarget: Bool
    let interaction: CardInteraction

    static func == (a: PlacedCard, b: PlacedCard) -> Bool {
        a.card.id == b.card.id && a.zoom == b.zoom && a.isSelected == b.isSelected
            && a.isEditing == b.isEditing && a.isConnectTarget == b.isConnectTarget
    }

    @State private var dragOffset: CGSize = .zero
    /// A second finger turned this drag into a pinch; the card stays where it was.
    @State private var dragAbandoned = false
    @State private var resizeDelta: CGSize = .zero
    /// The angle while the rotation handle is being dragged.
    @State private var liveRotation: Double?
    @State private var isHovered = false
    @Environment(\.metrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let minSize = CGSize(width: 80, height: 44)
    private static let outlineGap = CardGrip.outlineGap
    private static let outlineWidth = CardGrip.outlineWidth
    /// With a mouse, a card moves on the first drag. With a finger, dragging scrolls the board
    /// unless the card was selected first, so a board full of pictures can still be moved around.
    private static let movesUnselected = DeviceClass.current == .mac

    /// Only while something is physically lifted does it cast a shadow.
    private var isLifted: Bool { dragOffset != .zero || resizeDelta != .zero }

    var body: some View {
        let frame = resized(by: resizeDelta)
        let rotation = liveRotation ?? card.rotation
        // Unscrolled position; the layer moves all cards together when scrolling.
        let origin = CGPoint(x: (frame.minX + CanvasViewport.half) * zoom,
                             y: (frame.minY + CanvasViewport.half) * zoom)
        let width = frame.width * zoom
        let height = frame.height * zoom
        let radius = metrics.cardCornerRadius * zoom

        CardContent(card: card, isEditing: isEditing, toggle: interaction.toggle,
                    expand: { if case .item(let item) = card { interaction.expand(item) } })
            .frame(width: width, height: height)
            // Hover (pointer): the border strengthens; no highlight, no scaling.
            .overlay {
                if isHovered && !isSelected && !isEditing {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Palette.hairlineStrong, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                stateOutline(radius: radius)
                    .allowsHitTesting(false)
                    .animation(Motion.respecting(reduceMotion, Motion.standard), value: isSelected)
            }
            .contentShape(Rectangle())
            .overlay {
                if let liveRotation { angleLabel(liveRotation) }
            }
            .onHover { hovering in
                withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { isHovered = hovering }
            }
            #if os(macOS)
            .pointerStyle(.grabIdle)
            #endif
            // Select at once; waiting to rule out a double tap made every selection feel slow.
            .onTapGesture(count: 2, coordinateSpace: .local) { interaction.doubleTap(card, onCard($0)) }
            .simultaneousGesture(SpatialTapGesture().onEnded { interaction.tap(card, onCard($0.location)) })
            .modifier(CardMove(isEnabled: !isEditing && (isSelected || Self.movesUnselected),
                               changed: dragged, ended: dropped, cancelled: { dragOffset = .zero; dragAbandoned = false }))
            .contextMenu { interaction.menu(card) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(card.accessibilityDescription)
            .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            .accessibilityAction(named: "열기") { interaction.doubleTap(card, nil) }
            // Also outside the card's gestures and menu: selecting text needs the long press and the double tap.
            .overlay {
                if isEditing, case .item(let item) = card, item.kind == .document {
                    DocumentWriter(item: item, interaction: interaction)
                }
            }
            // Outside the card's own gestures and menu, which only take touches inside its edges:
            // the handles reach past them.
            .overlay(alignment: .bottomTrailing) {
                if isSelected && !isEditing { resizeHandle }
            }
            .overlay(alignment: .top) {
                if isSelected && card.isImage { rotationHandle(height: height) }
            }
            .rotationEffect(.degrees(rotation))
            .scaleEffect(isLifted && !reduceMotion ? 1.015 : 1)
            .shadow(color: isLifted ? Palette.lifted : .clear, radius: isLifted ? 24 : 0, y: isLifted ? 8 : 0)
            .animation(Motion.respecting(reduceMotion, Motion.lift), value: isLifted)
            .offset(x: origin.x + dragOffset.width, y: origin.y + dragOffset.height)
    }

    /// The card's frame after dragging the resize handle by `translation` (screen points).
    private func resized(by translation: CGSize) -> CGRect {
        let frame = card.frame
        let delta = CGSize(width: translation.width / zoom, height: translation.height / zoom)
        if card.isImage {
            return delta == .zero ? frame : ImageGeometry.resized(frame, rotation: card.rotation, translation: delta)
        }
        return CGRect(x: frame.minX, y: frame.minY,
                      width: max(Self.minSize.width, frame.width + delta.width),
                      height: max(Self.minSize.height, frame.height + delta.height))
    }

    private func onCard(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x / zoom, y: point.y / zoom) }

    /// Selected: accent. Editing: ink. Connect target: dashed accent. All 1.5pt, 2pt outside the card.
    @ViewBuilder
    private func stateOutline(radius: CGFloat) -> some View {
        let inset = -(Self.outlineGap + Self.outlineWidth)
        let shape = RoundedRectangle(cornerRadius: radius + Self.outlineGap + Self.outlineWidth, style: .continuous)
        if isEditing {
            shape.strokeBorder(Palette.ink, lineWidth: Self.outlineWidth).padding(inset)
        } else if isSelected {
            shape.strokeBorder(Palette.accent, lineWidth: Self.outlineWidth).padding(inset)
                .transition(.opacity)
        } else if isConnectTarget {
            shape.strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: Self.outlineWidth, dash: [4, 3]))
                .padding(inset)
        }
    }

    private func dragged(_ translation: CGSize) {
        if interaction.isNavigating() { dragAbandoned = true }
        dragOffset = dragAbandoned ? .zero : translation
    }

    private func dropped(_ translation: CGSize) {
        let abandoned = dragAbandoned
        dragOffset = .zero
        dragAbandoned = false
        guard !abandoned else { return }
        var frame = card.frame
        frame.origin.x += translation.width / zoom
        frame.origin.y += translation.height / zoom
        interaction.moved(card, frame)
    }

    /// An 8pt square on the selection outline's corner; the touch area stays `minHitTarget`.
    private var resizeHandle: some View {
        let corner = Self.outlineGap + Self.outlineWidth / 2
        return Rectangle()
            .fill(Palette.surface)
            .overlay { Rectangle().strokeBorder(Palette.accent, lineWidth: Self.outlineWidth) }
            .frame(width: 8, height: 8)
            .frame(width: metrics.minHitTarget, height: metrics.minHitTarget, alignment: .center)
            .contentShape(Rectangle())
            // Centre the handle (and its touch area) on the outline's bottom-right corner.
            .offset(x: metrics.minHitTarget / 2 + corner, y: metrics.minHitTarget / 2 + corner)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { resizeDelta = $0.translation }
                    .onEnded { value in
                        let frame = resized(by: value.translation)
                        resizeDelta = .zero
                        interaction.moved(card, frame)
                    }
            )
            .accessibilityLabel("크기 조절")
    }

    private var rotationHandleGap: CGFloat { CardGrip.rotationGap(metrics.minHitTarget) }

    /// A round handle on a short stem over the top edge; drag it around the picture.
    private func rotationHandle(height: CGFloat) -> some View {
        let gap = rotationHandleGap
        return Circle()
            .fill(Palette.surface)
            .overlay { Circle().strokeBorder(Palette.accent, lineWidth: Self.outlineWidth) }
            .frame(width: 10, height: 10)
            .frame(width: metrics.minHitTarget, height: metrics.minHitTarget)
            .contentShape(Rectangle())
            .background(alignment: .top) {
                Rectangle().fill(Palette.accent)
                    .frame(width: Self.outlineWidth, height: gap - 5 - Self.outlineGap)
                    .offset(y: metrics.minHitTarget / 2 + 5)
                    .allowsHitTesting(false)
            }
            .offset(y: -gap - metrics.minHitTarget / 2)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { liveRotation = turned(by: $0.translation, height: height) }
                    .onEnded { value in
                        let degrees = turned(by: value.translation, height: height)
                        liveRotation = nil
                        interaction.rotated(card, degrees)
                    }
            )
            .help("돌리기")
            .accessibilityLabel("회전")
    }

    private func turned(by translation: CGSize, height: CGFloat) -> Double {
        ImageGeometry.rotated(from: card.rotation, radius: height / 2 + rotationHandleGap, translation: translation)
    }

    /// The angle, upright in the middle of the picture while it turns.
    private func angleLabel(_ degrees: Double) -> some View {
        Text("\(Int(degrees.rounded()))°")
            .typed(.meta)
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
            .fixedSize()
            .padding(.horizontal, metrics.spacing.s)
            .padding(.vertical, metrics.spacing.xs)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .rotationEffect(.degrees(-degrees))
            .allowsHitTesting(false)
    }
}

/// Drag to move a card, with translations in screen points.
private struct CardMove: ViewModifier {
    let isEnabled: Bool
    let changed: (CGSize) -> Void
    let ended: (CGSize) -> Void
    let cancelled: () -> Void

    func body(content: Content) -> some View {
        #if os(iOS)
        content.gesture(OneFingerPan(isEnabled: isEnabled, changed: changed, ended: ended, cancelled: cancelled))
        #else
        content.gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { changed($0.translation) }
                .onEnded { ended($0.translation) },
            including: isEnabled ? .all : .subviews
        )
        #endif
    }
}

#if os(iOS)
/// A SwiftUI drag also follows the first finger of a pinch, which nudged the selected card a few
/// points every time the board was zoomed over it. This one gives up as soon as a second finger lands.
private struct OneFingerPan: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let changed: (CGSize) -> Void
    let ended: (CGSize) -> Void
    let cancelled: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other is UIPinchGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.isEnabled != isEnabled { pan.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        // In the window, so neither the card's rotation nor its own movement changes the reading.
        let moved = pan.translation(in: pan.view?.window)
        let translation = CGSize(width: moved.x, height: moved.y)
        switch pan.state {
        case .began, .changed: changed(translation)
        case .ended: ended(translation)
        case .cancelled, .failed: cancelled()
        default: break
        }
    }
}
#endif

/// Arrows between card edges: 1pt graphite line, round caps, open chevron head.
private struct ArrowsView: View {
    let arrows: [CanvasItem]
    let frames: [UUID: CGRect]
    let viewport: CanvasViewport

    /// Chevron arm angle from the line.
    private static let headAngle: CGFloat = 28 * .pi / 180

    var body: some View {
        Canvas { context, _ in
            let width = max(1, viewport.zoom)
            let arm = max(5, 7 * viewport.zoom)
            let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
            for arrow in arrows {
                guard let fromID = arrow.fromID, let toID = arrow.toID,
                      let from = frames[fromID], let to = frames[toID] else { continue }
                let a = viewport.screen(edgePoint(of: from, toward: center(to)))
                let b = viewport.screen(edgePoint(of: to, toward: center(from)))
                var line = Path()
                line.move(to: a)
                line.addLine(to: b)

                let angle = atan2(b.y - a.y, b.x - a.x)
                line.move(to: CGPoint(x: b.x - arm * cos(angle - Self.headAngle), y: b.y - arm * sin(angle - Self.headAngle)))
                line.addLine(to: b)
                line.addLine(to: CGPoint(x: b.x - arm * cos(angle + Self.headAngle), y: b.y - arm * sin(angle + Self.headAngle)))
                context.stroke(line, with: .color(Palette.ink2), style: style)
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

/// The paper's grid, moving with the canvas so position and zoom are always readable:
/// minor dots every 24pt, a "+" every 96pt and a registration mark at the origin.
struct DotGrid: View {
    let viewport: CanvasViewport
    @Environment(\.displayScale) private var displayScale

    private static let minor: CGFloat = 24
    private static let major: CGFloat = 96

    var body: some View {
        Canvas { context, size in
            let zoom = viewport.zoom
            guard zoom > 0 else { return }
            let pixel = 1 / max(displayScale, 1)
            let topLeft = viewport.world(.zero)
            let bottomRight = viewport.world(CGPoint(x: size.width, y: size.height))

            // Minor dots, skipped where a major cross sits, hidden when too dense.
            if Self.minor * zoom >= 10 {
                let dot = max(0.8, 1.0 * min(zoom, 1.25))
                var dots = Path()
                var i = Int((topLeft.x / Self.minor).rounded(.down))
                let iEnd = Int((bottomRight.x / Self.minor).rounded(.up))
                let jStart = Int((topLeft.y / Self.minor).rounded(.down))
                let jEnd = Int((bottomRight.y / Self.minor).rounded(.up))
                while i <= iEnd {
                    var j = jStart
                    while j <= jEnd {
                        if i % 4 != 0 || j % 4 != 0 {
                            let p = viewport.screen(CGPoint(x: CGFloat(i) * Self.minor, y: CGFloat(j) * Self.minor))
                            dots.addRect(CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot))
                        }
                        j += 1
                    }
                    i += 1
                }
                context.fill(dots, with: .color(Palette.dot))
            }

            // Major crosses.
            if zoom >= 0.25 {
                let arm: CGFloat = 2.5
                var crosses = Path()
                var i = Int((topLeft.x / Self.major).rounded(.down))
                let iEnd = Int((bottomRight.x / Self.major).rounded(.up))
                let jStart = Int((topLeft.y / Self.major).rounded(.down))
                let jEnd = Int((bottomRight.y / Self.major).rounded(.up))
                while i <= iEnd {
                    var j = jStart
                    while j <= jEnd {
                        if i != 0 || j != 0 {
                            let p = viewport.screen(CGPoint(x: CGFloat(i) * Self.major, y: CGFloat(j) * Self.major))
                            crosses.move(to: CGPoint(x: p.x - arm, y: p.y))
                            crosses.addLine(to: CGPoint(x: p.x + arm, y: p.y))
                            crosses.move(to: CGPoint(x: p.x, y: p.y - arm))
                            crosses.addLine(to: CGPoint(x: p.x, y: p.y + arm))
                        }
                        j += 1
                    }
                    i += 1
                }
                context.stroke(crosses, with: .color(Palette.cross), lineWidth: pixel)
            }

            // Origin: a quiet registration mark.
            let o = viewport.screen(.zero)
            var mark = Path()
            mark.move(to: CGPoint(x: o.x - 4.5, y: o.y))
            mark.addLine(to: CGPoint(x: o.x + 4.5, y: o.y))
            mark.move(to: CGPoint(x: o.x, y: o.y - 4.5))
            mark.addLine(to: CGPoint(x: o.x, y: o.y + 4.5))
            context.stroke(mark, with: .color(Palette.ink.opacity(0.3)), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}
