#if os(macOS)
import Foundation
import Network
import Security
import SwiftData
import BoardData

/// Lets the Claude app on this Mac use the boards. It answers only on this Mac (127.0.0.1) and only
/// calls that carry the connection code. The extension in `connector/` turns Claude's tool calls into them:
///
///     POST /call   Authorization: Bearer <code>   {"tool": "list_tasks", "arguments": {}}
///     → {"result": {…}} or {"error": "…"}
@MainActor @Observable
final class ClaudeConnector {
    static let shared = ClaudeConnector()
    /// Also written in `connector/server/index.js`.
    static let port: UInt16 = 47825

    enum State: Equatable { case off, starting, ready, failed(String) }

    private(set) var state = State.off
    private(set) var code: String?
    /// When Claude last used a tool, since the app opened.
    private(set) var lastUsed: Date?

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let onKey = "connector.on"

    /// `-connectorTestCode abc` with demo data: the connection is on, with that code (CI).
    static var isTest: Bool { testCode != nil }
    private static var testCode: String? {
        #if DEBUG
        return DemoData.isEnabled ? UserDefaults.standard.string(forKey: "connectorTestCode") : nil
        #else
        return nil
        #endif
    }

    /// At launch: goes on if it was left on.
    func start(container: ModelContainer) {
        self.container = container
        if let test = Self.testCode {
            code = test
            listen()
        } else if defaults.bool(forKey: Self.onKey) {
            turnOn()
        }
    }

    func turnOn() {
        guard container != nil else { return }
        do {
            if code == nil { code = try ConnectorCode.read() ?? ConnectorCode.renew() }
            defaults.set(true, forKey: Self.onKey)
            listen()
        } catch {
            state = .failed("연결 코드를 키체인에 저장하지 못했어요.")
        }
    }

    func turnOff() {
        defaults.set(false, forKey: Self.onKey)
        listener?.cancel()
        listener = nil
        state = .off
    }

    /// The old code stops working at once.
    func renewCode() {
        do { code = try ConnectorCode.renew() }
        catch { state = .failed("새 연결 코드를 키체인에 저장하지 못했어요.") }
    }

    // MARK: Listening

    private func listen() {
        listener?.cancel()
        state = .starting
        let parameters = NWParameters.tcp
        // Loopback only: other devices on the network can't reach it.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: Self.port)!)
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self, weak listener] update in
                MainActor.assumeIsolated {
                    guard let self, let listener, listener === self.listener else { return }
                    switch update {
                    case .ready: self.state = .ready
                    case .failed(let error), .waiting(let error): self.state = .failed("연결을 열지 못했어요. (\(error.localizedDescription))")
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { connection in
                MainActor.assumeIsolated {
                    connection.start(queue: .main)
                    ClaudeConnector.shared.receive(on: connection, buffer: Data())
                    // Whoever connects and says nothing is let go.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { connection.cancel() }
                }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            state = .failed("연결을 열지 못했어요. (\(error.localizedDescription))")
        }
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
            MainActor.assumeIsolated {
                let buffer = buffer + (data ?? Data())
                switch ConnectorRequest.parse(buffer) {
                case .request(let request): self.send(self.answer(request), on: connection)
                case .invalid(let status): self.send((status, ["error": "Bad request."]), on: connection)
                case .incomplete:
                    if isComplete || error != nil { connection.cancel() } else { self.receive(on: connection, buffer: buffer) }
                }
            }
        }
    }

    private func answer(_ request: ConnectorRequest) -> (Int, [String: Any]) {
        // A web page can also send requests to this Mac. Browsers always name the page they come from.
        guard request.headers["origin"] == nil, request.headers["host"] == "127.0.0.1:\(Self.port)" else {
            return (403, ["error": "Only the Claude extension can use this."])
        }
        guard let code, let given = request.headers["authorization"], Self.isSame(given, "Bearer " + code) else {
            return (401, ["error": "The connection code is wrong."])
        }
        guard request.method == "POST", request.path == "/call",
              let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any], let tool = body["tool"] as? String else {
            return (400, ["error": "Bad request."])
        }
        guard let container else { return (503, ["error": "The boards are not open."]) }
        lastUsed = Date()
        do {
            let tools = BoardTools(store: BoardStore(context: container.mainContext))
            return (200, ["result": try tools.call(tool, body["arguments"] as? [String: Any] ?? [:])])
        } catch let failure as BoardTools.Failure {
            return (200, ["error": failure.message])
        } catch {
            // The change is still in the open boards; the app keeps trying to save it and says so.
            SaveStatus.shared.report(error)
            return (200, ["error": "The board app could not finish this: \(error.localizedDescription) Check in the app before trying again."])
        }
    }

    private func send(_ answer: (status: Int, body: [String: Any]), on connection: NWConnection) {
        let body = (try? JSONSerialization.data(withJSONObject: answer.body, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        let head = "HTTP/1.1 \(answer.status) \(HTTPURLResponse.localizedString(forStatusCode: answer.status))\r\n"
            + "Content-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }

    /// Takes the same time wherever the texts differ.
    private static func isSame(_ a: String, _ b: String) -> Bool {
        let a = Array(a.utf8), b = Array(b.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// The little HTTP the extension speaks: one request with a length per connection.
struct ConnectorRequest {
    enum Parsed { case request(ConnectorRequest), incomplete, invalid(Int) }

    let method: String
    let path: String
    /// Names in lower case.
    let headers: [String: String]
    let body: Data

    private static let maxHead = 16_384
    private static let maxBody = 2_000_000

    static func parse(_ data: Data) -> Parsed {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > maxHead ? .invalid(431) : .incomplete }
        guard let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid(400) }
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3 else { return .invalid(400) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .invalid(400) }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard let length = Int(headers["content-length"] ?? "0"), length >= 0 else { return .invalid(400) }
        guard length <= maxBody else { return .invalid(413) }
        let body = data[end.upperBound...]
        guard body.count >= length else { return .incomplete }
        return .request(ConnectorRequest(method: String(first[0]), path: String(first[1]), headers: headers, body: Data(body.prefix(length))))
    }
}

/// The connection code, in this Mac's keychain only.
private enum ConnectorCode {
    struct Failure: Error { let status: OSStatus }

    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "claude.connector",
         kSecAttrAccount as String: "code",
         kSecUseDataProtectionKeychain as String: true]
    }

    static func read() throws -> String? {
        var query = item
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func renew() throws -> String {
        let code = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        let value = [kSecValueData as String: Data(code.utf8)]
        var status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            // Readable while the screen is locked, so Claude can go on working.
            let add = item.merging(value) { $1 }.merging([kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return code
    }
}
#endif
