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

    @Environment(\.metrics) private var metrics
    @Environment(CanvasFocus.self) private var focus
    @AffiliationLens private var lens
    @Query private var boards: [Board]
    @Query private var items: [CanvasItem]

    var body: some View {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let boardHits = boards.filter { $0.title.localizedStandardContains(query) }.sorted {
            let a = $0.title.localizedCaseInsensitiveCompare(query) == .orderedSame
            let b = $1.title.localizedCaseInsensitiveCompare(query) == .orderedSame
            return a != b ? a : $0.updatedAt > $1.updatedAt
        }
        let inkHits = boards.filter { !$0.drawingText.isEmpty && $0.drawingText.localizedStandardContains(query) }
        let itemHits = items.filter { $0.kind != .arrow && $0.board != nil && searchable($0).localizedStandardContains(query) }

        List {
            if boardHits.isEmpty && inkHits.isEmpty && itemHits.isEmpty {
                EmptyNote(title: "‘\(query)’ 결과 없음", message: "다른 낱말이나 일부만 입력해 보세요.")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            if !boardHits.isEmpty {
                Section(header: header("보드·태스크·일정", boardHits.count)) {
                    ForEach(boardHits) { board in
                        result(kind: CanvasCard.board(board).kindName, title: board.displayTitle, snippet: nil, path: place(board, board.locationPath ?? ""), query: query) {
                            actions.select(board.id)
                        }
                    }
                }
            }
            if !itemHits.isEmpty {
                Section(header: header("카드", itemHits.count)) {
                    ForEach(itemHits) { item in
                        if let board = item.board {
                            result(kind: CanvasCard.item(item).kindName, title: CanvasCard.item(item).trayTitle,
                                   snippet: snippet(searchable(item), query), path: place(board, board.breadcrumb), query: query) {
                                focus.target = item.id
                                actions.select(board.id)
                            }
                        }
                    }
                }
            }
            if !inkHits.isEmpty {
                Section(header: header("손글씨", inkHits.count)) {
                    ForEach(inkHits) { board in
                        result(kind: "손글씨", title: board.displayTitle,
                               snippet: snippet(board.drawingText, query), path: place(board, board.breadcrumb), query: query) {
                            actions.select(board.id)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .tint(Palette.ink)
    }

    private func header(_ title: String, _ count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).typed(.label).tracking(0.3).foregroundStyle(Palette.ink2)
            Spacer(minLength: 0)
            Text("\(count)").typed(.index).foregroundStyle(Palette.ink3)
        }
    }

    /// Where it lives, then what it belongs to. Search always covers everything.
    private func place(_ board: Board, _ path: String) -> String {
        [path, lens.names(of: board) ?? ""].filter { !$0.isEmpty }.joined(separator: " — ")
    }

    private func searchable(_ item: CanvasItem) -> String {
        [item.text, item.markdown, item.fileName ?? "", item.kind == .link ? item.urlString ?? "" : ""].joined(separator: "\n")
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

    private func result(kind: String, title: String, snippet: String?, path: String, query: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: metrics.spacing.xs) {
                Text(kind).typed(.label).foregroundStyle(Palette.ink2)
                Text(highlighted(title, query)).typed(.rowStrong).foregroundStyle(Palette.ink).lineLimit(1)
                if let snippet {
                    Text(highlighted(snippet, query)).typed(.meta).foregroundStyle(Palette.ink2).lineLimit(2)
                }
                Text(path.replacingOccurrences(of: " › ", with: " / "))
                    .typed(.caption).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
            }
            .padding(.vertical, metrics.spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func highlighted(_ text: String, _ query: String) -> AttributedString {
        var attributed = AttributedString(text)
        if let range = attributed.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributed[range].foregroundColor = Palette.ink
            attributed[range].underlineStyle = Text.LineStyle(pattern: .solid, color: Palette.accent)
        }
        return attributed
    }
}
