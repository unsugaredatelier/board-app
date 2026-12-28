import SwiftUI
import Grape
import BoardCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The tappable area of one graph node: its form plus its label, padded to the minimum hit target.
struct GraphHitTarget: Equatable {
    let id: UUID
    /// Node centre in the graph overlay's coordinates.
    let center: CGPoint
    /// Form + label + padding, in the graph overlay's coordinates. Also the hover highlight.
    let rect: CGRect
}

/// Finds which node a point in the graph overlay belongs to, counting the label as part of the node.
/// Labels are drawn in screen points, so all sizes here are too.
@MainActor
struct GraphHitTester {
    struct Geometry {
        /// The node's place in the layout's coordinates.
        let place: GraphLayout.Point
        /// Drawn radius of the form.
        let radius: CGFloat
        let labelSize: CGSize
    }

    let proxy: GraphProxy
    let geometry: [UUID: Geometry]
    /// Smallest width and height of a target (44 on touch, 22 on Mac).
    let minHit: CGFloat
    /// Gap between form and label, as passed to `.annotation(offset:)` beyond the radius.
    let labelGap: CGFloat

    private var padding: CGFloat { minHit >= 44 ? 6 : 3 }

    /// The node at `point`, with its form+label box. Where boxes overlap, the form or label
    /// closest to the point wins.
    func target(at point: CGPoint) -> GraphHitTarget? {
        let transform = proxy.finalTransform
        var best: (target: GraphHitTarget, distance: CGFloat)?
        for (id, geo) in geometry {
            let spot = transform.apply(to: SIMD2(geo.place.x, geo.place.y))
            let center = CGPoint(x: spot.x, y: spot.y)
            let rect = rect(for: geo, at: center)
            guard rect.contains(point) else { continue }
            let right = center.x + geo.radius + labelGap + geo.labelSize.width
            let dx = max(0, center.x - geo.radius - point.x, point.x - right)
            let distance = hypot(dx, point.y - center.y)
            if best == nil || distance < best!.distance {
                best = (GraphHitTarget(id: id, center: center, rect: rect), distance)
            }
        }
        return best?.target
    }

    /// Form + gap + label, padded, at least `minHit` in both directions.
    private func rect(for geo: Geometry, at center: CGPoint) -> CGRect {
        let left = center.x - geo.radius - padding
        let right = center.x + geo.radius + labelGap + geo.labelSize.width + padding
        var rect = CGRect(x: left, y: center.y, width: right - left, height: 0)
        let halfHeight = max(max(geo.radius, geo.labelSize.height / 2) + padding, minHit / 2)
        rect = rect.insetBy(dx: 0, dy: -halfHeight)
        if rect.width < minHit {
            rect = rect.insetBy(dx: -(minHit - rect.width) / 2, dy: 0)
        }
        return rect
    }
}

/// Size of a one-line node label as the graph draws it (system font, `caption` role, 2pt side padding).
enum GraphLabelMetrics {
    @MainActor private static var cache: [String: CGSize] = [:]

    @MainActor static func size(of title: String, fontSize: CGFloat) -> CGSize {
        let key = "\(fontSize)|\(title)"
        if let size = cache[key] { return size }
        #if canImport(UIKit)
        let font = UIFont.systemFont(ofSize: fontSize)
        let lineHeight = font.lineHeight
        #else
        let font = NSFont.systemFont(ofSize: fontSize)
        let lineHeight = font.ascender - font.descender + font.leading
        #endif
        let width = (title as NSString).size(withAttributes: [.font: font]).width
        let size = CGSize(width: ceil(width) + 4, height: ceil(lineHeight))
        if cache.count > 2_000 { cache.removeAll() }
        cache[key] = size
        return size
    }
}

/// Drag on a node (form or label) moves it, and it stays where it is dropped; drag elsewhere pans.
/// Mirrors Grape's own drag gesture, but uses `GraphHitTester` and keeps the grab offset so a node picked up by its label doesn't jump.
struct GraphNodeDrag: ViewModifier {
    let proxy: GraphProxy
    let tester: GraphHitTester
    var onStart: () -> Void
    /// The dropped node and its new place in the layout's coordinates.
    var onDrop: (UUID, GraphLayout.Point) -> Void

    private enum DragState {
        case node(UUID, offset: CGSize)
        case background(CGPoint)
    }

    @State private var state: DragState?

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .local)
                .onChanged(changed)
                .onEnded(ended)
        )
    }

    private func changed(_ value: DragGesture.Value) {
        switch state {
        case nil:
            onStart()
            if let target = tester.target(at: value.startLocation) {
                let offset = CGSize(width: value.startLocation.x - target.center.x,
                                    height: value.startLocation.y - target.center.y)
                state = .node(target.id, offset: offset)
                fix(target.id, at: value.location, offset: offset)
            } else {
                state = .background(value.location)
            }
        case .node(let id, let offset):
            fix(id, at: value.location, offset: offset)
        case .background(let last):
            pan(from: last, to: value.location)
            state = .background(value.location)
        }
    }

    private func ended(_ value: DragGesture.Value) {
        switch state {
        case .node(let id, let offset):
            fix(id, at: value.location, offset: offset)
            let center = SIMD2(Double(value.location.x - offset.width), Double(value.location.y - offset.height))
            let point = proxy.finalTransform.invert(center)
            onDrop(id, GraphLayout.Point(x: point.x, y: point.y))
        case .background(let last):
            pan(from: last, to: value.location)
        case nil:
            break
        }
        state = nil
    }

    private func fix(_ id: UUID, at location: CGPoint, offset: CGSize) {
        proxy.setNodeFixation(nodeID: id,
                              fixation: CGPoint(x: location.x - offset.width, y: location.y - offset.height))
    }

    private func pan(from: CGPoint, to: CGPoint) {
        proxy.modelTransform.translate += SIMD2(Double(to.x - from.x), Double(to.y - from.y))
    }
}
