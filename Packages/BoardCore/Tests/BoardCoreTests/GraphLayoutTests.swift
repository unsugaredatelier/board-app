import Foundation
import XCTest
@testable import BoardCore

final class GraphLayoutTests: XCTestCase {
    /// Boards named in an indented outline, two spaces per level.
    private struct Sample {
        var nodes: [GraphLayout.Node] = []
        var links: [BoardLink] = []
        private var ids: [String: UUID] = [:]

        init(_ outline: String, linking: [(String, String)] = []) {
            var path: [UUID] = []
            for (row, line) in outline.split(separator: "\n").enumerated() {
                let title = line.trimmingCharacters(in: .whitespaces)
                let depth = line.prefix { $0 == " " }.count / 2
                let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", row * 7919 % 10_007))!
                ids[title] = id
                path = Array(path.prefix(depth)) + [id]
                if depth > 0 { links.append(BoardLink(from: path[depth - 1], to: id, kind: .hierarchy)) }
                nodes.append(.init(id: id, radius: 5, labelWidth: Double(title.count) * 11 + 4, labelHeight: 16))
            }
            for (from, to) in linking { links.append(BoardLink(from: ids[from]!, to: ids[to]!, kind: .wikiLink)) }
        }

        func positions(aspect: Double = 1.4) -> [UUID: GraphLayout.Point] {
            GraphLayout.positions(nodes: nodes, links: links, aspect: aspect)
        }
    }

    /// Checked apart from the solver's own cost: crossings, lines under other names, names on names.
    private func conflicts(_ sample: Sample, _ points: [UUID: GraphLayout.Point]) -> [String] {
        var found: [String] = []
        for (i, e) in sample.links.enumerated() {
            for f in sample.links[(i + 1)...] where Set([e.from, e.to, f.from, f.to]).count == 4 {
                if GraphGroupSolver.cross(points[e.from]!, points[e.to]!, points[f.from]!, points[f.to]!) {
                    found.append("lines cross")
                }
            }
            for node in sample.nodes where node.id != e.from && node.id != e.to {
                let p = points[node.id]!, box = GraphLayout.Box(node)
                if GraphGroupSolver.lengthInside(points[e.from]!, points[e.to]!, left: p.x + box.left, right: p.x + box.right,
                                                 top: p.y + box.top, bottom: p.y + box.bottom) > 0 {
                    found.append("line under a name")
                }
            }
        }
        for (i, a) in sample.nodes.enumerated() {
            for b in sample.nodes[(i + 1)...] {
                let p = points[a.id]!, q = points[b.id]!, boxA = GraphLayout.Box(a), boxB = GraphLayout.Box(b)
                if p.x + boxA.left < q.x + boxB.right, q.x + boxB.left < p.x + boxA.right,
                   p.y + boxA.top < q.y + boxB.bottom, q.y + boxB.top < p.y + boxA.bottom {
                    found.append("names overlap")
                }
            }
        }
        return found
    }

    private let twoShops = """
    따옴표 서비스
      따옴표 약관 정리
        ip 수집 관련 법령 확인
      출시 준비
        스토어 스크린샷
        결제 테스트
      랜딩 페이지
    매장 운영
      메뉴 레시피 관리
        에리스리톨 최대한 빼볼까
        휘낭시에 온도 실험
      원두 발주
      포스기 교체
    브랜드 리뉴얼
      로고 시안
      패키지 견적
    세탁소
    여행 계획
    """

    func testUnrelatedLinesNeverMeet() {
        let sample = Sample(twoShops)
        for aspect in [0.65, 1.0, 1.4] {
            XCTAssertEqual(conflicts(sample, sample.positions(aspect: aspect)), [], "aspect \(aspect)")
        }
    }

    func testLinksAcrossBoardsStayClearToo() {
        let sample = Sample(twoShops, linking: [("브랜드 리뉴얼", "랜딩 페이지"), ("패키지 견적", "매장 운영")])
        XCTAssertEqual(conflicts(sample, sample.positions()), [])
    }

    func testManyChildrenOnOneBoard() {
        let sample = Sample("허브\n" + (1...16).map { "  연결된 태스크 \($0)" }.joined(separator: "\n"))
        XCTAssertEqual(conflicts(sample, sample.positions()), [])
    }

    /// The fallback has to hold for any tree, however lopsided.
    func testOutlineNeverConflicts() {
        var random = SeededRandom(seed: 7)
        for _ in 0..<20 {
            var lines = ["보드 0"]
            var depth = 0
            for i in 1..<40 {
                depth = 1 + Int(random.next() * Double(depth + 1))
                lines.append(String(repeating: "  ", count: depth) + "보드 \(i)")
            }
            let sample = Sample(lines.joined(separator: "\n"))
            let index = Dictionary(uniqueKeysWithValues: sample.nodes.enumerated().map { ($0.element.id, $0.offset) })
            let solver = GraphGroupSolver(nodes: sample.nodes, isRoot: sample.nodes.indices.map { $0 == 0 },
                                          edges: sample.links.map { .init(a: index[$0.from]!, b: index[$0.to]!) }, aspect: 1)
            let points = Dictionary(uniqueKeysWithValues: zip(sample.nodes.map(\.id), solver.outline()))
            XCTAssertEqual(conflicts(sample, points), [])
        }
    }

    func testSameBoardsGiveTheSamePicture() {
        let sample = Sample(twoShops)
        var shuffled = sample
        shuffled.nodes.reverse()
        shuffled.links.reverse()
        XCTAssertEqual(sample.positions(), shuffled.positions())
    }

    func testOddInput() {
        XCTAssertTrue(GraphLayout.positions(nodes: [], links: [], aspect: 1).isEmpty)
        // Linked both ways, to itself and to a board that isn't shown.
        var sample = Sample("가\n  나")
        let a = sample.nodes[0].id, b = sample.nodes[1].id
        sample.links += [BoardLink(from: b, to: a, kind: .wikiLink), BoardLink(from: a, to: a, kind: .arrow),
                         BoardLink(from: a, to: UUID(), kind: .shortcut)]
        XCTAssertEqual(sample.positions().count, 2)
    }
}
