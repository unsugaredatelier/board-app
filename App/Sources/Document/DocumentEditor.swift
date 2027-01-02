import SwiftUI
import BoardData

/// A document filling a window of its own, for long texts. The same editor as on the card.
struct DocumentEditor: View {
    let item: CanvasItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                #if os(macOS)
                // A sheet has no title bar of its own here.
                Text(item.markdown.firstLine ?? "문서")
                    .typed(.rowStrong)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                Hairline()
                #endif
                LiveMarkdownView(item: item, isEditing: true, scrolls: true, takesFocus: item.markdown.isEmpty,
                                 baseSize: DeviceClass.current == .mac ? 15 : 17, onEnd: { dismiss() })
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .background(Palette.surface)
            #if os(iOS)
            .navigationTitle(item.markdown.firstLine ?? "문서")
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") { dismiss() }
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        #if os(macOS)
        // The sheet opens at its smallest size, inside the smallest window (900).
        .frame(minWidth: 760, idealWidth: 860, minHeight: 520, idealHeight: 720)
        #endif
        #if os(iOS)
        .presentationSizing(.page)
        #endif
    }
}
