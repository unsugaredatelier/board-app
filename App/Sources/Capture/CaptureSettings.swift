import Foundation
import Security
import BoardCore

/// Which model sorts. The price is per one million tokens read / written.
enum CaptureModelChoice: String, CaseIterable, Identifiable {
    case sol = "gpt-6.2-sol"
    case luna = "gpt-6-luna"

    var id: String { rawValue }
    var name: String {
        switch self {
        case .sol: "GPT-6.2 Sol"
        case .luna: "GPT-6 Luna (저렴)"
        }
    }
}

/// What "등록" remembers. The key is in the keychain; the rest stays on this device.
@MainActor @Observable
final class CaptureSettings {
    static let shared = CaptureSettings()

    var model: CaptureModelChoice { didSet { defaults.set(model.rawValue, forKey: "capture.model") } }
    /// "냉장 = 매장 냉장고": what the person's own words mean.
    var hints: String { didSet { defaults.set(hints, forKey: "capture.hints") } }
    /// Text typed and not saved as items yet, so nothing is lost when the app closes.
    @ObservationIgnored var draft: String { didSet { defaults.set(draft, forKey: "capture.draft") } }
    private(set) var hasKey = false
    @ObservationIgnored private(set) var corrections: [CaptureContext.Correction]
    @ObservationIgnored private let defaults = UserDefaults.standard

    private init() {
        model = defaults.string(forKey: "capture.model").flatMap(CaptureModelChoice.init) ?? .sol
        hints = defaults.string(forKey: "capture.hints") ?? ""
        draft = defaults.string(forKey: "capture.draft") ?? ""
        corrections = defaults.data(forKey: "capture.corrections")
            .flatMap { try? JSONDecoder().decode([CaptureContext.Correction].self, from: $0) } ?? []
        refreshKey()
    }

    /// The key can also arrive from another device through iCloud Keychain.
    func refreshKey() { hasKey = CaptureClient.isScripted || CaptureKey.read() != nil }

    func setKey(_ key: String) throws {
        try CaptureKey.write(key)
        refreshKey()
    }

    /// The latest choices only: older ones say less about how things are sorted now.
    func remember(_ new: [CaptureContext.Correction]) {
        guard !new.isEmpty else { return }
        corrections = Array((corrections + new).suffix(20))
        defaults.set(try? JSONEncoder().encode(corrections), forKey: "capture.corrections")
    }
}

/// The API key, only ever in the keychain. iCloud Keychain carries it to the person's other devices.
enum CaptureKey {
    struct Failure: Error { let status: OSStatus }

    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "capture.openai",
         kSecAttrAccount as String: "api-key",
         kSecAttrSynchronizable as String: true,
         kSecUseDataProtectionKeychain as String: true]
    }

    static func read() -> String? {
        var query = item
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// An empty key removes it, on every device.
    static func write(_ key: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            let status = SecItemDelete(item as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
            return
        }
        let value = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item.merging(value) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
