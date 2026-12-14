# Turn-by-turn navigation with a range check

**Navigate** (on the Home screen) gives you turn-by-turn directions plus a "miles to empty" bar that answers
one question all the way there: *will the charge get me to my destination?* It warns you, out loud if
you want, when the answer changes.

## What you see

**The map.** Navigate opens on a map around you (also reachable from the connect screen as **Plan a ride**,
so it works with the scooter off). Move it around, then:

- **Tap any place** on the map, **search** ("Where to?"), pick a **recent**, or **touch and hold** anywhere to
  drop a pin. A card shows how far it is in a straight line, the battery % you'd arrive with and come back
  with, and **Route** to get the real route preview below.
- **Places**: quick chips for Coffee, Restaurants, Parks, Beaches and Trails, and a **Places** dropdown with
  about 30 kinds of place people ride to, grouped as Eat and drink, Outdoors, Things to do, and Errands and
  getting around (groceries, pharmacies, train and bus stations, bike shops, restrooms…). Results come from
  the part of the map on screen, coloured teal (there and back), orange (one way only) or grey (out of
  range). Pan away and **Search this area** to look again.
- **Start somewhere else**: on any place card (a search result, a tapped place, a dropped pin) choose
  **Start here**. The range, place colours and routes are then worked out from there ("I'll take the
  scooter to the city and ride from there"). **Use my location** switches back. You can preview routes from
  a chosen start any time; **Start** becomes available once you're within about 300 m of it, or choose
  **Route from my location instead**.
- **Which scooter**: the card shows the scooter you're planning for (the connected one, else your ★ scooter,
  else the one seen most recently). With more than one saved scooter, tap its name to switch. Each scooter
  keeps its own last reading, and the range uses its model (battery size, tires).
- **The range shape** (teal): how far the charge reaches from here before hitting your reserve. **One way** is
  the default; **Round trip** shows how far out you can go and still get back. Not shown during navigation.
- **Battery slider**: plans with the live battery when connected, otherwise the last reading ("last reading,
  2 hr. ago"). Slide it to see a different charge: "if I leave now at 62%", "if I charge to 90%". It also
  applies to the route preview, which says so. Navigation itself always runs on the real battery.

How the shape is worked out (`NaveeCore/ReachPlanner.swift`, `RoadReachService` in `NavServices.swift`):
24 directions fan out from you.

1. **Instant estimate.** Each direction is sampled 16 times for terrain along a straight line and ridden as
   roads 1.3× longer (a typical street-network detour).
2. **Real roads.** Then, three at a time, Cruisr asks Apple Maps for a route toward a point far out in each
   direction (bike routing on iOS 26, so bike paths and trails count; roads avoiding highways before that),
   fetches terrain along it, and swaps it in. The card shows "Checking real roads: 9 of 24". Rivers without
   bridges, lakes, winding streets and trail networks all show up. If there's no route at all that way (open
   water), that direction is closed; if the route stops short (a shoreline), reach stops there too.

While real roads are still loading, the shape is drawn faint and dotted (it's the straight-line estimate,
which can't see water). Each real route is drawn where it actually goes: a route aimed east from the
lakefront runs along the shore, so its reach lands on the shore, not out over Lake Michigan, and a direction
with no route at all pulls the outline back to you. Routes are fetched out to the distance a full charge
could reach, so moving the battery slider (even to 100%) only re-runs the energy model along routes already
fetched; nothing new needs loading.

Along each direction the same energy model as the route check runs (weight, speed, hills, wind, cold pack,
your learned factor) until the reserve is hit; the straight-line distance to that point is the reach that
way. So the shape is shorter into the wind and uphill and longer downwind and downhill, while round trip
cancels the wind out. Routes and terrain are fetched once per spot (again after you move ~1.5 km); the
battery slider and scooter switch recompute on the phone instantly. A reading over an hour old says nothing about the pack's temperature on the ride, so today's air
temperature is used instead. It's an estimate; the route preview is the real check.

**Route preview.** Search for a place and you get the route on a map, distance / time / total climb, and the
range check:

- A verdict: *Plenty of charge* · *You'll make it, with little to spare* · *Ride under 15 mph to make it* ·
  *Not enough charge to get there*.
- The **range bar**. The fill shows how far your charge reaches along *this* route, and the hatched tail is
  your reserve. The flag marks the destination. If the flag sits inside the fill, you make it. If it sits
  past the fill, you don't, and the dashed red stretch is how far short you'd be.
- **Round trip**: what you'd have left after riding back.
- If you can't make it, the map shows the route in blue up to where the charge runs out, then in dashed red
  past it, with a ⚡︎ marker at the spot the battery hits 0%.
- If Apple's fastest route won't comfortably make it but one of its alternatives would, that one is picked
  automatically, and the screen says so.

**While riding.** A maneuver card (arrow, distance, instruction) sits on top, a map that follows you fills
the middle, and an energy panel is at the bottom: the range bar, ETA, distance to go, speed, battery %, and
the verdict. Voice prompts come about 30 s before a turn and again as you reach it. If you leave the route,
it reroutes.

**Range alerts.** These show as a banner, a haptic, a voice prompt and, when the phone is locked, a
notification.

| Alert | When |
| --- | --- |
| Arriving with about N% | You'll arrive above your reserve, but inside your warning buffer |
| Slow down to reach your destination | Not enough charge at your current pace, but enough if you stay under a speed, which the alert names |
| Not enough charge to get there | You'd run short even riding slowly; the alert says roughly how far short |
| Back on track | It recovered after a warning |

Alerts are debounced so they don't nag:

- A worse state has to last 10 s before you're told, so one hill or GPS glitch doesn't set one off.
- "Back on track" only comes after a warning, and only once the better state has held for 30 s.
- A warning that's still true is repeated every 3 min, or sooner if the speed you need to hold drops by
  3 km/h or more.

## How the estimate works (`NaveeCore/EnergyModel.swift`, `RangePlanner.swift`)

The estimate isn't based on a flat Wh/mile figure. The route is split into ~75 m stretches, and for each
one the model works out the battery energy needed to push you and the scooter along it:

- **Rolling resistance**: weight × tire coefficient. The UT5 Max's 12" off-road tubeless tires get a higher
  figure than the ST3 Pro's 10" tires.
- **Aerodynamic drag** at your speed *plus the headwind on that stretch*. Current wind and temperature come
  from Open-Meteo, with the 10 m forecast wind scaled down to rider height. Cold air is denser, so it costs
  more.
- **Climbing**, from a terrain profile along the route (AWS Terrain Tiles, ~57 m resolution). The profile is smoothed
  so DEM noise doesn't count as phantom hills. Descents give some energy back through regen, but never as
  much as the climb cost.
- **Drivetrain efficiency, stop-and-go overhead, and lights/controller draw.**

Usable energy is the pack's rated capacity (what the BMS reports, else the spec sheet: UT5 Max 716 Wh,
ST3 Pro 596.7 Wh) × battery health × a **cold-pack derate** (about −0.8% per °C below 20 °C, from the
pack's own temperature sensor). December in Chicago matters here.

**Calibration.** Without any tuning, the model with an 80 kg rider reproduces ERideHero's independent
ST3 Pro range tests to within 4%:

| Test | Measured | Model |
| --- | --- | --- |
| 12.1 mph avg | 29.7 mi | 31.0 mi |
| 15.2 mph avg | 24.9 mi | 25.5 mi |
| 19.8 mph avg | 19.2 mi | 18.9 mi |

**It learns you.** During a ride, two meters track the actual cost: integrated pack power (V × A) and the
battery %. The larger of the two is used, so a current sensor that under-reads can't make the estimate
optimistic. That actual cost is compared with what the physics predicted for the same stretch:

- **Live**, the forecast blends your saved factor with today's evidence. At first the saved factor
  dominates; after a few km, today's ride does (a headwind, a backpack, soft tires…).
- **After each ride** (if it was long enough), your long-term "consumption vs. model" factor moves 20%
  toward that ride's. You can see it and reset it under Navigate → Range settings.

The planned speed starts at your "usual cruising speed" setting. Once you're moving, your real (smoothed)
pace takes over.

## Settings (Navigate → Range settings)

Rider + gear weight, usual cruising speed, reserve % (default 5), warning buffer (warn below
reserve + buffer, default 15%), voice on/off, and the learned factor with a reset button.

## Platform notes

- **Bike routing** uses MapKit's `.cycling` directions on iOS 26+. On older iOS it falls back to road
  directions that avoid highways (walking routes can include stairs).
- **Background**: `Info.plist` adds the `location`, `audio` and `bluetooth-central` background modes, so
  guidance, voice prompts and battery readings keep going with the screen locked. The first time you start
  navigation, iOS asks for location and notification permission.
- **Bluetooth drops**: navigation is presented from the app root, so losing the scooter mid-ride doesn't end
  it. It carries on with GPS and the last battery reading, and the bar shows "last reading".
- **Demo mode**: start the demo, open Navigate, pick anywhere. Without location permission, routes start
  in downtown Chicago. The simulated rider moves along the route at the demo scooter's speed. The demo
  battery drains about 10× faster than a real one, so you'll watch the learned factor climb and the range
  warnings fire within a couple of minutes, which is a handy way to see the alerts.

## Tests

`NavigationTests.swift` has 25 tests and `ReachTests.swift` 12 more for the range map, all running on Linux/CI:

- the ST3 Pro calibration against the published range tests
- physics behaviour: speed, weight, hills, headwind vs tailwind, regen, cold pack
- map-matching, including out-and-back routes that overlap themselves
- elevation smoothing
- forecasts: progress, range-to-empty arithmetic, speed advice that actually arrives
- the trip energy meter
- alert debounce, repeat and recovery
- instruction parsing, spoken distances, prompt timing, off-route detection and arrival

## Not yet

- Charger stops (suggest a stop when it can't make it).
- Learning per drive mode (ECO vs SPORT).
- Tracking how temperature changes over a long ride.
- A Live Activity / Lock Screen widget for the range bar.

## Streets beside the routes

The outline joins where 24 routes run out of charge. Where every route shares one road (an island chain like the
Florida Keys, a valley with one highway) that outline is a thin sliver, and streets a few hundred metres off the
road are left out. So the map also shades a band along each route: at every point, as far as the charge still
left there would carry you down a side street (flat riding, 1.4x for real streets), up to 800 m. Round trip uses
half, since you have to get back. It costs no extra requests: it comes from the routes already fetched
(`ReachMap.corridor`).

Where Apple has no cycling directions (the Keys again), Cruisr asks for roads avoiding highways instead and
remembers the area for the session (`CyclingCoverage`).

