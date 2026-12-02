// The macOS side of the CLI. Only compiled where CoreBluetooth exists.
//
// The key is only ever offered to the scooter you name (--address, --id) or, when exactly one scooter is in range,
// to that one after you confirm it: an unowned (new or reset) scooter adopts the first key it is offered.
#if canImport(CoreBluetooth)
import Foundation
import NaveeCore
import NaveeBLE

private struct Options {
    var address: String?
    var id: UUID?
    var serial: String?
    var yes = false
}

private func parseOptions(_ args: [String]) -> Options {
    var o = Options()
    var i = 0
    while i < args.count {
        let a = args[i]
        func next() -> String? { i += 1; return i < args.count ? args[i] : nil }
        switch a {
        case "--address": o.address = next()?.replacingOccurrences(of: ":", with: "").uppercased()
        case "--id": o.id = next().flatMap(UUID.init(uuidString:))
        case "--serial": o.serial = next()
        case "--yes": o.yes = true
        default: break
        }
        i += 1
    }
    return o
}

func runBluetooth(command: String, args: [String]) {
    // scan takes no key; the others need the owner identity.
    var key = OwnerKey(bytes: [UInt8](repeating: 0, count: 6))
    if command != "scan" {
        guard args.count >= 2, let identity = Hex.decode(args[1]), identity.count == 6 else {
            print("Need a 12-hex owner identity"); exit(1)
        }
        key = OwnerKey(bytes: identity)
    }
    let options = parseOptions(Array(args.dropFirst(2)))

    let ble = ScooterBLE(key: key)
    var found: [UUID: ScooterBLE.Discovery] = [:]
    var chosen = false
    var done = false
    let lock = NSLock()

    func describe(_ d: ScooterBLE.Discovery) -> String {
        let model = d.advertisement.map { "\(ModelCatalog.name(for: $0.productID)) (model \($0.productID))" } ?? "model unknown"
        return "\(d.name.isEmpty ? "(no name)" : d.name)  \(model)  address \(d.address ?? "—")  RSSI \(d.rssi)  id \(d.id.uuidString)"
    }

    func choose(_ d: ScooterBLE.Discovery) {
        lock.lock(); defer { lock.unlock() }
        guard !chosen else { return }
        chosen = true
        print("Connecting to \(describe(d))…")
        ble.connect(d, expectedSerial: options.serial, stayConnected: false)
    }

    func trySend() {
        switch command {
        case "lock", "unlock":
            ble.setLocked(command == "lock")
        default: break
        }
    }

    ble.onEvent = { event in
        switch event {
        case .poweredOff:
            print("Bluetooth is off or this app lacks permission. Enable it and allow Terminal under Privacy → Bluetooth.")
        case .discovered(let d):
            if command == "scan" { print("Found: \(describe(d))"); return }
            lock.lock(); found[d.id] = d; lock.unlock()
            if let a = options.address, d.address == a { choose(d) }
            if let id = options.id, d.id == id { choose(d) }
        case .stateChanged(let s):
            print("State: \(s)")
            if case .ready = s, command == "connect", options.serial == nil {
                print("Tip: pass --serial <serial> next time so a different scooter is never sent anything.")
            }
            if case .failed = s { exit(1) }
        case .readings(let r):
            if command == "connect" {
                let batt = r.batteryPercent.map { "\($0)%" } ?? "—"
                let spd = r.speedKmh.map { String(format: "%.1f km/h", $0) } ?? "—"
                let v = r.voltage.map { String(format: "%.2fV", $0) } ?? "—"
                let lk = r.locked.map { $0 ? "locked" : "unlocked" } ?? "—"
                print("  \(batt)  \(spd)  \(v)  \(lk)  \(r.serial ?? "")")
            } else if !done {
                trySend()
            }
        case .changeRefused(let why):
            switch why {
            case .noMotionReport, .staleStatus, .serialUnchecked, .busy, .notReady:
                break   // still settling in; the next reading retries
            default:
                print("Not sent: \(why)"); exit(1)
            }
        case .changeFinished(let outcome):
            done = true
            switch outcome {
            case .confirmed: print("\(command == "lock" ? "Locked" : "Unlocked"), confirmed by the scooter."); exit(0)
            case .acknowledged: print("Sent and acknowledged."); exit(0)
            case .failed(_, _, let reason): print("Failed: \(reason)"); exit(1)
            }
        case .pinRevealed:
            break   // the CLI never asks for the PIN
        case .reconnecting:
            print("Link dropped; reconnecting…")
        case .disconnected(let e):
            print("Disconnected. \(e?.localizedDescription ?? "")")
            if command != "scan" { exit(1) }
        }
    }

    if command == "scan" {
        print("Scanning for NAVEE scooters (Ctrl-C to stop)…")
    } else {
        print("Looking for your scooter…")
        // Without --address or --id, wait a few seconds, then go ahead only if exactly one scooter is in range,
        // and only after you confirm it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            lock.lock(); let all = Array(found.values); let picked = chosen; lock.unlock()
            if picked { return }
            if options.address != nil || options.id != nil {
                print("That scooter isn't in range. Run `navee scan` to check its address."); exit(1)
            }
            guard all.count == 1, let only = all.first else {
                print(all.isEmpty ? "No scooter found." : "More than one scooter is in range. Name one with --address or --id:")
                for d in all { print("  \(describe(d))") }
                exit(1)
            }
            print("One scooter in range: \(describe(only))")
            if !options.yes {
                print("If this scooter has no owner yet, it will take this key as its owner. Offer it the key? [y/N] ", terminator: "")
                guard readLine()?.lowercased().hasPrefix("y") == true else { print("Nothing sent."); exit(1) }
            }
            choose(only)
        }
        // lock/unlock waits for a fresh status and a "stopped" motion report; give up after 20 s.
        if command != "connect" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) {
                if !done { print("Gave up: the scooter didn't report a fresh status and speed in time."); exit(1) }
            }
        }
    }
    ble.startScan()
    RunLoop.main.run()
}
#endif
