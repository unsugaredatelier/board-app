import Foundation
import PencilKit
import Vision
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Reads handwriting with Apple's on-device text recognition (Korean and English).
/// Used for search and for turning handwriting into task/event cards. No network, no AI service.
enum HandwritingRecognizer {
    /// Text in the whole drawing, or only in strokes touching `rect` (content coordinates).
    /// The whole drawing is read region by region (strokes that sit close together), each at full
    /// resolution, so notes spread across a huge canvas are still legible to the recognizer.
    static func recognize(_ drawing: PKDrawing, in rect: CGRect? = nil) async -> String {
        let strokes = rect.map { r in drawing.strokes.filter { $0.renderBounds.intersects(r) } } ?? drawing.strokes
        guard !strokes.isEmpty else { return "" }
        let regions = rect == nil ? clusters(of: strokes) : [strokes]
        var texts: [String] = []
        for region in regions.prefix(80) {
            if Task.isCancelled { return "" }
            guard let image = renderForRecognition(PKDrawing(strokes: region)) else { continue }
            let text = await Task.detached(priority: .utility) { recognizeText(in: image) }.value
            if !text.isEmpty { texts.append(text) }
        }
        return texts.joined(separator: "\n")
    }

    /// Groups strokes whose bounds come within `gap` points of each other. Top-to-bottom order.
    static func clusters(of strokes: [PKStroke], gap: CGFloat = 60) -> [[PKStroke]] {
        var groups: [(bounds: CGRect, strokes: [PKStroke])] = []
        for stroke in strokes.sorted(by: { $0.renderBounds.minY < $1.renderBounds.minY }) {
            let grown = stroke.renderBounds.insetBy(dx: -gap, dy: -gap)
            var merged = (bounds: stroke.renderBounds, strokes: [stroke])
            groups.removeAll { group in
                guard group.bounds.intersects(grown) else { return false }
                merged.bounds = merged.bounds.union(group.bounds)
                merged.strokes += group.strokes
                return true
            }
            groups.append(merged)
        }
        return groups
            .sorted { ($0.bounds.minY, $0.bounds.minX) < ($1.bounds.minY, $1.bounds.minX) }
            .map(\.strokes)
    }

    /// Black-on-white rendering so dark-mode (white) ink is still readable.
    private static func renderForRecognition(_ drawing: PKDrawing) -> CGImage? {
        let bounds = drawing.bounds.insetBy(dx: -24, dy: -24)
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        // Keep the image a sensible size for very large drawings.
        let scale = min(2, 4000 / max(bounds.width, bounds.height))
        #if os(iOS)
        var ink: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: bounds, scale: scale)
        }
        guard let ink else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            ink.draw(in: CGRect(origin: .zero, size: size))
        }
        return image.cgImage
        #else
        var ink = NSImage()
        if let light = NSAppearance(named: .aqua) {
            light.performAsCurrentDrawingAppearance { ink = drawing.image(from: bounds, scale: scale) }
        } else {
            ink = drawing.image(from: bounds, scale: scale)
        }
        let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        ink.draw(in: NSRect(origin: .zero, size: size))
        image.unlockFocus()
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }

    private static func recognizeText(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image)
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        let observations = request.results ?? []
        // Top to bottom, then left to right.
        let lines = observations
            .sorted { a, b in
                abs(a.boundingBox.midY - b.boundingBox.midY) > 0.02
                    ? a.boundingBox.midY > b.boundingBox.midY
                    : a.boundingBox.minX < b.boundingBox.minX
            }
            .compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }
}
