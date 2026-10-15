import Foundation
import Security

final class OpenRouterKeyStore {
    private let service = Bundle.main.bundleIdentifier ?? "RadioDJ"
    private let account = "openrouter-api-key"

    func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }

    func loadDebugDefault() -> String? {
        #if DEBUG
        guard let value = Bundle.main.object(forInfoDictionaryKey: "OpenRouterDefaultAPIKey") as? String else {
            return nil
        }

        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty,
              !trimmedValue.hasPrefix("$(") else {
            return nil
        }
        return trimmedValue
        #else
        return nil
        #endif
    }

    func save(_ apiKey: String) throws {
        guard let data = apiKey.data(using: .utf8) else {
            throw KeyStoreError.encodingFailed
        }

        let updateStatus = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )

        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeyStoreError.securityStatus(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw KeyStoreError.securityStatus(updateStatus)
        }
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeyStoreError.securityStatus(status)
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
    }
}

private enum KeyStoreError: LocalizedError {
    case encodingFailed
    case securityStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .encodingFailed:
            "The API key could not be encoded."
        case .securityStatus(let status):
            SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)."
        }
    }
}
