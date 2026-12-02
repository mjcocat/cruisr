#!/usr/bin/env python3
"""Trim Volt's controls parity file (JJRicks/volt ios/Parity/controls-v1.json, MIT) to what NaveeKit uses.

Usage: python3 tools/parity/trim-controls.py <path to volt>/ios/Parity/controls-v1.json \
           > NaveeKit/Tests/NaveeCoreTests/Parity/controls-trim.json

Keeps, for the owner's two models (a US unit of each), Volt's decision for every control key, and for each
value variant those decisions name, every probed value with Volt's verdict and frame bytes.
"""
import json, sys

MODELS = {"25382": "N2538000US1234567", "23452": "N2345000US1234567"}

src = json.load(open(sys.argv[1]))
s, keys = src["strings"], src["keys"]

def decision(tok):
    f = s[tok].split(",")
    return {"support": f[0], "reason": f[1], "evidence": f[2], "variant": f[3],
            "gate": [g for g in f[4].split("+") if g] if len(f) > 4 else []}

models, variant_ids = {}, set()
for pid, serial in MODELS.items():
    i = next(i for i, d in enumerate(src["descriptors"]) if d["pid"] == pid and d["serial"] == serial)
    t = [int(x) for x in s[src["rules"][i]].split()]
    rules = {}
    for j, k in enumerate(keys):
        # Each key has four decisions; [0] is the default view, [2] the view with Volt's experiments enabled.
        rules[k] = {"default": decision(t[j * 4]), "experimental": decision(t[j * 4 + 2])}
        for d in rules[k].values():
            if d["variant"] != "-": variant_ids.add(d["variant"])
    models[pid] = {"serial": serial, "rules": rules}

variants = {}
for v in src["variants"]:
    if v["id"] not in variant_ids: continue
    cases = []
    for probe, e in zip(v["probes"], v["expect"]):
        # "accepted,<flag>,<label>,<frame hex>" or "false,<flag>,<value>,!<reason>"
        ok, _, _, out = s[e].split(",", 3)
        cases.append({"value": probe, "accepted": ok == "true", "frame": out if ok == "true" else None})
    variants[v["id"]] = {"key": v["fields"].split(",")[0], "cases": cases}

json.dump({"format": "naveekit-parity-trim", "source": "JJRicks/volt ios/Parity/controls-v1.json (MIT)",
           "generator": src["generator"], "registryVersion": src["registryVersion"],
           "models": models, "variants": variants}, sys.stdout, indent=1, sort_keys=True)
print()
