#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""#1261 fungicide catalog: no control for verticillium, ergot and head blight strobilurins, noControl advice, no window at control 0: does the bar catch the wrong fixes?

23 mutants, each a plausible wrong version, and each must send SF-1261-fungicide_catalog_test.lua RED:

  M01  ergot back in the fhb category                                  A3 and the ergot rows
  M02  verticillium category default removed                           A1 rows
  M03  ergot category default 0.25                                     A2 rows
  M04  fhb category default removed                                    B1 rows
  M05  prothioconazole head blight back to .92                         B1 and D rows
  M06  azoxystrobin head blight back to .60                            B2
  M07  flusilazole left at .55                                         B1
  M08  baseRate ignores the category default                           A rows
  M10  noControl never set                                             D1 D2
  M11  noControl also set for hybrids                                  D10
  M12  noControl at the floor instead of under it                      D5 D8 flags
  M13  menu path grants the floor window at control 0                  G3 G4 G5 G10
  M14  menu path drops the window whenever the disease is unknown too  SF other bars
  M15  spray path grants at control 0                                  Z rows
  M16  spray path zero flag never set for a single product             Z1 to Z7
  M17  spray path zero flag never set for a blend                      Z8
  M18  spray path zero flag for a blend uses the min over partners     P3
  M19  spray path refuses the window for any weak product              P rows
  M20  scout dialog ignores noControl                                  E2
  M21  console ignores noControl                                       E4 E5
  M22  hotkey message ignores noControl                                E9
  M23  console report still offers Treat with                          E3

Bars: SF-1261-fungicide_catalog_test.lua and SF-1261-fungicide_spray_protection_test.lua
(run with --targets for both).

Selection: run-tests.mjs (the whole suite). A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf1261_fungicide_catalog.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-1261-fungicide_catalog_test.lua'
SELECT = []
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "CONST": os.path.join(ROOT, *['src', 'config', 'Constants.lua']),
    "DIS": os.path.join(ROOT, *['src', 'DiseaseSystem.lua']),
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "GUI": os.path.join(ROOT, *['src', 'settings', 'SoilSettingsGUI.lua']),
    "DLG": os.path.join(ROOT, *['src', 'ui', 'SoilScoutDialog.lua']),
    "MGR": os.path.join(ROOT, *['src', 'SoilFertilityManager.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M01', 'ergot back in the fhb category', 'CONST',
     [('ergot              = { cat="ergot",', 'ergot              = { cat="fhb",  ', 1)]),
    ('M02', 'verticillium category default removed', 'CONST',
     [('    verticillium = 0,\n', '', 1)]),
    ('M03', 'ergot category default 0.25', 'CONST',
     [('    ergot        = 0,\n', '    ergot        = 0.25,\n', 1)]),
    ('M04', 'fhb category default removed', 'CONST',
     [('    fhb          = 0,\n', '', 1)]),
    ('M05', 'prothioconazole head blight back to .92', 'CONST',
     [('fhb=.48', 'fhb=.92', 1)]),
    ('M06', 'azoxystrobin head blight back to .60', 'CONST',
     [('              fhb=0, pasmo=.75 } },', '              fhb=.60, pasmo=.75 } },', 1)]),
    ('M07', 'flusilazole left at .55', 'CONST',
     [('septoria=.70, fhb=.32 } },', 'septoria=.70, fhb=.55 } },', 1)]),
    ('M08', 'baseRate ignores the category default', 'DIS',
     [('    if catDefault ~= nil then return catDefault end\n', '', 1)]),
    ('M10', 'noControl never set', 'DIS',
     [('if def.requiresModes == nil and ranked[1] and ranked[1].rate < minEff then noControl = true end', '', 1)]),
    ('M11', 'noControl also set for hybrids', 'DIS',
     [('if def.requiresModes == nil and ranked[1]', 'if ranked[1]', 1)]),
    ('M12', 'noControl at the floor instead of under it', 'DIS',
     [('ranked[1].rate < minEff then noControl', 'ranked[1].rate <= minEff + 0.5 then noControl', 1)]),
    ('M13', 'menu path grants the floor window at control 0', 'SFS',
     [('if control > 0 or SoilDiseaseSystem.diseaseDef(effDiseaseId) == nil then', 'if true then', 1)]),
    ('M14', 'menu path drops the window whenever the disease is unknown too', 'SFS',
     [('if control > 0 or SoilDiseaseSystem.diseaseDef(effDiseaseId) == nil then', 'if control > 0 then', 1)]),
    ('M15', 'spray path grants at control 0', 'SFS',
     [('if not catalogControlZero and self:_grantCropProtection(fieldId, field, "fungicide") then', 'if self:_grantCropProtection(fieldId, field, "fungicide") then', 1)]),
    ('M16', 'spray path zero flag never set for a single product', 'SFS',
     [('            catalogControlZero = control <= 0\n', '', 1)]),
    ('M17', 'spray path zero flag never set for a blend', 'SFS',
     [('            catalogControlZero = best <= 0\n', '', 1)]),
    ('M18', 'spray path zero flag for a blend uses the min over partners', 'SFS',
     [('            catalogControlZero = best <= 0\n', '            catalogControlZero = best <= 0.5\n', 1)]),
    ('M19', 'spray path refuses the window for any weak product', 'SFS',
     [('            catalogControlZero = control <= 0\n', '            catalogControlZero = control < 0.5\n', 1)]),
    ('M20', 'scout dialog ignores noControl', 'DLG',
     [('if rep.recommend and rep.recommend.noControl then', 'if false then', 1)]),
    ('M21', 'console ignores noControl', 'GUI',
     [('        if rec.noControl then\n', '        if false then\n', 1)]),
    ('M22', 'hotkey message ignores noControl', 'MGR',
     [('if rep.diseaseId and rep.recommend and rep.recommend.noControl then', 'if false then', 1)]),
    ('M23', 'console report still offers Treat with', 'GUI',
     [('if rep.recommend and rep.recommend.noControl then', 'if false then', 1)]),
]


def read(path):
    with io.open(path, "r", encoding="utf-8", newline="") as fh:
        return fh.read()


def write(path, s):
    with io.open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(s)


SPRAY_IDS = ('M15', 'M16', 'M17', 'M18', 'M19')   # judged against the spray bar: mutate_sf1261_fungicide_spray.py
MUTATIONS = [m for m in MUTATIONS if m[0] not in SPRAY_IDS]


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
