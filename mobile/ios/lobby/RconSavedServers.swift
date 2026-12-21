import Foundation
import Security

struct RconSavedServer: Codable, Identifiable, Hashable {
    let alias: String
    let address: String
    let username: String
    var id: String { address }

    init(alias: String, address: String, username: String = "") {
        self.alias = alias
        self.address = address
        self.username = username
    }

    private enum CodingKeys: String, CodingKey {
        case alias, address, username
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        alias = try container.decode(String.self, forKey: .alias)
        address = try container.decode(String.self, forKey: .address)
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
    }
}

enum RconSavedServerStore {
    private static let defaultsKey = "rconSavedServers"
    private static let service = "org.ddnet.mobile.rcon"

    static func load() -> [RconSavedServer] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let items = try? JSONDecoder().decode([RconSavedServer].self, from: data) else { return [] }
        return items
    }

    static func save(_ servers: [RconSavedServer]) {
        if let data = try? JSONEncoder().encode(servers) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    static func savePassword(_ password: String, address: String, persist: Bool = true) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: address,
        ]
        SecItemDelete(query as CFDictionary)
        guard persist, !password.isEmpty, let data = password.data(using: .utf8) else { return }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func password(address: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: address,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else { return "" }
        return value
    }

    static func deletePassword(address: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: address,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
