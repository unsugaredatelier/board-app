import SwiftUI
import SwiftData
import BoardCore
import BoardData
import UniformTypeIdentifiers
import PencilKit

/// A board: infinite canvas with ink, cards and arrows, plus the "미배치" tray.
struct BoardCanvasScreen: View {
    @Bindable var board: Board
    let actions: BoardActions

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @Environment(\.openURL) private var openURL

    @State private var viewport = CanvasViewport()
    @State private var selection: UUID?
    @State private var editing: UUID?
    @State private var connectingFrom: UUID?
    @State private var documentItem: CanvasItem?
    @State private var linkItem: CanvasItem?
    @State private var linkTitle = ""
    @State private var linkURL = ""
    @State private var importKind: CanvasItemKind?
    @State private var trayOpen = false
    @State private var problem: String?
    /// iPhone shows the panel as a sheet, so it starts closed there; other devices remember the last state.
    @State private var panelOpen = DeviceClass.current != .phone
        && (UserDefaults.standard.object(forKey: "panel.open") as? Bool ?? true)
    @State private var localGraphOpen = false
    @State private var capturing: BoardRole?
    @State private var openedOnFocus = false
    /// iPad: whether the Pencil tool palette is showing. Writing with the Pencil works either way.
    @AppStorage("pen.palette") private var penPalette = false
    @Environment(CanvasFocus.self) private var focus
    @Environment(ChromeLayout.self) private var chrome

    private var store: BoardStore { BoardStore(context: context) }

    private var allCards: [CanvasCard] {
        (board.children ?? []).map(CanvasCard.board)
            + (board.items ?? []).filter { $0.kind != .arrow }.map(CanvasCard.item)
    }
    private var placedCards: [CanvasCard] { allCards.filter(\.isPlaced) }
    private var trayCards: [CanvasCard] { allCards.filter { !$0.isPlaced } }
    private var arrows: [CanvasItem] { (board.items ?? []).filter { $0.kind == .arrow } }

    var body: some View {
        withDialogs(canvasWithChrome)
    }

    private var canvasWithChrome: some View {
        ZStack {
            Rectangle().fill(.background).ignoresSafeArea()
            DotGrid(viewport: viewport).ignoresSafeArea()
            DrawingSurface(board: board, viewport: viewport, isActive: penPalette && editing == nil && documentItem == nil) {
                selection = nil
                editing = nil
                connectingFrom = nil
            }
            .ignoresSafeArea()
            CardLayer(
                cards: placedCards,
                arrows: arrows,
                viewport: viewport,
                selection: $selection,
                editing: $editing,
                connectingFrom: $connectingFrom,
                interaction: interaction
            )
            .ignoresSafeArea()
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { viewport.chromeInsets = $0 }
        .overlay(alignment: .top) { header }
        .inspector(isPresented: $panelOpen) {
            BoardPanel(board: board, actions: actions, selection: $selection)
                .inspectorColumnWidth(min: 280, ideal: max(metrics.panelWidth, 300), max: 460)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    if DeviceClass.current != .phone { viewport.panelFrame = frame }
                }
                .onDisappear { viewport.panelFrame = .zero }
        }
        .overlay(alignment: .bottom) { bottomBar }
        .navigationTitle(board.displayTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
        .toolbar { toolbar }
        .focusedSceneValue(\.canvasCommands, canvasCommands)
        .onAppear {
            viewport.chrome = chrome
            // Wait one layout pass so the sidebar and panel frames are known before fitting.
            viewport.userMoved = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                openedOnFocus = applyFocus()
                if !openedOnFocus { centerOnContent() }
            }
        }
        .onChange(of: panelOpen) { _, open in
            if DeviceClass.current != .phone { UserDefaults.standard.set(open, forKey: "panel.open") }
        }
        .onChange(of: focus.target) { _ = applyFocus() }
        // The floating sidebar and panel report their frames after the first layout: re-fit until the user moves.
        .onChange(of: chrome.sidebar) { refitIfUntouched() }
        .onChange(of: viewport.panelFrame) { refitIfUntouched() }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
        .overlay {
            if let role = capturing {
                CaptureOverlay(role: role) { rect in capture(rect, as: role) } cancel: { capturing = nil }
            }
        }
        .onChange(of: editing) { oldValue, _ in if oldValue != nil { save() } }
        .sheet(isPresented: $localGraphOpen) {
            NavigationStack { GraphView(actions: actions, focus: board.id) }
                #if os(macOS)
                .frame(minWidth: 640, minHeight: 520)
                #endif
                .presentationDetents([.large])
        }
        .sheet(item: $documentItem, onDismiss: { save() }) { item in
            DocumentEditor(item: item)
        }
        .alert("링크", isPresented: Binding(get: { linkItem != nil }, set: { if !$0 { linkItem = nil } })) {
            TextField("https://", text: $linkURL)
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
            TextField("제목 (선택)", text: $linkTitle)
            Button("취소", role: .cancel) { discardIfEmpty(linkItem) }
            Button("저장") { commitLink() }
        }
        .fileImporter(
            isPresented: Binding(get: { importKind != nil }, set: { if !$0 { importKind = nil } }),
            allowedContentTypes: importKind == .image ? [.image] : [.item]
        ) { result in
            let kind = importKind ?? .file
            importKind = nil
            if case .success(let url) = result { importFile(url, as: kind) }
        }
        .alert("문제가 생겼어요", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("확인", role: .cancel) {}
        } message: { Text(problem ?? "") }
        #if os(macOS)
        .onDeleteCommand { deleteSelection() }
        #else
        .onKeyPress(.delete) {
            guard editing == nil, selection != nil else { return .ignored }
            deleteSelection()
            return .handled
        }
        #endif
        .onKeyPress(.escape) {
            guard selection != nil || editing != nil || connectingFrom != nil else { return .ignored }
            selection = nil; editing = nil; connectingFrom = nil
            return .handled
        }
    }

    // MARK: Chrome

    @ViewBuilder
    private var header: some View {
        if DeviceClass.current != .phone || connectingFrom != nil {
            headerPill
        }
    }

    private var headerPill: some View {
        HStack(spacing: metrics.spacing.s) {
            if DeviceClass.current != .phone {
                Breadcrumb(board: board, select: actions.select)
                    .fixedSize()
            }
            if let from = connectingFrom, let card = allCards.first(where: { $0.id == from }) {
                Divider().frame(height: 16)
                Label("‘\(card.trayTitle)’에서 이을 카드를 누르세요", systemImage: "arrow.right")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                Button("취소") { connectingFrom = nil }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, metrics.spacing.m)
        .padding(.vertical, metrics.spacing.s)
        .background(.regularMaterial, in: Capsule())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, metrics.spacing.s)
        .padding(.horizontal, metrics.spacing.l)
    }

    @ViewBuilder
    private var bottomBar: some View {
        let tray = trayCards
        if !tray.isEmpty {
            VStack(spacing: metrics.spacing.s) {
                if trayOpen {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: metrics.spacing.s) {
                            ForEach(tray) { card in
                                Button { place(card) } label: {
                                    Label(card.trayTitle, systemImage: card.trayIcon)
                                        .lineLimit(1)
                                        .frame(maxWidth: 200)
                                }
                                .buttonStyle(.bordered)
                                .help("캔버스 가운데에 놓기")
                            }
                        }
                        .padding(.horizontal, metrics.spacing.m)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                Button {
                    withAnimation(.snappy) { trayOpen.toggle() }
                } label: {
                    Label("미배치 \(tray.count)", systemImage: trayOpen ? "chevron.down" : "tray.full")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, metrics.spacing.m)
                        .padding(.vertical, 6)
                        .frame(minHeight: metrics.minHitTarget)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .background(.regularMaterial, in: Capsule())
            }
            .padding(.vertical, metrics.spacing.s)
            .frame(maxWidth: 720)
            .background(trayOpen ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.bottom, metrics.spacing.m)
            .padding(.horizontal, metrics.spacing.l)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                addMenuItems
            } label: {
                Label("추가", systemImage: "plus")
            }
            .help("캔버스에 추가")

            if DeviceClass.current == .pad {
                Button {
                    withAnimation(.snappy) { penPalette.toggle() }
                } label: {
                    Label("펜 도구", systemImage: penPalette ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                }
                .help("펜 도구 막대 보기 (⇧⌘P). 펜슬로는 언제든 바로 쓸 수 있어요.")
            }

            if DeviceClass.current != .phone {
                Button("내용에 맞추기", systemImage: "scope") { centerOnContent() }
                    .help("내용이 있는 곳으로 이동 (⌘0)")
                Button("로컬 그래프", systemImage: "point.3.connected.trianglepath.dotted") { localGraphOpen = true }
                    .help("이 보드와 가까운 보드 (⇧⌘G)")
            }

            Button("패널", systemImage: "sidebar.trailing") { withAnimation { panelOpen.toggle() } }
                .help("태스크·일정 패널 (⌥⌘I)")

            Menu {
                if DeviceClass.current == .phone {
                    Button("내용에 맞추기", systemImage: "scope") { centerOnContent() }
                    Button("로컬 그래프", systemImage: "point.3.connected.trianglepath.dotted") { localGraphOpen = true }
                    Divider()
                }
                BoardMenuItems(board: board, actions: actions)
            } label: {
                Label("더 보기", systemImage: "ellipsis.circle")
            }
        }
    }

    @ViewBuilder
    private var addMenuItems: some View {
        Button("포스트잇", systemImage: "note.text") { add(.sticky) }
        Button("텍스트", systemImage: "textformat") { add(.text) }
        Button("문서", systemImage: "doc.richtext") { add(.document) }
        Button("링크", systemImage: "link") { add(.link) }
        if let copied = focus.shortcutSource, copied.board != board.id {
            Button("바로가기 붙여넣기: \(copied.title)", systemImage: "arrowshape.turn.up.right") { pasteShortcut(copied) }
        }
        Divider()
        Button("하위 보드", systemImage: "square.on.square") { addChild(.board) }
        Button("태스크", systemImage: "checkmark.circle") { addChild(.task) }
        Button("일정", systemImage: "calendar") { addChild(.event) }
        Divider()
        #if os(iOS)
        Button("손글씨로 태스크", systemImage: "pencil.and.scribble") { capturing = .task }
        Button("손글씨로 일정", systemImage: "calendar.badge.plus") { capturing = .event }
        Divider()
        #endif
        Button("이미지…", systemImage: "photo") { importKind = .image }
        Button("파일…", systemImage: "doc") { importKind = .file }
    }

    private var canvasCommands: CanvasCommands {
        CanvasCommands(
            zoomIn: { viewport.zoomRequest = min(CanvasViewport.maxZoom, viewport.zoom * 1.25) },
            zoomOut: { viewport.zoomRequest = max(CanvasViewport.minZoom, viewport.zoom / 1.25) },
            fit: { centerOnContent() },
            togglePanel: { withAnimation { panelOpen.toggle() } },
            localGraph: { localGraphOpen = true },
            togglePen: DeviceClass.current == .pad ? { withAnimation(.snappy) { penPalette.toggle() } } : nil,
            add: { add($0) },
            addChild: { addChild($0) }
        )
    }

    // MARK: Card interaction

    private var interaction: CardInteraction {
        CardInteraction(
            tap: { card in
                if let from = connectingFrom {
                    if from != card.id { connect(from, card.id) }
                    connectingFrom = nil
                    return
                }
                if editing != card.id { editing = nil }
                selection = card.id
                bringToFront(card)
            },
            toggle: actions.toggleTask,
            doubleTap: open,
            moved: { card, frame in
                card.frame = frame
                bringToFront(card)
                save(touch: false)
            },
            menu: { AnyView(menu(for: $0)) }
        )
    }

    private func open(_ card: CanvasCard) {
        selection = card.id
        switch card {
        case .board(let child):
            actions.select(child.id)
        case .item(let item):
            switch item.kind {
            case .sticky, .text: editing = item.id
            case .document: documentItem = item
            case .link:
                if let url = item.urlString.flatMap({ URL(string: $0) }) { openURL(url) } else { editLink(item) }
            case .shortcut:
                openShortcut(item)
            case .image, .file, .arrow: break
            }
        }
    }

    @ViewBuilder
    private func menu(for card: CanvasCard) -> some View {
        switch card {
        case .board(let child):
            Button("열기", systemImage: "arrow.up.forward.square") { actions.select(child.id) }
            Button("이름 변경", systemImage: "pencil") { actions.rename(child) }
        case .item(let item):
            if item.kind == .sticky {
                Menu("색", systemImage: "paintpalette") {
                    ForEach(StickyColor.allCases) { color in
                        Button(color.name) { item.colorHex = color.rawValue; save() }
                    }
                }
            }
            if item.kind == .sticky || item.kind == .text {
                Button("편집", systemImage: "pencil") { editing = item.id }
            }
            if item.kind == .document {
                Button("문서 열기", systemImage: "doc.richtext") { documentItem = item }
            }
            if item.kind == .link {
                Button("링크 편집", systemImage: "link") { editLink(item) }
            }
        }
        if !(card.isShortcut) {
            Button("바로가기로 복사", systemImage: "arrowshape.turn.up.right") {
                focus.shortcutSource = ShortcutSource(board: board.id, card: card)
            }
        }
        Divider()
        Button("화살표 잇기", systemImage: "arrow.right") { connectingFrom = card.id }
        if arrows.contains(where: { $0.fromID == card.id || $0.toID == card.id }) {
            Button("화살표 지우기", systemImage: "arrow.right.circle") {
                arrows.filter { $0.fromID == card.id || $0.toID == card.id }.forEach(store.delete)
                save()
            }
        }
        Button("맨 앞으로", systemImage: "square.3.layers.3d.top.filled") { bringToFront(card) }
        Button("미배치로 보내기", systemImage: "tray") {
            card.isPlaced = false
            if selection == card.id { selection = nil }
            save()
        }
        Divider()
        Button("삭제", systemImage: "trash", role: .destructive) { delete(card) }
    }

    // MARK: Changes

    private func add(_ kind: CanvasItemKind) {
        let size = kind.defaultSize
        let center = viewport.centerWorld
        let item = store.addItem(kind, to: board, at: (x: center.x - size.width / 2 + jitter(), y: center.y - size.height / 2 + jitter()))
        item.width = size.width
        item.height = size.height
        item.z = nextZ()
        if kind == .sticky { item.colorHex = StickyColor.yellow.rawValue }
        save()
        selection = item.id
        switch kind {
        case .sticky, .text: editing = item.id
        case .document: documentItem = item
        case .link: editLink(item)
        default: break
        }
    }

    private func addChild(_ role: BoardRole) {
        let size = metrics.defaultCardSize
        let center = viewport.centerWorld
        let child = store.createChild(title: "", in: board, role: role,
                                      at: (x: center.x - size.width / 2 + jitter(), y: center.y - size.height / 2 + jitter()))
        child.canvasWidth = size.width
        child.canvasHeight = role == .board ? size.height : 72
        child.canvasZ = nextZ()
        if role == .event {
            let start = Calendar.current.nextDate(after: .now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .now
            child.startDate = start
            child.endDate = start.addingTimeInterval(3600)
        }
        save()
        selection = child.id
        actions.rename(child)
    }

    /// Puts a tray card in the middle of the screen.
    private func place(_ card: CanvasCard) {
        let center = viewport.centerWorld
        var frame = card.frame
        if frame.width < 10 || frame.height < 10 {
            frame.size = metrics.defaultCardSize
        }
        frame.origin = CGPoint(x: center.x - frame.width / 2 + jitter(), y: center.y - frame.height / 2 + jitter())
        card.frame = frame
        card.isPlaced = true
        card.z = nextZ()
        selection = card.id
        save()
        if trayCards.isEmpty { trayOpen = false }
    }

    /// A shortcut card here pointing to a board or a card on another board.
    private func pasteShortcut(_ source: ShortcutSource) {
        let size = CGSize(width: 220, height: 72)
        let center = viewport.centerWorld
        let item = store.addItem(.shortcut, to: board, at: (x: center.x - size.width / 2 + jitter(), y: center.y - size.height / 2 + jitter()))
        item.width = size.width
        item.height = size.height
        item.z = nextZ()
        item.text = source.title
        item.targetBoardID = source.targetBoard
        item.targetItemID = source.targetItem
        save()
        selection = item.id
    }

    /// Opens what a shortcut points at: the board, or the board holding the card, scrolled to it.
    private func openShortcut(_ item: CanvasItem) {
        if let cardID = item.targetItemID {
            var descriptor = FetchDescriptor<CanvasItem>(predicate: #Predicate { $0.id == cardID })
            descriptor.fetchLimit = 1
            guard let target = try? context.fetch(descriptor).first, let home = target.board else {
                problem = "바로가기가 가리키던 카드가 삭제됐어요."
                return
            }
            focus.target = cardID
            actions.select(home.id)
        } else if let id = item.targetBoardID {
            if (try? store.board(id: id)) == nil {
                problem = "바로가기가 가리키던 보드가 삭제됐어요."
            } else {
                actions.select(id)
            }
        }
    }

    private func connect(_ from: UUID, _ to: UUID) {
        guard !arrows.contains(where: { $0.fromID == from && $0.toID == to }) else { return }
        let arrow = store.addItem(.arrow, to: board, at: (x: 0, y: 0))
        arrow.fromID = from
        arrow.toID = to
        save()
    }

    private func delete(_ card: CanvasCard) {
        switch card {
        case .board(let child):
            actions.delete(child)
        case .item(let item):
            store.delete(item) // its arrows go with it
            if selection == item.id { selection = nil }
            save()
        }
    }

    private func deleteSelection() {
        guard editing == nil, let id = selection, let card = allCards.first(where: { $0.id == id }) else { return }
        delete(card)
    }

    private func bringToFront(_ card: CanvasCard) {
        let top = placedCards.map(\.z).max() ?? 0
        if card.z < top || top == 0 { card.z = top + 1 }
    }

    private func nextZ() -> Double { (allCards.map(\.z).max() ?? 0) + 1 }

    /// Small offset so repeated adds don't stack exactly.
    private func jitter() -> Double { Double.random(in: -24...24) }

    private func editLink(_ item: CanvasItem) {
        linkURL = item.urlString ?? ""
        linkTitle = item.text
        linkItem = item
    }

    private func commitLink() {
        guard let item = linkItem else { return }
        var address = linkURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty, !address.contains("://") { address = "https://" + address }
        item.urlString = address.isEmpty ? nil : address
        item.text = linkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        item.updatedAt = .now
        linkItem = nil
        discardIfEmpty(item)
        save()
    }

    /// A link added and then cancelled without an address is removed.
    private func discardIfEmpty(_ item: CanvasItem?) {
        guard let item, item.kind == .link, item.urlString == nil, item.text.isEmpty else { return }
        store.delete(item)
        save()
    }

    /// Reads the file off the main thread so a large file doesn't freeze the canvas.
    private func importFile(_ url: URL, as kind: CanvasItemKind) {
        Task {
            let result: Result<Data, Error> = await Task.detached(priority: .userInitiated) {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 50_000_000 {
                    return .failure(CocoaError(.fileReadTooLarge))
                }
                return Result { try Data(contentsOf: url, options: .mappedIfSafe) }
            }.value
            switch result {
            case .success(let data): placeImported(data, from: url, as: kind)
            case .failure(let error as CocoaError) where error.code == .fileReadTooLarge:
                problem = "50MB가 넘는 파일은 아직 올릴 수 없어요."
            case .failure(let error):
                problem = "파일을 읽지 못했어요. \(error.localizedDescription)"
            }
        }
    }

    private func placeImported(_ data: Data, from url: URL, as kind: CanvasItemKind) {
        do {
            guard data.count <= 50_000_000 else {
                problem = "50MB가 넘는 파일은 아직 올릴 수 없어요."
                return
            }
            var size = kind.defaultSize
            if kind == .image, let image = PlatformImage(data: data), image.size.width > 0 {
                size.height = (size.width * image.size.height / image.size.width).rounded()
            }
            let center = viewport.centerWorld
            let item = store.addItem(kind, to: board, at: (x: center.x - size.width / 2, y: center.y - size.height / 2))
            item.width = size.width
            item.height = size.height
            item.z = nextZ()
            item.assetData = data
            item.byteCount = data.count
            item.fileName = url.lastPathComponent
            item.contentType = UTType(filenameExtension: url.pathExtension)?.identifier
            selection = item.id
            save()
        }
    }

    /// Scrolls to and selects a card asked for by search. Returns whether it did.
    private func applyFocus() -> Bool {
        guard let id = focus.target, let card = allCards.first(where: { $0.id == id }) else { return false }
        focus.target = nil
        if !card.isPlaced { place(card) }
        let frame = card.frame
        viewport.centerRequest = CGPoint(x: frame.midX, y: frame.midY)
        selection = id
        return true
    }

    /// Reads handwriting inside the dragged rectangle and makes a task or event titled with it.
    private func capture(_ screenRect: CGRect, as role: BoardRole) {
        capturing = nil
        let topLeft = viewport.world(screenRect.origin)
        let bottomRight = viewport.world(CGPoint(x: screenRect.maxX, y: screenRect.maxY))
        let world = CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
        let content = world.offsetBy(dx: CanvasViewport.half, dy: CanvasViewport.half)
        let drawing = board.drawingData.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
        Task {
            let text = await HandwritingRecognizer.recognize(drawing, in: content)
            let title = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            let child = store.createChild(title: title, in: board, role: role,
                                          at: (x: Double(world.maxX + 24), y: Double(world.minY)))
            child.canvasWidth = max(220, min(360, world.width))
            child.canvasHeight = 72
            child.canvasZ = nextZ()
            if role == .event {
                let start = Calendar.current.nextDate(after: .now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .now
                child.startDate = start
                child.endDate = start.addingTimeInterval(3600)
            }
            save()
            selection = child.id
            panelOpen = true
            if title.isEmpty { problem = "글자를 읽지 못했어요. 제목을 직접 입력해 주세요." }
        }
    }

    private func refitIfUntouched() {
        if !viewport.userMoved && !openedOnFocus { centerOnContent() }
    }

    private func centerOnContent() {
        let frames = placedCards.map(\.frame)
        guard let first = frames.first else {
            viewport.centerRequest = .zero
            return
        }
        let bounds = frames.dropFirst().reduce(first) { $0.union($1) }
        if viewport.size.width > 0, !viewport.fitsReadably(bounds.size), let recent = mostRecentCard() {
            // Everything at once would be too small to read: open on the latest work instead.
            let frame = recent.frame
            viewport.fitRequest = CGSize(width: max(frame.width, 600), height: max(frame.height, 400))
            viewport.centerRequest = CGPoint(x: frame.midX, y: frame.midY)
            return
        }
        viewport.fitRequest = bounds.size
        viewport.centerRequest = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    private func mostRecentCard() -> CanvasCard? {
        placedCards.max { $0.updatedAt < $1.updatedAt }
    }

    /// `touch: false` for layout-only changes (moving or resizing a card), which shouldn't
    /// count as editing the board or wake every list that sorts by it.
    private func save(touch: Bool = true) {
        do {
            if touch { board.updatedAt = .now }
            try store.save()
        } catch {
            problem = error.localizedDescription
        }
    }
}
