import SwiftUI
import BoardCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - Design language "Graphite"
// Graphite ink on warm paper, structure by type and 1-pixel rules, one vermilion accent
// used only for today, overdue, selection and the primary action. See design/DESIGN.md.

/// The device class the UI is tuned for. Each one gets its own density, sizes and touch targets.
enum DeviceClass {
    case mac, pad, phone

    @MainActor static var current: DeviceClass {
        #if os(macOS)
        return .mac
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
        #endif
    }
}

// MARK: Color

extension Color {
    /// A light/dark pair given as 0xRRGGBB values with optional alpha.
    static func dynamic(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1, darkAlpha: CGFloat? = nil) -> Color {
        func comps(_ v: UInt32) -> (CGFloat, CGFloat, CGFloat) {
            (CGFloat((v >> 16) & 0xFF) / 255, CGFloat((v >> 8) & 0xFF) / 255, CGFloat(v & 0xFF) / 255)
        }
        let l = comps(light), d = comps(dark), da = darkAlpha ?? alpha
        #if canImport(UIKit)
        return Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: d.0, green: d.1, blue: d.2, alpha: da)
                : UIColor(red: l.0, green: l.1, blue: l.2, alpha: alpha)
        })
        #else
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: d.0, green: d.1, blue: d.2, alpha: da)
                : NSColor(srgbRed: l.0, green: l.1, blue: l.2, alpha: alpha)
        })
        #endif
    }
}

/// The whole palette. Nothing else in the app should name a hue.
enum Palette {
    static let paper = Color.dynamic(0xF4F3EF, 0x121211)
    static let paperDeep = Color.dynamic(0xECEBE6, 0x0B0B0A)
    static let surface = Color.dynamic(0xFFFFFF, 0x1B1B1A)
    static let raised = Color.dynamic(0xFFFFFF, 0x242423)
    static let fill = Color.dynamic(0x000000, 0xFFFFFF, alpha: 0.05, darkAlpha: 0.07)
    static let fillStrong = Color.dynamic(0x000000, 0xFFFFFF, alpha: 0.09, darkAlpha: 0.12)
    /// The chosen half of a segmented switch, lifted off its `fill` track in both modes.
    static let segment = Color.dynamic(0xFFFFFF, 0x3D3D3A)
    static let hairline = Color.dynamic(0x000000, 0xFFFFFF, alpha: 0.10, darkAlpha: 0.10)
    static let hairlineStrong = Color.dynamic(0x000000, 0xFFFFFF, alpha: 0.22, darkAlpha: 0.24)
    static let ink = Color.dynamic(0x161616, 0xEDECE8)
    static let ink2 = Color.dynamic(0x5C5B57, 0xA3A29D)
    static let ink3 = Color.dynamic(0x999893, 0x6D6C68)
    static let ink4 = Color.dynamic(0xC9C8C2, 0x43423F)
    static let accent = Color.dynamic(0xD93B22, 0xFF6A4D)
    static let accentWash = Color.dynamic(0xD93B22, 0xFF6A4D, alpha: 0.10, darkAlpha: 0.16)
    static let onAccent = Color.dynamic(0xFFFFFF, 0x1A0703)
    static let dot = Color.dynamic(0x161616, 0xEDECE8, alpha: 0.09, darkAlpha: 0.11)
    static let cross = Color.dynamic(0x161616, 0xEDECE8, alpha: 0.18, darkAlpha: 0.20)
    static let lifted = Color.dynamic(0x000000, 0x000000, alpha: 0.12, darkAlpha: 0.50)
}

// MARK: Typography

/// One text role. Sizes scale with Dynamic Type relative to `textStyle`.
struct TypeRole {
    var size: CGFloat
    var weight: Font.Weight = .regular
    var design: Font.Design = .default
    var tracking: CGFloat = 0
    var lineSpacing: CGFloat = 0
    var textStyle: Font.TextStyle = .body
    var caps = false
    var monoDigits = false
}

/// The type scale for one device.
struct Typo {
    let display, title, label, index, row, rowStrong, meta, caption, numeral, numeralDisplay, button: TypeRole

    static func `for`(_ device: DeviceClass) -> Typo {
        switch device {
        case .mac:
            Typo(display: TypeRole(size: 22, weight: .semibold, tracking: -0.4, textStyle: .largeTitle),
                 title: TypeRole(size: 15, weight: .semibold, tracking: -0.1, textStyle: .title3),
                 label: TypeRole(size: 11, weight: .semibold, tracking: 0.8, textStyle: .caption2, caps: true),
                 index: TypeRole(size: 11, weight: .medium, design: .monospaced, textStyle: .caption2),
                 row: TypeRole(size: 13, lineSpacing: 2, textStyle: .body),
                 rowStrong: TypeRole(size: 13, weight: .medium, lineSpacing: 2, textStyle: .body),
                 meta: TypeRole(size: 12, lineSpacing: 1, textStyle: .footnote, monoDigits: true),
                 caption: TypeRole(size: 11, textStyle: .caption),
                 numeral: TypeRole(size: 12, weight: .medium, textStyle: .callout, monoDigits: true),
                 numeralDisplay: TypeRole(size: 34, weight: .light, tracking: -1.0, textStyle: .largeTitle, monoDigits: true),
                 button: TypeRole(size: 13, weight: .medium, textStyle: .body))
        case .pad:
            Typo(display: TypeRole(size: 30, weight: .semibold, tracking: -0.7, textStyle: .largeTitle),
                 title: TypeRole(size: 20, weight: .semibold, tracking: -0.3, textStyle: .title3),
                 label: TypeRole(size: 11, weight: .semibold, tracking: 0.9, textStyle: .caption2, caps: true),
                 index: TypeRole(size: 11, weight: .medium, design: .monospaced, textStyle: .caption2),
                 row: TypeRole(size: 17, tracking: -0.2, lineSpacing: 3, textStyle: .body),
                 rowStrong: TypeRole(size: 17, weight: .medium, tracking: -0.2, lineSpacing: 3, textStyle: .body),
                 meta: TypeRole(size: 13, lineSpacing: 2, textStyle: .footnote, monoDigits: true),
                 caption: TypeRole(size: 12, textStyle: .caption),
                 numeral: TypeRole(size: 15, weight: .medium, textStyle: .callout, monoDigits: true),
                 numeralDisplay: TypeRole(size: 48, weight: .light, tracking: -1.5, textStyle: .largeTitle, monoDigits: true),
                 button: TypeRole(size: 15, weight: .medium, textStyle: .body))
        case .phone:
            Typo(display: TypeRole(size: 28, weight: .semibold, tracking: -0.6, textStyle: .largeTitle),
                 title: TypeRole(size: 20, weight: .semibold, tracking: -0.3, textStyle: .title3),
                 label: TypeRole(size: 11, weight: .semibold, tracking: 0.9, textStyle: .caption2, caps: true),
                 index: TypeRole(size: 11, weight: .medium, design: .monospaced, textStyle: .caption2),
                 row: TypeRole(size: 17, tracking: -0.2, lineSpacing: 3, textStyle: .body),
                 rowStrong: TypeRole(size: 17, weight: .medium, tracking: -0.2, lineSpacing: 3, textStyle: .body),
                 meta: TypeRole(size: 13, lineSpacing: 2, textStyle: .footnote, monoDigits: true),
                 caption: TypeRole(size: 12, textStyle: .caption),
                 numeral: TypeRole(size: 16, textStyle: .callout, monoDigits: true),
                 numeralDisplay: TypeRole(size: 44, weight: .light, tracking: -1.4, textStyle: .largeTitle, monoDigits: true),
                 button: TypeRole(size: 17, weight: .medium, textStyle: .body))
        }
    }

    @MainActor static let current = Typo.for(DeviceClass.current)
}

/// Picks a role from the current device's scale.
enum TextRole {
    case display, title, label, index, row, rowStrong, meta, caption, numeral, numeralDisplay, button

    @MainActor var spec: TypeRole {
        let t = Typo.current
        switch self {
        case .display: return t.display
        case .title: return t.title
        case .label: return t.label
        case .index: return t.index
        case .row: return t.row
        case .rowStrong: return t.rowStrong
        case .meta: return t.meta
        case .caption: return t.caption
        case .numeral: return t.numeral
        case .numeralDisplay: return t.numeralDisplay
        case .button: return t.button
        }
    }
}

private struct Typed: ViewModifier {
    let role: TypeRole
    @ScaledMetric private var size: CGFloat

    init(_ role: TypeRole) {
        self.role = role
        _size = ScaledMetric(wrappedValue: role.size, relativeTo: role.textStyle)
    }

    func body(content: Content) -> some View {
        var font = Font.system(size: size, weight: role.weight, design: role.design)
        if role.monoDigits { font = font.monospacedDigit() }
        return content
            .font(font)
            .tracking(role.tracking)
            .lineSpacing(role.lineSpacing)
            .textCase(role.caps ? .uppercase : nil)
    }
}

extension View {
    /// Applies a role from the Graphite type scale for this device.
    @MainActor func typed(_ role: TextRole) -> some View { modifier(Typed(role.spec)) }
}

/// Text on the canvas, in canvas points. Multiplied by zoom, so no Dynamic Type here.
enum CanvasType {
    static func kind(_ s: CGFloat) -> Font { .system(size: 9.5 * s, weight: .semibold) }
    static let kindTracking: CGFloat = 0.8
    static func title(_ s: CGFloat) -> Font { .system(size: 15 * s, weight: .semibold) }
    static func taskTitle(_ s: CGFloat) -> Font { .system(size: 14 * s, weight: .medium) }
    static func body(_ s: CGFloat) -> Font { .system(size: 13 * s) }
    static func meta(_ s: CGFloat) -> Font { .system(size: 11 * s).monospacedDigit() }
    static func sticky(_ s: CGFloat) -> Font { .system(size: 15 * s) }
    static func freeText(_ s: CGFloat) -> Font { .system(size: 26 * s, weight: .semibold) }
    static func docH1(_ s: CGFloat) -> Font { .system(size: 20 * s, weight: .semibold, design: .serif) }
    static func docH2(_ s: CGFloat) -> Font { .system(size: 15 * s, weight: .semibold) }
    static func docH3(_ s: CGFloat) -> Font { .system(size: 13 * s, weight: .semibold) }
    static func mono(_ s: CGFloat) -> Font { .system(size: 10 * s, design: .monospaced) }
}

// MARK: Metrics

/// Layout tokens. Base unit 4pt; values differ per device.
struct Metrics {
    let spacing: Spacing
    /// Smallest tappable/clickable size.
    let minHitTarget: CGFloat
    let sidebarWidth: CGFloat
    let panelWidth: CGFloat
    let cardCornerRadius: CGFloat
    let defaultCardSize: CGSize
    let rowVerticalPadding: CGFloat
    /// Content inset from the screen edge.
    let margin: CGFloat
    let sidebarRowHeight: CGFloat
    let listRowHeight: CGFloat
    let rowRadius: CGFloat
    let checkbox: CGFloat
    /// Readable column width for lists on wide screens.
    let column: CGFloat
    /// Smallest zoom the opening view may use, so card titles stay ≥ 12pt on screen.
    let minFitZoom: CGFloat

    struct Spacing {
        let xxs: CGFloat, xs: CGFloat, s: CGFloat, m: CGFloat, l: CGFloat, xl: CGFloat, xxl: CGFloat
    }

    static func `for`(_ device: DeviceClass) -> Metrics {
        switch device {
        case .mac:
            Metrics(spacing: .init(xxs: 2, xs: 4, s: 8, m: 12, l: 16, xl: 24, xxl: 32),
                    minHitTarget: 26, sidebarWidth: 244, panelWidth: 306,
                    cardCornerRadius: 6, defaultCardSize: CGSize(width: 240, height: 152),
                    rowVerticalPadding: 4, margin: 24, sidebarRowHeight: 29, listRowHeight: 32,
                    rowRadius: 6, checkbox: 16, column: 720, minFitZoom: 1.0)
        case .pad:
            Metrics(spacing: .init(xxs: 2, xs: 4, s: 8, m: 12, l: 20, xl: 32, xxl: 48),
                    minHitTarget: 44, sidebarWidth: 300, panelWidth: 340,
                    cardCornerRadius: 6, defaultCardSize: CGSize(width: 240, height: 152),
                    rowVerticalPadding: 10, margin: 32, sidebarRowHeight: 40, listRowHeight: 48,
                    rowRadius: 10, checkbox: 22, column: 720, minFitZoom: 0.9)
        case .phone:
            Metrics(spacing: .init(xxs: 2, xs: 4, s: 8, m: 12, l: 16, xl: 24, xxl: 32),
                    minHitTarget: 44, sidebarWidth: 0, panelWidth: 0,
                    cardCornerRadius: 6, defaultCardSize: CGSize(width: 240, height: 152),
                    rowVerticalPadding: 12, margin: 20, sidebarRowHeight: 44, listRowHeight: 52,
                    rowRadius: 10, checkbox: 22, column: .infinity, minFitZoom: 0.8)
        }
    }
}

private struct MetricsKey: EnvironmentKey {
    static let defaultValue = Metrics.for(.phone)
}

extension EnvironmentValues {
    var metrics: Metrics {
        get { self[MetricsKey.self] }
        set { self[MetricsKey.self] = newValue }
    }
}

extension View {
    /// Injects the metrics for the device the app is running on.
    @MainActor func deviceMetrics() -> some View {
        environment(\.metrics, Metrics.for(DeviceClass.current))
    }
}

// MARK: Motion

enum Motion {
    static let standard = Animation.spring(response: 0.32, dampingFraction: 0.88)
    static let quick = Animation.spring(response: 0.20, dampingFraction: 0.92)
    static let lift = Animation.spring(response: 0.24, dampingFraction: 0.80)
    static let zoom = Animation.spring(response: 0.45, dampingFraction: 0.90)
    static let fade = Animation.easeOut(duration: 0.12)

    /// `animation`, or a short fade when Reduce Motion is on.
    static func respecting(_ reduceMotion: Bool, _ animation: Animation) -> Animation {
        reduceMotion ? fade : animation
    }
}

// MARK: Lines

/// A true one-pixel rule.
struct Hairline: View {
    var color: Color = Palette.hairline
    var vertical = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        Rectangle()
            .fill(color)
            .frame(width: vertical ? 1 / scale : nil, height: vertical ? nil : 1 / scale)
    }
}

/// The Swiss section rule + tracked label used for every section header.
struct SectionLabel: View {
    let text: String
    var index: String? = nil
    var trailing: String? = nil
    var rule = true
    var dimmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if rule { Rectangle().fill(Palette.hairlineStrong).frame(height: 1) }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let index { Text(index).typed(.index).foregroundStyle(Palette.ink3) }
                Text(text)
                    .typed(.label)
                    .tracking(text.isHangul ? 0.3 : 0)
                    .foregroundStyle(dimmed ? Palette.ink4 : Palette.ink2)
                Spacer(minLength: 0)
                if let trailing { Text(trailing).typed(.index).foregroundStyle(Palette.ink3) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension String {
    var isHangul: Bool { unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }
}

// MARK: Checkbox

/// Circle checkbox: graphite stroke, filled when done, accent stroke when overdue.
struct Checkbox: View {
    let done: Bool
    var overdue = false
    var size: CGFloat? = nil
    @Environment(\.metrics) private var metrics

    var body: some View {
        let d = size ?? metrics.checkbox
        ZStack {
            Circle()
                .strokeBorder(overdue && !done ? Palette.accent : Palette.ink3, lineWidth: 1.25)
            if done {
                Circle().fill(Palette.ink3)
                Image(systemName: "checkmark")
                    .font(.system(size: d * 0.5, weight: .bold))
                    .foregroundStyle(Palette.surface)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: d, height: d)
        .animation(Motion.quick, value: done)
    }
}

// MARK: Buttons

/// Plain text button in the Graphite style.
struct TextButtonStyle: ButtonStyle {
    var color: Color = Palette.ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typed(.button)
            .foregroundStyle(color)
            .opacity(configuration.isPressed ? 0.5 : 1)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == TextButtonStyle {
    static var text: TextButtonStyle { TextButtonStyle() }
    static func text(_ color: Color) -> TextButtonStyle { TextButtonStyle(color: color) }
}

// MARK: Empty state

/// Text-only empty state, left-aligned, no big symbol.
struct EmptyNote: View {
    let title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    @Environment(\.metrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.s) {
            Text(title).typed(.title).foregroundStyle(Palette.ink2)
            if let message { Text(message).typed(.meta).foregroundStyle(Palette.ink3) }
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.text(Palette.accent)).padding(.top, metrics.spacing.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, metrics.margin)
        .padding(.top, metrics.spacing.xxl)
    }
}

// MARK: Categories

/// Categories are monochrome: told apart by index and label, never by colour.
extension BoardCategory {
    /// Kept for old call sites; everything category-related is graphite now.
    var tint: Color { Palette.ink2 }

    /// "01" … "06". The inbox is not an area and shows no number.
    var index: String {
        let i = (BoardCategory.sections.firstIndex(of: self) ?? 0) + 1
        return String(format: "%02d", i)
    }

    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .projects: "flag"
        case .areas: "circle.grid.2x2"
        case .resources: "books.vertical"
        case .archives: "archivebox"
        case .worries: "cloud"
        case .chores: "basket"
        }
    }
}
