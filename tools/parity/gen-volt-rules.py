#!/usr/bin/env python3
"""Generate NaveeKit's per-model control rules from Volt's controls export (JJRicks/volt
ios/Parity/controls-v1.json, MIT), for every model in ModelCatalog except the owner's two.

Usage: python3 tools/parity/gen-volt-rules.py <path to volt>/ios/Parity/controls-v1.json \
           > NaveeKit/Sources/NaveeCore/VoltModelRules.swift

Follows Volt's own choices: a control Volt offers by default is offered (confirmed where Volt verified it on that
model, else "official": the NAVEE app sends it there but no one has checked it), and a control Volt offers only
under its Experimental switch is offered only under Cruisr's. Gates and value lists are Volt's.
Not generated: the overall and drive-mode speed caps (dropped Dec 2026: on the owner's ST3 Pro the overall cap
cleared as soon as the throttle was released and the drive-mode cap was ignored; Top speed covers capping speed).
Also not generated: power assist (parking_assist) as an experiment. It works through the Boost button, and the models
where the official app hides it have none; a GT3 Max tester's scooter refused it (status 255, Dec 2026). It stays
on the models where the official app offers it.
Scheduled charging's start time uses the same command on every model; off the UT5 MAX the start must be a whole
local hour (Session.setChargeStart). Also generated: the models whose handlebar PIN command Volt knows (pinModels),
owner's models included, since the PIN screen sits outside the settings list.
"""
import json, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import voltmodels  # noqa: E402

# Cruisr's controls (Settings.swift), with the default values each one offers. A model whose Volt values match
# gets no value list of its own.
DEFAULTS = {
    "lock": ("toggle", None), "proximity_key": ("toggle", None), "cruise_control": ("toggle", None),
    "traction_control": ("toggle", None), "headlight": ("toggle", None), "auto_sensor": ("toggle", None),
    "turn_sound": ("toggle", None),
    "lock_expiry": ("choice", {1: "6 hours", 2: "12 hours", 3: "24 hours"}),
    "energy_recovery": ("choice", {0: "Off", 30: "Low", 60: "Medium", 90: "High"}),
    "acceleration": ("choice", {3: "Eco", 5: "Turbo"}),
    "maximum_speed": ("choice", {25: "25 km/h", 32: "32 km/h", 40: "40 km/h", 50: "50 km/h"}),
    "charge_limit": ("choice", {80: "80%", 85: "85%", 90: "90%", 95: "95%", 100: "100%"}),
    "display_units": ("choice", {0: "Miles / mph", 1: "Kilometers / km/h"}),
    "range_algorithm": ("choice", {0: "Theoretical", 1: "Actual riding", 2: "D-mode", 3: "Sport", 4: "Eco"}),
    "start_speed": ("level", (0, 5)),
    "hill_start_assist": ("toggle", None), "parking_assist": ("toggle", None),
    "hill_descent_control": ("toggle", None), "low_power": ("toggle", None),
    "line_light": ("toggle", None), "star_light": ("toggle", None),
    "line_pattern": ("choice", {0: "Always On", 1: "Sync with headlight", 2: "Breathing"}),
    "star_pattern": ("choice", {0: "Always On", 1: "Sync with headlight", 2: "Breathing"}),
    "line_color": ("choice", {0: "Ice blue", 1: "Red"}), "line_boost_color": ("choice", {0: "Ice blue", 1: "Red"}),
    "star_color": ("choice", {0: "Ice blue", 1: "Red"}), "star_boost_color": ("choice", {0: "Ice blue", 1: "Red"}),
    "overspeed_control": ("toggle", None), "long_range_mode": ("toggle", None), "timed_charging": ("toggle", None),
    "dual_drive": ("choice", {0: "Single motor", 1: "Dual motor"}),
    "prompt_tone": ("choice", {0: "Sound 1", 1: "Sound 2", 2: "Sound 3", 3: "Sound 4", 4: "Sound 5"}),
    "ambient_light_mode": ("choice", {0: "Off", 1: "On", 2: "Follow headlight"}),
    "logo_light": ("choice", {0: "Off", 1: "On", 2: "Follow headlight"}),
    "daytime_light": ("choice", {0: "Off", 1: "On", 2: "Follow headlight"}),
}
GATES = {"FRESH_STATUS": ".freshStatus", "STATIONARY": ".stationary", "MOTION_REPORT": ".stationary",
         "UNLOCKED": ".unlocked", "FIRMWARE_READ": ".firmwareRead", "PIN_ENABLED": ".pinEnabled"}
# Controls never offered as an experiment, only where the official app offers them (see the docstring).
NO_EXPERIMENT = {"parking_assist"}
# OWNER, BONDED, NO_WARNING: checked elsewhere or not parsed yet (ParityTests ignores them the same way).

src = json.load(open(sys.argv[1]))
s = src["strings"]
accepted = {}
for v in src["variants"]:
    acc = []
    for p, e in zip(v["probes"], v["expect"]):
        ok, _, label, _ = s[e].split(",", 3)
        if ok == "true": acc.append((p, label))
    accepted[v["id"]] = acc


def kind(key, variant):
    shape, default = DEFAULTS[key]
    acc = accepted[variant]
    values = [p for p, _ in acc]
    if shape == "toggle":
        assert sorted(values) == [0, 1], (key, variant, values)
        return "-"
    if shape == "choice":
        if set(values) == set(default): return "-"
        labels = {p: default.get(p, lab.replace(" estimate", "")) for p, lab in acc}
        return "c:" + "|".join(f"{labels[p]}={p}" for p in values)
    if shape == "level":
        lo, hi = min(values), max(values)
        assert values == list(range(lo, hi + 1)), (key, variant, values)
        return "-" if (lo, hi) == default else f"l:{lo}-{hi}"
    if shape == "speedCap":
        on = [p for p in values if p]
        lo, hi = min(on), max(on)
        assert 0 in values and on == list(range(lo, hi + 1)), (key, variant, values)
        return "-" if (lo, hi) == default else f"s:{lo}-{hi}"


pin_models = []
for pid in voltmodels.catalog_ids():
    if voltmodels.descriptor_index(src, pid) is None:
        continue
    v = voltmodels.rules_for(src, pid).get("pin")
    if v and "KNOWN_ENCODING" in (v["default"]["support"], v["experimental"]["support"]):
        pin_models.append(pid)

lines = []
for pid in voltmodels.catalog_ids():
    if pid in voltmodels.OWNER or voltmodels.descriptor_index(src, pid) is None:
        continue
    for key, views in sorted(voltmodels.rules_for(src, pid).items()):
        if key not in DEFAULTS:
            continue
        d, lab = views["default"], views["experimental"]
        if d["support"] == "KNOWN_ENCODING":
            ev, view = ("confirmed" if d["evidence"] == "VOLT_VERIFIED" else "official"), d
        elif lab["support"] == "KNOWN_ENCODING":
            ev, view = "experimental", lab
        else:
            continue
        if key in NO_EXPERIMENT:
            continue
        gates = sorted({GATES[g] for g in view["gate"] if g in GATES})
        lines.append(f"{key} {pid} {ev} {','.join(g.lstrip('.') for g in gates) or '-'} {kind(key, view['variant'])}")

print(f"""// GENERATED by tools/parity/gen-volt-rules.py from Volt's controls export (JJRicks/volt
// ios/Parity/controls-v1.json, registry version {src['registryVersion']}, MIT; see Tests/NaveeCoreTests/Parity/NOTICE.txt).
// Do not edit: change the generator or refresh the export, then regenerate. ParityTests checks every rule here.
//
// The control rules for every model NaveeKit knows except the owner's two (hand-checked in Settings.swift), the
// way Volt offers them: "official" = the NAVEE app sends it to this model, untested here; "confirmed" = Volt
// verified it on that model; "experimental" = only under Volt's (and Cruisr's) Experimental switch.
//
// One rule per line: <control> <model ID> <evidence> <gates> <values>. Values: "-" = the control's default list,
// c:<label>=<value>|… a list, l:<min>-<max> a level, s:<min>-<max> a speed cap (0 = off).

enum VoltModelRules {{
    /// Models whose handlebar PIN command (0x63) Volt knows. The PIN screen is offered only on these.
    static let pinModels: Set<Int> = [{", ".join(pin_models)}]

    static let table = \"\"\"
{chr(10).join(lines)}
\"\"\"

    /// Control key → model ID → rule.
    static let rules: [String: [Int: ModelRule]] = {{
        var out: [String: [Int: ModelRule]] = [:]
        for line in table.split(separator: "\\n") {{
            let f = line.split(separator: " ", maxSplits: 4).map(String.init)
            guard f.count == 5, let id = Int(f[1]), let evidence = Evidence(rawValue: f[2]) else {{ continue }}
            var gate: Gate = []
            if f[3] != "-" {{
                for g in f[3].split(separator: ",") {{
                    switch g {{
                    case "freshStatus": gate.insert(.freshStatus)
                    case "stationary": gate.insert(.stationary)
                    case "unlocked": gate.insert(.unlocked)
                    case "firmwareRead": gate.insert(.firmwareRead)
                    case "pinEnabled": gate.insert(.pinEnabled)
                    default: break
                    }}
                }}
            }}
            out[f[0], default: [:]][id] = ModelRule(evidence, gate, kind: kind(f[4]))
        }}
        return out
    }}()

    private static func kind(_ text: String) -> SettingKind? {{
        let body = String(text.dropFirst(2))
        let range = body.split(separator: "-").compactMap {{ Int($0) }}
        switch text.prefix(2) {{
        case "c:":
            return .choice(body.split(separator: "|").compactMap {{ item in
                let parts = item.split(separator: "=")
                guard parts.count == 2, let v = Int(parts[1]) else {{ return nil }}
                return SettingOption(String(parts[0]), v)
            }})
        case "l:" where range.count == 2: return .level(min: range[0], max: range[1])
        case "s:" where range.count == 2: return .speedCap(min: range[0], max: range[1])
        default: return nil
        }}
    }}
}}""")
