import SwiftUI
import BoardCore
#if canImport(UIKit)
import UIKit
#endif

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

/// Design tokens. Text always uses system text styles so Dynamic Type and the
/// Mac's smaller default sizes apply automatically; only layout numbers differ per device.
struct Metrics {
    let spacing: Spacing
    /// Smallest tappable/clickable size.
    let minHitTarget: CGFloat
    let sidebarWidth: CGFloat
    let panelWidth: CGFloat
    let cardCornerRadius: CGFloat
    let defaultCardSize: CGSize
    let rowVerticalPadding: CGFloat

    struct Spacing {
        let xxs: CGFloat, xs: CGFloat, s: CGFloat, m: CGFloat, l: CGFloat, xl: CGFloat
    }

    static func `for`(_ device: DeviceClass) -> Metrics {
        switch device {
        case .mac:
            Metrics(spacing: .init(xxs: 2, xs: 4, s: 6, m: 10, l: 16, xl: 24),
                    minHitTarget: 24, sidebarWidth: 240, panelWidth: 300,
                    cardCornerRadius: 10, defaultCardSize: CGSize(width: 220, height: 140),
                    rowVerticalPadding: 3)
        case .pad:
            Metrics(spacing: .init(xxs: 2, xs: 4, s: 8, m: 12, l: 20, xl: 28),
                    minHitTarget: 44, sidebarWidth: 300, panelWidth: 340,
                    cardCornerRadius: 14, defaultCardSize: CGSize(width: 260, height: 170),
                    rowVerticalPadding: 6)
        case .phone:
            Metrics(spacing: .init(xxs: 2, xs: 4, s: 8, m: 12, l: 16, xl: 24),
                    minHitTarget: 44, sidebarWidth: 0, panelWidth: 0,
                    cardCornerRadius: 14, defaultCardSize: CGSize(width: 200, height: 140),
                    rowVerticalPadding: 8)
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

/// Category colors, used in the sidebar, breadcrumbs and graph nodes. Tuned to stay
/// distinguishable in light and dark mode.
extension BoardCategory {
    var tint: Color {
        switch self {
        case .projects: Color(red: 0.91, green: 0.42, blue: 0.38)
        case .areas: Color(red: 0.30, green: 0.60, blue: 0.86)
        case .resources: Color(red: 0.33, green: 0.70, blue: 0.48)
        case .archives: Color(red: 0.55, green: 0.56, blue: 0.60)
        case .worries: Color(red: 0.62, green: 0.47, blue: 0.86)
        case .chores: Color(red: 0.93, green: 0.66, blue: 0.25)
        }
    }

    var symbol: String {
        switch self {
        case .projects: "flag"
        case .areas: "square.grid.2x2"
        case .resources: "books.vertical"
        case .archives: "archivebox"
        case .worries: "cloud.drizzle"
        case .chores: "tray"
        }
    }
}
