#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""AUTO helper edge stop (spec SoilFertilizer-auto-helper-edge-stop, B + C): does the bar catch the wrong fixes?

Each mutant is a plausible wrong version and must send a bar in BARS RED.
--list prints the ids; --only M1,M3 runs some.

Bars: the witness and guard bench, and the entry-point bar (the helper through
Sprayer.onStartWorkAreaProcessing).

Selection: run-tests.mjs --loads src/target/TargetFootprint.lua. A stale .bak next to a source means an earlier run
was killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_auto_helper_edge_stop.py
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
BARS = ['SF-auto_helper_edge_stop_test.lua', 'SF-73-target_entry_point_test.lua', 'SF-73-width_witness_spec_test.lua']
SELECT = ['--loads', 'src/target/TargetFootprint.lua']
FILES = {
    "FP": os.path.join(ROOT, *['src', 'target', 'TargetFootprint.lua']),
    "TA": os.path.join(ROOT, *['src', 'target', 'TargetApplication.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    # B, the witness
    ('W1', 'off-field cells refuse again (no edge rule)', 'FP',
     [('if c.onField == false and type(c.farmland) == "number" then', 'if false then', 1)]),
    ('W2', 'exactly 10% refused', 'FP',
     [('if edgeCore > F.EDGE_SHARE * coreCount then', 'if edgeCore >= F.EDGE_SHARE * coreCount then', 1)]),
    ('W3', 'share 20%', 'FP',
     [('F.EDGE_SHARE      = 0.10', 'F.EDGE_SHARE      = 0.20', 1)]),
    ('W4', 'share over all cells, ring included', 'FP',
     [('if edgeCore > F.EDGE_SHARE * coreCount then', 'if edgeCore > F.EDGE_SHARE * (count or 0) then', 1)]),
    ('W5', 'ring-only edge cells counted', 'FP',
     [('if core[key] then offCore[c.farmland] = (offCore[c.farmland] or 0) + 1 end',
       'offCore[c.farmland] = (offCore[c.farmland] or 0) + 1', 1)]),
    ('W6', 'not-buyable land not tolerated', 'FP',
     [('if id == 0 or id == notBuyable or onFarmlands[id] then', 'if id == 0 or onFarmlands[id] then', 1)]),
    ('W7', 'own-farmland verge not tolerated', 'FP',
     [('if id == 0 or id == notBuyable or onFarmlands[id] then', 'if id == 0 or id == notBuyable then', 1)]),
    ('W8', 'any off-field farmland tolerated', 'FP',
     [('if id == 0 or id == notBuyable or onFarmlands[id] then', 'if true then', 1)]),
    ('W9', 'fieldCells counts ring cells', 'FP',
     [('if core[key] then fieldCells = fieldCells + 1 end', 'fieldCells = fieldCells + 1', 1)]),
    ('W10', 'fieldCells set on an unfinished walk', 'FP',
     [('if count ~= nil then verdict.fieldCells = fieldCells end', 'verdict.fieldCells = fieldCells', 1)]),
    ('W11', 'nil farmland off field is an edge cell', 'FP',
     [('if c.onField == false and type(c.farmland) == "number" then', 'if c.onField == false then', 1)]),
    ('W12', 'nil field reading is off-field', 'FP',
     [('if c.onField == false and type(c.farmland) == "number" then', 'if c.onField ~= true and type(c.farmland) == "number" then', 1)]),
    ('W13', 'the refused plan does not carry fieldCells', 'TA',
     [('cropKey = cropKey, fieldCells = verdict.fieldCells })', 'cropKey = cropKey })', 1)]),
    ('W14', 'core walk with the ring (core = every cell)', 'FP',
     [('F.forEachCell(polys, grain, 0, terrainSize, function(_i, _j, _cx, _cz, key)',
       'F.forEachCell(polys, grain, F.GUARD_CELLS, terrainSize, function(_i, _j, _cx, _cz, key)', 1)]),
    # C, the guard
    ('G1', 'stop distance 0.2 m (about the old two cycles)', 'TA',
     [('TA.HELPER_STOP_DISTANCE = 10    -- metres', 'TA.HELPER_STOP_DISTANCE = 0.2    -- metres', 1)]),
    ('G2', 'stop distance 20 m', 'TA',
     [('TA.HELPER_STOP_DISTANCE = 10    -- metres', 'TA.HELPER_STOP_DISTANCE = 20    -- metres', 1)]),
    ('G3', 'no field ground counted (not neutral)', 'TA',
     [('        if plan.fieldCells == 0 then return "neutral" end\n', '', 1)]),
    ('G4', 'an unfinished walk is neutral', 'TA',
     [('if plan.fieldCells == 0 then return "neutral" end', 'if (plan.fieldCells or 0) == 0 then return "neutral" end', 1)]),
    ('G5', 'priming and unknown product reset', 'TA',
     [('if NOT_COUNTED[r] then return "paused" end', 'if NOT_COUNTED[r] then return "reset" end', 1)]),
    ('G6', 'a hold resets', 'TA',
     [('if plan.hold then return "paused" end', 'if plan.hold then return "reset" end', 1)]),
    ('G7', 'a reset keeps the stored position', 'TA',
     [('function TA.resetGuard(g) g.travel, g.lastX, g.lastZ = 0, nil, nil end', 'function TA.resetGuard(g) g.travel = 0 end', 1)]),
    ('G8', 'neutral cycles add travel', 'TA',
     [('    if kind == "neutral" then return false end\n', '', 1)]),
    ('G9', 'no jump bound', 'TA',
     [('    if step > TA.HELPER_STOP_DISTANCE then\n        g.travel = 0\n        return false\n    end\n', '', 1)]),
    ('G10', 'native-inactive is neutral', 'TA',
     [('if plan.nativeInactive then return "reset" end', 'if plan.nativeInactive then return "neutral" end', 1)]),
    ('G11', 'an accepted closure is neutral', 'TA',
     [('    if plan.hold then return "paused" end\n    return "reset"\n', '    return "paused"\n', 1)]),
    ('G12', 'primary progress ignored', 'TA',
     [('    if progress then return "reset" end\n', '', 1)]),
    ('G13', 'a work-area key change does not reset', 'TA',
     [('if key ~= nil and g.key ~= key then g.key = key; TA.resetGuard(g) end', 'if key ~= nil then g.key = key end', 1)]),
    ('G14', 'a dose does not reset the guard', 'TA',
     [('    if isAIActive(sprayer) then TA.resetGuard(st.guard) end\n', '', 1)]),
    ('G15', 'the stop does not clear the count', 'TA',
     [('    if g.travel >= TA.HELPER_STOP_DISTANCE then\n        TA.resetGuard(g)\n', '    if g.travel >= TA.HELPER_STOP_DISTANCE then\n', 1)]),
    ('G16', 'a refusal with no reason is counted', 'TA',
     [('        if #reasons == 0 then return "paused" end\n', '', 1)]),
    ('G17', 'paused cycles add no travel (the spec draft)', 'TA',
     [('    g.travel = (g.travel or 0) + step\n    if kind == "paused" then return false end\n',
       '    if kind == "paused" then return false end\n    g.travel = (g.travel or 0) + step\n', 1)]),
    ('G18', 'a paused cycle can stop the helper', 'TA',
     [('    if kind == "paused" then return false end\n', '', 1)]),
    ('G20', 'hand driving does not reset the guard', 'TA',
     [('    else\n        TA.resetGuard(st.guard)\n    end\n', '    end\n', 1)]),
    ('G21', 'fieldCells counts only cells of a supported living crop', 'FP',
     [('                if core[key] then fieldCells = fieldCells + 1 end\n', '', 1),
      ('            if not ck or not living then add("UNSUPPORTED_CROP") end\n',
       '            if not ck or not living then add("UNSUPPORTED_CROP") elseif core[key] then fieldCells = fieldCells + 1 end\n', 1)]),
    ('G19', 'a missing position keeps the old one', 'TA',
     [('        g.lastX, g.lastZ = nil, nil   -- the next readable cycle measures from itself\n', '', 1)]),
    # R-141 on #1225 (2026-12-15): NOZZLE_PARTIAL is paused and not counted (neutral)
    ('N1', 'NOZZLE_PARTIAL counted as before R-141', 'TA',
     [('TA.GUARD_NEUTRAL = { NOZZLE_PARTIAL = true }\n', 'TA.GUARD_NEUTRAL = {}\n', 1)]),
    ('N2', 'NOZZLE_PARTIAL paused (its travel counts) instead of neutral', 'TA',
     [('            if TA.GUARD_NEUTRAL[r] then return "neutral" end\n', '            if TA.GUARD_NEUTRAL[r] then return "paused" end\n', 1)]),
    ('N3', 'NOZZLE_PARTIAL resets the guard', 'TA',
     [('            if TA.GUARD_NEUTRAL[r] then return "neutral" end\n', '            if TA.GUARD_NEUTRAL[r] then return "reset" end\n', 1)]),
    ('N4', 'every refusal before the witness made neutral (boundary refusals no longer stop)', 'TA',
     [('        if plan.fieldCells == 0 then return "neutral" end\n', '        if plan.fieldCells == 0 or plan.geometry == nil or plan.reasons[1] == "FARM_ACCESS" then return "neutral" end\n', 1)]),
    ('N5', 'a neutral cycle (no field ground or NOZZLE_PARTIAL) adds its travel', 'TA',
     [('    if kind == "neutral" then return false end\n    g.travel = (g.travel or 0) + step\n',
       '    g.travel = (g.travel or 0) + step\n    if kind == "neutral" then return false end\n', 1)]),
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
    """(passed, failed, crashed, tail) over all bars. A Lua error on a bar line is a crash."""
    proc = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=HERE, capture_output=True, text=True)
    out = re.sub(r"\x1b\[[0-9;]*m", "", (proc.stdout or "") + (proc.stderr or ""))
    passed, failed, crashed, lines = 0, 0, False, []
    for bar in BARS:
        m = re.search(re.escape(bar) + r"([^\n(]*)\((\d+) passed, (\d+) failed", out)
        if not m:
            return None, None, False, out.strip()[-600:]
        crashed = crashed or "error" in m.group(1).lower()
        passed += int(m.group(2))
        failed += int(m.group(3))
        lines.append(m.group(0))
    return passed, failed, crashed, "; ".join(lines)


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
