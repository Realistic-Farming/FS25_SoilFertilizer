#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Legume N balance: net legume removal and a once-only 4.5-point credit: does the bar catch the wrong fixes?

46 mutants, each a plausible wrong version, and each must send SF-legume_n_balance_test.lua RED:

  M48  English help keeps the removed gate               S13b
  M1  soybean factor back to 1                           A1 B1
  M2  credit back to 9 points                            A5 E1
  M3  green bean earns the full credit                   A5b E20
  M4  green bean weight ignored at harvest               E19
  M5  factor applied to P too                            B2
  M6  no PEA alias                                       B6
  M7  alias takes the whole row                          B7
  M8  the harvest reads the table, not the net rates     B1 D2
  M9  no legume area recorded                            E15
  M10  another crop's harvest takes the owed area        E17 E18
  M11  credit not scaled by legume area                  E10
  M12  no cap at the record area                         E11
  M13  old save owed in full                             E12 M9
  M14  no credit after a legume (the older gate)         E5
  M15  forage legume counts as a credit legume           E13
  M16  forage legume loses its older credit              E13
  M17  forage rule after a legume                        E13d
  M18  a first forage legume earns                       E13c
  M19  forage window keeps a stale rate                  E13e
  M20  arming does not settle                            F2 F7
  M21  a running rated window is replaced                F9e
  M22  per-day rate ignores the stored rate              E10 F11
  M23  a window with no rate pays the new rate           F9 E13
  M24  no lapse at the end of spring                     F10
  M25  every window lapses                               F10b
  M26  window rate kept after the end                    M10
  M27  crop rotation off does not settle                 M6
  M28  a mow takes the owed area                         M1
  M29  status ignores the credit rule                    R2 R4
  M30  status override on forage legumes                 R7a
  M31  status upgrade with crop rotation off             R12
  M32  a forage paying window shows Bonus                R7e
  M33  a paying window adds no Bonus                     R5
  M34  XML save drops the area                           H3
  M35  XML save drops the rate                           H3b
  M36  ledger export drops the area                      H5
  M37  ledger import drops the rate                      H5b
  M38  pea factor equals soybean                         A2 B6
  M39  beans as Phaseolus                                A4 B9
  M40  English help keeps the old three days             S13
  M41  guide fallback keeps clover                       S16
  M42  an older rate-less window blocks the owed credit  F9b
  M43  lapse only with crop rotation on                  F9f
  M44  foresight ignores the credit after a legume       R10b
  M50  foresight upgrade with crop rotation off           R10e

Each mutant is a plausible wrong version. The bar drives the real updateFieldNutrients,
_processOneDailyField, onMow, getFieldInfo, projectRotation,
saveToXMLFile/loadFromXMLFile and the StateLedger table.

Selection: run-tests.mjs --loads src/config/SoilCropTuning.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_legume_n_balance.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-legume_n_balance_test.lua'
SELECT = ['--loads', 'src/config/SoilCropTuning.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "CONST": os.path.join(ROOT, *['src', 'config', 'Constants.lua']),
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "EN": os.path.join(ROOT, *['translations', 'translation_en.xml']),
    "GUIDE": os.path.join(ROOT, *['src', 'ui', 'SoilGuideDialog.lua']),
    "NET": os.path.join(ROOT, *['src', 'network', 'NetworkEvents.lua']),
    "NSB": os.path.join(ROOT, *['src', 'integrations', 'SoilNetworkSyncBridge.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M48', 'English help keeps the removed gate', 'EN',
     [('Each harvest pays once.', 'Each harvest pays once. A legume after a legume earns nothing.', 1)]),
    ('M1', 'soybean factor back to 1', 'CONST',
     [('        soybean     = 0.25,', '        soybean     = 1.00,', 1)]),
    ('M2', 'credit back to 9 points', 'CONST',
     [('    BONUS_N_PER_DAY = 1.5,', '    BONUS_N_PER_DAY = 3.0,', 1)]),
    ('M3', 'green bean earns the full credit', 'CONST',
     [('        greenbean   = 0.5,\n        green_beans = 0.5,\n    },', '    },', 1)]),
    ('M4', 'green bean weight ignored at harvest', 'SFS',
     [('areaHa * weight', 'areaHa', 1)]),
    ('M5', 'factor applied to P too', 'SFS',
     [('return { N = grossN * factor, P = rates.P, K = rates.K }', 'return { N = grossN * factor, P = rates.P * factor, K = rates.K }', 1)]),
    ('M6', 'no PEA alias', 'SFS',
     [('        if ar and type(ar.N) == "number" then grossN = ar.N end\n', '', 1)]),
    ('M7', 'alias takes the whole row', 'SFS',
     [('    local lnb = SoilConstants.LEGUME_N_BALANCE\n    local factor = lnb', '    if ce[name] == nil and SoilConstants.SF73_CROP_ALIASES[name] then rates = ce[SoilConstants.SF73_CROP_ALIASES[name]] or rates end\n    local lnb = SoilConstants.LEGUME_N_BALANCE\n    local factor = lnb', 1)]),
    ('M8', 'the harvest reads the table, not the net rates', 'SFS',
     [('    local rates = self:_harvestRates(name)', '    local rates = SoilConstants.CROP_EXTRACTION[name] or SoilConstants.CROP_EXTRACTION_DEFAULT', 1)]),
    ('M9', 'no legume area recorded', 'SFS',
     [('        field.legumeCreditHa = (tonumber(field.legumeCreditHa) or 0) + areaHa * weight', '        field.legumeCreditHa = field.legumeCreditHa', 1)]),
    ('M10', "another crop's harvest takes the owed area", 'SFS',
     [('        field.legumeCreditHa = (tonumber(field.legumeCreditHa) or 0) + areaHa * weight\n    end', '        field.legumeCreditHa = (tonumber(field.legumeCreditHa) or 0) + areaHa * weight\n    else\n        field.legumeCreditHa = 0\n    end', 1)]),
    ('M11', 'credit not scaled by legume area', 'SFS',
     [('local share = math.min(1.0, field.legumeCreditHa / area)', 'local share = 1.0', 1)]),
    ('M12', 'no cap at the record area', 'SFS',
     [('local share = math.min(1.0, field.legumeCreditHa / area)', 'local share = field.legumeCreditHa / area', 1)]),
    ('M13', 'old save owed in full', 'SFS',
     [('    return type(ha) == "number" and ha > 0\nend', '    return ha == nil or (type(ha) == "number" and ha > 0)\nend', 1), ('local share = math.min(1.0, field.legumeCreditHa / area)', 'local share = math.min(1.0, (field.legumeCreditHa or area) / area)', 1)]),
    ('M14', 'no credit after a legume (the older gate)', 'SFS',
     [('                if windowFree or field.legumeCreditRate == nil then', '                if (windowFree or field.legumeCreditRate == nil) and not (field.lastCrop2 and cr.LEGUMES[string.lower(field.lastCrop2)]) then', 1)]),
    ('M15', 'forage legume counts as a credit legume', 'SFS',
     [('           and not self:_isForageLegume(name)\n', '', 1)]),
    ('M16', 'forage legume loses its older credit', 'SFS',
     [('                if self:_isForageLegume(c1) and not cr.LEGUMES[c2] then', '                if false then', 1)]),
    ('M17', 'forage rule after a legume', 'SFS',
     [('                if self:_isForageLegume(c1) and not cr.LEGUMES[c2] then', '                if self:_isForageLegume(c1) then', 1)]),
    ('M18', 'a first forage legume earns', 'SFS',
     [('            elseif windowFree and field.lastCrop and field.lastCrop2 then', '            elseif windowFree and field.lastCrop then', 1), ('                local c2 = string.lower(field.lastCrop2)\n                if self:_isForageLegume(c1)', '                local c2 = string.lower(field.lastCrop2 or "")\n                if self:_isForageLegume(c1)', 1)]),
    ('M19', 'forage window keeps a stale rate', 'SFS',
     [('                    field.rotationBonusDaysLeft = cr.LEGUME_BONUS_DAYS * daysPerMonth\n                    field.legumeCreditRate = nil\n', '                    field.rotationBonusDaysLeft = cr.LEGUME_BONUS_DAYS * daysPerMonth\n', 1)]),
    ('M20', 'arming does not settle', 'SFS',
     [('                    field.legumeCreditHa = 0\n                end\n', '                end\n', 1)]),
    ('M21', 'a running rated window is replaced', 'SFS',
     [('                if windowFree or field.legumeCreditRate == nil then', '                if true then', 1)]),
    ('M22', 'per-day rate ignores the stored rate', 'SFS',
     [('            local perDay = tonumber(field.legumeCreditRate) or cr.LEGUME_BONUS_N_PER_DAY', '            local perDay = cr.LEGUME_BONUS_N_PER_DAY', 1)]),
    ('M23', 'a window with no rate pays the new rate', 'SFS',
     [('            local perDay = tonumber(field.legumeCreditRate) or cr.LEGUME_BONUS_N_PER_DAY', '            local perDay = tonumber(field.legumeCreditRate) or 1.5', 1)]),
    ('M24', 'no lapse at the end of spring', 'SFS',
     [('    if season and season ~= seasonal.SPRING_SEASON and field.legumeCreditRate ~= nil then', '    if false then', 1)]),
    ('M25', 'every window lapses', 'SFS',
     [('    if season and season ~= seasonal.SPRING_SEASON and field.legumeCreditRate ~= nil then', '    if season and season ~= seasonal.SPRING_SEASON then', 1)]),
    ('M26', 'window rate kept after the end', 'SFS',
     [('            if field.rotationBonusDaysLeft <= 0 then field.legumeCreditRate = nil end\n', '', 1)]),
    ('M27', 'crop rotation off does not settle', 'SFS',
     [('       and self._batchLastSeason ~= seasonal.SPRING_SEASON and self:_legumeCreditOwed(field) then\n        field.legumeCreditHa = 0\n', '       and self._batchLastSeason ~= seasonal.SPRING_SEASON and self:_legumeCreditOwed(field) then\n', 1)]),
    ('M28', 'a mow takes the owed area', 'SFS',
     [('    field.lastCrop    = fruitDesc.name\n    field.lastHarvest = (g_currentMission', '    field.legumeCreditHa = 0\n    field.lastCrop    = fruitDesc.name\n    field.lastHarvest = (g_currentMission', 1)]),
    ('M29', 'status ignores the credit rule', 'SFS',
     [('    if self.settings.cropRotation and rotationStatus ~= "Fatigue" then\n        local lc', '    if false then\n        local lc', 1)]),
    ('M30', 'status override on forage legumes', 'SFS',
     [('        elseif not forage and rotationStatus == "Bonus" then', '        elseif rotationStatus == "Bonus" or rotationStatus == nil then rotationStatus = "OK"\n        elseif false then', 1)]),
    ('M31', 'status upgrade with crop rotation off', 'SFS',
     [('    if self.settings.cropRotation and rotationStatus ~= "Fatigue" then\n        local lc', '    if rotationStatus ~= "Fatigue" then\n        local lc', 1)]),
    ('M32', 'a forage paying window shows Bonus', 'SFS',
     [('(not forage and (field.rotationBonusDaysLeft or 0) > 0)', '((field.rotationBonusDaysLeft or 0) > 0)', 1)]),
    ('M33', 'a paying window adds no Bonus', 'SFS',
     [('(not forage and (field.rotationBonusDaysLeft or 0) > 0)', 'false', 1)]),
    ('M34', 'XML save drops the area', 'SFS',
     [('                setXMLFloat(xmlFile, fieldKey .. "#legumeCreditHa", field.legumeCreditHa)\n', '', 1)]),
    ('M35', 'XML save drops the rate', 'SFS',
     [('                setXMLFloat(xmlFile, fieldKey .. "#legumeCreditRate", field.legumeCreditRate)\n', '', 1)]),
    ('M36', 'ledger export drops the area', 'SFS',
     [('                e.legumeCreditHa = field.legumeCreditHa\n', '', 1)]),
    ('M37', 'ledger import drops the rate', 'SFS',
     [('                f.legumeCreditRate = math.max(0, e.legumeCreditRate)\n', '', 1)]),
    ('M38', 'pea factor equals soybean', 'CONST',
     [('        pea         = 0.15,', '        pea         = 0.25,', 1)]),
    ('M39', 'beans as Phaseolus', 'CONST',
     [('        beans       = 0.20,', '        beans       = 0.50,', 1)]),
    ('M40', 'English help keeps the old three days', 'EN',
     [('Each harvest pays once.', 'Each harvest pays once, for 3 days.', 1)]),
    ('M41', 'guide fallback keeps clover', 'GUIDE',
     [('2. Legume crops (soy, peas) add free N', '2. Legume crops (soy, clover) add free N', 1)]),
    ('M42', 'an older rate-less window blocks the owed credit', 'SFS',
     [('                if windowFree or field.legumeCreditRate == nil then', '                if windowFree then', 1)]),
    ('M43', 'lapse only with crop rotation on', 'SFS',
     [('    if season and season ~= seasonal.SPRING_SEASON and field.legumeCreditRate ~= nil then', '    if self.settings.cropRotation and season and season ~= seasonal.SPRING_SEASON and field.legumeCreditRate ~= nil then', 1)]),
    ('M44', 'foresight ignores the credit after a legume', 'SFS',
     [('    if status == "OK" and cr and rotationOn\n       and self:_isCreditLegume(string.lower(candidateCropName)) then', '    if false then', 1)]),
    ('M50', 'foresight upgrade with crop rotation off', 'SFS',
     [('    if status == "OK" and cr and rotationOn\n', '    if status == "OK" and cr\n', 1)]),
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
