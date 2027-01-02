import Foundation

/// Keeps the server's copy the same as the boards on this device. It sends what changed here since
/// it last sent, and never what merely differs from the server: this device may be the one that is behind.
@MainActor
public final class CopySync {
    /// What this device sent, by record.
    struct Ledger: Codable, Equatable {
        struct Entry: Codable, Equatable {
            var hash: String
            var updated: Int
        }
        /// Names this device to the server. Kept here, out of backups: a phone set up from a backup
        /// is another device.
        var device = UUID().uuidString
        var epoch = ""
        var rev = 0
        var sent: [String: Entry] = [:]
    }

    private let store: BoardStore
    private let client: CopyClient
    private let ledgerURL: URL
    private(set) var ledger: Ledger

    /// A request stays well under what the server reads in the time it gets.
    private static let batchBytes = 200_000
    private static let batchRecords = 200

    public init(store: BoardStore, client: CopyClient, ledgerURL: URL) {
        self.store = store
        self.client = client
        self.ledgerURL = ledgerURL
        ledger = (try? Data(contentsOf: ledgerURL)).flatMap { try? JSONDecoder().decode(Ledger.self, from: $0) } ?? Ledger()
    }

    /// Brings the copy up to date. Returns the server's state, which may say that the copy is off.
    @discardableResult
    public func run(now: Date = Date(), timeZone: TimeZone = .current) async throws -> CopyServerState {
        var tries = 0
        while true {
            let state = try await client.state()
            guard state.on, let epoch = state.epoch else { return state }
            do {
                try await send(epoch: epoch, rev: state.rev ?? 0, excluded: state.excludedIDs, now: now, timeZone: timeZone)
                return state
            } catch CopyError.changed where tries < 2 {
                tries += 1
            }
        }
    }

    private func send(epoch: String, rev: Int, excluded: Set<UUID>, now: Date, timeZone: TimeZone) async throws {
        // No boards at all means that iCloud hasn't brought them yet, or the account was switched
        // off here. Neither may empty the copy.
        guard try !store.allBoards().isEmpty else {
            if !ledger.sent.isEmpty { ledger.sent = [:]; try saveLedger() }
            return
        }
        if ledger.epoch != epoch { ledger = Ledger(device: ledger.device, epoch: epoch, rev: rev) }
        let records = try BoardCopy(store: store, excluded: excluded, now: now, timeZone: timeZone).records()
        let head: [String: Any] = ["epoch": epoch, "rev": rev, "device": ledger.device]

        func push(put: [BoardCopy.Record] = [], delete: [(id: String, updated: Int)] = [], complete: Bool = false) async throws {
            var fields = head
            if !delete.isEmpty { fields["del"] = delete.map { ["id": $0.id, "updated": $0.updated] as [String: Any] } }
            if complete { fields["complete"] = true }
            var body = try JSONSerialization.data(withJSONObject: fields)
            if !put.isEmpty {
                // The records are JSON already.
                body.removeLast()
                body.append(Data(",\"put\":[".utf8))
                for (index, record) in put.enumerated() {
                    if index > 0 { body.append(Data(",".utf8)) }
                    body.append(record.json)
                }
                body.append(Data("]}".utf8))
            }
            try await client.push(body)
            for record in put { ledger.sent[record.id] = .init(hash: record.hash, updated: record.updated) }
            for record in delete { ledger.sent[record.id] = nil }
            // Saved per request: an upload that is cut off goes on from there.
            if !put.isEmpty || !delete.isEmpty { try saveLedger() }
        }

        // Gone first: a board that is kept out from now on shouldn't wait for the rest.
        let present = Set(records.map(\.id))
        let gone = ledger.sent.filter { !present.contains($0.key) }.map { (id: $0.key, updated: $0.value.updated) }
        for start in stride(from: 0, to: gone.count, by: Self.batchRecords) {
            try await push(delete: Array(gone[start..<min(start + Self.batchRecords, gone.count)]))
        }
        // The choice of what to send changed, maybe more than once: other devices may have removed
        // what this one thinks is there. Send everything again.
        if ledger.rev != rev {
            for id in ledger.sent.keys { ledger.sent[id]?.hash = "" }
            ledger.rev = rev
        }
        var batch: [BoardCopy.Record] = [], bytes = 0
        for record in records where ledger.sent[record.id]?.hash != record.hash {
            if !batch.isEmpty, batch.count >= Self.batchRecords || bytes + record.json.count > Self.batchBytes {
                try await push(put: batch)
                batch = []
                bytes = 0
            }
            batch.append(record)
            bytes += record.json.count
        }
        try await push(put: batch, complete: true)
    }

    private func saveLedger() throws {
        try FileManager.default.createDirectory(at: ledgerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(ledger).write(to: ledgerURL, options: .atomic)
        var url = ledgerURL, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
