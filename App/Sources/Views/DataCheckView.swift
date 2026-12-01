import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// Step 1 screen: just enough UI to check that the data model and iCloud sync work
/// across iPad, Mac and iPhone. The real sidebar and canvas replace it in step 2–3.
struct DataCheckView: View {
    @Environment(\.modelContext) private var context
    @Environment(SyncMonitor.self) private var sync
    @Query(sort: \Board.createdAt) private var boards: [Board]
    @State private var errorMessage: String?

    private var store: BoardStore { BoardStore(context: context) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(sync.summary, systemImage: "icloud")
                        .font(.footnote)
                    Text("보드 \(boards.count)개 · 태스크 \(count(.task))개 · 일정 \(count(.event))개")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                ForEach(BoardCategory.allCases) { category in
                    Section(category.displayName) {
                        ForEach(roots(in: category)) { board in
                            BoardRow(board: board, store: store)
                        }
                        Button("보드 추가", systemImage: "plus") {
                            run { try store.createRoot(title: "새 보드 \(Date().formatted(date: .omitted, time: .shortened))", in: category) }
                        }
                    }
                }
            }
            .navigationTitle("데이터 확인")
            .toolbar {
                Button("잡무에 태스크", systemImage: "checklist") {
                    run { try store.createFromCollection(title: "빠른 태스크", role: .task) }
                }
            }
            .alert("오류", isPresented: .constant(errorMessage != nil)) {
                Button("확인") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func roots(in category: BoardCategory) -> [Board] {
        boards.filter { $0.parent == nil && $0.rootCategory == category }
            .sorted { $0.sortIndex < $1.sortIndex }
    }

    private func count(_ role: BoardRole) -> Int {
        boards.filter { $0.role == role }.count
    }

    private func run(_ action: () throws -> Void) {
        do {
            try action()
            try store.save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct BoardRow: View {
    let board: Board
    let store: BoardStore

    var body: some View {
        DisclosureGroup {
            ForEach(board.treeChildren) { child in
                BoardRow(board: child, store: store)
            }
            HStack {
                Button("하위 보드") { add(.board) }
                Button("태스크") { add(.task) }
                Button("일정") { add(.event) }
            }
            .buttonStyle(.bordered)
            .font(.caption)
        } label: {
            HStack {
                if board.role == .task {
                    Button {
                        store.complete(board, includingSubtasks: true)
                        try? store.save()
                    } label: {
                        Image(systemName: board.isCompleted ? "checkmark.circle.fill" : "circle")
                    }
                    .buttonStyle(.plain)
                } else if board.role == .event {
                    Image(systemName: "calendar")
                }
                Text(board.title)
                if board.hasNotes { Text("📝") }
            }
            .contextMenu {
                Menu("이동") {
                    ForEach(BoardCategory.allCases) { category in
                        Button(category.displayName) {
                            try? store.move(board, to: .category(category))
                            try? store.save()
                        }
                    }
                }
                Button("삭제", role: .destructive) {
                    store.delete(board)
                    try? store.save()
                }
            }
        }
    }

    private func add(_ role: BoardRole) {
        let name = switch role { case .board: "하위 보드"; case .task: "태스크"; case .event: "일정" }
        let child = store.createChild(title: name, in: board, role: role)
        if role == .event {
            child.startDate = Date()
            child.endDate = Date().addingTimeInterval(3600)
        }
        try? store.save()
    }
}
