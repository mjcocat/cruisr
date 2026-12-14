import XCTest
@testable import NaveeCore

final class ReachTests: XCTestCase {
    let chicago = GeoPoint(lat: 41.8827, lon: -87.6233)
    let st3Pro = EnergyModel(profile: .defaults(forModel: 23452, riderKg: 80))

    private func planner(reserve: Double = 5) -> ReachPlanner { ReachPlanner(model: st3Pro, reservePercent: reserve) }

    func testDestinationRoundTripsWithDistanceAndBearing() {
        for bearing in stride(from: 0.0, to: 360, by: 45) {
            let p = Geo.destination(chicago, bearingDeg: bearing, distanceM: 12_000)
            XCTAssertEqual(Geo.distanceM(chicago, p), 12_000, accuracy: 1)
            let diff = abs(Geo.bearingDeg(chicago, p) - bearing)
            XCTAssertLessThan(min(diff, 360 - diff), 0.5)
        }
    }

    func testFlatCalmReachIsCircularAndMatchesRangeDividedByRoadFactor() {
        let pack = PackState(percent: 80)
        let p = planner()
        let grid = ReachGrid(origin: chicago, radiusM: p.gridRadiusM(pack: pack, cruiseKmh: 25))
        let map = p.reach(grid: grid, pack: pack, cruiseKmh: 25)
        let expectedRoadM = st3Pro.availableWh(pack, reservePercent: 5) / st3Pro.flatWhPerKm(speedKmh: 25) * 1000
        let span = map.span(roundTrip: false)
        XCTAssertEqual(span.min, span.max, accuracy: 1)
        XCTAssertEqual(span.max, expectedRoadM / 1.3, accuracy: 50)
        // Round trip on flat calm ground: half the one-way reach.
        XCTAssertEqual(map.span(roundTrip: true).max, span.max / 2, accuracy: 50)
        XCTAssertFalse(map.hasTerrain)
    }

    func testWindMakesTheShapeLopsidedButRoundTripStaysSymmetric() {
        let pack = PackState(percent: 70)
        let p = planner()
        let grid = ReachGrid(origin: chicago, radiusM: p.gridRadiusM(pack: pack, cruiseKmh: 25), rays: 8)
        let wind = RideWeather(airTempC: 15, windSpeedMs: 6, windFromDeg: 0)   // from the north
        let map = p.reach(grid: grid, pack: pack, cruiseKmh: 25, weather: wind)
        // Ray 0 heads north (into the wind), ray 4 south (with it).
        XCTAssertLessThan(map.oneWayRadiusM[0], map.oneWayRadiusM[4] * 0.85)
        // Out and back cancels the direction, so north and south round trips are equal.
        XCTAssertEqual(map.roundTripRadiusM[0], map.roundTripRadiusM[4], accuracy: 1)
    }

    func testUphillShortensReachDownhillExtendsIt() {
        let pack = PackState(percent: 60)
        let p = planner()
        var grid = ReachGrid(origin: chicago, radiusM: 20_000, rays: 8, samplesPerRay: 10)
        // Terrain rises 8 m per sample to the north, falls 8 m per sample to the south, flat east/west.
        var flat = [200.0]
        for r in 0..<8 {
            let slope: Double = r == 0 ? 8 : r == 4 ? -8 : 0
            for k in 1...10 { flat.append(200 + slope * Double(k)) }
        }
        grid.setElevations(flat)
        XCTAssertNotNil(grid.elevationsM)
        let map = p.reach(grid: grid, pack: pack, cruiseKmh: 25)
        XCTAssertTrue(map.hasTerrain)
        XCTAssertLessThan(map.oneWayRadiusM[0], map.oneWayRadiusM[2])
        XCTAssertGreaterThan(map.oneWayRadiusM[4], map.oneWayRadiusM[2])
        // Hills don't come free on a round trip: north/south round trip costs at least as much as flat.
        XCTAssertLessThanOrEqual(map.roundTripRadiusM[0], map.roundTripRadiusM[2] + 1)
    }

    func testMoreBatteryMeansMoreReachAndReserveIsZeroReach() {
        let p = planner(reserve: 10)
        let grid = ReachGrid(origin: chicago, radiusM: 40_000)
        let low = p.reach(grid: grid, pack: PackState(percent: 40), cruiseKmh: 25)
        let high = p.reach(grid: grid, pack: PackState(percent: 90), cruiseKmh: 25)
        XCTAssertGreaterThan(high.span(roundTrip: false).max, low.span(roundTrip: false).max * 1.5)
        let empty = p.reach(grid: grid, pack: PackState(percent: 8), cruiseKmh: 25)
        XCTAssertEqual(empty.span(roundTrip: false).max, 0)
        XCTAssertTrue(empty.polygon(roundTrip: false).isEmpty)
    }

    func testEstimateClassifiesPlacesAgainstTheShape() {
        let pack = PackState(percent: 80)
        let p = planner()
        let grid = ReachGrid(origin: chicago, radiusM: p.gridRadiusM(pack: pack, cruiseKmh: 25))
        let map = p.reach(grid: grid, pack: pack, cruiseKmh: 25)
        let r1 = map.oneWayRadiusM[0], rt = map.roundTripRadiusM[0]
        let near = map.estimate(to: Geo.destination(chicago, bearingDeg: 30, distanceM: rt * 0.8))
        let mid = map.estimate(to: Geo.destination(chicago, bearingDeg: 100, distanceM: (rt + r1) / 2))
        let far = map.estimate(to: Geo.destination(chicago, bearingDeg: 200, distanceM: r1 * 1.2))
        XCTAssertEqual(near.status, .roundTrip)
        XCTAssertEqual(mid.status, .oneWay)
        XCTAssertEqual(far.status, .outOfRange)
        XCTAssertLessThan(near.arrivalPercent, 80)
        XCTAssertLessThan(near.roundTripPercent, near.arrivalPercent)
        // At the one-way edge you arrive at the reserve.
        let edge = map.estimate(to: Geo.destination(chicago, bearingDeg: 0, distanceM: r1))
        XCTAssertEqual(edge.arrivalPercent, 5, accuracy: 0.5)
    }

    func testPolygonIsSmoothAndClosedAroundOrigin() {
        let pack = PackState(percent: 50)
        let p = planner()
        let grid = ReachGrid(origin: chicago, radiusM: 30_000, rays: 24)
        let poly = p.reach(grid: grid, pack: pack, cruiseKmh: 25).polygon(roundTrip: false, subdivisions: 4)
        XCTAssertEqual(poly.count, 96)
        XCTAssertGreaterThan(poly[0].lat, chicago.lat)           // starts due north
        XCTAssertGreaterThan(poly[24].lon, chicago.lon)          // a quarter of the way round: east
    }

    func testGridSamplePointsAndElevationLayout() {
        var grid = ReachGrid(origin: chicago, radiusM: 16_000, rays: 8, samplesPerRay: 4)
        XCTAssertEqual(grid.samplePoints.count, 1 + 8 * 4)
        XCTAssertEqual(grid.spacingM, 4_000)
        grid.setElevations(Array(repeating: 1.0, count: 5))   // wrong length → flat
        XCTAssertNil(grid.elevationsM)
        grid.setElevations((0...32).map(Double.init))
        XCTAssertEqual(grid.elevationsM?[0], [0, 1, 2, 3, 4])
        XCTAssertEqual(grid.elevationsM?[7], [0, 29, 30, 31, 32])
        XCTAssertTrue(grid.covers(Geo.destination(chicago, bearingDeg: 90, distanceM: 1000)))
        XCTAssertFalse(grid.covers(Geo.destination(chicago, bearingDeg: 90, distanceM: 3000)))
    }

    // MARK: Road profiles

    /// A road ride from `origin` through the given waypoints (flat), cut into segments every ~200 m.
    private func roadProfile(bearing: Double, via waypoints: [GeoPoint]) -> ReachProfile {
        let path = RoutePath(points: [chicago] + waypoints)
        let d = path.sampleDistances(spacingM: 200, maxSamples: 400)
        let segs = RouteProfile.segments(path: path, sampleDistances: d, elevationsM: nil)
        return ReachProfile.road(origin: chicago, bearingDeg: bearing, path: path, segments: segs)
    }

    func testDetouringRoadReachesLessThanAStraightOne() {
        let p = planner()
        let pack = PackState(percent: 30)
        // North: a straight road. South: the road first runs 4 km east (to a bridge) before heading south.
        let north = roadProfile(bearing: 0, via: [Geo.destination(chicago, bearingDeg: 0, distanceM: 40_000)])
        let bridge = Geo.destination(chicago, bearingDeg: 90, distanceM: 4_000)
        let south = roadProfile(bearing: 180, via: [bridge, Geo.destination(bridge, bearingDeg: 180, distanceM: 40_000)])
        XCTAssertTrue(north.fromRoads)
        XCTAssertEqual(north.crowM.count, north.segments.count + 1)
        // Pad to 4 evenly spaced rays (east/west blocked).
        let map = p.reach(origin: chicago, profiles: [north, .blocked(bearingDeg: 90), south, .blocked(bearingDeg: 270)],
                          hasTerrain: false, pack: pack, cruiseKmh: 25)
        XCTAssertEqual(map.roadRays, 4)
        XCTAssertGreaterThan(map.oneWayRadiusM[0], map.oneWayRadiusM[2] + 2_000)
        // A straight road gets the full flat range (no 1.3x detour).
        let flatM = st3Pro.availableWh(pack, reservePercent: 5) / st3Pro.flatWhPerKm(speedKmh: 25) * 1000
        XCTAssertEqual(map.oneWayRadiusM[0], flatM, accuracy: flatM * 0.02)
        XCTAssertEqual(map.oneWayRadiusM[1], 0)
        // Blocked directions don't drag the shortest reach to zero.
        XCTAssertGreaterThan(map.span(roundTrip: false).min, 0)
    }

    func testPlaceBesideABlockedRayUsesTheOpenSide() {
        let p = planner()
        let north = roadProfile(bearing: 0, via: [Geo.destination(chicago, bearingDeg: 0, distanceM: 40_000)])
        let map = p.reach(origin: chicago, profiles: [north, .blocked(bearingDeg: 90), .blocked(bearingDeg: 180), .blocked(bearingDeg: 270)],
                          hasTerrain: false, pack: PackState(percent: 80), cruiseKmh: 25)
        let nearNorth = map.estimate(to: Geo.destination(chicago, bearingDeg: 20, distanceM: 3_000))
        XCTAssertEqual(nearNorth.status, .roundTrip)
        let south = map.estimate(to: Geo.destination(chicago, bearingDeg: 200, distanceM: 3_000))
        XCTAssertEqual(south.status, .outOfRange)
    }

    func testRoadThatEndsEarlyExtendsWithItsOwnDetour() {
        let p = planner()
        // Road only goes 2 km, winding (2 km of road for ~1.41 km straight line).
        let corner = Geo.destination(chicago, bearingDeg: 0, distanceM: 1_000)
        let short = roadProfile(bearing: 45, via: [corner, Geo.destination(corner, bearingDeg: 90, distanceM: 1_000)])
        XCTAssertEqual(short.tailRoadFactor, 2_000 / 1_414, accuracy: 0.05)
        let map = p.reach(origin: chicago, profiles: [short, short, short, short], hasTerrain: false,
                          pack: PackState(percent: 60), cruiseKmh: 25)
        XCTAssertGreaterThan(map.oneWayRadiusM[0], 5_000)
    }

    func testDeadEndRoadStopsAtTheShore() {
        let p = planner()
        var shore = roadProfile(bearing: 90, via: [Geo.destination(chicago, bearingDeg: 90, distanceM: 1_500)])
        shore.deadEnd = true
        let map = p.reach(origin: chicago, profiles: [shore, shore, shore, shore], hasTerrain: false,
                          pack: PackState(percent: 90), cruiseKmh: 25)
        XCTAssertEqual(map.oneWayRadiusM[0], 1_500, accuracy: 20)
        XCTAssertEqual(map.estimate(to: Geo.destination(chicago, bearingDeg: 90, distanceM: 3_000)).status, .outOfRange)
    }

    func testCorridorCoversStreetsBesideTheOneRoad() {
        let p = planner()
        // An island chain: every direction follows the one highway east or west.
        let east = roadProfile(bearing: 90, via: [Geo.destination(chicago, bearingDeg: 90, distanceM: 30_000)])
        let west = roadProfile(bearing: 270, via: [Geo.destination(chicago, bearingDeg: 270, distanceM: 30_000)])
        let map = p.reach(origin: chicago, profiles: [east, east, west, west], hasTerrain: false,
                          pack: PackState(percent: 40), cruiseKmh: 25)
        let discs = map.corridor(roundTrip: false)
        XCTAssertFalse(discs.isEmpty)
        // Capped width, and none past where the charge runs out.
        XCTAssertTrue(discs.allSatisfy { $0.radiusM <= 800 && $0.radiusM >= 40 })
        let reach = map.oneWayRadiusM[0]
        XCTAssertTrue(discs.allSatisfy { Geo.distanceM(chicago, $0.point) <= reach + 1 })
        // Near the rider the side streets get the full width; it narrows towards the end.
        let near = discs.min { Geo.distanceM(chicago, $0.point) < Geo.distanceM(chicago, $1.point) }!
        let far = discs.max { Geo.distanceM(chicago, $0.point) < Geo.distanceM(chicago, $1.point) }!
        XCTAssertEqual(near.radiusM, 800)
        XCTAssertLessThan(far.radiusM, near.radiusM)
        // Duplicate routes don't double the discs; round trip reaches half as far along.
        let farRT = map.corridor(roundTrip: true).map { Geo.distanceM(chicago, $0.point) }.max()!
        XCTAssertLessThan(farRT, reach * 0.6)
        XCTAssertTrue(p.reach(origin: chicago, profiles: [.blocked(bearingDeg: 0), .blocked(bearingDeg: 90),
                                                          .blocked(bearingDeg: 180), .blocked(bearingDeg: 270)],
                              hasTerrain: false, pack: PackState(percent: 40), cruiseKmh: 25).corridor(roundTrip: false).isEmpty)
    }

    func testShoreRouteIsDrawnOnTheShoreNotOverTheWater() {
        let p = planner()
        // Lake to the east: the route aimed east turns north along the shore 300 m from the rider.
        let shore = Geo.destination(chicago, bearingDeg: 90, distanceM: 300)
        let eastward = roadProfile(bearing: 90, via: [shore, Geo.destination(shore, bearingDeg: 0, distanceM: 30_000)])
        XCTAssertNotNil(eastward.points)
        let north = roadProfile(bearing: 0, via: [Geo.destination(chicago, bearingDeg: 0, distanceM: 30_000)])
        let map = p.reach(origin: chicago, profiles: [north, eastward, .blocked(bearingDeg: 180), .blocked(bearingDeg: 270)],
                          hasTerrain: false, pack: PackState(percent: 40), cruiseKmh: 25)
        let reachPoint = map.oneWayPoints[1]
        // Far out, but along the shore: it never goes more than the shoreline offset east of the rider.
        XCTAssertGreaterThan(Geo.distanceM(chicago, reachPoint), 5_000)
        XCTAssertLessThan(reachPoint.lon, shore.lon + 0.001)
        // And no outline point sits out over the lake.
        for pt in map.polygon(roundTrip: false) { XCTAssertLessThan(pt.lon, shore.lon + 0.001) }
        XCTAssertFalse(map.isProvisional)
    }
}


final class TerrainTileTests: XCTestCase {
    func testLocatesChicagoInItsZoom11Tile() {
        let loc = TerrainTiles.locate(GeoPoint(lat: 41.88, lon: -87.63))
        XCTAssertEqual(loc.tile, TerrainTiles.Tile(z: 11, x: 525, y: 761))
        XCTAssertEqual(loc.px, 0.4826 * 256, accuracy: 1)
        XCTAssertEqual(loc.py, 0.1702 * 256, accuracy: 1)
        XCTAssertEqual(loc.tile.url, "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/11/525/761.png")
    }

    func testDecodesTerrariumHeights() {
        // 181.24 m (the Loop) = 32949.24 → R 128, G 181, B 61.
        XCTAssertEqual(TerrainTiles.height(r: 128, g: 181, b: 61), 181.24, accuracy: 0.01)
        XCTAssertEqual(TerrainTiles.height(r: 128, g: 0, b: 0), 0)
    }

    func testBilinearSampleBlendsNeighbours() {
        var tile = [Float](repeating: 100, count: 256 * 256)
        tile[10 * 256 + 11] = 200   // pixel (11, 10)
        XCTAssertEqual(TerrainTiles.sample(tile, px: 11.5, py: 10.5), 200, accuracy: 0.001)
        XCTAssertEqual(TerrainTiles.sample(tile, px: 11.0, py: 10.5), 150, accuracy: 0.001)
        XCTAssertEqual(TerrainTiles.sample(tile, px: 200, py: 200), 100, accuracy: 0.001)
    }
}
