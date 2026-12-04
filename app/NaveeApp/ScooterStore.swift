import Foundation
import Security
import NaveeCore

/// The owner key, kept in the Keychain on this device only (never in UserDefaults or a backup), as Volt's iOS
/// port does. Anyone with the key can control the scooter.
enum OwnerKeyStore {
    private static let service = "com.mjcocat.naveeios.ownerKey"
    private static let account = "owner"
    private static let legacyDefaultsKey = "ownerKeyHex"

    /// The saved key, moving an older copy out of UserDefaults the first time.
    static func load() -> String {
        if let legacy = UserDefaults.standard.string(forKey: legacyDefaultsKey) {
            if !legacy.isEmpty, read() == nil { _ = save(legacy) }
            if read() != nil || legacy.isEmpty { UserDefaults.standard.removeObject(forKey: legacyDefaultsKey) }
        }
        return read() ?? ""
    }

    @discardableResult
    static func save(_ hex: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard !hex.isEmpty else { return true }
        var add = base
        add[kSecValueData as String] = Data(hex.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    private static func read() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Keys for scooters someone shared with this phone, one Keychain item per scooter (by serial), apart from this
/// phone's own owner key. Same protection: this device only, never backed up.
enum SharedKeyStore {
    private static let service = "com.mjcocat.naveeios.sharedKey"

    static func load(serial: String) -> OwnerKey? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: serial,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let hex = String(data: data, encoding: .utf8) else { return nil }
        return OwnerKey(hex: hex)
    }

    @discardableResult
    static func save(_ key: OwnerKey, serial: String) -> Bool {
        delete(serial: serial)
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                  kSecAttrService as String: service,
                                  kSecAttrAccount as String: serial,
                                  kSecValueData as String: Data(key.hex.utf8),
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func delete(serial: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: service,
                       kSecAttrAccount as String: serial] as CFDictionary)
    }
}

/// Scooters this phone has connected to, so the key only ever goes to them (or to one the person confirms).
/// Holds identifiers, addresses and serials: no key.
enum SavedScooterStore {
    private static let defaultsKey = "savedScooters.v1"

    static func load() -> [SavedScooter] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let list = try? JSONDecoder().decode([SavedScooter].self, from: data) else { return [] }
        return list
    }

    /// `fromCloud`: the change came from iCloud, so it isn't sent back.
    static func save(_ list: [SavedScooter], fromCloud: Bool = false) {
        let old = fromCloud ? [] : load()
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: defaultsKey) }
        if !fromCloud { CloudSync.shared.scootersChanged(from: old, to: list) }
    }
}
