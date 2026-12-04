#!/usr/bin/env python3
"""Trim Volt's controls parity file (JJRicks/volt ios/Parity/controls-v1.json, MIT) to what NaveeKit uses.

Usage: python3 tools/parity/trim-controls.py <path to volt>/ios/Parity/controls-v1.json \
           > NaveeKit/Tests/NaveeCoreTests/Parity/controls-trim.json

Keeps, for every model ID in ModelCatalog (a US unit of each where Volt has one; voltmodels.py), Volt's decision
for every control key, and for each value variant those decisions name, every probed value with Volt's verdict
and frame bytes.
"""
import json, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import voltmodels  # noqa: E402

src = json.load(open(sys.argv[1]))
s = src["strings"]

models, variant_ids = {}, set()
for pid in voltmodels.catalog_ids():
    if voltmodels.descriptor_index(src, pid) is None:
        continue
    rules = voltmodels.rules_for(src, pid)
    for views in rules.values():
        for d in views.values():
            if d["variant"] != "-": variant_ids.add(d["variant"])
    models[pid] = {"serial": voltmodels.serial_of(src, pid), "rules": rules}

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
