import Foundation
import EventKit
import SwiftUI

/// Read-only events from the device's calendars (iCloud, Google and others added in Settings).
/// Shown in gray; never written back. Import one to turn it into an event board in the inbox (수집함).
@MainActor
@Observable
final class ExternalCalendar {
    struct Event: Identifiable, Hashable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let calendarTitle: String
    }

    enum Access { case unknown, granted, denied }

    private(set) var access: Access = .unknown
    private(set) var changeCount = 0
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        access = Self.currentAccess()
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.changeCount += 1 }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    @ObservationIgnored private var cached: (interval: DateInterval, revision: Int, events: [Event])?

    func refresh() {
        access = Self.currentAccess()
        changeCount += 1
        cached = nil
    }

    private static func currentAccess() -> Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .unknown
        default: .denied
        }
    }

    func requestAccess() async {
        do {
            let granted = try await store.requestFullAccessToEvents()
            access = granted ? .granted : .denied
        } catch {
            access = .denied
        }
    }

    func events(in interval: DateInterval) -> [Event] {
        guard access == .granted else { return [] }
        let revision = changeCount
        if let cached, cached.interval == interval, cached.revision == revision { return cached.events }
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        let events = store.events(matching: predicate).map { event in
            Event(
                id: (event.eventIdentifier ?? event.calendarItemIdentifier) + "@" + String(event.startDate.timeIntervalSince1970),
                title: event.title ?? "(제목 없음)",
                start: event.startDate,
                end: event.endDate ?? event.startDate,
                isAllDay: event.isAllDay,
                calendarTitle: event.calendar?.title ?? ""
            )
        }
        cached = (interval, revision, events)
        return events
    }

    static func occurs(_ event: Event, on day: Date, calendar: Calendar = .current) -> Bool {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return false }
        return event.start < end && (event.end > start || event.start >= start)
    }
}
