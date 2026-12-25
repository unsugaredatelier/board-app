import SwiftUI
import BoardCore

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
    private var height: CGFloat { DeviceClass.current == .mac ? 32 : 36 }

    /// Nothing on the board is in view any more.
    private var lost: Bool {
        guard let content, viewport.size.width > 0 else { return false }
        return !viewport.uncoveredWorldRect.intersects(content.insetBy(dx: -24, dy: -24))
    }

    var body: some View {
        HStack(spacing: metrics.spacing.s) {
            #if os(macOS)
            HStack(spacing: 0) {
                step(lost ? "scope" : "arrow.up.left.and.arrow.down.right",
                     lost ? "내용으로 돌아가기" : "전체 보기 (⌘0)", enabled: true, action: lost ? recenter : fitAll)
                Hairline(vertical: true).frame(height: 16)
                step("minus", "축소 (⌘−)", enabled: viewport.zoom > CanvasViewport.minZoom) { zoom(by: 0.8) }
                Button { presets.toggle() } label: {
                    HStack(spacing: metrics.spacing.xs) {
                        Text("\(percent)%").typed(.numeral).monospacedDigit()
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                    .foregroundStyle(Palette.ink).frame(width: 68, height: height).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("확대 비율 및 위치")
                .accessibilityLabel("확대 비율 \(percent)퍼센트")
                .popover(isPresented: $presets, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: metrics.spacing.s) {
                        Button("전체 보기") { presets = false; fitAll() }
                        Button("가운데로") { presets = false; recenter() }
                        Divider()
                        ForEach([20, 25, 75, 100, 125, 150, 200, 300, 400], id: \.self) { value in
                            Button {
                                presets = false
                                viewport.zoomRequest = CGFloat(value) / 100
                            } label: {
                                HStack {
                                    Text("\(value)%").monospacedDigit()
                                    Spacer()
                                    if percent == value { Image(systemName: "checkmark") }
                                }.frame(height: metrics.minHitTarget).contentShape(Rectangle())
                            }
                        }
                    }.buttonStyle(.plain).typed(.row).padding(metrics.spacing.m).frame(width: 144)
                }
                step("plus", "확대 (⌘=)", enabled: viewport.zoom < CanvasViewport.maxZoom) { zoom(by: 1.25) }
            }
            .frame(height: height).fixedSize()
            .background(Palette.raised, in: shape)
            .overlay { shape.strokeBorder(Palette.hairlineStrong, lineWidth: 1 / displayScale) }
            .shadow(color: Palette.lifted, radius: 4, y: 2)
            #else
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
            #endif
        }
        .animation(Motion.standard, value: lost)
    }

    @State private var presets = false
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }

    private var readout: some View {
        HStack(spacing: 0) {
            if !compact {
                step("minus", "축소", enabled: viewport.zoom > CanvasViewport.minZoom + 0.001) { zoom(by: 1 / 1.25) }
                Hairline(vertical: true).frame(height: height - 16)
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
                Hairline(vertical: true).frame(height: height - 16)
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
                .frame(width: DeviceClass.current == .mac ? 32 : 40, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private func zoom(by factor: CGFloat) {
        viewport.zoomRequest = ZoomStops.next(viewport.zoomRequest ?? viewport.zoom, increasing: factor > 1)
    }
}
