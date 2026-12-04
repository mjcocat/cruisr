import Foundation
import CloudKit
import UIKit
import NaveeCore

/// Optional iCloud sync of rides, charge history, maintenance reminders and the saved-scooter list, through the
/// person's private CloudKit database (CKSyncEngine). Off until turned on in App settings. Owner keys don't go
/// through CloudKit: with sync on they're kept in iCloud Keychain instead (end-to-end encrypted; see KeyKeychain).
///
/// Each item is one record (CloudItem). Rides and charges go as a JSON file asset, the small items as JSON
/// bytes. A conflict takes the server's copy. The records live in one zone, "Cruisr".
final class CloudSync: NSObject, ObservableObject, CKSyncEngineDelegate, @unchecked Sendable {
    static let shared = CloudSync()
    static let containerID = "iCloud.com.mjcocat.naveeios"
    private static let enabledKey = "icloud.sync"

    enum Status: Equatable {
        case off, starting, syncing, upToDate(Date), noAccount, failed(String)
    }

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: CloudSync.enabledKey)
    @Published private(set) var status: Status = .off

    private let zoneID = CKRecordZone.ID(zoneName: "Cruisr", ownerName: CKCurrentUserDefaultName)
    private var engine: CKSyncEngine?
    private let lock = NSLock()
    private var cache = Cache()

    private weak var rides: RideStore?
    private weak var charges: ChargeRecorder?
    private weak var maintenance: MaintenanceStore?
    private weak var vm: ScooterViewModel?

    /// What's kept between launches: the engine's own state, and each record's server fields so later saves
    /// update the record instead of conflicting with it.
    private struct Cache: Codable {
        var engineState: CKSyncEngine.State.Serialization?
        var systemFields: [String: Data] = [:]
    }

    private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CloudSync", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }

    // MARK: Turning it on and off

    /// Called once the stores exist. Starts syncing if it's turned on.
    func attach(rides: RideStore, charges: ChargeRecorder, maintenance: MaintenanceStore, vm: ScooterViewModel) {
        guard self.rides == nil else { return }
        self.rides = rides; self.charges = charges; self.maintenance = maintenance; self.vm = vm
        if enabled { start(uploadEverything: false) }
    }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        KeySync.move(toICloud: on)
        if on {
            start(uploadEverything: true)
        } else {
            engine = nil
            status = .off
        }
    }

    /// Ask iCloud for changes now (Cruisr coming to the foreground, or the person pulling to refresh).
    func refresh() {
        guard let engine else { return }
        Task {
            await setStatus(.syncing)
            do {
                try await engine.fetchChanges()
                try await engine.sendChanges()
                await setStatus(.upToDate(Date()))
            } catch {
                await setStatus(.failed(Self.describe(error)))
            }
        }
    }

    private func start(uploadEverything: Bool) {
        status = .starting
        lock.lock()
        if let data = try? Data(contentsOf: Self.cacheURL), let c = try? JSONDecoder().decode(Cache.self, from: data) {
            cache = c
        }
        let state = cache.engineState
        lock.unlock()

        let container = CKContainer(identifier: Self.containerID)
        let config = CKSyncEngine.Configuration(database: container.privateCloudDatabase,
                                                stateSerialization: state, delegate: self)
        let engine = CKSyncEngine(config)
        self.engine = engine
        if state == nil {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
        }
        if uploadEverything || state == nil { queueEverything() }

        container.accountStatus { [weak self] status, _ in
            guard let self else { return }
            Task { @MainActor in
                if status == .available { self.refresh() } else { self.status = .noAccount }
            }
        }
    }

    /// Queue every local item for upload (sync just turned on, or a new iCloud account).
    private func queueEverything() {
        var items: [CloudItem] = []
        items += Self.rideIDs().map(CloudItem.ride)
        items += Self.chargeIDs().map(CloudItem.charge)
        items += MaintenanceStore.storedReminders().map { CloudItem.reminder($0.id) }
        items += SavedScooterStore.load().filter { !$0.serial.isEmpty }.map { CloudItem.scooter($0.serial) }
        queue(saved: items, deleted: [])
    }

    // MARK: Local changes (called by the stores)

    func saved(_ item: CloudItem) { queue(saved: [item], deleted: []) }
    func deleted(_ item: CloudItem) { queue(saved: [], deleted: [item]) }

    func scootersChanged(from old: [SavedScooter], to new: [SavedScooter]) {
        let c = SavedScooter.cloudChanges(from: old, to: new)
        queue(saved: c.saved.map(CloudItem.scooter), deleted: c.removed.map(CloudItem.scooter))
    }

    private func queue(saved: [CloudItem], deleted: [CloudItem]) {
        guard let engine, !(saved.isEmpty && deleted.isEmpty) else { return }
        let changes: [CKSyncEngine.PendingRecordZoneChange] =
            saved.map { .saveRecord(recordID($0)) } + deleted.map { .deleteRecord(recordID($0)) }
        engine.state.add(pendingRecordZoneChanges: changes)
    }

    private func recordID(_ item: CloudItem) -> CKRecord.ID { CKRecord.ID(recordName: item.recordName, zoneID: zoneID) }

    // MARK: CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let e):
            lock.lock(); cache.engineState = e.stateSerialization; lock.unlock()
            persist()

        case .accountChange(let e):
            switch e.changeType {
            case .signIn:
                queueEverything()
                await setStatus(.syncing)
            case .signOut, .switchAccounts:
                // Keep everything on this phone; just forget what belonged to the other account's records.
                lock.lock(); cache = Cache(); lock.unlock()
                persist()
                engine = nil
                await setStatus(.noAccount)
                if case .switchAccounts = e.changeType { await MainActor.run { self.start(uploadEverything: true) } }
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let e):
            // Our zone was deleted (for example from iCloud settings): make it again and upload everything.
            if e.deletions.contains(where: { $0.zoneID == zoneID }) {
                lock.lock(); cache.systemFields = [:]; lock.unlock()
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
                queueEverything()
            }

        case .fetchedRecordZoneChanges(let e):
            for m in e.modifications { await apply(m.record) }
            for d in e.deletions {
                remember(nil, for: d.recordID)
                if let item = CloudItem(recordName: d.recordID.recordName) { await applyDeletion(item) }
            }

        case .sentRecordZoneChanges(let e):
            for r in e.savedRecords { remember(r, for: r.recordID) }
            for id in e.deletedRecordIDs { remember(nil, for: id) }
            for f in e.failedRecordSaves {
                let id = f.record.recordID
                switch f.error.code {
                case .serverRecordChanged:
                    // Someone else changed it first: take theirs.
                    if let server = f.error.serverRecord { remember(server, for: id); await apply(server) }
                case .zoneNotFound:
                    syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
                    syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])
                case .unknownItem:
                    // Our saved server fields point at a record that's gone: send it as new.
                    remember(nil, for: id)
                    syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])
                case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy,
                     .notAuthenticated, .operationCancelled:
                    break   // the engine retries these by itself
                default:
                    await setStatus(.failed(Self.describe(f.error)))
                }
            }
            if e.failedRecordSaves.isEmpty { await setStatus(.upToDate(Date())) }

        case .didFetchChanges, .didSendChanges:
            if case .syncing = status { await setStatus(.upToDate(Date())) }

        default:
            break
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                   syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { [weak self] id in
            self?.record(for: id)
        }
    }

    // MARK: Building records

    /// The record to send for a pending save, or nil when the item no longer exists here (the save is dropped).
    private func record(for id: CKRecord.ID) -> CKRecord? {
        guard let item = CloudItem(recordName: id.recordName) else { return nil }
        let record = cachedRecord(id) ?? CKRecord(recordType: item.recordType, recordID: id)
        record["v"] = 1
        switch item {
        case .ride(let rideID):
            let url = Self.rideURL(rideID)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            record["file"] = CKAsset(fileURL: url)
        case .charge(let chargeID):
            let url = Self.chargeURL(chargeID)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            record["file"] = CKAsset(fileURL: url)
        case .reminder(let uuid):
            guard let r = MaintenanceStore.storedReminders().first(where: { $0.id == uuid }),
                  let data = try? JSONEncoder().encode(r) else { return nil }
            record["json"] = data
        case .scooter(let serial):
            guard let s = SavedScooterStore.load().first(where: { $0.serial == serial }),
                  let data = try? JSONEncoder().encode(s.forCloud) else { return nil }
            record["json"] = data
        }
        return record
    }

    private func cachedRecord(_ id: CKRecord.ID) -> CKRecord? {
        lock.lock(); let data = cache.systemFields[id.recordName]; lock.unlock()
        guard let data, let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    private func remember(_ record: CKRecord?, for id: CKRecord.ID) {
        var data: Data?
        if let record {
            let coder = NSKeyedArchiver(requiringSecureCoding: true)
            record.encodeSystemFields(with: coder)
            coder.finishEncoding()
            data = coder.encodedData
        }
        lock.lock(); cache.systemFields[id.recordName] = data; lock.unlock()
        persist()
    }

    private func persist() {
        lock.lock(); let c = cache; lock.unlock()
        if let data = try? JSONEncoder().encode(c) { try? data.write(to: Self.cacheURL, options: .atomic) }
    }

    // MARK: Applying what arrives

    private func apply(_ record: CKRecord) async {
        remember(record, for: record.recordID)
        guard let item = CloudItem(recordName: record.recordID.recordName) else { return }
        let decoder = JSONDecoder()
        let fileData = (record["file"] as? CKAsset)?.fileURL.flatMap { try? Data(contentsOf: $0) }
        let jsonData = record["json"] as? Data
        await MainActor.run {
            switch item {
            case .ride:
                if let d = fileData, let t = try? decoder.decode(RideTrack.self, from: d) { rides?.save(t, fromCloud: true) }
            case .charge:
                if let d = fileData, let c = try? decoder.decode(ChargeSession.self, from: d) { charges?.applyFromCloud(c) }
            case .reminder:
                if let d = jsonData, let r = try? decoder.decode(MaintenanceReminder.self, from: d) { maintenance?.applyFromCloud(r) }
            case .scooter:
                if let d = jsonData, let s = try? decoder.decode(SavedScooter.self, from: d) { vm?.applyScooterFromCloud(s) }
            }
        }
    }

    private func applyDeletion(_ item: CloudItem) async {
        await MainActor.run {
            switch item {
            case .ride(let id): rides?.delete(id, fromCloud: true)
            case .charge(let id): charges?.delete(id, fromCloud: true)
            case .reminder(let id): maintenance?.delete(id, fromCloud: true)
            case .scooter(let serial): vm?.removeScooterFromCloud(serial: serial)
            }
        }
    }

    @MainActor private func setStatusOnMain(_ s: Status) { if enabled { status = s } }
    private func setStatus(_ s: Status) async { await setStatusOnMain(s) }

    // MARK: Where the stores keep their files

    private static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static func rideURL(_ id: String) -> URL { docs.appendingPathComponent("Rides/\(id).json") }
    static func chargeURL(_ id: String) -> URL { docs.appendingPathComponent("Charges/\(id).json") }

    private static func ids(in folder: String) -> [String] {
        let dir = docs.appendingPathComponent(folder, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .filter { !["index", "current"].contains($0) }
    }
    static func rideIDs() -> [String] { ids(in: "Rides") }
    static func chargeIDs() -> [String] { ids(in: "Charges") }

    private static func describe(_ error: Error) -> String {
        if let ck = error as? CKError {
            switch ck.code {
            case .quotaExceeded: return String(localized: "Your iCloud storage is full.")
            case .notAuthenticated: return String(localized: "Sign in to iCloud in Settings to sync.")
            case .networkFailure, .networkUnavailable: return String(localized: "No internet connection.")
            default: break
            }
        }
        return error.localizedDescription
    }
}
