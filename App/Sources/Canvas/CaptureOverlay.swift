import SwiftUI
import BoardCore

/// Drag a box around handwriting to turn it into a task or event card.
struct CaptureOverlay: View {
    let role: BoardRole
    let done: (CGRect) -> Void
    let cancel: () -> Void

    @State private var start: CGPoint?
    @State private var current: CGPoint?

    private var rect: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.12)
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
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)
            }
            HStack {
                Label(role == .task ? "태스크로 만들 손글씨를 감싸세요" : "일정으로 만들 손글씨를 감싸세요",
                      systemImage: "pencil.and.scribble")
                Button("취소", action: cancel).buttonStyle(.bordered)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 60)
        }
        .ignoresSafeArea()
    }
}
