import XCTest
import Foundation
@testable import BoardCore

final class ImageGeometryTests: XCTestCase {
    private let frame = CGRect(x: 100, y: 50, width: 200, height: 100)

    /// Where the frame's top-left corner is on the canvas once rotated.
    private func topLeft(_ f: CGRect, _ degrees: Double) -> CGPoint {
        let r = degrees * .pi / 180
        let x = -Double(f.width) / 2, y = -Double(f.height) / 2
        return CGPoint(x: Double(f.midX) + x * cos(r) - y * sin(r), y: Double(f.midY) + x * sin(r) + y * cos(r))
    }

    func testNormalized() {
        XCTAssertEqual(ImageGeometry.normalized(270), -90)
        XCTAssertEqual(ImageGeometry.normalized(-180), 180)
        XCTAssertEqual(ImageGeometry.normalized(720), 0)
        XCTAssertEqual(ImageGeometry.normalized(.nan), 0)
    }

    func testBoundsOfAQuarterTurnSwapSides() {
        let b = ImageGeometry.bounds(of: frame, rotation: 90)
        XCTAssertEqual(b.width, 100, accuracy: 0.001)
        XCTAssertEqual(b.height, 200, accuracy: 0.001)
        XCTAssertEqual(b.midX, frame.midX, accuracy: 0.001)
        XCTAssertEqual(b.midY, frame.midY, accuracy: 0.001)
    }

    func testResizeKeepsProportionsAndTheOppositeCorner() {
        for angle in [0.0, 37, 90, 180, -120] {
            let r = angle * .pi / 180
            // Drag outward along the picture's own diagonal by half its size.
            let drag = CGSize(width: 100 * cos(r) - 50 * sin(r), height: 100 * sin(r) + 50 * cos(r))
            let f = ImageGeometry.resized(frame, rotation: angle, translation: drag)
            XCTAssertEqual(f.width, 300, accuracy: 0.001, "\(angle)")
            XCTAssertEqual(f.height, 150, accuracy: 0.001, "\(angle)")
            XCTAssertEqual(topLeft(f, angle).x, topLeft(frame, angle).x, accuracy: 0.001, "\(angle)")
            XCTAssertEqual(topLeft(f, angle).y, topLeft(frame, angle).y, accuracy: 0.001, "\(angle)")
        }
    }

    func testResizeStopsAtTheSmallestSize() {
        let f = ImageGeometry.resized(frame, rotation: 0, translation: CGSize(width: -900, height: -900))
        XCTAssertEqual(f.width, ImageGeometry.minLongSide, accuracy: 0.001)
        XCTAssertEqual(f.height, ImageGeometry.minLongSide / 2, accuracy: 0.001)
    }

    func testRotationFollowsTheHandleAndSnaps() {
        // Handle straight above the middle, dragged to the right-hand side: a quarter turn.
        XCTAssertEqual(ImageGeometry.rotated(from: 0, radius: 100, translation: CGSize(width: 100, height: 100)), 90)
        XCTAssertEqual(ImageGeometry.rotated(from: 0, radius: 100, translation: CGSize(width: 100, height: 0)), 45)
        // Two degrees off upright sticks to upright.
        XCTAssertEqual(ImageGeometry.rotated(from: 0, radius: 100, translation: CGSize(width: 3.5, height: 0)), 0)
        // Starting turned, no movement keeps the angle.
        XCTAssertEqual(ImageGeometry.rotated(from: 30, radius: 100, translation: .zero), 30)
        XCTAssertEqual(ImageGeometry.rotated(from: 90, radius: 100, translation: CGSize(width: -100, height: 100)), 180)
    }

    func testFittedKeepsProportions() {
        let limit = CGSize(width: 320, height: 420)
        XCTAssertEqual(ImageGeometry.fitted(pixels: CGSize(width: 4000, height: 3000), in: limit), CGSize(width: 320, height: 240))
        XCTAssertEqual(ImageGeometry.fitted(pixels: CGSize(width: 1000, height: 4200), in: limit), CGSize(width: 100, height: 420))
    }
}
