import Foundation
import ScreenLingoCore
import Security

/// API keys. They live in the keychain of this device and are not part of backups.
public struct SecretStore: Sendable {
    private let service = "app.screenlingo.keys"

    public init() {}

    public func key(for engine: EngineChoice) -> String {
        // The shared group first; without it, the app still finds what it saved for itself.
        for query in queries(engine) {
            var query = query
            query[kSecReturnData] = true
            var result: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data {
                return String(decoding: data, as: UTF8.self)
            }
        }
        return ""
    }

    @discardableResult
    public func setKey(_ key: String, for engine: EngineChoice) -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        for query in queries(engine) { SecItemDelete(query as CFDictionary) }
        guard !key.isEmpty else { return true }
        return queries(engine).contains { query in
            var query = query
            query[kSecValueData] = Data(key.utf8)
            // Captions keep going with the screen locked, so the key has to be readable then.
            query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
        }
    }

    private func queries(_ engine: EngineChoice) -> [[CFString: Any]] {
        let base: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: engine.rawValue,
        ]
        guard let group = SharedContainer.keychainGroup else { return [base] }
        return [base.merging([kSecAttrAccessGroup: group]) { $1 }, base]
    }
}
