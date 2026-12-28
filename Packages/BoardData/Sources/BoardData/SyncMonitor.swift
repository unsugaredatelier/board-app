import Foundation
import CoreData
import SwiftData
import Observation
import os

/// Watches iCloud sync events so the app can show whether sync works.
/// SwiftData syncs through NSPersistentCloudKitContainer, which posts these events.
@MainActor
@Observable
public final class SyncMonitor {
    public enum State: Equatable {
        case idle
        case syncing(String)
        case succeeded(String, Date)
        /// Sync recovers by itself (offline, iCloud busy). Shown quietly.
        case waiting(SyncIssue)
        /// Needs someone to act (sign in, free storage, deploy the schema).
        case failed(SyncIssue)
    }

    public private(set) var state: State = .idle
    /// Goes up each time changes from other devices finished arriving. The app repairs the tree then.
    public private(set) var importCount = 0

    /// Edits saved here that iCloud hasn't confirmed yet.
    public var hasUnsentChanges: Bool { lastSave > sentThrough }
    @ObservationIgnored private var lastSave = Date.distantPast
    /// Start of the latest successful upload: everything saved before it has been sent.
    @ObservationIgnored private var sentThrough = Date.distantPast
    @ObservationIgnored private var saveObserver: NSObjectProtocol?

    /// The latest problem of each kind of event. A successful import must not hide a failing
    /// export, so each kind keeps its own until that same kind succeeds.
    @ObservationIgnored private var issues: [NSPersistentCloudKitContainer.EventType: SyncIssue] = [:]
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private let log = Logger(subsystem: "com.unsugaredatelier.boardapp", category: "sync")

    public init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event else { return }
            let type = event.type
            let issue = event.error.map { SyncIssue($0) }
            let started = event.startDate
            let ended = event.endDate
            MainActor.assumeIsolated {
                self?.handle(type: type, issue: issue, started: started, ended: ended)
            }
        }
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteSave() }
        }
    }

    func handle(type: NSPersistentCloudKitContainer.EventType, issue: SyncIssue?, started: Date = Date(), ended: Date?) {
        let name = Self.name(of: type)
        if let issue {
            log.error("\(name, privacy: .public) failed: \(issue.detail, privacy: .public)")
            issues[type] = issue
        } else if let ended {
            issues[type] = nil
            if type == .import { importCount += 1 }
            if type == .export { sentThrough = max(sentThrough, started) }
            state = .succeeded(name, ended)
        } else {
            state = .syncing(name)
        }
        if let worst = issues.values.first(where: { !$0.isTransient }) {
            state = .failed(worst)
        } else if let quiet = issues.values.first {
            state = .waiting(quiet)
        } else if case .failed = state {
            state = .idle
        } else if case .waiting = state {
            state = .idle
        }
    }

    func noteSave(at date: Date = Date()) { lastSave = date }

    /// The current problem, if any, for the details sheet.
    public var issue: SyncIssue? {
        switch state {
        case .failed(let issue), .waiting(let issue): issue
        default: nil
        }
    }

    public var summary: String {
        switch state {
        case .idle: "iCloud 대기 중"
        case .syncing(let name): "\(name) 중…"
        case .succeeded(let name, let date): "\(name) 완료 · \(date.formatted(date: .omitted, time: .shortened))"
        case .waiting(let issue): issue.message
        case .failed(let issue): issue.message
        }
    }

    nonisolated private static func name(of type: NSPersistentCloudKitContainer.EventType) -> String {
        switch type {
        case .setup: "준비"
        case .import: "받기"
        case .export: "보내기"
        @unknown default: "동기화"
        }
    }
}
