#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""The disease comes from the crop in the field: do the bars catch the wrong fixes?

Twenty-one mutants, each a plausible way to get the crop rule wrong, and each must send
SF-disease_sown_crop_test.lua or SF-disease_sown_crop_panel_test.lua RED:

  M1   daily onset back on lastCrop                 wheat after soybean rolls a soybean disease.
  M2   preventative treatment back on lastCrop      the treatment targets a soybean disease.
  M3   test command back on lastCrop                SoilSetDisease auto picks a soybean disease.
  M4   "lastCrop or sownCrop" at the three picks    last year's crop wins again.
  M5   "sownCrop" only at the three picks           nothing sown asks with nil, no fallback.
  M6   test command falls back to lastCrop2         nothing sown asks about the wrong crop.
  M7   hybrid pre-pass back on lastCrop             wheat after soybean breeds the pulse complex.
  M8   hybrid pre-pass with no fallback             nothing sown breeds no family complex.
  M9   scouted report label back on lastCrop        "Crop: SOYBEAN" next to a wheat disease.
  M10  unscouted report label back on lastCrop      the same, before the field is scouted.
  M11  test command result label back on lastCrop   the console names the wrong crop.
  M12  admin Set Disease list back on lastCrop      the list offers only soybean diseases.
  M13  admin list with "lastCrop or sownCrop"       last year's crop wins in the list.
  M14  daily onset: sownCrop only if registered     an unknown sown crop gets last year's list.
  M15  treatment: sownCrop only if registered       the same, at the preventative target.
  M16  test command: sownCrop only if registered    the same, at the SoilSetDisease auto pick.
  M17  admin list: sownCrop only if registered      the same, in the Set Disease list.
  M18  hybrid pre-pass "lastCrop or sownCrop"       last year's crop picks the complex.
  M19  report labels "lastCrop or sownCrop"         the report names last year's crop.
  M20  the load drops #sownCrop                     a reload loses the sown crop.
  M21  the save drops #sownCrop                     the same, from the save side.

Selection: the bars are run with --loads src/DiseaseSystem.lua (both bars load it), which
keeps each run short. A stale .bak next to a source means an earlier run was killed
mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes ("Lua error ... failed before the error") does not count as a result, so a
crash is reported as DID NOT RUN, never as green.

Run from tools/test:  py mutate_sf_disease_sown_crop.py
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
SFS = os.path.join(ROOT, "src", "SoilFertilitySystem.lua")
HYB = os.path.join(ROOT, "src", "HybridStrains.lua")
PAN = os.path.join(ROOT, "src", "ui", "SoilSettingsPanel.lua")
BARS = ["SF-disease_sown_crop_test.lua", "SF-disease_sown_crop_panel_test.lua"]
SELECT = ["--loads", "src/DiseaseSystem.lua"]
# "failed)" and not "failed before the error)": a bar that crashed is not a result.
BAR_RES = [re.compile(re.escape(b) + r"[^\n(]*\((\d+) passed, (\d+) failed\)") for b in BARS]

ONSET = ("        local picked = SoilDiseaseSystem.selectDisease(field.sownCrop or field.lastCrop,"
         " season, isRaining, isCool, seed)\n")
TREAT = "        effDiseaseId = SoilDiseaseSystem.selectDisease(field.sownCrop or field.lastCrop, season, isWet, isCool,\n"
DEBUG = "        local picked = SoilDiseaseSystem.selectDisease(field.sownCrop or field.lastCrop, season, isWet, isCool,\n"
PICK = "selectDisease(field.sownCrop or field.lastCrop,"
HYBRID = "    local crop = field and (field.sownCrop or field.lastCrop)\n"
SCOUTED = ("        diseaseId = field.activeDisease,\n"
           "        crop = field.sownCrop or field.lastCrop,  -- the same crop as the disease pick\n")
UNSCOUTED = "            crop = field.sownCrop or field.lastCrop,  -- the same crop as the disease pick\n"
DEBUG_RET = "disease = field.activeDisease, crop = field.sownCrop or field.lastCrop }\n"
PANEL = "SoilDiseaseSystem.cropDiseases(info.sownCrop or info.lastCrop)"
LABELS = "crop = field.sownCrop or field.lastCrop,  -- the same crop as the disease pick\n"
XML_SAVE = "            setXMLString(xmlFile, fieldKey .. \"#sownCrop\", field.sownCrop or \"\")\n"
XML_LOAD = "            sownCrop = getXMLString(xmlFile, fieldKey .. \"#sownCrop\"),\n"
# A plausible wrong fix: use the sown crop only when the registry knows it.
KNOWN = "(field.sownCrop and SoilConstants.DISEASE_REGISTRY[string.lower(field.sownCrop)] and field.sownCrop) or field.lastCrop"
KNOWN_INFO = "(info.sownCrop and SoilConstants.DISEASE_REGISTRY[string.lower(info.sownCrop)] and info.sownCrop) or info.lastCrop"

MUTATIONS = [
    ("M1 daily onset back on lastCrop", SFS, [(ONSET, ONSET.replace("field.sownCrop or field.lastCrop", "field.lastCrop"), 1)]),
    ("M2 treatment back on lastCrop", SFS, [(TREAT, TREAT.replace("field.sownCrop or field.lastCrop", "field.lastCrop"), 1)]),
    ("M3 test command back on lastCrop", SFS, [(DEBUG, DEBUG.replace("field.sownCrop or field.lastCrop", "field.lastCrop"), 1)]),
    ("M4 lastCrop or sownCrop at the three picks", SFS,
     [(PICK, "selectDisease(field.lastCrop or field.sownCrop,", 3)]),
    ("M5 sownCrop only at the three picks", SFS, [(PICK, "selectDisease(field.sownCrop,", 3)]),
    ("M6 test command falls back to lastCrop2", SFS,
     [(DEBUG, DEBUG.replace("field.sownCrop or field.lastCrop", "field.sownCrop or field.lastCrop2"), 1)]),
    ("M7 hybrid pre-pass back on lastCrop", HYB, [(HYBRID, "    local crop = field and field.lastCrop\n", 1)]),
    ("M8 hybrid pre-pass with no fallback", HYB, [(HYBRID, "    local crop = field and field.sownCrop\n", 1)]),
    ("M9 scouted report label back on lastCrop", SFS,
     [(SCOUTED, SCOUTED.replace("field.sownCrop or field.lastCrop", "field.lastCrop"), 1)]),
    ("M10 unscouted report label back on lastCrop", SFS,
     [(UNSCOUTED, UNSCOUTED.replace("field.sownCrop or field.lastCrop", "field.lastCrop"), 1)]),
    ("M11 test command result label back on lastCrop", SFS,
     [(DEBUG_RET, "disease = field.activeDisease, crop = field.lastCrop }\n", 1)]),
    ("M12 admin Set Disease list back on lastCrop", PAN,
     [(PANEL, "SoilDiseaseSystem.cropDiseases(info.lastCrop)", 1)]),
    ("M13 admin list with lastCrop or sownCrop", PAN,
     [(PANEL, "SoilDiseaseSystem.cropDiseases(info.lastCrop or info.sownCrop)", 1)]),
    ("M14 daily onset: sownCrop only if registered", SFS,
     [(ONSET, ONSET.replace("field.sownCrop or field.lastCrop", KNOWN), 1)]),
    ("M15 treatment: sownCrop only if registered", SFS,
     [(TREAT, TREAT.replace("field.sownCrop or field.lastCrop", KNOWN), 1)]),
    ("M16 test command: sownCrop only if registered", SFS,
     [(DEBUG, DEBUG.replace("field.sownCrop or field.lastCrop", KNOWN), 1)]),
    ("M17 admin list: sownCrop only if registered", PAN,
     [(PANEL, "SoilDiseaseSystem.cropDiseases(" + KNOWN_INFO + ")", 1)]),
    ("M18 hybrid pre-pass with lastCrop or sownCrop", HYB,
     [(HYBRID, "    local crop = field and (field.lastCrop or field.sownCrop)\n", 1)]),
    ("M19 report labels with lastCrop or sownCrop", SFS,
     [(LABELS, LABELS.replace("field.sownCrop or field.lastCrop", "field.lastCrop or field.sownCrop"), 2)]),
    ("M20 the load drops #sownCrop", SFS, [(XML_LOAD, "", 1)]),
    ("M21 the save drops #sownCrop", SFS, [(XML_SAVE, "", 1)]),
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
    """Passed and failed summed over both bars; None when a bar did not run."""
    proc = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=HERE, capture_output=True, text=True)
    out = (proc.stdout or "") + (proc.stderr or "")
    passed, failed = 0, 0
    for rx in BAR_RES:
        m = rx.search(out)
        if not m:
            return None, None, out.strip()[-600:]
        passed += int(m.group(1))
        failed += int(m.group(2))
    return passed, failed, ""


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


def main():
    files = [SFS, HYB, PAN]
    stale = [f + ".bak" for f in files if os.path.exists(f + ".bak")]
    if stale:
        print("ABORT: a stale backup exists (an earlier run was killed mid-mutant): %s\n"
              "Restore the source from it (or from git) and delete it first." % ", ".join(stale))
        return 1
    base = {f: digest(f) for f in files}
    p, f, tail = run_bar()
    if p is None or f != 0 or p == 0:
        print("ABORT: the bars are not green before mutating.\n" + tail)
        return 1
    print("baseline        : %d passed, %d failed\n" % (p, f))

    killed, survived, unapplied = 0, [], []
    for name, path, edits in MUTATIONS:
        base_src = read(path)
        mutated, why = apply(base_src, edits)
        if mutated is None or mutated == base_src:
            unapplied.append(name)
            print("  %-48s MUTATION DID NOT APPLY (%s)" % (name, why))
            continue
        shutil.copyfile(path, path + ".bak")
        try:
            write(path, mutated)
            mp, mf, mtail = run_bar()
        finally:
            shutil.copyfile(path + ".bak", path)
            os.remove(path + ".bak")
        if mf is None:
            print("  %-48s DID NOT RUN\n%s" % (name, mtail))
            survived.append(name)
        elif mf > 0:
            killed += 1
            print("  %-48s KILLED (%d red)" % (name, mf))
        else:
            survived.append(name)
            print("  %-48s SURVIVED" % name)

    if any(digest(f) != base[f] for f in files):
        print("\nRESULT: restore FAILED, a file is not byte-identical.")
        return 1
    p2, f2, _ = run_bar()
    print("\nafter restore   : %d passed, %d failed (sources byte-identical)" % (p2, f2))
    if f2 != 0 or p2 != p:
        print("RESULT: the bars are not green again after restore.")
        return 1
    if unapplied:
        print("RESULT: %d mutation(s) did not apply; a red result would be unattributable." % len(unapplied))
        return 1
    if survived:
        print("RESULT: %d SURVIVED: %s" % (len(survived), "; ".join(survived)))
        return 1
    print("RESULT: %d killed, 0 survived, 0 unapplied." % killed)
    return 0


if __name__ == "__main__":
    sys.exit(main())
