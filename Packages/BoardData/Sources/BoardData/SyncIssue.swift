import Foundation
import CloudKit

/// What went wrong in an iCloud sync, in words a person can act on.
///
/// CloudKit reports most save failures as `partialFailure` (CKErrorDomain code 2), whose own
/// message says nothing ("CKErrorDomain 오류 2"). The real reason sits per record inside
/// `partialErrorsByItemID`, so this looks there first.
public struct SyncIssue: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The device isn't signed in to iCloud, or iCloud Drive is off for the app.
        case notSignedIn
        /// No connection; sync resumes by itself.
        case offline
        /// iCloud is busy or rate limiting; sync retries by itself.
        case retrying
        /// The user's iCloud storage is full.
        case storageFull
        /// The production CloudKit schema doesn't have a record type or field the app writes.
        /// Fixed in CloudKit Console, not on the device.
        case schemaMissing
        /// A record is too large (for example a very long document card).
        case tooLarge
        /// The sync zone was reset or deleted; the app sets it up again by itself.
        case zoneReset
        /// Anything else.
        case other
    }

    public var kind: Kind
    /// Short Korean message for the sidebar.
    public var message: String
    /// Technical detail (codes and CloudKit's own text), for the details sheet and logs.
    public var detail: String

    /// Sync recovers from this by itself; show it quietly, not as an error.
    public var isTransient: Bool {
        switch kind {
        case .offline, .retrying, .zoneReset: true
        default: false
        }
    }

    public init(kind: Kind, message: String, detail: String) {
        self.kind = kind
        self.message = message
        self.detail = detail
    }

    public init(_ error: Error) {
        let ckErrors = Self.cloudKitErrors(in: error)
        let detail = Self.describe(error: error, cloudKitErrors: ckErrors)
        let kind = Self.kind(of: ckErrors)
        self.init(kind: kind, message: Self.message(for: kind), detail: detail)
    }

    // MARK: - Classification

    /// Every CloudKit error that explains the failure: the per-record errors of a partial failure
    /// (without the "batch failed because another record failed" ones), or the error itself.
    static func cloudKitErrors(in error: Error) -> [CKError] {
        var result: [CKError] = []
        var seen = 0
        func visit(_ error: Error) {
            seen += 1
            guard seen < 64 else { return }
            if let ck = error as? CKError {
                if ck.code == .partialFailure, let partials = ck.partialErrorsByItemID?.values, !partials.isEmpty {
                    let real = partials.filter { ($0 as? CKError)?.code != .batchRequestFailed }
                    for item in (real.isEmpty ? Array(partials) : real) { visit(item) }
                } else {
                    result.append(ck)
                }
            }
            // NSPersistentCloudKitContainer sometimes wraps the CloudKit error in its own.
            for underlying in (error as NSError).underlyingErrors { visit(underlying) }
        }
        visit(error)
        return result
    }

    static func kind(of errors: [CKError]) -> Kind {
        guard !errors.isEmpty else { return .other }
        // The most serious reason wins: one schema error explains a whole failed batch.
        let kinds = errors.map(kind(of:))
        let order: [Kind] = [.notSignedIn, .schemaMissing, .storageFull, .tooLarge, .other, .zoneReset, .retrying, .offline]
        return order.first(where: kinds.contains) ?? .other
    }

    static func kind(of error: CKError) -> Kind {
        switch error.code {
        case .notAuthenticated, .managedAccountRestricted, .accountTemporarilyUnavailable:
            return .notSignedIn
        case .networkUnavailable, .networkFailure:
            return .offline
        case .serviceUnavailable, .requestRateLimited, .zoneBusy, .serverResponseLost,
             .serverRecordChanged, .changeTokenExpired, .operationCancelled:
            // Conflicts and expired tokens are resolved by NSPersistentCloudKitContainer itself.
            return .retrying
        case .quotaExceeded:
            return .storageFull
        case .limitExceeded, .assetFileModified:
            return .tooLarge
        case .zoneNotFound, .userDeletedZone:
            return .zoneReset
        case .unknownItem, .serverRejectedRequest, .invalidArguments:
            // In production these almost always mean the record type or a field isn't in the
            // deployed schema ("Cannot create new type …", "invalid attempt to set value type …").
            // A rejected request with no other explanation is treated the same: for this app in
            // production that has been the cause every time.
            if looksLikeSchema(error) { return .schemaMissing }
            return error.code == .serverRejectedRequest ? .schemaMissing : .other
        default:
            return .other
        }
    }

    private static func looksLikeSchema(_ error: CKError) -> Bool {
        let text = [
            error.localizedDescription,
            (error as NSError).userInfo["ServerErrorDescription"] as? String ?? "",
            (error as NSError).userInfo[NSLocalizedFailureReasonErrorKey] as? String ?? "",
        ].joined(separator: " ").lowercased()
        return ["schema", "record type", "field", "cd_"].contains(where: text.contains)
    }

    static func message(for kind: Kind) -> String {
        switch kind {
        case .notSignedIn: "iCloud에 로그인되어 있지 않아요"
        case .offline: "인터넷 연결을 기다리는 중"
        case .retrying: "iCloud가 바빠서 잠시 후 다시 시도해요"
        case .storageFull: "iCloud 저장 공간이 가득 찼어요"
        case .schemaMissing: "iCloud 저장 구조가 아직 준비되지 않았어요"
        case .tooLarge: "너무 큰 항목이 있어 올리지 못했어요"
        case .zoneReset: "iCloud 저장소를 다시 준비하는 중"
        case .other: "동기화하지 못했어요"
        }
    }

    /// What the person can do about it, for the details sheet.
    public var advice: String {
        switch kind {
        case .notSignedIn:
            "설정 › [내 이름] › iCloud에서 로그인했는지, 그리고 iCloud Drive가 켜져 있는지 확인해 주세요."
        case .offline:
            "연결되면 자동으로 이어서 동기화해요. 데이터는 이 기기에 안전하게 저장돼 있어요."
        case .retrying, .zoneReset:
            "따로 할 일은 없어요. 자동으로 다시 시도해요."
        case .storageFull:
            "설정 › [내 이름] › iCloud에서 공간을 정리하거나 늘려 주세요. 그 전까지는 이 기기에만 저장돼요."
        case .schemaMissing:
            "앱 문제가 아니라 iCloud 쪽 설정이 남아 있어요. 개발자가 CloudKit 콘솔에서 저장 구조를 운영 환경에 배포하면 고쳐져요. 그 전까지 데이터는 이 기기에 저장돼 있어요."
        case .tooLarge:
            "아주 큰 문서나 파일 카드를 나누거나 줄이면 다시 올라가요."
        case .other:
            "앱을 다시 열어 보세요. 계속되면 아래 자세한 내용을 개발자에게 보내 주세요."
        }
    }

    static func describe(error: Error, cloudKitErrors: [CKError]) -> String {
        var lines: [String] = []
        let ns = error as NSError
        lines.append("\(ns.domain) \(ns.code): \(ns.localizedDescription)")
        var counts: [String: Int] = [:]
        var order: [String] = []
        for ck in cloudKitErrors {
            let server = (ck as NSError).userInfo["ServerErrorDescription"] as? String
            let line = "CKError \(ck.code.rawValue) (\(ck.code.name))" + (server.map { ": \($0)" } ?? ": \(ck.localizedDescription)")
            if counts[line] == nil { order.append(line) }
            counts[line, default: 0] += 1
        }
        for line in order.prefix(6) {
            let count = counts[line] ?? 1
            lines.append(count > 1 ? "\(line) ×\(count)" : line)
        }
        if order.count > 6 { lines.append("… 외 \(order.count - 6)종") }
        return lines.joined(separator: "\n")
    }
}

extension CKError.Code {
    var name: String {
        switch self {
        case .internalError: "internalError"
        case .partialFailure: "partialFailure"
        case .networkUnavailable: "networkUnavailable"
        case .networkFailure: "networkFailure"
        case .badContainer: "badContainer"
        case .serviceUnavailable: "serviceUnavailable"
        case .requestRateLimited: "requestRateLimited"
        case .missingEntitlement: "missingEntitlement"
        case .notAuthenticated: "notAuthenticated"
        case .permissionFailure: "permissionFailure"
        case .unknownItem: "unknownItem"
        case .invalidArguments: "invalidArguments"
        case .serverRecordChanged: "serverRecordChanged"
        case .serverRejectedRequest: "serverRejectedRequest"
        case .assetFileNotFound: "assetFileNotFound"
        case .assetFileModified: "assetFileModified"
        case .incompatibleVersion: "incompatibleVersion"
        case .constraintViolation: "constraintViolation"
        case .operationCancelled: "operationCancelled"
        case .changeTokenExpired: "changeTokenExpired"
        case .batchRequestFailed: "batchRequestFailed"
        case .zoneBusy: "zoneBusy"
        case .badDatabase: "badDatabase"
        case .quotaExceeded: "quotaExceeded"
        case .zoneNotFound: "zoneNotFound"
        case .limitExceeded: "limitExceeded"
        case .userDeletedZone: "userDeletedZone"
        case .serverResponseLost: "serverResponseLost"
        case .accountTemporarilyUnavailable: "accountTemporarilyUnavailable"
        case .managedAccountRestricted: "managedAccountRestricted"
        default: "code\(rawValue)"
        }
    }
}
