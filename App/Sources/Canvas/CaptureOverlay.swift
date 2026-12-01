import SwiftUI
import BoardCore

/// Drag a box around handwriting to turn it into a task or event card.
struct CaptureOverlay: View {
    let role: BoardRole
    let done: (CGRect) -> Void
    let cancel: () -> Void

    @Environment(\.metrics) private var metrics
    @Environment(\.displayScale) private var displayScale
    @State private var start: CGPoint?
    @State private var current: CGPoint?

    private var rect: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Palette.fill
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if start == nil { start = value.startLocation }
                            current = value.location
                        }
                        .onEnded { _ in
                            if let rect, rect.width > 12, rect.height > 12 { done(rect) } else { cancel() }
                            start = nil
                            current = nil
                        }
                )
            if let rect {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .background(Palette.accentWash, in: RoundedRectangle(cornerRadius: 2, style: .continuous))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)
            }
            HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
                Text(role == .task ? "태스크로 만들 손글씨를 감싸세요" : "일정으로 만들 손글씨를 감싸세요")
                    .typed(.meta)
                    .foregroundStyle(Palette.ink)
                Button("취소", action: cancel).buttonStyle(.text(Palette.accent))
            }
            .padding(.horizontal, metrics.spacing.l)
            .padding(.vertical, metrics.spacing.s)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 1 / displayScale)
            }
            .padding(.top, 60)
        }
        .ignoresSafeArea()
    }
}
