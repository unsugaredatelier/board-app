import Foundation

/// One piece of a document. Every source line is its own block, except tables and fenced code,
/// which span lines.
public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    /// `depth`: 0 for a top-level item.
    case bullet(depth: Int, text: String)
    /// `label` as written: "10."
    case numbered(depth: Int, label: String, text: String)
    case check(depth: Int, done: Bool, text: String)
    case quote(String)
    case code(String)
    case table(MarkdownTable)
    case rule
    case blank
}

public struct MarkdownTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable { case leading, center, trailing }
    public var header: [String]
    public var alignments: [Alignment]
    /// Every row has as many cells as the header.
    public var rows: [[String]]

    public init(header: [String], alignments: [Alignment], rows: [[String]]) {
        self.header = header; self.alignments = alignments; self.rows = rows
    }
}

public enum Markdown {
    public static func blocks(_ markdown: String) -> [MarkdownBlock] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        blocks.reserveCapacity(lines.count)
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i])
                    i += 1
                }
                i += 1 // the closing fence; a fence left open runs to the end
                blocks.append(.code(code.joined(separator: "\n")))
            } else if let (table, next) = table(lines, at: i) {
                blocks.append(.table(table))
                i = next
            } else {
                blocks.append(line(lines[i], trimmed))
                i += 1
            }
        }
        return blocks
    }

    /// The first blocks that can show in a space of `lines` lines of `charactersPerLine`, so a card
    /// never lays out a whole book to show its first page. Overestimates; the rest is cut off when drawn.
    public static func prefix(_ blocks: [MarkdownBlock], lines: Int, charactersPerLine: Int) -> [MarkdownBlock] {
        let width = max(1, charactersPerLine)
        var left = max(1, lines)
        var result: [MarkdownBlock] = []
        for block in blocks {
            guard left > 0 else { break }
            let room = left * width
            func cut(_ text: String) -> String {
                left -= max(1, text.prefix(room).count / width)
                return String(text.prefix(room))
            }
            switch block {
            case .heading(let level, let text): result.append(.heading(level: level, text: cut(text)))
            case .paragraph(let text): result.append(.paragraph(cut(text)))
            case .bullet(let depth, let text): result.append(.bullet(depth: depth, text: cut(text)))
            case .numbered(let depth, let label, let text): result.append(.numbered(depth: depth, label: label, text: cut(text)))
            case .check(let depth, let done, let text): result.append(.check(depth: depth, done: done, text: cut(text)))
            case .quote(let text): result.append(.quote(cut(text)))
            case .code(let text):
                let shown = text.components(separatedBy: "\n").prefix(left)
                left -= max(1, shown.count)
                result.append(.code(String(shown.joined(separator: "\n").prefix(room))))
            case .table(var table):
                table.rows = Array(table.rows.prefix(left))
                left -= table.rows.count + 1
                result.append(.table(table))
            case .rule, .blank:
                left -= 1
                result.append(block)
            }
        }
        return result
    }

    // MARK: Lines

    private static func line(_ raw: String, _ trimmed: String) -> MarkdownBlock {
        if trimmed.isEmpty { return .blank }
        let hashes = trimmed.prefix { $0 == "#" }.count
        if (1...6).contains(hashes), trimmed.dropFirst(hashes).first == " " {
            return .heading(level: hashes, text: trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces))
        }
        if isRule(trimmed) { return .rule }
        if trimmed.hasPrefix(">") {
            return .quote(trimmed.dropFirst().trimmingCharacters(in: .whitespaces))
        }
        let depth = depth(of: raw)
        if let marker = trimmed.first, "-*+".contains(marker), trimmed.dropFirst().first == " " {
            let text = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            for (box, done) in [("[ ]", false), ("[x]", true), ("[X]", true)] where text.hasPrefix(box) {
                let rest = text.dropFirst(3)
                if rest.isEmpty || rest.first == " " {
                    return .check(depth: depth, done: done, text: rest.trimmingCharacters(in: .whitespaces))
                }
            }
            return .bullet(depth: depth, text: text)
        }
        let digits = trimmed.prefix { $0.isASCII && $0.isNumber }
        let after = trimmed.dropFirst(digits.count)
        // Up to three digits: "2026. 1. 5" is a date, not item 2026.
        if (1...3).contains(digits.count), let mark = after.first, mark == "." || mark == ")", after.dropFirst().first == " " {
            return .numbered(depth: depth, label: digits + String(mark), text: after.dropFirst(2).trimmingCharacters(in: .whitespaces))
        }
        return .paragraph(trimmed)
    }

    /// Two spaces or a tab per level; four levels are enough for a card.
    private static func depth(of raw: String) -> Int {
        var spaces = 0
        for character in raw {
            if character == " " { spaces += 1 } else if character == "\t" { spaces += 2 } else { break }
        }
        return min(3, spaces / 2)
    }

    private static func isRule(_ line: String) -> Bool {
        let marks = line.filter { $0 != " " }
        guard marks.count >= 3, let mark = marks.first, "-*_".contains(mark) else { return false }
        return marks.allSatisfy { $0 == mark }
    }

    // MARK: Tables

    /// A row of cells directly above a `|---|---|` row, and every row of cells after them.
    private static func table(_ lines: [String], at start: Int) -> (MarkdownTable, next: Int)? {
        guard start + 1 < lines.count, lines[start].contains("|"),
              let alignments = alignments(lines[start + 1]) else { return nil }
        let header = cells(lines[start])
        guard header.count == alignments.count else { return nil }
        var rows: [[String]] = []
        var i = start + 2
        while i < lines.count, lines[i].contains("|") {
            var row = Array(cells(lines[i]).prefix(header.count))
            while row.count < header.count { row.append("") }
            rows.append(row)
            i += 1
        }
        return (MarkdownTable(header: header, alignments: alignments, rows: rows), i)
    }

    private static func alignments(_ line: String) -> [MarkdownTable.Alignment]? {
        guard line.contains("|"), line.contains("-") else { return nil }
        var result: [MarkdownTable.Alignment] = []
        for cell in cells(line) {
            let dashes = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            let leading = cell.hasPrefix(":"), trailing = cell.hasSuffix(":")
            result.append(trailing ? (leading ? .center : .trailing) : .leading)
        }
        return result
    }

    /// "| a | b |" → ["a", "b"]. `\|` is a bar inside a cell.
    private static func cells(_ line: String) -> [String] {
        let bar = "\u{0}"
        var text = line.replacingOccurrences(of: "\\|", with: bar).trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        return text.components(separatedBy: "|").map {
            $0.replacingOccurrences(of: bar, with: "|").trimmingCharacters(in: .whitespaces)
        }
    }
}
