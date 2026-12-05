#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""#1192 part a: soybean and pea lose no yield to low soil N: does the bar catch the wrong fixes?

22 mutants, each a plausible wrong version, and each must send SF-1192-legume_yield_test.lua RED:

  M1  no exemption: N always counts                            every soybean/pea row and every entry point
  M2  decision 3 as written: P and K average for exempt crops  P (as-built column), W
  M3  exempt list is CROP_ROTATION.LEGUMES                     L (green bean, beans keep N)
  M4  pea missing (soybean and peas only)                      P pea rows, E pea
  M5  peas missing                                             P peas row, E peas, Z peas
  M6  name not lower-cased                                     upper-case engine names miss
  M7  unknown fruit index counts as exempt                     L unknown index rows
  M8  console forecast keeps its own formula                   X console rows
  M9  mower: one modifier for every converter (no fruit)       M1, M3
  M10  mower: SOYBEAN_CUT left on the tolerant tier            M2
  M11  XML load migrates even with the marker                  Z3
  M12  XML load never migrates                                 Z1
  M13  migration reopens FROZEN receipts too                   Z1/Z5 frozen rows
  M14  migration reopens every fruit                           Z1/Z5 wheat and green bean rows
  M15  save writes no marker                                   Z0, Z2, Z3
  M16  StateLedger table carries no marker                     Z4, Z6
  M17  StateLedger apply never migrates                        Z5
  M18  mower: tier by input fruit only (straw on demanding)    M1, M5
  M19  mower: N counted on soybean straw                       M1, M6
  M20  mower: any output but STRAW taken as grain              M4c, M4d, M4f
  M21  mower hook passes no output fill type                   M2
  M22  mower: output compared to the input fruit name          M2 (SOYBEAN_CUT missed)

Each mutant is a plausible wrong build from the spec's list (section 9) or a slip in the
migration. The selection is every test that names src/NExempt.lua; the bar is the yield
bench.

Selection: run-tests.mjs --loads src/NExempt.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf1192_yield.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-1192-legume_yield_test.lua'
SELECT = ['--loads', 'src/NExempt.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "CONST": os.path.join(ROOT, *['src', 'config', 'Constants.lua']),
    "NEX": os.path.join(ROOT, *['src', 'NExempt.lua']),
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "HM": os.path.join(ROOT, *['src', 'hooks', 'HookManager.lua']),
    "ZY": os.path.join(ROOT, *['src', 'ZoneYield.lua']),
    "GUI": os.path.join(ROOT, *['src', 'settings', 'SoilSettingsGUI.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'no exemption: N always counts', 'SFS',
     [('    local nDef = 0\n    if not (NExempt and NExempt.isExemptCropName(crop)) then\n        nDef = math.max(0, thresh - (nVal or 0)) / thresh\n    end\n', '    local nDef = math.max(0, thresh - (nVal or 0)) / thresh\n', 1)]),
    ('M2', 'decision 3 as written: P and K average for exempt crops', 'SFS',
     [('    local avgDef = (nDef + pDef + kDef) / 3\n    return math.min(ys.MAX_PENALTY, avgDef * tierData.scale), tier\n', '    local avgDef = (NExempt and NExempt.isExemptCropName(crop)) and (pDef + kDef) / 2 or (nDef + pDef + kDef) / 3\n    return math.min(ys.MAX_PENALTY, avgDef * tierData.scale), tier\n', 1)]),
    ('M3', 'exempt list is CROP_ROTATION.LEGUMES', 'CONST',
     [('SoilConstants.N_EXEMPT_CROPS = { soybean = true, pea = true, peas = true }\n', 'SoilConstants.N_EXEMPT_CROPS = SoilConstants.CROP_ROTATION.LEGUMES\n', 1)]),
    ('M4', 'pea missing (soybean and peas only)', 'CONST',
     [('SoilConstants.N_EXEMPT_CROPS = { soybean = true, pea = true, peas = true }\n', 'SoilConstants.N_EXEMPT_CROPS = { soybean = true, peas = true }\n', 1)]),
    ('M5', 'peas missing', 'CONST',
     [('SoilConstants.N_EXEMPT_CROPS = { soybean = true, pea = true, peas = true }\n', 'SoilConstants.N_EXEMPT_CROPS = { soybean = true, pea = true }\n', 1)]),
    ('M6', 'name not lower-cased', 'NEX',
     [('    return set[string.lower(name)] == true\n', '    return set[name] == true\n', 1)]),
    ('M7', 'unknown fruit index counts as exempt', 'NEX',
     [('    return desc ~= nil and NExempt.isExemptCropName(desc.name)\n', '    return desc == nil or NExempt.isExemptCropName(desc.name)\n', 1)]),
    ('M8', 'console forecast keeps its own formula', 'GUI',
     [('            local penalty, tier = g_SoilFertilityManager.soilSystem:_nutrientPenalty(cropLower,\n                info.nitrogen.value, info.phosphorus.value, info.potassium.value)\n', '            local tier = ys.CROP_TIERS[cropLower] or ys.DEFAULT_TIER\n            local d = function(v) return math.max(0, thresh - v) / thresh end\n            local penalty = math.min(ys.MAX_PENALTY, (d(info.nitrogen.value) + d(info.phosphorus.value)\n                + d(info.potassium.value)) / 3 * ys.TIERS[tier].scale)\n', 1)]),
    ('M9', 'mower: one modifier for every converter (no fruit)', 'HM',
     [('local modifier = soilSystem:computeMowerYieldModifier(fieldId, inputFruitType,\n                        converterData.fillTypeIndex)\n', 'local modifier = soilSystem:computeMowerYieldModifier(fieldId)\n', 1)]),
    ('M10', 'mower: SOYBEAN_CUT left on the tolerant tier', 'SFS',
     [('            tierOverride = nil\n', '            tierOverride = "tolerant"\n', 1)]),
    ('M11', 'XML load migrates even with the marker', 'ZY',
     [('    if getXMLBool(xmlFile, key .. "#" .. ZoneYield.N_EXEMPT_MARKER) ~= true then\n', '    if true then\n', 1)]),
    ('M12', 'XML load never migrates', 'ZY',
     [('    if getXMLBool(xmlFile, key .. "#" .. ZoneYield.N_EXEMPT_MARKER) ~= true then\n', '    if getXMLBool(xmlFile, key .. "#" .. ZoneYield.N_EXEMPT_MARKER) == true then\n', 1)]),
    ('M13', 'migration reopens FROZEN receipts too', 'ZY',
     [('        if r.status == ZoneYield.STATUS_READY and NExempt.isExemptFruitIndex(r.fruitTypeIndex) then\n', '        if r.status ~= ZoneYield.STATUS_PENDING and NExempt.isExemptFruitIndex(r.fruitTypeIndex) then\n', 1)]),
    ('M14', 'migration reopens every fruit', 'ZY',
     [('        if r.status == ZoneYield.STATUS_READY and NExempt.isExemptFruitIndex(r.fruitTypeIndex) then\n', '        if r.status == ZoneYield.STATUS_READY then\n', 1)]),
    ('M15', 'save writes no marker', 'ZY',
     [('    setXMLBool(xmlFile, key .. "#" .. ZoneYield.N_EXEMPT_MARKER, true)\n', '', 1)]),
    ('M16', 'StateLedger table carries no marker', 'ZY',
     [('        [ZoneYield.N_EXEMPT_MARKER] = true,\n', '', 1)]),
    ('M17', 'StateLedger apply never migrates', 'ZY',
     [('    if data[ZoneYield.N_EXEMPT_MARKER] ~= true then\n        self:_reopenNExemptReceipts()\n    end\n', '', 1)]),
    ('M18', 'mower: tier by input fruit only (straw on demanding)', 'SFS',
     [('        if type(outName) == "string" and string.upper(outName) == string.upper(desc.name) .. "_CUT" then\n', '        if true then\n', 1)]),
    ('M19', 'mower: N counted on soybean straw', 'SFS',
     [('        cropName = desc.name\n        local outName', '        local outName', 1),
      ('            tierOverride = nil\n', '            cropName, tierOverride = desc.name, nil\n', 1)]),
    ('M20', 'mower: any output but STRAW taken as grain', 'SFS',
     [('string.upper(outName) == string.upper(desc.name) .. "_CUT" then\n', 'string.upper(outName) ~= "STRAW" then\n', 1)]),
    ('M21', 'mower hook passes no output fill type', 'HM',
     [('computeMowerYieldModifier(fieldId, inputFruitType,\n                        converterData.fillTypeIndex)\n', 'computeMowerYieldModifier(fieldId, inputFruitType,\n                        nil)\n', 1)]),
    ('M22', 'mower: output compared to the input fruit name', 'SFS',
     [('string.upper(outName) == string.upper(desc.name) .. "_CUT" then\n', 'string.upper(outName) == string.upper(desc.name) then\n', 1)]),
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
