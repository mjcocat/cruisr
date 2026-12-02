// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NaveeKit",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "NaveeCore", targets: ["NaveeCore"]),
        .library(name: "NaveeBLE", targets: ["NaveeBLE"]),
        .executable(name: "navee", targets: ["navee"]),
    ],
    targets: [
        // Pure Swift: protocol, crypto, readings, session logic, simulator. Builds and tests on any platform.
        .target(name: "NaveeCore"),
        // CoreBluetooth transport. Compiles to an empty module where CoreBluetooth is unavailable (Linux).
        .target(name: "NaveeBLE", dependencies: ["NaveeCore"]),
        // Command-line test tool. Bluetooth commands need macOS; key tools and the simulator run anywhere.
        .executableTarget(name: "navee", dependencies: ["NaveeCore", "NaveeBLE"]),
        // Parity/ holds Volt fixtures the tests read by path (#filePath), not bundle resources.
        .testTarget(name: "NaveeCoreTests", dependencies: ["NaveeCore"], exclude: ["Parity"]),
    ]
)
