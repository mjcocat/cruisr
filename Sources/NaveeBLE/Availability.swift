// Keeps the NaveeBLE target non-empty on platforms without CoreBluetooth (e.g. Linux CI), and lets callers
// check at runtime whether the real Bluetooth transport exists here.
public enum NaveeBLEAvailability {
    #if canImport(CoreBluetooth)
    public static let supported = true
    #else
    public static let supported = false
    #endif
}
