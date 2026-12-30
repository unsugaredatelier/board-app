import XCTest
@testable import BoardCore

final class MarkdownTests: XCTestCase {
    func testLines() {
        let blocks = Markdown.blocks("""
        # 제목
        ### 소제목
        문단 **굵게**

        - 하나
          - 안쪽
        - [ ] 할 일
        - [x] 한 일
        10. 열째
        > 인용
        ---
        #태그
        2026. 1. 5
        """)
        XCTAssertEqual(blocks, [
            .heading(level: 1, text: "제목"), .heading(level: 3, text: "소제목"), .paragraph("문단 **굵게**"), .blank,
            .bullet(depth: 0, text: "하나"), .bullet(depth: 1, text: "안쪽"),
            .check(depth: 0, done: false, text: "할 일"), .check(depth: 0, done: true, text: "한 일"),
            .numbered(depth: 0, label: "10.", text: "열째"), .quote("인용"), .rule,
            .paragraph("#태그"), .paragraph("2026. 1. 5"),
        ])
    }

    func testTable() {
        let blocks = Markdown.blocks("""
        앞
        | 상황 | 비용 | 메모 |
        |---|:---:|---:|
        | 가 | 1 | a \\| b |
        | 나 |
        뒤
        """)
        XCTAssertEqual(blocks, [
            .paragraph("앞"),
            .table(MarkdownTable(header: ["상황", "비용", "메모"], alignments: [.leading, .center, .trailing],
                                 rows: [["가", "1", "a | b"], ["나", "", ""]])),
            .paragraph("뒤"),
        ])
    }

    /// A bar in a sentence, or a table still being typed, stays text.
    func testNotATable() {
        XCTAssertEqual(Markdown.blocks("a | b\n다음 줄"), [.paragraph("a | b"), .paragraph("다음 줄")])
        XCTAssertEqual(Markdown.blocks("| a | b |"), [.paragraph("| a | b |")])
        XCTAssertEqual(Markdown.blocks("| a | b |\n|---|"), [.paragraph("| a | b |"), .paragraph("|---|")])
    }

    func testCode() {
        XCTAssertEqual(Markdown.blocks("```swift\n# not a title\n\n| x |\n```\n끝"), [.code("# not a title\n\n| x |"), .paragraph("끝")])
        XCTAssertEqual(Markdown.blocks("```\nopen"), [.code("open")])
    }

    func testWindowsLineEndings() {
        XCTAssertEqual(Markdown.blocks("a\r\nb"), [.paragraph("a"), .paragraph("b")])
    }

    func testPrefixKeepsWhatFits() {
        let long = Markdown.blocks(Array(repeating: "한 줄", count: 5000).joined(separator: "\n"))
        XCTAssertEqual(Markdown.prefix(long, lines: 30, charactersPerLine: 80).count, 30)
        let paragraph = [MarkdownBlock.paragraph(String(repeating: "가", count: 100_000)), .paragraph("뒤")]
        XCTAssertEqual(Markdown.prefix(paragraph, lines: 10, charactersPerLine: 50),
                       [.paragraph(String(repeating: "가", count: 500))])
        let short = Markdown.blocks("# 제목\n\n- 하나")
        XCTAssertEqual(Markdown.prefix(short, lines: 30, charactersPerLine: 80), short)
    }
}
