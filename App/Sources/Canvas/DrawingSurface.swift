import SwiftUI
import PencilKit
import BoardData

#if os(iOS)
import UIKit

/// The scrolling, zooming base of the canvas, with PencilKit ink.
/// Pencil writes; fingers scroll and zoom. Both work at the same time.
struct DrawingSurface: UIViewRepresentable {
    let board: Board
    let viewport: CanvasViewport
    /// The pen palette (system PKToolPicker, the same one as Notes) is on, and no card text is
    /// being edited. iPad: Pencil writes either way, the palette only picks the tool. iPhone has
    /// no Pencil, so a finger writes only while this is on; two fingers still pan and zoom.
    let isActive: Bool
    /// A finger tap on empty canvas.
    var onBackgroundTap: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(board: board, viewport: viewport) }

    static var defaultTool: PKInkingTool { PKInkingTool(.pen, color: .black, width: 2) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = LayoutReportingCanvas()
        canvas.drawingPolicy = .pencilOnly
        // Graphite ink. Plain black (not a dynamic color) so stored strokes stay stable;
        // PencilKit shows it light in dark mode by itself.
        canvas.tool = Self.defaultTool
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.contentSize = CGSize(width: CanvasViewport.contentSide, height: CanvasViewport.contentSide)
        canvas.minimumZoomScale = CanvasViewport.minZoom
        canvas.maximumZoomScale = CanvasViewport.maxZoom
        canvas.showsHorizontalScrollIndicator = false
        canvas.showsVerticalScrollIndicator = false
        canvas.contentInsetAdjustmentBehavior = .never
        context.coordinator.canvas = canvas
        context.coordinator.showDrawing(context.coordinator.loadDrawing())
        context.coordinator.observeAppLifecycle()
        context.coordinator.observeTextEditing()
        canvas.delegate = context.coordinator
        canvas.onLayout = { [weak coordinator = context.coordinator] in
            coordinator?.publish()
            coordinator?.applyCenterRequest()
        }

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        tap.cancelsTouchesInView = false
        canvas.addGestureRecognizer(tap)

        let picker = PKToolPicker()
        // Remember the chosen tool, width and colour across boards and launches, like Notes.
        picker.stateAutosaveName = "board.pen"
        picker.addObserver(canvas)
        context.coordinator.toolPicker = picker
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onBackgroundTap = onBackgroundTap
        coordinator.reloadIfChangedRemotely()

        _ = viewport.centerRequest // observe it
        _ = viewport.chromeInsets
        _ = viewport.titleHeight
        _ = viewport.chrome?.sidebar
        _ = viewport.panelFrame
        coordinator.applyCenterRequest()
        if let zoom = viewport.zoomRequest {
            DispatchQueue.main.async { viewport.zoomRequest = nil }
            coordinator.zoom(to: zoom)
        }

        let showPicker = isActive
        if UIDevice.current.userInterfaceIdiom == .phone {
            canvas.drawingPolicy = showPicker ? .anyInput : .pencilOnly
        }
        coordinator.toolPicker?.setVisible(showPicker, forFirstResponder: canvas)
        // The palette shows only while the canvas is first responder, but the canvas must never take
        // focus from a text field (the panel's quick input, the title, search): that closed the
        // keyboard the moment it opened. So claim focus only when the palette is switched on, and
        // again once typing ends elsewhere; never on an ordinary update.
        let wasActive = coordinator.isActive
        coordinator.isActive = showPicker
        if showPicker, !wasActive {
            DispatchQueue.main.async { coordinator.claimFocusIfFree() }
        } else if !showPicker, canvas.isFirstResponder {
            DispatchQueue.main.async { canvas.resignFirstResponder() }
        }
    }

    static func dismantleUIView(_ canvas: PKCanvasView, coordinator: Coordinator) {
        coordinator.saveNow()
        coordinator.toolPicker?.setVisible(false, forFirstResponder: canvas)
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let board: Board
        let viewport: CanvasViewport
        weak var canvas: PKCanvasView?
        var toolPicker: PKToolPicker?
        var hasCentered = false
        var onBackgroundTap: () -> Void = {}
        private var lastData: Data?

        @objc func tapped() { onBackgroundTap() }
        private var pendingSave: DispatchWorkItem?

        init(board: Board, viewport: CanvasViewport) {
            self.board = board
            self.viewport = viewport
        }

        func loadDrawing() -> PKDrawing {
            lastData = board.drawingData
            return board.drawingData.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
        }

        private var isLoading = false
        private var observers: [NSObjectProtocol] = []

        /// The board was deleted (here or on another device) while open: write nothing more to it.
        private var isBoardGone: Bool { board.modelContext == nil || board.isDeleted }

        /// Shows a drawing without treating it as a local edit.
        func showDrawing(_ drawing: PKDrawing) {
            isLoading = true
            canvas?.drawing = drawing
            isLoading = false
        }

        /// Another device synced new ink. With no unsaved local ink, show it; otherwise
        /// the next save merges both, so neither device's strokes are lost.
        func reloadIfChangedRemotely() {
            guard !isBoardGone, pendingSave == nil, board.drawingData != lastData else { return }
            showDrawing(loadDrawing())
        }

        /// Saves pending ink when the app leaves the foreground; iOS may end it without warning.
        func observeAppLifecycle() {
            let center = NotificationCenter.default
            for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.pendingSave != nil else { return }
                        self.saveNow()
                        if let context = self.board.modelContext { SaveStatus.shared.flush(BoardStore(context: context)) }
                    }
                })
            }
        }

        deinit {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
        }

        /// The pen palette is meant to be showing (see `DrawingSurface.isActive`).
        var isActive = false

        /// Makes the canvas first responder so the palette shows, unless someone is typing.
        func claimFocusIfFree() {
            guard isActive, let canvas, canvas.window != nil, !canvas.isFirstResponder else { return }
            if let responder = UIResponder.current, responder !== canvas, responder is UIKeyInput { return }
            canvas.becomeFirstResponder()
        }

        /// When a text field or view stops editing (keyboard closed, or focus moved), bring the
        /// palette back if nothing else took the focus.
        func observeTextEditing() {
            let center = NotificationCenter.default
            for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    // Let a field that is taking over the focus finish becoming first responder.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        MainActor.assumeIsolated { self?.claimFocusIfFree() }
                    }
                })
            }
        }

        /// The opening view, re-applied while layout settles (sidebar, panel, toolbar) until the user moves the board.
        private var settling: (target: CGPoint, fit: CGSize?)?
        private var settledLayout: [CGFloat] = []
        private var isApplying = false

        func applyCenterRequest() {
            guard let canvas, canvas.bounds.width > 0 else { return }
            viewport.size = canvas.bounds.size
            viewport.updateInsets(surface: canvas.convert(canvas.bounds, to: nil))
            let layout = [canvas.bounds.width, canvas.bounds.height, viewport.insets.leading,
                          viewport.insets.trailing, viewport.insets.top, viewport.insets.bottom]
            let animated: Bool
            if let target = viewport.centerRequest {
                settling = (target, viewport.fitRequest)
                viewport.fitRequest = nil
                animated = hasCentered
                DispatchQueue.main.async { [viewport] in viewport.centerRequest = nil }
            } else if settling != nil, layout != settledLayout {
                animated = false
            } else {
                return
            }
            guard let opening = settling else { return }
            settledLayout = layout
            isApplying = true
            if animated, let fit = opening.fit {
                // "전체 보기" and the like: glide zoom and position together.
                let scale = viewport.fittingZoom(fit)
                viewport.zoom = scale
                let offset = viewport.offset(centering: opening.target)
                UIView.animate(withDuration: 0.32, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                    canvas.zoomScale = scale
                    canvas.contentOffset = offset
                }
            } else {
                if let fit = opening.fit { canvas.setZoomScale(viewport.fittingZoom(fit), animated: false) }
                viewport.zoom = canvas.zoomScale
                canvas.setContentOffset(viewport.offset(centering: opening.target), animated: animated)
            }
            isApplying = false
            hasCentered = true
        }

        /// Zooms around the middle of the screen (menu and keyboard zoom).
        func zoom(to scale: CGFloat) {
            guard let canvas else { return }
            settling = nil
            viewport.userMoved = true
            let middle = CGPoint(x: canvas.bounds.width / 2, y: canvas.bounds.height / 2)
            let anchor = CGPoint(x: (canvas.contentOffset.x + middle.x) / canvas.zoomScale,
                                 y: (canvas.contentOffset.y + middle.y) / canvas.zoomScale)
            UIView.animate(withDuration: 0.2) {
                canvas.zoomScale = scale
                canvas.contentOffset = CGPoint(x: anchor.x * canvas.zoomScale - middle.x,
                                               y: anchor.y * canvas.zoomScale - middle.y)
            }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { settling = nil; viewport.userMoved = true }
        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            if !isApplying { settling = nil; viewport.userMoved = true }
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isLoading else { return }
            pendingSave?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.saveNow() }
            pendingSave = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        }

        func saveNow() {
            pendingSave?.cancel()
            pendingSave = nil
            guard let canvas, !isBoardGone else { return }
            var drawing = canvas.drawing
            // Ink arrived from another device since we loaded: merge instead of overwriting it.
            if board.drawingData != lastData {
                let base = lastData.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
                let remote = board.drawingData.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
                drawing = InkMerge.merge(base: base, local: drawing, remote: remote)
                showDrawing(drawing)
            }
            let data: Data? = drawing.strokes.isEmpty ? nil : drawing.dataRepresentation()
            guard data != lastData else { return }
            lastData = data
            board.drawingData = data
            board.updatedAt = .now
            scheduleRecognition(of: drawing)
        }

        /// Handwriting is read for search a few seconds after writing stops, not after every stroke.
        private func scheduleRecognition(of drawing: PKDrawing) {
            recognitionTask?.cancel()
            recognitionTask = Task { [weak self, board] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                let text = await HandwritingRecognizer.recognize(drawing)
                guard !Task.isCancelled, let self, !self.isBoardGone else { return }
                if board.drawingText != text { board.drawingText = text }
            }
        }

        private var recognitionTask: Task<Void, Never>?

        func scrollViewDidScroll(_ scrollView: UIScrollView) { publish() }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { publish() }

        func publish() {
            guard let canvas else { return }
            if viewport.offset != canvas.contentOffset { viewport.offset = canvas.contentOffset }
            if viewport.zoom != canvas.zoomScale { viewport.zoom = canvas.zoomScale }
            if viewport.size != canvas.bounds.size { viewport.size = canvas.bounds.size }
        }
    }
}

/// Three-way merge of ink by stroke identity (creation time + bounds), so writing on two
/// devices at once keeps both: remote strokes stay unless erased here, local new strokes are added.
enum InkMerge {
    private struct Key: Hashable {
        let created: Date
        let bounds: [CGFloat]
        init(_ stroke: PKStroke) {
            created = stroke.path.creationDate
            let b = stroke.renderBounds
            bounds = [b.minX, b.minY, b.width, b.height].map { ($0 * 10).rounded() }
        }
    }

    static func merge(base: PKDrawing, local: PKDrawing, remote: PKDrawing) -> PKDrawing {
        let baseKeys = Set(base.strokes.map(Key.init))
        let localKeys = Set(local.strokes.map(Key.init))
        let erasedHere = baseKeys.subtracting(localKeys)
        let kept = remote.strokes.filter { !erasedHere.contains(Key($0)) }
        let keptKeys = Set(kept.map(Key.init))
        let addedHere = local.strokes.filter { !baseKeys.contains(Key($0)) && !keptKeys.contains(Key($0)) }
        return PKDrawing(strokes: kept + addedHere)
    }
}

final class LayoutReportingCanvas: PKCanvasView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

@MainActor
extension UIResponder {
    private static weak var found: UIResponder?

    /// The current first responder, found by sending an action to nil (UIKit routes it there).
    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(reportAsFirstResponder), to: nil, from: nil, for: nil)
        return found
    }

    @objc private func reportAsFirstResponder() { UIResponder.found = self }
}

#elseif os(macOS)
import AppKit

/// Mac: scroll and pinch-zoom with the trackpad. Ink from iPad is shown, not edited.
struct DrawingSurface: NSViewRepresentable {
    let board: Board
    let viewport: CanvasViewport
    let isActive: Bool
    var onBackgroundTap: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(viewport: viewport) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.allowsMagnification = true
        scroll.minMagnification = CanvasViewport.minZoom
        scroll.maxMagnification = CanvasViewport.maxZoom

        let document = InkDocumentView(frame: CGRect(x: 0, y: 0, width: CanvasViewport.contentSide, height: CanvasViewport.contentSide))
        document.drawing = board.drawingData.flatMap { try? PKDrawing(data: $0) }
        scroll.documentView = document
        let click = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.clicked))
        click.delaysPrimaryMouseButtonEvents = false
        document.addGestureRecognizer(click)

        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.observe(scroll)
        DispatchQueue.main.async { context.coordinator.sync(scroll) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.onBackgroundTap = onBackgroundTap
        if let document = scroll.documentView as? InkDocumentView, document.sourceData != board.drawingData {
            document.sourceData = board.drawingData
            document.drawing = board.drawingData.flatMap { try? PKDrawing(data: $0) }
        }
        _ = viewport.centerRequest // observe it
        if let zoom = viewport.zoomRequest {
            DispatchQueue.main.async {
                guard viewport.zoomRequest == zoom else { return }
                viewport.zoomRequest = nil
                let visible = scroll.documentVisibleRect
                scroll.setMagnification(zoom, centeredAt: CGPoint(x: visible.midX, y: visible.midY))
            }
        }
        DispatchQueue.main.async { context.coordinator.sync(scroll) }
    }

    @MainActor
    final class Coordinator: NSObject {
        let viewport: CanvasViewport
        var onBackgroundTap: () -> Void = {}
        private var observers: [NSObjectProtocol] = []

        @objc func clicked() { onBackgroundTap() }

        init(viewport: CanvasViewport) { self.viewport = viewport }

        /// Applies a pending center request, then publishes the camera.
        func sync(_ scroll: NSScrollView) {
            var z = scroll.magnification
            if let target = viewport.centerRequest, scroll.contentView.frame.width > 0 {
                viewport.size = scroll.contentView.frame.size
                viewport.updateInsets(surface: scroll.convert(scroll.bounds, to: nil), horizontalOnly: true)
                if let fit = viewport.fitRequest {
                    scroll.magnification = viewport.fittingZoom(fit)
                    viewport.fitRequest = nil
                }
                z = scroll.magnification
                viewport.zoom = z
                let zoomed = viewport.offset(centering: target)
                scroll.contentView.scroll(to: CGPoint(x: zoomed.x / z, y: zoomed.y / z))
                scroll.reflectScrolledClipView(scroll.contentView)
                viewport.centerRequest = nil
            }
            let origin = scroll.contentView.bounds.origin
            let offset = CGPoint(x: origin.x * z, y: origin.y * z)
            if viewport.zoom != z { viewport.zoom = z }
            if viewport.offset != offset { viewport.offset = offset }
            if viewport.size != scroll.contentView.frame.size { viewport.size = scroll.contentView.frame.size }
        }

        func observe(_ scroll: NSScrollView) {
            let center = NotificationCenter.default
            let update: (Notification) -> Void = { [weak self, weak scroll] _ in
                MainActor.assumeIsolated {
                    guard let self, let scroll else { return }
                    self.sync(scroll)
                }
            }
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main, using: update))
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: scroll, queue: .main, using: update))
            observers.append(center.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: scroll, queue: .main, using: update))
            scroll.postsFrameChangedNotifications = true
        }
    }
}

/// Draws the board's PencilKit ink at the current zoom.
final class InkDocumentView: NSView {
    var sourceData: Data?
    var drawing: PKDrawing? { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let drawing, !drawing.strokes.isEmpty else { return }
        let visible = dirtyRect.intersection(drawing.bounds)
        guard !visible.isEmpty else { return }
        let scale = (window?.backingScaleFactor ?? 2) * (enclosingScrollView?.magnification ?? 1)
        let image = drawing.image(from: visible, scale: scale)
        image.draw(in: visible, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
#endif
