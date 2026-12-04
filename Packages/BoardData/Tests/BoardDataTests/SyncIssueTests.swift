import XCTest
import CloudKit
import CoreData
@testable import BoardData

final class SyncIssueTests: XCTestCase {
    private func partial(_ errors: [CKError]) -> CKError {
        var byID: [AnyHashable: Error] = [:]
        for (index, error) in errors.enumerated() {
            byID[CKRecord.ID(recordName: "r\(index)")] = error
        }
        return CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: byID])
    }

    func testPartialFailureLooksInsideForMissingSchema() {
        let schema = CKError(.serverRejectedRequest, userInfo: [
            "ServerErrorDescription": "Cannot create new type CD_Board in production schema",
        ])
        let issue = SyncIssue(partial([schema, CKError(.batchRequestFailed), CKError(.batchRequestFailed)]))
        XCTAssertEqual(issue.kind, .schemaMissing)
        XCTAssertFalse(issue.isTransient)
        XCTAssertTrue(issue.detail.contains("CD_Board"), issue.detail)
        XCTAssertFalse(issue.detail.contains("batchRequestFailed"), issue.detail)
        XCTAssertFalse(issue.message.contains("오류 2"))
    }

    func testOfflineIsTransient() {
        let issue = SyncIssue(CKError(.networkUnavailable))
        XCTAssertEqual(issue.kind, .offline)
        XCTAssertTrue(issue.isTransient)
    }

    func testConflictsAreLeftToTheContainer() {
        let issue = SyncIssue(partial([CKError(.serverRecordChanged), CKError(.batchRequestFailed)]))
        XCTAssertEqual(issue.kind, .retrying)
        XCTAssertTrue(issue.isTransient)
    }

    func testWorstReasonWins() {
        let issue = SyncIssue(partial([CKError(.zoneBusy), CKError(.quotaExceeded)]))
        XCTAssertEqual(issue.kind, .storageFull)
    }

    func testWrappedCloudKitErrorIsFound() {
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: 134_400, userInfo: [
            NSUnderlyingErrorKey: CKError(.notAuthenticated),
        ])
        XCTAssertEqual(SyncIssue(wrapped).kind, .notSignedIn)
    }

    func testUnknownErrorStillReadable() {
        let issue = SyncIssue(NSError(domain: "Other", code: 7))
        XCTAssertEqual(issue.kind, .other)
        XCTAssertTrue(issue.detail.contains("Other 7"), issue.detail)
    }

    @MainActor
    func testSuccessfulImportDoesNotHideFailingExport() {
        let monitor = SyncMonitor()
        let failure = SyncIssue(partial([CKError(.serverRejectedRequest)]))
        monitor.handle(type: .export, issue: failure, ended: Date())
        monitor.handle(type: .import, issue: nil, ended: Date())
        XCTAssertEqual(monitor.state, .failed(failure))
        monitor.handle(type: .export, issue: nil, ended: Date())
        if case .succeeded = monitor.state {} else { XCTFail("\(monitor.state)") }
    }
}
