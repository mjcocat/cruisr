// navee — a command-line tool to prove the NAVEE protocol works against your scooters before any iOS app
// exists. Key tools and the offline simulation run on any platform; the live Bluetooth commands need macOS.
//
//   navee newkey                        make a fresh owner key for an unowned scooter
//   navee key-from-id <userID>          derive the owner identity from a NAVEE account's numeric user ID
//   navee key-from-file <path>          read the owner identity out of a setup/backup file
//   navee key-from-frame <hexbytes>     read it out of a captured 0x30 owner-check frame (sniffer route)
//   navee simulate <identityHex>        run the full login + readings loop against the built-in fake scooter
//   navee scan                          (macOS) list nearby NAVEE scooters, with address and id
//   navee connect <identityHex> [opts]  (macOS) connect, authenticate, print live readings
//   navee lock   <identityHex> [opts]   (macOS) connect and lock (waits until the scooter reports it's stopped)
//   navee unlock <identityHex> [opts]   (macOS) connect and unlock
//     opts: --address <12 hex> | --id <uuid>   which scooter gets the key (else: the only one in range, if you confirm)
//           --serial <serial>                  stop unless the scooter's serial matches
//           --yes                              skip the confirmation for the only scooter in range

import NaveeCore
import NaveeBLE
#if canImport(Foundation)
import Foundation
#endif

let args = Array(CommandLine.arguments.dropFirst())

func usage() {
    print("""
    navee <command>
      newkey
      key-from-id <userID>
      key-from-file <path>
      key-from-frame <hexbytes>
      simulate <identityHex>
      scan                                  (macOS only)
      connect <identityHex> [options]       (macOS only)
      lock|unlock <identityHex> [options]   (macOS only)
        options: --address <12 hex> | --id <uuid>, --serial <serial>, --yes
    """)
}

guard let command = args.first else { usage(); exit(1) }

switch command {
case "newkey":
    let key = OwnerKey.generate()
    let spaced = stride(from: 0, to: 12, by: 2).map { i -> String in
        let s = key.hex.index(key.hex.startIndex, offsetBy: i)
        let e = key.hex.index(s, offsetBy: 2)
        return String(key.hex[s..<e])
    }.joined(separator: " ")
    print("New owner key: \(spaced)")
    print("Write this down. Only this computer holds it until the scooter accepts it. Back it up.")

case "key-from-id":
    guard args.count >= 2, let id = UInt64(args[1]) ?? (args[1].hasPrefix("0x") ? UInt64(args[1].dropFirst(2), radix: 16) : nil),
          let key = OwnerKey.fromUserID(id) else { print("Need a numeric user ID that fits in 6 bytes"); exit(1) }
    print("Owner identity: \(key.hex)")

case "key-from-file":
    guard args.count >= 2 else { print("Need a file path"); exit(1) }
    #if canImport(Foundation)
    guard let text = try? String(contentsOfFile: args[1], encoding: .utf8) else { print("Could not read \(args[1])"); exit(1) }
    guard let key = OwnerKeyExtraction.parse(text) else { print("No owner identity found in that file"); exit(1) }
    print("Owner identity: \(key.hex) (role \(key.role))")
    #else
    print("File reading needs Foundation"); exit(1)
    #endif

case "key-from-frame":
    guard args.count >= 2, let bytes = Hex.decode(args[1]), let key = OwnerKeyExtraction.fromAuthFrame(bytes) else {
        print("Need the captured 0x30 frame (or its 9-byte payload) as hex"); exit(1)
    }
    print("Owner identity: \(key.hex) (role \(key.role))")

case "simulate":
    guard args.count >= 2, let identity = Hex.decode(args[1]), identity.count == 6 else {
        print("Need a 12-hex owner identity"); exit(1)
    }
    let loop = LoopbackTransport(scooter: FakeScooter(ownerIdentity: identity))
    let session = Session(transport: loop, key: OwnerKey(bytes: identity))
    loop.session = session
    session.start(); loop.pump()
    print("State: \(session.state)")
    session.poll(); loop.pump()
    session.receive(loop.scooter.rideFrame())   // a "stopped" motion report, which lock needs
    let r = session.store.readings
    print("Battery: \(r.batteryPercent.map { "\($0)%" } ?? "—")  Voltage: \(r.voltage.map { String(format: "%.2f V", $0) } ?? "—")  Serial: \(r.serial ?? "—")")
    print("Lock/unlock round-trip:")
    session.setLocked(true); loop.pump(); print("  locked = \(loop.scooter.locked)")
    session.receive(loop.scooter.rideFrame()); session.poll(); loop.pump()
    session.setLocked(false); loop.pump(); print("  locked = \(loop.scooter.locked)")

case "scan", "connect", "lock", "unlock":
    #if canImport(CoreBluetooth)
    runBluetooth(command: command, args: args)
    #else
    print("'\(command)' needs CoreBluetooth — run it on your Mac (swift run navee \(command) …).")
    print("NaveeBLE supported here: \(NaveeBLEAvailability.supported)")
    exit(1)
    #endif

default:
    usage(); exit(1)
}
