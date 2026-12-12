#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""#1192 part b: the N-exempt field flag and the Soil judgements that follow it: does the bar catch the wrong fixes?

21 mutants, each a plausible wrong version, and each must send SF-1192-legume_field_flag_test.lua RED:

  B1  no upper bound: dead, cut and map-only states stand    F states 8-10
  B2  state 1 (sown, not up) counts as standing              F state 1, S3
  B3  isStanding ignores the crop                            F wheat, green bean
  B4  flag from the crop name (sownCrop, lastCrop count)     F fallbacks
  B5  status word not Good                                   S1, X1
  B6  FERT keeps the N term                                  S1, X1
  B7  urgency keeps the N term                               S1, X1
  B8  urgency averaged over 6 terms when exempt              S2
  B9  urgency layer ignores the flag                         U, X1
  B10  _vmDisplayValues drops the id                         U
  B11  the mirror drops the id                               U mirror row
  B12  relationship FIELD_REPORT ignores the flag            R1, X1
  B13  relationship LOCAL uses the field read                R3
  B14  a new relationship value (EXEMPT)                     R1, R4
  B15  treatment dialog keeps the N advice                   T1, X1
  B16  plan rows keep the N row                              T2, X1
  B17  merged block judges every member                      M2
  B18  console forecast keeps Apply Nitrogen                 C1, X1
  B19  console field info always says No                     C2
  B20  mixed block judged against the exempt lead's targets  M2b
  B21  mixed block status from every member                  M2

Wrong builds from spec b section 9 and slips at each judgement. The selection is every
test that names src/NExempt.lua; the bar is the core flag bench.

Selection: run-tests.mjs --loads src/NExempt.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf1192_flag.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-1192-legume_field_flag_test.lua'
SELECT = ['--loads', 'src/NExempt.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "NEX": os.path.join(ROOT, *['src', 'NExempt.lua']),
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "TA": os.path.join(ROOT, *['src', 'target', 'TargetApplication.lua']),
    "TD": os.path.join(ROOT, *['src', 'ui', 'SoilTreatmentDialog.lua']),
    "TR": os.path.join(ROOT, *['src', 'ui', 'SoilTreatmentRates.lua']),
    "MRG": os.path.join(ROOT, *['src', 'ui', 'RfPdaSoilMerge.lua']),
    "GUI": os.path.join(ROOT, *['src', 'settings', 'SoilSettingsGUI.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('B1', 'no upper bound: dead, cut and map-only states stand', 'NEX',
     [('    return growthState >= 2 and growthState <= maxState\n', '    return growthState >= 2\n', 1)]),
    ('B2', 'state 1 (sown, not up) counts as standing', 'NEX',
     [('    return growthState >= 2 and growthState <= maxState\n', '    return growthState >= 1 and growthState <= maxState\n', 1)]),
    ('B3', 'isStanding ignores the crop', 'NEX',
     [('    if not NExempt.isExemptCropName(desc.name) then return false end\n', '', 1)]),
    ('B4', 'flag from the crop name (sownCrop, lastCrop count)', 'SFS',
     [('    local nitrogenExempt = self:_nitrogenExemptFor(liveFruitTypeIndex, liveGrowthState)\n', '    local nitrogenExempt = NExempt.isExemptCropName(cropName)\n', 1)]),
    ('B5', 'status word not Good', 'SFS',
     [('        if exempt then return "Good" end\n', '', 1)]),
    ('B6', 'FERT keeps the N term', 'SFS',
     [('    local knownOtherNeed = (not nitrogenExempt and field.nitrogen < fertThresholds.nitrogen)\n', '    local knownOtherNeed = (field.nitrogen < fertThresholds.nitrogen)\n', 1)]),
    ('B7', 'urgency keeps the N term', 'SFS',
     [('    local nDef = info.nitrogenExempt and 0 or (math.max(0, thresh - info.nitrogen.value) / thresh)\n', '    local nDef = math.max(0, thresh - info.nitrogen.value) / thresh\n', 1)]),
    ('B8', 'urgency averaged over 6 terms when exempt', 'SFS',
     [('    urgency = math.min(100, ((nDef + pDef + kDef + phDef + weedDef + pestDef + diseaseDef) / 7) * 100)\n', '    urgency = math.min(100, ((nDef + pDef + kDef + phDef + weedDef + pestDef + diseaseDef) / (info.nitrogenExempt and 6 or 7)) * 100)\n', 1)]),
    ('B9', 'urgency layer ignores the flag', 'SFS',
     [('    local nExempt = fieldId ~= nil and self:isNitrogenExemptNow(fieldId)\n', '    local nExempt = false\n', 1)]),
    ('B10', '_vmDisplayValues drops the id', 'SFS',
     [('        urgency         = self:_vmComputeUrgency(field, fieldId),\n', '        urgency         = self:_vmComputeUrgency(field),\n', 1)]),
    ('B11', 'the mirror drops the id', 'SFS',
     [('    local cur = self:_vmDisplayValues(field, fieldId)\n', '    local cur = self:_vmDisplayValues(field)\n', 1)]),
    ('B12', 'relationship FIELD_REPORT ignores the flag', 'TA',
     [('        nExempt = type(ss.isNitrogenExemptNow) == "function" and ss:isNitrogenExemptNow(fieldId) == true\n', '        nExempt = false\n', 1)]),
    ('B13', 'relationship LOCAL uses the field read', 'TA',
     [('        nExempt = NExempt ~= nil and NExempt.isStanding(desc, growth) == true\n', '        nExempt = ss:isNitrogenExemptNow(fieldId) == true\n', 1)]),
    ('B14', 'a new relationship value (EXEMPT)', 'TA',
     [('            rel, dist, width = C.REL.IDEAL, nil, nil\n', '            rel, dist, width = "EXEMPT", nil, nil\n', 1)]),
    ('B15', 'treatment dialog keeps the N advice', 'TD',
     [('    if info.nitrogenExempt then\n        -- #1192: soybean or pea standing; no N product, one muted line instead\n', '    if false then\n        -- #1192: soybean or pea standing; no N product, one muted line instead\n', 1)]),
    ('B16', 'plan rows keep the N row', 'TR',
     [('    if info.nitrogenExempt then\n        -- #1192: no N row while soybean or pea stands\n', '    if false then\n        -- #1192: no N row while soybean or pea stands\n', 1)]),
    ('B17', 'merged block judges every member', 'MRG',
     [('        if not info.nitrogenExempt then\n            nInfos[#nInfos + 1] = info\n', '        if true then\n            nInfos[#nInfos + 1] = info\n', 1)]),
    ('B18', 'console forecast keeps Apply Nitrogen', 'GUI',
     [('            if info.nitrogen.value   < thresh and not info.nitrogenExempt then table.insert(recs, "Apply Nitrogen") end\n', '            if info.nitrogen.value   < thresh then table.insert(recs, "Apply Nitrogen") end\n', 1)]),
    ('B19', 'console field info always says No', 'GUI',
     [('                info.nitrogenExempt and "Yes" or "No",\n', '                "No",\n', 1)]),
    ('B20', "mixed block judged against the exempt lead's targets", 'MRG',
     [('nutrientStatus(judged, "nitrogen", nInfos[1].cropTargets)', 'nutrientStatus(judged, "nitrogen", ct)', 1)]),
    ('B21', 'mixed block status from every member', 'MRG',
     [('        elseif judged ~= nil then\n', '        elseif false then\n', 1)]),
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
