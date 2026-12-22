#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""The two machine views (#1285): does the bar catch the wrong versions?

23 mutants, each a plausible wrong version, and each must send SF-1285-machine_views_test.lua RED.
Selection: run-tests.mjs --loads src/ui/SoilHarvesterPanel.lua. A stale .bak next to a source
means an earlier run was killed mid-mutant; the script refuses to start until it is restored.
Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.

Run from tools/test:  python3 mutate_sf_1285_machine_views.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-1285-machine_views_test.lua'
SELECT = ['--loads', 'src/ui/SoilHarvesterPanel.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "FM": os.path.join(ROOT, *['src', 'SoilFertilityManager.lua']),
    "SP": os.path.join(ROOT, *['src', 'ui', 'SoilSprayerInfoPanel.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'the rate key ignores the root vehicle', 'FM',
     [('local rateVehicleId = (((root and root ~= sprayer) and (root.id or 0)) or sprayer.id) or 0', 'local rateVehicleId = sprayer.id', 1)]),
    ('M2', 'a root with no id keys nil, not 0', 'FM',
     [('local rateVehicleId = (((root and root ~= sprayer) and (root.id or 0)) or sprayer.id) or 0', 'local rateVehicleId = (((root and root ~= sprayer) and root.id) or sprayer.id) or 0', 1)]),
    ('M3', 'a target view of another applicator is offered', 'FM',
     [(' and hud._cachedSprayer == sprayer then', '  then', 1)]),
    ('M4', "the target view is the HUD's own table", 'FM',
     [('view.targetView = SoilFertilityManager._copyPlain(hud._cachedTargetView, 0)', 'view.targetView = hud._cachedTargetView', 1)]),
    ('M5', 'the target view copy is shallow', 'FM',
     [('if getmetatable(v) ~= nil or depth > 6 then return nil end', 'if getmetatable(v) ~= nil or depth > 0 then return nil end', 1)]),
    ('M6', 'the nutrient rows are never filled', 'FM',
     [('view.nutrientRows[#view.nutrientRows + 1] = nd.label', 'local _ = nd.label', 1)]),
    ('M7', 'the row filter keeps trace nutrients', 'SP',
     [('local threshold = maxProfileVal * 0.08', 'local threshold = 0', 1)]),
    ('M8', 'the row filter drops a nutrient at exactly 8 percent', 'SP',
     [('if v > 0 and v >= threshold then', 'if v > 0 and v > threshold then', 1)]),
    ('M9', "the base rate is the HUD's own table", 'FM',
     [('if base ~= nil then view.baseRate = { value = base.value, unit = base.unit } end', 'view.baseRate = base', 1)]),
    ('M10', 'the rate index is read with the vehicle id, not the rate key', 'FM',
     [('view.rateIndex      = rm:getIndex(rateVehicleId)', 'view.rateIndex      = rm:getIndex(sprayer.id)', 1)]),
    ('M11', 'auto mode is always false', 'FM',
     [('view.autoMode       = rm:getAutoMode(rateVehicleId)', 'view.autoMode       = false', 1)]),
    ('M12', 'a field left from another combine feeds the estimate', 'FM',
     [('local info = (panel._cachedCombine == combine) and panel._fieldInfo or nil', 'local info = panel._fieldInfo', 1)]),
    ('M13', 'the session litres are left out', 'FM',
     [('view.sessionGrainLitres = panel._sessGrainL\n', '', 1)]),
    ('M14', 'the combine is left out of the harvest view', 'FM',
     [('local view = { vehicle = combine }', 'local view = { }', 1)]),
    ('M15', 'a throwing HUD reaches the caller', 'FM',
     [('local ok, view = pcall(SoilFertilityManager._buildSprayerView, self)\n    if not ok then\n        SoilFertilityManager._viewFailed("getSprayerView", view)\n        return nil\n    end\n    return view', 'return SoilFertilityManager._buildSprayerView(self)', 1)]),
    ('M16', 'the crop is read without the tank', 'FM',
     [('local crop = panel:getCropFillType(combine, tank)', 'local crop = panel:getCropFillType(combine, nil)', 1)]),
    ('M17', 'the panel draws with its own inline filter again', 'SP',
     [('local activeRows = SoilSprayerInfoPanel.activeNutrientRows(profile, fillType and fillType.name)', 'local activeRows = {}', 1)]),
    ('M18', 'the session field id is left out', 'FM',
     [('view.sessionFieldId     = panel._lastHarvFId\n', '', 1)]),
    ('M19', "a past harvest's session litres are reported for any combine", 'FM',
     [('    if panel._cachedCombine == combine then\n        view.sessionGrainLitres', '    if true then\n        view.sessionGrainLitres', 1)]),
    ('M20', 'a table past the depth limit is handed over live', 'FM',
     [('if getmetatable(v) ~= nil or depth > 6 then return nil end', 'if getmetatable(v) ~= nil then return nil end\n    if depth > 6 then return v end', 1)]),
    ('M21', 'an object with a metatable is copied', 'FM',
     [('if getmetatable(v) ~= nil or depth > 6 then return nil end', 'if depth > 6 then return nil end', 1)]),
    ('M22', 'an applicator with no id keys nil', 'FM',
     [('or sprayer.id) or 0', 'or sprayer.id)', 1)]),
    ('M23', 'a failure is logged every time', 'FM',
     [('    if SoilFertilityManager._viewFailedLogged[name] then return end\n', '', 1)]),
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
