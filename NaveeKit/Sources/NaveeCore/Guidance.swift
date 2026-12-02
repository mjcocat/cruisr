// Turn-by-turn guidance logic, independent of MapKit: which maneuver is next, how far away, when to speak,
// when the rider has left the route, and when they've arrived. The app feeds it route steps (from
// MKDirections) and matched GPS positions; everything here is deterministic and unit-tested.

public enum ManeuverKind: String, Equatable, Codable {
    case depart, straight, slightLeft, left, sharpLeft, slightRight, right, sharpRight, uTurn
    case roundabout, merge, keepLeft, keepRight, arrive

    /// Best-effort classification of an MKRoute.Step instruction (Apple gives text, not a maneuver enum).
    public static func classify(_ instruction: String, isLast: Bool = false) -> ManeuverKind {
        let s = instruction.lowercased()
        if isLast || s.contains("destination") || s.hasPrefix("arrive") { return .arrive }
        if s.contains("u-turn") || s.contains("make a u") { return .uTurn }
        if s.contains("roundabout") || s.contains("traffic circle") || s.contains("rotary") { return .roundabout }
        if s.contains("sharp left") { return .sharpLeft }
        if s.contains("sharp right") { return .sharpRight }
        if s.contains("slight left") || s.contains("bear left") { return .slightLeft }
        if s.contains("slight right") || s.contains("bear right") { return .slightRight }
        if s.contains("keep left") { return .keepLeft }
        if s.contains("keep right") { return .keepRight }
        if s.contains("merge") { return .merge }
        if s.contains("turn left") || s.hasPrefix("left") { return .left }
        if s.contains("turn right") || s.hasPrefix("right") { return .right }
        if s.hasPrefix("head") || s.hasPrefix("start") || s.hasPrefix("proceed") { return .depart }
        return .straight
    }

    /// SF Symbol for the maneuver banner.
    public var symbolName: String {
        switch self {
        case .depart, .straight: return "arrow.up"
        case .slightLeft, .keepLeft: return "arrow.up.left"
        case .left: return "arrow.turn.up.left"
        case .sharpLeft: return "arrow.down.left"
        case .slightRight, .keepRight: return "arrow.up.right"
        case .right: return "arrow.turn.up.right"
        case .sharpRight: return "arrow.down.right"
        case .uTurn: return "arrow.uturn.down"
        case .roundabout: return "arrow.triangle.turn.up.right.circle"
        case .merge: return "arrow.merge"
        case .arrive: return "mappin.and.ellipse"
        }
    }
}

/// One maneuver on the route. `atM` is where along the route it happens.
public struct NavStep: Equatable, Codable {
    public var instruction: String
    public var atM: Double
    public var kind: ManeuverKind
    public init(instruction: String, atM: Double, kind: ManeuverKind) {
        self.instruction = instruction; self.atM = atM; self.kind = kind
    }

    /// Build steps from MKRoute.Step-like pairs (instruction, step distance in m). Apple's step *i* begins
    /// where step *i−1* ends, and its instruction describes the maneuver at its start; step 0 is "start".
    public static func fromRouteSteps(_ steps: [(instruction: String, distanceM: Double)]) -> [NavStep] {
        var out: [NavStep] = [], at = 0.0
        for (i, s) in steps.enumerated() {
            let text = s.instruction.trimmingCharactersInWhitespace()
            if !text.isEmpty {
                out.append(NavStep(instruction: text, atM: at, kind: ManeuverKind.classify(text, isLast: i == steps.count - 1 && i > 0)))
            }
            at += s.distanceM
        }
        if out.last?.kind != .arrive { out.append(NavStep(instruction: "Arrive at your destination", atM: at, kind: .arrive)) }
        return out
    }

    /// Better: place each maneuver where its step's own geometry starts on the route line. Summing Apple's
    /// step lengths drifts from the polyline (rounding, a zero-length first step, curved approaches), which
    /// makes prompts fire early. Falls back to the running sum when a step has no start point or it doesn't
    /// land near the route.
    public static func fromRouteSteps(_ steps: [(instruction: String, distanceM: Double, start: GeoPoint?)],
                                      path: RoutePath) -> [NavStep] {
        var out: [NavStep] = [], sum = 0.0, last = 0.0
        for (i, s) in steps.enumerated() {
            var at = sum
            if let p = s.start, let m = path.match(p, hintM: last, behindM: 1, aheadM: max(300, (sum - last) * 2 + 300)),
               m.offsetM < 40 {
                at = m.alongM
            }
            at = max(at, last)
            let text = s.instruction.trimmingCharactersInWhitespace()
            if !text.isEmpty {
                out.append(NavStep(instruction: text, atM: at, kind: ManeuverKind.classify(text, isLast: i == steps.count - 1 && i > 0)))
            }
            last = at
            sum = at + s.distanceM
        }
        let end = path.lengthM > 0 ? path.lengthM : sum
        if out.last?.kind != .arrive { out.append(NavStep(instruction: "Arrive at your destination", atM: end, kind: .arrive)) }
        else { out[out.count - 1].atM = end }     // "you have arrived" belongs at the end of the line
        return out
    }
}

extension String {
    func trimmingCharactersInWhitespace() -> String {
        var s = Substring(self)
        while let f = s.first, f.isWhitespace { s.removeFirst() }
        while let l = s.last, l.isWhitespace { s.removeLast() }
        return String(s)
    }
}

/// Speakable / displayable distances, rounded the way nav apps do it.
public enum NavDistance {
    /// "0.3 mi", "800 ft", "450 m", "1.2 km".
    public static func short(_ m: Double, metric: Bool) -> String {
        let m = max(0, m)
        if metric {
            if m < 1000 { return "\(roundTo(m, m < 100 ? 10 : 50)) m" }
            return oneDecimal(m / 1000) + " km"
        }
        let feet = m * 3.28084
        if feet < 1000 { return "\(roundTo(feet, feet < 300 ? 25 : 100)) ft" }
        return oneDecimal(m / 1609.344) + " mi"
    }

    /// "In 800 feet", "In a quarter mile", "In 400 meters" — for the voice.
    public static func spoken(_ m: Double, metric: Bool) -> String {
        if metric {
            if m < 1000 { return "In \(roundTo(m, m < 100 ? 10 : 50)) meters" }
            return "In " + oneDecimal(m / 1000) + " kilometers"
        }
        let miles = m / 1609.344
        if miles >= 0.9 { return "In " + oneDecimal(miles) + (miles < 1.05 ? " mile" : " miles") }
        if miles >= 0.65 { return "In three quarters of a mile" }
        if miles >= 0.4 { return "In half a mile" }
        if miles >= 0.2 { return "In a quarter mile" }
        return "In \(roundTo(m * 3.28084, 100)) feet"
    }

    static func roundTo(_ v: Double, _ step: Double) -> Int { max(Int(step), Int((v / step).rounded() * step)) }
    static func oneDecimal(_ v: Double) -> String {
        let tenths = Int((v * 10).rounded())
        return "\(tenths / 10).\(tenths % 10)"
    }
}

/// What the guidance wants the app to do after a position update.
public struct GuidanceUpdate: Equatable {
    public var nextStepIndex: Int            // index into steps of the upcoming maneuver
    public var distanceToNextM: Double
    public var remainingM: Double
    public var speak: String?                // a voice prompt to say now, if any
    public var offRoute: Bool                // true once → app should reroute
    public var arrived: Bool
}

/// Tracks progress along one route. Prompts are tuned for scooter speeds (~15–30 km/h): an early heads-up
/// about 30 s out (scaled with speed, 150–400 m) and a "now" prompt ~8 s out (min 30 m).
public struct GuidanceTracker {
    public let steps: [NavStep]
    public let routeLengthM: Double
    public var metric: Bool

    public private(set) var alongM: Double = 0
    private var nextIndex = 1
    private var earlyDone = Set<Int>()
    private var nowDone = Set<Int>()
    private var offRouteCount = 0
    private var arrivedFlag = false
    private var lastSpokeAtM = -Double.infinity

    /// Two maneuvers closer than this are announced together ("Turn left, then turn right").
    public var combineWithinM: Double = 70
    /// No heads-up prompt within this distance of the previous prompt (avoids a burst of speech).
    public var minGapM: Double = 50

    /// Off-route when this far from the line on `offRouteFixes` consecutive good fixes.
    public var offRouteM: Double = 35
    public var offRouteFixes = 3

    public init(steps: [NavStep], routeLengthM: Double, metric: Bool) {
        self.steps = steps; self.routeLengthM = routeLengthM; self.metric = metric
        nextIndex = steps.count > 1 ? 1 : 0
    }

    /// The opening prompt ("Head north on Main St, then in 0.3 mi turn left"). It already names the first
    /// maneuver, so that maneuver's heads-up is marked as said — only its "turn now" prompt follows.
    public mutating func departurePrompt() -> String? {
        guard let first = steps.first else { return nil }
        lastSpokeAtM = 0
        guard steps.count > 1 else { return first.instruction }
        let next = steps[1]
        let d = next.atM - first.atM
        earlyDone.insert(1)
        if next.kind == .arrive { return "\(first.instruction). Your destination is \(NavDistance.spoken(d, metric: metric).lowercased().dropFirst(3)) ahead." }
        return "\(first.instruction), then \(NavDistance.spoken(d, metric: metric).lowercased()), \(lowerFirst(next.instruction))."
    }

    /// Feed a map-matched position. `accuracyM` is the GPS horizontal accuracy; poor fixes never trigger
    /// off-route. `speedKmh` scales prompt timing.
    public mutating func update(match: RouteMatch, accuracyM: Double, speedKmh: Double) -> GuidanceUpdate {
        // Progress only moves forward (small GPS jitter backwards is ignored).
        if match.alongM > alongM || alongM - match.alongM > 80 { alongM = max(0, match.alongM) }

        if match.offsetM > offRouteM && accuracyM <= max(25, match.offsetM * 0.6) { offRouteCount += 1 }
        else if match.offsetM <= offRouteM * 0.7 { offRouteCount = 0 }
        let offRoute = offRouteCount >= offRouteFixes

        while nextIndex < steps.count - 1, steps[nextIndex].atM <= alongM + 5 { nextIndex += 1 }
        let remaining = max(0, routeLengthM - alongM)
        if !arrivedFlag, remaining <= 20 || (steps.last.map { alongM >= $0.atM - 20 } ?? false) { arrivedFlag = true }

        var speak: String?
        if nextIndex < steps.count, !offRoute {
            let step = steps[nextIndex]
            let d = max(0, step.atM - alongM)
            let v = max(4, speedKmh / 3.6)
            let early = min(400, max(150, v * 30)), now = max(30, v * 8)
            if arrivedFlag, step.kind == .arrive, !nowDone.contains(nextIndex) {
                nowDone.insert(nextIndex); speak = "You have arrived."
            } else if d <= now, !nowDone.contains(nextIndex), step.kind != .arrive {
                nowDone.insert(nextIndex); earlyDone.insert(nextIndex)
                speak = step.instruction
                // A second maneuver right after this one: say it now, there won't be time later.
                let j = nextIndex + 1
                if j < steps.count, steps[j].atM - step.atM < combineWithinM {
                    earlyDone.insert(j)
                    if steps[j].kind == .arrive {
                        speak! += ", then you'll arrive at your destination"; nowDone.insert(j)
                    } else {
                        speak! += ", then \(lowerFirst(steps[j].instruction))"
                        nowDone.insert(j)     // already said — don't repeat it a few seconds later
                    }
                }
            } else if d <= early, d > now * 1.5, !earlyDone.contains(nextIndex), alongM - lastSpokeAtM >= minGapM {
                earlyDone.insert(nextIndex)
                speak = step.kind == .arrive
                    ? "Your destination is \(NavDistance.spoken(d, metric: metric).lowercased().dropFirst(3)) ahead."
                    : "\(NavDistance.spoken(d, metric: metric)), \(lowerFirst(step.instruction))."
            }
            if speak != nil { lastSpokeAtM = alongM }
        }
        let next = min(nextIndex, max(0, steps.count - 1))
        return GuidanceUpdate(nextStepIndex: next,
                              distanceToNextM: steps.isEmpty ? remaining : max(0, steps[next].atM - alongM),
                              remainingM: remaining, speak: speak, offRoute: offRoute, arrived: arrivedFlag)
    }

    private func lowerFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.lowercased() + s.dropFirst()
    }
}

/// Makes Apple's terse instruction text read naturally aloud: "Turn left onto N Michigan Ave" →
/// "Turn left onto North Michigan Avenue". Display text keeps the short form.
public enum SpokenText {
    static let suffixes: [String: String] = [
        "Ave": "Avenue", "Av": "Avenue", "Blvd": "Boulevard", "Rd": "Road", "Dr": "Drive", "Ln": "Lane",
        "Ct": "Court", "Pl": "Place", "Pkwy": "Parkway", "Hwy": "Highway", "Expy": "Expressway", "Fwy": "Freeway",
        "Ter": "Terrace", "Cir": "Circle", "Trl": "Trail", "Sq": "Square", "Rte": "Route", "Mt": "Mount",
    ]
    static let directions: [String: String] = [
        "N": "North", "S": "South", "E": "East", "W": "West",
        "NE": "Northeast", "NW": "Northwest", "SE": "Southeast", "SW": "Southwest",
    ]

    public static func expand(_ text: String) -> String {
        // Split into word / non-word runs so punctuation and spacing survive untouched.
        var tokens: [String] = []
        var current = "", inWord = false
        for ch in text {
            let w = ch.isLetter || ch.isNumber || ch == "."
            if w != inWord, !current.isEmpty { tokens.append(current); current = "" }
            inWord = w; current.append(ch)
        }
        if !current.isEmpty { tokens.append(current) }

        func isWord(_ t: String) -> Bool { t.first.map { $0.isLetter || $0.isNumber } ?? false }
        let wordIdx = tokens.indices.filter { isWord(tokens[$0]) }
        for (n, i) in wordIdx.enumerated() {
            let raw = tokens[i]
            let bare = raw.hasSuffix(".") ? String(raw.dropLast()) : raw
            let hasNext = n + 1 < wordIdx.count
            let hasPrev = n > 0
            if let d = directions[bare], hasNext {
                tokens[i] = d                                   // "N Michigan" → "North Michigan"
            } else if let d = directions[bare], hasPrev, !hasNext {
                tokens[i] = d                                   // "Lake Shore Dr N" → "… North"
            } else if bare == "St" {
                tokens[i] = hasNext && isCapitalised(tokens[wordIdx[n + 1]]) && !isStreetEnd(n, wordIdx, tokens)
                    ? "Saint" : "Street"                        // "St Charles Rd" vs "Main St"
            } else if let s = suffixes[bare], hasPrev {
                tokens[i] = s
            }
        }
        return tokens.joined()
    }

    private static func isCapitalised(_ s: String) -> Bool { s.first?.isUppercase ?? false }

    /// "St" followed only by a direction ("Main St N") is still a street.
    private static func isStreetEnd(_ n: Int, _ idx: [Int], _ tokens: [String]) -> Bool {
        n + 1 == idx.count - 1 && directions[tokens[idx[n + 1]]] != nil
    }
}
