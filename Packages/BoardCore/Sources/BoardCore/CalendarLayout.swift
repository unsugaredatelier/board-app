import Foundation

/// Where things sit in the calendar's grids. Pure geometry: columns, lanes and snapped times.
public enum CalendarLayout {
    // MARK: Timed items side by side

    public struct Column: Equatable, Sendable {
        /// 0-based column, out of `count` equal columns.
        public let index: Int
        public let count: Int
        /// Columns it may fill to the right because nothing is in the way.
        public let span: Int
    }

    /// Splits a day's width between items that overlap. Results are in the order given.
    /// - Parameter minimum: short items are drawn at least this long, so they take up that much.
    public static func columns(_ items: [DateInterval], minimum: TimeInterval = 0) -> [Column] {
        let spans = items.map { ($0.start, max($0.end, $0.start.addingTimeInterval(minimum))) }
        let order = spans.indices.sorted { (spans[$0].0, spans[$1].1, $0) < (spans[$1].0, spans[$0].1, $1) }
        var result = [Column](repeating: Column(index: 0, count: 1, span: 1), count: items.count)
        var cluster: [Int] = []
        var column: [Int: Int] = [:]
        var clusterEnd = Date.distantPast

        func close() {
            let count = (cluster.compactMap { column[$0] }.max() ?? 0) + 1
            for item in cluster {
                let own = column[item]!
                let blocked = cluster.filter { column[$0]! > own && spans[$0].0 < spans[item].1 && spans[$0].1 > spans[item].0 }
                let next = blocked.compactMap { column[$0] }.min() ?? count
                result[item] = Column(index: own, count: count, span: next - own)
            }
            cluster = []
            column = [:]
        }

        for item in order {
            if spans[item].0 >= clusterEnd { close(); clusterEnd = .distantPast }
            let taken = Set(cluster.filter { spans[$0].1 > spans[item].0 }.compactMap { column[$0] })
            column[item] = (0...).first { !taken.contains($0) }!
            cluster.append(item)
            clusterEnd = max(clusterEnd, spans[item].1)
        }
        close()
        return result
    }

    // MARK: Bars across days

    /// The row of each bar so that bars sharing a day never share a row. `spans` are day indexes
    /// (0 = first day shown), already in the order they should be stacked.
    public static func lanes(_ spans: [ClosedRange<Int>]) -> [Int] {
        var rows: [[ClosedRange<Int>]] = []
        return spans.map { span in
            if let free = rows.firstIndex(where: { !$0.contains { $0.overlaps(span) } }) {
                rows[free].append(span)
                return free
            }
            rows.append([span])
            return rows.count - 1
        }
    }

    public struct Fold: Equatable, Sendable {
        /// Whether each bar is drawn, in the order given.
        public let visible: [Bool]
        /// "+N" per day.
        public let hidden: [Int]
    }

    /// Which bars fit in `capacity` rows. A day with more gives up its last row to "+N".
    public static func fold(_ spans: [ClosedRange<Int>], lanes: [Int], days: Int, capacity: Int) -> Fold {
        let crowded = (0..<days).map { day in
            zip(spans, lanes).contains { $0.contains(day) && $1 >= capacity }
        }
        let visible = zip(spans, lanes).map { span, lane in
            lane < capacity - 1 || (lane < capacity && !span.contains { $0 >= 0 && $0 < days && crowded[$0] })
        }
        let hidden = (0..<days).map { day in
            zip(spans, visible).filter { $0.contains(day) && !$1 }.count
        }
        return Fold(visible: visible, hidden: hidden)
    }

    // MARK: Pointing at a time

    /// The time `minutes` into `day`, on the nearest `step` at or before it, kept inside the day.
    public static func time(on day: Date, minutes: Double, step: Int = 15, calendar: Calendar = .current) -> Date {
        let snapped = min(max(0, Int(minutes / Double(step)) * step), 24 * 60 - step)
        return calendar.date(bySettingHour: snapped / 60, minute: snapped % 60, second: 0, of: day) ?? day
    }

    /// The part of `span` that falls on `day`, in minutes from midnight. `nil` when none does.
    public static func minutes(of span: DateInterval, on day: Date, calendar: Calendar = .current) -> ClosedRange<Double>? {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start),
              span.start < end, span.end > start || span.start >= start else { return nil }
        func minute(_ date: Date) -> Double {
            if date <= start { return 0 }
            if date >= end { return 1440 }
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        }
        return minute(span.start)...max(minute(span.start), minute(span.end))
    }
}
