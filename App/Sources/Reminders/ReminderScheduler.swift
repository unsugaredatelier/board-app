import Foundation
import SwiftData
import CoreData
import UserNotifications
import Observation
import BoardCore
import BoardData
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Keeps this device's local notifications in step with the alarms stored on tasks and events.
///
/// Alarms sync through iCloud as data; each device schedules its own notifications from them.
/// Every notification id is derived from the board and the ring time, so planning again after a
/// local edit or a sync import replaces notifications instead of adding duplicates, and alarms
/// that no longer apply (completed, deleted, date moved) are withdrawn.
@MainActor
@Observable
final class ReminderScheduler: NSObject {
    static let shared = ReminderScheduler()

    /// Whether this device may show notifications. Read by the alarm editor.
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// A board to open because its notification was tapped. The window that shows it clears it.
    var openRequest: UUID?

    static let snoozePrefix = "snooze."
    static let snoozeMinutes = 10

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pendingRun: Task<Void, Never>?
    private var center: UNUserNotificationCenter { .current() }

    private enum ID {
        static let taskCategory = "task"
        static let eventCategory = "event"
        static let complete = "complete"
        static let snooze = "snooze"
        static let boardKey = "boardID"
    }

    // MARK: Lifecycle

    /// Call once at launch with the app's synced store. Sets the notification delegate early so
    /// a tap on a notification that launched the app is still handled.
    func start(container: ModelContainer) {
        guard self.container == nil else { return }
        self.container = container
        center.delegate = self
        registerCategories()

        // Local edits (autosave included).
        observers.append(NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsReschedule() }
        })
        // Changes from other devices: a completed task there withdraws its alarm here.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import, event.endDate != nil, event.succeeded else { return }
            MainActor.assumeIsolated { self?.setNeedsReschedule() }
        })
        setNeedsReschedule(after: .zero)
    }

    /// Plans again shortly; bursts of saves collapse into one run.
    func setNeedsReschedule(after delay: Duration = .milliseconds(600)) {
        guard container != nil else { return }
        pendingRun?.cancel()
        pendingRun = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            await self?.reschedule()
        }
    }

    /// Asks for permission the first time an alarm is added. Returns whether notifications may show.
    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        let status = await center.notificationSettings().authorizationStatus
        authorization = status
        setNeedsReschedule(after: .zero)
        return Self.allows(status)
    }

    /// Re-reads the permission, e.g. after returning from Settings.
    func refreshAuthorization() async {
        authorization = await center.notificationSettings().authorizationStatus
    }

    static func allows(_ status: UNAuthorizationStatus) -> Bool {
        if status == .authorized || status == .provisional { return true }
        #if os(iOS)
        if status == .ephemeral { return true }
        #endif
        return false
    }

    /// Opens this app's page in the system notification settings.
    func openSystemSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #else
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }

    // MARK: Planning

    private func reschedule() async {
        guard let container else { return }
        let store = BoardStore(context: container.mainContext)
        let boards = (try? store.scheduleBoards()) ?? []
        let plan = ReminderPlanner.plan(boards.filter { $0.remindersData != nil })

        let status = await center.notificationSettings().authorizationStatus
        authorization = status

        // Withdraw what's in Notification Center or snoozed for tasks that are now done or deleted.
        let live = Set(boards.filter { !($0.role == .task && $0.isCompleted) }.map(\.id))
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        let staleDelivered = delivered.filter { id in Self.boardID(in: id).map { !live.contains($0) } ?? false }
        if !staleDelivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: staleDelivered) }

        let pending = await center.pendingNotificationRequests()
        let staleSnoozes = pending.map(\.identifier).filter { id in
            id.hasPrefix(Self.snoozePrefix) && (Self.boardID(in: id).map { !live.contains($0) } ?? true)
        }
        let ours = pending.filter { $0.identifier.hasPrefix(ReminderPlanner.prefix) }

        guard Self.allows(status) else {
            center.removePendingNotificationRequests(withIdentifiers: ours.map(\.identifier) + staleSnoozes)
            return
        }

        let wanted = Dictionary(plan.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        let outdated = ours.map(\.identifier).filter { wanted[$0] == nil }
        center.removePendingNotificationRequests(withIdentifiers: outdated + staleSnoozes)

        let existing = Dictionary(ours.map { ($0.identifier, $0.content) }, uniquingKeysWith: { first, _ in first })
        for reminder in plan {
            let content = Self.content(for: reminder)
            // Same id + same text = already waiting; skip so nothing is rescheduled needlessly.
            if let current = existing[reminder.identifier], current.title == content.title, current.body == content.body { continue }
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reminder.fireDate)
            let request = UNNotificationRequest(
                identifier: reminder.identifier,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            )
            try? await center.add(request)
        }
    }

    /// The board id inside one of this app's notification ids (an alarm or a snooze).
    static func boardID(in identifier: String) -> UUID? {
        if let id = PlannedReminder.boardID(fromIdentifier: identifier) { return id }
        guard identifier.hasPrefix(snoozePrefix) else { return nil }
        return identifier.dropFirst(snoozePrefix.count).split(separator: ".").first.flatMap { UUID(uuidString: String($0)) }
    }

    private static func content(for reminder: PlannedReminder) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = reminder.title.isEmpty ? "제목 없음" : reminder.title
        content.body = ReminderFormat.notificationBody(for: reminder)
        content.sound = .default
        content.categoryIdentifier = reminder.role == .task ? ID.taskCategory : ID.eventCategory
        content.threadIdentifier = reminder.boardID.uuidString
        content.userInfo = [ID.boardKey: reminder.boardID.uuidString]
        return content
    }

    private func registerCategories() {
        let complete = UNNotificationAction(identifier: ID.complete, title: "완료", options: [])
        let snooze = UNNotificationAction(identifier: ID.snooze, title: "\(Self.snoozeMinutes)분 뒤 다시 알림", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: ID.taskCategory, actions: [complete, snooze], intentIdentifiers: []),
            UNNotificationCategory(identifier: ID.eventCategory, actions: [snooze], intentIdentifiers: []),
        ])
    }

    // MARK: Responses

    private func handle(action: String, boardID: UUID?, title: String, body: String, category: String) async {
        guard let boardID else { return }
        switch action {
        case ID.complete:
            guard let container,
                  let task = try? BoardStore(context: container.mainContext).board(id: boardID),
                  task.role == .task, !task.isCompleted else { return }
            let store = BoardStore(context: container.mainContext)
            // Like "이것만 완료": subtasks stay open. A repeating task moves to its next occurrence.
            store.complete(task, includingSubtasks: false)
            try? store.save()
            setNeedsReschedule(after: .zero)
        case ID.snooze:
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.categoryIdentifier = category
            content.threadIdentifier = boardID.uuidString
            content.userInfo = [ID.boardKey: boardID.uuidString]
            let id = "\(Self.snoozePrefix)\(boardID.uuidString).\(Int(Date().timeIntervalSince1970))"
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(Self.snoozeMinutes * 60), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        case UNNotificationDefaultActionIdentifier:
            openRequest = boardID
            #if os(macOS)
            NSApp.activate()
            #endif
        default:
            break
        }
    }
}

extension ReminderScheduler: UNUserNotificationCenterDelegate {
    /// Alarms show as banners even while the app is open.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        let boardID = (content.userInfo["boardID"] as? String).flatMap(UUID.init(uuidString:))
            ?? Self.boardIDFromRequest(response.notification.request.identifier)
        let action = response.actionIdentifier
        let title = content.title, body = content.body, category = content.categoryIdentifier
        await handle(action: action, boardID: boardID, title: title, body: body, category: category)
    }

    nonisolated private static func boardIDFromRequest(_ identifier: String) -> UUID? {
        PlannedReminder.boardID(fromIdentifier: identifier)
    }
}
