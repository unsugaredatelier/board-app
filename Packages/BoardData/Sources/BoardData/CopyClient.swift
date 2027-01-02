import Foundation

/// What the board server says about the copy.
public struct CopyServerState: Codable, Equatable, Sendable {
    public var on: Bool
    /// New each time the copy is turned on: what was sent before is gone then.
    public var epoch: String?
    /// Goes up when `excluded` changes, so a device with the old choice can't send what it shouldn't.
    public var rev: Int?
    public var excluded: [String]?
    /// How many Claude sign-ins can read the copy.
    public var connections: Int?
    /// Milliseconds.
    public var lastRead: Double?
    public var asOf: Double?
    /// What the person enters in Claude.
    public var mcpURL: String?

    enum CodingKeys: String, CodingKey {
        case on, epoch, rev, excluded, connections
        case lastRead = "last_read", asOf = "as_of", mcpURL = "mcp_url"
    }

    public init(on: Bool, epoch: String? = nil, rev: Int? = nil, excluded: [String]? = nil, connections: Int? = nil,
                lastRead: Double? = nil, asOf: Double? = nil, mcpURL: String? = nil) {
        self.on = on; self.epoch = epoch; self.rev = rev; self.excluded = excluded; self.connections = connections
        self.lastRead = lastRead; self.asOf = asOf; self.mcpURL = mcpURL
    }

    public var excludedIDs: Set<UUID> { Set((excluded ?? []).compactMap(UUID.init(uuidString:))) }
}

/// The 8 digits that let Claude sign in, good for ten minutes and one sign-in.
public struct CopyPairingCode: Codable, Equatable, Sendable {
    public let code: String
    public let expires: Double

    public init(code: String, expires: Double) { self.code = code; self.expires = expires }
    public var expiry: Date { Date(timeIntervalSince1970: expires / 1000) }
}

public enum CopyError: Error, Equatable {
    case offline
    /// The server belongs to a key this device doesn't have.
    case notOwner
    case off
    /// Another device changed the settings.
    case changed
    case server(Int)
}

/// Talks to the board server with the owner key.
public struct CopyClient: Sendable {
    private let base: URL
    private let key: String
    /// Nothing sent or received is written to disk.
    private static let session = URLSession(configuration: .ephemeral)

    public init(base: URL, key: String) {
        self.base = base
        self.key = key
    }

    public static func newKey() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }

    public func state() async throws -> CopyServerState { try await decoded("state") }
    public func turnOn() async throws -> CopyServerState { try await decoded("on") }
    /// Removes the copy and signs every Claude out.
    public func turnOff() async throws -> CopyServerState { try await decoded("off") }
    public func disconnect() async throws -> CopyServerState { try await decoded("disconnect") }
    public func pair() async throws -> CopyPairingCode { try await decoded("pair") }

    public func exclude(_ ids: Set<UUID>) async throws -> CopyServerState {
        try await decoded("scope", JSONEncoder().encode(["excluded": ids.map(\.uuidString).sorted()]))
    }

    func push(_ body: Data) async throws { _ = try await send("push", body) }

    private func decoded<Answer: Decodable>(_ action: String, _ body: Data = Data("{}".utf8)) async throws -> Answer {
        let data = try await send(action, body)
        do { return try JSONDecoder().decode(Answer.self, from: data) } catch { throw CopyError.server(200) }
    }

    private func send(_ action: String, _ body: Data) async throws -> Data {
        var request = URLRequest(url: base.appending(path: "app/\(action)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let data: Data, response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw CopyError.offline
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return data
        case 401, 403: throw CopyError.notOwner
        case 409: throw CopyError.changed
        case 410: throw CopyError.off
        case let status: throw CopyError.server(status)
        }
    }
}
