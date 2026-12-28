import SwiftUI
import BoardData

/// Document mode for a document card: write markdown, see it rendered.
/// With room (iPad, Mac) both can show side by side, and the last choice is kept. Without it,
/// a document that already has text opens for reading and an empty one for writing.
struct DocumentEditor: View {
    @Bindable var item: CanvasItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 0
    /// The view without room for two columns.
    @State private var narrowMode: Mode
    /// An empty document always opens ready to type, even when the last one was left in reading view.
    @State private var startsWriting: Bool
    @AppStorage("document.mode") private var wideMode: Mode = .split
    @FocusState private var focused: Bool

    enum Mode: String, CaseIterable { case write = "쓰기", split = "나란히", read = "읽기" }

    private var isWide: Bool { sizeClass != .compact && width > 760 }
    private var mode: Mode {
        guard isWide else { return narrowMode }
        return startsWriting && wideMode == .read ? .split : wideMode
    }

    init(item: CanvasItem) {
        self.item = item
        let empty = item.markdown.isEmpty
        _narrowMode = State(initialValue: empty ? .write : .read)
        _startsWriting = State(initialValue: empty)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                #if os(macOS)
                macHeader
                Hairline()
                #endif
                HStack(spacing: 0) {
                    if mode != .read { editor }
                    if mode == .split { Hairline(vertical: true) }
                    if mode != .write { reader }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background(Palette.surface)
            #if os(iOS)
            .navigationTitle(item.markdown.firstLine ?? "문서")
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .principal) { modePicker }
                #endif
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .onChange(of: mode) { _, value in
                // Reading puts the keyboard away. Asking to write brings it up.
                if value == .read { focused = false } else if value == .write { focused = true }
            }
            .onAppear { focused = item.markdown.isEmpty }
            .onChange(of: item.markdown) { item.updatedAt = .now }
        }
        #if os(macOS)
        // The sheet opens at its smallest size: wide enough for two columns, and inside the smallest window (900).
        .frame(minWidth: 840, idealWidth: 960, minHeight: 520, idealHeight: 720)
        #endif
        #if os(iOS)
        .presentationSizing(.page)
        #endif
    }

    private var modePicker: some View {
        Picker("보기", selection: Binding(get: { mode }, set: pick)) {
            ForEach(isWide ? Mode.allCases : [.write, .read], id: \.self) { Text($0.rawValue) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    #if os(macOS)
    /// A sheet's own title bar drops the picker when the title is long, so the Mac draws both itself.
    private var macHeader: some View {
        HStack(spacing: 16) {
            Text(item.markdown.firstLine ?? "문서")
                .typed(.rowStrong)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Spacer(minLength: 0)
            modePicker
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }
    #endif

    private func pick(_ new: Mode) {
        startsWriting = false
        if isWide { wideMode = new } else { narrowMode = new }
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

    private var reader: some View {
        ScrollView {
            MarkdownText(markdown: item.markdown, baseSize: DeviceClass.current == .mac ? 15 : 17, lazy: true)
                .textSelection(.enabled)
                .padding(24)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .background(Palette.surface)
    }
}
