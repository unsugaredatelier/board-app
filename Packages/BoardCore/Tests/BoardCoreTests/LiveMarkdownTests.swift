import XCTest
@testable import BoardCore

/// What typing in a document does.
final class LiveMarkdownTests: XCTestCase {
    private func kinds(_ text: String) -> [LiveLine.Kind] { LiveMarkdown.lines(text).map(\.kind) }
    private func caret(_ position: Int) -> NSRange { NSRange(location: position, length: 0) }

    /// `|` marks the caret (or both ends of the selection) before and after.
    private func check(_ before: String, _ after: String, file: StaticString = #filePath, line: UInt = #line,
                       _ edit: (String, NSRange) -> LiveEdit?) {
        let parts = before.components(separatedBy: "|")
        let text = parts.joined()
        let start = parts[0].utf16.count
        let selection = NSRange(location: start, length: parts.count > 2 ? parts[1].utf16.count : 0)
        guard let edit = edit(text, selection) else { return XCTFail("no edit", file: file, line: line) }
        let result = edit.applied(to: text) as NSString
        var shown = result.substring(to: edit.selection.location) + "|"
        if edit.selection.length > 0 { shown += result.substring(with: edit.selection) + "|" }
        shown += result.substring(from: NSMaxRange(edit.selection))
        XCTAssertEqual(shown, after, file: file, line: line)
    }

    func testLines() {
        XCTAssertEqual(kinds("# 제목\n\n글\n- 점\n  - [x] 끝\n1. 하나\n> 인용\n---"),
                       [.heading(1), .blank, .paragraph, .bullet, .check(true), .numbered, .quote, .rule])
        XCTAssertEqual(kinds(""), [.blank])
        XCTAssertEqual(kinds("#태그\n-붙음\n2026. 1. 5\n- [ㅇ] 아님"), [.paragraph, .paragraph, .paragraph, .bullet])
        let lines = LiveMarkdown.lines("글 😀\n  - [ ] 할 일")
        XCTAssertEqual(lines[1].range, NSRange(location: 5, length: 11))
        XCTAssertEqual(lines[1].marker, 8)
        XCTAssertEqual(lines[1].depth, 1)
    }

    func testFormatStartsWithTheSpace() {
        XCTAssertEqual(kinds("#"), [.paragraph])
        XCTAssertEqual(kinds("# "), [.heading(1)])
        XCTAssertEqual(kinds("- "), [.bullet])
        XCTAssertEqual(kinds("- [ ]"), [.check(false)])
        XCTAssertEqual(LiveMarkdown.lines("- [ ]")[0].marker, 5)
        XCTAssertEqual(LiveMarkdown.lines("- [ ] ")[0].marker, 6)
    }

    func testBlocks() {
        let text = "글\n```\n# 코드\n```\n| a | b |\n|---|---|\n| 1 | 2 |\n끝"
        let lines = LiveMarkdown.lines(text)
        XCTAssertEqual(lines.map(\.kind), [.paragraph, .fence, .code, .fence, .table, .table, .table, .paragraph])
        XCTAssertEqual(lines[1].group, NSRange(location: 2, length: 12))
        XCTAssertEqual(lines[2].group, lines[1].group)
        XCTAssertEqual(lines[4].table?.rows, [["1", "2"]])
        XCTAssertNil(lines[5].table)
        // A fence left open runs to the end.
        XCTAssertEqual(kinds("```\n하나\n"), [.fence, .code, .code])
        XCTAssertEqual(LiveMarkdown.index(of: 0, in: lines), 0)
        XCTAssertEqual(LiveMarkdown.index(of: 1, in: lines), 0)
        XCTAssertEqual(LiveMarkdown.index(of: 2, in: lines), 1)
        XCTAssertEqual(LiveMarkdown.index(of: text.utf16.count, in: lines), 7)
    }

    func testSpans() {
        let bold = LiveMarkdown.spans("가 **나**는", offset: 10)
        XCTAssertEqual(bold, [LiveSpan(kind: .bold, range: NSRange(location: 12, length: 5), open: 2, close: 2)])
        XCTAssertEqual(bold[0].content, NSRange(location: 14, length: 1))
        XCTAssertEqual(LiveMarkdown.spans("*a* ~~b~~ `c*d*` [[보드]]").map(\.kind), [.italic, .strike, .code, .boardLink])
        XCTAssertEqual(LiveMarkdown.spans("**[[보드]]**").map(\.kind), [.bold, .boardLink])
        XCTAssertEqual(LiveMarkdown.spans("***둘 다***").map(\.kind), [.bold, .italic])
        let link = LiveMarkdown.spans("[이름](https://a.b)")
        XCTAssertEqual(link.map(\.kind), [.link("https://a.b")])
        XCTAssertEqual(link[0].content, NSRange(location: 1, length: 2))
        XCTAssertEqual(LiveMarkdown.spans("주소 https://a.b/c_d_e 끝").map(\.kind), [.link("https://a.b/c_d_e")])
        for plain in ["2 * 3 * 4", "snake_case_name", "**", "****", "** a **", "*", "\\*a\\*", "[]()", "``", "a~b~c"] {
            XCTAssertEqual(LiveMarkdown.spans(plain), [], plain)
        }
    }

    func testReturn() {
        check("- 하나|", "- 하나\n- |", LiveMarkdown.newline)
        check("- [x] 하나|둘", "- [x] 하나\n- [ ] |둘", LiveMarkdown.newline)
        check("  9. 아홉|", "  9. 아홉\n  10. |", LiveMarkdown.newline)
        check("> 말|", "> 말\n> |", LiveMarkdown.newline)
        check("- 하나\n- |", "- 하나\n|", LiveMarkdown.newline)
        check("- 하나\n  - |", "- 하나\n- |", LiveMarkdown.newline)
        XCTAssertNil(LiveMarkdown.newline("# 제목", caret(4)))
        XCTAssertNil(LiveMarkdown.newline("- 하나", caret(0)))
        XCTAssertNil(LiveMarkdown.newline("", caret(0)))
    }

    func testBackspace() {
        check("글\n# |제목", "글\n|제목", LiveMarkdown.backspace)
        check("- [ ] |할 일", "|할 일", LiveMarkdown.backspace)
        check("  - |안쪽", "- |안쪽", LiveMarkdown.backspace)
        XCTAssertNil(LiveMarkdown.backspace("# 제목", caret(3)))
        XCTAssertNil(LiveMarkdown.backspace("글", caret(0)))
    }

    func testChecklistShortcut() {
        check("글\n[]|", "글\n- [ ] |", LiveMarkdown.space)
        XCTAssertNil(LiveMarkdown.space("글[]", caret(3)))
    }

    func testFormatButtons() {
        check("제|목", "# 제|목") { LiveMarkdown.toggle(.heading, $0, $1) }
        check("# 제|목", "## 제|목") { LiveMarkdown.toggle(.heading, $0, $1) }
        check("### 제|목", "제|목") { LiveMarkdown.toggle(.heading, $0, $1) }
        check("|", "- [ ] |") { LiveMarkdown.toggle(.check, $0, $1) }
        check("- |하나\n\n둘|", "- [ ] |하나\n\n- [ ] 둘|") { LiveMarkdown.toggle(.check, $0, $1) }
        check("- |하나\n- 둘|", "|하나\n둘|") { LiveMarkdown.toggle(.bullet, $0, $1) }
        check("- 하|나", "  - 하|나") { LiveMarkdown.indent($0, $1, by: 1) }
        XCTAssertNil(LiveMarkdown.indent("글", caret(1), by: 1))
        check("- [ ] 하|나", "- [x] 하|나") { LiveMarkdown.toggleCheck($0, at: 0, selection: $1) }
    }

    func testBold() {
        check("가 |나| 다", "가 **|나|** 다") { LiveMarkdown.wrap($0, $1, sign: "**") }
        check("가 **|나|** 다", "가 |나| 다") { LiveMarkdown.wrap($0, $1, sign: "**") }
        check("가 |나 |다", "가 **|나|** 다") { LiveMarkdown.wrap($0, $1, sign: "**") }
        check("가|", "가**|**") { LiveMarkdown.wrap($0, $1, sign: "**") }
    }

    func testPrefix() {
        let long = Array(repeating: "가나다라마", count: 100).joined(separator: "\n")
        XCTAssertEqual(LiveMarkdown.prefix(long, lines: 3, charactersPerLine: 50), "가나다라마\n가나다라마\n가나다라마")
        XCTAssertEqual(LiveMarkdown.prefix("짧은 글", lines: 30, charactersPerLine: 50), "짧은 글")
        XCTAssertLessThan(LiveMarkdown.prefix(String(repeating: "가", count: 9_000), lines: 3, charactersPerLine: 50).count, 200)
        XCTAssertEqual(LiveMarkdown.normalized("가\r\n나\r다"), "가\n나\n다")
    }
}
