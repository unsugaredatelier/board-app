import SwiftUI
import SwiftData
import BoardCore
import BoardData

/// Asks an open canvas to scroll to a card and select it.
@MainActor
@Observable
final class CanvasFocus {
    var target: UUID?
    /// A card or board copied with "바로가기로 복사", waiting to be pasted on another board.
    var shortcutSource: ShortcutSource?
}

/// What a shortcut card will point at.
struct ShortcutSource {
    /// The board it was copied on; pasting there makes no sense.
    let board: UUID
    let title: String
    let targetBoard: UUID?
    let targetItem: UUID?

    @MainActor init(board: UUID, card: CanvasCard) {
        self.board = board
        title = card.trayTitle
        switch card {
        case .board(let child): targetBoard = child.id; targetItem = nil
        case .item(let item): targetBoard = nil; targetItem = item.id
        }
    }
}

/// Whole-app search: board titles, sticky notes, text, documents, links, files and handwriting.
struct SearchResultsView: View {
    let text: String
    let actions: BoardActions

    @Environment(CanvasFocus.self) private var focus
    @Query private var boards: [Board]
    @Query private var items: [CanvasItem]

    var body: some View {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let boardHits = boards.filter { $0.title.localizedStandardContains(query) }
        let inkHits = boards.filter { !$0.drawingText.isEmpty && $0.drawingText.localizedStandardContains(query) }
        let itemHits = items.filter { $0.kind != .arrow && $0.board != nil && searchable($0).localizedStandardContains(query) }

        List {
            if boardHits.isEmpty && inkHits.isEmpty && itemHits.isEmpty {
                ContentUnavailableView.search(text: query)
            }
            if !boardHits.isEmpty {
                Section("보드·태스크·일정") {
                    ForEach(boardHits) { board in
                        result(icon: icon(for: board), title: board.displayTitle, snippet: nil, path: board.breadcrumb, query: query) {
                            actions.select(board.id)
                        }
                    }
                }
            }
            if !itemHits.isEmpty {
                Section("카드") {
                    ForEach(itemHits) { item in
                        if let board = item.board {
                            result(icon: item.kind.symbol, title: CanvasCard.item(item).trayTitle,
                                   snippet: snippet(searchable(item), query), path: board.breadcrumb, query: query) {
                                focus.target = item.id
                                actions.select(board.id)
                            }
                        }
                    }
                }
            }
            if !inkHits.isEmpty {
                Section("손글씨") {
                    ForEach(inkHits) { board in
                        result(icon: "pencil.and.scribble", title: board.displayTitle,
                               snippet: snippet(board.drawingText, query), path: board.breadcrumb, query: query) {
                            actions.select(board.id)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func searchable(_ item: CanvasItem) -> String {
        [item.text, item.markdown, item.fileName ?? "", item.urlString ?? ""].joined(separator: "\n")
    }

    private func icon(for board: Board) -> String {
        switch board.role {
        case .board: "square.on.square"
        case .task: "checkmark.circle"
        case .event: "calendar"
        }
    }

    /// The line containing the match, shortened around it.
    private func snippet(_ text: String, _ query: String) -> String? {
        guard let line = text.split(separator: "\n").first(where: { $0.localizedStandardContains(query) }) else { return nil }
        let s = String(line)
        guard s.count > 80, let range = s.localizedStandardRange(of: query) else { return s }
        let start = s.index(range.lowerBound, offsetBy: -30, limitedBy: s.startIndex) ?? s.startIndex
        let end = s.index(range.upperBound, offsetBy: 40, limitedBy: s.endIndex) ?? s.endIndex
        let middle = String(s[start..<end])
        return (start > s.startIndex ? "…" : "") + middle + (end < s.endIndex ? "…" : "")
    }

    private func result(icon: String, title: String, snippet: String?, path: String, query: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: icon).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(highlighted(title, query)).lineLimit(1)
                    if let snippet {
                        Text(highlighted(snippet, query)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Text(path).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func highlighted(_ text: String, _ query: String) -> AttributedString {
        var attributed = AttributedString(text)
        if let range = attributed.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributed[range].font = .body.bold()
            attributed[range].foregroundColor = .accentColor
        }
        return attributed
    }
}
