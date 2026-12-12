import Foundation
import Combine
import CloudKit
import CryptoKit
import NaveeCore

/// Tells family members which phone a shared scooter is connected to (and passes the owner's name for it on).
///
/// Each phone keeps one record per scooter in Cruisr's iCloud public database. The record's `tag` is a hash of the
/// scooter's serial and owner key, and its `box` is the PresenceNote sealed with AES-GCM under a key derived from the
/// same two values, so only phones holding that scooter's key can find or read it. Records are written by this phone
/// alone (the public database's default: anyone signed in to iCloud may create, only the creator may change), and
/// family phones find each other's with a query on `tag`.
///
/// Needs, in the CloudKit Console for iCloud.com.mjcocat.naveeios: record type `CruisrPresence` with a Queryable
/// index on `tag`, deployed to Production (docs/DEVELOPMENT.md). Without iCloud it quietly does nothing.
@MainActor
final class PresenceService: ObservableObject {
    static let shared = PresenceService()

    static let recordType = "CruisrPresence"
    private static let nameKey = "presence.phoneName"
    private static let enabledKey = "presence.enabled"
    private static let installKey = "presence.installID"
    private static let sharedOutKey = "presence.sharedOut"

    /// What this phone is called in "connected to …" ("Emma's iPhone"). Set in App settings.
    @Published var phoneName: String = UserDefaults.standard.string(forKey: PresenceService.nameKey) ?? "" {
        didSet {
            UserDefaults.standard.set(phoneName, forKey: Self.nameKey)
            if let s = current { post(s, connected: true) }
        }
    }
    /// Share which phone is connected with phones the scooter is shared with (on by default).
    @Published private(set) var enabled: Bool = UserDefaults.standard.object(forKey: PresenceService.enabledKey) as? Bool ?? true
    /// Other phones, per scooter serial.
    @Published private(set) var status: [String: Presence.Status] = [:]

    private let installID: String = {
        if let id = UserDefaults.standard.string(forKey: PresenceService.installKey) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: PresenceService.installKey)
        return id
    }()
    /// The owner's scooters that are shared with someone: shared from here, or a family phone's note was seen.
    /// Only these (and scooters shared with this phone) get notes; a scooter nobody else uses needs none.
    private var sharedOut: Set<String> = Set(UserDefaults.standard.stringArray(forKey: PresenceService.sharedOutKey) ?? [])

    /// The owner shared this scooter: start posting notes for it.
    func markShared(_ serial: String) {
        guard !sharedOut.contains(serial) else { return }
        sharedOut.insert(serial)
        UserDefaults.standard.set(Array(sharedOut), forKey: Self.sharedOutKey)
        if let s = current, s.serial == serial { post(s, connected: true) }
    }

    private func isShared(_ s: SavedScooter) -> Bool { s.shared || sharedOut.contains(s.serial) }

    private lazy var db = CKContainer(identifier: CloudSync.containerID).publicCloudDatabase
    private weak var vm: ScooterViewModel?
    /// The saved scooter this phone is connected to, and since when.
    private var current: SavedScooter?
    private var connectedSince = Date()
    private var heartbeat: AnyCancellable?
    private var cancellables: Set<AnyCancellable> = []
    private var lastRefresh = Date.distantPast

    func attach(_ vm: ScooterViewModel) {
        guard self.vm == nil else { return }
        self.vm = vm
        // Connected: post it, and confirm every few minutes. Disconnected: post that.
        Publishers.CombineLatest(vm.$connectionState.map { _ in () }, vm.$readings.map(\.serial).removeDuplicates())
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in self?.connectionChanged() }
            .store(in: &cancellables)
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on {
            if let s = current { post(s, connected: true) }
            refresh(force: true)
        } else {
            status = [:]
            heartbeat = nil
            Task { await deleteMine() }
        }
    }

    /// The owner renamed a scooter: post the new name for the phones it's shared with.
    func nameChanged(_ s: SavedScooter) {
        post(s, connected: current?.serial == s.serial)
    }

    /// Read the other phones' notes for every saved scooter (at most every 20 seconds unless forced).
    func refresh(force: Bool = false) {
        guard enabled, let vm, force || Date().timeIntervalSince(lastRefresh) > 20 else { return }
        let keyed = vm.savedScooters.compactMap { s in vm.key(for: s).map { (s, $0) } }
        guard !keyed.isEmpty else { return }
        lastRefresh = Date()
        let tags = Dictionary(uniqueKeysWithValues: keyed.map { (Self.tag(serial: $0.0.serial, key: $0.1), $0) })
        let me = installID
        Task {
            let query = CKQuery(recordType: Self.recordType, predicate: NSPredicate(format: "tag IN %@", Array(tags.keys)))
            guard let found = try? await db.records(matching: query, resultsLimit: 100) else { return }
            var notes: [String: [PresenceNote]] = [:]
            for (_, result) in found.matchResults {
                guard case .success(let record) = result, let tag = record["tag"] as? String, let match = tags[tag],
                      let box = record["box"] as? Data,
                      let note = Self.open(box, serial: match.0.serial, key: match.1) else { continue }
                notes[match.0.serial, default: []].append(note)
            }
            var next: [String: Presence.Status] = [:]
            for (serial, list) in notes {
                if list.contains(where: { $0.installID != me && !$0.isOwner }) { markShared(serial) }
                if let st = Presence.status(list, me: me, now: Date()) { next[serial] = st }
                if let name = Presence.ownerScooterName(list) { vm.adoptOwnerName(serial: serial, name: name) }
            }
            status = next
        }
    }

    // MARK: Posting

    private func connectionChanged() {
        guard let vm, !vm.isDemo else { return }
        if vm.isReady, let s = vm.currentSaved {
            guard current?.serial != s.serial else { return }
            current = s
            connectedSince = Date()
            post(s, connected: true)
            heartbeat = Timer.publish(every: Presence.heartbeatEvery, on: .main, in: .common).autoconnect()
                .sink { [weak self] _ in
                    guard let self, let s = self.current else { return }
                    self.post(s, connected: true)
                }
        } else if !vm.isReady, let s = current {
            current = nil
            heartbeat = nil
            connectedSince = Date()
            post(s, connected: false)
        }
    }

    private func post(_ s: SavedScooter, connected: Bool) {
        guard enabled, isShared(s), let vm, let key = vm.key(for: s) else { return }
        let note = PresenceNote(phoneName: phoneName.trimmingCharacters(in: .whitespacesAndNewlines),
                                installID: installID, connected: connected, since: connectedSince, heartbeat: Date(),
                                isOwner: !s.shared, scooterName: s.shared ? nil : s.name)
        guard let box = Self.seal(note, serial: s.serial, key: key) else { return }
        let tag = Self.tag(serial: s.serial, key: key)
        let record = CKRecord(recordType: Self.recordType,
                              recordID: CKRecord.ID(recordName: "\(tag.prefix(32))-\(installID)"))
        record["tag"] = tag as CKRecordValue
        record["box"] = box as CKRecordValue
        let op = CKModifyRecordsOperation(recordsToSave: [record], recordIDsToDelete: nil)
        op.savePolicy = .allKeys   // overwrite this phone's own record
        op.qualityOfService = .utility
        db.add(op)
    }

    /// Sharing turned off: take this phone's notes down.
    private func deleteMine() async {
        guard let vm else { return }
        let ids = vm.savedScooters.compactMap { s in
            vm.key(for: s).map { CKRecord.ID(recordName: "\(Self.tag(serial: s.serial, key: $0).prefix(32))-\(installID)") }
        }
        guard !ids.isEmpty else { return }
        _ = try? await db.modifyRecords(saving: [], deleting: ids)
    }

    // MARK: Keys

    private static func secret(serial: String, key: OwnerKey) -> Data {
        Data(key.bytes) + Data(Session.normalizedSerial(serial).utf8)
    }

    /// The record's lookup value: only computable with the scooter's serial and key.
    static func tag(serial: String, key: OwnerKey) -> String {
        let digest = SHA256.hash(data: Data("cruisr.presence.tag.v1".utf8) + secret(serial: serial, key: key))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func boxKey(serial: String, key: OwnerKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret(serial: serial, key: key)),
                               salt: Data("cruisr.presence.box.v1".utf8), outputByteCount: 32)
    }

    static func seal(_ note: PresenceNote, serial: String, key: OwnerKey) -> Data? {
        guard let json = try? JSONEncoder().encode(note) else { return nil }
        return try? AES.GCM.seal(json, using: boxKey(serial: serial, key: key)).combined
    }

    static func open(_ box: Data, serial: String, key: OwnerKey) -> PresenceNote? {
        guard let sealed = try? AES.GCM.SealedBox(combined: box),
              let json = try? AES.GCM.open(sealed, using: boxKey(serial: serial, key: key)) else { return nil }
        return try? JSONDecoder().decode(PresenceNote.self, from: json)
    }
}
