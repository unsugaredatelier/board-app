import SwiftUI
import SwiftData
import BoardCore
import BoardData
import UniformTypeIdentifiers
import PencilKit
import PhotosUI

/// A board: infinite canvas with ink, cards and arrows, plus the "미배치" tray.
struct BoardCanvasScreen: View {
    @Bindable var board: Board
    let actions: BoardActions

    @Environment(\.modelContext) private var context
    @Environment(\.metrics) private var metrics
    @Environment(\.openURL) private var openURL
    @Environment(\.displayScale) private var displayScale

    @State private var viewport = CanvasViewport()
    @State private var selection: UUID?
    /// Tells a second, separate tap on a selected card from the second half of a double tap.
    @State private var selectedAt = Date.distantPast
    @State private var expandedAt = Date.distantPast
    @State private var editing: UUID?
    @State private var connectingFrom: UUID?
    @State private var documentItem: CanvasItem?
    /// A document just added: put away again if nothing gets written in it.
    @State private var freshDocument: UUID?
    @State private var linkItem: CanvasItem?
    @State private var linkTitle = ""
    @State private var linkURL = ""
    /// What the file importer is picking. Kept apart from `importing`: SwiftUI turns the
    /// presentation off before it hands over the files.
    @State private var importKind: CanvasItemKind = .file
    @State private var importing = false
    @State private var pickingPhotos = false
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var exportFile: ExportFile?
    @State private var notice: String?
    @State private var headerHeight: CGFloat = 0
    @State private var trayOpen = false
    @State private var problem: String?
    /// iPhone shows the panel as a sheet, so it starts closed there; other devices remember the last state.
    @State private var panelOpen = DeviceClass.current == .phone
        ? DemoData.opensPanel
        : (UserDefaults.standard.object(forKey: "panel.open") as? Bool ?? true)
    @State private var localGraphOpen = false
    @State private var capturing: BoardRole?
    @State private var openedOnFocus = false
    /// The canvas title is being renamed in place.
    @State private var renamingTitle = false
    @FocusState private var titleFocused: Bool
    /// iPad: whether the pen palette is showing (on by default, like Notes). Writing with the Pencil works either way.
    @AppStorage("pen.palette.shown") private var padPenPalette = true
    /// iPhone: finger-writing mode with the palette. Off on every open, so fingers scroll by default.
    @State private var phonePen = false
    private var penPalette: Bool {
        get { DeviceClass.current == .phone ? phonePen : padPenPalette }
        nonmutating set {
            if DeviceClass.current == .phone { phonePen = newValue } else { padPenPalette = newValue }
        }
    }
    private var canWrite: Bool { DeviceClass.current != .mac }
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
            Rectangle().fill(Palette.paper).ignoresSafeArea()
            DotGrid(viewport: viewport).ignoresSafeArea()
            DrawingSurface(board: board, viewport: viewport, isActive: penPalette && editing == nil && documentItem == nil, grip: grip) {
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
        .overlay(alignment: .top) { imageBar }
        .inspector(isPresented: $panelOpen) {
            BoardPanel(board: board, actions: actions, selection: $selection, openDocument: { documentItem = $0 })
                .presentationDetents([.medium, .large])
                .inspectorColumnWidth(min: 280, ideal: max(metrics.panelWidth, 300), max: 460)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    if DeviceClass.current != .phone { viewport.panelFrame = frame }
                }
                .onDisappear { viewport.panelFrame = .zero }
        }
        .overlay(alignment: .bottom) { bottomBar }
        .overlay(alignment: .bottom) { zoomControl }
        .navigationTitle(board.displayTitle)
        #if os(macOS)
        .navigationSubtitle(board.locationPath ?? "")
        #endif
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
        .toolbar { toolbar }
        #if os(iOS)
        // iPhone: the pen palette takes the bottom edge; our bottom bar steps aside while writing.
        .toolbar(DeviceClass.current == .phone && penPalette ? .hidden : .automatic, for: .bottomBar)
        // While a sticky is being typed in, the keyboard covers most of an iPhone: give it a plain way
        // out instead of hunting for empty canvas. A document has its own bar with format buttons.
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if editing != nil, writtenDocument == nil {
                    Spacer()
                    Button("완료") { editing = nil }
                        .fontWeight(.semibold)
                }
            }
        }
        #endif
        .focusedSceneValue(\.canvasCommands, canvasCommands)
        .onAppear {
            viewport.chrome = chrome
            if let title = DemoData.selectedTitle {
                selection = board.descendants.first { $0.title == title }?.id
                    ?? board.items?.first { $0.kind == .document && $0.markdown.firstLine?.hasPrefix(title) == true }?.id
            }
            if DemoData.writesDocument { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { add(.document) } }
            if DemoData.opensDocument { documentItem = board.items?.first { $0.kind == .document } }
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
        .onChange(of: selection) { selectedAt = .now }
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
        .onChange(of: editing) { oldValue, newValue in
            if oldValue != nil { finishWriting(oldValue) }
            if newValue == nil { viewport.writing = nil }
        }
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
            isPresented: $importing,
            allowedContentTypes: importKind == .image ? [.image] : [.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls): importFiles(urls)
            case .failure(let error): problem = "파일을 읽지 못했어요. \(error.localizedDescription)"
            }
        }
        .photosPicker(isPresented: $pickingPhotos, selection: $pickedPhotos, matching: .images, preferredItemEncoding: .current)
        .onChange(of: pickedPhotos) { _, picked in
            guard !picked.isEmpty else { return }
            pickedPhotos = []
            importPhotos(picked)
        }
        #if os(iOS)
        .fileExporter(
            isPresented: Binding(get: { exportFile != nil }, set: { if !$0 { exportFile = nil } }),
            document: exportFile, contentType: .data, defaultFilename: exportFile?.name
        ) { result in
            if case .failure(let error) = result { problem = "저장하지 못했어요. \(error.localizedDescription)" }
        }
        #endif
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("확인", role: .cancel) {}
        }
        .alert("문제가 생겼어요", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("확인", role: .cancel) {}
        } message: { Text(problem ?? "") }
        #if os(macOS)
        .onDeleteCommand { deleteSelection() }
        #else
        .onKeyPress(.delete) {
            guard editing == nil, !renamingTitle, selection != nil else { return .ignored }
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

    /// Board title block, centered over the visible canvas (between the sidebar and the panel):
    /// path, title (tap to rename), meta, and the connecting banner.
    private var header: some View {
        VStack(alignment: .center, spacing: metrics.spacing.xs) {
            Breadcrumb(board: board, select: actions.select, includeSelf: true)
                .fixedSize(horizontal: DeviceClass.current != .phone, vertical: true)
                .defaultScrollAnchor(.center, for: .alignment)
            titleView
            if let meta = headerMeta {
                Text(meta)
                    .typed(.meta)
                    .foregroundStyle(TaskQuery.isOverdue(board) ? Palette.accent : Palette.ink2)
                    .lineLimit(1)
            }
            if let from = connectingFrom, let card = allCards.first(where: { $0.id == from }) {
                connectBanner(from: card)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 12)
        .padding(.bottom, metrics.spacing.xs)
        // Paper behind the block with a soft bottom edge, so cards scrolled under it stay out of the way.
        .background(alignment: .top) {
            VStack(spacing: 0) {
                Palette.paper
                LinearGradient(colors: [Palette.paper, Palette.paper.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 24)
            }
            .padding(.top, -metrics.spacing.m)
            .padding(.bottom, -24)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
        .padding(.horizontal, metrics.margin)
        .padding(.top, metrics.spacing.m)
        .uncovered(sidebar: chrome.sidebar, panel: viewport.panelFrame)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            headerHeight = height
            if !viewport.userMoved { viewport.titleHeight = height }
        }
        .onChange(of: titleFocused) { _, focused in
            if !focused && renamingTitle { endRename() }
        }
    }

    @ViewBuilder
    private var titleView: some View {
        if renamingTitle {
            TextField("제목 없음", text: $board.title)
                .textFieldStyle(.plain)
                .typed(.display)
                .foregroundStyle(Palette.ink)
                .tint(Palette.accent)
                .focused($titleFocused)
                .onSubmit { endRename() }
                .onAppear { titleFocused = true }
                .padding(.bottom, metrics.spacing.xxs)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.ink).frame(height: 1) }
                .frame(minWidth: 200, maxWidth: 520, alignment: .center)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Button { renamingTitle = true } label: {
                Text(board.displayTitle)
                    .typed(.display)
                    .foregroundStyle(board.title.isEmpty ? Palette.ink3 : Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .buttonStyle(.plain)
            .help("이름 변경")
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("이름 변경")
        }
    }

    private func endRename() {
        renamingTitle = false
        let trimmed = board.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != board.title { board.title = trimmed }
        save()
    }

    /// "마감 12월 13일 (토) · 태스크 3 · 하위 보드 2"
    private var headerMeta: String? {
        var parts: [String] = []
        if let detail = ScheduleFormat.detail(for: board) {
            parts.append(board.role == .task ? "마감 " + detail : detail)
        }
        let tasks = Panel.tasks(of: board).openCount
        let subs = board.subBoards.count
        if tasks > 0 { parts.append("태스크 \(tasks)") }
        if subs > 0 { parts.append("하위 보드 \(subs)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// iPhone button for the panel: "태스크 2 · 일정 1".
    private var scheduleButtonTitle: String {
        let tasks = Panel.tasks(of: board).openCount
        let events = Panel.agenda(of: board).upcomingCount
        let parts = [tasks > 0 ? "태스크 \(tasks)" : nil, events > 0 ? "일정 \(events)" : nil].compactMap { $0 }
        return parts.isEmpty ? "태스크·일정" : parts.joined(separator: " · ")
    }

    private func connectBanner(from card: CanvasCard) -> some View {
        VStack(alignment: .center, spacing: metrics.spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.m) {
                Text("‘\(card.trayTitle)’에서 이을 카드를 누르세요")
                    .typed(.meta)
                    .foregroundStyle(Palette.accent)
                    .lineLimit(1)
                Button("취소") { connectingFrom = nil }
                    .buttonStyle(.text(Palette.ink2))
            }
            Rectangle().fill(Palette.accent).frame(height: 1)
        }
        .fixedSize(horizontal: DeviceClass.current != .phone, vertical: true)
        .padding(.top, metrics.spacing.s)
    }

    /// Under the title while a picture is selected: turn it, or get the file back.
    @ViewBuilder
    private var imageBar: some View {
        if let item = selectedImage, connectingFrom == nil {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            HStack(spacing: 0) {
                imageBarButton("왼쪽으로 90° 회전", "rotate.left") { rotate(item, to: item.rotation - 90) }
                imageBarButton("오른쪽으로 90° 회전", "rotate.right") { rotate(item, to: item.rotation + 90) }
                Hairline(vertical: true).frame(height: 16)
                #if os(iOS)
                Menu { downloadItems(item) } label: { imageBarIcon("arrow.down.to.line") }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .accessibilityLabel("내려받기")
                #else
                imageBarButton("내려받기", "arrow.down.to.line") { download(item) }
                #endif
            }
            .background(Palette.raised, in: shape)
            .overlay { shape.strokeBorder(Palette.hairlineStrong, lineWidth: 1 / displayScale) }
            .fixedSize()
            .padding(.top, headerHeight)
            .uncovered(sidebar: chrome.sidebar, panel: viewport.panelFrame)
            .transition(.opacity)
        }
    }

    private func imageBarButton(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { imageBarIcon(symbol) }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
    }

    private func imageBarIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: DeviceClass.current == .mac ? 12 : 15, weight: .medium))
            .foregroundStyle(Palette.ink)
            .frame(width: DeviceClass.current == .mac ? 36 : 48, height: max(32, metrics.minHitTarget))
            .contentShape(Rectangle())
    }

    private var selectedImage: CanvasItem? {
        guard let selection else { return nil }
        return board.items?.first { $0.id == selection && $0.kind == .image && $0.isPlaced }
    }

    private var trayBottom: CGFloat {
        let width = viewport.size.width - viewport.insets.leading - viewport.insets.trailing
        return DeviceClass.current == .mac && !trayOpen && width < 320 ? 60 : metrics.spacing.m
    }

    /// The "미배치" tray: a text button over a short rule; open, a strip of mini-rows.
    @ViewBuilder
    private var bottomBar: some View {
        let tray = trayCards
        if !tray.isEmpty {
            VStack(spacing: metrics.spacing.s) {
                if trayOpen { trayStrip(tray) }
                // iPhone: the toggle lives in the bottom toolbar.
                if DeviceClass.current != .phone {
                    Button {
                        withAnimation(Motion.standard) { trayOpen.toggle() }
                    } label: {
                        VStack(spacing: metrics.spacing.s) {
                            Hairline().frame(width: DeviceClass.current == .mac ? 76 : 160)
                            Text("미배치 \(tray.count)")
                                .typed(.meta)
                                .foregroundStyle(Palette.ink2)
                        }
                        .frame(minHeight: metrics.minHitTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(trayOpen ? "미배치 카드 닫기" : "미배치 카드 보기")
                }
            }
            .frame(maxWidth: 720, alignment: DeviceClass.current == .mac && !trayOpen ? .leading : .center)
            .padding(.bottom, trayBottom)
            .padding(.horizontal, metrics.margin)
            .uncovered(sidebar: chrome.sidebar, panel: viewport.panelFrame)
        }
    }

    /// Zoom readout and view commands, bottom-right of the visible canvas. Steps aside while the tray is open.
    private var zoomControl: some View {
        ZoomControl(viewport: viewport, content: contentBounds, fitAll: fitAllContent, recenter: recenterOnContent)
            .padding(.trailing, metrics.margin)
            .padding(.bottom, DeviceClass.current == .mac ? metrics.spacing.l : metrics.spacing.m + (DeviceClass.current == .phone ? 0 : (metrics.minHitTarget - 36) / 2))
            .uncovered(sidebar: chrome.sidebar, panel: viewport.panelFrame, alignment: .trailing)
            .opacity(trayOpen && !trayCards.isEmpty ? 0 : 1)
            .allowsHitTesting(!(trayOpen && !trayCards.isEmpty))
            .animation(Motion.quick, value: trayOpen)
    }

    private func trayStrip(_ tray: [CanvasCard]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(Array(tray.enumerated()), id: \.element.id) { index, card in
                    if index > 0 { Hairline(vertical: true).padding(.vertical, metrics.spacing.s) }
                    Button { place(card) } label: {
                        VStack(alignment: .leading, spacing: metrics.spacing.xxs) {
                            Text(card.kindName)
                                .typed(.label)
                                .foregroundStyle(Palette.ink3)
                            Text(card.trayTitle)
                                .typed(.meta)
                                .foregroundStyle(Palette.ink)
                        }
                        .lineLimit(1)
                        .padding(.horizontal, metrics.spacing.m)
                        .frame(width: 160, alignment: .leading)
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("캔버스 가운데에 놓기")
                }
            }
            .padding(.vertical, metrics.spacing.xs)
        }
        .background(Palette.surface, in: shape)
        .overlay { shape.strokeBorder(Palette.hairline, lineWidth: 1 / displayScale) }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        // The title lives on the canvas.
        ToolbarItem(placement: .principal) {
            Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
        }
        #endif

        ToolbarItemGroup(placement: .primaryAction) {
            if DeviceClass.current == .phone { CaptureButton(actions: actions) }
            if canWrite {
                Button {
                    withAnimation(Motion.standard) { penPalette.toggle() }
                } label: {
                    Label(penPalette ? "펜 도구 숨기기" : "펜 도구",
                          systemImage: penPalette ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                }
                .help("펜·마커·연필·지우개·올가미·자와 색상 (⇧⌘P)")
                .accessibilityAddTraits(penPalette ? .isSelected : [])
            }
            if DeviceClass.current != .phone {
                Menu {
                    addMenuItems
                } label: {
                    Label("추가", systemImage: "plus")
                }
                .help("캔버스에 추가")

                Button { withAnimation(Motion.standard) { panelOpen.toggle() } } label: {
                    Label(panelOpen ? "패널 닫기" : "패널 열기", systemImage: "sidebar.right")
                }
                    .help(panelOpen ? "태스크·일정 패널 닫기 (⌥⌘I)" : "태스크·일정 패널 열기 (⌥⌘I)")
            }

            Menu {
                moreMenuItems
            } label: {
                Label("더 보기", systemImage: "ellipsis")
            }
        }

        #if os(iOS)
        // iPhone: actions in the thumb zone.
        if DeviceClass.current == .phone {
            ToolbarItemGroup(placement: .bottomBar) {
                Button {
                    withAnimation(Motion.standard) { panelOpen.toggle() }
                } label: {
                    Text(scheduleButtonTitle).fixedSize()
                }
                .buttonStyle(.text(Palette.ink))
                .accessibilityHint("태스크·일정 패널")
                Spacer()
                if !trayCards.isEmpty {
                    Button {
                        withAnimation(Motion.standard) { trayOpen.toggle() }
                    } label: {
                        Text("미배치 \(trayCards.count)").fixedSize()
                    }
                    .buttonStyle(.text(Palette.ink2))
                    .accessibilityHint(trayOpen ? "미배치 카드 닫기" : "미배치 카드 보기")
                    Spacer()
                }
                Menu {
                    addMenuItems
                } label: {
                    Label("추가", systemImage: "plus")
                }
                .help("캔버스에 추가")
            }
        }
        #endif
    }

    /// The ellipsis menu: view commands, then the board's own menu.
    @ViewBuilder
    private var moreMenuItems: some View {
        Button("전체 보기", systemImage: "arrow.up.left.and.arrow.down.right") { fitAllContent() }
            .help("내용이 있는 곳으로 이동 (⌘0)")
        Button("로컬 그래프", systemImage: "point.3.connected.trianglepath.dotted") { localGraphOpen = true }
            .help("이 보드와 가까운 보드 (⇧⌘G)")
        if DeviceClass.current == .phone {
            Button("태스크·일정 패널", systemImage: "sidebar.right") { withAnimation(Motion.standard) { panelOpen.toggle() } }
        }
        Divider()
        BoardMenuItems(board: board, actions: actions)
    }

    @ViewBuilder
    private var addMenuItems: some View {
        Button("포스트잇", systemImage: "note.text") { add(.sticky) }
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
        Button("사진 보관함…", systemImage: "photo.on.rectangle") { pickingPhotos = true }
        Button("이미지 파일…", systemImage: "photo") { importKind = .image; importing = true }
        Button("파일…", systemImage: "doc") { importKind = .file; importing = true }
    }

    private var canvasCommands: CanvasCommands {
        CanvasCommands(
            zoomIn: { viewport.zoomRequest = ZoomStops.next(viewport.zoomRequest ?? viewport.zoom, increasing: true) },
            zoomOut: { viewport.zoomRequest = ZoomStops.next(viewport.zoomRequest ?? viewport.zoom, increasing: false) },
            fit: { fitAllContent() },
            togglePanel: { withAnimation(Motion.standard) { panelOpen.toggle() } },
            localGraph: { localGraphOpen = true },
            togglePen: canWrite ? { withAnimation(Motion.standard) { penPalette.toggle() } } : nil,
            add: { add($0) },
            addChild: { addChild($0) }
        )
    }

    // MARK: Card interaction

    private var interaction: CardInteraction {
        CardInteraction(
            tap: { card, point in
                // A tap in the text being written belongs to the text.
                guard !viewport.ignoresTaps, editing != card.id else { return }
                if let from = connectingFrom {
                    if from != card.id { connect(from, card.id) }
                    connectingFrom = nil
                    return
                }
                editing = nil
                if let item = card.document {
                    // "모두 펼치기" only opens the card up. The card hears that tap too, before or after the button.
                    if Date.now.timeIntervalSince(expandedAt) < 0.4 || DocumentContent.isShowAll(point, of: item) { return }
                    if tickCheckbox(in: item, at: point) { return }
                    // The second tap starts writing, on the Mac too.
                    if selection == card.id {
                        if Date.now.timeIntervalSince(selectedAt) > 0.4 { write(in: item, at: point) }
                        return
                    }
                }
                if selection == card.id, DeviceClass.current != .mac {
                    tapSelected(card)
                    return
                }
                selection = card.id
                bringToFront(card)
            },
            toggle: { task in
                if !viewport.ignoresTaps { actions.toggleTask(task) }
            },
            doubleTap: { card, point in
                guard !viewport.ignoresTaps, editing != card.id else { return }
                if let item = card.document {
                    // Quick taps on a checkbox only tick it.
                    if point.map({ checkbox(in: item, at: $0) != nil }) != true { write(in: item, at: point) }
                } else {
                    open(card)
                }
            },
            expand: { item in
                expandedAt = .now
                item.height = DocumentContent.height(of: item.markdown, width: item.width)
                item.updatedAt = .now
                if let card = placedCards.first(where: { $0.id == item.id }) { bringToFront(card) }
                save(touch: false)
            },
            caretMoved: { item, caret in
                guard editing == item.id else { return }
                let card = CGRect(x: item.x, y: item.y, width: item.width, height: item.height)
                // Decided once, when writing starts, in case the letters would be too small to write.
                let zoom = viewport.writing?.zoom ?? viewport.writingZoom(for: card)
                viewport.writing = WritingSpot(caret: caret, card: card, zoom: zoom)
            },
            endWriting: { item in
                if editing == item.id { editing = nil }
            },
            moved: { card, frame in
                card.frame = card.document.map { fitted(frame, for: $0) } ?? frame
                bringToFront(card)
                save(touch: false)
            },
            rotated: { card, degrees in
                if let item = card.image { rotate(item, to: degrees) }
                bringToFront(card)
            },
            menu: { AnyView(menu(for: $0)) },
            isNavigating: { viewport.isNavigating }
        )
    }

    /// Touch: tapping the selected card again edits text, and lets go of anything else, so a
    /// picture filling the screen can be put down without finding empty canvas.
    private func tapSelected(_ card: CanvasCard) {
        guard editing != card.id, Date.now.timeIntervalSince(selectedAt) > 0.4 else { return }
        if case .item(let item) = card, item.kind == .sticky {
            editing = item.id
        } else {
            selection = nil
        }
    }

    // MARK: Documents

    /// The document being written on the board.
    private var writtenDocument: CanvasItem? {
        guard let editing else { return nil }
        return board.items?.first { $0.id == editing && $0.kind == .document }
    }

    private func write(in item: CanvasItem, at point: CGPoint? = nil) {
        selection = item.id
        DocumentCards.shared.startWriting(item.id, at: point.map(inText))
        bringToFront(.item(item))
        viewport.writing = nil
        editing = item.id
    }

    /// From the card's corner to the corner of its text.
    private func inText(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - DocumentContent.padding, y: point.y - DocumentContent.padding)
    }

    private func checkbox(in item: CanvasItem, at point: CGPoint) -> Int? {
        DocumentCards.shared.checkbox(of: item.id, at: inText(point))
    }

    private func tickCheckbox(in item: CanvasItem, at point: CGPoint) -> Bool {
        guard let line = checkbox(in: item, at: point) else { return false }
        let text = LiveMarkdown.normalized(item.markdown)
        guard let edit = LiveMarkdown.toggleCheck(text, at: line, selection: NSRange(location: 0, length: 0)) else { return false }
        item.markdown = edit.applied(to: text)
        item.updatedAt = .now
        save()
        return true
    }

    /// Saves what was written. A new document nobody wrote in goes away, as in Notes.
    private func finishWriting(_ id: UUID?) {
        let wasFresh = freshDocument == id
        if wasFresh { freshDocument = nil }
        if wasFresh, let item = board.items?.first(where: { $0.id == id }), item.kind == .document,
           item.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store.delete(item)
            if selection == id { selection = nil }
        }
        save()
    }

    /// A document resized by hand keeps showing all of its text, unless it was clearly made shorter.
    private func fitted(_ frame: CGRect, for item: CanvasItem) -> CGRect {
        guard frame.width != item.width || frame.height != item.height, frame.height > item.height - 24 else { return frame }
        var result = frame
        let needed = DocumentContent.height(of: item.markdown, width: frame.width)
        let showedAll = item.height >= DocumentContent.height(of: item.markdown, width: item.width) - 2
        if showedAll { result.size.height = max(frame.height, needed) }
        return result
    }

    /// What a finger at `point` (canvas screen coordinates) would grab.
    private func grip(at point: CGPoint) -> CanvasGrip {
        guard capturing == nil else { return .none }
        func isHit(_ card: CanvasCard, handles: Bool) -> Bool {
            let origin = viewport.screen(card.frame.origin)
            let frame = CGRect(x: origin.x, y: origin.y,
                               width: card.frame.width * viewport.zoom, height: card.frame.height * viewport.zoom)
            return CardGrip.contains(point, frame: frame, rotation: card.rotation, handles: handles,
                                     turns: card.isImage, hitTarget: metrics.minHitTarget)
        }
        let cards = placedCards
        if let held = cards.first(where: { $0.id == (editing ?? selection) }), isHit(held, handles: editing == nil) {
            // In a document being written, a drag scrolls, as in Notes.
            return editing != nil && held.document != nil ? .card : .selected
        }
        return cards.contains { isHit($0, handles: false) } ? .card : .none
    }

    private func open(_ card: CanvasCard) {
        selection = card.id
        switch card {
        case .board(let child):
            actions.select(child.id)
        case .item(let item):
            switch item.kind {
            case .sticky: editing = item.id
            case .document, .text: write(in: item)
            case .link:
                if let url = item.urlString.flatMap({ URL(string: $0) }) { openURL(url) } else { editLink(item) }
            case .shortcut:
                openShortcut(item)
            case .file: if ImageFile.isImage(item) { showAsImage(item) }
            case .image, .arrow: break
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
            if item.kind == .sticky {
                Button("편집", systemImage: "pencil") { editing = item.id }
            }
            if item.kind == .document {
                Button("편집", systemImage: "pencil") { write(in: item) }
                Button("크게 열기", systemImage: "arrow.up.left.and.arrow.down.right") { documentItem = item }
            }
            if item.kind == .image {
                Button("왼쪽으로 90° 회전", systemImage: "rotate.left") { rotate(item, to: item.rotation - 90) }
                Button("오른쪽으로 90° 회전", systemImage: "rotate.right") { rotate(item, to: item.rotation + 90) }
                if item.rotation != 0 {
                    Button("똑바로 놓기", systemImage: "arrow.counterclockwise") { rotate(item, to: 0) }
                }
                if let size = naturalSize(of: item) {
                    Button("원래 비율로", systemImage: "aspectratio") { resetProportions(item, to: size) }
                }
                Divider()
            }
            if item.kind == .file, ImageFile.isImage(item) {
                Button("이미지로 보기", systemImage: "photo") { showAsImage(item) }
            }
            if item.kind == .image || item.kind == .file {
                downloadItems(item)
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
        // A document gets room to grow.
        let origin = freeOrigin(for: CGSize(width: size.width, height: kind == .document ? 320 : size.height))
        let item = store.addItem(kind, to: board, at: (x: Double(origin.x), y: Double(origin.y)))
        item.width = size.width
        item.height = size.height
        item.z = nextZ()
        if kind == .sticky { item.colorHex = StickyColor.yellow.rawValue }
        save()
        selection = item.id
        switch kind {
        case .sticky: editing = item.id
        case .document:
            write(in: item)
            freshDocument = item.id
        case .link: editLink(item)
        default: break
        }
    }

    private func addChild(_ role: BoardRole) {
        // A board needs an affiliation; tasks and events follow the board they are on.
        if role == .board { actions.ensureAffiliation(board) { insertChild(role) } } else { insertChild(role) }
    }

    private func insertChild(_ role: BoardRole) {
        let size = metrics.defaultCardSize
        let origin = freeOrigin(for: CGSize(width: size.width, height: role == .board ? size.height : 72))
        let child = store.createChild(title: "", in: board, role: role, at: (x: Double(origin.x), y: Double(origin.y)))
        child.canvasWidth = size.width
        child.canvasHeight = role == .board ? size.height : 72
        child.canvasZ = nextZ()
        if role == .event {
            let start = EventTiming.suggestedStart()
            child.startDate = start
            child.endDate = start.addingTimeInterval(3600)
        }
        save()
        selection = child.id
        actions.rename(child)
    }

    /// Puts a tray card in the middle of the screen.
    private func place(_ card: CanvasCard) {
        var frame = card.frame
        if frame.width < 10 || frame.height < 10 {
            frame.size = metrics.defaultCardSize
        }
        if let item = card.document {
            frame.size.height = max(frame.height, DocumentContent.height(of: item.markdown, width: frame.width))
        }
        frame.origin = freeOrigin(for: frame.size)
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
        let origin = freeOrigin(for: CGSize(width: size.width, height: size.height))
        let item = store.addItem(.shortcut, to: board, at: (x: Double(origin.x), y: Double(origin.y)))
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
        guard editing == nil, !renamingTitle, let id = selection, let card = allCards.first(where: { $0.id == id }) else { return }
        delete(card)
    }

    private func bringToFront(_ card: CanvasCard) {
        let top = placedCards.map(\.z).max() ?? 0
        if card.z < top || top == 0 { card.z = top + 1 }
    }

    private func nextZ() -> Double { (allCards.map(\.z).max() ?? 0) + 1 }

    /// Small offset so repeated adds don't stack exactly.
    private func jitter() -> Double { Double.random(in: -24...24) }

    /// Where a new card of this size goes: the middle of the screen if that spot is free,
    /// otherwise the nearest free spot around it, so a new card never lands on top of another.
    private func freeOrigin(for size: CGSize) -> CGPoint {
        let center = viewport.centerWorld
        let start = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        let gap: CGFloat = 24
        let taken = placedCards.map { $0.bounds.insetBy(dx: -gap / 2, dy: -gap / 2) }
        func isFree(_ origin: CGPoint) -> Bool {
            let rect = CGRect(origin: origin, size: size).insetBy(dx: -gap / 2, dy: -gap / 2)
            return !taken.contains { $0.intersects(rect) }
        }
        if isFree(start) { return start }
        // Rings of candidate spots, one card-step apart, nearest first.
        let stepX = size.width + gap, stepY = size.height + gap
        for ring in 1...8 {
            var candidates: [CGPoint] = []
            for dx in -ring...ring {
                for dy in -ring...ring where max(abs(dx), abs(dy)) == ring {
                    candidates.append(CGPoint(x: start.x + CGFloat(dx) * stepX, y: start.y + CGFloat(dy) * stepY))
                }
            }
            // Prefer the same column (below, then above): sideways spots run off a narrow iPhone screen.
            func cost(_ p: CGPoint) -> CGFloat { hypot((p.x - start.x) * 2, p.y - start.y) + (p.y < start.y ? 1 : 0) }
            candidates.sort { cost($0) < cost($1) }
            if let spot = candidates.first(where: isFree) { return spot }
        }
        return CGPoint(x: start.x + jitter(), y: start.y + jitter())
    }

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

    // MARK: Pictures and files

    /// Reads the files off the main thread, one after another, so large ones don't freeze the canvas.
    private func importFiles(_ urls: [URL]) {
        let asImage = importKind == .image
        Task {
            for url in urls {
                let result: Result<Data, Error> = await Task.detached(priority: .userInitiated) {
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > ImageFile.maxBytes {
                        return .failure(CocoaError(.fileReadTooLarge))
                    }
                    return Result { try Data(contentsOf: url, options: .mappedIfSafe) }
                }.value
                switch result {
                case .success(let data):
                    let type = UTType(filenameExtension: url.pathExtension)
                    placeImported(data, name: url.lastPathComponent, type: type, asImage: asImage)
                case .failure(let error as CocoaError) where error.code == .fileReadTooLarge:
                    problem = "50MB가 넘는 파일은 아직 올릴 수 없어요."
                case .failure(let error):
                    problem = "파일을 읽지 못했어요. \(error.localizedDescription)"
                }
            }
        }
    }

    private func importPhotos(_ photos: [PhotosPickerItem]) {
        Task {
            for photo in photos {
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self) else {
                        problem = "사진을 읽지 못했어요."
                        continue
                    }
                    let type = ImageFile.type(of: data) ?? photo.supportedContentTypes.first
                    placeImported(data, name: ImageFile.photoName(type: type), type: type, asImage: true)
                } catch {
                    problem = "사진을 읽지 못했어요. \(error.localizedDescription)"
                }
            }
        }
    }

    /// A picture shows on the canvas; anything that can't be drawn becomes a file card.
    private func placeImported(_ data: Data, name: String, type: UTType?, asImage: Bool) {
        guard data.count <= ImageFile.maxBytes else {
            problem = "50MB가 넘는 파일은 아직 올릴 수 없어요."
            return
        }
        let pixels = asImage ? ImageFile.pixelSize(of: data) : nil
        let kind: CanvasItemKind = pixels == nil ? .file : .image
        let size = pixels.map(ImageFile.cardSize) ?? kind.defaultSize
        let origin = freeOrigin(for: size)
        let item = store.addItem(kind, to: board, at: (x: Double(origin.x), y: Double(origin.y)))
        item.width = size.width
        item.height = size.height
        item.z = nextZ()
        item.assetData = data
        item.byteCount = data.count
        item.fileName = name
        item.contentType = type?.identifier
        selection = item.id
        save()
        reveal(CGRect(origin: origin, size: size))
    }

    /// Scrolls to a new card that landed under the title or past an edge, leaving room above it
    /// for the picture bar and the rotation handle.
    private func reveal(_ frame: CGRect) {
        var clear = viewport.uncoveredWorldRect
        let top = (viewport.insets.top == 0 ? headerHeight : 0) + 2 * metrics.minHitTarget + 16
        clear.origin.y += top / viewport.zoom
        clear.size.height -= top / viewport.zoom
        guard !clear.contains(frame) else { return }
        viewport.userMoved = true
        viewport.centerRequest = CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Turns a file card holding a picture into the picture itself, around the same middle.
    private func showAsImage(_ item: CanvasItem) {
        guard let pixels = item.assetData.flatMap(ImageFile.pixelSize) else {
            problem = "이 파일은 이미지로 볼 수 없어요."
            return
        }
        item.kind = .image
        setSize(ImageFile.cardSize(pixels), of: item)
        save()
    }

    private func rotate(_ item: CanvasItem, to degrees: Double) {
        item.rotation = degrees
        item.updatedAt = .now
        save(touch: false)
    }

    /// The picture's own proportions at its current width, or `nil` if it already has them.
    private func naturalSize(of item: CanvasItem) -> CGSize? {
        guard let image = ThumbnailCache.shared.image(for: item), image.size.width > 0, item.height > 0 else { return nil }
        let height = item.width * image.size.height / image.size.width
        return abs(height - item.height) > max(2, height * 0.02) ? CGSize(width: item.width, height: height) : nil
    }

    private func resetProportions(_ item: CanvasItem, to size: CGSize) {
        setSize(size, of: item)
        save(touch: false)
    }

    private func setSize(_ size: CGSize, of item: CanvasItem) {
        item.x += (item.width - size.width) / 2
        item.y += (item.height - size.height) / 2
        item.width = size.width
        item.height = size.height
        item.updatedAt = .now
    }

    /// Getting an uploaded picture or file back out, exactly as it was uploaded.
    @ViewBuilder
    private func downloadItems(_ item: CanvasItem) -> some View {
        #if os(iOS)
        if item.kind == .image {
            Button("사진 앱에 저장", systemImage: "square.and.arrow.down") { saveToPhotos(item) }
            Button("파일로 저장…", systemImage: "folder") { download(item) }
        } else {
            Button("내려받기…", systemImage: "arrow.down.to.line") { download(item) }
        }
        #else
        Button("내려받기…", systemImage: "arrow.down.to.line") { download(item) }
        #endif
    }

    private func download(_ item: CanvasItem) {
        guard let file = exportable(item) else { return }
        #if os(iOS)
        exportFile = file
        #else
        ImageFile.runSavePanel(for: file) { error in
            problem = "저장하지 못했어요. \(error.localizedDescription)"
        }
        #endif
    }

    #if os(iOS)
    private func saveToPhotos(_ item: CanvasItem) {
        guard let file = exportable(item) else { return }
        Task {
            do {
                try await ImageFile.saveToPhotos(file)
                notice = "사진 앱에 저장했어요."
            } catch ImageFile.PhotosError.denied {
                problem = "사진 앱에 저장하려면 설정 › 보드 › 사진에서 추가를 허용해 주세요."
            } catch {
                problem = "저장하지 못했어요. \(error.localizedDescription)"
            }
        }
    }
    #endif

    /// The stored file, unless iCloud hasn't brought it to this device yet.
    private func exportable(_ item: CanvasItem) -> ExportFile? {
        guard let data = item.assetData else {
            problem = "아직 이 기기로 받는 중이에요. 잠시 뒤에 다시 해 주세요."
            return nil
        }
        return ExportFile(name: ImageFile.exportName(of: item), data: data)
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
                let start = EventTiming.suggestedStart()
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

    /// World bounds of every placed card, or `nil` on an empty board.
    private var contentBounds: CGRect? {
        let frames = placedCards.map(\.bounds)
        guard let first = frames.first else { return nil }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    /// "전체 보기" (⌘0): everything on the board at once, however small that makes it (down to 20%).
    private func fitAllContent() {
        viewport.userMoved = true
        guard let bounds = contentBounds else {
            viewport.fitFloor = nil
            viewport.zoomRequest = 1
            viewport.centerRequest = .zero
            return
        }
        viewport.fitFloor = CanvasViewport.minZoom
        viewport.fitRequest = bounds.size
        viewport.centerRequest = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    /// "가운데로": back to the middle of the content at the current zoom.
    private func recenterOnContent() {
        viewport.userMoved = true
        let bounds = contentBounds
        viewport.centerRequest = bounds.map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero
    }

    /// The opening view: everything if it is readable, else the latest work.
    private func centerOnContent() {
        viewport.fitFloor = nil
        let frames = placedCards.map(\.bounds)
        guard let first = frames.first else {
            viewport.centerRequest = .zero
            return
        }
        let bounds = frames.dropFirst().reduce(first) { $0.union($1) }
        if DeviceClass.current == .phone, viewport.size.width > 0, !viewport.fitsReadably(bounds.size) {
            // iPhone: read the board from its top-left corner, starting just below the canvas title.
            let zoom = CanvasViewport.readableZoom
            let visible = CGSize(
                width: (viewport.size.width - viewport.insets.leading - viewport.insets.trailing) / zoom,
                height: (viewport.size.height - viewport.insets.top - viewport.insets.bottom) / zoom)
            let margin: CGFloat = 24
            let x = min(bounds.midX, bounds.minX - margin + visible.width / 2)
            let y = min(bounds.midY, bounds.minY - margin + visible.height / 2)
            viewport.fitRequest = CGSize(width: max(0, visible.width - 96), height: max(0, visible.height - 96))
            viewport.centerRequest = CGPoint(x: x, y: y)
            return
        }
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
        if touch { board.updatedAt = .now }
        SaveStatus.shared.flush(store)
    }
}
