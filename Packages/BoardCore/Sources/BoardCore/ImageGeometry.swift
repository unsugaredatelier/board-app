import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Resizing and rotating a picture on the canvas. A picture is stored as its unrotated frame plus
/// an angle around the frame's middle (degrees, clockwise on screen because y points down).
public enum ImageGeometry {
    /// The longer side never gets smaller than this, so a picture can always be grabbed again.
    public static let minLongSide: CGFloat = 40
    /// Free rotation sticks to upright and quarter turns within this many degrees.
    public static let snapTolerance: Double = 4

    /// The same angle in (-180, 180].
    public static func normalized(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0 }
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value > 180 { value -= 360 }
        if value <= -180 { value += 360 }
        return value == 0 ? 0 : value
    }

    /// The upright rectangle that a rotated frame covers.
    public static func bounds(of frame: CGRect, rotation: Double) -> CGRect {
        guard rotation != 0 else { return frame }
        let r = rotation * .pi / 180
        let c = abs(cos(r)), s = abs(sin(r))
        let width = frame.width * CGFloat(c) + frame.height * CGFloat(s)
        let height = frame.width * CGFloat(s) + frame.height * CGFloat(c)
        return CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
    }

    /// The frame after dragging the bottom-right handle by `translation` (canvas points, screen
    /// directions). Keeps the proportions, and the opposite corner stays where it is on screen.
    public static func resized(_ frame: CGRect, rotation: Double, translation: CGSize) -> CGRect {
        guard frame.width > 0, frame.height > 0 else { return frame }
        // The drag in the picture's own directions, then the part of it along the diagonal.
        let local = rotate(CGPoint(x: translation.width, y: translation.height), by: -rotation)
        let along = (local.x * frame.width + local.y * frame.height)
            / (frame.width * frame.width + frame.height * frame.height)
        let smallest = min(1, minLongSide / max(frame.width, frame.height))
        let scale = max(smallest, 1 + along)
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        let shift = rotate(CGPoint(x: (size.width - frame.width) / 2, y: (size.height - frame.height) / 2), by: rotation)
        return CGRect(x: frame.midX + shift.x - size.width / 2, y: frame.midY + shift.y - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// The angle after dragging the rotation handle, which starts `radius` above the middle.
    /// `translation` and `radius` are in the same (screen) points.
    public static func rotated(from rotation: Double, radius: CGFloat, translation: CGSize) -> Double {
        let start = rotate(CGPoint(x: 0, y: -radius), by: rotation)
        let now = CGPoint(x: start.x + translation.width, y: start.y + translation.height)
        guard now.x != 0 || now.y != 0 else { return normalized(rotation) }
        // 0° points up.
        let angle = Double(atan2(now.x, -now.y)) * 180 / .pi
        let quarter = (angle / 90).rounded() * 90
        return normalized(abs(angle - quarter) <= snapTolerance ? quarter : angle.rounded())
    }

    /// The size a new picture gets: its own proportions, inside `limit`, never enlarged past it.
    public static func fitted(pixels: CGSize, in limit: CGSize) -> CGSize {
        guard pixels.width > 0, pixels.height > 0 else { return limit }
        let scale = min(limit.width / pixels.width, limit.height / pixels.height)
        return CGSize(width: max(1, (pixels.width * scale).rounded()), height: max(1, (pixels.height * scale).rounded()))
    }

    private static func rotate(_ p: CGPoint, by degrees: Double) -> CGPoint {
        let r = degrees * .pi / 180
        let c = CGFloat(cos(r)), s = CGFloat(sin(r))
        return CGPoint(x: p.x * c - p.y * s, y: p.x * s + p.y * c)
    }
}
