import Foundation
import SwiftData
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import BoardCore
import BoardData

/// Sample boards for screenshots and previews. Used only with the `-demo YES` launch argument,
/// on an in-memory store that never touches iCloud.
@MainActor
enum DemoData {
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "demo") }
    /// Title of the board to open at launch (`-demoBoard 이사 준비`).
    static var initialBoardTitle: String? { UserDefaults.standard.string(forKey: "demoBoard") }
    /// `-demoDestination tasks|inbox|calendar|graph`
    static var initialDestination: String? { UserDefaults.standard.string(forKey: "demoDestination") }

    /// `-demoPanel YES` opens the panel sheet on iPhone; `-demoSelect 계약서 확인` selects a card.
    static var opensPanel: Bool { isEnabled && UserDefaults.standard.bool(forKey: "demoPanel") }
    /// `-demoAdd YES` opens the panel's add form with a working-day repeat filled in.
    static var opensAddForm: Bool { isEnabled && UserDefaults.standard.bool(forKey: "demoAdd") }
    static var selectedTitle: String? { isEnabled ? UserDefaults.standard.string(forKey: "demoSelect") : nil }

    /// `-demoDigest YES` rings the morning summary of the sample data after leaving the app (UI test).
    static var ringsDigest: Bool { isEnabled && UserDefaults.standard.bool(forKey: "demoDigest") }

    /// Two made-up businesses and private life. Returns their ids in that order.
    @discardableResult
    static func seedAffiliations(_ context: ModelContext) -> [UUID] {
        let store = BoardStore(context: context)
        do {
            let ids = try [store.addAffiliation(name: "가게").id, store.addAffiliation(name: "Studio").id,
                           store.addAffiliation(name: "개인", id: AffiliationIDs.personal).id]
            try store.save()
            return ids
        } catch {
            assertionFailure("demo affiliations failed: \(error)")
            return []
        }
    }

    static func seed(_ context: ModelContext) {
        let store = BoardStore(context: context)
        let affiliations = seedAffiliations(context)
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        func day(_ offset: Int, hour: Int? = nil) -> Date {
            let d = cal.date(byAdding: .day, value: offset, to: today)!
            return hour.map { cal.date(bySettingHour: $0, minute: 0, second: 0, of: d)! } ?? d
        }

        do {
            let move = try store.createRoot(title: "이사 준비", in: .projects)
            let compare = store.createChild(title: "업체 비교", in: move, at: (x: 260, y: -220))
            compare.canvasWidth = 260; compare.canvasHeight = 150
            let pack = store.createChild(title: "짐 정리", in: move, at: (x: 260, y: -40))
            pack.canvasWidth = 260; pack.canvasHeight = 150
            let call = store.createChild(title: "견적 3곳 받기", in: compare, role: .task)
            call.dueDate = day(0)
            let visit = store.createChild(title: "방문 견적", in: compare, role: .event, at: (x: 0, y: 0))
            visit.startDate = day(2, hour: 14); visit.endDate = day(2, hour: 15)
            store.createChild(title: "책 상자 10개", in: pack, role: .task)

            let contract = store.createChild(title: "계약서 확인", in: move, role: .task, at: (x: 260, y: 150))
            contract.dueDate = day(1); contract.canvasWidth = 260; contract.canvasHeight = 72
            let day1 = store.createChild(title: "이삿날", in: move, role: .event, at: (x: 260, y: 250))
            day1.startDate = day(12); day1.isAllDay = true; day1.canvasWidth = 260; day1.canvasHeight = 72
            let old = store.createChild(title: "인터넷 이전 신청", in: move, role: .task, at: (x: 560, y: 150))
            old.dueDate = day(-1); old.canvasWidth = 240; old.canvasHeight = 72

            let s1 = sticky(store, move, "예산 300만 원 안에서", .yellow, x: -380, y: -230)
            let s2 = sticky(store, move, "반려동물 가능한 업체만", .pink, x: -380, y: -10)
            sticky(store, move, "토요일 오전 선호", .green, x: -160, y: 200)

            let doc = store.addItem(.document, to: move, at: (x: -120, y: -260))
            doc.width = 320; doc.height = 380
            doc.markdown = """
            # 체크리스트
            이사 2주 전까지 끝낼 것
            - [x] 날짜 정하기
            - [ ] 전입 신고
            - [ ] 관리비 정산
            ## 메모
            업체는 **[[업체 비교]]** 보드에 정리.
            > 엘리베이터 사용 예약 필수
            """

            let link = store.addItem(.link, to: move, at: (x: -380, y: 220))
            link.width = 200; link.height = 84
            link.text = "전입신고 안내"; link.urlString = "https://www.gov.kr"

            for (from, to) in [(s1.id, doc.id), (doc.id, compare.id), (s2.id, compare.id)] {
                let arrow = store.addItem(.arrow, to: move, at: (x: 0, y: 0))
                arrow.fromID = from; arrow.toID = to
            }
            store.addItem(.sticky, to: move).text = "관리사무소 연락처"
            seedPanel(store, move, day: day)

            let health = try store.createRoot(title: "건강", in: .areas)
            let gym = store.createChild(title: "주 3회 운동", in: health, role: .task)
            gym.dueDate = day(0, hour: 19); gym.hasDueTime = true
            gym.recurrence = Recurrence(frequency: .weekly, weekdays: [2, 4, 6])
            store.createChild(title: "식단", in: health)
            try store.createRoot(title: "돈 관리", in: .areas)
            let books = try store.createRoot(title: "읽을 책", in: .resources)
            store.createChild(title: "에세이", in: books)
            let references = try store.createRoot(title: "디자인 레퍼런스", in: .resources)
            picture(store, references, "포스터.png", CGSize(width: 900, height: 600), CGRect(x: -330, y: -110, width: 300, height: 200), rotation: 0)
            picture(store, references, "엽서.png", CGSize(width: 600, height: 800), CGRect(x: 40, y: -140, width: 195, height: 260), rotation: 12)
            try store.createRoot(title: "이직 고민", in: .worries)
            try store.createRoot(title: "2025 회고", in: .archives)
            let milk = try store.createFromCollection(title: "우유 사기", role: .task)
            milk.dueDate = day(0)
            try store.createFromCollection(title: "세탁소 맡기기", role: .task)
            try store.createEvent(title: "치과 검진", start: day(3, hour: 11), end: day(3, hour: 12), allDay: false)
            let home = try store.createRoot(title: "집안일", in: .chores)
            store.createChild(title: "전구 갈기", in: home, role: .task)
            try seedCalendar(store, day: day)
            // The rebrand is shared by both businesses; one board is left to decide.
            for root in try store.allBoards() where root.parent == nil && root.role == .board {
                switch root.title {
                case "브랜드 리뉴얼": store.setAffiliations(Set(affiliations.prefix(2)), for: root)
                case "디자인 레퍼런스": store.setAffiliations([affiliations[1]], for: root)
                case "돈 관리": store.setAffiliations([affiliations[0]], for: root)
                case "읽을 책": break
                default: store.setAffiliations([AffiliationIDs.personal], for: root)
                }
            }
            try store.save()
        } catch {
            assertionFailure("demo seed failed: \(error)")
        }
    }

    private static func picture(_ store: BoardStore, _ board: Board, _ name: String, _ pixels: CGSize, _ frame: CGRect, rotation: Double) {
        let item = store.addItem(.image, to: board, at: (x: Double(frame.minX), y: Double(frame.minY)))
        item.width = frame.width; item.height = frame.height
        item.fileName = name
        item.contentType = UTType.png.identifier
        item.assetData = drawing(pixels)
        item.byteCount = item.assetData?.count ?? 0
        item.rotation = rotation
    }

    /// A simple poster: a warm sheet, a sun near the top right and a dark horizon, so its
    /// orientation is easy to read.
    private static func drawing(_ size: CGSize) -> Data? {
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.90, green: 0.86, blue: 0.78, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(red: 0.85, green: 0.23, blue: 0.13, alpha: 1))
        let sun = min(size.width, size.height) * 0.34
        context.fillEllipse(in: CGRect(x: size.width * 0.58, y: size.height * 0.52, width: sun, height: sun))
        context.setFillColor(CGColor(red: 0.13, green: 0.13, blue: 0.13, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.26))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    @discardableResult
    private static func sticky(_ store: BoardStore, _ board: Board, _ text: String, _ color: StickyColor, x: Double, y: Double) -> CanvasItem {
        let item = store.addItem(.sticky, to: board, at: (x: x, y: y))
        item.text = text
        item.colorHex = color.rawValue
        item.width = 190; item.height = 170
        return item
    }

    /// A believable week around today: overlapping meetings, a repeating one, a trip, planned tasks.
    private static func seedCalendar(_ store: BoardStore, day: (Int, Int?) -> Date) throws {
        let work = try store.createRoot(title: "브랜드 리뉴얼", in: .projects)
        func event(_ title: String, _ offset: Int, _ from: Double, _ to: Double, _ rule: Recurrence? = nil) {
            let board = store.createChild(title: title, in: work, role: .event)
            board.startDate = day(offset, nil).addingTimeInterval(from * 3600)
            board.endDate = day(offset, nil).addingTimeInterval(to * 3600)
            board.recurrence = rule
        }
        event("팀 회의", -7, 10, 11, Recurrence(frequency: .weekly))
        event("시안 리뷰", 0, 10.5, 12)
        event("점심 약속", 0, 12.5, 13.5)
        event("인쇄소 방문", 1, 15, 17)
        event("촬영", -1, 13, 16.5)
        event("고객 통화", -1, 14, 14.5)
        let copy = store.createChild(title: "카피 초안 쓰기", in: work, role: .task)
        copy.dueDate = day(0, 14); copy.hasDueTime = true
        let trip = store.createChild(title: "부산 출장", in: work, role: .event)
        trip.startDate = day(2, nil); trip.endDate = day(4, nil); trip.isAllDay = true
        store.createChild(title: "로고 후보 고르기", in: work, role: .task)
    }

    /// Enough unplaced tasks and events to fill every group of the board panel.
    private static func seedPanel(_ store: BoardStore, _ board: Board, day: (Int, Int?) -> Date) {
        let boxes = store.createChild(title: "포장 상자 주문하기", in: board, role: .task)
        boxes.dueDate = day(0, 21); boxes.hasDueTime = true; boxes.reminders = [.minutesBefore(10)]
        let bills = store.createChild(title: "관리비 정산", in: board, role: .task)
        bills.dueDate = day(4, nil); bills.recurrence = Recurrence(frequency: .monthly)
        bills.reminders = [.at(day(3, 18)), .daysBefore(0, minuteOfDay: 540)]
        let furniture = store.createChild(title: "버릴 가구 정하기", in: board, role: .task)
        store.createChild(title: "소파 치수 재기", in: furniture, role: .task)
        let measured = store.createChild(title: "새집 도면 받기", in: board, role: .task)
        store.complete(measured, includingSubtasks: false)
        let meeting = store.createChild(title: "부동산 미팅", in: board, role: .event)
        meeting.startDate = day(0, 20); meeting.endDate = day(0, 21)
        let clean = store.createChild(title: "입주 청소", in: board, role: .event)
        clean.startDate = day(5, nil); clean.endDate = day(8, nil); clean.isAllDay = true
    }
}
