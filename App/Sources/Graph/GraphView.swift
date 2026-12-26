import SwiftUI
import SwiftData
import Grape
import BoardCore
import BoardData

/// Every board and how they connect, like Obsidian's graph view.
/// With `focus`, only boards close to that board are shown (local graph).
///
/// Graphite: monochrome nodes told apart by form (fill, ring, tone), one accent for the
/// focused or selected node and its links, labels to the right on a paper ground.
struct GraphView: View {
    let actions: BoardActions
    var focus: UUID? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var boards: [Board]
    @Query private var items: [CanvasItem]

    @AffiliationLens private var lens
    @AppStorage("graph.hideSchedule") private var hideSchedule = false
    @AppStorage("graph.hideCompleted") private var hideCompleted = true
    @AppStorage("graph.hideArchives") private var hideArchives = true
    @AppStorage("graph.hiddenCategories") private var hiddenCategoriesRaw = ""
    @State private var graphState = ForceDirectedGraphState(initialIsRunning: true)
    @State private var selected: UUID?
    /// Pointer hover (Mac, iPad with a pointer): the node and its form+label box.
    @State private var hovered: GraphHitTarget?
    /// Dynamic Type factor for the `caption` labels, to size their hit boxes.
    @ScaledMetric(relativeTo: .caption) private var captionScale: CGFloat = 1


    private var hiddenCategories: Set<BoardCategory> {
        Set(hiddenCategoriesRaw.split(separator: ",").compactMap { BoardCategory(rawValue: String($0)) })
    }

    /// Level 3 elevation: floating panels.
    private static let floatShadow = Color.dynamic(0x000000, 0x000000, alpha: 0.10, darkAlpha: 0.50)

    var body: some View {
        let model = buildModel()
        VStack(alignment: .leading, spacing: 0) {
            header

            ZStack(alignment: .bottomLeading) {
                GraphDots()
                    .ignoresSafeArea(edges: .bottom)

                if model.nodes.isEmpty {
                    EmptyNote(title: "보여줄 보드가 없어요", message: "필터를 바꾸거나 보드를 만들어 보세요.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    ForceDirectedGraph(states: graphState) {
                        Series(model.links) { link in
                            LinkMark(from: link.from, to: link.to)
                                .stroke(edgeColor(link, model: model),
                                        StrokeStyle(lineWidth: edgeWidth(link, model: model), lineCap: .round))
                        }
                        Series(model.nodes) { node in
                            // Order matters: the outer `symbolSize` sizes the drawn shape, the inner one
                            // sets the (larger) hit area, so small nodes stay easy to tap and drag.
                            NodeMark(id: node.id)
                                .symbolSize(radius: node.hitRadius)
                                .symbol(node.shape)
                                .symbolSize(node.drawnSize)
                                .foregroundStyle(node.fill)
                                .stroke(node.stroke, StrokeStyle(lineWidth: node.strokeWidth))
                                .annotation("\(node.id)", alignment: .leading,
                                            offset: CGVector(dx: node.radius + Self.labelGap, dy: 0)) {
                                    // Rasterised once per node by Grape, so it only depends on static data.
                                    Text(node.title)
                                        .typed(.caption)
                                        .foregroundStyle(node.isFocus ? Palette.ink : (node.completed ? Palette.ink3 : Palette.ink2))
                                        .lineLimit(1)
                                        .fixedSize()
                                        .padding(.horizontal, 2)
                                        .background(Palette.paper)
                                }
                        }
                    } force: {
                        .manyBody(strength: -220)
                        .link(originalLength: .constant(110))
                        .collide(strength: 0.8, radius: .constant(44))
                        .center()
                        .position(direction: .x, targetOnDirection: .constant(0), strength: .constant(0.04))
                        .position(direction: .y, targetOnDirection: .constant(0), strength: .constant(0.04))
                    }
                    .graphOverlay { proxy in
                        // A node's form and its label are one target (≥ min hit target), for taps,
                        // double-taps, drags and pointer hover alike.
                        let tester = hitTester(proxy, model: model)
                        ZStack(alignment: .topLeading) {
                            if let hovered {
                                RoundedRectangle(cornerRadius: metrics.rowRadius, style: .continuous)
                                    .fill(Palette.fill)
                                    .frame(width: hovered.rect.width, height: hovered.rect.height)
                                    .offset(x: hovered.rect.minX, y: hovered.rect.minY)
                                    .allowsHitTesting(false)
                                    .transition(.opacity)
                            }
                            Rectangle()
                                .fill(.clear)
                                .contentShape(Rectangle())
                                .modifier(GraphNodeDrag(proxy: proxy, tester: tester) { setHover(nil) })
                                .onTapGesture(count: 2) { location in
                                    if let target = tester.target(at: location) { open(target.id) }
                                }
                                .onTapGesture { location in
                                    guard let target = tester.target(at: location) else { return }
                                    withAnimation(Motion.respecting(reduceMotion, Motion.standard)) { selected = target.id }
                                }
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let location): setHover(tester.target(at: location))
                                    case .ended: setHover(nil)
                                    }
                                }
                                #if os(macOS)
                                .pointerStyle(hovered == nil ? nil : .link)
                                #endif
                        }
                    }
                    .ignoresSafeArea(edges: .bottom)
                }

                if let id = selected, let board = boards.first(where: { $0.id == id }) {
                    detailCard(board)
                        .padding(metrics.margin)
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .background(Palette.paper)
        .navigationTitle(focus == nil ? "그래프" : "로컬 그래프")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .onAppear { settleLater() }
    }

    // MARK: Header

    private var focusBoard: Board? {
        guard let focus else { return nil }
        return boards.first { $0.id == focus }
    }

    /// Display title at the screen margin, then a legend that draws the actual node forms.
    private var header: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xs) {
            if let focusBoard {
                Text("로컬 그래프")
                    .typed(.label)
                    .tracking(0.3)
                    .foregroundStyle(Palette.ink3)
                Text(focusBoard.displayTitle)
                    .typed(.display)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
            } else {
                Text("그래프")
                    .typed(.display)
                    .foregroundStyle(Palette.ink)
            }
            legend
                .padding(.top, metrics.spacing.xxs)
        }
        .padding(.horizontal, metrics.margin)
        .padding(.top, metrics.spacing.m)
        .padding(.bottom, metrics.spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var legendCategories: [BoardCategory] {
        BoardCategory.allCases.filter { category in
            !hiddenCategories.contains(category) && !(hideArchives && category == .archives)
        }
    }

    private var legend: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: metrics.spacing.m) {
                ForEach(legendCategories) { category in
                    HStack(spacing: metrics.spacing.xs) {
                        LegendGlyph(form: .circle, style: Self.style(for: category))
                        Text(category.displayName)
                    }
                }
                if !hideSchedule {
                    HStack(spacing: metrics.spacing.xs) {
                        LegendGlyph(form: .square, style: NodeStyle(fill: Palette.ink3))
                        Text("태스크")
                    }
                    HStack(spacing: metrics.spacing.xs) {
                        LegendGlyph(form: .diamond, style: NodeStyle(fill: Palette.ink3))
                        Text("일정")
                    }
                }
            }
            .typed(.meta)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
    }

    // MARK: Detail card

    /// Level 3 floating panel: title, path, text actions.
    private func detailCard(_ board: Board) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xs) {
            Text(board.displayTitle)
                .typed(.title)
                .foregroundStyle(board.title.isEmpty ? Palette.ink3 : Palette.ink)
                .lineLimit(2)
            Text(board.breadcrumb)
                .typed(.meta)
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: metrics.spacing.l) {
                Button("열기") { open(board.id) }
                    .buttonStyle(.text(Palette.accent))
                Button("닫기") {
                    withAnimation(Motion.respecting(reduceMotion, Motion.standard)) { selected = nil }
                }
                .buttonStyle(.text(Palette.ink2))
                Spacer(minLength: 0)
            }
            .padding(.top, metrics.spacing.s)
        }
        .padding(metrics.spacing.l)
        .frame(maxWidth: 320, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1 / displayScale)
        )
        .shadow(color: Self.floatShadow, radius: 32, y: 12)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        // The title lives in the display header; keep the bar itself quiet.
        ToolbarItem(placement: .principal) {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
        }
        #endif
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                if focus == nil, !lens.all.isEmpty { AffiliationOptions(lens: lens) }
                Section("카테고리") {
                    ForEach(BoardCategory.allCases.filter { $0 != .archives }) { category in
                        Toggle(category.displayName, isOn: categoryBinding(category))
                    }
                }
                Toggle("태스크·일정 숨기기", isOn: $hideSchedule)
                Toggle("완료 숨기기", isOn: $hideCompleted)
                Toggle("Archives 숨기기", isOn: Binding(
                    get: { hideArchives || hiddenCategories.contains(.archives) },
                    set: { value in
                        categoryBinding(.archives).wrappedValue = true
                        hideArchives = value
                    }
                ))
                Divider()
                Button("필터 초기화") {
                    hiddenCategoriesRaw = ""
                    if focus == nil { AffiliationScope.shared.current = nil }
                    hideSchedule = false
                    hideCompleted = true
                    hideArchives = true
                }
            } label: {
                Label("필터", systemImage: (focus != nil || lens.scope == nil) && hiddenCategories.isEmpty && !hideSchedule && hideCompleted && hideArchives
                      ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
            if graphState.isRunning {
                Button("멈춤", systemImage: "pause") {
                    graphState.isRunning = false
                }
            } else {
                Button("다시 배치", systemImage: "arrow.clockwise") {
                    graphState.isRunning = true
                    settleLater()
                }
            }
            if focus != nil {
                Button("닫기") { dismiss() }
            }
        }
    }

    /// The layout stops moving a few seconds after it settles, so it doesn't drift or use battery.
    private func settleLater() {
        Task {
            try? await Task.sleep(for: .seconds(4))
            graphState.isRunning = false
        }
    }

    /// Space between a node's form and its label.
    private static let labelGap: CGFloat = 4

    private func hitTester(_ proxy: GraphProxy, model: Model) -> GraphHitTester {
        var geometry: [UUID: GraphHitTester.Geometry] = [:]
        for node in model.nodes {
            geometry[node.id] = .init(radius: node.drawnSize.width / 2, labelSize: node.labelSize)
        }
        return GraphHitTester(proxy: proxy, geometry: geometry,
                              minHit: metrics.minHitTarget, labelGap: Self.labelGap)
    }

    private func setHover(_ target: GraphHitTarget?) {
        guard target != hovered else { return }
        if target?.id == hovered?.id {
            hovered = target
        } else {
            withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { hovered = target }
        }
    }

    private func open(_ id: UUID) {
        if focus != nil { dismiss() }
        actions.select(id)
    }

    private func categoryBinding(_ category: BoardCategory) -> Binding<Bool> {
        Binding(
            get: { !hiddenCategories.contains(category) },
            set: { visible in
                var hidden = hiddenCategories
                if visible { hidden.remove(category) } else { hidden.insert(category) }
                hiddenCategoriesRaw = hidden.map(\.rawValue).sorted().joined(separator: ",")
            }
        )
    }

    // MARK: Edges

    /// Hierarchy = pixel ink 14%; links = 1pt ink 55%; anything touching the emphasised node = accent.
    private func edgeColor(_ link: BoardLink, model: Model) -> Color {
        if let e = model.emphasis, link.from == e || link.to == e { return Palette.accent }
        let faded = model.emphasis != nil
        if link.kind == .hierarchy { return Palette.ink.opacity(faded ? 0.08 : 0.14) }
        return Palette.ink.opacity(faded ? 0.25 : 0.55)
    }

    private func edgeWidth(_ link: BoardLink, model: Model) -> CGFloat {
        if let e = model.emphasis, link.from == e || link.to == e { return 1 }
        return link.kind == .hierarchy ? 1 / displayScale : 1
    }

    // MARK: Node forms

    struct NodeStyle {
        var fill: Color
        var stroke: Color? = nil
        var strokeWidth: CGFloat = 0
    }

    enum NodeForm { case circle, square, diamond }

    /// Categories differ by form, never by hue.
    static func style(for category: BoardCategory?) -> NodeStyle {
        switch category {
        case .inbox: NodeStyle(fill: Palette.paper, stroke: Palette.ink3, strokeWidth: 1)
        case .projects: NodeStyle(fill: Palette.ink)
        case .areas: NodeStyle(fill: Palette.ink2)
        case .resources: NodeStyle(fill: Palette.paper, stroke: Palette.ink, strokeWidth: 1.5)
        case .archives: NodeStyle(fill: Palette.paper, stroke: Palette.ink4, strokeWidth: 1)
        case .worries: NodeStyle(fill: Palette.ink3)
        case .chores: NodeStyle(fill: Palette.ink4)
        case nil: NodeStyle(fill: Palette.ink3)
        }
    }

    // MARK: Model

    struct Node: Identifiable {
        let id: UUID
        let title: String
        /// Visual radius (circle-equivalent), before any halo.
        let radius: CGFloat
        let form: NodeForm
        let fill: Color
        let stroke: Color
        let strokeWidth: CGFloat
        let hitRadius: CGFloat
        /// The local graph's own board; drawn label in `ink`.
        let isFocus: Bool
        let completed: Bool
        /// The label as drawn, for the node's hit box.
        let labelSize: CGSize

        var shape: AnyShape {
            switch form {
            case .circle: AnyShape(Circle())
            case .square: AnyShape(Rectangle())
            case .diamond: AnyShape(Diamond())
            }
        }

        /// Same area as a circle of `radius` (+ halo when the stroke is the halo).
        var drawnSize: CGSize {
            let side: CGFloat
            switch form {
            case .circle: side = radius * 2
            case .square: side = radius * CGFloat.pi.squareRoot()
            case .diamond: side = radius * (2 * CGFloat.pi).squareRoot()
            }
            // Strokes are centred on the path; push it out by half so the halo/ring sits outside.
            let grow = strokeWidth > 0 ? strokeWidth : 0
            return CGSize(width: side + grow, height: side + grow)
        }
    }

    struct Model {
        var nodes: [Node] = []
        var links: [BoardLink] = []
        /// The selected node, or the local graph's focus.
        var emphasis: UUID?
    }

    private func buildModel() -> Model {
        let allLinks = LinkCache.shared.links(in: context)
        var visible = boards.filter { board in
            guard let category = board.category else { return false }
            if hiddenCategories.contains(category) { return false }
            if hideArchives && category == .archives && board.id != focus { return false }
            if focus == nil && !lens.shows(board) { return false }
            if hideSchedule && board.role.isSchedule { return false }
            if hideCompleted && board.isCompleted { return false }
            return true
        }
        if let focus {
            let near = LinkIndex.neighborhood(of: focus, in: allLinks, hops: 2)
            visible = visible.filter { near.contains($0.id) }
        }
        let ids = Set(visible.map(\.id))
        let links = allLinks.filter { ids.contains($0.from) && ids.contains($0.to) }
        var degree: [UUID: Int] = [:]
        for link in links {
            degree[link.from, default: 0] += 1
            degree[link.to, default: 0] += 1
        }

        // Selection wins; otherwise pointer hover previews a node's neighbours.
        let emphasis = selected.flatMap { ids.contains($0) ? $0 : nil }
            ?? hovered.flatMap { ids.contains($0.id) ? $0.id : nil }
            ?? focus
        var neighbours: Set<UUID> = []
        if let emphasis {
            neighbours.insert(emphasis)
            for link in links where link.from == emphasis || link.to == emphasis {
                neighbours.insert(link.from)
                neighbours.insert(link.to)
            }
        }
        let minHit: CGFloat = metrics.minHitTarget * 0.4
        let labelFontSize = TextRole.caption.spec.size * captionScale

        let nodes = visible.map { board -> Node in
            let d = Double(degree[board.id] ?? 0)
            let radius = CGFloat(min(12, max(3, 3 + 1.5 * d.squareRoot())))
            let form: NodeForm = switch board.role {
            case .board: .circle
            case .task: .square
            case .event: .diamond
            }
            var style = Self.style(for: board.category)
            if board.id == emphasis {
                // Accent fill with a 3pt paper halo that cuts through the edges.
                style = NodeStyle(fill: Palette.accent, stroke: Palette.paper, strokeWidth: 3)
            } else if (emphasis != nil && !neighbours.contains(board.id)) || board.isCompleted {
                style.fill = style.fill.opacity(0.35)
                style.stroke = style.stroke?.opacity(0.35)
            }
            return Node(
                id: board.id,
                title: board.displayTitle,
                radius: radius,
                form: form,
                fill: style.fill,
                stroke: style.stroke ?? .clear,
                strokeWidth: style.strokeWidth,
                hitRadius: max(radius + 4, minHit),
                isFocus: board.id == focus,
                completed: board.isCompleted,
                labelSize: GraphLabelMetrics.size(of: board.displayTitle, fontSize: labelFontSize)
            )
        }
        return Model(nodes: nodes, links: links, emphasis: emphasis)
    }
}

// MARK: - Pieces

/// Event node form.
private struct Diamond: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

/// The node form as drawn in the graph, at legend size.
private struct LegendGlyph: View {
    let form: GraphView.NodeForm
    let style: GraphView.NodeStyle
    private let size: CGFloat = 8

    var body: some View {
        Group {
            switch form {
            case .circle: glyph(Circle())
            case .square: glyph(Rectangle()).frame(width: size * 0.9, height: size * 0.9)
            case .diamond: glyph(Diamond())
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func glyph<S: Shape>(_ shape: S) -> some View {
        shape
            .fill(style.fill)
            .overlay {
                if let stroke = style.stroke {
                    shape.stroke(stroke, lineWidth: style.strokeWidth)
                }
            }
    }
}

/// Paper with the canvas's minor dot grid. Static: the graph pans over it.
private struct GraphDots: View {
    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 24
            let dot: CGFloat = 1
            var path = Path()
            var y = spacing / 2
            while y < size.height {
                var x = spacing / 2
                while x < size.width {
                    path.addEllipse(in: CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot))
                    x += spacing
                }
                y += spacing
            }
            context.fill(path, with: .color(Palette.dot))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
