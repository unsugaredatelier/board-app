import Foundation

/// The red days of the Korean calendar: public holidays and their substitute days, worked out from
/// 관공서의 공휴일에 관한 규정 as amended in 2026 (노동절 and 제헌절 included).
///
/// Days set by the government as they come up (임시공휴일) and later elections can't be worked out
/// ahead: add them to `announced`.
public enum KoreanHolidays {
    /// Weekday, not a public holiday.
    public static func isWorkday(_ date: Date, calendar: Calendar = .current) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        return weekday != 1 && weekday != 7 && !isHoliday(date, calendar: calendar)
    }

    public static func isHoliday(_ date: Date, calendar: Calendar = .current) -> Bool {
        name(of: date, calendar: calendar) != nil
    }

    /// What the holiday is called ("성탄절", "대체공휴일(삼일절)"), or nil on any other day.
    public static func name(of date: Date, calendar: Calendar = .current) -> String? {
        // The device may count years another way (불기, 令和); holidays are Gregorian dates.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return days(in: year)[month * 100 + day]
    }

    /// Dates known only from an announcement, as yyyymmdd.
    private static let announced: [Int: String] = [
        2026_06_03: "지방선거",
        2028_04_12: "국회의원 선거",
    ]

    /// 설날, 부처님오신날 and 추석 as month * 100 + day. Korean lunar dates can fall a day off the
    /// Chinese calendar that ships with the system (설날 2027 is one), so they are listed.
    private static let lunar: [Int: (seollal: Int, buddha: Int, chuseok: Int)] = [
        2026: (217, 524, 925),
        2027: (207, 513, 915),
        2028: (127, 502, 1003),
        2029: (213, 520, 922),
        2030: (203, 509, 912),
        2031: (123, 528, 1001),
        2032: (211, 516, 919),
        2033: (131, 506, 908),
        2034: (219, 525, 927),
        2035: (208, 515, 916),
        2036: (128, 503, 1004),
        2037: (215, 522, 924),
        2038: (204, 511, 913),
        2039: (124, 430, 1002),
        2040: (212, 518, 921),
        2041: (201, 507, 910),
        2042: (122, 526, 928),
        2043: (210, 516, 917),
        2044: (130, 505, 1005),
        2045: (217, 524, 925),
        2046: (206, 513, 915),
        2047: (126, 502, 1004),
        2048: (214, 520, 922),
        2049: (202, 509, 911),
        2050: (123, 528, 930),
    ]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [Int: [Int: String]] = [:]

    /// Holidays of a year, keyed by month * 100 + day.
    static func days(in year: Int) -> [Int: String] {
        lock.lock()
        defer { lock.unlock() }
        if let known = cache[year] { return known }
        let result = compute(year)
        cache[year] = result
        return result
    }

    private struct Entry {
        /// When a holiday gets a substitute day.
        enum Moves { case never, fromSunday, fromWeekend }
        let day: Date
        let name: String
        let moves: Moves
    }

    private static func compute(_ year: Int) -> [Int: String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func date(_ code: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: code / 100, day: code % 100))!
        }
        func adding(_ days: Int, to date: Date) -> Date { calendar.date(byAdding: .day, value: days, to: date)! }
        func isWeekend(_ date: Date) -> Bool { [1, 7].contains(calendar.component(.weekday, from: date)) }

        var entries = [
            Entry(day: date(101), name: "신정", moves: .never),
            Entry(day: date(301), name: "삼일절", moves: .fromWeekend),
            Entry(day: date(501), name: "노동절", moves: .fromWeekend),
            Entry(day: date(505), name: "어린이날", moves: .fromWeekend),
            Entry(day: date(606), name: "현충일", moves: .never),
            Entry(day: date(717), name: "제헌절", moves: .fromWeekend),
            Entry(day: date(815), name: "광복절", moves: .fromWeekend),
            Entry(day: date(1003), name: "개천절", moves: .fromWeekend),
            Entry(day: date(1009), name: "한글날", moves: .fromWeekend),
            Entry(day: date(1225), name: "성탄절", moves: .fromWeekend),
        ]
        if let moon = lunar[year] {
            entries.append(Entry(day: date(moon.buddha), name: "부처님오신날", moves: .fromWeekend))
            for (middle, name) in [(moon.seollal, "설날"), (moon.chuseok, "추석")] {
                for offset in -1...1 {
                    entries.append(Entry(day: adding(offset, to: date(middle)), name: offset == 0 ? name : "\(name) 연휴", moves: .fromSunday))
                }
            }
        }
        let sharing = Dictionary(grouping: entries, by: \.day)
        var names = sharing.mapValues { $0.map(\.name).joined(separator: "·") }
        for (day, shared) in sharing.sorted(by: { $0.key < $1.key }) {
            let moving: Entry?
            switch calendar.component(.weekday, from: day) {
            case 1: moving = shared.first { $0.moves != .never }
            case 7: moving = shared.first { $0.moves == .fromWeekend }
            // Two holidays on one weekday: one of them moves.
            default: moving = shared.count > 1 ? shared.first { $0.moves != .never } : nil
            }
            guard let moving else { continue }
            var substitute = adding(1, to: day)
            while names[substitute] != nil || isWeekend(substitute) { substitute = adding(1, to: substitute) }
            names[substitute] = "대체공휴일(\(moving.name))"
        }
        var result: [Int: String] = [:]
        for (day, name) in names {
            result[calendar.component(.month, from: day) * 100 + calendar.component(.day, from: day)] = name
        }
        for (code, name) in announced where code / 10000 == year { result[code % 10000] = name }
        return result
    }
}
