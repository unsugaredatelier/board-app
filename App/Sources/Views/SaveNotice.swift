import SwiftUI
import SwiftData
import BoardData

/// Windows share the container's main context. Retry the pending write, never the insertion.
@MainActor @Observable
final class SaveStatus {
    static let shared = SaveStatus()
    private(set) var issue: String?

    func report(_ error: Error) { issue = error.localizedDescription }

    @discardableResult
    func flush(_ store: BoardStore) -> Bool {
        do {
            try store.save()
            issue = nil
            return true
        } catch {
            report(error)
            return false
        }
    }
}

struct SaveNotice: View {
    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @State private var details = false

    var body: some View {
        if let message = SaveStatus.shared.issue {
            HStack(spacing: metrics.spacing.m) {
                Button("저장 상태 확인 필요", systemImage: "exclamationmark.circle") { details = true }
                    .buttonStyle(.text(Palette.ink))
                Spacer(minLength: 0)
                Button("다시 저장") { SaveStatus.shared.flush(BoardStore(context: context)) }
                    .buttonStyle(.text(Palette.accent))
            }
            .padding(.horizontal, metrics.margin)
            .frame(minHeight: metrics.listRowHeight)
            .background(Palette.raised)
            .overlay(alignment: .bottom) { Hairline() }
            .alert("변경 사항을 확인해 주세요", isPresented: $details) {
                Button("확인", role: .cancel) {}
            } message: {
                Text("앱을 닫기 전에 다시 저장하세요. 목록에 없는 항목은 다시 입력해야 할 수 있어요.\n\n" + message)
            }
        }
    }
}
