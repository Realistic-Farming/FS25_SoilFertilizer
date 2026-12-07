#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""The crop history shifts one time for each crop cycle: does the bar catch the wrong fixes?

Each mutant is a plausible way to get the cycle rule, its save or its load wrong, and
each must send SF-history_shift_once_per_cycle_test.lua RED:

  M1   the flag is never set                       every later day shifts again.
  M2   sowing does not clear the flag              a real next harvest does not shift.
  M3   sowing sets the flag to nil, not false      a new cycle reads as an old save.
  M4   sowing does not record the crop             the rest of the old crop shifts.
  M5   the flag is not saved to soilData.xml       a load forgets the cycle.
  M6   the flag is saved under the wrong key       the load finds no value.
  M7   the flag is not loaded                      a load forgets the cycle.
  M8   a saved 0 loads as true                     false does not round-trip.
  M9   a nil flag writes an attribute              an old-save field loads as false.
  M10  a nil flag is read as clear (false)         an old save forgets the first cut.
  M11  a nil flag uses the old day rule            an old save loaded mid-harvest
                                                   shifts again past midnight.
  M12  the forage gate is ">=", not ">"            a forage cut one period on shifts.
  M13  the forage rule is removed                  a forage cut 3 days later does not
                                                   shift.
  M14  the different-crop rule is removed          an old save's new crop does not shift.
  M15  the different-next-crop guard is removed    the rest of the old crop shifts.
  M16  that guard sets the flag                    the new crop's first cut does not shift.
  M17  the sowing-day guard is removed             the rest of the old crop shifts when
                                                   the same crop is drilled behind it.
  M18  the sowing-day guard sets the flag          the new crop's first cut does not shift.
  M19  the sowing-day window is "<", not "<="      a cut 2 periods after sowing shifts.
  M20  the 6-period limit is ">=", not ">"         a cut exactly 6 periods later shifts.
  M21  the limit ignores the days per period       15 days at 3 per period shifts.
  M22  a set flag never shifts                     an unsown repeat crop is never found.
  M23  the ledger load has no type check           a value that is not a boolean loads.
  M24  the ledger does not save the flag           a ledger restore forgets the cycle.
  M25  soilData.xml does not save the cycle crop   the load forgets it.
  M26  the ledger does not restore the cycle crop  the restore forgets it.
  M27  the different-next-crop guard has no limit  an old crop that comes back after
                                                   a lost sowing never shifts again.
  M28  the forage window is always 1 day          a 3-day pause at 10 days per period
                                                   shifts a forage again.
  M29  a cut with no area is not stopped early     it shifts with no record.
  M30  no pixel scale is not stopped early         the cut raises an error.
  M31  every sowing pass records the day           a sowing over days delays the shift.
  M32  the sowing day is never recorded            a rain pause after a sowing shifts.
  M33  the DAILY growth mode is ignored            a crop ready in 3 days does not shift.
  M34  the window is 1 period, not 2               a 2-day pause shifts at 1 day/period.
  M35  the sowing day is not saved                 the load forgets it.
  M36  the sowing day is not loaded                the load forgets it.
  M37  the ledger does not save the sowing day     the restore forgets it.
  M38  the ledger does not restore the sowing day  the restore forgets it.
  M39  a NaN area is not stopped early             a NaN cut shifts the history.
  M40  every crop that regrows uses the forage     a 2-day pause in a sugarcane harvest
       rule                                        shifts again (false Fatigue).
  M41  the forage rule keys on regrows             a forage with no regrows flag does
                                                   not shift on a regrowth cut.
  M42  the sowing day needs a set flag             an old-save field sown during a
                                                   harvest forgets the day.
  M43  a sowing with no known seed keeps the       a stale crop of the cycle hides the
       old cycle crop                              new crop's shift.

Selection: every mutant edits src/SoilFertilitySystem.lua, so the bar is run with
--loads src/SoilFertilitySystem.lua (every bench that can see that file). A stale .bak
next to the source means an earlier run was killed mid-mutant; the script refuses to
start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor.

Run from tools/test:  py mutate_sf_history_shift_once.py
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
BAR = "SF-history_shift_once_per_cycle_test.lua"
SELECT = ["--loads", "src/SoilFertilitySystem.lua"]
BAR_RE = re.compile(re.escape(BAR) + r"[^\n(]*\((\d+) passed, (\d+) failed")

SOW = ("    field.historyShiftedThisCycle = false\n"
       "    field.historyCycleCrop = nil\n")
MARK = "    if markCycle then field.historyShiftedThisCycle = true end\n"
XML_SET = ("                setXMLInt(xmlFile, fieldKey .. \"#historyShiftedThisCycle\", "
           "field.historyShiftedThisCycle and 1 or 0)\n")
XML_GATE = ("            if field.historyShiftedThisCycle ~= nil then\n"
            "                setXMLInt(")
XML_GET = "            self.fieldData[fieldId].historyShiftedThisCycle = (historyShifted == 1)\n"
LOCAL = "    local shiftedThisCycle = field.historyShiftedThisCycle\n"
REGROW = ("    elseif forageCut then\n"
          "        newHarvestEvent = daysSinceCut > daysPerPeriod\n")
FORAGE = "    local forageCut = SoilConstants.PERENNIAL_FORAGE_NAMES ~= nil\n"
SOW_CLEAR = ("    field.historyShiftedThisCycle = false\n"
             "    field.historyCycleCrop = nil\n")
DIFF = ("    if field.lastCrop ~= fruitDesc.name then\n"
        "        newHarvestEvent = true\n"
        "    elseif forageCut then\n")
NEXT_GUARD = ("    elseif shiftedThisCycle == false and field.historyCycleCrop ~= nil\n"
              "           and field.historyCycleCrop ~= fruitDesc.name and daysSinceCut <= halfYearDays then\n"
              "        newHarvestEvent = false\n"
              "        markCycle = false\n")
DAY_GUARD = ("    elseif shiftedThisCycle == false and field.historyCycleSowDay ~= nil\n"
             "           and (currentDay - field.historyCycleSowDay) <= noCropReadyDays then\n"
             "        newHarvestEvent = false\n"
             "        markCycle = false\n")
SOW_DAY = "    if field.historyShiftedThisCycle ~= false or field.historyCycleSowDay == nil then\n"
WINDOW = ("    local noCropReadyDays = (GrowthMode ~= nil and growthMode == GrowthMode.DAILY) and 2\n"
          "                            or 2 * daysPerPeriod\n")
XML_SOW = "                setXMLInt(xmlFile, fieldKey .. \"#historyCycleSowDay\", field.historyCycleSowDay)\n"
XML_SOW_GET = "            self.fieldData[fieldId].historyCycleSowDay = historyCycleSowDay\n"
LEDGER_SOW_PUT = "                e.historyCycleSowDay = field.historyCycleSowDay\n"
LEDGER_SOW_GET = "                f.historyCycleSowDay = e.historyCycleSowDay\n"
LIMIT = "        newHarvestEvent = daysSinceCut > halfYearDays\n"
HALF = "    local halfYearDays = 6 * daysPerPeriod\n"
AREA = "    if not area or not (area > 0) then return end   -- also stops a NaN area\n"
PIXELS = ("    if not g_currentMission or type(g_currentMission.getFruitPixelsToSqm) ~= \"function\" then\n"
          "        SoilLogger.debug(\"updateFieldNutrients: getFruitPixelsToSqm unavailable - skipping depletion for field %d\", fieldId)\n"
          "        return\n"
          "    end\n")
LEDGER_GET = ("            if type(e.historyShiftedThisCycle) == \"boolean\" then\n"
              "                f.historyShiftedThisCycle = e.historyShiftedThisCycle\n")
LEDGER_PUT = "                e.historyShiftedThisCycle = field.historyShiftedThisCycle\n"
XML_CROP = "                setXMLString(xmlFile, fieldKey .. \"#historyCycleCrop\", field.historyCycleCrop)\n"
LEDGER_CROP = "                f.historyCycleCrop = e.historyCycleCrop\n"

MUTATIONS = [
    ("M1 the flag is never set", SFS, [(MARK, "", 1)]),
    ("M2 sowing does not clear the flag", SFS, [(SOW, "    field.historyCycleCrop = nil\n", 1)]),
    ("M3 sowing sets the flag to nil", SFS,
     [(SOW, "    field.historyShiftedThisCycle = nil\n    field.historyCycleCrop = nil\n", 1)]),
    ("M4 sowing does not record the crop", SFS,
     [("            field.historyCycleCrop = cycleDesc.name\n", "", 1)]),
    ("M5 the flag is not saved", SFS, [(XML_SET, "", 1)]),
    ("M6 the flag is saved under the wrong key", SFS,
     [(XML_SET, XML_SET.replace("#historyShiftedThisCycle", "#historyShifted"), 1)]),
    ("M7 the flag is not loaded", SFS, [(XML_GET, "", 1)]),
    ("M8 a saved 0 loads as true", SFS,
     [(XML_GET, XML_GET.replace("(historyShifted == 1)", "(historyShifted ~= nil)"), 1)]),
    ("M9 a nil flag writes an attribute", SFS,
     [(XML_GATE, "            if true then\n                setXMLInt(", 1)]),
    ("M10 a nil flag is read as clear", SFS,
     [(LOCAL, LOCAL + "    if shiftedThisCycle == nil then shiftedThisCycle = false end\n", 1)]),
    ("M11 a nil flag uses the old day rule", SFS,
     [(NEXT_GUARD, "    elseif shiftedThisCycle == nil then\n"
                   "        newHarvestEvent = field.lastHarvest ~= currentDay\n" + NEXT_GUARD, 1)]),
    ("M12 the forage gate is >=", SFS,
     [(REGROW, REGROW.replace("> daysPerPeriod", ">= daysPerPeriod"), 1)]),
    ("M13 the forage rule is removed", SFS, [(REGROW, "", 1)]),
    ("M14 the different-crop rule is removed", SFS,
     [(DIFF, DIFF.replace("    if field.lastCrop ~= fruitDesc.name then\n", "    if false then\n"), 1)]),
    ("M15 the different-next-crop guard is removed", SFS, [(NEXT_GUARD, "", 1)]),
    ("M16 that guard sets the flag", SFS,
     [(NEXT_GUARD, NEXT_GUARD.replace("        markCycle = false\n", ""), 1)]),
    ("M17 the sowing-day guard is removed", SFS, [(DAY_GUARD, "", 1)]),
    ("M18 the sowing-day guard sets the flag", SFS,
     [(DAY_GUARD, DAY_GUARD.replace("        markCycle = false\n", ""), 1)]),
    ("M19 the sowing-day window is <, not <=", SFS,
     [(DAY_GUARD, DAY_GUARD.replace("<= noCropReadyDays then", "< noCropReadyDays then"), 1)]),
    ("M20 the 6-period limit is >=", SFS, [(LIMIT, LIMIT.replace("> halfYearDays", ">= halfYearDays"), 1)]),
    ("M21 the limit ignores the days per period", SFS,
     [(HALF, "    local halfYearDays = 6\n", 1)]),
    ("M22 a set flag never shifts", SFS, [(LIMIT, "        newHarvestEvent = false\n", 1)]),
    ("M23 the ledger load has no type check", SFS,
     [(LEDGER_GET, LEDGER_GET.replace("type(e.historyShiftedThisCycle) == \"boolean\"",
                                      "e.historyShiftedThisCycle ~= nil"), 1)]),
    ("M24 the ledger does not save the flag", SFS, [(LEDGER_PUT, "", 1)]),
    ("M25 soilData.xml does not save the cycle crop", SFS, [(XML_CROP, "", 1)]),
    ("M26 the ledger does not restore the cycle crop", SFS, [(LEDGER_CROP, "", 1)]),
    ("M27 the different-next-crop guard has no time limit", SFS,
     [(NEXT_GUARD, NEXT_GUARD.replace(" and daysSinceCut <= halfYearDays then", " then"), 1)]),
    ("M28 the forage window is always 1 day", SFS,
     [(REGROW, REGROW.replace("> daysPerPeriod", "> 1"), 1)]),
    ("M29 a cut with no area shifts", SFS, [(AREA, "", 1)]),
    ("M30 a cut with no pixel scale is not stopped early", SFS, [(PIXELS, "", 1)]),
    ("M31 every sowing pass records the day", SFS, [(SOW_DAY, "    if true then\n", 1)]),
    ("M32 the sowing day is never recorded", SFS, [(SOW_DAY, "    if false then\n", 1)]),
    ("M33 the DAILY growth mode is ignored", SFS,
     [(WINDOW, "    local noCropReadyDays = 2 * daysPerPeriod\n", 1)]),
    ("M34 the window is 1 period, not 2", SFS,
     [(WINDOW, WINDOW.replace("or 2 * daysPerPeriod", "or daysPerPeriod"), 1)]),
    ("M35 the sowing day is not saved", SFS, [(XML_SOW, "", 1)]),
    ("M36 the sowing day is not loaded", SFS, [(XML_SOW_GET, "", 1)]),
    ("M37 the ledger does not save the sowing day", SFS, [(LEDGER_SOW_PUT, "", 1)]),
    ("M38 the ledger does not restore the sowing day", SFS, [(LEDGER_SOW_GET, "", 1)]),
    ("M39 a NaN area is not stopped early", SFS,
     [(AREA, "    if not area or area <= 0 then return end\n", 1)]),
    ("M40 every crop that regrows uses the forage rule", SFS,
     [(FORAGE, "    local forageCut = fruitDesc.regrows == true or SoilConstants.PERENNIAL_FORAGE_NAMES ~= nil\n", 1)]),
    ("M41 the forage rule keys on regrows, not the forage list", SFS,
     [(FORAGE, "    local forageCut = fruitDesc.regrows == true or SoilConstants.PERENNIAL_FORAGE_NAMES == nil\n", 1)]),
    ("M42 the sowing day is recorded only when the flag is set", SFS,
     [(SOW_DAY, "    if field.historyShiftedThisCycle == true then\n", 1)]),
    ("M43 a sowing with no known seed keeps the old cycle crop", SFS,
     [(SOW_CLEAR, "    field.historyShiftedThisCycle = false\n", 1)]),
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
    proc = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=HERE, capture_output=True, text=True)
    out = (proc.stdout or "") + (proc.stderr or "")
    m = BAR_RE.search(out)
    if not m:
        return None, None, out.strip()[-600:]
    return int(m.group(1)), int(m.group(2)), ""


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
    files = [SFS]
    stale = [f + ".bak" for f in files if os.path.exists(f + ".bak")]
    if stale:
        print("ABORT: a stale backup exists (an earlier run was killed mid-mutant): %s\n"
              "Restore the source from it (or from git) and delete it first." % ", ".join(stale))
        return 1
    base = {f: digest(f) for f in files}
    p, f, tail = run_bar()
    if p is None or f != 0 or p == 0:
        print("ABORT: the bar is not green before mutating.\n" + tail)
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
        print("RESULT: the bar is not green again after restore.")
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
