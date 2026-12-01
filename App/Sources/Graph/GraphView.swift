import SwiftUI
import SwiftData
import Grape
import BoardCore
import BoardData

/// Every board and how they connect, like Obsidian's graph view.
/// With `focus`, only boards close to that board are shown (local graph).
struct GraphView: View {
    let actions: BoardActions
    var focus: UUID? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @Environment(\.dismiss) private var dismiss
    @Query private var boards: [Board]
    @Query private var items: [CanvasItem]

    @AppStorage("graph.hideSchedule") private var hideSchedule = false
    @AppStorage("graph.hideCompleted") private var hideCompleted = true
    @AppStorage("graph.hideArchives") private var hideArchives = true
    @AppStorage("graph.hiddenCategories") private var hiddenCategoriesRaw = ""
    @State private var graphState = ForceDirectedGraphState(initialIsRunning: true)
    @State private var selected: UUID?


    private var hiddenCategories: Set<BoardCategory> {
        Set(hiddenCategoriesRaw.split(separator: ",").compactMap { BoardCategory(rawValue: String($0)) })
    }

    var body: some View {
        let model = buildModel()
        ZStack(alignment: .bottom) {
            if model.nodes.isEmpty {
                ContentUnavailableView("보여줄 보드가 없어요", systemImage: "point.3.connected.trianglepath.dotted",
                                       description: Text("필터를 바꾸거나 보드를 만들어 보세요."))
            } else {
                ForceDirectedGraph(states: graphState) {
                    Series(model.links) { link in
                        LinkMark(from: link.from, to: link.to)
                            .stroke(link.kind == .hierarchy ? Color.secondary.opacity(0.45) : Color.accentColor.opacity(0.6),
                                    StrokeStyle(lineWidth: link.kind == .hierarchy ? 1 : 1.6, lineCap: .round))
                    }
                    Series(model.nodes) { node in
                        NodeMark(id: node.id)
                            .symbol(.circle)
                            .symbolSize(radius: node.radius)
                            .foregroundStyle(node.color)
                            .stroke(selected == node.id ? Color.primary : Color.clear, StrokeStyle(lineWidth: 2))
                            .annotation("\(node.id)", alignment: .bottom, offset: CGVector(dx: 0, dy: node.radius + 3)) {
                                Text(node.title)
                                    .font(.caption.weight(node.id == focus ? .bold : .regular))
                                    .foregroundStyle(node.dimmed ? .secondary : .primary)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                    }
                } force: {
                    .manyBody(strength: -140)
                    .link(originalLength: .constant(80))
                    .collide(strength: 0.8, radius: .constant(34))
                    .center()
                    .position(direction: .x, targetOnDirection: .constant(0), strength: .constant(0.04))
                    .position(direction: .y, targetOnDirection: .constant(0), strength: .constant(0.04))
                }
                .graphOverlay { proxy in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .withGraphDragGesture(proxy, of: UUID.self)
                        .onTapGesture(count: 2) { location in
                            if let id = proxy.node(of: UUID.self, at: location) { open(id) }
                        }
                        .withGraphTapGesture(proxy, of: UUID.self) { id in
                            withAnimation(.snappy) { selected = id }
                        }
                }
                .ignoresSafeArea(edges: .bottom)
            }

            if let id = selected, let board = boards.first(where: { $0.id == id }) {
                preview(board)
                    .padding(metrics.spacing.l)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(.background)
        .navigationTitle(focus == nil ? "그래프" : "로컬 그래프")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .onAppear { settleLater() }
    }

    // MARK: Preview

    private func preview(_ board: Board) -> some View {
        HStack(spacing: metrics.spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(board.displayTitle).font(.headline)
                Text(board.breadcrumb).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("열기") { open(board.id) }
                .buttonStyle(.borderedProminent)
            Button("닫기", systemImage: "xmark") { withAnimation { selected = nil } }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .padding(metrics.spacing.m)
        .frame(maxWidth: 520)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Section("카테고리") {
                    ForEach(BoardCategory.allCases) { category in
                        Toggle(category.displayName, isOn: categoryBinding(category))
                    }
                }
                Toggle("태스크·일정 숨기기", isOn: $hideSchedule)
                Toggle("완료 숨기기", isOn: $hideCompleted)
                Toggle("Archives 숨기기", isOn: $hideArchives)
            } label: {
                Label("필터", systemImage: "line.3.horizontal.decrease.circle")
            }
            Button("다시 배치", systemImage: "arrow.triangle.2.circlepath") {
                graphState.isRunning = true
                settleLater()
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

    // MARK: Model

    struct Node: Identifiable {
        let id: UUID
        let title: String
        let radius: CGFloat
        let color: Color
        let dimmed: Bool
    }

    struct Model {
        var nodes: [Node] = []
        var links: [BoardLink] = []
    }

    private func buildModel() -> Model {
        let allLinks = LinkCache.shared.links(in: context)
        var visible = boards.filter { board in
            guard let category = board.category else { return false }
            if hiddenCategories.contains(category) { return false }
            if hideArchives && category == .archives && board.id != focus { return false }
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
        let nodes = visible.map { board in
            let tint = board.category?.tint ?? .gray
            let d = Double(degree[board.id] ?? 0)
            return Node(
                id: board.id,
                title: board.displayTitle,
                radius: min(18, 4 + 2.2 * d.squareRoot()) + (board.role == .board ? 2 : 0),
                color: board.isCompleted ? tint.opacity(0.3) : tint,
                dimmed: board.isCompleted
            )
        }
        return Model(nodes: nodes, links: links)
    }
}
