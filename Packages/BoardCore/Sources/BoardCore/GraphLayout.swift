import Foundation

/// Places the graph's nodes so that unrelated lines don't cross each other and don't run
/// underneath another board's name.
///
/// Each connected group is laid out on its own: a radial tree to start from, then many small
/// seeded moves that keep whatever lowers the cost (crossings and covered names cost the most, long
/// lines and sprawl a little). The groups are then packed side by side as separate rectangles, so
/// lines of different groups can never meet. The same input always gives the same picture.
///
/// A tree can always be drawn without conflicts. When boards also link across the tree there may be
/// no such drawing; then the one with the fewest conflicts wins.
public enum GraphLayout {
    public struct Point: Hashable, Sendable {
        public var x: Double
        public var y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    /// A node as drawn: a form of `radius` around its position, with a one-line label to its right.
    public struct Node: Hashable, Sendable {
        public let id: UUID
        public let radius: Double
        public let labelWidth: Double
        public let labelHeight: Double
        public init(id: UUID, radius: Double, labelWidth: Double, labelHeight: Double) {
            self.id = id; self.radius = radius; self.labelWidth = labelWidth; self.labelHeight = labelHeight
        }
    }

    /// Space between a node's form and its label.
    public static let labelGap: Double = 4
    /// Space between two groups that aren't connected.
    static let groupGap: Double = 34

    /// Positions around (0, 0). `aspect` is the width / height the whole drawing should tend to.
    /// Stops early, with unfinished positions, when the surrounding task is cancelled.
    public static func positions(nodes: [Node], links: [BoardLink], aspect: Double) -> [UUID: Point] {
        guard !nodes.isEmpty else { return [:] }
        // Queries have no stable order; ids do.
        let nodes = nodes.sorted { $0.id.uuidString < $1.id.uuidString }
        let index = Dictionary(nodes.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })

        // One line per pair, however many ways the two boards are linked.
        var edges: [Edge] = []
        var hasParent = [Bool](repeating: false, count: nodes.count)
        for link in links {
            guard let a = index[link.from], let b = index[link.to], a != b else { continue }
            edges.append(Edge(a: min(a, b), b: max(a, b)))
            if link.kind == .hierarchy { hasParent[b] = true }
        }
        edges = Set(edges).sorted { ($0.a, $0.b) < ($1.a, $1.b) }

        var result: [UUID: Point] = [:]
        var groups: [Group] = []
        for members in connectedGroups(count: nodes.count, edges: edges) {
            let local = Dictionary(uniqueKeysWithValues: members.enumerated().map { ($0.element, $0.offset) })
            var solver = GraphGroupSolver(
                nodes: members.map { nodes[$0] },
                isRoot: members.map { !hasParent[$0] },
                edges: edges.compactMap { edge in
                    guard let a = local[edge.a], let b = local[edge.b] else { return nil }
                    return Edge(a: a, b: b)
                },
                aspect: aspect
            )
            groups.append(Group(members: members, points: solver.solve(), boxes: solver.boxes))
        }

        let origins = pack(groups, aspect: aspect)
        let width = zip(groups, origins).map { $0.width + $1.x }.max() ?? 0
        let height = zip(groups, origins).map { $0.height + $1.y }.max() ?? 0
        for (group, origin) in zip(groups, origins) {
            for (member, point) in zip(group.members, group.points) {
                result[nodes[member].id] = Point(x: point.x - group.left + origin.x - width / 2,
                                                 y: point.y - group.top + origin.y - height / 2)
            }
        }
        return result
    }

    // MARK: Groups

    struct Edge: Hashable {
        let a: Int
        let b: Int
    }

    /// Form and label together, relative to the node's position.
    struct Box {
        let left: Double
        let right: Double
        let top: Double
        let bottom: Double

        init(_ node: Node) {
            let half = max(node.radius, node.labelHeight / 2)
            left = -node.radius
            right = node.radius + GraphLayout.labelGap + node.labelWidth
            top = -half
            bottom = half
        }
    }

    private struct Group {
        let members: [Int]
        let points: [Point]
        let left: Double
        let top: Double
        let width: Double
        let height: Double

        init(members: [Int], points: [Point], boxes: [Box]) {
            self.members = members
            self.points = points
            let both = Array(zip(points, boxes))
            left = both.map { $0.x + $1.left }.min() ?? 0
            top = both.map { $0.y + $1.top }.min() ?? 0
            width = (both.map { $0.x + $1.right }.max() ?? 0) - left
            height = (both.map { $0.y + $1.bottom }.max() ?? 0) - top
        }
    }

    private static func connectedGroups(count: Int, edges: [Edge]) -> [[Int]] {
        var parent = Array(0..<count)
        func find(_ start: Int) -> Int {
            var i = start
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        for edge in edges { parent[find(edge.a)] = find(edge.b) }
        var order: [Int] = []
        var members: [Int: [Int]] = [:]
        for i in 0..<count {
            let root = find(i)
            if members[root] == nil { order.append(root) }
            members[root, default: []].append(i)
        }
        return order.compactMap { members[$0] }
    }

    /// Top-left corners, in the order of `groups`: largest first, each where the drawing grows least.
    private static func pack(_ groups: [Group], aspect: Double) -> [Point] {
        var origins = [Point](repeating: Point(x: 0, y: 0), count: groups.count)
        let order = groups.indices.sorted {
            let a = groups[$0].width * groups[$0].height, b = groups[$1].width * groups[$1].height
            return a == b ? $0 < $1 : a > b
        }
        var placed: [(x: Double, y: Double, right: Double, bottom: Double)] = []
        var width = 0.0
        var height = 0.0
        for i in order {
            let w = groups[i].width + groupGap
            let h = groups[i].height + groupGap
            var best: (size: Double, middle: Double, x: Double, y: Double)?
            for x in [0] + placed.map(\.right) {
                let y = placed.filter { $0.x < x + w && x < $0.right }.map(\.bottom).max() ?? 0
                let size = max(max(width, x + w), max(height, y + h) * aspect)
                let middle = y + h / 2
                if best == nil || (size, middle, x) < (best!.size, best!.middle, best!.x) {
                    best = (size, middle, x, y)
                }
            }
            guard let best else { continue }
            origins[i] = Point(x: best.x, y: best.y)
            placed.append((best.x, best.y, best.x + w, best.y + h))
            width = max(width, best.x + w)
            height = max(height, best.y + h)
        }
        return origins
    }
}

/// Lays out one connected group.
struct GraphGroupSolver {
    typealias Point = GraphLayout.Point
    typealias Edge = GraphLayout.Edge

    /// Line length to aim for, between the rims of two nodes.
    private static let idealLength = 64.0
    /// Clear space kept around a name, from other names and from lines.
    private static let boxPadding = 5.0
    private static let edgePadding = 3.0

    let nodes: [GraphLayout.Node]
    let edges: [Edge]
    let boxes: [GraphLayout.Box]
    /// Edges at each node.
    private let incident: [[Int]]
    private let tree: Tree
    /// Pulls towards the middle, stronger along the short side of the screen.
    private let pullX: Double
    private let pullY: Double

    // Scratch space for `cost`.
    private var stamps: [Int]
    private var stamp = 0
    private var touched: [Int] = []

    private struct Tree {
        var root = 0
        var parent: [Int]
        var children: [[Int]]
        /// Parents before children.
        var order: [Int] = []
    }

    struct Cost {
        var value = 0.0
        /// Crossings, covered names and names on top of each other.
        var conflicts = 0
    }

    init(nodes: [GraphLayout.Node], isRoot: [Bool], edges: [Edge], aspect: Double) {
        self.nodes = nodes
        self.edges = edges
        boxes = nodes.map(GraphLayout.Box.init)
        var incident = [[Int]](repeating: [], count: nodes.count)
        for (i, edge) in edges.enumerated() {
            incident[edge.a].append(i)
            incident[edge.b].append(i)
        }
        self.incident = incident
        pullX = 1 / aspect.squareRoot()
        pullY = aspect.squareRoot()
        stamps = [Int](repeating: 0, count: edges.count)

        // Breadth-first from the top board with the most links.
        func rank(_ i: Int) -> Int { (isRoot[i] ? 1_000_000 : 0) + incident[i].count }
        var tree = Tree(parent: [Int](repeating: -1, count: nodes.count),
                        children: [[Int]](repeating: [], count: nodes.count))
        for i in nodes.indices where rank(i) > rank(tree.root) { tree.root = i }
        var visited = [Bool](repeating: false, count: nodes.count)
        visited[tree.root] = true
        tree.order = [tree.root]
        var next = 0
        while next < tree.order.count {
            let node = tree.order[next]
            next += 1
            for e in incident[node] {
                let other = edges[e].a == node ? edges[e].b : edges[e].a
                guard !visited[other] else { continue }
                visited[other] = true
                tree.parent[other] = node
                tree.children[node].append(other)
                tree.order.append(other)
            }
        }
        self.tree = tree
    }

    mutating func solve() -> [Point] {
        let count = nodes.count
        guard count > 1 else { return [Point](repeating: Point(x: 0, y: 0), count: count) }
        var random = SeededRandom(seed: UInt32(truncatingIfNeeded: count * 7919 + edges.count))
        // Bounded, so hundreds of boards still take about a second.
        let steps = min(250 * count, 2_400_000 / (count + edges.count))
        var best: (points: [Point], cost: Cost)?
        for attempt in 0..<4 {
            let scale = (count > 60 ? 1.7 : 1) + 0.35 * Double(attempt)
            let result = relax(radial(scale: scale), steps: steps, heat: 60, random: &random)
            if best == nil || Self.isBetter(result.cost, than: best!.cost) { best = result }
            if best!.cost.conflicts == 0 || Task.isCancelled { return best!.points }
        }
        // Less pretty, but never in conflict for a tree.
        let result = relax(outline(), steps: steps / 4, heat: 0, random: &random)
        if Self.isBetter(result.cost, than: best!.cost) { best = result }
        return best!.points
    }

    private static func isBetter(_ a: Cost, than b: Cost) -> Bool {
        a.conflicts != b.conflicts ? a.conflicts < b.conflicts : a.value < b.value - 1e-6
    }

    // MARK: Starting positions

    /// Children around their parent, each in a wedge as wide as its number of leaves.
    private func radial(scale: Double) -> [Point] {
        var leaves = [Double](repeating: 0, count: nodes.count)
        for node in tree.order.reversed() {
            if leaves[node] == 0 { leaves[node] = 1 }
            if tree.parent[node] >= 0 { leaves[tree.parent[node]] += leaves[node] }
        }
        var points = [Point](repeating: Point(x: 0, y: 0), count: nodes.count)
        var start = [Double](repeating: Double.pi / 4, count: nodes.count)
        var span = [Double](repeating: 2 * Double.pi, count: nodes.count)
        var depth = [Double](repeating: 0, count: nodes.count)
        for node in tree.order {
            var angle = start[node]
            for child in tree.children[node] {
                // A parent's leaf count is the sum of its children's.
                span[child] = span[node] * leaves[child] / leaves[node]
                start[child] = angle
                depth[child] = depth[node] + 1
                let middle = angle + span[child] / 2
                let radius = depth[child] * Self.idealLength * 1.3 * scale
                // Labels are wide, so the rings are too.
                points[child] = Point(x: 1.3 * radius * cos(middle), y: radius * sin(middle))
                angle += span[child]
            }
        }
        return points
    }

    /// One node per row, like an indented list. Earlier children sit further right, so the lines to
    /// later ones pass to their left: a tree drawn this way has no conflicts at all.
    func outline() -> [Point] {
        var points = [Point](repeating: Point(x: 0, y: 0), count: nodes.count)
        var bottom = 0.0
        var stack = [tree.root]
        while let node = stack.popLast() {
            points[node].y = bottom + 2 * Self.boxPadding + 1 - boxes[node].top
            bottom = points[node].y + boxes[node].bottom
            let children = tree.children[node]
            var x = points[node].x + nodes[node].radius + 14
            for child in children.reversed() {
                x += nodes[child].radius + Self.edgePadding + 1
                points[child].x = x
                stack.append(child)
            }
        }
        return points
    }

    // MARK: Improving

    /// Moves nodes and branches at random; keeps improvements, and early on some setbacks too.
    private mutating func relax(_ start: [Point], steps: Int, heat: Double,
                                random: inout SeededRandom) -> (points: [Point], cost: Cost) {
        let count = nodes.count
        var branch = [[Int]](repeating: [], count: count)
        for node in tree.order.reversed() {
            branch[node].append(node)
            if tree.parent[node] >= 0 { branch[tree.parent[node]] += branch[node] }
        }
        var points = start
        var moving = [Bool](repeating: true, count: count)
        var cost = self.cost(of: Array(0..<count), moving: moving, at: points)
        moving = [Bool](repeating: false, count: count)
        var best = (points: points, cost: cost)
        var before: [Point] = []

        for step in 0..<steps {
            if step % 256 == 0, Task.isCancelled { break }
            let left = 1 - Double(step) / Double(steps)
            let temperature = heat * left * left + 0.01
            let reach = 6 + 70 * left
            let node = min(count - 1, Int(random.next() * Double(count)))
            let kind = random.next()
            let parent = tree.parent[node]
            let turns = kind > 0.8 && parent >= 0
            let set = turns || (kind < 0.45 && parent >= 0) ? branch[node] : [node]

            for i in set { moving[i] = true }
            let old = self.cost(of: set, moving: moving, at: points)
            before.removeAll(keepingCapacity: true)
            for i in set { before.append(points[i]) }
            if turns {
                let angle = (random.next() - 0.5) * (0.4 + 2 * Double.pi * left)
                let c = cos(angle), s = sin(angle)
                let center = points[parent]
                for i in set {
                    let x = points[i].x - center.x, y = points[i].y - center.y
                    points[i] = Point(x: center.x + x * c - y * s, y: center.y + x * s + y * c)
                }
            } else {
                let dx = (random.next() - 0.5) * 2 * reach
                let dy = (random.next() - 0.5) * 2 * reach
                for i in set {
                    points[i].x += dx
                    points[i].y += dy
                }
            }
            let new = self.cost(of: set, moving: moving, at: points)
            for i in set { moving[i] = false }

            if new.value <= old.value || random.next() < exp((old.value - new.value) / temperature) {
                cost.value += new.value - old.value
                cost.conflicts += new.conflicts - old.conflicts
                if Self.isBetter(cost, than: best.cost) { best = (points, cost) }
            } else {
                for (k, i) in set.enumerated() { points[i] = before[k] }
            }
        }
        return best
    }

    // MARK: Cost

    /// Everything that depends on where the nodes in `set` are. `moving` marks the same nodes.
    private mutating func cost(of set: [Int], moving: [Bool], at points: [Point]) -> Cost {
        var cost = Cost()
        stamp += 1
        touched.removeAll(keepingCapacity: true)
        for i in set {
            for e in incident[i] where stamps[e] != stamp {
                stamps[e] = stamp
                touched.append(e)
            }
        }
        for e in touched {
            addShape(of: e, at: points, to: &cost)
            for other in edges.indices where other != e && (stamps[other] != stamp || other > e) {
                addMeeting(e, other, at: points, to: &cost)
            }
            for node in nodes.indices { addCover(of: node, by: e, at: points, to: &cost) }
        }
        for i in set {
            for j in nodes.indices where j != i && (!moving[j] || j > i) {
                addOverlap(i, j, at: points, to: &cost)
            }
            for e in edges.indices where stamps[e] != stamp { addCover(of: i, by: e, at: points, to: &cost) }
            let x = (points[i].x + (boxes[i].left + boxes[i].right) / 2) * pullX
            let y = points[i].y * pullY
            cost.value += 0.14 * (x * x + y * y).squareRoot()
        }
        return cost
    }

    /// A line of the right length that doesn't run along its own two names.
    private func addShape(of e: Int, at points: [Point], to cost: inout Cost) {
        let edge = edges[e]
        let a = points[edge.a], b = points[edge.b]
        let length = ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
        let ideal = Self.idealLength + nodes[edge.a].radius + nodes[edge.b].radius
        let off = (length - ideal) / ideal
        cost.value += 40 * off * off
        cost.value += 3 * ownLabel(edge.a, a, b, at: points)
        cost.value += 3 * ownLabel(edge.b, a, b, at: points)
    }

    private func ownLabel(_ node: Int, _ a: Point, _ b: Point, at points: [Point]) -> Double {
        let p = points[node], box = boxes[node]
        return Self.lengthInside(a, b, left: p.x + nodes[node].radius + GraphLayout.labelGap, right: p.x + box.right,
                                 top: p.y + box.top, bottom: p.y + box.bottom)
    }

    /// Two lines: crossing, or leaving a shared node in nearly the same direction.
    private func addMeeting(_ e: Int, _ f: Int, at points: [Point], to cost: inout Cost) {
        let a = edges[e].a, b = edges[e].b, c = edges[f].a, d = edges[f].b
        let shared: Int, u: Int, v: Int
        if a == c { (shared, u, v) = (a, b, d) }
        else if a == d { (shared, u, v) = (a, b, c) }
        else if b == c { (shared, u, v) = (b, a, d) }
        else if b == d { (shared, u, v) = (b, a, c) }
        else {
            if Self.cross(points[a], points[b], points[c], points[d]) {
                cost.value += 1000
                cost.conflicts += 1
            }
            return
        }
        let o = points[shared]
        let x1 = points[u].x - o.x, y1 = points[u].y - o.y
        let x2 = points[v].x - o.x, y2 = points[v].y - o.y
        let dot = x1 * x2 + y1 * y2
        guard dot > 0 else { return }
        let cosine = dot / (((x1 * x1 + y1 * y1) * (x2 * x2 + y2 * y2)).squareRoot() + 1e-9)
        guard cosine > 0.94 else { return }
        cost.value += (cosine - 0.94) / 0.06 * 150
        if cosine > 0.998 { cost.conflicts += 1 }
    }

    /// A line running under a name it has nothing to do with.
    private func addCover(of node: Int, by e: Int, at points: [Point], to cost: inout Cost) {
        let edge = edges[e]
        guard node != edge.a, node != edge.b else { return }
        let p = points[node], box = boxes[node], pad = Self.edgePadding
        let length = Self.lengthInside(points[edge.a], points[edge.b],
                                       left: p.x + box.left - pad, right: p.x + box.right + pad,
                                       top: p.y + box.top - pad, bottom: p.y + box.bottom + pad)
        guard length > 0 else { return }
        cost.value += 400 + length
        cost.conflicts += 1
    }

    /// Two names on top of each other.
    private func addOverlap(_ i: Int, _ j: Int, at points: [Point], to cost: inout Cost) {
        let p = points[i], q = points[j], a = boxes[i], b = boxes[j], pad = 2 * Self.boxPadding
        let height = min(p.y + a.bottom, q.y + b.bottom) - max(p.y + a.top, q.y + b.top) + pad
        guard height > 0 else { return }
        let width = min(p.x + a.right, q.x + b.right) - max(p.x + a.left, q.x + b.left) + pad
        guard width > 0 else { return }
        cost.value += 400 + 20 * min(width, height)
        cost.conflicts += 1
    }

    // MARK: Geometry

    static func cross(_ a: Point, _ b: Point, _ c: Point, _ d: Point) -> Bool {
        if max(a.x, b.x) < min(c.x, d.x) || max(c.x, d.x) < min(a.x, b.x) { return false }
        if max(a.y, b.y) < min(c.y, d.y) || max(c.y, d.y) < min(a.y, b.y) { return false }
        func side(_ p: Point, _ q: Point, _ r: Point) -> Bool {
            (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) > 0
        }
        return side(a, b, c) != side(a, b, d) && side(c, d, a) != side(c, d, b)
    }

    /// How much of the line a–b lies inside the rectangle.
    static func lengthInside(_ a: Point, _ b: Point, left: Double, right: Double, top: Double, bottom: Double) -> Double {
        if max(a.x, b.x) < left || min(a.x, b.x) > right || max(a.y, b.y) < top || min(a.y, b.y) > bottom { return 0 }
        let dx = b.x - a.x, dy = b.y - a.y
        var enter = 0.0
        var leave = 1.0
        /// Clips to one side; false when nothing is left.
        func clip(_ p: Double, _ q: Double) -> Bool {
            if p == 0 { return q >= 0 }
            if p < 0 { enter = max(enter, q / p) } else { leave = min(leave, q / p) }
            return enter < leave
        }
        guard clip(-dx, a.x - left), clip(dx, right - a.x), clip(-dy, a.y - top), clip(dy, bottom - a.y) else { return 0 }
        return (leave - enter) * (dx * dx + dy * dy).squareRoot()
    }
}

/// Mulberry32: small, and the same on every device, so the graph looks the same everywhere.
struct SeededRandom {
    private var state: UInt32
    init(seed: UInt32) { state = seed }

    /// 0 ..< 1
    mutating func next() -> Double {
        state &+= 0x6D2B_79F5
        var t = state
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
        return Double(t ^ (t >> 14)) / 4_294_967_296
    }
}
