// Model ID from a BLE advertisement, parsed the way the OEM app parses it (Volt's AdvertisedIdentity.java):
// walk the raw AD structures, take the first manufacturer-specific (type 0xFF) structure, and read the
// product ID as mfr[1] | mfr[2] << 8. Fall back to scan-record bytes 6..7 little-endian.
//
// iOS note: CoreBluetooth does NOT expose the raw scan record. It hands you a parsed dictionary; the
// manufacturer data arrives under CBAdvertisementDataManufacturerDataKey as the bytes AFTER the 2-byte
// company ID, i.e. this parser's mfr[2...]. So on iOS, reconstruct: companyId low byte = marker,
// companyId high byte = pid low, manufacturerData[0] = pid high. `fromIOSManufacturerData` does this.

public struct Advertisement: Equatable {
    public let productID: Int
    public let marker: Int   // mfr[0]; -1 on the fallback path
    /// The scooter's Bluetooth hardware address as the advertisement carries it (manufacturer data bytes 3–8,
    /// after the marker and model ID; byte order as received). CoreBluetooth exposes no MAC, so this is how a
    /// saved scooter is recognised before connecting (Volt's iOS port does the same). Keep it out of logs.
    public let address: [UInt8]?
    public init(productID: Int, marker: Int, address: [UInt8]? = nil) {
        self.productID = productID; self.marker = marker
        self.address = address?.count == 6 ? address : nil
    }

    /// The address as 12 upper-case hex digits, for matching and storage.
    public var addressHex: String? { address.map { Hex.encode($0).uppercased() } }
}

public enum AdvertisementParser {
    /// Parses a raw Android-style scan record (ScanRecord.getBytes()).
    public static func parseRaw(_ record: [UInt8]) -> Advertisement? {
        guard !record.isEmpty else { return nil }
        var mfr = -1, mfrLength = 0
        var i = 0
        while i < record.count {
            let length = Int(record[i])
            if length == 0 || i + length >= record.count { break }
            if record[i + 1] == 0xFF { mfr = i + 2; mfrLength = length - 1; break }
            i += length + 1
        }
        let lo: Int, hi: Int, marker: Int
        var address: [UInt8]?
        if mfr >= 0 && mfrLength > 2 {
            marker = Int(record[mfr]); lo = Int(record[mfr + 1]); hi = Int(record[mfr + 2])
            if mfrLength >= 9, mfr + 9 <= record.count { address = Array(record[(mfr + 3)..<(mfr + 9)]) }
        } else if record.count > 7 {
            marker = -1; lo = Int(record[6]); hi = Int(record[7])
        } else {
            return nil
        }
        return Advertisement(productID: lo | hi << 8, marker: marker, address: address)
    }

    /// Parses CoreBluetooth's manufacturer data exactly as delivered (CBAdvertisementDataManufacturerDataKey: the
    /// whole type-0xFF structure, whose first two bytes CoreBluetooth calls the company ID). NAVEE puts the
    /// marker and model ID there instead: marker = m[0], model ID = m[1] | m[2] << 8, address = m[3...8].
    public static func fromManufacturerData(_ m: [UInt8]) -> Advertisement? {
        guard m.count > 2 else { return nil }
        return Advertisement(productID: Int(m[1]) | Int(m[2]) << 8, marker: Int(m[0]),
                             address: m.count >= 9 ? Array(m[3..<9]) : nil)
    }

    /// Whether a scan result is worth listing: a name containing "navee", the scooter's service UUID in the
    /// advertisement, or manufacturer data with a model ID NAVEE uses and an address (so a scooter renamed
    /// without the word still shows up; its advertised name isn't stable anyway).
    public static func isScooter(name: String, advertisesService: Bool, advertisement: Advertisement?) -> Bool {
        if advertisesService || name.lowercased().contains("navee") { return true }
        guard let ad = advertisement, ad.address != nil else { return false }
        return ModelCatalog.model(for: ad.productID) != nil
    }

    /// Reconstructs the product ID from CoreBluetooth's parsed advertisement: the 16-bit company identifier
    /// (little-endian) plus the manufacturer payload bytes that follow it.
    public static func fromIOSManufacturerData(companyID: UInt16, payload: [UInt8]) -> Advertisement? {
        let marker = Int(companyID & 0xFF)
        let pidLow = Int(companyID >> 8)
        guard let pidHigh = payload.first.map(Int.init) else { return nil }
        return Advertisement(productID: pidLow | pidHigh << 8, marker: marker,
                             address: payload.count >= 7 ? Array(payload[1..<7]) : nil)
    }
}
