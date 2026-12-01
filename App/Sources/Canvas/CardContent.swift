import SwiftUI
import BoardCore
import BoardData
import UniformTypeIdentifiers
import ImageIO
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.cardCornerRadius * s, style: .continuous)
        let dark = colorScheme == .dark
        content
            .padding(12 * s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Dark mode: shadows vanish on a black canvas, so cards are lifted with a lighter fill and a hairline.
            .background(dark && isDefaultFill ? AnyShapeStyle(Color(white: 0.16)) : fill, in: shape)
            .overlay {
                if stroke {
                    shape.strokeBorder(dark ? AnyShapeStyle(Color.white.opacity(0.1)) : AnyShapeStyle(.separator),
                                       lineWidth: dark ? 1 : 0.5)
                }
            }
            .clipShape(shape)
    }

    private var isDefaultFill: Bool { stroke }
}

private struct StickyContent: View {
    @Bindable var item: CanvasItem
    let isEditing: Bool
    @Environment(\.canvasScale) private var s
    @Environment(\.colorScheme) private var colorScheme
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
        .brightness(colorScheme == .dark ? -0.08 : 0)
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
            if let image = ThumbnailCache.shared.image(for: item) {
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
                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.byteCount > 0 ? item.byteCount : (item.assetData?.count ?? 0)), countStyle: .file))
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

/// A child board as a card. Task and event boards show their checkbox or time;
/// plain boards show their category color, what's inside and the first open tasks.
private struct BoardCardContent: View {
    let board: Board
    let toggle: (Board) -> Void
    @Environment(\.canvasScale) private var s
    @Environment(\.metrics) private var metrics

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 6 * s) {
                HStack(alignment: .firstTextBaseline, spacing: 6 * s) {
                    if board.role == .task {
                        Button { toggle(board) } label: {
                            Image(systemName: icon)
                                .foregroundStyle(board.isCompleted ? Color.accentColor : .secondary)
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .buttonStyle(.plain)
                        // Stays easy to hit when zoomed out.
                        .contentShape(Rectangle().inset(by: -max(0, (metrics.minHitTarget - 16 * s) / 2)))
                        .accessibilityLabel(board.isCompleted ? "완료 취소" : "완료")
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
                        .foregroundStyle(TaskQuery.isOverdue(board) ? .red : .secondary)
                }
                if board.role == .board {
                    ForEach(openTasks.prefix(3)) { task in
                        Label(task.displayTitle, systemImage: "circle")
                            .font(.system(size: 13 * s))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if board.role == .board, !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 11 * s, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .overlay(alignment: .top) {
            if board.role == .board {
                Rectangle().fill(board.category?.tint ?? .secondary).frame(height: 4 * s)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: metrics.cardCornerRadius * s,
                                                      topTrailingRadius: metrics.cardCornerRadius * s,
                                                      style: .continuous))
            }
        }
    }

    private var openTasks: [Board] {
        board.treeChildren.filter { $0.role == .task && !$0.isCompleted }
    }

    /// e.g. "하위 보드 2 · 태스크 3 · 카드 5"
    private var summary: String {
        let children = board.children ?? []
        let boards = children.filter { $0.role == .board }.count
        let tasks = children.filter { $0.role == .task && !$0.isCompleted }.count
        let cards = (board.items ?? []).filter { $0.kind != .arrow }.count
        return [boards > 0 ? "하위 보드 \(boards)" : nil,
                tasks > 0 ? "태스크 \(tasks)" : nil,
                cards > 0 ? "카드 \(cards)" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var icon: String {
        switch board.role {
        case .board: board.subBoards.isEmpty ? "square.on.square" : "square.on.square.fill"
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

/// Image cards decode a downsized copy once and reuse it, instead of decoding the full
/// photo on every zoom step.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, PlatformImage>()

    init() { cache.countLimit = 200 }

    func image(for item: CanvasItem) -> PlatformImage? {
        guard let data = item.assetData else { return nil }
        let key = "\(item.id.uuidString)-\(data.count)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let image = Self.downsample(data, maxPixel: 1600) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    private static func downsample(_ data: Data, maxPixel: Int) -> PlatformImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        #if os(iOS)
        return UIImage(cgImage: cg)
        #else
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        #endif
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
        Text(InlineMarkdownCache.shared.attributed(text))
    }
}


/// Parsed inline markdown, kept so zooming (which re-renders every card) doesn't re-parse it.
@MainActor
final class InlineMarkdownCache {
    static let shared = InlineMarkdownCache()
    private let cache = NSCache<NSString, Box>()
    private final class Box { let value: AttributedString; init(_ v: AttributedString) { value = v } }

    init() { cache.countLimit = 4000 }

    func attributed(_ text: String) -> AttributedString {
        if let hit = cache.object(forKey: text as NSString) { return hit.value }
        let linked = text.replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "**$1**", options: .regularExpression)
        let value = (try? AttributedString(markdown: linked, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        cache.setObject(Box(value), forKey: text as NSString)
        return value
    }
}
