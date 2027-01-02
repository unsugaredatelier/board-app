import SwiftUI
import BoardCore
import BoardData
#if canImport(UIKit)
import UIKit
typealias PlatformView = UIView
typealias PlatformViewRepresentable = UIViewRepresentable
#else
import AppKit
typealias PlatformView = NSView
typealias PlatformViewRepresentable = NSViewRepresentable
#endif

/// A document, read or written where it is. On a card it is laid out once at 100% and scaled with
/// the board, so zooming never changes where lines break; in the document window it scrolls.
struct LiveMarkdownView: PlatformViewRepresentable {
    let item: CanvasItem
    var isEditing = false
    var scrolls = false
    /// Takes the keyboard as soon as it appears.
    var takesFocus = false
    var baseSize: CGFloat = 13
    var zoom: CGFloat = 1
    /// Height of the text in canvas points.
    var onHeight: (CGFloat) -> Void = { _ in }
    /// Where the caret is, in canvas points from the text's top-left corner.
    var onCaret: (CGRect) -> Void = { _ in }
    var onEnd: () -> Void = {}

    private func make() -> MarkdownHost {
        let host = MarkdownHost(baseSize: baseSize, isEditing: isEditing, scrolls: scrolls)
        host.takesFocus = takesFocus
        update(host)
        if isEditing, !scrolls { host.caret = DocumentCards.shared.takeCaret(of: item.id) }
        return host
    }

    private func update(_ host: MarkdownHost) {
        host.onHeight = onHeight
        host.onCaret = onCaret
        host.onEnd = onEnd
        host.onChange = { [item] text in
            guard !item.isDeleted, item.markdown != text else { return }
            item.markdown = text
            item.updatedAt = .now
        }
        host.zoom = zoom
        if isEditing {
            host.load(item.markdown)
        } else {
            // Only what can show: a card never lays out a whole book to show its first page.
            host.load(LiveMarkdown.prefix(item.markdown, lines: Int(item.height / 8) + 2, charactersPerLine: max(1, Int(item.width / 4))))
            DocumentCards.shared.register(host, for: item.id)
        }
    }

    #if canImport(UIKit)
    func makeUIView(context: Context) -> MarkdownHost { make() }
    func updateUIView(_ host: MarkdownHost, context: Context) { update(host) }
    static func dismantleUIView(_ host: MarkdownHost, coordinator: ()) { host.close() }
    #else
    func makeNSView(context: Context) -> MarkdownHost { make() }
    func updateNSView(_ host: MarkdownHost, context: Context) { update(host) }
    static func dismantleNSView(_ host: MarkdownHost, coordinator: ()) { host.close() }
    #endif
}

/// The documents on screen, so a tap on a card can find the letter or the checkbox under it.
@MainActor
final class DocumentCards {
    static let shared = DocumentCards()
    private let hosts = NSMapTable<NSUUID, MarkdownHost>.strongToWeakObjects()
    private var caret: (id: UUID, position: Int)?

    func register(_ host: MarkdownHost, for id: UUID) { hosts.setObject(host, forKey: id as NSUUID) }

    /// The checklist line whose box is at `point` (canvas points from the text's corner).
    func checkbox(of id: UUID, at point: CGPoint) -> Int? { hosts.object(forKey: id as NSUUID)?.core.checkbox(at: point) }

    /// Writing in this document starts at the letter under `point`, or at the end.
    func startWriting(_ id: UUID, at point: CGPoint?) {
        caret = point.flatMap { p in hosts.object(forKey: id as NSUUID).map { (id, $0.core.position(at: p)) } }
    }

    fileprivate func takeCaret(of id: UUID) -> Int? {
        defer { caret = nil }
        return caret?.id == id ? caret?.position : nil
    }
}

// MARK: - Behaviour shared by both platforms

extension MarkdownHost {
    /// Shows `markdown`. Text typed here comes back unchanged and is left alone; anything else came
    /// from another device and replaces it.
    func load(_ markdown: String) {
        guard markdown != loaded else { return }
        loaded = markdown
        let text = LiveMarkdown.normalized(markdown)
        guard text != core.storage.string else { return }
        let caret = selection
        isPerforming = true
        core.storage.replaceCharacters(in: NSRange(location: 0, length: core.storage.length), with: text)
        let length = core.storage.length
        if isEditing { selection = NSRange(location: min(caret.location, length), length: 0) }
        isPerforming = false
        forgetUndo()
        refresh(report: false)
        relayout()
    }

    func perform(_ edit: LiveEdit) {
        isPerforming = true
        replace(edit.range, with: edit.text)
        selection = edit.selection
        isPerforming = false
        refresh()
    }

    /// After every change of the text or the selection.
    func refresh(report: Bool = true) {
        guard !isPerforming else { return }
        // The system is in the middle of a change: layout has to wait for its end.
        guard core.storage.editedMask.isEmpty else { return refreshSoon() }
        isPerforming = true
        defer { isPerforming = false }
        let typing = hasKeyboard
        let changed = core.update(selection: typing ? selection : nil, marked: marked)
        if typing { setTypingAttributes(core.typingAttributes(at: selection.location)) }
        if changed, report {
            loaded = core.source
            onChange(core.source)
        }
        guard report else { return }
        fit()
        if !scrolls { onHeight(core.contentHeight) }
        if typing { onCaret(core.caretRect(at: selection.location)) }
    }

    private func refreshSoon() {
        guard !isWaiting else { return }
        isWaiting = true
        skipped += 1
        DispatchQueue.main.async { [weak self] in
            self?.isWaiting = false
            self?.refresh()
        }
    }

    /// The keys that do more than type. Returns whether it was handled.
    func typed(_ text: String, replacing range: NSRange) -> Bool {
        guard !isPerforming, range == selection || text.isEmpty else { return false }
        let edit: LiveEdit?
        switch text {
        case "\n": edit = LiveMarkdown.newline(core.storage.string, range)
        case " ": edit = LiveMarkdown.space(core.storage.string, range)
        case "\t": edit = LiveMarkdown.indent(core.storage.string, range, by: 1)
        case "":
            guard range.length == 1, selection.length == 0, NSMaxRange(range) == selection.location else { return false }
            edit = LiveMarkdown.backspace(core.storage.string, selection)
        default: return false
        }
        guard let edit else { return false }
        perform(edit)
        return true
    }

    func format(_ style: LiveMarkdown.LineStyle) { perform(LiveMarkdown.toggle(style, core.storage.string, selection)) }
    func wrap(_ sign: String) { perform(LiveMarkdown.wrap(core.storage.string, selection, sign: sign)) }
    func indent(by step: Int) { LiveMarkdown.indent(core.storage.string, selection, by: step).map(perform) }

    func toggleCheck(at position: Int) {
        LiveMarkdown.toggleCheck(core.storage.string, at: position, selection: selection).map(perform)
    }

    /// Lays out again for a new size and tells the card how tall the text is, once this pass is over.
    func relayout() {
        guard bounds.width > 0 else { return }
        fit()
        guard !scrolls else { return }
        let height = core.contentHeight
        guard height != reported else { return }
        reported = height
        DispatchQueue.main.async { [weak self] in self?.onHeight(height) }
    }

    /// Width for the text on a card, in canvas points. Rounded, so zooming never moves a line break.
    var cardWidth: CGFloat { max(40, (bounds.width / max(zoom, 0.01) * 2).rounded() / 2) }

    /// In the document window: a readable column in the middle.
    static func sideInset(_ width: CGFloat) -> CGFloat { max(24, (width - 720) / 2) }
}

#if canImport(UIKit)

// MARK: - iPhone and iPad

final class MarkdownHost: UIView, UITextViewDelegate, UIGestureRecognizerDelegate {
    let core: MarkdownTextCore
    let isEditing: Bool
    let scrolls: Bool
    var takesFocus = false
    /// Where to start writing; `nil`: at the end.
    var caret: Int?
    var onHeight: (CGFloat) -> Void = { _ in }
    var onCaret: (CGRect) -> Void = { _ in }
    var onChange: (String) -> Void = { _ in }
    var onEnd: () -> Void = {}
    var loaded: String?
    var isPerforming = false
    var isWaiting = false
    var skipped = 0
    var reported: CGFloat?
    var zoom: CGFloat = 1 { didSet { if zoom != oldValue { setNeedsLayout(); sharpenSoon() } } }

    private let textView: MarkdownTextView
    private var isClosed = false
    private var sharpening: DispatchWorkItem?
    private var lastSelection = NSRange()

    init(baseSize: CGFloat, isEditing: Bool, scrolls: Bool) {
        core = MarkdownTextCore(baseSize: baseSize)
        self.isEditing = isEditing
        self.scrolls = scrolls
        textView = MarkdownTextView(frame: .zero, textContainer: core.container)
        super.init(frame: .zero)
        textView.host = self
        textView.delegate = self
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.isScrollEnabled = scrolls
        textView.isEditable = isEditing
        textView.isSelectable = isEditing
        textView.tintColor = UIColor(Palette.accent)
        // "--" must stay two hyphens, and quotes plain, for Markdown.
        textView.smartDashesType = .no
        textView.smartQuotesType = .no
        textView.textDragInteraction?.isEnabled = false
        // Only the document being written is a text field; a shown one is part of its card.
        textView.accessibilityIdentifier = isEditing ? "document.text" : nil
        textView.accessibilityLabel = "문서 내용"
        textView.alwaysBounceVertical = scrolls
        textView.keyboardDismissMode = scrolls ? .interactive : .none
        isUserInteractionEnabled = isEditing
        isAccessibilityElement = false
        accessibilityElementsHidden = !isEditing
        clipsToBounds = !isEditing || scrolls
        addSubview(textView)
        if isEditing {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tappedCheckbox))
            tap.delegate = self
            textView.addGestureRecognizer(tap)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        relayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        sharpenSoon()
        guard takesFocus else { return }
        takesFocus = false
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, !self.isClosed else { return }
            let length = self.core.storage.length
            self.textView.becomeFirstResponder()
            self.textView.selectedRange = NSRange(location: min(self.caret ?? length, length), length: 0)
            self.refresh()
        }
    }

    func fit() {
        guard bounds.width > 0 else { return }
        if scrolls {
            let side = Self.sideInset(bounds.width)
            if textView.frame != bounds {
                textView.frame = bounds
                textView.textContainerInset = UIEdgeInsets(top: 24, left: side, bottom: 48, right: side)
            }
            setWidth(bounds.width - 2 * side)
            return
        }
        setWidth(cardWidth)
        // While writing, the blank part of the card under the text takes taps too.
        let height = max(core.contentHeight, isEditing ? bounds.height / zoom : 0)
        let size = CGSize(width: core.width, height: height)
        if textView.bounds.size != size { textView.bounds = CGRect(origin: .zero, size: size) }
        let transform = CGAffineTransform(scaleX: zoom, y: zoom)
        if textView.transform != transform { textView.transform = transform }
        textView.center = CGPoint(x: size.width * zoom / 2, y: size.height * zoom / 2)
    }

    private func setWidth(_ width: CGFloat) {
        guard core.width != width, width > 0 else { return }
        core.width = width
        core.update(selection: hasKeyboard ? selection : nil, marked: marked) // tables depend on the width
    }

    /// Letters are redrawn at the board's zoom once it settles; while pinching the picture just scales.
    private func sharpenSoon() {
        sharpening?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sharpen() }
        sharpening = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (window == nil ? 0.15 : 0.08), execute: work)
    }

    private func sharpen() {
        guard let window, !scrolls else { return }
        let scale = window.screen.scale * min(max(zoom, 0.25), 3)
        func apply(_ view: UIView) {
            if view.contentScaleFactor != scale {
                view.contentScaleFactor = scale
                view.setNeedsDisplay()
            }
            view.subviews.forEach(apply)
        }
        apply(textView)
    }

    func close() {
        isClosed = true
        if textView.isFirstResponder { textView.resignFirstResponder() }
    }

    func end() {
        if scrolls { textView.resignFirstResponder() } else { onEnd() }
    }

    // MARK: Text

    var hasKeyboard: Bool { textView.isFirstResponder }
    var selection: NSRange {
        get { textView.selectedRange }
        set { textView.selectedRange = newValue }
    }
    var marked: NSRange? { nil } // UIKit draws its own underline

    func setTypingAttributes(_ attributes: [NSAttributedString.Key: Any]) { textView.typingAttributes = attributes }
    func forgetUndo() { textView.undoManager?.removeAllActions() }

    func replace(_ range: NSRange, with text: String) {
        guard let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
              let end = textView.position(from: start, offset: range.length),
              let place = textView.textRange(from: start, to: end) else { return }
        textView.replace(place, withText: text)
    }

    /// Return, space and delete do more than type. Handled where the keyboard hands them over, not in
    /// `shouldChangeTextIn`: changing the text while UIKit asks about a change leaves its layout stuck.
    fileprivate func handles(_ text: String) -> Bool {
        if text.isEmpty {
            guard selection.length == 0, selection.location > 0, textView.markedTextRange == nil else { return false }
            return typed("", replacing: NSRange(location: selection.location - 1, length: 1))
        }
        if text == "\n", textView.markedTextRange != nil { textView.unmarkText() }
        return typed(text, replacing: selection)
    }

    func textViewDidChange(_ textView: UITextView) { refresh() }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isPerforming, core.storage.editedMask.isEmpty else { return }
        let now = textView.selectedRange
        if now.length == 0, textView.markedTextRange == nil {
            let snapped = core.snapped(now.location, from: lastSelection.location)
            if snapped != now.location {
                lastSelection = NSRange(location: snapped, length: 0)
                textView.selectedRange = lastSelection
                return
            }
        }
        lastSelection = now
        // A letter was just typed: `textViewDidChange` follows and does it once.
        if core.storage.length == (core.source as NSString).length { refresh() }
    }

    var diagnosis: String {
        "mask \(core.storage.editedMask.rawValue) skipped \(skipped) performing \(isPerforming) text \(core.storage.length)/\((core.source as NSString).length) height \(core.layout.usedRect(for: core.container).maxY) reported \(reported ?? -1) bounds \(bounds.size) zoom \(zoom)"
    }

    func textViewDidBeginEditing(_ textView: UITextView) { refresh() }

    func textViewDidEndEditing(_ textView: UITextView) {
        refresh()
        guard !isClosed, !scrolls else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed, !self.textView.isFirstResponder else { return }
            self.onEnd()
        }
    }

    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let url = core.link(at: range.location) else { return nil }
        let open = UIAction(title: "링크 열기", image: UIImage(systemName: "arrow.up.right")) { _ in UIApplication.shared.open(url) }
        return UIMenu(children: [open] + suggestedActions)
    }

    // MARK: Checkboxes

    private func checkbox(under touch: CGPoint) -> Int? {
        core.checkbox(at: CGPoint(x: touch.x - textView.textContainerInset.left, y: touch.y - textView.textContainerInset.top))
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        checkbox(under: touch.location(in: textView)) != nil
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other.view?.isDescendant(of: textView) == true && other is UITapGestureRecognizer
    }

    @objc private func tappedCheckbox(_ tap: UITapGestureRecognizer) {
        if let line = checkbox(under: tap.location(in: textView)) { toggleCheck(at: line) }
    }
}

final class MarkdownTextView: UITextView {
    weak var host: MarkdownHost?

    /// Always as tall as the line's letters, also on an empty heading or right after a hidden sign.
    override func caretRect(for position: UITextPosition) -> CGRect {
        let drawn = super.caretRect(for: position)
        guard let core = host?.core, core.storage.length == (core.source as NSString).length else { return drawn }
        let rect = core.caretRect(at: offset(from: beginningOfDocument, to: position))
        return CGRect(x: rect.minX + textContainerInset.left, y: rect.minY + textContainerInset.top, width: max(2, drawn.width), height: rect.height)
    }

    override var accessibilityLabel: String? { get { host.map { "문서 내용 " + $0.diagnosis } } set {} } // TEMPORARY

    override func insertText(_ text: String) {
        if host?.handles(text) != true { super.insertText(text) }
    }

    override func deleteBackward() {
        if host?.handles("") != true { super.deleteBackward() }
    }

    private lazy var bar = FormatBar(buttons: [
        ("제목", "textformat.size", { $0.format(.heading) }),
        ("굵게", "bold", { $0.wrap("**") }),
        ("할 일", "checklist", { $0.format(.check) }),
        ("목록", "list.bullet", { $0.format(.bullet) }),
        ("내어쓰기", "decrease.indent", { $0.indent(by: -1) }),
        ("들여쓰기", "increase.indent", { $0.indent(by: 1) }),
    ], host: { [weak self] in self?.host })

    /// The format buttons over the keyboard: "#", "-" and "[" are two keyboards away on an iPhone.
    override var inputAccessoryView: UIView? {
        get { isEditable ? bar : nil }
        set {}
    }

    override var keyCommands: [UIKeyCommand]? {
        func command(_ title: String, _ input: String, _ modifiers: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
            let command = UIKeyCommand(title: title, action: action, input: input, modifierFlags: modifiers)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        return (super.keyCommands ?? []) + [
            command("굵게", "b", .command, #selector(makeBold)),
            command("기울임", "i", .command, #selector(makeItalic)),
            command("할 일", "l", [.command, .shift], #selector(makeChecklist)),
            command("내어쓰기", "\t", .shift, #selector(outdent)),
            command("완료", UIKeyCommand.inputEscape, [], #selector(finish)),
            command("완료", "\r", .command, #selector(finish)),
        ]
    }

    @objc private func makeBold() { host?.wrap("**") }
    @objc private func makeItalic() { host?.wrap("*") }
    @objc private func makeChecklist() { host?.format(.check) }
    @objc private func outdent() { host?.indent(by: -1) }
    @objc private func finish() { host?.end() }
}

/// All the format buttons and 완료 side by side, also on the narrowest iPhone: a toolbar's own spacing
/// pushes the outer ones off the screen.
private final class FormatBar: UIInputView {
    init(buttons: [(title: String, symbol: String, action: (MarkdownHost) -> Void)], host: @escaping () -> MarkdownHost?) {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 48), inputViewStyle: .keyboard)
        autoresizingMask = .flexibleWidth
        let row = UIStackView()
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        for (title, symbol, action) in buttons {
            let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
            let button = UIButton(type: .system, primaryAction: UIAction(image: image) { _ in host().map(action) })
            button.accessibilityLabel = title
            button.tintColor = UIColor(Palette.ink)
            row.addArrangedSubview(button)
            let width = button.widthAnchor.constraint(equalToConstant: 52)
            width.priority = .defaultHigh
            width.isActive = true
            if let first = row.arrangedSubviews.first, first !== button {
                button.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true
            }
        }
        let space = UIView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(space)
        let done = UIButton(type: .system, primaryAction: UIAction(title: "완료") { _ in host()?.end() })
        done.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        done.tintColor = UIColor(Palette.ink)
        done.setContentCompressionResistancePriority(.required, for: .horizontal)
        done.widthAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        row.addArrangedSubview(done)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

#else

// MARK: - Mac

final class MarkdownHost: NSView, NSTextViewDelegate {
    let core: MarkdownTextCore
    let isEditing: Bool
    let scrolls: Bool
    var takesFocus = false
    /// Where to start writing; `nil`: at the end.
    var caret: Int?
    var onHeight: (CGFloat) -> Void = { _ in }
    var onCaret: (CGRect) -> Void = { _ in }
    var onChange: (String) -> Void = { _ in }
    var onEnd: () -> Void = {}
    var loaded: String?
    var isPerforming = false
    var isWaiting = false
    var skipped = 0
    var reported: CGFloat?
    var zoom: CGFloat = 1 {
        didSet {
            guard zoom != oldValue else { return }
            needsLayout = true
            textView.needsDisplay = true
        }
    }

    private let textView: MarkdownTextView
    /// Its bounds are in canvas points, so AppKit scales the text, the mouse and the caret together.
    private let scaler = FlippedView()
    private let scroll = NSScrollView()
    private let undo = UndoManager()
    private var isClosed = false

    override var isFlipped: Bool { true }

    init(baseSize: CGFloat, isEditing: Bool, scrolls: Bool) {
        core = MarkdownTextCore(baseSize: baseSize)
        self.isEditing = isEditing
        self.scrolls = scrolls
        textView = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100), textContainer: core.container)
        super.init(frame: .zero)
        clipsToBounds = !isEditing || scrolls
        textView.host = self
        textView.delegate = self
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = isEditing
        textView.isSelectable = isEditing
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = scrolls
        textView.textContainerInset = .zero
        textView.insertionPointColor = NSColor(Palette.accent)
        // "--" must stay two hyphens, and quotes plain, for Markdown.
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.setAccessibilityLabel("문서 내용")
        textView.setAccessibilityIdentifier("document.text")
        setAccessibilityHidden(!isEditing)
        if scrolls {
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.scrollerStyle = .overlay
            scroll.documentView = textView
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            addSubview(scroll)
        } else {
            scaler.addSubview(textView)
            addSubview(scaler)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// While only shown, clicks and drags go to the card.
    override func hitTest(_ point: NSPoint) -> NSView? { isEditing ? super.hitTest(point) : nil }

    override func layout() {
        super.layout()
        relayout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, takesFocus else { return }
        takesFocus = false
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, !self.isClosed else { return }
            let length = self.core.storage.length
            window.makeFirstResponder(self.textView)
            self.textView.setSelectedRange(NSRange(location: min(self.caret ?? length, length), length: 0))
            self.refresh()
        }
    }

    func fit() {
        guard bounds.width > 0 else { return }
        if scrolls {
            let side = Self.sideInset(bounds.width)
            scroll.frame = bounds
            textView.textContainerInset = NSSize(width: side, height: 24)
            setWidth(bounds.width - 2 * side)
            textView.minSize = NSSize(width: bounds.width, height: bounds.height)
            textView.setFrameSize(NSSize(width: bounds.width, height: max(bounds.height, core.contentHeight + 48)))
            return
        }
        scaler.frame = bounds
        scaler.setBoundsSize(NSSize(width: bounds.width / zoom, height: bounds.height / zoom))
        setWidth(cardWidth)
        // While writing, the blank part of the card under the text takes clicks too.
        textView.frame = NSRect(x: 0, y: 0, width: core.width, height: max(core.contentHeight, isEditing ? bounds.height / zoom : 0))
    }

    private func setWidth(_ width: CGFloat) {
        guard core.width != width, width > 0 else { return }
        core.width = width
        core.update(selection: hasKeyboard ? selection : nil, marked: marked) // tables depend on the width
    }

    func close() {
        isClosed = true
        if hasKeyboard { window?.makeFirstResponder(nil) }
    }

    func end() { onEnd() }

    // MARK: Text

    var hasKeyboard: Bool { window != nil && window?.firstResponder === textView }
    var selection: NSRange {
        get { textView.selectedRange() }
        set { textView.setSelectedRange(newValue) }
    }
    var marked: NSRange? { textView.hasMarkedText() ? textView.markedRange() : nil }

    func setTypingAttributes(_ attributes: [NSAttributedString.Key: Any]) { textView.typingAttributes = attributes }
    func forgetUndo() { undo.removeAllActions() }
    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    func replace(_ range: NSRange, with text: String) {
        guard textView.shouldChangeText(in: range, replacementString: text) else { return }
        core.storage.replaceCharacters(in: range, with: text)
        textView.didChangeText()
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        guard text == " ", !textView.hasMarkedText() else { return true }
        return !typed(" ", replacing: range)
    }

    func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
        let selection = textView.selectedRange()
        switch command {
        case #selector(NSResponder.insertNewline(_:)): return typed("\n", replacing: selection)
        case #selector(NSResponder.insertTab(_:)): return typed("\t", replacing: selection)
        case #selector(NSResponder.insertBacktab(_:)):
            indent(by: -1)
            return true
        case #selector(NSResponder.deleteBackward(_:)):
            guard selection.location > 0 else { return false }
            return typed("", replacing: NSRange(location: selection.location - 1, length: 1))
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
            end()
            return true
        default: return false
        }
    }

    func textDidChange(_ notification: Notification) { refresh() }

    func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
        guard !isPerforming, new.length == 0, !textView.hasMarkedText(), core.storage.editedMask.isEmpty else { return new }
        return NSRange(location: core.snapped(new.location, from: old.location), length: 0)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        // A letter was just typed: `textDidChange` follows and does it once.
        if core.storage.editedMask.isEmpty, core.storage.length == (core.source as NSString).length { refresh() }
    }

    func textDidEndEditing(_ notification: Notification) {
        guard !isClosed, !scrolls else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isClosed, !self.hasKeyboard else { return }
            self.onEnd()
        }
    }

    /// Scrolling and pinching over the text move the board, like over the rest of the card.
    fileprivate var board: NSScrollView? {
        guard !scrolls else { return nil }
        func find(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.documentView is InkDocumentView { return scroll }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }
        return window?.contentView.flatMap(find)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class MarkdownTextView: NSTextView {
    weak var host: MarkdownHost?

    private func position(of event: NSEvent) -> (point: CGPoint, index: Int)? {
        guard let host else { return nil }
        let place = convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: place.x - textContainerOrigin.x, y: place.y - textContainerOrigin.y)
        return (point, host.core.position(at: point))
    }

    override func mouseDown(with event: NSEvent) {
        if let host, let place = position(of: event) {
            if let line = host.core.checkbox(at: place.point) { return host.toggleCheck(at: line) }
            if event.modifierFlags.contains(.command), let url = host.core.link(at: place.index) {
                NSWorkspace.shared.open(url)
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        if let host, let place = position(of: event), let url = host.core.link(at: place.index) {
            let item = NSMenuItem(title: "링크 열기", action: #selector(openLink), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            menu?.insertItem(item, at: 0)
        }
        return menu
    }

    @objc private func openLink(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { NSWorkspace.shared.open(url) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let host, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let keys = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (keys, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "b"): host.wrap("**")
        case (.command, "i"): host.wrap("*")
        case ([.command, .shift], "l"): host.format(.check)
        case (.command, "\r"): host.end()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func scrollWheel(with event: NSEvent) {
        if let board = host?.board { board.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }

    override func magnify(with event: NSEvent) {
        if let board = host?.board { board.magnify(with: event) } else { super.magnify(with: event) }
    }
}
#endif
