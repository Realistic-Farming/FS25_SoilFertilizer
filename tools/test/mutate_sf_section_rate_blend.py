#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Section rate blend (Variable Rate and See & Spray graduated): does the bar catch the wrong fixes?

Each mutant is a plausible wrong version and must send a bar in BARS RED.
--list prints the ids; --only M1,M3 runs some.

The bar drives the real hooks through Sprayer.onStartWorkAreaProcessing.

Selection: run-tests.mjs --loads src/SoilSensorManager.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_section_rate_blend.py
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
BARS = ['SF-section_rate_blend_spec_test.lua', 'MAINT-232-section_sample_spec_test.lua', 'SF-section_rate_weight_share_test.lua']
SELECT = ['--loads', 'src/SoilSensorManager.lua']
FILES = {
    "HM": os.path.join(ROOT, *['src', 'hooks', 'HookManager.lua']),
    "SSM": os.path.join(ROOT, *['src', 'SoilSensorManager.lua']),
}

VR_PREV = 'local prevRate = (prevRates and prevRates[section]) or rate'
SS_PREV = 'local prev = (prevRates and prevRates[section]) or rate'
VR_CLEAR = 'local prevRates = sensorMgr:clearSectionRates(vehicleId, fillTypeIndex)\n'

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'VR reads getSectionRate after the clear (the defect)', 'HM',
     [(VR_PREV, 'local prevRate = sensorMgr:getSectionRate(vehicleId, section) or rate', 1)]),
    ('M2', 'See & Spray reads getSectionRate after the clear (the defect)', 'HM',
     [(SS_PREV, 'local prev = sensorMgr:getSectionRate(vehicleId, section) or rate', 1)]),
    ('M3', 'clearSectionRates returns nothing', 'SSM',
     [('    return prev\nend', '    return nil\nend', 1)]),
    ('M4', 'VR: no previous value falls back to 1.0', 'HM',
     [(VR_PREV, 'local prevRate = (prevRates and prevRates[section]) or 1.0', 1)]),
    ('M5', 'See & Spray: no previous value falls back to 1.0', 'HM',
     [(SS_PREV, 'local prev = (prevRates and prevRates[section]) or 1.0', 1)]),
    ('M6', 'VR blend weights swapped', 'HM',
     [('rate = prevRate * 0.6 + rate * 0.4', 'rate = prevRate * 0.4 + rate * 0.6', 1)]),
    ('M7', 'VR previous value keyed by index, not by section', 'HM',
     [(VR_PREV, 'local prevRate = (prevRates and prevRates[i]) or rate', 1)]),
    ('M8', 'VR smoothing dropped', 'HM',
     [('rate = prevRate * 0.6 + rate * 0.4', 'rate = rate', 1)]),
    ('M9', 'See & Spray smoothing dropped', 'HM',
     [('rate = prev * 0.6 + rate * 0.4', 'rate = rate', 1)]),
    ('M10', 'VR no longer clears (stale rates kept)', 'HM',
     [(VR_CLEAR, 'local prevRates = sensorMgr.sectionRates[vehicleId]\n', 1)]),
    ('M11', 'See & Spray keeps the previous table without clearing', 'HM',
     [('prevRates = sensorMgr:clearSectionRates(vehicleId, fillTypeIndex)\n            elseif', 'prevRates = sensorMgr.sectionRates[vehicleId]\n            elseif', 1)]),
    ('M12', 'VR snapshot taken after the clear', 'HM',
     [(VR_CLEAR, 'sensorMgr:clearSectionRates(vehicleId, fillTypeIndex)\n            local prevRates = sensorMgr.sectionRates[vehicleId]\n', 1)]),
    ('M13', 'the product is not compared (blend from another product)', 'SSM',
     [('    if source == nil or prevSource ~= source then return nil end\n', '', 1)]),
    ('M14', 'a See & Spray product keeps another product\'s rates', 'HM',
     [('if sensorMgr:getSectionRateSource(vehicleId) ~= fillTypeIndex then sensorMgr:clearSectionRates(vehicleId) end', '', 1)]),
    ('M15', 'Variable Rate setting off keeps the rates', 'HM',
     [('            if (sfm.settings and sfm.settings.variableRateEnabled == false)\n               or not sensorMgr:isVariableRateEnabled(vehicleId) then',
       '            if sfm.settings and sfm.settings.variableRateEnabled == false then return end\n            if not sensorMgr:isVariableRateEnabled(vehicleId) then', 1)]),
    ('M16', 'See & Spray graduated off keeps the rates', 'HM',
     [('            elseif sensorMgr ~= nil and vehicleId ~= nil then\n', '            elseif false then\n', 1)]),
    ('M17', 'a section with no weight counts 1.0 again', 'HM',
     [('if wN > 0 then vrMissingWeight = wSum / wN end', '', 1)]),
    ('M18', 'the main share uses 1.0 for a missing weight', 'HM',
     [('local vrWeight = (vrSectionRates and vrSectionRates[section]) or vrMissingWeight', 'local vrWeight = (vrSectionRates and vrSectionRates[section]) or 1.0', 1)]),
    ('M19', 'the second tank shares by the main product\'s weights', 'HM',
     [('applyMulti(sFieldId, effectiveLiters / scratchN, sx2, sz2)',
       'applyMulti(sFieldId, effectiveLiters * ((vrSectionRates and vrSectionRates[s2]) or vrMissingWeight) / vrWeightSum, sx2, sz2)', 1)]),
    ('M22', 'the area hook reads the raw table (any tick, any product)', 'HM',
     [('vrSectionRates = smVR:getCurrentSectionRates(self.id, fillTypeIndex)', 'vrSectionRates = smVR.sectionRates and smVR.sectionRates[self.id]', 1)]),
    ('M23', 'rates from an earlier tick count as current', 'SSM',
     [('    if now == nil or self.sectionRateTime[vehicleId] ~= now then return nil end\n', '', 1)]),
    ('M24', 'rates of another product count as current', 'SSM',
     [('    if source == nil or self.sectionRateSource[vehicleId] ~= source then return nil end\n    local now', '    local now', 1)]),
    ('M20', 'the weight sum uses 1.0 for a missing weight', 'HM',
     [('local w = (vrSectionRates and vrSectionRates[scratch[i]]) or vrMissingWeight', 'local w = (vrSectionRates and vrSectionRates[scratch[i]]) or 1.0', 1)]),
    ('M21', 'the mean counts sections with no weight as 0', 'HM',
     [('if w then wSum = wSum + w; wN = wN + 1 end', 'wSum = wSum + (w or 0); wN = wN + 1', 1)]),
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
