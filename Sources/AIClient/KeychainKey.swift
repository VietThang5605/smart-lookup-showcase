import Foundation
import Security

/// One provider's API key. It lives only in the macOS Keychain and is never logged.
public struct KeychainKey: Sendable {
    private let account: String

    public init(_ provider: Provider) { account = provider.rawValue }

    private static let service = "local.smartlookup.app.api-key"

    public struct Failure: LocalizedError {
        let status: OSStatus
        public var errorDescription: String? {
            "The Keychain refused: \(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")"
        }
    }

    /// Nil when no key is stored.
    public func read() throws -> String? {
        var query = item
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
        return String(data: data, encoding: .utf8)
    }

    /// Asks only whether there is a key, without reading it.
    public var isStored: Bool { SecItemCopyMatching(item as CFDictionary, nil) == errSecSuccess }

    public func save(_ key: String) throws {
        let value = [kSecValueData: Data(key.utf8)]
        var status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item.merging(value) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: account]
    }
}
