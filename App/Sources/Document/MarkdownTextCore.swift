import SwiftUI
import BoardCore
#if canImport(UIKit)
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#else
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#endif

/// The text of a document with its format showing in place: the source stays plain Markdown, and the
/// signs around it shrink to nothing unless the caret is at them. The same layout draws a document
/// being read and being written, so nothing moves when typing starts or ends.
///
/// TextKit 1 on purpose: it draws bullets, boxes and tables from one layout manager on both platforms.
final class MarkdownTextCore {
    let storage = NSTextStorage()
    let layout = MarkdownLayoutManager()
    let container = EndlessContainer(size: CGSize(width: 288, height: CGFloat.greatestFiniteMagnitude))
    let look: MarkdownLook

    private(set) var source = ""
    private(set) var lines: [LiveLine] = LiveMarkdown.lines("")
    private var texts: [String] = [""]
    private var keys: [Key] = []

    /// Everything that changes how a line is drawn. Lines whose key is unchanged are left alone.
    private struct Key: Equatable {
        var kind: LiveLine.Kind
        var marker: Int
        var depth: Int
        var text: String
        /// The selection, on a line that may have signs to show around it.
        var selection: NSRange?
        /// The caret is in this block: show its source.
        var isOpen: Bool
        /// Only tables depend on the width.
        var width: CGFloat
    }

    init(baseSize: CGFloat) {
        look = MarkdownLook(base: baseSize)
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        layout.allowsNonContiguousLayout = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
    }

    /// The height a document needs at this width.
    static func height(of markdown: String, width: CGFloat, baseSize: CGFloat) -> CGFloat {
        let core = MarkdownTextCore(baseSize: baseSize)
        core.width = width
        core.replaceAll(with: LiveMarkdown.normalized(markdown))
        core.update(selection: nil)
        return core.contentHeight
    }

    var width: CGFloat {
        get { container.size.width }
        set { if container.size.width != newValue { container.size = CGSize(width: newValue, height: .greatestFiniteMagnitude) } }
    }

    var contentHeight: CGFloat {
        layout.ensureLayout(for: container)
        return max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY, look.lineHeight(.paragraph)).rounded(.up)
    }

    // MARK: Styling

    /// A whole new text. It comes in plain, so the next `update` styles every line, also the unchanged ones.
    func replaceAll(with text: String) {
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        keys = []
    }

    /// Styles what changed since the last call. `selection` is `nil` while nobody is typing.
    /// Returns whether the text itself changed.
    @discardableResult
    func update(selection: NSRange?, marked: NSRange? = nil) -> Bool {
        let text = storage.string
        let changed = text != source
        if changed {
            source = text
            lines = LiveMarkdown.lines(text)
            texts = text.components(separatedBy: "\n")
        }
        let new = lines.indices.map { key(of: $0, selection) }
        let shared = min(new.count, keys.count)
        var first = 0
        while first < shared, new[first] == keys[first] { first += 1 }
        var same = 0
        while same < shared - first, new[new.count - 1 - same] == keys[keys.count - 1 - same] { same += 1 }
        keys = new
        var end = new.count - same
        guard first < end else { return changed }
        // A block is drawn as one piece.
        while first > 0, let group = lines[first].group, lines[first - 1].group == group { first -= 1 }
        while end < lines.count, let group = lines[end - 1].group, lines[end].group == group { end += 1 }

        storage.beginEditing()
        var i = first
        while i < end {
            if let group = lines[i].group {
                let start = i
                while i < end, lines[i].group == group { i += 1 }
                styleBlock(start..<i)
            } else {
                style(i)
                i += 1
            }
        }
        if let marked, marked.length > 0, NSMaxRange(marked) <= storage.length {
            storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: marked)
        }
        storage.endEditing()
        return changed
    }

    private func key(of index: Int, _ selection: NSRange?) -> Key {
        let line = lines[index], text = texts[index]
        func holds(_ range: NSRange) -> Bool {
            selection.map { $0.location >= range.location && NSMaxRange($0) <= NSMaxRange(range) } ?? false
        }
        var isOpen = false
        var inside: NSRange?
        switch line.kind {
        case .fence, .code, .table: isOpen = holds(line.group ?? line.range)
        case .rule: isOpen = holds(line.range)
        default:
            if let selection, holds(line.range), text.utf8.contains(where: { MarkdownLook.signs.contains($0) }) {
                inside = NSRange(location: selection.location - line.range.location, length: selection.length)
            }
        }
        return Key(kind: line.kind, marker: line.marker, depth: line.depth, text: text, selection: inside,
                   isOpen: isOpen, width: line.kind == .table ? width : 0)
    }

    /// The line with its line break, which carries the paragraph's format too.
    private func fullRange(_ index: Int) -> NSRange {
        let range = lines[index].range
        return NSRange(location: range.location, length: range.length + (index + 1 < lines.count ? 1 : 0))
    }

    private func style(_ index: Int) {
        let line = lines[index], key = keys[index]
        let full = fullRange(index)
        guard full.length > 0 else { return }
        storage.setAttributes(look.attributes(line, text: texts[index]), range: full)
        let marker = NSRange(location: line.range.location, length: line.marker)
        switch line.kind {
        case .rule:
            guard !key.isOpen else { storage.addAttribute(.foregroundColor, value: look.ink3, range: full); return }
            hide(line.range)
            decorate(full, .rule)
            return
        case .numbered:
            storage.addAttribute(.foregroundColor, value: look.ink2, range: marker)
            hide(NSRange(location: marker.location, length: texts[index].prefix { $0 == " " || $0 == "\t" }.utf16.count))
        case .bullet, .check, .heading, .quote: hide(marker)
        default: break
        }
        switch line.kind {
        case .bullet: decorate(full, .bullet(depth: line.depth))
        case .check(let done): decorate(full, .check(depth: line.depth, done: done))
        default: break
        }
        let start = line.contentStart
        let words = (texts[index] as NSString).substring(from: line.marker)
        let selection = key.selection.map { NSRange(location: $0.location + line.range.location, length: $0.length) }
        look.styleSpans(words, in: storage, at: start, selection: selection, isHeading: line.isHeading)
    }

    private func styleBlock(_ block: Range<Int>) {
        let first = lines[block.lowerBound]
        let whole = NSRange(location: first.range.location,
                            length: NSMaxRange(fullRange(block.upperBound - 1)) - first.range.location)
        guard whole.length > 0 else { return }
        let isOpen = keys[block.lowerBound].isOpen
        switch first.kind {
        case .quote:
            block.forEach(style)
            decorate(whole, .quote)
        case .table where !isOpen:
            guard let table = first.table else { return }
            // The source is folded away, and the table is drawn in the room of its first line.
            let drawn = TableDrawing(table, width: width, look: look)
            storage.setAttributes(look.folded(height: 0.01), range: whole)
            storage.addAttribute(.paragraphStyle, value: look.paragraph(height: drawn.height, spacing: look.gap), range: fullRange(block.lowerBound))
            decorate(fullRange(block.lowerBound), .table(drawn))
        case .table:
            for index in block where fullRange(index).length > 0 {
                storage.setAttributes(look.attributes(lines[index], text: texts[index]), range: fullRange(index))
            }
        default:
            for index in block where fullRange(index).length > 0 {
                let line = lines[index]
                let folds = line.kind == .fence && !isOpen
                storage.setAttributes(folds ? look.folded(height: 8 * look.k) : look.attributes(line, text: texts[index]), range: fullRange(index))
            }
            decorate(whole, .code)
        }
    }

    private func hide(_ range: NSRange) {
        guard range.length > 0 else { return }
        storage.addAttributes(MarkdownLook.hidden, range: range)
    }

    private func decorate(_ range: NSRange, _ kind: LineDecoration.Kind) {
        storage.addAttribute(.lineDecoration, value: LineDecoration(kind, look: look), range: range)
    }

    /// What newly typed letters look like until the line is styled; also the size of the caret on an empty line.
    func typingAttributes(at position: Int) -> [NSAttributedString.Key: Any] {
        let index = LiveMarkdown.index(of: position, in: lines)
        return look.attributes(lines[index], text: texts[index])
    }

    // MARK: Places

    /// Where the caret at `position` is drawn.
    func caretRect(at position: Int) -> CGRect {
        let index = LiveMarkdown.index(of: position, in: lines)
        let size = look.font(lines[index].kind).pointSize * 1.25
        layout.ensureLayout(for: container)
        let length = storage.length
        if position >= length, length == 0 || (source as NSString).character(at: length - 1) == 10 {
            let extra = layout.extraLineFragmentRect
            let top = extra.height > 0 ? extra.minY : 0
            return CGRect(x: extra.minX, y: top + look.lineHeight(lines[index].kind) - size, width: 2, height: size)
        }
        let glyph = layout.glyphIndexForCharacter(at: min(position, length - 1))
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let x = position >= length ? layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).maxX
            : line.minX + layout.location(forGlyphAt: glyph).x
        let style = storage.attribute(.paragraphStyle, at: min(position, length - 1), effectiveRange: nil) as? NSParagraphStyle
        let height = style?.minimumLineHeight ?? line.height
        return CGRect(x: x, y: line.minY + max(0, height - size), width: 2, height: min(size, max(height, 2)))
    }

    /// The place in the text nearest to a point.
    func position(at point: CGPoint) -> Int {
        guard storage.length > 0 else { return 0 }
        layout.ensureLayout(for: container)
        if point.y >= max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY) { return storage.length }
        var fraction: CGFloat = 0
        var index = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &fraction)
        let text = source as NSString
        if fraction > 0.5, index < text.length, text.character(at: index) != 10 {
            index = NSMaxRange(text.rangeOfComposedCharacterSequence(at: index))
        }
        return max(index, lines[LiveMarkdown.index(of: index, in: lines)].hiddenEnd)
    }

    /// The checklist line whose box is at a point.
    func checkbox(at point: CGPoint) -> Int? {
        guard storage.length > 0 else { return nil }
        layout.ensureLayout(for: container)
        let index = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        let line = lines[LiveMarkdown.index(of: index, in: lines)]
        guard case .check = line.kind else { return nil }
        let row = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: line.range.location), effectiveRange: nil)
        let box = look.markerBox(in: row, depth: line.depth).insetBy(dx: -8, dy: -8)
        return box.contains(point) ? line.range.location : nil
    }

    /// The web address at a place in the text.
    func link(at position: Int) -> URL? {
        let index = LiveMarkdown.index(of: position, in: lines)
        let line = lines[index]
        for span in LiveMarkdown.spans(texts[index], offset: line.range.location).reversed() {
            if case .link(let address) = span.kind, span.range.location <= position, NSMaxRange(span.range) >= position {
                return URL(string: address.contains("://") || address.contains(":") ? address : "https://" + address)
            }
        }
        return nil
    }

    /// Keeps the caret out of a hidden marker: it has no width, so a caret in it would seem stuck.
    func snapped(_ position: Int, from old: Int) -> Int {
        guard storage.length == (source as NSString).length else { return position }
        let line = lines[LiveMarkdown.index(of: position, in: lines)]
        let start = line.hiddenEnd
        guard position < start else { return position }
        // The left arrow goes on to the line before.
        if old == start, position == start - 1, line.range.location > 0 { return line.range.location - 1 }
        return start
    }
}

/// Always as tall as its text. A text view that doesn't scroll cuts its container down to its own
/// height, and the lines below would never be laid out, so the card could not grow with them.
final class EndlessContainer: NSTextContainer {
    override var size: CGSize {
        get { super.size }
        set { super.size = CGSize(width: newValue.width, height: .greatestFiniteMagnitude) }
    }
}

extension LiveLine {
    var isHeading: Bool { if case .heading = kind { true } else { false } }

    /// Where the hidden signs at the start of the line end. A number stays visible, so it can be edited.
    fileprivate var hiddenEnd: Int { kind == .numbered ? range.location : contentStart }
}

// MARK: - Look

/// Fonts, colours and spacing of a document, in the Graphite scale (H1 New York 20 : body 13).
final class MarkdownLook {
    let base: CGFloat
    /// Multiplier from the 13pt reference body.
    let k: CGFloat
    let ink = PlatformColor(Palette.ink), ink2 = PlatformColor(Palette.ink2), ink3 = PlatformColor(Palette.ink3)
    let ink4 = PlatformColor(Palette.ink4), fill = PlatformColor(Palette.fill), surface = PlatformColor(Palette.surface)
    let hairline = PlatformColor(Palette.hairlineStrong)

    init(base: CGFloat) {
        self.base = base
        k = base / 13
    }

    /// A line with none of these has nothing to show or hide inside it: * _ ~ ` [
    static let signs: Set<UInt8> = [42, 95, 126, 96, 91]
    static let hidden: [NSAttributedString.Key: Any] = [
        .font: PlatformFont.systemFont(ofSize: 0.01), .foregroundColor: PlatformColor.clear,
    ]

    var gap: CGFloat { 0.4 * base }
    private var step: CGFloat { 16 * k }

    func font(_ kind: LiveLine.Kind) -> PlatformFont {
        switch kind {
        case .heading(1):
            let plain = PlatformFont.systemFont(ofSize: 20 * k, weight: .semibold)
            guard let serif = plain.fontDescriptor.withDesign(.serif) else { return plain }
            #if canImport(UIKit)
            return UIFont(descriptor: serif, size: 20 * k)
            #else
            return NSFont(descriptor: serif, size: 20 * k) ?? plain
            #endif
        case .heading(2): return .systemFont(ofSize: 15 * k, weight: .semibold)
        case .heading: return .systemFont(ofSize: base, weight: .semibold)
        case .code, .fence, .table: return .monospacedSystemFont(ofSize: 12 * k, weight: .regular)
        default: return .systemFont(ofSize: base)
        }
    }

    /// Fixed for each kind of line, so a line doesn't jump when the first Hangul letter or an emoji lands in it.
    func lineHeight(_ kind: LiveLine.Kind) -> CGFloat {
        let text = font(kind).pointSize * 1.3
        switch kind {
        case .heading(1), .heading(2): return text + 5 * k
        default: return text
        }
    }

    func paragraph(height: CGFloat, spacing: CGFloat = 0, lineSpacing: CGFloat = 0, first: CGFloat = 0, rest: CGFloat = 0) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = height
        style.maximumLineHeight = height
        style.paragraphSpacing = spacing
        style.lineSpacing = lineSpacing
        style.firstLineHeadIndent = first
        style.headIndent = rest
        style.lineBreakStrategy = .hangulWordPriority
        return style
    }

    func folded(height: CGFloat) -> [NSAttributedString.Key: Any] {
        MarkdownLook.hidden.merging([.paragraphStyle: paragraph(height: height)]) { $1 }
    }

    func attributes(_ line: LiveLine, text: String) -> [NSAttributedString.Key: Any] {
        let font = font(line.kind)
        let height = lineHeight(line.kind)
        let indent = CGFloat(line.depth) * step
        var color = ink
        let style: NSParagraphStyle
        switch line.kind {
        case .bullet: style = paragraph(height: height, spacing: gap, lineSpacing: 4 * k, first: indent + 14 * k, rest: indent + 14 * k)
        case .check(let done):
            style = paragraph(height: height, spacing: gap, lineSpacing: 4 * k, first: indent + 18 * k, rest: indent + 18 * k)
            if done { color = ink3 }
        case .numbered:
            let label = String(text.prefix(line.marker)).trimmingCharacters(in: .whitespaces) + " "
            let width = (label as NSString).size(withAttributes: [.font: font]).width
            style = paragraph(height: height, spacing: gap, lineSpacing: 4 * k, first: indent, rest: indent + width)
        case .quote:
            style = paragraph(height: height, spacing: gap, lineSpacing: 4 * k, first: 12 * k, rest: 12 * k)
            color = ink2
        case .code, .fence:
            let code = NSMutableParagraphStyle()
            code.setParagraphStyle(paragraph(height: height, lineSpacing: 3 * k, first: 10 * k, rest: 10 * k))
            code.tailIndent = -10 * k
            style = code
            if line.kind == .fence { color = ink3 }
        case .table:
            style = paragraph(height: height, lineSpacing: 3 * k)
            color = ink2
        case .heading(let level):
            style = paragraph(height: height, spacing: gap, lineSpacing: 2 * k)
            if level > 2 { color = ink2 }
        default: style = paragraph(height: height, spacing: gap, lineSpacing: 4 * k)
        }
        var result: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        if case .check(true) = line.kind {
            result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            result[.strikethroughColor] = ink4
        }
        return result
    }

    /// Bold, links… in `words`, which stand at `start` in `target`. Signs show only where the selection is.
    func styleSpans(_ words: String, in target: NSMutableAttributedString, at start: Int, selection: NSRange?, isHeading: Bool = false) {
        for span in LiveMarkdown.spans(words, offset: start) {
            func change(_ make: (PlatformFont) -> PlatformFont) {
                target.enumerateAttribute(.font, in: span.content) { value, range, _ in
                    if let font = value as? PlatformFont, font.pointSize > 1 { target.addAttribute(.font, value: make(font), range: range) }
                }
            }
            switch span.kind {
            case .bold, .boardLink: if !isHeading { change { .systemFont(ofSize: $0.pointSize, weight: .bold) } }
            case .italic: target.addAttribute(.obliqueness, value: 0.18, range: span.content) // Hangul has no italics
            case .strike:
                target.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: ink3], range: span.content)
            case .code: change { .monospacedSystemFont(ofSize: $0.pointSize * 12 / 13, weight: .regular) }
            case .link:
                target.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: ink3], range: span.content)
            }
            let isShown = selection.map { $0.location >= span.range.location && NSMaxRange($0) <= NSMaxRange(span.range) } ?? false
            for sign in [NSRange(location: span.range.location, length: span.open),
                         NSRange(location: NSMaxRange(span.range) - span.close, length: span.close)] where sign.length > 0 {
                if isShown { target.addAttribute(.foregroundColor, value: ink3, range: sign) } else { target.addAttributes(MarkdownLook.hidden, range: sign) }
            }
        }
    }

    /// The room of a bullet or a checkbox beside the first row of its line.
    func markerBox(in row: CGRect, depth: Int) -> CGRect {
        let size = 11 * k
        return CGRect(x: row.minX + CGFloat(depth) * step, y: row.minY + lineHeight(.paragraph) - base * 0.56 - size / 2, width: size, height: size)
    }
}

// MARK: - Drawing

extension NSAttributedString.Key {
    static let lineDecoration = NSAttributedString.Key("board.lineDecoration")
}

/// What is drawn behind or beside a line in place of its signs.
final class LineDecoration: NSObject {
    enum Kind { case bullet(depth: Int), check(depth: Int, done: Bool), quote, code, rule, table(TableDrawing) }
    let kind: Kind
    let look: MarkdownLook

    init(_ kind: Kind, look: MarkdownLook) {
        self.kind = kind
        self.look = look
    }

    /// `first` and `last`: the first and last row of the lines this belongs to.
    func draw(first: CGRect, last: CGRect, width: CGFloat, in context: CGContext) {
        let k = look.k
        switch kind {
        case .bullet(let depth):
            let box = look.markerBox(in: first, depth: depth)
            let size = 4 * k
            context.setFillColor(look.ink3.cgColor)
            context.fillEllipse(in: CGRect(x: box.minX + 2 * k, y: box.midY - size / 2, width: size, height: size))
        case .check(let depth, let done):
            let box = look.markerBox(in: first, depth: depth)
            let line = max(1, k)
            if done {
                context.setFillColor(look.ink3.cgColor)
                context.addPath(CGPath(roundedRect: box, cornerWidth: 2 * k, cornerHeight: 2 * k, transform: nil))
                context.fillPath()
                context.setStrokeColor(look.surface.cgColor)
                context.setLineWidth(1.4 * k)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.move(to: CGPoint(x: box.minX + 2.6 * k, y: box.midY + 0.2 * k))
                context.addLine(to: CGPoint(x: box.minX + 4.6 * k, y: box.midY + 2.2 * k))
                context.addLine(to: CGPoint(x: box.minX + 8.4 * k, y: box.midY - 2.2 * k))
                context.strokePath()
            } else {
                context.setStrokeColor(look.ink3.cgColor)
                context.setLineWidth(line)
                context.addPath(CGPath(roundedRect: box.insetBy(dx: line / 2, dy: line / 2), cornerWidth: 2 * k, cornerHeight: 2 * k, transform: nil))
                context.strokePath()
            }
        case .quote:
            let bottom = last.minY + look.lineHeight(.quote)
            context.setFillColor(look.ink4.cgColor)
            context.fill(CGRect(x: first.minX, y: first.minY, width: 2 * k, height: bottom - first.minY))
        case .code:
            context.setFillColor(look.fill.cgColor)
            context.addPath(CGPath(roundedRect: CGRect(x: first.minX, y: first.minY, width: width, height: last.maxY - first.minY),
                                   cornerWidth: 4 * k, cornerHeight: 4 * k, transform: nil))
            context.fillPath()
        case .rule:
            context.setFillColor(look.hairline.cgColor)
            context.fill(CGRect(x: first.minX, y: first.minY + look.lineHeight(.rule) / 2, width: width, height: 0.5))
        case .table(let table): table.draw(at: first.origin, in: context)
        }
    }
}

/// A table laid out with wrapping cells and lines between the rows.
final class TableDrawing {
    let height: CGFloat
    private let look: MarkdownLook
    private let width: CGFloat
    private var cells: [(text: NSAttributedString, frame: CGRect)] = []
    private var rules: [CGFloat] = []

    init(_ table: MarkdownTable, width: CGFloat, look: MarkdownLook) {
        self.look = look
        self.width = width
        let k = look.k
        let gap = 12 * k
        let columns = CGFloat(max(1, table.header.count))
        let column = max(8, (width - gap * (columns - 1)) / columns)
        var y = 4 * k
        for (index, row) in ([table.header] + table.rows).enumerated() {
            if index > 0 {
                y += 6 * k
                rules.append(y)
                y += 6 * k
            }
            var tallest = 15 * k
            for (place, text) in row.enumerated() {
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 2 * k
                style.lineBreakStrategy = .hangulWordPriority
                switch table.alignments[place] {
                case .leading: style.alignment = .left
                case .center: style.alignment = .center
                case .trailing: style.alignment = .right
                }
                let cell = NSMutableAttributedString(string: text, attributes: [
                    .font: PlatformFont.systemFont(ofSize: 12 * k, weight: index == 0 ? .semibold : .regular),
                    .foregroundColor: index == 0 ? look.ink2 : look.ink, .paragraphStyle: style,
                ])
                look.styleSpans(text, in: cell, at: 0, selection: nil)
                let size = cell.boundingRect(with: CGSize(width: column, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                let height = size.height.rounded(.up)
                tallest = max(tallest, height)
                cells.append((cell, CGRect(x: CGFloat(place) * (column + gap), y: y, width: column, height: height)))
            }
            y += tallest
        }
        height = (y + 4 * k).rounded(.up)
    }

    func draw(at origin: CGPoint, in context: CGContext) {
        context.setFillColor(look.hairline.cgColor)
        for y in rules { context.fill(CGRect(x: origin.x, y: origin.y + y, width: width, height: 0.5)) }
        for cell in cells {
            cell.text.draw(with: cell.frame.offsetBy(dx: origin.x, dy: origin.y), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
    }
}

final class MarkdownLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphs, at: origin)
        #if canImport(UIKit)
        let current = UIGraphicsGetCurrentContext()
        #else
        let current = NSGraphicsContext.current?.cgContext
        #endif
        guard let context = current, let storage = textStorage, let container = textContainers.first else { return }
        let shown = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let everything = NSRange(location: 0, length: storage.length)
        var position = shown.location
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        while position < NSMaxRange(shown) {
            var range = NSRange()
            let value = storage.attribute(.lineDecoration, at: position, longestEffectiveRange: &range, in: everything)
            if let decoration = value as? LineDecoration {
                func row(_ character: Int) -> CGRect {
                    lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: character), effectiveRange: nil)
                }
                decoration.draw(first: row(range.location), last: row(NSMaxRange(range) - 1), width: container.size.width, in: context)
            }
            position = max(position + 1, NSMaxRange(range))
        }
        context.restoreGState()
    }
}
