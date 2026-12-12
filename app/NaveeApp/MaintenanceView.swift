import SwiftUI
import UIKit
import Combine
import UserNotifications
import NaveeCore

/// Maintenance reminders per scooter: after a distance on its odometer, after a time, or whichever comes first.
/// Time reminders are scheduled as local notifications; distance reminders notify when Cruisr sees the odometer
/// pass the mark (it can only see that while connected).
final class MaintenanceStore: ObservableObject {
    @Published private(set) var reminders: [MaintenanceReminder] = []
    private static let defaultsKey = "maintenance.v1"
    private static let notifyKey = "maintenance.notify"

    /// Whether Cruisr sends a notification when a check comes due (on by default).
    @Published private(set) var notify: Bool = UserDefaults.standard.object(forKey: MaintenanceStore.notifyKey) as? Bool ?? true

    /// Turning it on asks iOS for permission if it hasn't been asked yet, and schedules every reminder's notice;
    /// turning it off removes the pending ones.
    func setNotify(_ on: Bool) {
        notify = on
        UserDefaults.standard.set(on, forKey: Self.notifyKey)
        if on {
            requestPermission()
            reminders.forEach(schedule)
        } else {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: reminders.map { noticeID($0.id) })
        }
    }
    private weak var vm: ScooterViewModel?
    private var cancellables = Set<AnyCancellable>()

    init() { reminders = Self.storedReminders() }

    /// The saved reminders, read straight from storage (iCloud sync reads them off the main thread).
    static func storedReminders() -> [MaintenanceReminder] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let list = try? JSONDecoder().decode([MaintenanceReminder].self, from: data) else { return [] }
        return list
    }

    func attach(_ vm: ScooterViewModel) {
        guard self.vm == nil else { return }
        self.vm = vm
        vm.$readings.receive(on: RunLoop.main).sink { [weak self] r in self?.update(r) }.store(in: &cancellables)
    }

    func reminders(for serial: String) -> [MaintenanceReminder] { reminders.filter { $0.serial == serial } }

    func dueCount(for serial: String, odometerKm: Double?) -> Int {
        reminders(for: serial).filter { $0.status(odometerKm: odometerKm, now: Date()).isDue }.count
    }

    func add(_ r: MaintenanceReminder) {
        guard r.isValid else { return }
        reminders.append(r)
        save()
        schedule(r)
        if notify { requestPermission() }
        CloudSync.shared.saved(.reminder(r.id))
    }

    /// A reminder added or changed on another device, from iCloud.
    func applyFromCloud(_ r: MaintenanceReminder) {
        if let i = reminders.firstIndex(where: { $0.id == r.id }) { reminders[i] = r } else { reminders.append(r) }
        save()
        schedule(r)
    }

    /// Adds the checks from NAVEE's schedule that this scooter doesn't have yet (matched by title). Returns how many.
    @discardableResult
    func addSchedule(_ schedule: NaveeMaintenanceSchedule.Schedule, serial: String, odometerKm: Double?) -> Int {
        let have = Set(reminders(for: serial).map(\.title))
        var added = 0
        for item in schedule.items {
            let title = String(localized: String.LocalizationValue(item.title))
            guard !have.contains(title) else { continue }
            add(MaintenanceReminder(serial: serial, title: title, everyKm: item.everyKm, everyDays: item.everyDays,
                                    sinceKm: odometerKm, sinceDate: Date()))
            added += 1
        }
        return added
    }

    func markDone(_ id: UUID, odometerKm: Double?) {
        guard let i = reminders.firstIndex(where: { $0.id == id }) else { return }
        reminders[i].markDone(odometerKm: odometerKm, now: Date())
        save()
        schedule(reminders[i])
        CloudSync.shared.saved(.reminder(id))
    }

    func delete(_ id: UUID, fromCloud: Bool = false) {
        reminders.removeAll { $0.id == id }
        save()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [noticeID(id)])
        if !fromCloud { CloudSync.shared.deleted(.reminder(id)) }
    }

    /// New odometer readings: start counting distance for new reminders, and announce one that just came due.
    private func update(_ r: Readings) {
        guard let vm, !vm.isDemo, let serial = r.serial.map(Session.normalizedSerial), let odo = r.odometerKm else { return }
        var changed: [UUID] = []
        for i in reminders.indices where reminders[i].serial == serial {
            if reminders[i].adopt(odometerKm: odo) { changed.append(reminders[i].id) }
            let s = reminders[i].status(odometerKm: odo, now: Date())
            if let left = s.kmLeft, left <= 0, !reminders[i].notifiedDistance {
                reminders[i].notifiedDistance = true
                changed.append(reminders[i].id)
                notifyNow(reminders[i], scooter: vm.displayName)
            }
        }
        if !changed.isEmpty {
            save()
            for id in Set(changed) { CloudSync.shared.saved(.reminder(id)) }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(reminders) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
    }

    private func noticeID(_ id: UUID) -> String { "maintenance.\(id.uuidString)" }

    /// The time-based notice for this round, if it counts time.
    private func schedule(_ r: MaintenanceReminder) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [noticeID(r.id)])
        guard notify, let due = r.status(odometerKm: nil, now: Date()).dueDate, due > Date() else { return }
        let c = UNMutableNotificationContent()
        c.title = String(localized: "Maintenance due")
        c.body = r.title
        c.sound = .default
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: due)
        comps.hour = 9
        center.add(UNNotificationRequest(identifier: noticeID(r.id), content: c,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
    }

    private func notifyNow(_ r: MaintenanceReminder, scooter: String) {
        guard notify else { return }
        let c = UNMutableNotificationContent()
        c.title = String(localized: "Maintenance due: \(scooter)")
        c.body = r.title
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: noticeID(r.id) + ".km", content: c, trigger: nil))
    }

    private func requestPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            guard s.authorizationStatus == .notDetermined else { return }
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                DispatchQueue.main.async {
                    // Schedule again now that iOS allows it.
                    if granted { self.reminders.forEach(self.schedule) }
                    self.permissionChanged.toggle()
                }
            }
        }
    }

    /// Flips when the permission prompt is answered, so the screen can show the new state.
    @Published var permissionChanged = false
}

struct MaintenanceView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var store: MaintenanceStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var adding = false
    /// iOS's notification permission for Cruisr (nil until read).
    @State private var permission: UNAuthorizationStatus?

    private var serial: String? { vm.readings.serial.map(Session.normalizedSerial) }
    private var odo: Double? { vm.readings.odometerKm }
    private var schedule: NaveeMaintenanceSchedule.Schedule { NaveeMaintenanceSchedule.schedule(forAdvertisedID: vm.advertisedID) }

    /// NAVEE's checks this scooter doesn't have a reminder for yet.
    private func missing(_ serial: String) -> Int {
        let have = Set(store.reminders(for: serial).map(\.title))
        return schedule.items.filter { !have.contains(String(localized: String.LocalizationValue($0.title))) }.count
    }

    var body: some View {
        List {
            if let serial {
                let list = store.reminders(for: serial)
                    .sorted { a, b in
                        let sa = a.status(odometerKm: odo, now: Date()), sb = b.status(odometerKm: odo, now: Date())
                        return sa.isDue && !sb.isDue
                    }
                Section {
                    if list.isEmpty {
                        Text("No reminders yet. Add NAVEE's recommended checks below, or your own: by distance, by time, or whichever comes first.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    ForEach(list) { r in
                        ReminderRow(reminder: r, odometerKm: odo, metric: vm.useMetric)
                            .swipeActions(edge: .leading) {
                                Button { store.markDone(r.id, odometerKm: odo) } label: { Label("Done", systemImage: "checkmark") }
                                    .tint(Theme.ok)
                            }
                            .swipeActions {
                                Button(role: .destructive) { store.delete(r.id) } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                } footer: {
                    if !list.isEmpty {
                        Text("Swipe right when you've done a check to start the next round.")
                    }
                }
                Section {
                    let n = missing(serial)
                    if n > 0 {
                        Button { store.addSchedule(schedule, serial: serial, odometerKm: odo) } label: {
                            Label(list.isEmpty ? "Add NAVEE's recommended schedule" : "Add the rest of NAVEE's schedule (\(n))",
                                  systemImage: "wrench.and.screwdriver")
                        }
                    }
                    Button { adding = true } label: { Label("Add reminder", systemImage: "plus.circle") }
                } footer: {
                    Text(scheduleSource + " " + String(localized: "If you store it unused, charge it fully first, then every \(schedule.storageChargeDays) days."))
                }
                notificationsSection
                if let o = odo {
                    Section { LabeledContent("Odometer", value: Units.distance(o, metric: vm.useMetric, decimals: 0) ?? "—") }
                }
            } else {
                Text("Waiting for the scooter's serial…").foregroundStyle(Theme.muted)
            }
        }
        .navigationTitle("Maintenance")
        .navigationBarTitleDisplayMode(.inline)
        .task { await readPermission() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await readPermission() } } }
        .onChange(of: store.permissionChanged) { _, _ in Task { await readPermission() } }
        .sheet(isPresented: $adding) {
            if let serial {
                AddReminderView(serial: serial, odometerKm: odo, metric: vm.useMetric, schedule: schedule,
                                source: scheduleSource)
            }
        }
    }

    private var notificationsSection: some View {
        Section {
            Toggle(isOn: Binding(get: { store.notify }, set: { store.setNotify($0) })) {
                Label("Notify me when a check is due", systemImage: "bell.badge")
            }
            if store.notify, permission == .denied {
                Button { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } } label: {
                    Label("Turn on notifications in Settings", systemImage: "gear")
                }
            }
        } footer: {
            if store.notify, permission == .denied {
                Text("Notifications are off for Cruisr in iOS Settings, so reminders only show here.")
            } else {
                Text("Time reminders arrive at 9 am on the day they're due, even when Cruisr isn't connected. Distance reminders arrive when Cruisr sees the odometer pass the mark while connected.")
            }
        }
    }

    private func readPermission() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private var scheduleSource: String {
        if let manual = schedule.manual {
            return String(localized: "NAVEE's schedule is from the \(manual) user manual.")
        }
        return String(localized: "NAVEE hasn't published a full manual for the \(vm.modelName), so this is the schedule its manuals give for NAVEE's other scooters.")
    }
}

private struct ReminderRow: View {
    let reminder: MaintenanceReminder
    let odometerKm: Double?
    let metric: Bool

    var body: some View {
        let s = reminder.status(odometerKm: odometerKm, now: Date())
        HStack(spacing: 12) {
            Circle().fill(s.isDue ? Theme.orange : Theme.outline).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 3) {
                Text(reminder.title).font(.body)
                Text(detail(s)).font(.caption).foregroundStyle(s.isDue ? Theme.orange : Theme.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ s: MaintenanceReminder.Status) -> String {
        var parts: [String] = []
        if let left = s.kmLeft {
            let d = Units.distance(abs(left), metric: metric, decimals: 0) ?? ""
            parts.append(left <= 0 ? String(localized: "Due · \(d) over") : String(localized: "\(d) left"))
        } else if reminder.everyKm != nil {
            parts.append(String(localized: "Distance starts at the next connection"))
        }
        if let due = s.dueDate {
            parts.append(Date().timeIntervalSince(due) >= 0 ? String(localized: "Due since \(due.formatted(date: .abbreviated, time: .omitted))")
                                       : String(localized: "By \(due.formatted(date: .abbreviated, time: .omitted))"))
        }
        return parts.joined(separator: " · ")
    }
}

private struct AddReminderView: View {
    @EnvironmentObject var store: MaintenanceStore
    @Environment(\.dismiss) private var dismiss
    let serial: String
    let odometerKm: Double?
    let metric: Bool
    let schedule: NaveeMaintenanceSchedule.Schedule
    let source: String

    @State private var title = ""
    @State private var byDistance = true
    @State private var distance = 300.0
    @State private var byTime = false
    @State private var days = 30

    private var everyKm: Double? { byDistance ? (metric ? distance : distance / Units.milesPerKm) : nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(schedule.items, id: \.title) { s in
                        Button(LocalizedStringKey(s.title)) {
                            title = String(localized: String.LocalizationValue(s.title))
                            byDistance = s.everyKm != nil
                            if let km = s.everyKm { distance = (metric ? km : km * Units.milesPerKm).rounded() }
                            byTime = s.everyDays != nil
                            if let d = s.everyDays { days = d }
                        }
                    }
                } header: {
                    Text("NAVEE's schedule")
                } footer: {
                    Text(source)
                }
                Section {
                    TextField("What to check", text: $title)
                    Toggle("After a distance", isOn: $byDistance)
                    if byDistance {
                        Stepper(value: $distance, in: 10...10000, step: 10) {
                            LabeledContent("Every", value: "\(Int(distance)) \(Units.distanceUnit(metric))")
                        }
                    }
                    Toggle("After a time", isOn: $byTime)
                    if byTime {
                        Stepper(value: $days, in: 1...365) {
                            LabeledContent("Every", value: String(localized: "\(days) days"))
                        }
                    }
                } footer: {
                    Text("With both on, it's due at whichever comes first.")
                }
            }
            .navigationTitle("Add reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        store.add(MaintenanceReminder(serial: serial, title: title, everyKm: everyKm,
                                                      everyDays: byTime ? days : nil, sinceKm: odometerKm, sinceDate: Date()))
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || (!byDistance && !byTime))
                }
            }
        }
    }
}
