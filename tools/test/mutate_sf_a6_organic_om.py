#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Organic products add OM by their stable carbon (rule H, 1 % SOM in 0-23 cm): does the bar catch the wrong fixes?

11 mutants, each a plausible wrong version, and each must send SF-A6-organic_om_scale_spec_test.lua RED:

  M1  MANURE OM 0.04 cut 10x (0.004), no rule                           A1, B1, C1 (manure)
  M2  COMPOST stores its per-pass value 0.0104 (the #695 error)         A1, B1, C1 (compost)
  M3  CHICKEN_MANURE OM 0                                               A1, D1, H1
  M4  MANURE keeps OM 0.04; the rate goes to 283 L/ha instead           A1 (the per-litre value stays wrong)
  M5  LIQUIDMANURE per tonne, not per 1,000 L (0.000311)                A1, B1 (slurry, 1.11x)
  M6  COMPOST sized per 1,000 L (x0.60)                                 A1, B1 (compost)
  M7  the OM gain divided by days per month                             F1
  M8  straw and plough residue OM rescaled 10x, decay unchanged (D2 b)  G1
  M9  the panel keeps the 8 % rule for organics                         H1, H2
  M10  the panel shows the OM row for any product                       H4
  M11  draw() does not pass the product name to activeNutrientRows                          H7

M1 to M7 are the plausible wrong builds of the spec (section 9): a 10x cut with no rule,
the per-pass value stored as the coefficient (the #695 error), OM 0, the rate changed
instead of the OM, a per-tonne value for an engine liquid, compost sized in litres, and
a divide by days per month. M8 rescales straw, residue and plough oxidation without the
decay rebase. M9 to M11 break the sprayer info panel rule (D6).

Selection: run-tests.mjs --loads src/config/Constants.lua --loads src/ui/SoilSprayerInfoPanel.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_a6_organic_om.py   (--list prints the ids; --only M1,M3 runs some)
"""
import hashlib
import io
import os
import re
import shutil
import subprocess
import sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
BAR = 'SF-A6-organic_om_scale_spec_test.lua'
SELECT = ['--loads', 'src/config/Constants.lua', '--loads', 'src/ui/SoilSprayerInfoPanel.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "CONST": os.path.join(ROOT, *['src', 'config', 'Constants.lua']),
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "PANEL": os.path.join(ROOT, *['src', 'ui', 'SoilSprayerInfoPanel.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'MANURE OM 0.04 cut 10x (0.004), no rule', 'CONST',
     [('MANURE            = { N=0.53, P=0.25,  K=0.45, OM=0.000809 }', 'MANURE            = { N=0.53, P=0.25,  K=0.45, OM=0.004 }', 1)]),
    ('M2', 'COMPOST stores its per-pass value 0.0104 (the #695 error)', 'CONST',
     [('COMPOST           = { N=0.74, P=0.55, K=0.55, OM=0.00208 }', 'COMPOST           = { N=0.74, P=0.55, K=0.55, OM=0.0104 }', 1)]),
    ('M3', 'CHICKEN_MANURE OM 0', 'CONST',
     [('CHICKEN_MANURE    = { N=3.70, P=2.80, K=2.78, OM=0.00145 }', 'CHICKEN_MANURE    = { N=3.70, P=2.80, K=2.78, OM=0 }', 1)]),
    ('M4', 'MANURE keeps OM 0.04; the rate goes to 283 L/ha instead', 'CONST',
     [('MANURE            = { N=0.53, P=0.25,  K=0.45, OM=0.000809 }', 'MANURE            = { N=0.53, P=0.25,  K=0.45, OM=0.04 }', 1), ('MANURE            = { value = 14000.0, unit = "liquid" }', 'MANURE            = { value = 283.0, unit = "liquid" }', 1)]),
    ('M5', 'LIQUIDMANURE per tonne, not per 1,000 L (0.000311)', 'CONST',
     [('LIQUIDMANURE      = { N=0.50, P=0.35,  K=0.65, OM=0.000280 }', 'LIQUIDMANURE      = { N=0.50, P=0.35,  K=0.65, OM=0.000311 }', 1)]),
    ('M6', 'COMPOST sized per 1,000 L (x0.60)', 'CONST',
     [('COMPOST           = { N=0.74, P=0.55, K=0.55, OM=0.00208 }', 'COMPOST           = { N=0.74, P=0.55, K=0.55, OM=0.00125 }', 1)]),
    ('M7', 'the OM gain divided by days per month', 'SFS',
     [('if entry.OM then field.organicMatter = math.max(0, math.min(limits.ORGANIC_MATTER_MAX, field.organicMatter + entry.OM * factor * tunFert)) end', 'if entry.OM then field.organicMatter = math.max(0, math.min(limits.ORGANIC_MATTER_MAX, field.organicMatter + entry.OM * factor * tunFert / ((g_currentMission.environment and g_currentMission.environment.daysPerPeriod) or 1))) end', 1)]),
    ('M8', 'straw and plough residue OM rescaled 10x, decay unchanged (D2 b)', 'CONST',
     [('    OM_RATE = 0.06,', '    OM_RATE = 0.006,', 1), ('SoilConstants.RESIDUE_INCORPORATION = {\n    OM = 0.15,', 'SoilConstants.RESIDUE_INCORPORATION = {\n    OM = 0.015,', 1)]),
    ('M9', 'the panel keeps the 8 % rule for organics', 'PANEL',
     [('if v > 0 and (v >= threshold or (isOrganic and nd.profileKey == "OM")) then', 'if v > 0 and v >= threshold then', 1)]),
    ('M10', 'the panel shows the OM row for any product', 'PANEL',
     [('if v > 0 and (v >= threshold or (isOrganic and nd.profileKey == "OM")) then', 'if v > 0 and (v >= threshold or (nd.profileKey == "OM")) then', 1)]),
    ('M11', 'draw() does not pass the product name to activeNutrientRows', 'PANEL',
     [('local activeRows = SoilSprayerInfoPanel.activeNutrientRows(profile, fillType and fillType.name)', 'local activeRows = SoilSprayerInfoPanel.activeNutrientRows(profile, nil)', 1)]),
]


def read(path):
    with io.open(path, "r", encoding="utf-8", newline="") as fh:
        return fh.read()


def write(path, s):
    with io.open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(s)


def digest(path):
    return hashlib.sha256(read(path).encode("utf-8")).hexdigest()[:12]


def run_bar():
    """(passed, failed, crashed, tail). A Lua error on the bar line is a crash."""
    proc = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=HERE, capture_output=True, text=True)
    out = re.sub(r"\x1b\[[0-9;]*m", "", (proc.stdout or "") + (proc.stderr or ""))
    m = BAR_RE.search(out)
    if not m:
        return None, None, False, out.strip()[-600:]
    crashed = "error" in m.group(1).lower()
    return int(m.group(2)), int(m.group(3)), crashed, m.group(0)


def apply(src, edits):
    for needle, repl, count in edits:
        n = src.count(needle)
        if n != count:
            crlf = needle.replace("\n", "\r\n")
            if src.count(crlf) != count:
                return None, "needle found %d time(s), expected %d: %r" % (n, count, needle[:60])
            needle, repl = crlf, repl.replace("\n", "\r\n")
        src = src.replace(needle, repl, count)
    return src, ""


def main(argv):
    if "--list" in argv:
        print(" ".join(m[0] for m in MUTATIONS))
        return 0
    only = None
    if "--only" in argv:
        only = set(argv[argv.index("--only") + 1].split(","))
        unknown = only - {m[0] for m in MUTATIONS}
        if unknown:
            print("ABORT: unknown mutant id(s): %s" % ", ".join(sorted(unknown)))
            return 1
    files = sorted(set(FILES.values()))
    stale = [f + ".bak" for f in files if os.path.exists(f + ".bak")]
    if stale:
        print("ABORT: a stale backup exists (an earlier run was killed mid-mutant): %s\n"
              "Restore the source from it (or from git) and delete it first." % ", ".join(stale))
        return 1
    base = {f: digest(f) for f in files}
    p, f, crashed, tail = run_bar()
    if p is None or crashed or f != 0 or p == 0:
        print("ABORT: the bar is not green before mutating.\n" + tail)
        return 1
    print("baseline        : %d passed, %d failed\n" % (p, f))

    killed, survived, unapplied = 0, [], []
    for mid, name, key, edits in MUTATIONS:
        if only is not None and mid not in only:
            continue
        label = "%s %s" % (mid, name)
        path = FILES[key]
        base_src = read(path)
        mutated, why = apply(base_src, edits)
        if mutated is None or mutated == base_src:
            unapplied.append(label)
            print("  %-48s MUTATION DID NOT APPLY (%s)" % (label, why or "no change"))
            continue
        shutil.copyfile(path, path + ".bak")
        try:
            write(path, mutated)
            mp, mf, mcrash, mtail = run_bar()
        finally:
            shutil.copyfile(path + ".bak", path)
            os.remove(path + ".bak")
        if mf is None:
            print("  %-48s DID NOT RUN\n%s" % (label, mtail))
            survived.append(label)
        elif mcrash:
            killed += 1
            print("  %-48s KILLED (the bar crashed: %s)" % (label, mtail))
        elif mf > 0:
            killed += 1
            print("  %-48s KILLED (%d red)" % (label, mf))
        else:
            survived.append(label)
            print("  %-48s SURVIVED" % label)

    if any(digest(f) != base[f] for f in files):
        print("\nRESULT: restore FAILED, a file is not byte-identical.")
        return 1
    p2, f2, c2, _ = run_bar()
    print("\nafter restore   : %d passed, %d failed (sources byte-identical)" % (p2, f2))
    if c2 or f2 != 0 or p2 != p:
        print("RESULT: the bar is not green again after restore.")
        return 1
    if unapplied or survived:
        print("RESULT: %d killed, %d SURVIVED, %d unapplied.%s%s" % (
            killed, len(survived), len(unapplied),
            (" Survived: " + "; ".join(survived) + ".") if survived else "",
            (" Not applied (a red result would be unattributable): " + "; ".join(unapplied) + ".") if unapplied else ""))
        return 1
    print("RESULT: %d killed, 0 survived, 0 unapplied." % killed)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
