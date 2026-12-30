import SwiftUI

/// The typing area of a sticky or text card. Return starts a new line on every keyboard:
/// a vertical `TextField` ends editing on Return from a hardware keyboard (iPad, Mac).
/// Drawn exactly where the card's `Text` is, so nothing jumps when editing starts or ends.
struct CardTextEditor: View {
    @Binding var text: String
    var placeholder = ""
    @FocusState private var focused: Bool

    /// The system text view's own margins around its text.
    #if os(iOS)
    private static let inset = CGSize(width: 5, height: 8)
    #else
    private static let inset = CGSize(width: 5, height: 0)
    #endif

    var body: some View {
        TextEditor(text: $text)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .tint(Palette.accent)
            .focused($focused)
            .padding(.horizontal, -Self.inset.width)
            .padding(.vertical, -Self.inset.height)
            .overlay(alignment: .topLeading) {
                if text.isEmpty, !placeholder.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(Palette.ink3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear { focused = true }
    }
}
