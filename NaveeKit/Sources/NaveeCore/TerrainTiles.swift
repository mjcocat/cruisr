// Terrain heights from the public "Terrain Tiles" set on AWS Open Data (Mapzen's terrarium PNGs). Each 256×256
// tile packs a height into each pixel's colour; one tile at zoom 11 covers about 15 km, so a whole range map
// needs a few dozen downloads, with no per-point quota (Open-Meteo's free elevation API counts every point
// as a call). The app downloads and decodes the tiles; the arithmetic lives here so it can be tested.

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum TerrainTiles {
    /// About 57 m per pixel at Chicago's latitude: finer than the 90 m data the route check used before.
    public static let zoom = 11

    public struct Tile: Hashable {
        public let z: Int, x: Int, y: Int
        public init(z: Int, x: Int, y: Int) { self.z = z; self.x = x; self.y = y }
        public var url: String { "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(z)/\(x)/\(y).png" }
    }

    /// The tile a point falls in and its pixel position inside it (0 ..< 256, fractional).
    public static func locate(_ p: GeoPoint, zoom z: Int = zoom) -> (tile: Tile, px: Double, py: Double) {
        let n = Double(1 << z)
        let lat = max(-85.0511, min(85.0511, p.lat)) * .pi / 180
        let fx = (p.lon + 180) / 360 * n
        let fy = (1 - asinh(tan(lat)) / .pi) / 2 * n
        let tx = min(Int(n) - 1, max(0, Int(fx.rounded(.down))))
        let ty = min(Int(n) - 1, max(0, Int(fy.rounded(.down))))
        return (Tile(z: z, x: tx, y: ty), (fx - Double(tx)) * 256, (fy - Double(ty)) * 256)
    }

    /// Terrarium encoding: height (m) = R × 256 + G + B / 256 − 32768.
    public static func height(r: UInt8, g: UInt8, b: UInt8) -> Double {
        Double(r) * 256 + Double(g) + Double(b) / 256 - 32768
    }

    /// Bilinear sample of a decoded tile (256×256 heights, row by row) at a fractional pixel position.
    public static func sample(_ heights: [Float], px: Double, py: Double) -> Double {
        let x = max(0, min(254.999, px - 0.5)), y = max(0, min(254.999, py - 0.5))
        let x0 = Int(x), y0 = Int(y)
        let tx = x - Double(x0), ty = y - Double(y0)
        func h(_ i: Int, _ j: Int) -> Double { Double(heights[j * 256 + i]) }
        let top = h(x0, y0) * (1 - tx) + h(x0 + 1, y0) * tx
        let bottom = h(x0, y0 + 1) * (1 - tx) + h(x0 + 1, y0 + 1) * tx
        return top * (1 - ty) + bottom * ty
    }
}
