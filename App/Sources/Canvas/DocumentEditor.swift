import SwiftUI
import BoardData

/// Document mode for a document card: write markdown, see it rendered.
/// iPad and Mac show both side by side when there is room; iPhone switches between them.
struct DocumentEditor: View {
    @Bindable var item: CanvasItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 0
    @State private var mode: Mode = .write
    @FocusState private var focused: Bool

    enum Mode: String, CaseIterable { case write = "쓰기", preview = "미리보기" }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let sideBySide = sizeClass != .compact && proxy.size.width > 760
                HStack(spacing: 0) {
                    if sideBySide || mode == .write { editor }
                    if sideBySide { Hairline(vertical: true) }
                    if sideBySide || mode == .preview { preview }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background(Palette.surface)
            .navigationTitle(item.markdown.firstLine ?? "문서")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if sizeClass == .compact || width <= 760 {
                    ToolbarItem(placement: .principal) {
                        Picker("보기", selection: $mode) {
                            ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .onChange(of: mode) { _, value in focused = value == .write }
            .onAppear { focused = item.markdown.isEmpty }
            .onChange(of: item.markdown) { item.updatedAt = .now }
        }
        #if os(macOS)
        .frame(minWidth: 720, idealWidth: 960, minHeight: 520, idealHeight: 720)
        #endif
        #if os(iOS)
        .presentationSizing(.page)
        #endif
    }

    private var editor: some View {
        TextEditor(text: $item.markdown)
            .typed(.row)
            .lineSpacing(4)
            .foregroundStyle(Palette.ink)
            .tint(Palette.accent)
            .scrollContentBackground(.hidden)
            .padding()
            .focused($focused)
            .overlay(alignment: .topLeading) {
                if item.markdown.isEmpty {
                    Text("# 제목\n내용을 마크다운으로 쓰세요. [[보드 이름]]으로 다른 보드를 이을 수 있어요.\n- [ ] 체크리스트")
                        .typed(.row)
                        .lineSpacing(4)
                        .foregroundStyle(Palette.ink3)
                        .padding(.horizontal, 21)
                        .padding(.vertical, 24)
                        .allowsHitTesting(false)
                }
            }
    }

    private var preview: some View {
        ScrollView {
            MarkdownText(markdown: item.markdown, baseSize: 17)
                .textSelection(.enabled)
                .padding(24)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .background(Palette.surface)
    }
}
