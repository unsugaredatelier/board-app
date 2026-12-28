import SwiftUI
import SwiftData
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

/// Shared card chrome: `surface` fill, a true-pixel `hairline` border, radius 6, no shadow.
private struct CardSurface<Content: View>: View {
    enum Border { case hairline, borderless, dashed }

    var fill: Color = Palette.surface
    var border: Border = .hairline
    /// Corner radius in canvas points; `nil` = the card radius.
    var radius: CGFloat? = nil
    /// Inner padding in canvas points.
    var padding: CGFloat = 14
    /// Fades the bottom into the fill, for content that may be cut off.
    var fadeBottom = false
    @ViewBuilder let content: Content
    @Environment(\.canvasScale) private var s
    @Environment(\.metrics) private var metrics
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: (radius ?? metrics.cardCornerRadius) * s, style: .continuous)
        content
            .padding(padding * s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(fill, in: shape)
            .overlay(alignment: .bottom) {
                if fadeBottom {
                    LinearGradient(colors: [fill.opacity(0), fill], startPoint: .top, endPoint: .bottom)
                        .frame(height: 24 * s)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(shape)
            .overlay {
                switch border {
                case .hairline:
                    shape.strokeBorder(Palette.hairline, lineWidth: 1 / displayScale)
                case .dashed:
                    shape.strokeBorder(Palette.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [4 * s, 3 * s]))
                case .borderless:
                    EmptyView()
                }
            }
    }
}

/// Small tracked caps over a card's title: "DOC", "PDF", a link's host (mono).
private struct KindLabel: View {
    let text: String
    var mono = false
    @Environment(\.canvasScale) private var s

    var body: some View {
        Text(text)
            .font(mono ? CanvasType.mono(s) : CanvasType.kind(s))
            .tracking(mono ? 0 : (text.isHangul ? 0.3 : CanvasType.kindTracking) * s)
            .textCase(mono ? nil : .uppercase)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
    }
}

/// The paper "fold" in a sticky's bottom-right corner.
private struct FoldTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct StickyContent: View {
    @Bindable var item: CanvasItem
    let isEditing: Bool
    @Environment(\.canvasScale) private var s

    var body: some View {
        let ink = StickyColor.displayText(forHex: item.colorHex)
        CardSurface(fill: StickyColor.displayFill(forHex: item.colorHex), border: .borderless, radius: 2) {
            Group {
                if isEditing {
                    CardTextEditor(text: $item.text)
                } else if item.text.isEmpty {
                    Text("두 번 눌러 쓰기").foregroundStyle(ink.opacity(0.35))
                } else {
                    Text(item.text)
                }
            }
            .font(CanvasType.sticky(s))
            .lineSpacing(4 * s)
            .foregroundStyle(ink)
        }
        .overlay(alignment: .bottomTrailing) {
            FoldTriangle()
                .fill(Palette.paperDeep.opacity(0.6))
                .frame(width: 10 * s, height: 10 * s)
                .allowsHitTesting(false)
        }
        .onChange(of: item.text) { item.updatedAt = .now }
    }
}

/// Free text: no chrome at all.
private struct TextContent: View {
    @Bindable var item: CanvasItem
    let isEditing: Bool
    @Environment(\.canvasScale) private var s

    var body: some View {
        Group {
            if isEditing {
                CardTextEditor(text: $item.text, placeholder: "텍스트")
                    .foregroundStyle(Palette.ink)
            } else {
                Text(item.text.isEmpty ? "텍스트" : item.text)
                    .foregroundStyle(item.text.isEmpty ? Palette.ink3 : Palette.ink)
            }
        }
        .font(CanvasType.freeText(s))
        .tracking(-0.5 * s)
        .padding(4 * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .topLeading) { if isEditing { fittingHeight } }
        .onChange(of: item.text) { item.updatedAt = .now }
    }

    /// Free text has no box to scroll in, so its card grows as lines are added.
    private var fittingHeight: some View {
        Text(item.text.hasSuffix("\n") ? item.text + " " : item.text)
            .font(CanvasType.freeText(s))
            .tracking(-0.5 * s)
            .padding(4 * s)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { [s] in ($0.size.height / s).rounded(.up) } action: { height in
                if height > item.height { item.height = height }
            }
            .hidden()
            .accessibilityHidden(true)
    }
}

/// Markdown preview. Double-click opens the document mode.
struct DocumentPreview: View {
    let item: CanvasItem
    @Environment(\.canvasScale) private var s

    var body: some View {
        let parts = Self.split(item.markdown)
        CardSurface(padding: 16, fadeBottom: true) {
            VStack(alignment: .leading, spacing: 0) {
                KindLabel(text: "DOC")
                if item.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("두 번 눌러 쓰기")
                        .font(CanvasType.body(s))
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 8 * s)
                } else {
                    if let title = parts.title {
                        Text(title)
                            .font(CanvasType.docH1(s))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(3)
                            .padding(.top, 8 * s)
                        Hairline()
                            .padding(.horizontal, -16 * s)
                            .padding(.vertical, 10 * s)
                    } else {
                        Color.clear.frame(height: 8 * s)
                    }
                    if !parts.body.isEmpty {
                        MarkdownText(markdown: parts.body, baseSize: 13 * s)
                    }
                }
            }
        }
    }

    /// A leading "# Title" line becomes the card's title; the rest is the body.
    static func split(_ markdown: String) -> (title: String?, body: String) {
        var lines = markdown.components(separatedBy: "\n")
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        guard let first = lines.first?.trimmingCharacters(in: .whitespaces), first.hasPrefix("# ") else {
            return (nil, lines.joined(separator: "\n"))
        }
        lines.removeFirst()
        while let next = lines.first, next.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        return (String(first.dropFirst(2)), lines.joined(separator: "\n"))
    }
}

private struct LinkContent: View {
    let item: CanvasItem
    @Environment(\.canvasScale) private var s

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 8 * s) {
                HStack(alignment: .firstTextBaseline, spacing: 4 * s) {
                    KindLabel(text: host ?? "링크", mono: true)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9 * s, weight: .medium))
                        .foregroundStyle(Palette.ink3)
                        .accessibilityHidden(true)
                }
                Text(item.text.isEmpty ? (item.urlString ?? "주소 없음") : item.text)
                    .font(CanvasType.title(s))
                    .tracking(-0.1 * s)
                    .lineSpacing(2 * s)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
            }
        }
    }

    private var host: String? { item.urlString.flatMap { URL(string: $0) }?.host() }
}

private struct ImageContent: View {
    let item: CanvasItem
    @Environment(\.canvasScale) private var s
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4 * s, style: .continuous)
        Group {
            if let image = ThumbnailCache.shared.image(for: item, longSide: max(item.width, item.height) * s * displayScale) {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 20 * s))
                    .foregroundStyle(Palette.ink4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.paperDeep)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        // Keeps white images visible on paper, and every image in dark mode.
        .overlay { shape.strokeBorder(Palette.hairline, lineWidth: 1 / displayScale) }
    }
}

private struct FileContent: View {
    let item: CanvasItem
    @Environment(\.canvasScale) private var s

    var body: some View {
        CardSurface {
            VStack(alignment: .leading, spacing: 6 * s) {
                KindLabel(text: fileExtension)
                Text(item.fileName ?? "파일")
                    .font(CanvasType.title(s))
                    .tracking(-0.1 * s)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Text(ByteCountFormatter.string(fromByteCount: Int64(item.byteCount > 0 ? item.byteCount : (item.assetData?.count ?? 0)), countStyle: .file))
                    .font(CanvasType.mono(s))
                    .foregroundStyle(Palette.ink3)
            }
        }
    }

    private var fileExtension: String {
        let ext = item.fileName.map { URL(fileURLWithPath: $0).pathExtension } ?? ""
        return ext.isEmpty ? "파일" : ext
    }
}

/// An alias: dashed outline, no fill.
private struct ShortcutContent: View {
    let item: CanvasItem
    @Environment(\.canvasScale) private var s
    @Environment(\.modelContext) private var context
    @State private var path: String?

    var body: some View {
        CardSurface(fill: .clear, border: .dashed) {
            VStack(alignment: .leading, spacing: 6 * s) {
                KindLabel(text: "바로가기 →")
                Text(item.text.isEmpty ? "바로가기" : item.text)
                    .font(CanvasType.title(s))
                    .tracking(-0.1 * s)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                if let path {
                    Text(path)
                        .font(CanvasType.meta(s))
                        .foregroundStyle(Palette.ink2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .onAppear { path = lookUpPath() }
    }

    /// Where the target lives: "Projects / 이사 준비".
    private func lookUpPath() -> String? {
        if let cardID = item.targetItemID {
            var descriptor = FetchDescriptor<CanvasItem>(predicate: #Predicate { $0.id == cardID })
            descriptor.fetchLimit = 1
            guard let home = (try? context.fetch(descriptor))?.first?.board else { return nil }
            return Self.path(of: home, includeSelf: true)
        }
        if let boardID = item.targetBoardID {
            var descriptor = FetchDescriptor<Board>(predicate: #Predicate { $0.id == boardID })
            descriptor.fetchLimit = 1
            guard let target = (try? context.fetch(descriptor))?.first else { return nil }
            return Self.path(of: target, includeSelf: false)
        }
        return nil
    }

    private static func path(of board: Board, includeSelf: Bool) -> String? {
        let parts = [board.category?.displayName].compactMap { $0 }
            + board.ancestors.reversed().map(\.displayTitle)
            + (includeSelf ? [board.displayTitle] : [])
        return parts.isEmpty ? nil : parts.joined(separator: " / ")
    }
}

/// A child board as a card: a sub-board (with a "stack" cue), a task or an event.
private struct BoardCardContent: View {
    let board: Board
    let toggle: (Board) -> Void
    @Environment(\.canvasScale) private var s
    @Environment(\.metrics) private var metrics
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        switch board.role {
        case .board: subBoardCard
        case .task: taskCard
        case .event: eventCard
        }
    }

    // MARK: Sub-board

    private var subBoardCard: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.cardCornerRadius * s, style: .continuous)
        return CardSurface {
            VStack(alignment: .leading, spacing: 8 * s) {
                Text(board.displayTitle)
                    .font(CanvasType.title(s))
                    .tracking(-0.1 * s)
                    .lineSpacing(2 * s)
                    .foregroundStyle(board.title.isEmpty ? Palette.ink3 : Palette.ink)
                    .lineLimit(2)
                ForEach(openTasks.prefix(3)) { task in
                    HStack(alignment: .center, spacing: 6 * s) {
                        Circle()
                            .strokeBorder(Palette.ink3, lineWidth: 1)
                            .frame(width: 8 * s, height: 8 * s)
                        Text(task.displayTitle)
                            .font(CanvasType.body(s))
                            .foregroundStyle(Palette.ink2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if !summary.isEmpty {
                    Text(summary)
                        .font(CanvasType.meta(s))
                        .foregroundStyle(Palette.ink3)
                        .lineLimit(1)
                }
            }
        }
        // The second sheet behind: a board holds more inside.
        .background {
            shape
                .fill(Palette.surface)
                .overlay { shape.strokeBorder(Palette.hairline, lineWidth: 1 / displayScale) }
                .offset(x: 4 * s, y: 4 * s)
        }
    }

    private var openTasks: [Board] {
        board.treeChildren.filter { $0.role == .task && !$0.isCompleted }
    }

    /// e.g. "보드 2 · 태스크 3 · 카드 5"
    private var summary: String {
        let children = board.children ?? []
        let boards = children.filter { $0.role == .board }.count
        let tasks = children.filter { $0.role == .task && !$0.isCompleted }.count
        let cards = (board.items ?? []).filter { $0.kind != .arrow }.count
        return [boards > 0 ? "보드 \(boards)" : nil,
                tasks > 0 ? "태스크 \(tasks)" : nil,
                cards > 0 ? "카드 \(cards)" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Task

    private var taskCard: some View {
        let overdue = TaskQuery.isOverdue(board)
        let box: CGFloat = 14 * s
        return CardSurface {
            VStack(alignment: .leading, spacing: 4 * s) {
                HStack(alignment: .firstTextBaseline, spacing: 8 * s) {
                    Button { toggle(board) } label: {
                        Checkbox(done: board.isCompleted, overdue: overdue, size: box)
                    }
                    .buttonStyle(.plain)
                    // Stays easy to hit when zoomed out.
                    .contentShape(Rectangle().inset(by: -max(0, (metrics.minHitTarget - box) / 2)))
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 * s }
                    .accessibilityLabel(board.isCompleted ? "완료 취소" : "완료")

                    Text(board.displayTitle)
                        .font(CanvasType.taskTitle(s))
                        .strikethrough(board.isCompleted, color: Palette.ink4)
                        .foregroundStyle(board.isCompleted || board.title.isEmpty ? Palette.ink3 : Palette.ink)
                        .lineLimit(2)
                }
                if hasMeta {
                    HStack(alignment: .firstTextBaseline, spacing: 4 * s) {
                        if let detail = ScheduleFormat.detail(for: board) {
                            Text(detail)
                                .font(CanvasType.meta(s))
                                .foregroundStyle(overdue ? Palette.accent : Palette.ink2)
                                .lineLimit(1)
                        }
                        glyphs
                    }
                    .padding(.leading, box + 8 * s)
                }
            }
        }
    }

    private var hasMeta: Bool {
        ScheduleFormat.detail(for: board) != nil || board.recurrence != nil || board.hasActiveReminders || board.hasNotes
    }

    @ViewBuilder
    private var glyphs: some View {
        if board.recurrence != nil {
            Image(systemName: "repeat")
                .font(.system(size: 10 * s))
                .foregroundStyle(Palette.ink3)
                .accessibilityLabel("반복")
        }
        if board.hasActiveReminders {
            Image(systemName: "bell")
                .font(.system(size: 10 * s))
                .foregroundStyle(Palette.ink3)
                .accessibilityLabel("알림")
        }
        if board.hasNotes {
            Image(systemName: "text.alignleft")
                .font(.system(size: 10 * s))
                .foregroundStyle(Palette.ink3)
                .accessibilityLabel("메모 있음")
        }
    }

    // MARK: Event

    private var eventCard: some View {
        let start = board.startDate
        let today = start.map { Calendar.current.isDateInToday($0) } ?? false
        return CardSurface {
            HStack(alignment: .center, spacing: 12 * s) {
                VStack(spacing: 2 * s) {
                    Text(start.map { String(Calendar.current.component(.day, from: $0)) } ?? "–")
                        .font(.system(size: 22 * s, weight: .light).monospacedDigit())
                        .foregroundStyle(today ? Palette.accent : Palette.ink)
                    if let start {
                        Text(start.formatted(.dateTime.weekday(.abbreviated)))
                            .font(CanvasType.kind(s))
                            .tracking(CanvasType.kindTracking * s)
                            .textCase(.uppercase)
                            .foregroundStyle(Palette.ink3)
                    }
                }
                .lineLimit(1)
                .frame(width: 40 * s)

                Rectangle()
                    .fill(today ? Palette.accent : Palette.hairline)
                    .frame(width: today ? 1 : 1 / displayScale)

                VStack(alignment: .leading, spacing: 4 * s) {
                    Text(board.displayTitle)
                        .font(CanvasType.taskTitle(s))
                        .foregroundStyle(board.title.isEmpty ? Palette.ink3 : Palette.ink)
                        .lineLimit(2)
                    HStack(alignment: .firstTextBaseline, spacing: 4 * s) {
                        if let time = eventTime {
                            Text(time)
                                .font(CanvasType.meta(s))
                                .foregroundStyle(Palette.ink2)
                                .lineLimit(1)
                        }
                        glyphs
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// "12월 · 오후 7:00–오후 8:00", or "12월 · 종일".
    private var eventTime: String? {
        guard let start = board.startDate else { return nil }
        let month = start.formatted(.dateTime.month(.abbreviated))
        if board.isAllDay { return month + " · 종일" }
        let end = board.endDate.map { "–" + $0.formatted(date: .omitted, time: .shortened) } ?? ""
        return month + " · " + start.formatted(date: .omitted, time: .shortened) + end
    }
}

/// Image cards decode a downsized copy once and reuse it, instead of decoding the full
/// photo on every zoom step.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, PlatformImage>()

    init() { cache.totalCostLimit = 400_000_000 }

    /// `longSide`: pixels the picture covers on screen. A picture enlarged past the usual copy
    /// gets a sharper one.
    func image(for item: CanvasItem, longSide: CGFloat = 0) -> PlatformImage? {
        guard let data = item.assetData else { return nil }
        let maxPixel = longSide > 1600 ? 4096 : 1600
        let key = "\(item.id.uuidString)-\(data.count)-\(maxPixel)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let image = Self.downsample(data, maxPixel: maxPixel) else { return nil }
        cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height) * 4)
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
/// `baseSize` is the body size; headings follow the Graphite scale (H1 New York 20 : body 13).
struct MarkdownText: View {
    let markdown: String
    var baseSize: CGFloat = 15

    /// Multiplier from the 13pt reference body.
    private var k: CGFloat { baseSize / 13 }

    var body: some View {
        VStack(alignment: .leading, spacing: baseSize * 0.4) {
            ForEach(Array(markdown.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                lineView(line)
            }
        }
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func lineView(_ raw: String) -> some View {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("### ") {
            inline(String(line.dropFirst(4)))
                .font(.system(size: 13 * k, weight: .semibold))
                .foregroundStyle(Palette.ink2)
        } else if line.hasPrefix("## ") {
            inline(String(line.dropFirst(3)))
                .font(.system(size: 15 * k, weight: .semibold))
                .padding(.top, 4 * k)
        } else if line.hasPrefix("# ") {
            inline(String(line.dropFirst(2)))
                .font(.system(size: 20 * k, weight: .semibold, design: .serif))
                .padding(.top, 4 * k)
        } else if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") {
            let done = !line.hasPrefix("- [ ] ")
            let box = RoundedRectangle(cornerRadius: 2 * k, style: .continuous)
            HStack(alignment: .firstTextBaseline, spacing: 6 * k) {
                Group {
                    if done {
                        box.fill(Palette.ink3)
                    } else {
                        box.strokeBorder(Palette.ink3, lineWidth: max(1, k))
                    }
                }
                .frame(width: 11 * k, height: 11 * k)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.bottom] - 1 * k }
                .accessibilityLabel(done ? "완료" : "미완료")
                inline(String(line.dropFirst(6)))
                    .strikethrough(done, color: Palette.ink4)
                    .foregroundStyle(done ? Palette.ink3 : Palette.ink)
            }
            .font(.system(size: baseSize))
            .lineSpacing(4 * k)
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
            HStack(alignment: .firstTextBaseline, spacing: 6 * k) {
                Text("•").foregroundStyle(Palette.ink3)
                inline(String(line.dropFirst(2)))
            }
            .font(.system(size: baseSize))
            .lineSpacing(4 * k)
        } else if line.hasPrefix("> ") {
            inline(String(line.dropFirst(2)))
                .font(.system(size: baseSize))
                .lineSpacing(4 * k)
                .foregroundStyle(Palette.ink2)
                .padding(.leading, 10 * k)
                .overlay(alignment: .leading) { Rectangle().fill(Palette.ink4).frame(width: 2 * k) }
        } else if line.isEmpty {
            Color.clear.frame(height: baseSize * 0.2)
        } else {
            inline(line)
                .font(.system(size: baseSize))
                .lineSpacing(4 * k)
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
