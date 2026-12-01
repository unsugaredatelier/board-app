import SwiftUI
import BoardCore
import BoardData
import UniformTypeIdentifiers

/// The inside of a card. Sizes are multiplied by the canvas zoom so text stays sharp.
struct CardContent: View {
    let card: CanvasCard
    let isEditing: Bool
    var toggle: (Board) -> Void = { _ in }

    var body: some View {
        switch card {
        case .board(let board): BoardCardContent(board: board, toggle: toggle)
        case .item(let item):
            switch item.kind {
            case .sticky: StickyContent(item: item, isEditing: isEditing)
            case .text: TextContent(item: item, isEditing: isEditing)
            case .document: DocumentPreview(item: item)
            case .link: LinkContent(item: item)
            case .image: ImageContent(item: item)
            case .file: FileContent(item: item)
            case .shortcut: ShortcutContent(item: item)
            case .arrow: EmptyView()
            }
        }
    }
}

/// Shared card chrome.
private struct CardSurface<Content: View>: View {
    var fill: AnyShapeStyle = AnyShapeStyle(.background.secondary)
    var stroke = true
    @ViewBuilder let content: Content
    @Environment(\.canvasScale) private var s
    @Environment(\.metrics) private var metrics

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.cardCornerRadius * s, style: .continuous)
        content
            .padding(12 * s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(fill, in: shape)
            .overlay { if stroke { shape.strokeBorder(.separator, lineWidth: 0.5) } }
            .clipShape(shape)
    }
}

private struct StickyContent: View {
    @Bindable var item: CanvasItem
    let isEditing: Bool
    @Environment(\.canvasScale) private var s
    @FocusState private var focused: Bool

    var body: some View {
        CardSurface(fill: AnyShapeStyle(Color(hex: item.colorHex ?? StickyColor.yellow.rawValue)), stroke: false) {
            Group {
                if isEditing {
                    TextField("", text: $item.text, axis: .vertical)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onAppear { focused = true }
                } else if item.text.isEmpty {
                    Text("두 번 눌러 쓰기").foregroundStyle(.black.opacity(0.35))
                } else {
                    Text(item.text)
                }
            }
            .font(.system(size: 17 * s, weight: .medium, design: .rounded))
            .foregroundStyle(.black.opacity(0.85))
        }
        .onChange(of: item.text) { item.updatedAt = .now }
    }
}

private struct TextContent: View {
    @Bindable var item: CanvasItem
    let isEditing: Bool
    @Environment(\.canvasScale) private var s
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if isEditing {
                TextField("텍스트", text: $item.text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onAppear { focused = true }
            } else {
                Text(item.text.isEmpty ? "텍스트" : item.text)
                    .foregroundStyle(item.text.isEmpty ? .secondary : .primary)
            }
        }
        .font(.system(size: 22 * s, weight: .semibold))
        .padding(4 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: item.text) { item.updatedAt = .now }
    }
}

/// Markdown preview. Double-click opens the document mode.
struct DocumentPreview: View {
    let item: CanvasItem
    @Environment(\.canvasScale) private var s

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 6 * s) {
                Label("문서", systemImage: "doc.richtext")
                    .font(.system(size: 11 * s, weight: .semibold))
                    .foregroundStyle(.secondary)
                if item.markdown.isEmpty {
                    Text("두 번 눌러 쓰기")
                        .font(.system(size: 15 * s))
                        .foregroundStyle(.tertiary)
                } else {
                    MarkdownText(markdown: item.markdown, baseSize: 15 * s)
                }
            }
        }
    }
}

private struct LinkContent: View {
    let item: CanvasItem
    @Environment(\.canvasScale) private var s
    @Environment(\.openURL) private var openURL

    var body: some View {
        CardSurface {
            HStack(spacing: 10 * s) {
                Image(systemName: "link")
                    .font(.system(size: 18 * s, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34 * s, height: 34 * s)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8 * s))
                VStack(alignment: .leading, spacing: 2 * s) {
                    Text(item.text.isEmpty ? (host ?? "링크") : item.text)
                        .font(.system(size: 15 * s, weight: .semibold))
                        .lineLimit(1)
                    Text(item.urlString ?? "주소 없음")
                        .font(.system(size: 12 * s))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var host: String? { item.urlString.flatMap { URL(string: $0) }?.host() }
}

private struct ImageContent: View {
    let item: CanvasItem
    @Environment(\.canvasScale) private var s

    var body: some View {
        Group {
            if let image = item.assetData.flatMap(PlatformImage.init(data:)) {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo").font(.system(size: 28 * s)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10 * s, style: .continuous))
    }
}

private struct FileContent: View {
    let item: CanvasItem
    @Environment(\.canvasScale) private var s

    var body: some View {
        CardSurface {
            HStack(spacing: 10 * s) {
                Image(systemName: "doc.fill")
                    .font(.system(size: 24 * s))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2 * s) {
                    Text(item.fileName ?? "파일")
                        .font(.system(size: 15 * s, weight: .semibold))
                        .lineLimit(1)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.assetData?.count ?? 0), countStyle: .file))
                        .font(.system(size: 12 * s))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ShortcutContent: View {
    let item: CanvasItem
    @Environment(\.canvasScale) private var s

    var body: some View {
        CardSurface {
            Label(item.text.isEmpty ? "바로가기" : item.text, systemImage: "arrow.turn.up.right")
                .font(.system(size: 15 * s, weight: .semibold))
                .lineLimit(2)
        }
    }
}

/// A child board as a card. Task and event boards show their checkbox or time.
private struct BoardCardContent: View {
    let board: Board
    let toggle: (Board) -> Void
    @Environment(\.canvasScale) private var s

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 6 * s) {
                HStack(spacing: 6 * s) {
                    if board.role == .task {
                        Button { toggle(board) } label: {
                            Image(systemName: icon)
                                .foregroundStyle(board.isCompleted ? Color.accentColor : .secondary)
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Image(systemName: icon)
                            .foregroundStyle(board.category?.tint ?? .secondary)
                    }
                    Text(board.displayTitle)
                        .lineLimit(2)
                        .strikethrough(board.isCompleted)
                        .foregroundStyle(board.isCompleted || board.title.isEmpty ? .secondary : .primary)
                    if board.hasNotes && board.role != .board { Text("📝") }
                }
                .font(.system(size: 16 * s, weight: .semibold))

                if let detail {
                    Text(detail)
                        .font(.system(size: 12 * s))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if board.role == .board, !board.subBoards.isEmpty {
                    Label("\(board.subBoards.count)", systemImage: "square.on.square")
                        .font(.system(size: 11 * s))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var icon: String {
        switch board.role {
        case .board: "square.on.square"
        case .task: board.isCompleted ? "checkmark.circle.fill" : "circle"
        case .event: "calendar"
        }
    }

    private var detail: String? {
        switch board.role {
        case .board: return nil
        case .task:
            return board.dueDate.map { "마감 " + $0.formatted(date: .abbreviated, time: board.hasDueTime ? .shortened : .omitted) }
        case .event:
            guard let start = board.startDate else { return nil }
            return start.formatted(date: .abbreviated, time: board.isAllDay ? .omitted : .shortened)
        }
    }
}

/// Renders markdown blocks: headings, lists, checklists, quotes, code, paragraphs.
struct MarkdownText: View {
    let markdown: String
    var baseSize: CGFloat = 15

    var body: some View {
        VStack(alignment: .leading, spacing: baseSize * 0.4) {
            ForEach(Array(markdown.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                lineView(line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func lineView(_ raw: String) -> some View {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("### ") {
            inline(String(line.dropFirst(4))).font(.system(size: baseSize * 1.1, weight: .semibold))
        } else if line.hasPrefix("## ") {
            inline(String(line.dropFirst(3))).font(.system(size: baseSize * 1.25, weight: .bold))
        } else if line.hasPrefix("# ") {
            inline(String(line.dropFirst(2))).font(.system(size: baseSize * 1.5, weight: .bold))
        } else if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") {
            let done = !line.hasPrefix("- [ ] ")
            HStack(alignment: .firstTextBaseline, spacing: baseSize * 0.4) {
                Image(systemName: done ? "checkmark.square.fill" : "square")
                    .foregroundStyle(done ? Color.accentColor : .secondary)
                inline(String(line.dropFirst(6)))
                    .strikethrough(done)
                    .foregroundStyle(done ? .secondary : .primary)
            }
            .font(.system(size: baseSize))
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
            HStack(alignment: .firstTextBaseline, spacing: baseSize * 0.4) {
                Text("•")
                inline(String(line.dropFirst(2)))
            }
            .font(.system(size: baseSize))
        } else if line.hasPrefix("> ") {
            inline(String(line.dropFirst(2)))
                .font(.system(size: baseSize))
                .foregroundStyle(.secondary)
                .padding(.leading, baseSize * 0.6)
                .overlay(alignment: .leading) { Rectangle().fill(.tertiary).frame(width: 3) }
        } else if line.isEmpty {
            Color.clear.frame(height: baseSize * 0.2)
        } else {
            inline(line).font(.system(size: baseSize))
        }
    }

    /// Bold, italic, code, links and [[board links]] inside a line.
    private func inline(_ text: String) -> Text {
        let linked = text.replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "**$1**", options: .regularExpression)
        let attributed = (try? AttributedString(markdown: linked, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        return Text(attributed)
    }
}

