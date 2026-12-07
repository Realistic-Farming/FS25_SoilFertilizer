#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""#1196 the yield penalty uses each crop's own N, P and K targets: does the bar catch the wrong fixes?

39 mutants, each a plausible wrong version, and each must send SF-1196-yield_crop_targets_test.lua RED:

  M1  threshold = opt                                                          E, W, S, X
  M2  threshold = min                                                          E, S, X
  M3  threshold one step below opt                                             E
  M4  the alias row is not read (PEA reads default)                            K1, K2, V20
  M5  no crop name reads the default row, not 50                               K9, G
  M6  cropTargets back to the old lookup (no alias)                            V20
  M7  a cut fruit (stubble) counts as standing: lastCrop's targets on stubble  V10 to V13
  M8  any fruit index counts as standing (state 0)                             V18
  M9  a withered fruit counts as standing                                      V14
  M10  needsFertilization keeps the fixed values                               V2, V8
  M11  _vmComputeUrgency left on 50                                            V4, V9, V12
  M12  bare ground P and K judged on 50                                        V10, V11, V14
  M13  the status word ignores the level                                       V1, V5, R1
  M14  treatment plan rows keep the fair levels                                R2
  M15  treatment dialog keeps the fair levels                                  R3
  M16  merged PDA rows keep the old status                                     R4
  M17  PDA treatment list keeps the Poor levels                                R6
  M18  map overlay limiting nutrient keeps the fair levels                     R7
  M19  sprayer panel colour keeps the fair levels                              R8
  M20  sprayer panel flag keeps the fair levels                                R8
  M21  console recommendations keep 50                                         R5
  M22  console forecast keeps its own rule (50)                                X console
  M23  mower path loses its tier override (moderate tier)                      G1
  M24  treatment rows compare the rounded value                                V21
  M25  getFieldUrgency compares the rounded value                              V7, V22
  M26  merged PDA rows weight the rounded value                                V25
  M27  treatment rows sized to the last crop's row on stubble                  V26.r
  M28  a crop drilled into stubble is not read (no fall-through to sownCrop)   V27, V32, V33
  M29  the status words use the last crop's targets on bare ground             V29
  M30  the field detail dialog ignores the yield threshold                     V30, V37
  M31  a tier override no longer keeps 50                                      K10
  M32  a withered crop with the same sownCrop counts as standing               V28
  M33  wheat drilled into wheat stubble is not read                            V32
  M34  a crop drilled into stubble keeps the stubble's targets and forecast    V33
  M37  the HUD row keeps its own crop-target word                              V38
  M38  the PDA manual plan targets keep the last crop's row                    V39
  M39  sprayer panel eases toward the rounded value                            R8.e
  M40  a partial row is read (no N, P and K check)                             V41
  M41  a fruit at state 0 hides a just-sown crop                               V40

M1 to M3 move the threshold (opt, min, one step); M4 to M6 break the row lookup and the
no-crop value; M7 to M9 break the standing-crop rule (the wrong builds: lastCrop
on stubble, any fruit index standing); M10 to M13 break the words (need flag, painted
urgency, bare ground, status); M14 to M21 leave one advice screen on its fixed level
(the wrong build 'only nutrientStatus changed'); M22 gives the console its own rule (the
wrong build 'forecast and fallback use different helpers'); M23 changes the mower path;
M24 and M25 compare the rounded value. The selection runs every test that loads
SoilFertilitySystem.lua.

Selection: run-tests.mjs --loads src/SoilFertilitySystem.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf1196_yield_crop_targets.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-1196-yield_crop_targets_test.lua'
SELECT = ['--loads', 'src/SoilFertilitySystem.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "GUI": os.path.join(ROOT, *['src', 'settings', 'SoilSettingsGUI.lua']),
    "RATES": os.path.join(ROOT, *['src', 'ui', 'SoilTreatmentRates.lua']),
    "DLG": os.path.join(ROOT, *['src', 'ui', 'SoilTreatmentDialog.lua']),
    "MERGE": os.path.join(ROOT, *['src', 'ui', 'RfPdaSoilMerge.lua']),
    "PDA": os.path.join(ROOT, *['src', 'ui', 'SoilPDAScreen.lua']),
    "OVL": os.path.join(ROOT, *['src', 'ui', 'SoilMapOverlay.lua']),
    "SPRAY": os.path.join(ROOT, *['src', 'ui', 'SoilSprayerInfoPanel.lua']),
    "DETAIL": os.path.join(ROOT, *['src', 'ui', 'SoilFieldDetailDialog.lua']),
    "HUD": os.path.join(ROOT, *['src', 'ui', 'SoilHUD.lua']),
    "PANEL": os.path.join(ROOT, *['src', 'ui', 'RfPdaSoilPanel.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'threshold = opt', 'SFS',
     [('    return { N = entry.N.opt - 2 * steps.N, P = entry.P.opt - 2 * steps.P, K = entry.K.opt - 2 * steps.K }, key\n', '    return { N = entry.N.opt, P = entry.P.opt, K = entry.K.opt }, key\n', 1)]),
    ('M2', 'threshold = min', 'SFS',
     [('    return { N = entry.N.opt - 2 * steps.N, P = entry.P.opt - 2 * steps.P, K = entry.K.opt - 2 * steps.K }, key\n', '    return { N = entry.N.min, P = entry.P.min, K = entry.K.min }, key\n', 1)]),
    ('M3', 'threshold one step below opt', 'SFS',
     [('    return { N = entry.N.opt - 2 * steps.N, P = entry.P.opt - 2 * steps.P, K = entry.K.opt - 2 * steps.K }, key\n', '    return { N = entry.N.opt - steps.N, P = entry.P.opt - steps.P, K = entry.K.opt - steps.K }, key\n', 1)]),
    ('M4', 'the alias row is not read (PEA reads default)', 'SFS',
     [('    if alias ~= nil and full(targets[alias]) then return targets[alias], alias end\n', '', 1)]),
    ('M5', 'no crop name reads the default row, not 50', 'SFS',
     [('        local t = ys.OPTIMAL_THRESHOLD\n        return { N = t, P = t, K = t }, nil\n', '        cropName = "default"\n', 1)]),
    ('M6', 'cropTargets back to the old lookup (no alias)', 'SFS',
     [('        cropTargets = SoilFertilitySystem.cropTargetRow(cropName)\n', '        cropTargets = SoilConstants.CROP_NUTRIENT_TARGETS[string.lower(cropName)] or SoilConstants.CROP_NUTRIENT_TARGETS.default\n', 1)]),
    ('M7', "a cut fruit (stubble) counts as standing: lastCrop's targets on stubble", 'SFS',
     [('        if not cut and not withered then return name end\n', '        if not withered then return name end\n', 1)]),
    ('M8', 'any fruit index counts as standing (state 0)', 'SFS',
     [('        if desc == nil or type(state) ~= "number" or state <= 0 then\n', '        if desc == nil or type(state) ~= "number" then\n', 1)]),
    ('M9', 'a withered fruit counts as standing', 'SFS',
     [('        if not cut and not withered then return name end\n', '        if not cut then return name end\n', 1)]),
    ('M10', 'needsFertilization keeps the fixed values', 'SFS',
     [('    local knownOtherNeed = field.nitrogen < (needLevels.N or fertThresholds.nitrogen)\n', '    local knownOtherNeed = field.nitrogen < fertThresholds.nitrogen\n', 1)]),
    ('M11', '_vmComputeUrgency left on 50', 'SFS',
     [('    local lv = fieldId ~= nil and self:nutrientNeedLevels(fieldId, field) or {}\n', '    local lv = {}\n', 1)]),
    ('M12', 'bare ground P and K judged on 50', 'SFS',
     [('    return { P = th.P, K = th.K, targets = SoilConstants.CROP_NUTRIENT_TARGETS.default }\n', '    return { P = 50, K = 50, targets = SoilConstants.CROP_NUTRIENT_TARGETS.default }\n', 1)]),
    ('M13', 'the status word ignores the level', 'SFS',
     [('    local function nutrientStatus(value, nutrient, ct, level)\n', '    local function nutrientStatus(value, nutrient, ct, _level)\n        local level = nil\n', 1)]),
    ('M14', 'treatment plan rows keep the fair levels', 'RATES',
     [('    local lv = info.needLevels or {}\n', '    local lv = {}\n', 1)]),
    ('M15', 'treatment dialog keeps the fair levels', 'DLG',
     [('    local lv = info.needLevels or {}\n', '    local lv = {}\n', 1)]),
    ('M16', 'merged PDA rows keep the old status', 'MERGE',
     [('        local level = lead.needLevels and lead.needLevels[nk] or nil\n', '        local level = nil\n', 1)]),
    ('M17', 'PDA treatment list keeps the Poor levels', 'PDA',
     [('    local lv = info.needLevels or {}\n', '    local lv = {}\n', 1)]),
    ('M18', 'map overlay limiting nutrient keeps the fair levels', 'OVL',
     [('        local lv = info.needLevels or {}\n', '        local lv = {}\n', 1)]),
    ('M19', 'sprayer panel colour keeps the fair levels', 'SPRAY',
     [('barColor  = statusColor(pKey, rawVal, info and info.needLevels)', 'barColor  = statusColor(pKey, rawVal)', 1)]),
    ('M20', 'sprayer panel flag keeps the fair levels', 'SPRAY',
     [('local tFrac = targetFraction(pKey, maxVal, info and info.needLevels)', 'local tFrac = targetFraction(pKey, maxVal)', 1)]),
    ('M21', 'console recommendations keep 50', 'GUI',
     [('            local lv = info.needLevels or {}\n', '            local lv = {}\n', 1)]),
    ('M22', 'console forecast keeps its own rule (50)', 'GUI',
     [('            local penalty, tier = ss:_nutrientPenalty(cropLower,\n', '            local penalty, tier = ss:_nutrientPenalty(nil,\n', 1)]),
    ('M23', 'mower path loses its tier override (moderate tier)', 'SFS',
     [('            field.potassium, "tolerant")\n', '            field.potassium)\n', 1)]),
    ('M24', 'treatment rows compare the rounded value', 'RATES',
     [('    local function cmpVal(x) return x and (x.exact or x.value) or 0 end\n', '    local function cmpVal(x) return x and x.value or 0 end\n', 1)]),
    ('M25', 'getFieldUrgency compares the rounded value', 'SFS',
     [('    local pDef = def(info.phosphorus.exact or info.phosphorus.value, lv.P)\n', '    local pDef = def(info.phosphorus.value, lv.P)\n', 1)]),
    ('M26', 'merged PDA rows weight the rounded value', 'MERGE',
     [('            return type(info[key]) == "table" and (info[key].exact or info[key].value) or nil\n', '            return type(info[key]) == "table" and info[key].value or nil\n', 1)]),
    ('M27', "treatment rows sized to the last crop's row on stubble", 'RATES',
     [('    local ct = (info.needLevels and info.needLevels.targets) or info.cropTargets\n', '    local ct = info.cropTargets\n', 1)]),
    ('M28', 'a crop drilled into stubble is not read (no fall-through to sownCrop)', 'SFS',
     [('            and (cut or string.lower(sown) ~= string.lower(name or "")) then\n', '            and false then\n', 1)]),
    ('M29', "the status words use the last crop's targets on bare ground", 'SFS',
     [('    local wordTargets = needLevels.crop and cropTargets or nil\n', '    local wordTargets = cropTargets\n', 1)]),
    ('M30', 'the field detail dialog ignores the yield threshold', 'DETAIL',
     [('            local s = level ~= nil and statusStr and statusStr:lower() or nil\n', '            local s = nil\n', 1)]),
    ('M31', 'a tier override no longer keeps 50', 'SFS',
     [('    local th, key  = SoilFertilitySystem.yieldThresholds(tierOverride == nil and crop or nil)\n', '    local th, key  = SoilFertilitySystem.yieldThresholds(crop)\n', 1)]),
    ('M32', 'a withered crop with the same sownCrop counts as standing', 'SFS',
     [('            and (cut or string.lower(sown) ~= string.lower(name or "")) then\n', '            then\n', 1)]),
    ('M33', 'wheat drilled into wheat stubble is not read', 'SFS',
     [('            and (cut or string.lower(sown) ~= string.lower(name or "")) then\n', '            and string.lower(sown) ~= string.lower(name or "") then\n', 1)]),
    ('M34', "a crop drilled into stubble keeps the stubble's targets and forecast", 'SFS',
     [('        cropName = needLevels.crop\n        cropTargets = needLevels.targets or SoilFertilitySystem.cropTargetRow(cropName)\n', '', 1)]),
    ('M37', 'the HUD row keeps its own crop-target word', 'HUD',
     [('    if cropTarget and not ownWord then\n', '    if cropTarget then\n', 1)]),
    ('M38', "the PDA manual plan targets keep the last crop's row", 'PANEL',
     [('    local ct = (info.needLevels and info.needLevels.targets) or info.cropTargets\n', '    local ct = info.cropTargets\n', 1)]),
    ('M39', 'sprayer panel eases toward the rounded value', 'SPRAY',
     [('(raw.exact or raw.value or 0)', '(raw.value or 0)', 1)]),
    ('M40', 'a partial row is read (no N, P and K check)', 'SFS',
     [('    if crop ~= "" and full(targets[crop]) then return targets[crop], crop end\n', '    if crop ~= "" and type(targets[crop]) == "table" then return targets[crop], crop end\n', 1)]),
    ('M41', 'a fruit at state 0 hides a just-sown crop', 'SFS',
     [('            if type(sown0) == "string" and sown0 ~= "" then return sown0 end\n', '', 1)]),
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
