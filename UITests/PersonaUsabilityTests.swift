import XCTest

/// A usability walk-through as a real person would do it, on an empty store.
///
/// Persona: 지현, a freelance brand designer who is also moving house. She keeps work and life
/// in PARA: a client project with sub-boards and sticky notes, tasks with deadlines, a meeting,
/// a personal area, and last year's work sent to Archives. She checks tasks, the calendar and
/// the graph to see whether everything landed where she expects.
///
/// Every step is logged (✅ worked / ⚠️ problem) and screenshotted into `SHOT_DIR`
/// (`TEST_RUNNER_SHOT_DIR` when started from xcodebuild). Problems are recorded, not asserted,
/// so one rough edge doesn't hide everything after it.
final class PersonaUsabilityTests: XCTestCase {
    private var app: XCUIApplication!
    private var journal: Journal!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
    }

    override func tearDown() {
        journal?.finish()
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    // MARK: The scenario

    func testPersonaJourney() {
        journal = Journal(name: isPad ? "ipad" : "iphone")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-uitestFreshStore", "YES", "-panel.open", "NO"]
        app.launch()
        sleep(2)
        shot("01-첫-실행")
        journal.note("첫 화면: \(isPad ? "사이드바 + 빈 상태" : "사이드바 목록")가 보여야 함")

        // 1. A client project.
        step("새 보드 만들기") { newBoard() }
        step("보드 제목 쓰기: 브랜드 리뉴얼") { renameOpenBoard("브랜드 리뉴얼") }
        shot("02-새-보드")

        step("포스트잇 추가 후 바로 입력") {
            guard openAddMenu(), tapMenuItem("포스트잇") else { return false }
            sleep(1)
            return type("로고 시안 3안 비교", what: "포스트잇")
        }
        dismissKeyboard()
        shot("03-포스트잇")

        step("하위 보드 추가: 레퍼런스 수집") {
            guard openAddMenu(), tapMenuItem("하위 보드") else { return false }
            return fillAlert("레퍼런스 수집")
        }
        shot("04-하위-보드")

        // 2. Tasks and an event from the panel.
        step("태스크·일정 패널 열기") { openPanel() }
        shot("05-패널")
        step("패널에서 태스크 2개 추가") {
            quickAdd("클라이언트 피드백 반영") && quickAdd("견적서 보내기")
        }
        step("일정으로 바꿔 추가: 킥오프 미팅") {
            guard tapPanelTab("events") else { return false }
            return quickAdd("킥오프 미팅", placeholder: "일정 추가")
        }
        shot("06-패널-항목")
        step("일정 탭에는 태스크가 섞이지 않음") {
            !app.staticTexts["클라이언트 피드백 반영"].firstMatch.isHittableIfExists
        }

        step("태스크 선택 후 마감일 켜기") {
            guard tapPanelTab("tasks"), tapAny("견적서 보내기") else { return false }
            sleep(1)
            let toggle = app.switches["마감일"].firstMatch
            guard toggle.waitForExistence(timeout: 3) else { journal.problem("미리보기에 ‘마감일’ 스위치가 안 보임"); return false }
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            sleep(1)
            return app.datePickers.firstMatch.waitForExistence(timeout: 3) || app.buttons.matching(NSPredicate(format: "label CONTAINS '2026' OR label CONTAINS '년'")).count > 0
        }
        shot("07-마감일")
        step("상세에서 목록으로 돌아가면 ‘오늘’ 묶음에 있음") {
            let back = app.buttons["panel.back"].firstMatch
            guard back.waitForExistence(timeout: 3) else { return false }
            back.tap(); sleep(1)
            return app.staticTexts["견적서 보내기"].firstMatch.waitForExistence(timeout: 3)
                && app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '오늘'")).firstMatch.exists
        }
        shot("07b-태스크-묶음")
        closePanelIfPhone()

        // 3. A personal area, made the way a new user would: new board, then move it.
        step("두 번째 보드 만들기: 운동 루틴") {
            showSidebar()
            return newBoard() && renameOpenBoard("운동 루틴")
        }
        step("더 보기 › 이동… 으로 Areas로 옮기기") {
            guard openMoreMenu(), tapMenuItem("이동…") else { return false }
            sleep(1)
            if !app.staticTexts["Areas 맨 위"].waitForExistence(timeout: 3) {
                journal.problem("‘이동…’을 눌렀는데 이동 창이 바로 안 뜸, 다시 시도")
                guard openMoreMenu(), tapMenuItem("이동…") else { return false }
                sleep(2)
            }
            shot("08-이동-시트")
            return tapAny("Areas 맨 위")
        }
        step("사이드바에서 Areas 아래에 보이는지") {
            showSidebar()
            sleep(1)
            return app.staticTexts["운동 루틴"].waitForExistence(timeout: 3)
        }
        shot("09-사이드바-이동후")

        // 4. Last year's portfolio goes to Archives.
        step("세 번째 보드 만들고 Archives로 보내기") {
            guard newBoard(), renameOpenBoard("포트폴리오 2025") else { return false }
            guard openMoreMenu(), tapMenuItem("Archives로 보내기") else { return false }
            return true
        }
        shot("10-아카이브-후")
        step("아카이브 후 사이드바 확인") {
            showSidebar()
            sleep(1)
            return app.staticTexts["포트폴리오 2025"].waitForExistence(timeout: 3)
        }
        shot("11-사이드바-최종")

        // 5. The overviews.
        step("태스크 화면 열기") { showSidebar(); return tapSidebar("sidebar.checklist", "태스크") }
        sleep(1); shot("12-태스크")
        step("태스크 화면에서 ‘견적서 보내기’가 보이는지") { app.staticTexts["견적서 보내기"].waitForExistence(timeout: 3) }
        for mode in ["보드별", "날짜별"] {
            step("태스크 보기 전환 " + mode) {
                let button = app.segmentedControls.buttons[mode]
                guard button.waitForExistence(timeout: 3) else { return false }
                button.tap()
                return button.isSelected && app.staticTexts["견적서 보내기"].waitForExistence(timeout: 3)
            }
        }
        step("태스크 완료 체크") {
            let box = app.buttons.matching(NSPredicate(format: "label == '완료'")).firstMatch
            guard box.waitForExistence(timeout: 3) else { return false }
            box.tap(); sleep(1); return true
        }
        shot("13-태스크-완료")

        step("캘린더 열기") { showSidebar(); return tapSidebar("sidebar.calendar", "캘린더") }
        sleep(2); shot("14-캘린더")
        step("캘린더에 ‘킥오프 미팅’이 보이는지") {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '킥오프 미팅'")).firstMatch.waitForExistence(timeout: 3)
                || app.buttons.matching(NSPredicate(format: "label CONTAINS '킥오프 미팅'")).firstMatch.exists
        }

        step("그래프 열기") { showSidebar(); return tapSidebar("sidebar.point.3.connected.trianglepath.dotted", "그래프") }
        sleep(4); shot("15-그래프")

        // 6. Back into the project: does everything still sit where it was left?
        step("다시 ‘브랜드 리뉴얼’ 열기") { showSidebar(); return tapAny("브랜드 리뉴얼", leftmost: true) }
        sleep(2); shot("16-보드-재방문")
        step("포스트잇 내용이 남아 있는지") {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '로고 시안'")).firstMatch.waitForExistence(timeout: 3)
        }
        step("하위 보드 카드가 캔버스에 있는지") {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '레퍼런스 수집'")).firstMatch.waitForExistence(timeout: 3)
        }

        if isPad {
            XCUIDevice.shared.orientation = .portrait
            sleep(2)
            shot("17-세로-화면")
            XCUIDevice.shared.orientation = .landscapeLeft
        }
    }

    /// Dark mode pass on the sample data (the simulator is switched to dark before this runs).
    func testDarkTour() {
        journal = Journal(name: isPad ? "ipad-dark" : "iphone-dark")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-demo", "YES", "-demoBoard", "이사 준비"]
        app.launch()
        sleep(4); shot("d1-보드")
        step("다크: 태스크") { showSidebar(); return tapSidebar("sidebar.checklist", "태스크") }
        sleep(1); shot("d2-태스크")
        step("다크: 캘린더") { showSidebar(); return tapSidebar("sidebar.calendar", "캘린더") }
        sleep(2); shot("d3-캘린더")
        step("다크: 그래프") { showSidebar(); return tapSidebar("sidebar.point.3.connected.trianglepath.dotted", "그래프") }
        sleep(4); shot("d4-그래프")
    }

    func testCalendarDraft() {
        app.launchArguments += ["-uitestFreshStore", "YES", "-demoDestination", "calendar"]
        app.launch()
        let add = app.buttons["calendar.compose"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let field = app.textFields["composer.title"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["composer.save"].isEnabled)
        field.tap()
        field.typeText("DraftOnly")
        app.buttons["composer.cancel"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["DraftOnly"].firstMatch.exists)
        add.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText("BoardEvent")
        app.buttons["composer.save"].tap()
        XCTAssertTrue(app.staticTexts["BoardEvent"].firstMatch.waitForExistence(timeout: 5))
    }

    /// An alarm at a chosen date and time, on a task without a due date.
    func testChosenAlarmTime() {
        journal = Journal(name: isPad ? "ipad-alarm" : "iphone-alarm")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-demo", "YES", "-demoBoard", "이사 준비", "-demoPanel", "YES", "-demoSelect", "버릴 가구 정하기"]
        app.launch()
        let add = card("알림 추가")
        XCTAssertTrue(add.waitForExistence(timeout: 10), "마감일 없는 태스크에 알림 칸이 없음")
        add.tap()
        let custom = app.buttons["날짜·시간 직접 지정"].firstMatch
        XCTAssertTrue(custom.waitForExistence(timeout: 4))
        custom.tap()
        allowNotifications()
        let pickers = app.datePickers
        XCTAssertTrue(pickers.firstMatch.waitForExistence(timeout: 4), "날짜·시각 선택 칸이 안 생김")
        shot("alarm-1-직접지정")
        // Turning the time wheel must not close the picker (rows keep their identity).
        pickers.element(boundBy: pickers.count - 1).tap()
        let wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 4), "시각 선택 휠이 안 열림")
        wheel.swipeUp()
        sleep(1)
        XCTAssertTrue(app.pickerWheels.firstMatch.exists, "휠을 돌리자 시각 선택이 닫힘")
        shot("alarm-2-시각-고르기")
    }

    /// Adding from the panel: the same card of fields as an existing item, in every size it has to
    /// fit, and the working-day repeats.
    func testPanelAdd() {
        journal = Journal(name: isPad ? "ipad-add" : "iphone-add")
        app.launchArguments += ["-demo", "YES", "-demoBoard", "이사 준비", "-demoPanel", "YES", "-panel.open", "YES"]
        app.launch()
        let orientations: [UIDeviceOrientation] = isPad ? [.landscapeLeft, .portrait] : [.portrait]
        for index in orientations.indices {
            let orientation = orientations[index]
            XCUIDevice.shared.orientation = orientation
            sleep(2)
            XCTAssertTrue(openPanel(), "패널이 안 열림")
            let name = orientation == .portrait ? "세로" : "가로"
            let title = "월세 보내기 \(index + 1)"

            field("태스크 추가").tap()
            let due = app.switches["마감일"].firstMatch
            XCTAssertTrue(due.waitForExistence(timeout: 4), "\(name): 입력칸을 눌러도 마감일 칸이 안 나옴")
            sleep(1)
            shot("add-\(index)-1-\(name)-입력칸")
            field("태스크 추가").typeText(title)
            // A fresh simulator covers the keyboard with a tip about swipe typing.
            for name in ["Continue", "계속"] where app.buttons[name].exists { app.buttons[name].tap(); sleep(1) }
            turnOn(due)
            XCTAssertTrue(app.switches["시간 지정"].firstMatch.waitForExistence(timeout: 4), "\(name): 마감일을 켜도 날짜 칸이 안 나옴")
            let rule = index == 0 ? "특정일 포함 첫 번째 평일" : "매월 마지막 평일"
            chooseRepeat(rule)
            sleep(1)
            shot("add-\(index)-2-\(name)-\(rule)")
            XCTAssertEqual(app.buttons["특정일"].firstMatch.exists, index == 0, "\(name): 특정일 칸은 특정일 규칙에만")
            for element in [field("태스크 추가"), app.buttons["panel.add.fields"].firstMatch, app.buttons["반복"].firstMatch, app.switches["마감일"].firstMatch] {
                XCTAssertTrue(app.frame.contains(element.frame), "\(name): 화면 밖으로 나간 칸 \(element)")
            }
            app.buttons["panel.add.submit"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 4), "\(name): 추가한 태스크가 목록에 없음")
            XCTAssertFalse(app.switches["마감일"].firstMatch.exists, "\(name): 추가한 뒤에도 창이 안 접힘")
            shot("add-\(index)-3-\(name)-추가-후")

            XCTAssertTrue(tapPanelTab("events"))
            field("일정 추가").tap()
            XCTAssertTrue(app.switches["종일"].firstMatch.waitForExistence(timeout: 4), "\(name): 일정 추가에 종일 칸이 없음")
            sleep(1)
            shot("add-\(index)-4-\(name)-일정")
            app.buttons["panel.add.fields"].firstMatch.tap()
            XCTAssertTrue(tapPanelTab("tasks"))
        }
    }

    private func turnOn(_ toggle: XCUIElement) {
        guard toggle.value as? String == "0" else { return }
        // The row is one wide element: the switch itself sits at its right end.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        sleep(1)
    }

    private func chooseRepeat(_ rule: String) {
        let menu = app.buttons["반복"].firstMatch
        if !menu.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(menu.waitForExistence(timeout: 4), "반복 칸이 없음")
        menu.tap()
        let item = app.buttons[rule].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 4), "반복에 ‘\(rule)’이 없음")
        shot("add-반복-메뉴")
        item.tap()
    }

    /// The morning summary as it looks on the iPhone, rung early with the sample data.
    func testMorningDigest() throws {
        try XCTSkipIf(isPad, "아침 요약은 아이폰에만 와요")
        journal = Journal(name: "iphone-digest")
        app.launchArguments += ["-demo", "YES", "-demoDigest", "YES"]
        app.launch()
        allowNotifications()
        // The summary is set to ring once the app is left, however slow the simulator is.
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "오늘 일정")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 40), "아침 요약 알림이 안 옴")
        sleep(1) // sliding in
        shot("digest-1-배너")
        banner.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "요약을 눌러도 앱이 안 열림")
        // Whichever view the calendar was left in.
        XCTAssertTrue(mode("month").waitForExistence(timeout: 20), "요약을 눌러도 캘린더가 안 열림")
        shot("digest-2-눌러서-캘린더")
    }

    private func allowNotifications() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard alert.waitForExistence(timeout: 6) else { return }
        for name in ["Allow", "허용"] where alert.buttons[name].exists { alert.buttons[name].tap(); return }
    }

    /// Every area has its own + on an empty store, and it makes the board in that area.
    /// A tap selects a graph node, and a dragged node can be tapped where it was dropped.
    func testGraphNodeTapAndDrag() {
        journal = Journal(name: isPad ? "ipad-graph" : "iphone-graph")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-uitestFreshStore", "YES", "-panel.open", "NO"]
        app.launch()
        XCTAssertTrue(newBoard())
        XCTAssertTrue(renameOpenBoard("그래프에서 누를 보드"))
        showSidebar()
        XCTAssertTrue(tapSidebar("sidebar.point.3.connected.trianglepath.dotted", "그래프"))
        sleep(4)
        shot("g1-그래프")
        // The only board sits in the middle of the graph, somewhere below the legend.
        let window = app.windows.firstMatch
        let open = app.buttons["열기"].firstMatch
        // On iPad the sidebar takes the left quarter.
        let middle = window.frame.width * (isPad ? 0.62 : 0.5)
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        }
        var row = window.frame.height * 0.45
        while !open.exists, row < window.frame.height * 0.75 {
            row += 20
            at(middle, row).tap()
            _ = open.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(open.exists, "그래프에서 보드를 눌러도 선택되지 않음")
        shot("g2-선택")
        app.buttons["닫기"].firstMatch.tap()
        XCTAssertTrue(open.waitForNonExistence(timeout: 3))

        at(middle, row).press(forDuration: 0.1, thenDragTo: at(middle, row - 120), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(3)
        shot("g3-옮긴-뒤")
        at(middle, row).tap()
        XCTAssertFalse(open.waitForExistence(timeout: 1), "옮긴 보드가 원래 자리에서 눌림")
        at(middle, row - 120).tap()
        XCTAssertTrue(open.waitForExistence(timeout: 3), "옮긴 보드가 놓은 자리에서 안 눌림")
    }

    func testAreaAddButtons() {
        journal = Journal(name: isPad ? "ipad-areas" : "iphone-areas")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-uitestFreshStore", "YES", "-panel.open", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Projects에 새 보드"].firstMatch.waitForExistence(timeout: 10))
        shot("a1-빈-영역")
        for area in ["Projects", "Areas", "Resources", "Archives", "Worries", "잡무"] {
            let add = app.buttons["\(area)에 새 보드"].firstMatch
            // The affiliation switch takes a row, so on iPhone the last area is just below the first screen.
            scrollSidebar { add.exists && add.isHittable }
            XCTAssertTrue(add.isHittable, "\(area)의 추가 버튼을 누를 수 없음")
        }
        scrollSidebar(up: false) { app.buttons["Projects에 새 보드"].firstMatch.isHittable }
        app.buttons["Areas에 새 보드"].firstMatch.tap()
        XCTAssertTrue(pickAffiliation("가게"), "영역에서 추가할 때 소속을 묻지 않음")
        XCTAssertTrue(renameOpenBoard("건강"))
        shot("a2-만든-보드")
        showSidebar()
        // The new row sits between the header it was added under and the next one.
        let row = app.cells.containing(.staticText, identifier: "건강").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 4), "만든 보드가 목록에 없음")
        XCTAssertGreaterThan(row.frame.midY, app.buttons["Areas에 새 보드"].firstMatch.frame.midY)
        XCTAssertLessThan(row.frame.midY, app.buttons["Resources에 새 보드"].firstMatch.frame.midY)
        shot("a3-목록")
    }

    /// Boards inside an area: sort them, undo, step one down from its menu, and move them by hand.
    func testSortingBoardsInAnArea() {
        journal = Journal(name: isPad ? "ipad-order" : "iphone-order")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-demo", "YES"]
        app.launch()
        let books = row("읽을 책"), design = row("디자인 레퍼런스")
        XCTAssertTrue(app.buttons["Projects에 새 보드"].firstMatch.waitForExistence(timeout: 10))
        // On iPhone the area starts below the first screen, and rows that were never on screen don't exist yet.
        scrollSidebar { books.exists && design.exists && max(books.frame.maxY, design.frame.maxY) < app.frame.height * 0.75 }
        XCTAssertTrue(books.waitForExistence(timeout: 10))
        XCTAssertLessThan(books.frame.midY, design.frame.midY)
        XCTAssertFalse(app.buttons["Worries 정렬"].firstMatch.exists, "보드가 하나면 정렬 버튼이 없어야 함")

        app.buttons["Resources 정렬"].firstMatch.tap()
        XCTAssertTrue(app.buttons["이름순"].firstMatch.waitForExistence(timeout: 12))
        shot("o1-정렬-메뉴")
        app.buttons["이름순"].firstMatch.tap()
        XCTAssertTrue(waitUntil { design.frame.midY < books.frame.midY }, "이름순인데 순서가 그대로임")
        shot("o2-이름순")
        sortResources("만든 순")
        XCTAssertTrue(waitUntil { books.frame.midY < design.frame.midY }, "만든 순인데 순서가 그대로임")
        // Undo is offered for a few seconds only, so it is tapped before anything is measured.
        sleep(8)
        sortResources("이름순")
        let undo = app.buttons["되돌리기"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 12), "정렬한 뒤 되돌리기가 없음")
        undo.tap()
        XCTAssertTrue(waitUntil { books.frame.midY < design.frame.midY }, "되돌렸는데 순서가 그대로임")

        // By hand, with the rows' handles: down and up twice, since a drag that works once may not again.
        app.buttons["Resources 정렬"].firstMatch.tap()
        let byHand = app.buttons["직접 순서 바꾸기"].firstMatch
        XCTAssertTrue(byHand.waitForExistence(timeout: 12))
        byHand.tap()
        let done = app.buttons["완료"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 12))
        // A drag between two points doesn't scroll to them first, and one near the bottom edge scrolls the
        // list under the finger, so the rows are brought up by hand.
        scrollSidebar { design.frame.maxY < app.frame.height * 0.7 }
        sleep(1)
        shot("o4-순서-바꾸기")
        for round in 1...2 {
            dragHandle(of: books, to: design, below: true)
            XCTAssertTrue(waitUntil { design.frame.midY < books.frame.midY }, "\(round)번째: 아래로 끌었는데 순서가 그대로임")
            dragHandle(of: books, to: design, below: false)
            XCTAssertTrue(waitUntil { books.frame.midY < design.frame.midY }, "\(round)번째: 위로 끌었는데 순서가 그대로임")
        }
        done.tap()
        XCTAssertTrue(app.buttons["Resources 정렬"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertLessThan(books.frame.midY, design.frame.midY, "완료한 뒤 순서가 달라짐")
        shot("o5-완료한-뒤")

        // The menu, three times in a row: down, up and down again. A slow simulator takes a short press for a tap.
        for (step, name) in ["아래로 옮기기", "위로 옮기기", "아래로 옮기기"].enumerated() {
            sleep(1)
            books.press(forDuration: 3)
            let item = app.buttons[name].firstMatch
            guard item.waitForExistence(timeout: 12) else {
                shot("o3-메뉴-안-열림")
                return XCTFail("\(step + 1)번째: 길게 눌러도 메뉴가 안 열림")
            }
            if step == 0 { shot("o3-보드-메뉴") }
            item.tap()
            let down = step != 1
            XCTAssertTrue(waitUntil { (design.frame.midY < books.frame.midY) == down }, "\(name): 순서가 그대로임")
        }
    }

    private func sortResources(_ order: String) {
        app.buttons["Resources 정렬"].firstMatch.tap()
        let item = app.buttons[order].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 12))
        item.tap()
    }

    private func dragHandle(of row: XCUIElement, to other: XCUIElement, below: Bool) {
        let grip = row.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
        let end = other.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: below ? 0.9 : 0.1))
        grip.press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
        sleep(1)
    }

    /// A board's row in the sidebar.
    private func row(_ title: String) -> XCUIElement {
        app.cells.containing(.staticText, identifier: title).firstMatch
    }

    /// Scrolls the sidebar a little at a time until `done`; does nothing when it already is.
    private func scrollSidebar(up: Bool = true, until done: () -> Bool) {
        for _ in 0..<6 {
            if done() { return }
            let low = app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.1 : 0.5, dy: 0.65))
            let high = app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.1 : 0.5, dy: 0.45))
            (up ? low : high).press(forDuration: 0.05, thenDragTo: up ? high : low, withVelocity: .slow, thenHoldForDuration: 0.2)
            sleep(1)
        }
    }

    private func waitUntil(_ timeout: TimeInterval = 4, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if condition() { return true }; usleep(200_000) }
        return condition()
    }

    /// The inbox holds unsorted things only; filing one under 잡무 takes it out, and undo puts it back.
    func testInboxSorting() {
        journal = Journal(name: isPad ? "ipad-inbox" : "iphone-inbox")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-demo", "YES", "-demoDestination", "inbox"]
        app.launch()
        let milk = app.buttons["우유 사기 분류"].firstMatch
        XCTAssertTrue(milk.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["치과 검진 분류"].firstMatch.exists, "미분류 일정도 수집함에 있어야 함")
        XCTAssertFalse(app.buttons["전구 갈기 분류"].firstMatch.exists, "잡무의 태스크가 수집함에 섞임")
        shot("i1-수집함")
        milk.tap()
        let chores = app.buttons["잡무"].firstMatch
        XCTAssertTrue(chores.waitForExistence(timeout: 4))
        shot("i2-분류-메뉴")
        chores.tap()
        XCTAssertTrue(pickAffiliation("개인"), "영역으로 분류할 때 소속을 묻지 않음")
        // Undo is offered for a few seconds only, so nothing slow comes before tapping it.
        let undo = app.buttons["되돌리기"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "분류한 뒤 되돌리기가 없음")
        XCTAssertFalse(milk.exists, "분류했는데 수집함에 남아 있음")
        undo.tap()
        XCTAssertTrue(milk.waitForExistence(timeout: 4), "되돌렸는데 수집함에 없음")
    }

    /// Free text is sorted, reviewed and only then saved. The answer is scripted; the rest is real.
    func testQuickCapture() {
        journal = Journal(name: isPad ? "ipad-capture" : "iphone-capture")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-uitestFreshStore", "YES", "-uitestCapture", "YES", "-capture.draft", ""]
        app.launch()
        let open = app.buttons["capture.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        shot("q1-등록-버튼")
        open.tap()
        let text = app.textViews["capture.text"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["capture.sort"].firstMatch.isEnabled, "빈 글인데 분류할 수 있음")
        shot("q2-입력창")

        app.buttons["capture.settings"].firstMatch.tap()
        XCTAssertTrue(app.textViews["capture.hints"].firstMatch.waitForExistence(timeout: 4))
        shot("q3-설정")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 4))
        text.tap()
        text.typeText("holiday prep, order boxes, inspection tomorrow 3pm")
        app.buttons["capture.sort"].firstMatch.tap()

        let save = app.buttons["capture.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8), "확인 화면이 안 뜸")
        shot("q4-확인-화면")
        XCTAssertFalse(save.isEnabled, "소속이 없는 보드가 있는데 저장할 수 있음")

        // The question, then the missing affiliation.
        let monthly = app.buttons["매달 마지막 평일"].firstMatch
        XCTAssertTrue(monthly.exists)
        monthly.tap()
        XCTAssertTrue(monthly.isSelected)
        XCTAssertTrue(waitUntil { self.app.buttons["capture.schedule.월말정산"].firstMatch.label.contains("마지막 평일") }, "답이 날짜에 반영되지 않음")
        let affiliation = app.descendants(matching: .any)["capture.affiliation.새 메뉴 가격을 올릴까"].firstMatch
        if !affiliation.isHittable { app.swipeUp() }
        affiliation.tap()
        app.buttons["개인"].firstMatch.tap()
        XCTAssertTrue(waitUntil { save.isEnabled }, "소속을 골랐는데 저장할 수 없음")
        shot("q5-답한-뒤")
        XCTAssertTrue(save.label.contains("5"))
        save.tap()

        let undo = app.buttons["되돌리기"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 6), "저장 뒤 되돌리기가 안 뜸")
        shot("q6-저장한-뒤")
        let project = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '구정 준비'")).firstMatch
        XCTAssertTrue(project.exists, "새 보드가 사이드바에 없음")
        undo.tap()
        XCTAssertTrue(project.waitForNonExistence(timeout: 4), "되돌렸는데 보드가 남음")

        // Without sorting: every line waits in the inbox.
        open.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 4))
        text.tap()
        text.typeText("milk\neggs")
        app.buttons["capture.inbox"].firstMatch.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 6))
        XCTAssertTrue(tapSidebar("tray", "수집함"))
        XCTAssertTrue(app.buttons["milk 분류"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["eggs 분류"].firstMatch.exists)
        shot("q7-수집함")
    }

    /// No board without an affiliation, and the switch shows one affiliation's boards at a time.
    func testAffiliations() {
        journal = Journal(name: isPad ? "ipad-affiliation" : "iphone-affiliation")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-uitestFreshStore", "YES", "-panel.open", "NO"]
        app.launch()
        let new = app.buttons["새 보드"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["scope.전체"].firstMatch.isSelected, "앱이 전체로 열려야 함")

        // Cancelling makes nothing.
        new.tap()
        XCTAssertTrue(app.buttons["affiliation.pick.가게"].firstMatch.waitForExistence(timeout: 4))
        shot("s1-소속-고르기")
        app.buttons["취소"].firstMatch.tap()
        sleep(1)
        XCTAssertFalse(app.staticTexts["제목 없음"].firstMatch.exists, "취소했는데 보드가 생김")

        XCTAssertTrue(newBoard())
        XCTAssertTrue(renameOpenBoard("ShopBoard"))
        showSidebar()
        let shop = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'ShopBoard' AND NOT identifier BEGINSWITH 'affiliation'"))
        shot("s2-사이드바-전체")

        // Another affiliation hides it, and is taken for a new board without asking.
        // Every tap must count, however often it switches.
        for name in ["개인", "가게", "Studio", "전체", "가게", "개인", "전체", "Studio"] { switchScope(name) }
        shot("s3-사이드바-Studio")
        if !isPad { XCTAssertFalse(shop.firstMatch.exists, "다른 소속 보드가 사이드바에 남음") }
        app.buttons["새 보드"].firstMatch.tap()
        XCTAssertFalse(app.buttons["affiliation.pick.가게"].firstMatch.waitForExistence(timeout: 2), "보고 있는 소속이 있는데 또 물음")
        XCTAssertTrue(renameOpenBoard("StudioBoard"))
        showSidebar()
        switchScope("전체")
        XCTAssertTrue(shop.firstMatch.waitForExistence(timeout: 4), "전체에서 보드가 안 보임")

        app.buttons["소속 편집"].firstMatch.tap()
        XCTAssertTrue(app.buttons["StudioBoard, Studio"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["StudioBoard, Studio"].firstMatch.isSelected)
        XCTAssertTrue(app.buttons["ShopBoard, 가게"].firstMatch.isSelected)
        shot("s4-소속-편집")
        app.buttons["affiliation.done"].firstMatch.tap()
    }

    /// Older boards are listed until they are decided; the calendar keeps other affiliations, faintly.
    func testAffiliationCalendar() {
        journal = Journal(name: isPad ? "ipad-affiliation-calendar" : "iphone-affiliation-calendar")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-demo", "YES", "-demoDestination", "calendar", "-calendar.mode", "week"]
        app.launch()
        XCTAssertTrue(mode("week").waitForExistence(timeout: 10))
        let faint = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '다른 소속'"))
        XCTAssertEqual(faint.count, 0)
        shot("s5-캘린더-전체")
        showSidebar()
        let undecided = app.buttons["affiliation.undecided"].firstMatch
        XCTAssertTrue(undecided.waitForExistence(timeout: 4))
        switchScope("Studio")
        shot("s6-사이드바")
        XCTAssertTrue(tapSidebar("sidebar.calendar", "캘린더"))
        XCTAssertTrue(faint.firstMatch.waitForExistence(timeout: 4), "다른 소속 일정이 흐리게 남아 있지 않음")
        shot("s7-캘린더-Studio")
        showSidebar()
        undecided.tap()
        let chip = app.buttons["읽을 책, 개인"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 4))
        chip.tap()
        XCTAssertTrue(chip.isSelected)
        shot("s8-소속-정하기")
        app.buttons["affiliation.done"].firstMatch.tap()
        XCTAssertTrue(undecided.waitForNonExistence(timeout: 4))
    }

    /// The four views, adding from an empty hour, dragging, and a repeating event's question.
    func testCalendarPlanning() {
        journal = Journal(name: isPad ? "ipad-calendar" : "iphone-calendar")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-demo", "YES", "-demoDestination", "calendar"]
        app.launch()
        XCTAssertTrue(mode("month").waitForExistence(timeout: 10))
        sleep(1); shot("c1-월")
        mode("list").tap(); sleep(1); shot("c2-목록")
        mode("week").tap(); sleep(1); shot("c3-주")
        mode("day").tap(); sleep(1); shot("c4-일")

        // Pick a repeating event up and drop it an hour or so later: it must ask first.
        let meeting = entry("팀 회의")
        reveal(meeting)
        XCTAssertTrue(meeting.isHittable, "팀 회의가 시간표에 없음")
        let before = meeting.label
        // Three times: the system's own drag and drop lost some drops.
        for round in 1...3 {
            let from = entry("팀 회의").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            from.press(forDuration: 1.0, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 130)), withVelocity: .slow, thenHoldForDuration: 0.6)
            let onlyThis = app.buttons["이 일정만"].firstMatch
            XCTAssertTrue(onlyThis.waitForExistence(timeout: 5), "반복 일정을 옮겨도 범위를 묻지 않음 (\(round)번째)")
            if round == 1 { shot("c5-반복-범위-질문") }
            onlyThis.tap()
            let undo = app.buttons["되돌리기"].firstMatch
            XCTAssertTrue(undo.waitForExistence(timeout: 4), "옮긴 뒤 되돌리기가 없음 (\(round)번째)")
            sleep(1)
            XCTAssertNotEqual(entry("팀 회의").label, before, "옮겼는데 시간이 그대로임 (\(round)번째)")
            if round == 1 { shot("c6-옮긴-뒤") }
            undo.tap()
            sleep(1)
            XCTAssertEqual(entry("팀 회의").label, before, "되돌렸는데 원래 시간이 아님 (\(round)번째)")
        }

        // The iPad shows the tasks still to plan beside the hours: put one on the afternoon.
        if isPad {
            let task = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "태스크, 전구 갈기")).firstMatch
            XCTAssertTrue(task.waitForExistence(timeout: 4), "계획할 태스크가 옆에 없음")
            task.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
                .press(forDuration: 1.0, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)),
                       withVelocity: .slow, thenHoldForDuration: 0.6)
            let undo = app.buttons["되돌리기"].firstMatch
            XCTAssertTrue(undo.waitForExistence(timeout: 5), "태스크를 시간표에 놓아도 계획되지 않음")
            shot("c6b-태스크-계획")
            undo.tap()
            sleep(1)
        }

        // Tomorrow's empty morning: tap it, choose a board, save.
        app.buttons["다음"].firstMatch.tap()
        sleep(1)
        let empty = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'calendar.empty.'")).firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 4))
        app.coordinate(withNormalizedOffset: CGVector(dx: isPad ? 0.5 : 0.6, dy: 0.5)).tap()
        let title = app.textFields["composer.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "빈 시간을 눌러도 추가 창이 안 열림")
        title.tap(); title.typeText("PlanB")
        shot("c7-추가")
        let place = app.descendants(matching: .any)["composer.place"].firstMatch
        if !place.isHittable { app.swipeUp() }
        place.tap()
        XCTAssertTrue(app.buttons["이사 준비"].firstMatch.waitForExistence(timeout: 4))
        shot("c8-저장할-곳")
        app.buttons["이사 준비"].firstMatch.tap()
        app.buttons["composer.save"].tap()
        XCTAssertTrue(entry("PlanB").waitForExistence(timeout: 5), "추가한 일정이 시간표에 없음")
        entry("PlanB").tap()
        XCTAssertTrue(app.buttons["보드 열기"].firstMatch.waitForExistence(timeout: 4), "일정을 눌러도 상세가 안 열림")
        sleep(1); shot("c9-상세")
    }

    private func mode(_ name: String) -> XCUIElement { app.buttons["calendar.mode.\(name)"].firstMatch }

    /// A block or bar on the calendar's grids, by title.
    private func entry(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "일정, \(title)")).firstMatch
    }

    /// Scrolls the hours until the element can be tapped.
    private func reveal(_ element: XCUIElement) {
        for _ in 0..<4 where !(element.exists && element.isHittable) {
            let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5))
            middle.press(forDuration: 0.02, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 260)))
            sleep(1)
        }
    }

    /// Pictures: turn, resize, get the file back, and add one from the photo library.
    func testPictures() {
        journal = Journal(name: isPad ? "ipad-picture" : "iphone-picture")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-demo", "YES", "-demoBoard", "디자인 레퍼런스", "-panel.open", "NO", "-pen.palette.shown", "NO"]
        app.launch()
        let poster = card("이미지, 포스터.png")
        XCTAssertTrue(poster.waitForExistence(timeout: 10), "이미지가 보드에 안 보임")
        sleep(2)
        shot("p1-보드의-이미지")

        poster.tap()
        let right = app.buttons["오른쪽으로 90° 회전"].firstMatch
        XCTAssertTrue(right.waitForExistence(timeout: 4), "이미지를 골라도 회전 버튼이 없음")
        shot("p2-선택")

        // Resize: the bottom-right handle keeps the proportions and the top-left corner.
        let before = poster.frame
        drag(handle: "크기 조절", by: CGVector(dx: -60, dy: -40))
        let smaller = poster.frame
        XCTAssertLessThan(smaller.width, before.width - 20, "크기 조절이 안 됨")
        XCTAssertEqual(smaller.width / smaller.height, before.width / before.height, accuracy: 0.05, "비율이 바뀜")
        XCTAssertEqual(smaller.minX, before.minX, accuracy: 3)
        XCTAssertEqual(smaller.minY, before.minY, accuracy: 3)
        shot("p3-크기-조절")

        // Turn by a quarter with the button, then back by hand with the round handle.
        right.tap()
        sleep(1)
        let turned = poster.frame
        XCTAssertEqual(turned.width, smaller.height, accuracy: 4, "90° 회전이 안 됨")
        XCTAssertEqual(turned.height, smaller.width, accuracy: 4)
        shot("p4-90도")
        let reach = smaller.height / 2 + 30
        drag(handle: "회전", by: CGVector(dx: -reach, dy: -reach))
        XCTAssertEqual(poster.frame.width, smaller.width, accuracy: 4, "회전 손잡이가 안 움직임")
        shot("p5-손잡이로-되돌림")

        // Downloading: both choices, then the original file goes to Files.
        app.buttons["내려받기"].firstMatch.tap()
        let export = app.buttons["파일로 저장…"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["사진 앱에 저장"].firstMatch.exists)
        shot("p6-내려받기-메뉴")
        export.tap()
        // Files opens in its own process and, on a fresh simulator, sometimes at its top level
        // without a place to save, so whether it got that far is noted rather than asserted.
        let save = app.buttons.matching(NSPredicate(format: "label IN {'저장', 'Save', '이동', 'Move'}")).firstMatch
        let canSave = save.waitForExistence(timeout: 20)
        sleep(1)
        shot("p7-파일로-저장")
        if canSave {
            save.tap()
            sleep(3)
            journal.step("파일 앱에 저장", ok: !save.exists)
            shot("p7b-저장-후")
        } else {
            journal.note("파일 앱에 저장할 위치가 안 열림")
        }
    }

    /// Touching a card must not get in the way of moving around the board: a drag scrolls until the
    /// card is selected, two fingers always zoom, and a second tap lets go of a picture.
    func testMovingAroundOverCards() {
        journal = Journal(name: isPad ? "ipad-pan" : "iphone-pan")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-demo", "YES", "-demoBoard", "디자인 레퍼런스", "-panel.open", "NO", "-pen.palette.shown", "NO"]
        app.launch()
        let poster = card("이미지, 포스터.png"), postcard = card("이미지, 엽서.png")
        XCTAssertTrue(poster.waitForExistence(timeout: 10), "이미지가 보드에 안 보임")
        sleep(2)
        shot("m1-처음")
        let turn = app.buttons["오른쪽으로 90° 회전"].firstMatch
        func gap() -> CGVector { CGVector(dx: postcard.frame.midX - poster.frame.midX, dy: postcard.frame.midY - poster.frame.midY) }

        // Not selected: the whole board follows the finger.
        var before = poster.frame
        let together = gap()
        dragCard(poster, by: CGVector(dx: 60, dy: 90))
        XCTAssertGreaterThan(poster.frame.minY - before.minY, 50, "이미지 위에서 끌어도 보드가 안 움직임")
        XCTAssertGreaterThan(poster.frame.minX - before.minX, 30, "이미지 위에서 끌어도 보드가 안 움직임")
        XCTAssertEqual(gap().dx, together.dx, accuracy: 2, "보드 대신 이미지가 움직임")
        XCTAssertEqual(gap().dy, together.dy, accuracy: 2, "보드 대신 이미지가 움직임")
        XCTAssertFalse(turn.exists, "끌기만 했는데 이미지가 선택됨")
        shot("m2-보드-이동")

        // Two fingers over a picture zoom the board.
        before = poster.frame
        poster.pinch(withScale: 0.7, velocity: -1)
        sleep(1)
        XCTAssertLessThan(poster.frame.width, before.width * 0.95, "이미지 위에서 두 손가락 축소가 안 됨")
        shot("m3-축소")

        // Selected: now one finger moves the picture itself.
        poster.tap()
        XCTAssertTrue(turn.waitForExistence(timeout: 4), "한 번 눌러도 선택이 안 됨")
        let still = postcard.frame
        before = poster.frame
        dragCard(poster, by: CGVector(dx: 0, dy: 70))
        XCTAssertGreaterThan(poster.frame.minY - before.minY, 40, "선택한 이미지가 안 움직임")
        XCTAssertEqual(postcard.frame.minY, still.minY, accuracy: 2, "선택한 이미지를 끌었는데 보드가 움직임")
        shot("m4-이미지-이동")

        // Two fingers still zoom, and leave the selected picture where it is on the board.
        let ratio = gap().dy / poster.frame.width
        before = poster.frame
        poster.pinch(withScale: 0.8, velocity: -1)
        sleep(1)
        XCTAssertLessThan(poster.frame.width, before.width * 0.95, "선택한 이미지 위에서 축소가 안 됨")
        XCTAssertEqual(gap().dy / poster.frame.width, ratio, accuracy: 0.04, "두 손가락으로 축소하는데 이미지가 움직임")
        // On iPad the simulated fingers start a few points apart, so a small scale hardly moves them.
        before = poster.frame
        poster.pinch(withScale: isPad ? 4 : 1.4, velocity: isPad ? 4 : 1)
        sleep(1)
        XCTAssertGreaterThan(poster.frame.width, before.width * 1.05, "선택한 이미지 위에서 확대가 안 됨")
        XCTAssertEqual(gap().dy / poster.frame.width, ratio, accuracy: 0.04, "두 손가락으로 확대하는데 이미지가 움직임")
        shot("m5-선택-후-확대")

        // Tapping it again lets go, and dragging scrolls once more.
        poster.tap()
        sleep(1)
        XCTAssertFalse(turn.exists, "다시 눌러도 선택이 안 풀림")
        let apart = gap()
        dragCard(poster, by: CGVector(dx: 0, dy: -60))
        XCTAssertEqual(gap().dy, apart.dy, accuracy: 2, "선택을 풀었는데 이미지가 움직임")
        shot("m6-선택-해제")
    }

    private func dragCard(_ element: XCUIElement, by delta: CGVector) {
        let from = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(delta), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
    }

    /// Upload from the photo library (the simulator ships with sample photos).
    func testPhotoUpload() {
        journal = Journal(name: isPad ? "ipad-photo" : "iphone-photo")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-demo", "YES", "-demoBoard", "디자인 레퍼런스", "-panel.open", "NO", "-pen.palette.shown", "NO"]
        app.launch()
        sleep(3)
        let pictures = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '이미지, 사진'"))
        XCTAssertEqual(pictures.count, 0)
        XCTAssertTrue(openAddMenu() && tapMenuItem("사진 보관함…"))
        let photo = app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 30), "사진 보관함이 안 열림")
        sleep(5)
        // The picker belongs to another process: its elements often report themselves as not
        // hittable, and its ✓ shares the label of the board's "추가" behind it. So tap by place.
        let confirm = isPad ? CGVector(dx: 0.735, dy: 0.22) : CGVector(dx: 0.925, dy: 0.125)
        // A picker still loading can miss the first tap, which leaves ✓ off and the picker open.
        for _ in 0..<2 where !pictures.firstMatch.exists {
            photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            sleep(2)
            shot("q1-사진-고르기")
            app.coordinate(withNormalizedOffset: confirm).tap()
            _ = pictures.firstMatch.waitForExistence(timeout: 15)
        }
        XCTAssertTrue(pictures.firstMatch.waitForExistence(timeout: 20), "고른 사진이 이미지로 안 올라감")
        sleep(2)
        shot("q2-올린-사진")
        let bar = app.buttons["오른쪽으로 90° 회전"].firstMatch
        XCTAssertGreaterThan(pictures.firstMatch.frame.minY, bar.frame.maxY, "올린 사진이 제목·버튼에 가려짐")
    }

    private func card(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func drag(handle: String, by delta: CGVector) {
        let element = card(handle)
        XCTAssertTrue(element.waitForExistence(timeout: 3), "‘\(handle)’ 손잡이가 없음")
        let from = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = from.withOffset(delta)
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
    }

    // MARK: Actions a person takes

    @discardableResult
    /// Regression: with the pen palette showing (iPad default), tapping "태스크 추가" or the board
    /// title raised the keyboard and the canvas took focus straight back, closing it.
    func testTextFieldsKeepKeyboard() {
        journal = Journal(name: isPad ? "ipad-keyboard" : "iphone-keyboard")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-uitestFreshStore", "YES", "-panel.open", "NO", "-pen.palette.shown", "YES"]
        app.launch()
        sleep(2)
        step("새 보드 만들기") { newBoard() }
        step("보드 제목을 누르면 키보드가 남아 있음") {
            let title = app.buttons["제목 없음"].firstMatch
            guard title.waitForExistence(timeout: 3) else { return false }
            title.tap()
            return keyboardStays(on: app.textFields.firstMatch, what: "보드 제목")
        }
        app.typeText("키보드 확인\n")
        _ = waitForKeyboardToClose()
        step("태스크·일정 패널 열기") { openPanel() }
        step("‘태스크 추가’를 누르면 키보드가 남아 있음") {
            let f = field("태스크 추가")
            f.tap()
            guard keyboardStays(on: f, what: "태스크 추가") else { return false }
            f.typeText("키보드 유지\n")
            sleep(1)
            return app.staticTexts["키보드 유지"].firstMatch.waitForExistence(timeout: 3)
        }
        shot("keyboard-after-add")
    }

    /// Return starts a new line in a sticky and in a document.
    /// (`typeKey(.return)` never reaches a text view in the simulator, so this types a newline;
    /// Return from a hardware keyboard has to be checked on a device.)
    func testReturnAddsLineInCards() {
        journal = Journal(name: isPad ? "ipad-return" : "iphone-return")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-uitestFreshStore", "YES", "-panel.open", "NO", "-pen.palette.shown", "NO"]
        app.launch()
        sleep(2)
        XCTAssertTrue(newBoard(), "새 보드를 만들지 못함")
        for kind in ["포스트잇", "문서"] {
            XCTAssertTrue(openAddMenu() && tapMenuItem(kind), "\(kind)을(를) 추가하지 못함")
            sleep(1)
            XCTAssertTrue(type("one\n", what: kind), "\(kind): 커서가 자동으로 가지 않음")
            sleep(1)
            let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
            guard focused.exists else { XCTFail("\(kind): 엔터를 누르자 입력이 끝남"); continue }
            focused.typeText("two\nthree")
            XCTAssertEqual(focused.value as? String, "one\ntwo\nthree", "\(kind): 엔터가 줄을 바꾸지 않음")
            shot("return-\(kind)")
            dismissKeyboard()
            shot("return-\(kind)-done")
        }
    }

    /// A long document stays inside its card and leaves the rest of the screen where it was.
    func testLongDocument() {
        journal = Journal(name: isPad ? "ipad-longdoc" : "iphone-longdoc")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-demo", "YES", "-demoBoard", "긴 문서", "-demoLongDoc", "380",
                                "-panel.open", isPad ? "YES" : "NO", "-pen.palette.shown", "NO"]
        app.launch()
        let doc = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '문서, 답을 정하는'")).firstMatch
        XCTAssertTrue(doc.waitForExistence(timeout: 30), "문서 카드가 보드에 안 보임")
        sleep(2)
        let title = app.buttons["긴 문서"].firstMatch
        let titleFrame = title.frame
        XCTAssertLessThan(doc.frame.height, app.frame.height, "문서 카드가 화면보다 큼")
        XCTAssertEqual(doc.frame.height / doc.frame.width, 380.0 / 320, accuracy: 0.03, "카드가 정해진 크기보다 늘어남")
        shot("longdoc-1-카드")

        doc.tap()
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground, "카드를 누르자 글 속 링크가 열림")
        XCTAssertEqual(title.frame.minY, titleFrame.minY, accuracy: 1, "문서를 고르자 화면이 밀림")
        shot("longdoc-2-선택")

        // Everything on the card, in place.
        let cut = doc.frame.height
        app.buttons["문서 모두 펼치기"].firstMatch.tap()
        sleep(1)
        XCTAssertGreaterThan(doc.frame.height, cut * 3, "펼쳐도 카드가 길어지지 않음")
        XCTAssertFalse(app.buttons["문서 모두 펼치기"].exists, "다 펼쳤는데 펼치기 버튼이 남음")
        shot("longdoc-3-펼침")

        // Writing starts at the touched line, and the board stays there.
        let text = app.textViews["document.text"].firstMatch
        XCTAssertFalse(text.exists, "펼치기만 눌렀는데 쓰기가 시작됨")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        if !text.waitForExistence(timeout: 3) { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap() }
        XCTAssertTrue(text.waitForExistence(timeout: 5), "펼친 문서를 눌러도 쓸 수 없음")
        sleep(2)
        shot("longdoc-4-쓰기")
        let before = text.frame.minY
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.42)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.22)))
        sleep(1)
        shot("longdoc-5-끌기")
        XCTAssertLessThan(text.frame.minY, before - 40, "쓰는 중에 끌어도 문서가 스크롤되지 않음: \(text.frame)")
        dismissKeyboard()
        shot("longdoc-6-완료")
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "완료를 눌러도 쓰기가 끝나지 않음")
        XCTAssertEqual(title.frame.minY, titleFrame.minY, accuracy: 1, "문서를 쓰고 나자 화면이 밀림")
    }

    /// Writing a document on the board: no window, formats as it is typed, and the card follows the text.
    func testWritingOnTheBoard() {
        journal = Journal(name: isPad ? "ipad-write" : "iphone-write")
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launchArguments += ["-uitestFreshStore", "YES", "-panel.open", "NO", "-pen.palette.shown", isPad ? "YES" : "NO"]
        app.launch()
        sleep(2)
        XCTAssertTrue(newBoard(), "새 보드를 만들지 못함")

        // Nothing written: nothing left behind.
        XCTAssertTrue(openAddMenu() && tapMenuItem("문서"), "문서를 추가하지 못함")
        let text = app.textViews["document.text"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5), "문서를 추가해도 보드 위에서 바로 쓸 수 없음")
        sleep(2)
        XCTAssertGreaterThan(app.keyboards.count, 0, "키보드가 바로 올라오지 않음")
        shot("write-1-빈-문서")
        dismissKeyboard()
        XCTAssertFalse(card("문서, 문서").waitForExistence(timeout: 2), "빈 문서가 남음")

        XCTAssertTrue(openAddMenu() && tapMenuItem("문서"), "문서를 추가하지 못함")
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        sleep(2)
        let start = text.frame.height
        text.typeText("# 제목\n")
        text.typeText("본문에 **굵게** 쓰기\n")
        text.typeText("- one\n")
        text.typeText("two\n\n")
        text.typeText("[] todo\n")
        text.typeText("next")
        XCTAssertEqual(text.value as? String, "# 제목\n본문에 **굵게** 쓰기\n- one\n- two\n- [ ] todo\n- [ ] next", "입력한 글이 다름")
        shot("write-2-마크다운")
        app.buttons["들여쓰기"].firstMatch.tap()
        text.typeText("\n\n\n")
        app.buttons["제목"].firstMatch.tap()
        text.typeText("끝")
        XCTAssertTrue((text.value as? String)?.hasSuffix("todo\n  - [ ] next\n# 끝") == true, "서식 버튼 결과가 다름: \(text.value ?? "")")
        for index in 1...14 { text.typeText("\nline \(index)") }
        sleep(1)
        XCTAssertGreaterThan(text.frame.height, start + 200, "글이 길어져도 카드가 늘어나지 않음")
        let bar = app.buttons["완료"].firstMatch.frame.minY
        shot("write-3-길어진-카드")
        dismissKeyboard()
        sleep(1)
        let doc = card("문서, 제목")
        XCTAssertTrue(doc.exists, "쓴 문서가 보드에 없음")
        // The card ends right under the last line, and the board stays where it was when the keyboard goes.
        // (The text view reports a taller frame than it shows when the board is zoomed.)
        XCTAssertLessThanOrEqual(doc.frame.maxY, bar + 24, "쓰는 줄이 키보드에 가려짐")
        XCTAssertFalse(app.buttons["문서 모두 펼치기"].exists, "카드가 글보다 짧음")
        shot("write-4-완료")

        // A tap on the card, still selected, goes on writing where the finger was.
        // Its middle may be off the screen, so near its end.
        app.coordinate(withNormalizedOffset: CGVector(dx: doc.frame.midX / app.frame.width, dy: (doc.frame.maxY - 60) / app.frame.height)).tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5), "다시 눌러도 이어서 쓸 수 없음")
        sleep(1)
        shot("write-5-이어-쓰기")
        dismissKeyboard()
    }

    /// The field still has focus two seconds after it was tapped.
    private func keyboardStays(on field: XCUIElement, what: String) -> Bool {
        sleep(2)
        let focused = (field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
        XCTAssertTrue(focused, "\(what): 키보드 포커스가 사라짐")
        if !focused { journal.problem("‘\(what)’을 눌렀는데 포커스(키보드)가 바로 사라짐 (키보드 \(app.keyboards.count)개)") }
        return focused
    }

    private func newBoard() -> Bool {
        let button = app.buttons["새 보드"].firstMatch
        if !button.waitForExistence(timeout: 3) || !button.isHittable { showSidebar() }
        guard button.waitForExistence(timeout: 3) else { journal.problem("‘새 보드’ 버튼을 찾을 수 없음"); return false }
        button.tap()
        guard pickAffiliation("가게") else { return false }
        sleep(2)
        return app.buttons["제목 없음"].firstMatch.waitForExistence(timeout: 3)
            || app.textFields["제목 없음"].firstMatch.exists
    }

    private func switchScope(_ name: String) {
        let tab = app.buttons["scope.\(name)"].firstMatch
        tab.tap()
        let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
        XCTAssertEqual(XCTWaiter().wait(for: [chosen], timeout: 10), .completed, "‘\(name)’을 눌렀는데 소속이 안 바뀜")
    }

    /// Every new board asks what it belongs to; one tap answers.
    private func pickAffiliation(_ name: String) -> Bool {
        let row = app.buttons["affiliation.pick.\(name)"].firstMatch
        guard row.waitForExistence(timeout: 4) else { journal.problem("소속을 고르는 화면이 안 뜸"); return false }
        row.tap()
        return row.waitForNonExistence(timeout: 4)
    }

    private func renameOpenBoard(_ title: String) -> Bool {
        let titleButton = app.buttons["제목 없음"].firstMatch
        guard titleButton.waitForExistence(timeout: 3) else { journal.problem("캔버스 위 ‘제목 없음’ 제목을 찾을 수 없음"); return false }
        titleButton.tap()
        sleep(1)
        guard type(title + "\n", what: "보드 제목") else { return false }
        sleep(1)
        if !waitForKeyboardToClose() {
            journal.problem("제목 입력 후 리턴을 눌렀는데 키보드가 안 닫힘 (한 번 더 눌러야 함)")
            app.typeText("\n")
            _ = waitForKeyboardToClose()
        }
        let ok = app.buttons[title].firstMatch.waitForExistence(timeout: 3) || app.staticTexts[title].firstMatch.exists
        if !ok { journal.problem("제목 ‘\(title)’을 입력했는데 화면에 그대로 안 보임") }
        return ok
    }

    private func waitForKeyboardToClose(timeout: Int = 4) -> Bool {
        for _ in 0..<timeout { if app.keyboards.count == 0 { return true }; sleep(1) }
        return app.keyboards.count == 0
    }

    private func dismissKeyboard() {
        guard app.keyboards.count > 0 else { return }
        let bar = app.toolbars.buttons["완료"].firstMatch
        let done = bar.exists ? bar : app.buttons["완료"].firstMatch
        if done.exists && done.isHittable { done.tap() } else {
            journal.problem("키보드를 닫을 ‘완료’ 버튼이 없어 캔버스 위쪽을 눌러 닫음")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.35)).tap()
        }
        _ = waitForKeyboardToClose(timeout: 2)
    }

    private func openAddMenu() -> Bool {
        dismissKeyboard()
        let add = app.buttons.matching(NSPredicate(format: "label == '추가'")).allElementsBoundByIndex.first { $0.isHittable }
        guard let add else { journal.problem("‘추가’(+) 버튼을 찾을 수 없음"); return false }
        add.tap(); sleep(1); return true
    }

    private func openMoreMenu() -> Bool {
        let more = app.buttons["더 보기"].firstMatch
        guard more.waitForExistence(timeout: 3) else { journal.problem("‘더 보기’(…) 버튼을 찾을 수 없음"); return false }
        more.tap(); sleep(1); return true
    }

    private func tapMenuItem(_ title: String) -> Bool {
        let item = app.buttons[title].firstMatch
        guard item.waitForExistence(timeout: 3) else { journal.problem("메뉴에 ‘\(title)’ 항목이 없음"); return false }
        item.tap(); sleep(1); return true
    }

    private func fillAlert(_ text: String) -> Bool {
        let alert = app.alerts.firstMatch
        guard alert.waitForExistence(timeout: 3) else { journal.problem("이름 입력 창이 뜨지 않음"); return false }
        let field = alert.textFields.firstMatch
        field.tap()
        field.typeText(text)
        alert.buttons["저장"].tap()
        sleep(1)
        return true
    }

    private func tapPanelTab(_ id: String) -> Bool {
        let tab = app.buttons["panel.tab." + id].firstMatch
        guard tab.waitForExistence(timeout: 3) else { journal.problem("패널 탭 ‘\(id)’이 없음"); return false }
        tab.tap(); sleep(1); return true
    }

    /// The panel comes back on the tab used last, which an earlier test may have left on events.
    private func showsTaskTab() -> Bool {
        if field("태스크 추가").exists { return true }
        return field("일정 추가").exists && tapPanelTab("tasks") && field("태스크 추가").exists
    }

    private func openPanel() -> Bool {
        if showsTaskTab() { return true }
        dismissKeyboard()
        if isPad {
            guard (tapIfPresent("패널 열기") || tapAny("패널")) else { return false }
        } else {
            // iPhone: the bottom bar's left button opens the panel.
            let height = app.frame.height, width = app.frame.width
            let bottom = app.buttons.allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > height * 0.85 && $0.frame.maxX < width / 2 }
            guard let bottom else { journal.problem("아이폰 하단 막대에 패널 버튼이 없음"); return false }
            journal.note("하단 왼쪽 버튼 이름: ‘\(bottom.label)’")
            bottom.tap()
        }
        sleep(2)
        let ok = showsTaskTab() || field("태스크 추가").waitForExistence(timeout: 4)
        if !ok {
            let fields = app.textFields.allElementsBoundByIndex.map { "\($0.label)|\($0.placeholderValue ?? "")" }
            journal.problem("패널을 열었는데 ‘태스크 추가’ 입력칸이 없음 (보이는 입력칸: \(fields))")
        }
        return ok
    }

    private func tapIfPresent(_ label: String) -> Bool {
        let button = app.buttons[label].firstMatch
        guard button.exists, button.isHittable else { return false }
        button.tap(); sleep(1); return true
    }

    private func closePanelIfPhone() {
        guard !isPad else { return }
        // A sheet on iPhone: swipe it down.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        sleep(1)
    }

    private func field(_ placeholder: String) -> XCUIElement {
        app.textFields.matching(NSPredicate(format: "label == %@ OR placeholderValue == %@ OR identifier == %@", placeholder, placeholder, placeholder)).firstMatch
    }

    private func quickAdd(_ title: String, placeholder: String = "태스크 추가") -> Bool {
        let field = field(placeholder)
        guard field.waitForExistence(timeout: 3) else { journal.problem("‘\(placeholder)’ 입력칸 없음"); return false }
        field.tap()
        field.typeText(title + "\n")
        sleep(1)
        let ok = app.staticTexts[title].firstMatch.waitForExistence(timeout: 3)
            || app.textViews[title].firstMatch.exists || app.textFields[title].firstMatch.exists
        if !ok { journal.problem("‘\(title)’을 추가했는데 목록에 안 보임") }
        return ok
    }

    private func tapEmptyCanvas() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.8)).tap()
        sleep(1)
    }

    /// Back to the sidebar: the back button on iPhone, the sidebar button on iPad.
    private func showSidebar() {
        if app.buttons["새 보드"].firstMatch.exists && app.buttons["새 보드"].firstMatch.isHittable { return }
        app.keyboards.buttons["Return"].firstMatch.tapIfExists()
        if isPad {
            let toggle = app.buttons.matching(NSPredicate(format: "identifier CONTAINS[c] 'sidebar' OR label CONTAINS '사이드바'")).firstMatch
            if toggle.exists { toggle.tap(); sleep(1) }
        } else {
            for _ in 0..<3 {
                let back = app.navigationBars.buttons.firstMatch
                guard back.exists, !(app.buttons["새 보드"].firstMatch.isHittable) else { break }
                back.tap(); sleep(1)
            }
        }
    }

    private func tapSidebar(_ id: String, _ name: String) -> Bool {
        let row = app.descendants(matching: .any).matching(identifier: id).firstMatch
        guard row.waitForExistence(timeout: 3), row.isHittable else { return tapAny(name, leftmost: true) }
        row.tap(); sleep(1); return true
    }

    /// Taps the first hittable button, cell or text with this label.
    @discardableResult
    private func tapAny(_ label: String, in scope: XCUIElement? = nil, leftmost: Bool = false) -> Bool {
        let root: XCUIElement = scope ?? app!
        let queries = [root.buttons, root.cells, root.staticTexts, root.otherElements]
        for _ in 0..<3 {
            for q in queries {
                // Sidebar rows read their count too ("태스크, 1").
                var hits = q.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, label + ",")).allElementsBoundByIndex.filter { $0.isHittable }
                if leftmost { hits.sort { $0.frame.minX < $1.frame.minX } }
                if let e = hits.first {
                    e.tap(); sleep(1); return true
                }
            }
            sleep(1)
        }
        journal.problem("‘\(label)’을(를) 누를 수 없음")
        return false
    }

    private func type(_ text: String, what: String) -> Bool {
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        guard focused.waitForExistence(timeout: 3) else {
            journal.problem("\(what): 입력칸에 커서가 자동으로 가지 않음")
            return false
        }
        focused.typeText(text)
        return true
    }

    // MARK: Logging

    private func step(_ name: String, _ body: () -> Bool) {
        let ok = XCTContext.runActivity(named: name) { _ in body() }
        journal.step(name, ok: ok)
        if !ok { shot("문제-\(journal.count)") }
    }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        journal.save(png, named: name)
    }
}

private extension XCUIElement {
    func tapIfExists() { if exists { tap() } }
    var isHittableIfExists: Bool { exists && isHittable }
}

/// Writes step results and screenshots where the CI job can pick them up.
final class Journal {
    let name: String
    private var lines: [String] = []
    private(set) var count = 0
    private let dir: URL?

    init(name: String) {
        self.name = name
        if let path = ProcessInfo.processInfo.environment["SHOT_DIR"] {
            let url = URL(fileURLWithPath: path).appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            dir = url
        } else {
            dir = nil
        }
        lines.append("# \(name)\n")
    }

    func step(_ title: String, ok: Bool) {
        count += 1
        lines.append("\(ok ? "✅" : "⚠️") \(count). \(title)")
    }

    func problem(_ text: String) { lines.append("   - 문제: \(text)") }
    func note(_ text: String) { lines.append("   - 메모: \(text)") }

    func save(_ png: Data, named shot: String) {
        guard let dir else { return }
        try? png.write(to: dir.appendingPathComponent("\(shot).png"))
        lines.append("   - 📸 \(shot)")
    }

    func finish() {
        guard let dir else { return }
        try? lines.joined(separator: "\n").appending("\n").write(to: dir.appendingPathComponent("journal.md"), atomically: true, encoding: .utf8)
    }
}
