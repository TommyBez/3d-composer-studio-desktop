import Foundation
import Security

package enum Credentials {
    private static let service = "studio.orbita.ai-gateway"
    private static let name = "AI_GATEWAY_API_KEY"
    private static var record: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: name,
        ]
    }
    private static func isKey(_ text: String) -> Bool {
        !text.isEmpty && text.count < 1024 && !text.contains(where: \.isWhitespace)
    }
    package static var local: String? {
        if let key = ProcessInfo.processInfo.environment[name], !key.isEmpty { return key }
        // Never consult the working directory or a user-opened project's directory.
        let folder: URL
        if Assets.inApplication {
            let dist = Bundle.main.bundleURL.deletingLastPathComponent()
            guard dist.lastPathComponent == "dist" else { return nil }
            folder = dist.deletingLastPathComponent()
        } else {
            folder = Assets.folder.deletingLastPathComponent()
        }
        let url = folder.appendingPathComponent(".env.local")
        guard let raw = try? String(contentsOf: url, encoding: .utf8), raw.utf8.count < 65536 else { return nil }
        for row in raw.components(separatedBy: .newlines) {
            let parts = row.split(separator: "=", maxSplits: 1)
            if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces) == name {
                let key = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \"'\t\r\n"))
                if isKey(key) { return key }
            }
        }
        return nil
    }
    package static func resolve() throws -> String {
        if let key = local { return key }
        var query = record
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
            let data = item as? Data, let key = String(data: data, encoding: .utf8)
        {
            return key
        }
        throw StudioError.message("Add your AI Gateway key in Settings to use the composer.")
    }
    package static func store(_ value: String) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isKey(key) else {
            throw StudioError.message("Check the AI Gateway key.")
        }
        let attributes: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        var result = SecItemUpdate(record as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            var item = record
            item[kSecValueData as String] = Data(key.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            result = SecItemAdd(item as CFDictionary, nil)
        }
        if result != errSecSuccess { throw StudioError.message("The key could not be saved to Keychain.") }
    }
    package static func forget() throws {
        let result = SecItemDelete(record as CFDictionary)
        if result != errSecSuccess && result != errSecItemNotFound {
            throw StudioError.message("The key could not be removed from Keychain.")
        }
    }
}
