import Foundation

/// One source line of a document that is styled while it is typed. Ranges are UTF-16, like the text views'.
public struct LiveLine: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case paragraph, blank, heading(Int), bullet, numbered, check(Bool), quote, rule
        /// Part of a fenced block: the ``` lines themselves, and what is between them.
        case fence, code
        /// Any line of a table, the `|---|` one included.
        case table
    }

    /// Without the line break.
    public var range: NSRange
    public var kind: Kind
    /// Length of what stands for the format at the start of the line: "- [ ] ", "## ".
    public var marker: Int
    /// 0 for a top-level list item.
    public var depth: Int
    /// Every line of the code block, table or quote this line is part of.
    public var group: NSRange?
    /// On the first line of a table.
    public var table: MarkdownTable?

    /// Where the words start.
    public var contentStart: Int { range.location + marker }
    public var end: Int { range.location + range.length }

    public var isList: Bool {
        switch kind {
        case .bullet, .numbered, .check: true
        default: false
        }
    }
}

/// A stretch of bold, code, link… inside a line. `range` includes the signs around the words.
public struct LiveSpan: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case bold, italic, strike, code, link(String), boardLink }
    public var kind: Kind
    public var range: NSRange
    /// Lengths of the signs before and after the words.
    public var open: Int
    public var close: Int

    public init(kind: Kind, range: NSRange, open: Int, close: Int) {
        self.kind = kind; self.range = range; self.open = open; self.close = close
    }

    public var content: NSRange { NSRange(location: range.location + open, length: range.length - open - close) }
}

/// A change to make to the text, and what is selected after it.
public struct LiveEdit: Equatable, Sendable {
    public var range: NSRange
    public var text: String
    public var selection: NSRange

    public init(range: NSRange, text: String, selection: NSRange) {
        self.range = range; self.text = text; self.selection = selection
    }

    public func applied(to source: String) -> String {
        (source as NSString).replacingCharacters(in: range, with: text)
    }
}

/// Markdown as it is being typed: what every line is, and what Return, Backspace and the format buttons do.
public enum LiveMarkdown {
    /// Line breaks as the editor counts them.
    public static func normalized(_ text: String) -> String {
        // "\r\n" is one Character, so look at the bytes.
        guard text.utf8.contains(13) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    // MARK: Lines

    public static func lines(_ text: String) -> [LiveLine] {
        let sources = text.components(separatedBy: "\n")
        var result: [LiveLine] = []
        result.reserveCapacity(sources.count)
        var location = 0
        func append(_ index: Int, _ kind: LiveLine.Kind, marker: Int = 0, depth: Int = 0) {
            let length = sources[index].utf16.count
            result.append(LiveLine(range: NSRange(location: location, length: length), kind: kind, marker: marker, depth: depth))
            location += length + 1
        }
        func group(from first: Int) {
            let range = NSRange(location: result[first].range.location, length: result[result.count - 1].end - result[first].range.location)
            for i in first..<result.count { result[i].group = range }
        }
        var i = 0
        while i < sources.count {
            let first = result.count
            if isFence(sources[i]) {
                append(i, .fence)
                i += 1
                while i < sources.count {
                    let closes = isFence(sources[i])
                    append(i, closes ? .fence : .code)
                    i += 1
                    if closes { break }
                }
                group(from: first)
            } else if let (table, next) = Markdown.table(sources, at: i) {
                while i < next { append(i, .table); i += 1 }
                result[first].table = table
                group(from: first)
            } else {
                let (kind, marker, depth) = classify(sources[i])
                append(i, kind, marker: marker, depth: depth)
                i += 1
                if kind == .quote {
                    while i < sources.count {
                        let next = classify(sources[i])
                        guard next.kind == .quote else { break }
                        append(i, .quote, marker: next.marker)
                        i += 1
                    }
                    group(from: first)
                }
            }
        }
        return result
    }

    private static func isFence(_ line: String) -> Bool {
        line.drop { $0 == " " || $0 == "\t" }.hasPrefix("```")
    }

    private static let space: UInt16 = 32, tab: UInt16 = 9

    private static func classify(_ line: String) -> (kind: LiveLine.Kind, marker: Int, depth: Int) {
        let u = Array(line.utf16)
        var i = 0, width = 0
        while i < u.count, u[i] == space || u[i] == tab { width += u[i] == tab ? 2 : 1; i += 1 }
        guard i < u.count else { return (.blank, 0, 0) }
        func at(_ index: Int) -> UInt16? { index < u.count ? u[index] : nil }
        let depth = min(3, width / 2)
        let mark = u[i]

        if mark == code("#") {
            var n = i
            while at(n) == code("#") { n += 1 }
            if n - i <= 6, at(n) == space { return (.heading(n - i), n + 1, 0) }
        }
        if Markdown.isRule(line.trimmingCharacters(in: .whitespaces)) { return (.rule, 0, 0) }
        if mark == code(">") { return (.quote, at(i + 1) == space ? i + 2 : i + 1, 0) }
        if mark == code("-") || mark == code("*") || mark == code("+"), at(i + 1) == space {
            let box = i + 2
            if at(box) == code("["), at(box + 2) == code("]"), let state = at(box + 1),
               state == space || state == code("x") || state == code("X"),
               at(box + 3) == nil || at(box + 3) == space {
                return (.check(state != space), min(u.count, box + 4), depth)
            }
            return (.bullet, box, depth)
        }
        var n = i
        while let digit = at(n), (code("0")...code("9")).contains(digit) { n += 1 }
        // Up to three digits: "2026. 1. 5" is a date, not item 2026.
        if (1...3).contains(n - i), at(n) == code(".") || at(n) == code(")"), at(n + 1) == space {
            return (.numbered, n + 2, depth)
        }
        return (.paragraph, 0, 0)
    }

    private static func code(_ character: Unicode.Scalar) -> UInt16 { UInt16(character.value) }

    /// The index of the line holding this position.
    public static func index(of position: Int, in lines: [LiveLine]) -> Int {
        var low = 0, high = lines.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lines[middle].range.location <= position { low = middle } else { high = middle - 1 }
        }
        return max(0, low)
    }

    /// The beginning of a document, long enough to fill `lines` lines of `charactersPerLine`, so a card
    /// never lays out a whole book to show its first page.
    public static func prefix(_ text: String, lines: Int, charactersPerLine: Int) -> String {
        let u = text.utf16
        let room = max(1, lines), width = max(1, charactersPerLine)
        guard u.count > room else { return text }
        var used = 0, column = 0
        var index = u.startIndex
        while index < u.endIndex {
            if u[index] == 10 { used += 1; column = 0 } else {
                column += 1
                if column == width { used += 1; column = 0 }
            }
            if used >= room { break }
            index = u.index(after: index)
        }
        guard index < u.endIndex else { return text }
        // Never between the halves of an emoji.
        while index > u.startIndex, index.samePosition(in: text) == nil { index = u.index(before: index) }
        return String(text[..<index])
    }

    // MARK: Inside a line

    /// Bold, italic, strike-through, code, links and [[board links]] of one line, outer ones first.
    /// `offset` is added to every range.
    public static func spans(_ line: String, offset: Int = 0) -> [LiveSpan] {
        var result: [LiveSpan] = []
        scan(Array(line.utf16), 0, line.utf16.count, offset, &result)
        return result
    }

    private static func scan(_ u: [UInt16], _ start: Int, _ end: Int, _ offset: Int, _ result: inout [LiveSpan]) {
        func has(_ sign: [UInt16], _ index: Int) -> Bool {
            index + sign.count <= end && !sign.indices.contains { u[index + $0] != sign[$0] }
        }
        func find(_ sign: [UInt16], from index: Int) -> Int? {
            var j = index
            while j + sign.count <= end {
                if has(sign, j) { return j }
                j += 1
            }
            return nil
        }
        func isSpace(_ c: UInt16) -> Bool { c == space || c == tab }
        func isWord(_ c: UInt16) -> Bool {
            guard let scalar = Unicode.Scalar(c) else { return true }
            return CharacterSet.alphanumerics.contains(scalar)
        }
        func add(_ kind: LiveSpan.Kind, _ from: Int, _ to: Int, _ open: Int, _ close: Int) {
            result.append(LiveSpan(kind: kind, range: NSRange(location: from + offset, length: to - from), open: open, close: close))
        }
        let star = code("*"), under = code("_"), tilde = code("~"), tick = code("`")
        let left = code("["), right = code("]"), paren = code("("), closing = code(")"), slash = code("\\")
        let web = [Array("https://".utf16), Array("http://".utf16)]

        var i = start
        while i < end {
            let c = u[i]
            if c == slash { i += 2; continue }
            if c == tick, let close = find([tick], from: i + 1), close > i + 1 {
                add(.code, i, close + 1, 1, 1)
                i = close + 1
                continue
            }
            if has([left, left], i), let close = find([right, right], from: i + 2), close > i + 2,
               !u[(i + 2)..<close].contains(right) {
                add(.boardLink, i, close + 2, 2, 2)
                i = close + 2
                continue
            }
            if c == left, let middle = find([right, paren], from: i + 1), middle > i + 1,
               !u[(i + 1)..<middle].contains(left), let close = find([closing], from: middle + 2), close > middle + 2 {
                let address = String(decoding: u[(middle + 2)..<close], as: UTF16.self)
                add(.link(address), i, close + 1, 1, close + 1 - middle)
                scan(u, i + 1, middle, offset, &result)
                i = close + 1
                continue
            }
            if c == star || c == under || c == tilde, c != under || i == start || !isWord(u[i - 1]) {
                let double = has([c, c], i)
                if double || c != tilde {
                    let size = double ? 2 : 1
                    let sign = [UInt16](repeating: c, count: size)
                    var close = find(sign, from: i + size + 1)
                    if !double {
                        // A single sign closes at a single one: the ** in "*a **b** c*" is not its end.
                        while let at = close, has([c, c], at) { close = find(sign, from: at + 2) }
                    } else if let at = close, has([c, c, c], at) {
                        close = at + 1 // ***both***: the inner one closes first
                    }
                    if let at = close, i + size < end, !isSpace(u[i + size]), !isSpace(u[at - 1]),
                       c != under || at + size >= end || !isWord(u[at + size]) {
                        add(c == tilde ? .strike : double ? .bold : .italic, i, at + size, size, size)
                        scan(u, i + size, at, offset, &result)
                        i = at + size
                        continue
                    }
                    i += size
                    continue
                }
            }
            if c == web[0][0], i == start || !isWord(u[i - 1]), let scheme = web.first(where: { has($0, i) }) {
                var j = i + scheme.count
                while j < end, !isSpace(u[j]), u[j] != closing, u[j] != code(">") { j += 1 }
                if j > i + scheme.count {
                    add(.link(String(decoding: u[i..<j], as: UTF16.self)), i, j, 0, 0)
                    i = j
                    continue
                }
            }
            i += 1
        }
    }

    // MARK: Typing

    /// Return in a list, checklist or quote: the next line goes on with it, and an empty one ends it.
    /// `nil`: an ordinary line break.
    public static func newline(_ text: String, _ selection: NSRange) -> LiveEdit? {
        let lines = lines(text)
        let line = lines[index(of: selection.location, in: lines)]
        guard line.isList || line.kind == .quote, selection.location >= line.contentStart else { return nil }
        if selection.length == 0, line.contentStart == line.end {
            return line.depth > 0 ? indent(text, selection, by: -1) : unmark(line, selection)
        }
        let source = text as NSString
        let marker = source.substring(with: NSRange(location: line.range.location, length: line.marker))
        let lead = String(marker.prefix { $0 == " " || $0 == "\t" })
        let next: String
        switch line.kind {
        case .check: next = lead + String(marker.dropFirst(lead.count).prefix(1)) + " [ ] "
        case .numbered:
            let digits = marker.dropFirst(lead.count).prefix { $0.isNumber }
            let sign = String(marker.dropFirst(lead.count + digits.count).prefix(1))
            next = lead + String((Int(digits) ?? 0) + 1) + sign + " "
        case .quote: next = "> "
        default: next = marker
        }
        return insertion("\n" + next, selection)
    }

    /// Backspace right after the marker takes the format away, as in Notes.
    public static func backspace(_ text: String, _ selection: NSRange) -> LiveEdit? {
        guard selection.length == 0, selection.location > 0 else { return nil }
        let lines = lines(text)
        let line = lines[index(of: selection.location, in: lines)]
        guard line.marker > 0, selection.location == line.contentStart else { return nil }
        return line.isList && line.depth > 0 ? indent(text, selection, by: -1) : unmark(line, selection)
    }

    /// Typing a space after "[]" or "[ ]" at the start of a line makes a checklist.
    public static func space(_ text: String, _ selection: NSRange) -> LiveEdit? {
        guard selection.length == 0 else { return nil }
        let source = text as NSString
        for typed in ["[]", "[ ]", "- []", "[x]"] {
            let start = selection.location - typed.utf16.count
            guard start >= 0, start == 0 || source.character(at: start - 1) == 10,
                  source.substring(with: NSRange(location: start, length: typed.utf16.count)) == typed else { continue }
            let marker = typed == "[x]" ? "- [x] " : "- [ ] "
            return LiveEdit(range: NSRange(location: start, length: typed.utf16.count), text: marker,
                            selection: NSRange(location: start + marker.utf16.count, length: 0))
        }
        return nil
    }

    private static func unmark(_ line: LiveLine, _ selection: NSRange) -> LiveEdit {
        LiveEdit(range: NSRange(location: line.range.location, length: line.marker), text: "",
                 selection: NSRange(location: line.range.location, length: 0))
    }

    private static func insertion(_ text: String, _ selection: NSRange) -> LiveEdit {
        LiveEdit(range: selection, text: text, selection: NSRange(location: selection.location + text.utf16.count, length: 0))
    }

    // MARK: Format buttons

    public enum LineStyle: Sendable { case heading, bullet, check }

    /// Turns the selected lines into headings or list items, or back. Headings go through three sizes.
    public static func toggle(_ style: LineStyle, _ text: String, _ selection: NSRange) -> LiveEdit {
        let all = lines(text)
        let chosen = lines(all, in: selection)
        let words = chosen.filter { $0.kind != .blank }
        let marker: String
        switch style {
        case .heading:
            if case .heading(let level)? = (words.first ?? chosen.first)?.kind {
                marker = level < 3 ? String(repeating: "#", count: level + 1) + " " : ""
            } else { marker = "# " }
        case .bullet: marker = !words.isEmpty && words.allSatisfy { $0.kind == .bullet } ? "" : "- "
        case .check:
            let done = !words.isEmpty && words.allSatisfy { if case .check = $0.kind { true } else { false } }
            marker = done ? "" : "- [ ] "
        }
        return rewrite(text, chosen, selection) { line, source in
            if line.kind == .blank, chosen.count > 1 { return nil }
            switch line.kind {
            case .code, .fence, .table, .rule: return nil
            default: break
            }
            let old = source.prefix(line.marker)
            let lead = line.isList && style != .heading && !marker.isEmpty ? String(old.prefix { $0 == " " || $0 == "\t" }) : ""
            return lead + marker
        }
    }

    /// Moves the selected list items one level in or out. `nil` outside a list.
    public static func indent(_ text: String, _ selection: NSRange, by step: Int) -> LiveEdit? {
        let chosen = lines(lines(text), in: selection)
        guard chosen.contains(where: \.isList) else { return nil }
        return rewrite(text, chosen, selection) { line, source in
            guard line.isList else { return nil }
            let old = source.prefix(line.marker)
            let sign = old.drop { $0 == " " || $0 == "\t" }
            return String(repeating: "  ", count: max(0, min(3, line.depth + step))) + String(sign)
        }
    }

    /// Puts `sign` ("**", "*") around the selection, or takes it away.
    public static func wrap(_ text: String, _ selection: NSRange, sign: String) -> LiveEdit {
        let source = text as NSString
        let size = sign.utf16.count
        let kind: LiveSpan.Kind = sign == "**" ? .bold : sign == "~~" ? .strike : .italic
        let all = lines(text)
        let line = all[index(of: selection.location, in: all)]
        let inside = NSRange(location: line.contentStart, length: line.end - line.contentStart)
        if selection.location >= line.contentStart {
            let around = spans(source.substring(with: inside), offset: inside.location).last {
                $0.kind == kind && $0.range.location <= selection.location && NSMaxRange($0.range) >= NSMaxRange(selection)
            }
            if let around {
                let words = source.substring(with: around.content)
                let start = max(around.range.location, selection.location - size)
                let end = min(around.range.location + around.content.length, max(start, NSMaxRange(selection) - size))
                return LiveEdit(range: around.range, text: words, selection: NSRange(location: start, length: max(0, end - start)))
            }
        }
        // Signs next to a space don't count, so leave spaces at the ends of the selection outside.
        var words = selection
        func isBlank(_ index: Int) -> Bool { [32, 9, 10].contains(source.character(at: index)) }
        while words.length > 0, isBlank(words.location) { words.location += 1; words.length -= 1 }
        while words.length > 0, isBlank(NSMaxRange(words) - 1) { words.length -= 1 }
        return LiveEdit(range: words, text: sign + source.substring(with: words) + sign,
                        selection: NSRange(location: words.location + size, length: words.length))
    }

    /// Ticks or unticks the checklist line holding this position.
    public static func toggleCheck(_ text: String, at position: Int, selection: NSRange) -> LiveEdit? {
        let all = lines(text)
        let line = all[index(of: position, in: all)]
        guard case .check(let done) = line.kind else { return nil }
        let marker = (text as NSString).substring(with: NSRange(location: line.range.location, length: line.marker))
        guard let box = marker.firstIndex(of: "[") else { return nil }
        let location = line.range.location + marker[..<box].utf16.count + 1
        return LiveEdit(range: NSRange(location: location, length: 1), text: done ? " " : "x", selection: selection)
    }

    private static func lines(_ lines: [LiveLine], in selection: NSRange) -> [LiveLine] {
        let first = index(of: selection.location, in: lines)
        // A selection ending at the start of a line doesn't include that line.
        let last = index(of: selection.length > 0 ? NSMaxRange(selection) - 1 : selection.location, in: lines)
        return Array(lines[first...max(first, last)])
    }

    /// Gives every chosen line the marker `marker` returns (`nil`: as it is), keeping the same words selected.
    private static func rewrite(_ text: String, _ chosen: [LiveLine], _ selection: NSRange,
                                marker: (LiveLine, String) -> String?) -> LiveEdit {
        let source = text as NSString
        let range = NSRange(location: chosen[0].range.location, length: chosen[chosen.count - 1].end - chosen[0].range.location)
        var parts: [String] = []
        var start = selection.location, end = NSMaxRange(selection)
        for line in chosen {
            let old = source.substring(with: line.range)
            guard let new = marker(line, old) else { parts.append(old); continue }
            parts.append(new + (old as NSString).substring(from: line.marker))
            let change = new.utf16.count - line.marker
            func moved(_ position: Int, _ original: Int) -> Int {
                if original >= line.contentStart { return position + change }
                // Inside the old marker: after the new one.
                return original >= line.range.location ? position + line.range.location - original + new.utf16.count : position
            }
            start = moved(start, selection.location)
            end = moved(end, NSMaxRange(selection))
        }
        return LiveEdit(range: range, text: parts.joined(separator: "\n"),
                        selection: NSRange(location: start, length: max(0, end - start)))
    }
}
