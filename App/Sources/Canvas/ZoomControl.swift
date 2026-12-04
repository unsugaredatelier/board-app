import SwiftUI

/// Keeps an overlay inside the part of the screen that the floating sidebar (iPad) and the
/// inspector panel (iPad, Mac) leave uncovered, so "centered" means centered on the visible canvas.
/// Measures its own frame, so it works wherever the overlay's layout starts.
struct UncoveredArea: ViewModifier {
    let sidebar: CGRect
    let panel: CGRect
    var alignment: Alignment = .center
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .frame(maxWidth: .infinity, alignment: alignment)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }

    private var leading: CGFloat {
        guard !sidebar.isEmpty, !frame.isEmpty, sidebar.minX < frame.midX else { return 0 }
        return min(max(0, sidebar.maxX - frame.minX), frame.width / 2)
    }

    private var trailing: CGFloat {
        guard !panel.isEmpty, !frame.isEmpty, panel.minX > frame.midX else { return 0 }
        return min(max(0, frame.maxX - panel.minX), frame.width / 2)
    }
}

extension View {
    func uncovered(sidebar: CGRect, panel: CGRect, alignment: Alignment = .center) -> some View {
        modifier(UncoveredArea(sidebar: sidebar, panel: panel, alignment: alignment))
    }
}

/// The canvas zoom readout: "−  100%  +". The percentage opens view commands
/// (전체 보기, 가운데로, preset zooms). When the visible area holds none of the board's
/// cards, a "내용으로" button appears to bring the content back.
///
/// Its own view so that only it, not the whole board screen, redraws while scrolling.
struct ZoomControl: View {
    let viewport: CanvasViewport
    /// World bounds of the placed cards; `nil` on an empty board.
    let content: CGRect?
    let fitAll: () -> Void
    let recenter: () -> Void

    @Environment(\.metrics) private var metrics
    @Environment(\.displayScale) private var displayScale

    /// iPhone: just the percentage (pinch is right there), to keep the bottom edge quiet.
    private var compact: Bool { DeviceClass.current == .phone }
    private var percent: Int { Int((viewport.zoom * 100).rounded()) }
    private var height: CGFloat { DeviceClass.current == .mac ? 26 : 36 }

    /// Nothing on the board is in view any more.
    private var lost: Bool {
        guard let content, viewport.size.width > 0 else { return false }
        return !viewport.uncoveredWorldRect.intersects(content.insetBy(dx: -24, dy: -24))
    }

    var body: some View {
        HStack(spacing: metrics.spacing.s) {
            if lost {
                Button(action: recenter) {
                    Label("내용으로", systemImage: "arrow.uturn.backward")
                        .labelStyle(.titleAndIcon)
                        .typed(.meta)
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, metrics.spacing.m)
                        .frame(height: height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(.bar, in: shape)
                .overlay { shape.strokeBorder(Palette.hairline, lineWidth: 1 / displayScale) }
                .help("내용이 있는 곳으로 돌아가기")
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
            readout
        }
        .animation(Motion.standard, value: lost)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }

    private var readout: some View {
        HStack(spacing: 0) {
            if !compact {
                step("minus", "축소", enabled: viewport.zoom > CanvasViewport.minZoom + 0.001) { zoom(by: 1 / 1.25) }
                Hairline(vertical: true).padding(.vertical, 8)
            }
            Menu {
                Button("전체 보기", systemImage: "arrow.up.left.and.arrow.down.right") { fitAll() }
                Button("가운데로", systemImage: "scope") { recenter() }
                Divider()
                ForEach([50, 100, 200], id: \.self) { value in
                    Button("\(value)%") { viewport.zoomRequest = CGFloat(value) / 100 }
                }
            } label: {
                Text("\(percent)%")
                    .typed(.meta)
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink2)
                    .frame(minWidth: compact ? 52 : 56)
                    .frame(height: height)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("확대 비율 · 전체 보기 (⌘0)")
            .accessibilityLabel("확대 비율 \(percent)퍼센트")
            if !compact {
                Hairline(vertical: true).padding(.vertical, 8)
                step("plus", "확대", enabled: viewport.zoom < CanvasViewport.maxZoom - 0.001) { zoom(by: 1.25) }
            }
        }
        .background(.bar, in: shape)
        .overlay { shape.strokeBorder(Palette.hairline, lineWidth: 1 / displayScale) }
    }

    private func step(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: DeviceClass.current == .mac ? 11 : 13, weight: .medium))
                .foregroundStyle(enabled ? Palette.ink2 : Palette.ink4)
                .frame(width: DeviceClass.current == .mac ? 28 : 40, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private func zoom(by factor: CGFloat) {
        // Snap to round steps (80, 100, 125…) so the readout lands on familiar numbers.
        let target = (viewport.zoom * factor * 20).rounded() / 20
        viewport.zoomRequest = min(CanvasViewport.maxZoom, max(CanvasViewport.minZoom, target))
    }
}
