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
    public init(productID: Int, marker: Int) { self.productID = productID; self.marker = marker }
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
        if mfr >= 0 && mfrLength > 2 {
            marker = Int(record[mfr]); lo = Int(record[mfr + 1]); hi = Int(record[mfr + 2])
        } else if record.count > 7 {
            marker = -1; lo = Int(record[6]); hi = Int(record[7])
        } else {
            return nil
        }
        return Advertisement(productID: lo | hi << 8, marker: marker)
    }

    /// Reconstructs the product ID from CoreBluetooth's parsed advertisement: the 16-bit company identifier
    /// (little-endian) plus the manufacturer payload bytes that follow it.
    public static func fromIOSManufacturerData(companyID: UInt16, payload: [UInt8]) -> Advertisement? {
        let marker = Int(companyID & 0xFF)
        let pidLow = Int(companyID >> 8)
        guard let pidHigh = payload.first.map(Int.init) else { return nil }
        return Advertisement(productID: pidLow | pidHigh << 8, marker: marker)
    }
}
