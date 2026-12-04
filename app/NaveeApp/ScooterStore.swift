import Foundation
import Security
import NaveeCore

/// Keychain storage for keys. With iCloud sync on, items are synchronizable: iCloud Keychain carries them,
/// end-to-end encrypted, to the person's other devices. Otherwise they stay on this device and out of backups.
///
/// Deleting a synced item deletes it on every device, so turning sync off never deletes one: it writes a
/// device-only copy, and reads prefer that copy.
enum KeyKeychain {
    static var syncEnabled: Bool { UserDefaults.standard.bool(forKey: "icloud.sync") }

    private static func base(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read(service: String, account: String) -> String? {
        for sync in [kCFBooleanFalse!, kCFBooleanTrue!] {
            var q = base(service, account)
            q[kSecAttrSynchronizable as String] = sync
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
               let s = String(data: data, encoding: .utf8) { return s }
        }
        return nil
    }

    /// `sync` defaults to the iCloud sync setting.
    @discardableResult
    static func write(_ value: String, service: String, account: String, sync: Bool = syncEnabled) -> Bool {
        if sync {
            delete(service: service, account: account)                  // device copy and old synced copy
        } else {
            var q = base(service, account)
            q[kSecAttrSynchronizable as String] = kCFBooleanFalse
            SecItemDelete(q as CFDictionary)                             // leave other devices' copy alone
        }
        var add = base(service, account)
        add[kSecValueData as String] = Data(value.utf8)
        if sync {
            add[kSecAttrSynchronizable as String] = kCFBooleanTrue
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        } else {
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// Removes the key here and, if it was synced, on the other devices too.
    static func delete(service: String, account: String) {
        var q = base(service, account)
        q[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        SecItemDelete(q as CFDictionary)
    }
}

/// The owner key, in the Keychain (never in UserDefaults or a backup), synced through iCloud Keychain when
/// iCloud sync is on. Anyone with the key can control the scooter.
enum OwnerKeyStore {
    static let service = "com.mjcocat.naveeios.ownerKey"
    static let account = "owner"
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
    static func save(_ hex: String, sync: Bool = KeyKeychain.syncEnabled) -> Bool {
        guard !hex.isEmpty else { KeyKeychain.delete(service: service, account: account); return true }
        return KeyKeychain.write(hex, service: service, account: account, sync: sync)
    }

    private static func read() -> String? { KeyKeychain.read(service: service, account: account) }
}

/// Keys for scooters someone shared with this phone, one Keychain item per scooter (by serial), apart from this
/// phone's own owner key. Synced like the owner key.
enum SharedKeyStore {
    private static let service = "com.mjcocat.naveeios.sharedKey"

    static func load(serial: String) -> OwnerKey? {
        KeyKeychain.read(service: service, account: serial).flatMap { OwnerKey(hex: $0) }
    }

    @discardableResult
    static func save(_ key: OwnerKey, serial: String, sync: Bool = KeyKeychain.syncEnabled) -> Bool {
        KeyKeychain.write(key.hex, service: service, account: serial, sync: sync)
    }

    static func delete(serial: String) { KeyKeychain.delete(service: service, account: serial) }
}

/// Moves the keys into iCloud Keychain when sync is turned on, and keeps a device-only copy when it's turned off.
enum KeySync {
    static func move(toICloud: Bool) {
        let owner = OwnerKeyStore.load()
        if !owner.isEmpty { OwnerKeyStore.save(owner, sync: toICloud) }
        for s in SavedScooterStore.load() where s.shared {
            if let k = SharedKeyStore.load(serial: s.serial) { SharedKeyStore.save(k, serial: s.serial, sync: toICloud) }
        }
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
