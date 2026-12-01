import SwiftUI
import BoardCore
import BoardData

/// A board. Until the canvas lands (step 3) it shows the title, path and sub-board cards.
struct BoardScreen: View {
    @Bindable var board: Board
    let actions: BoardActions

    @Environment(\.metrics) private var metrics
    @FocusState private var titleFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.spacing.l) {
                Breadcrumb(board: board, select: actions.select)

                TextField("제목 없음", text: $board.title, axis: .vertical)
                    .font(.largeTitle.weight(.bold))
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .onSubmit { titleFocused = false }
                    .onChange(of: board.title) { board.updatedAt = .now }

                summary

                let children = board.subBoards
                if children.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: metrics.defaultCardSize.width), spacing: metrics.spacing.m)],
                        alignment: .leading,
                        spacing: metrics.spacing.m
                    ) {
                        ForEach(children) { child in
                            Button { actions.select(child.id) } label: { BoardCard(board: child) }
                                .buttonStyle(CardButtonStyle())
                                .contextMenu { BoardMenuItems(board: child, actions: actions) }
                                .draggable(child.id.uuidString)
                        }
                        Button { actions.newChild(board) } label: { NewBoardCard() }
                            .buttonStyle(CardButtonStyle())
                    }
                }
            }
            .padding(metrics.spacing.xl)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(board.displayTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("새 하위 보드", systemImage: "plus.square.on.square") { actions.newChild(board) }
                    .help("새 하위 보드 (⇧⌘N)")
                Menu {
                    BoardMenuItems(board: board, actions: actions)
                } label: {
                    Label("더 보기", systemImage: "ellipsis.circle")
                }
            }
        }
        .onAppear {
            if board.title.isEmpty { titleFocused = true }
        }
    }

    private var summary: some View {
        let children = board.treeChildren
        let boards = children.filter { $0.role == .board }.count
        let tasks = board.descendants.filter { $0.role == .task && !$0.isCompleted }.count
        let events = board.descendants.filter { $0.role == .event }.count
        return HStack(spacing: metrics.spacing.l) {
            Label("하위 보드 \(boards)", systemImage: "square.on.square")
            Label("남은 태스크 \(tasks)", systemImage: "checklist")
            Label("일정 \(events)", systemImage: "calendar")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("아직 비어 있어요", systemImage: "square.dashed")
        } description: {
            Text("하위 보드를 만들어 생각을 나눠 보세요. 캔버스는 다음 단계에서 열려요.")
        } actions: {
            Button("새 하위 보드") { actions.newChild(board) }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, metrics.spacing.xl)
    }
}

/// "Projects › 이사 준비 › 업체 비교". Each step jumps to that board.
struct Breadcrumb: View {
    let board: Board
    let select: (UUID?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if let category = board.category {
                    Label(category.displayName, systemImage: category.symbol)
                        .foregroundStyle(category.tint)
                }
                ForEach(board.ancestors.reversed()) { ancestor in
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .foregroundStyle(.tertiary)
                    Button(ancestor.displayTitle) { select(ancestor.id) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
        }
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
