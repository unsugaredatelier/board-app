import XCTest
@testable import BoardCore

private final class Owned: AffiliatedNode {
    weak var treeParent: Owned?
    var treeChildren: [Owned] = []
    var rootCategory: BoardCategory?
    var ownAffiliations: Set<UUID>?

    init(_ own: Set<UUID>? = nil, in parent: Owned? = nil) {
        ownAffiliations = own
        treeParent = parent
        parent?.treeChildren.append(self)
    }
}

final class AffiliationTests: XCTestCase {
    private let shop = UUID(), app = UUID()

    func testFollowsTheNearestBoardThatHasSome() {
        let root = Owned([shop, app])
        let child = Owned(in: root)
        let own = Owned([app], in: child)
        let task = Owned(in: own)
        XCTAssertEqual(child.affiliations, [shop, app])
        XCTAssertEqual(task.affiliations, [app])
        XCTAssertEqual(Owned().affiliations, [])
    }

    func testStoredForm() {
        XCTAssertEqual(AffiliationIDs.decode(AffiliationIDs.encode([shop, app])), [shop, app])
        XCTAssertNil(AffiliationIDs.encode([]))
        XCTAssertNil(AffiliationIDs.decode(nil))
        XCTAssertNil(AffiliationIDs.decode("junk"))
    }

    func testShortMarks() {
        XCTAssertEqual(AffiliationMark.short(["가게", "Studio", "개인"]), ["가", "S", "개"])
        XCTAssertEqual(AffiliationMark.short(["가게 본점", "가게 별관"]), ["가게 본", "가게 별"])
        XCTAssertEqual(AffiliationMark.short(["가", "가게"]), ["가", "가게"])
        XCTAssertEqual(AffiliationMark.short([]), [])
    }
}
