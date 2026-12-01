import Foundation
import CoreData
import Observation

/// Watches iCloud sync events so the app can show whether sync works.
/// SwiftData syncs through NSPersistentCloudKitContainer, which posts these events.
@MainActor
@Observable
public final class SyncMonitor {
    public enum State: Equatable {
        case idle
        case syncing(String)
        case succeeded(String, Date)
        case failed(String)
    }

    public private(set) var state: State = .idle
    /// Goes up each time changes from other devices finished arriving. The app repairs the tree then.
    public private(set) var importCount = 0
    @ObservationIgnored private var observer: NSObjectProtocol?

    public init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event else { return }
            let name = Self.name(of: event.type)
            let failure = event.error?.localizedDescription
            let ended = event.endDate
            let type = event.type
            MainActor.assumeIsolated {
                if let failure {
                    self?.state = .failed("\(name): \(failure)")
                } else if let ended {
                    self?.state = .succeeded(name, ended)
                    if type == .import { self?.importCount += 1 }
                } else {
                    self?.state = .syncing(name)
                }
            }
        }
    }

    public var summary: String {
        switch state {
        case .idle: "iCloud 대기 중"
        case .syncing(let name): "\(name) 중…"
        case .succeeded(let name, let date): "\(name) 완료 · \(date.formatted(date: .omitted, time: .standard))"
        case .failed(let message): "동기화 오류 · \(message)"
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
