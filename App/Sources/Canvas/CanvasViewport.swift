import SwiftUI
import BoardCore
import BoardData
#if canImport(UIKit)
import UIKit
#endif

/// Where the camera is. Shared by the drawing surface (which owns scrolling and zoom)
/// and the card layer drawn on top of it.
///
/// Coordinates:
/// - content: the scrollable area, `contentSide` × `contentSide`, at zoom 1. Drawings are stored in it.
/// - world: content shifted so (0, 0) is the middle. Cards are stored in it.
/// - screen: what the user sees.
/// Where the floating sidebar sits (iPad, Mac), so a board can keep its opening view clear of it.
/// One per window, so two windows side by side don't share a sidebar frame.
@MainActor
@Observable
final class ChromeLayout {
    var sidebar: CGRect = .zero
}

@MainActor
@Observable
final class CanvasViewport {
    /// Never change: stored drawings use content coordinates.
    static let contentSide: CGFloat = 40_000
    static let minZoom: CGFloat = 0.2
    static let maxZoom: CGFloat = 4
    static var half: CGFloat { contentSide / 2 }

    /// Scroll position in zoomed points.
    var offset: CGPoint = .zero
    var zoom: CGFloat = 1
    /// Size of the visible area.
    var size: CGSize = .zero
    /// A world point the surface should scroll to the middle of the screen, then clear.
    var centerRequest: CGPoint?
    /// Edges covered by floating chrome (iPad sidebar, toolbar, inspector). Centering uses the uncovered area.
    var insets = EdgeInsets()
    /// Toolbar and home-indicator insets of the board screen (top and bottom only are used).
    var chromeInsets = EdgeInsets()
    /// Height of the board title block drawn over the top of the canvas; the opening view keeps cards below it.
    var titleHeight: CGFloat = 0
    /// Set once the user scrolls or zooms, so late layout passes stop re-centering the opening view.
    var userMoved = false
    /// Global frame of the inspector panel when it floats over the board (iPad, Mac); `.zero` when closed.
    var panelFrame: CGRect = .zero
    /// World size the surface should zoom to fit (never above 100%) with the next center request.
    var fitRequest: CGSize?
    /// Smallest zoom a fit may use. `nil`: the readable zoom (opening view). "전체 보기" lowers it to `minZoom`.
    var fitFloor: CGFloat?
    /// The window's chrome; set by the board screen.
    var chrome: ChromeLayout?
    /// A finger is scrolling or pinching the board right now. Cards don't move meanwhile.
    @ObservationIgnored var isNavigating = false
    @ObservationIgnored private var navigationEnded = Date.distantPast
    /// A lifted finger that was scrolling is not a tap on the card under it.
    var ignoresTaps: Bool { isNavigating || Date.now.timeIntervalSince(navigationEnded) < 0.15 }

    func endNavigating() {
        isNavigating = false
        navigationEnded = .now
    }

    /// What to keep in sight while a document is being written. Cleared when writing ends.
    var writing: WritingSpot?
    /// How much of the bottom of the canvas the keyboard covers.
    var keyboardHeight: CGFloat = 0

    /// The scroll position that keeps the caret clear of the title, the panel and the keyboard,
    /// moving no more than it has to.
    func offset(showing spot: WritingSpot, zoom z: CGFloat) -> CGPoint {
        let top = chromeInsets.top + titleHeight + 12
        let bottom = max(top + 40, size.height - max(chromeInsets.bottom, keyboardHeight) - 20)
        let left = insets.leading + 12, right = max(insets.leading + 52, size.width - insets.trailing - 12)
        var result = offset
        if z != zoom {
            // Zooming in to write: the card in the middle, the caret at the height it was.
            let card = spot.card
            result.x = (card.midX + Self.half) * z - (left + right) / 2
            result.y = (spot.caret.midY + Self.half) * z - ((spot.caret.midY + Self.half) * zoom - offset.y)
        }
        let caret = CGRect(x: (spot.caret.minX + Self.half) * z - result.x, y: (spot.caret.minY + Self.half) * z - result.y,
                           width: spot.caret.width * z, height: spot.caret.height * z)
        if caret.maxY > bottom { result.y += caret.maxY - bottom } else if caret.minY < top { result.y -= top - caret.minY }
        if caret.maxX > right { result.x += caret.maxX - right } else if caret.minX < left { result.x -= left - caret.minX }
        return result
    }

    /// Writing below this zoom would be too small to read. On iPhone the card fills the width instead.
    func writingZoom(for card: CGRect) -> CGFloat {
        guard DeviceClass.current == .phone, size.width > 0 else { return max(1, zoom) }
        let fill = (size.width - insets.leading - insets.trailing - 24) / max(1, card.width)
        return min(1.4, max(1, fill))
    }

    /// A zoom the surface should animate to, keeping the middle of the screen in place, then clear.
    var zoomRequest: CGFloat?

    /// Smallest zoom the opening view uses: below it card text is too small to read
    /// (card titles stay ≥ 12pt on screen). Grows with Dynamic Type.
    static var readableZoom: CGFloat {
        let base = Metrics.for(DeviceClass.current).minFitZoom
        #if canImport(UIKit)
        return base * UIFontMetrics.default.scaledValue(for: 1)
        #else
        return base
        #endif
    }
    private static let fitMargin: CGFloat = 96

    /// Covered edges of a surface whose global frame is `surface`: the floating sidebar, the panel, the toolbar.
    func updateInsets(surface: CGRect, horizontalOnly: Bool = false) {
        guard !surface.isEmpty else { return }
        let sidebar = chrome?.sidebar ?? .zero
        let leading = !sidebar.isEmpty && sidebar.minX < surface.midX ? max(0, sidebar.maxX - surface.minX) : 0
        let trailing = !panelFrame.isEmpty && panelFrame.minX > surface.midX ? max(0, surface.maxX - panelFrame.minX) : 0
        insets = EdgeInsets(
            top: horizontalOnly ? 0 : chromeInsets.top + titleHeight,
            leading: min(leading, surface.width / 2),
            bottom: horizontalOnly ? 0 : chromeInsets.bottom,
            trailing: min(trailing, surface.width / 2))
    }

    /// Zoom that fits `fit` in the uncovered area with some margin.
    func fittingZoom(_ fit: CGSize) -> CGFloat {
        let w = size.width - insets.leading - insets.trailing
        let h = size.height - insets.top - insets.bottom
        guard w > 0, h > 0, fit.width > 0, fit.height > 0 else { return zoom }
        return min(1, max(fitFloor ?? Self.readableZoom, rawFittingZoom(fit, w: w, h: h)))
    }

    /// Whether `fit` fits on screen at a zoom where text is still readable.
    func fitsReadably(_ fit: CGSize) -> Bool {
        let w = size.width - insets.leading - insets.trailing
        let h = size.height - insets.top - insets.bottom
        guard w > 0, h > 0 else { return true }
        return rawFittingZoom(fit, w: w, h: h) >= Self.readableZoom
    }

    private func rawFittingZoom(_ fit: CGSize, w: CGFloat, h: CGFloat) -> CGFloat {
        min(w / (fit.width + Self.fitMargin), h / (fit.height + Self.fitMargin))
    }

    func screen(_ world: CGPoint) -> CGPoint {
        CGPoint(x: (world.x + Self.half) * zoom - offset.x,
                y: (world.y + Self.half) * zoom - offset.y)
    }

    func world(_ screen: CGPoint) -> CGPoint {
        CGPoint(x: (screen.x + offset.x) / zoom - Self.half,
                y: (screen.y + offset.y) / zoom - Self.half)
    }

    var visibleWorldRect: CGRect {
        let origin = world(.zero)
        return CGRect(x: origin.x, y: origin.y, width: size.width / zoom, height: size.height / zoom)
    }

    var centerWorld: CGPoint { world(CGPoint(x: size.width / 2, y: size.height / 2)) }

    /// The part of the world not hidden under the sidebar, panel, toolbar or title.
    var uncoveredWorldRect: CGRect {
        let topLeft = world(CGPoint(x: insets.leading, y: insets.top))
        let bottomRight = world(CGPoint(x: size.width - insets.trailing, y: size.height - insets.bottom))
        return CGRect(x: topLeft.x, y: topLeft.y,
                      width: max(0, bottomRight.x - topLeft.x), height: max(0, bottomRight.y - topLeft.y))
    }

    /// Content offset that puts `world` in the middle of the screen at the current zoom.
    func offset(centering world: CGPoint) -> CGPoint {
        let visibleMidX = insets.leading + (size.width - insets.leading - insets.trailing) / 2
        let visibleMidY = insets.top + (size.height - insets.top - insets.bottom) / 2
        return CGPoint(x: (world.x + Self.half) * zoom - visibleMidX,
                       y: (world.y + Self.half) * zoom - visibleMidY)
    }
}

/// Card scale for crisp text: cards lay out at zoomed size and multiply fonts and padding by this.
private struct CanvasScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var canvasScale: CGFloat {
        get { self[CanvasScaleKey.self] }
        set { self[CanvasScaleKey.self] = newValue }
    }
}

/// The caret of the document being written and the card around it, in board coordinates.
struct WritingSpot: Equatable {
    var caret: CGRect
    var card: CGRect
    /// For the moment writing starts; the board can be zoomed freely after that.
    var zoom: CGFloat
}

/// What a finger landing on the canvas would grab.
enum CanvasGrip {
    /// Nothing of ours: empty canvas, or something else is in charge.
    case none
    /// A card that isn't selected: dragging it scrolls the board.
    case card
    /// The selected card or one of its handles: one finger moves, resizes or turns it.
    case selected
}

/// Something placed on a canvas: a child board (incl. task/event) or a canvas item.
enum CanvasCard: Identifiable {
    case board(Board)
    case item(CanvasItem)

    var id: UUID {
        switch self {
        case .board(let board): board.id
        case .item(let item): item.id
        }
    }

    var frame: CGRect {
        get {
            switch self {
            case .board(let b): CGRect(x: b.canvasX, y: b.canvasY, width: b.canvasWidth, height: b.canvasHeight)
            case .item(let i): CGRect(x: i.x, y: i.y, width: i.width, height: i.height)
            }
        }
        nonmutating set {
            switch self {
            case .board(let b):
                b.canvasX = newValue.minX; b.canvasY = newValue.minY
                b.canvasWidth = newValue.width; b.canvasHeight = newValue.height
                b.updatedAt = .now
            case .item(let i):
                i.x = newValue.minX; i.y = newValue.minY
                i.width = newValue.width; i.height = newValue.height
                i.updatedAt = .now
            }
        }
    }

    var isImage: Bool { image != nil }

    /// The item, if this card is a picture.
    var image: CanvasItem? {
        if case .item(let i) = self, i.kind == .image { i } else { nil }
    }

    /// The item, if this card is a document.
    var document: CanvasItem? {
        if case .item(let i) = self, i.kind == .document { i } else { nil }
    }

    /// Degrees clockwise; only pictures turn.
    var rotation: Double { image?.rotation ?? 0 }

    /// The upright area the card covers, counting its rotation.
    var bounds: CGRect { ImageGeometry.bounds(of: frame, rotation: rotation) }

    var z: Double {
        get {
            switch self {
            case .board(let b): b.canvasZ
            case .item(let i): i.z
            }
        }
        nonmutating set {
            switch self {
            case .board(let b): b.canvasZ = newValue
            case .item(let i): i.z = newValue
            }
        }
    }

    var isPlaced: Bool {
        get {
            switch self {
            case .board(let b): b.isPlaced
            case .item(let i): i.isPlaced
            }
        }
        nonmutating set {
            switch self {
            case .board(let b): b.isPlaced = newValue
            case .item(let i): i.isPlaced = newValue
            }
        }
    }

    /// "<종류>, <제목>" for VoiceOver.
    var accessibilityDescription: String {
        let kind: String
        if case .board(let b) = self, b.role == .task, b.isCompleted {
            kind = "완료한 태스크"
        } else {
            kind = kindName
        }
        return "\(kind), \(trayTitle)"
    }

    /// Short kind name, used as the label on tray rows and for VoiceOver.
    var kindName: String {
        switch self {
        case .board(let b):
            switch b.role {
            case .board: "보드"
            case .task: "태스크"
            case .event: "일정"
            }
        case .item(let i):
            switch i.kind {
            case .sticky: "포스트잇"
            case .document, .text: "문서"
            case .link: "링크"
            case .image: "이미지"
            case .file: "파일"
            case .shortcut: "바로가기"
            case .arrow: "화살표"
            }
        }
    }

    var isShortcut: Bool {
        if case .item(let i) = self { i.kind == .shortcut } else { false }
    }

    var updatedAt: Date {
        switch self {
        case .board(let b): b.updatedAt
        case .item(let i): i.updatedAt
        }
    }

    var trayTitle: String {
        switch self {
        case .board(let b): b.displayTitle
        case .item(let i):
            switch i.kind {
            case .document: i.markdown.firstLine ?? "문서"
            case .link: i.text.isEmpty ? (i.urlString ?? "링크") : i.text
            case .image: i.fileName ?? "이미지"
            case .file: i.fileName ?? "파일"
            default: i.text.firstLine ?? "포스트잇"
            }
        }
    }

    var trayIcon: String {
        switch self {
        case .board(let b):
            switch b.role {
            case .board: "square.on.square"
            case .task: "checkmark.circle"
            case .event: "calendar"
            }
        case .item(let i): i.kind.symbol
        }
    }
}

extension CanvasItemKind {
    var symbol: String {
        switch self {
        case .sticky: "note.text"
        case .image: "photo"
        case .file: "doc"
        case .link: "link"
        case .document, .text: "doc.richtext"
        case .shortcut: "arrow.turn.up.right"
        case .arrow: "arrow.right"
        }
    }

    var defaultSize: CGSize {
        switch self {
        case .sticky: CGSize(width: 200, height: 200)
        // Grows with what is written in it.
        case .document, .text: CGSize(width: 320, height: 120)
        case .link, .file, .shortcut: CGSize(width: 260, height: 84)
        case .image: CGSize(width: 320, height: 240)
        case .arrow: .zero
        }
    }
}

extension String {
    var firstLine: String? {
        let line = split(separator: "\n", omittingEmptySubsequences: true).first
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#>*- ")) }
        return (line?.isEmpty ?? true) ? nil : line
    }
}

/// Sticky note colors. The raw values are stored (CloudKit) and never change;
/// what is drawn is the muted Graphite paper tint from `fill`.
enum StickyColor: String, CaseIterable, Identifiable {
    case yellow = "FFE58A", pink = "FFB8CB", blue = "AFD8FF", green = "BDEBB6", purple = "D9C7FF", orange = "FFCB8E"
    var id: String { rawValue }
    var color: Color { Color(hex: rawValue) }
    var name: String {
        switch self {
        case .yellow: "노랑"
        case .pink: "분홍"
        case .blue: "파랑"
        case .green: "초록"
        case .purple: "보라"
        case .orange: "주황"
        }
    }

    /// Muted paper tint shown on the canvas, light and dark.
    var fill: Color {
        switch self {
        case .yellow: .dynamic(0xF3E7B8, 0x3A3422)
        case .pink: .dynamic(0xF0D9D6, 0x3A2828)
        case .blue: .dynamic(0xD9E2EA, 0x232C34)
        case .green: .dynamic(0xDCE5D5, 0x26302A)
        case .purple: .dynamic(0xE2DCE8, 0x2C2833)
        case .orange: .dynamic(0xF1DDC6, 0x3A2E22)
        }
    }

    /// Text on a sticky: ink in light, warm paper white in dark.
    static let text = Color.dynamic(0x161616, 0xEDE3C8)

    /// The stored color for a hex, if it is one of ours ("#ffe58a" and "FFE58A" both match).
    init?(hex: String?) {
        guard let hex else { return nil }
        let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased()
        self.init(rawValue: raw)
    }

    /// What to draw for a stored hex. Unknown colors render as stored (older or future data).
    static func displayFill(forHex hex: String?) -> Color {
        if let known = StickyColor(hex: hex ?? StickyColor.yellow.rawValue) { return known.fill }
        return Color(hex: hex ?? StickyColor.yellow.rawValue)
    }

    /// Text color for a stored hex: unknown (bright) colors keep dark text.
    static func displayText(forHex hex: String?) -> Color {
        StickyColor(hex: hex ?? StickyColor.yellow.rawValue) != nil ? text : Color.black.opacity(0.85)
    }
}

extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xFFE58A
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}
