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
///
/// Grape only hit-tests the node's form (a circle of `symbolSize(radius:)`) and keeps node positions
/// private. So we ask Grape along the row to the left of the point (where a label's node must sit),
/// recover the found node's exact centre from the edges of its hit circle, and then check the point
/// against that node's form+label box. Labels are drawn in screen points, so all sizes here are too.
@MainActor
struct GraphHitTester {
    struct Geometry {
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

    /// The node at `point`, with its form+label box.
    func target(at point: CGPoint) -> GraphHitTarget? {
        // 1. The form itself (Grape's own hit circle) always wins.
        if let id = node(at: point), let target = target(for: id, near: point) {
            return target
        }

        // 2. A label: its node sits to the left of the point, roughly on the same row.
        let reach = geometry.values.map { $0.radius + labelGap + $0.labelSize.width + padding }.max() ?? 0
        let rowStep: CGFloat = 8
        let columnStep: CGFloat = 6
        var tried: Set<UUID> = []
        var best: (target: GraphHitTarget, score: CGFloat)?
        for dy in [0, -rowStep, rowStep, -2 * rowStep, 2 * rowStep] {
            var dx: CGFloat = 0
            while dx <= reach {
                let probe = CGPoint(x: point.x - dx, y: point.y + dy)
                dx += columnStep
                guard let id = node(at: probe), tried.insert(id).inserted,
                      let target = target(for: id, near: probe),
                      target.rect.contains(point) else { continue }
                // Prefer the label whose row the point is closest to.
                let score = abs(point.y - target.center.y)
                if best == nil || score < best!.score { best = (target, score) }
            }
        }
        return best?.target
    }

    // MARK: Pieces

    private func node(at point: CGPoint) -> UUID? {
        proxy.node(of: UUID.self, at: point)
    }

    private func target(for id: UUID, near point: CGPoint) -> GraphHitTarget? {
        guard let geo = geometry[id], let center = center(of: id, near: point) else { return nil }
        return GraphHitTarget(id: id, center: center, rect: rect(for: geo, at: center))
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

    /// The centre of `id`'s hit circle: the midpoint of its horizontal chord through `point`,
    /// then the midpoint of its vertical chord through that x.
    private func center(of id: UUID, near point: CGPoint) -> CGPoint? {
        guard let right = reach(of: id, from: point, along: CGVector(dx: 1, dy: 0)),
              let left = reach(of: id, from: point, along: CGVector(dx: -1, dy: 0)) else { return nil }
        let x = point.x + (right - left) / 2
        let column = CGPoint(x: x, y: point.y)
        guard let down = reach(of: id, from: column, along: CGVector(dx: 0, dy: 1)),
              let up = reach(of: id, from: column, along: CGVector(dx: 0, dy: -1)) else { return nil }
        return CGPoint(x: x, y: point.y + (down - up) / 2)
    }

    /// How far from `start` (which is inside `id`'s circle) the circle ends along `direction`.
    private func reach(of id: UUID, from start: CGPoint, along direction: CGVector) -> CGFloat? {
        func inside(_ distance: CGFloat) -> Bool {
            node(at: CGPoint(x: start.x + direction.dx * distance, y: start.y + direction.dy * distance)) == id
        }
        var inner: CGFloat = 0
        var outer: CGFloat = 2
        while inside(outer) {
            inner = outer
            outer *= 2
            if outer > 512 { return nil }
        }
        for _ in 0..<7 {
            let mid = (inner + outer) / 2
            if inside(mid) { inner = mid } else { outer = mid }
        }
        return (inner + outer) / 2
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
