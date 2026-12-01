// The macOS side of the CLI. Only compiled where CoreBluetooth exists.
#if canImport(CoreBluetooth)
import Foundation
import NaveeCore
import NaveeBLE

func runBluetooth(command: String, args: [String]) {
    // scan takes no key; the others need the owner identity.
    var key = OwnerKey(bytes: [UInt8](repeating: 0, count: 6))
    if command != "scan" {
        guard args.count >= 2, let identity = Hex.decode(args[1]), identity.count == 6 else {
            print("Need a 12-hex owner identity"); exit(1)
        }
        key = OwnerKey(bytes: identity)
    }

    let ble = ScooterBLE(key: key)
    var connected = false

    ble.onEvent = { event in
        switch event {
        case .poweredOff:
            print("Bluetooth is off or this app lacks permission. Enable it and allow 'navee' under Privacy → Bluetooth.")
        case .discovered(let d):
            let model = d.advertisement.map { "model \($0.productID)" } ?? "model unknown"
            print("Found: \(d.name.isEmpty ? "(no name)" : d.name)  \(model)  RSSI \(d.rssi)")
            if command != "scan" && !connected {
                connected = true
                print("Connecting…")
                ble.connect(d)
            }
        case .stateChanged(let s):
            print("State: \(s)")
            if case .ready = s {
                switch command {
                case "lock": ble.setLocked(true); print("Lock sent.")
                case "unlock": ble.setLocked(false); print("Unlock sent.")
                default: break
                }
            }
            if case .failed = s { exit(1) }
        case .readings(let r):
            if command == "connect" {
                let batt = r.batteryPercent.map { "\($0)%" } ?? "—"
                let spd = r.speedKmh.map { String(format: "%.1f km/h", $0) } ?? "—"
                let v = r.voltage.map { String(format: "%.2fV", $0) } ?? "—"
                let lock = r.locked.map { $0 ? "locked" : "unlocked" } ?? "—"
                print("  \(batt)  \(spd)  \(v)  \(lock)  \(r.serial ?? "")")
            }
        case .disconnected(let e):
            print("Disconnected. \(e?.localizedDescription ?? "")")
        }
    }

    print(command == "scan" ? "Scanning for NAVEE scooters (Ctrl-C to stop)…" : "Looking for your scooter…")
    ble.startScan()
    RunLoop.main.run()
}
#endif
