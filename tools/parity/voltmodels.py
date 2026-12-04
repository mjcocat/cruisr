"""Which Volt descriptor stands for each model NaveeKit knows, shared by trim-controls.py and gen-volt-rules.py.

Every advertised model ID in NaveeKit's ModelCatalog, each as the US unit Volt's export has for it (or, without
one, the first unit it lists). Cruisr picks rules by the advertised model ID alone, as Volt does before it knows the
region, so a US unit's rules stand for every region; the scooter's own firmware caps still apply.
"""
import re
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[2] / "NaveeKit/Sources/NaveeCore/ModelCatalog.swift"
# The owner's two models: their rules are hand-checked on hardware (Settings.swift), not generated.
OWNER = {"25382", "23452"}


def catalog_ids():
    return sorted(set(re.findall(r"(\d{5}): \(\"", CATALOG.read_text())))


def descriptor_index(src, pid):
    rows = [(i, d["serial"]) for i, d in enumerate(src["descriptors"]) if d["pid"] == pid]
    if not rows:
        return None
    us = [r for r in rows if r[1][8:10] == "US"]
    return (us or rows)[0][0]


def serial_of(src, pid):
    i = descriptor_index(src, pid)
    return None if i is None else src["descriptors"][i]["serial"]


def decision(s, tok):
    f = s[tok].split(",")
    return {"support": f[0], "reason": f[1], "evidence": f[2], "variant": f[3],
            "gate": [g for g in f[4].split("+") if g] if len(f) > 4 else []}


def rules_for(src, pid):
    """{key: {"default": decision, "experimental": decision}} for one model, from Volt's export."""
    s, keys = src["strings"], src["keys"]
    i = descriptor_index(src, pid)
    t = [int(x) for x in s[src["rules"][i]].split()]
    # Each key has four decisions; [0] is the default view, [2] the view with Volt's experiments enabled.
    return {k: {"default": decision(s, t[j * 4]), "experimental": decision(s, t[j * 4 + 2])} for j, k in enumerate(keys)}
