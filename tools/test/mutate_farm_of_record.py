#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""FarmOfRecord and the T18 reroll consumer: does the bar catch the wrong versions?

Twenty-seven mutants, each a plausible way to get the farm of record wrong, and each must
send FarmOfRecord_spec_test.lua RED. Every edit asserts it LANDED by exact occurrence
count; restore is proved by sha256. Run from tools/test:  py mutate_farm_of_record.py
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
FOR = os.path.join(ROOT, "src", "FarmOfRecord.lua")
SFS = os.path.join(ROOT, "src", "SoilFertilitySystem.lua")
BAR = "FarmOfRecord_spec_test.lua"
SELECT = ["--loads", "src/FarmOfRecord.lua"]
BAR_RE = re.compile(re.escape(BAR) + r"[^\n(]*\((\d+) passed, (\d+) failed")

MUTATIONS = [
    ("M1 reroll ignores the contract (old behaviour)", SFS,
     [("            if reason ~= FarmOfRecord.NONE and reason ~= FarmOfRecord.OFFERED then\n", "            if reason ~= FarmOfRecord.NONE and reason ~= FarmOfRecord.OFFERED and reason ~= FarmOfRecord.CONTRACT and reason ~= FarmOfRecord.FINISHED then\n", 1)]),
    ("M2 reroll keeps an offered contract too", SFS,
     [("            if reason ~= FarmOfRecord.NONE and reason ~= FarmOfRecord.OFFERED then\n", "            if reason ~= FarmOfRecord.NONE then\n", 1)]),
    ("M3 reroll treats unknown as open land", SFS,
     [("            if reason ~= FarmOfRecord.NONE and reason ~= FarmOfRecord.OFFERED then\n", "            if reason == FarmOfRecord.OWNED or reason == FarmOfRecord.CONTRACT or reason == FarmOfRecord.FINISHED then\n", 1)]),
    ("M4 reroll re-rolls a finished, undismissed contract", SFS,
     [("            if reason ~= FarmOfRecord.NONE and reason ~= FarmOfRecord.OFFERED then\n", "            if reason ~= FarmOfRecord.NONE and reason ~= FarmOfRecord.OFFERED and reason ~= FarmOfRecord.FINISHED then\n", 1)]),
    ("M5 finished is reported as contract", FOR,
     [("return finished.farmId, FOR.FINISHED, finished end", "return finished.farmId, FOR.CONTRACT, finished end", 1)]),
    ("M6 a started contract returns farm 1", FOR,
     [("if working ~= nil then return working.farmId, FOR.CONTRACT, working end", "if working ~= nil then return 1, FOR.CONTRACT, working end", 1)]),
    ("M7 the parcel match uses the field object id", FOR,
     [("field.farmland.id or nil\n        if parcel == farmlandId then", "field.id or nil\n        if parcel == farmlandId then", 1)]),
    ("M8 owner 0 and the tour and invalid ids count as a farm", FOR,
     [("return type(v) == \"number\" and v >= 1 and v <= max and v == math.floor(v)", "return type(v) == \"number\" and v >= 0 and v <= 15", 1)]),
    ("M9 the owner getter is not guarded", FOR,
     [("local ok, owner = pcall(fm.getFarmlandOwner, fm, farmlandId)", "local ok, owner = true, fm:getFarmlandOwner(farmlandId)", 1)]),
    ("M10 a non-number owner is read as unowned", FOR,
     [("    if not ok or type(owner) ~= \"number\" then return nil, FOR.UNKNOWN, nil end\n    if isFarmId(owner)", "    if not ok then return nil, FOR.UNKNOWN, nil end\n    if type(owner) ~= \"number\" then owner = 0 end\n    if isFarmId(owner)", 1)]),
    ("M11 a missing mission manager crashes", FOR,
     [("    if mm == nil then return nil end\n", "", 1)]),
    ("M12 a mission without a field is counted", FOR,
     [("        if parcel == farmlandId then\n", "        if parcel == farmlandId or field == nil then\n", 1)]),
    ("M13 owner is read after contracts (owned land with a stale mission)", FOR,
     [("    if isFarmId(owner) then return owner, FOR.OWNED, nil end\n    if owner ~= 0 then return nil, FOR.UNKNOWN, nil end\n\n    local working, finished, offered, unreadable = findMission(farmlandId)\n",
       "    local working, finished, offered, unreadable = findMission(farmlandId)\n    if finished ~= nil and working == nil and owner ~= 0 then return finished.farmId, FOR.FINISHED, finished end\n    if isFarmId(owner) then return owner, FOR.OWNED, nil end\n    if owner ~= 0 then return nil, FOR.UNKNOWN, nil end\n", 1)]),
    ("M14 the caller's farm replaces the contract farm", FOR,
     [("if working ~= nil then return working.farmId, FOR.CONTRACT, working end", "if working ~= nil then return (g_currentMission and g_currentMission:getFarmId()) or working.farmId, FOR.CONTRACT, working end", 1)]),
    ("M15 the not-buyable id reads as open land", FOR,
     [("if notBuyable ~= nil and farmlandId == notBuyable then", "if false then", 1)]),
    ("M16 an unmapped id reads as open land", FOR,
     [("if okF and farmland == nil then return nil, FOR.NOT_FARMLAND, nil end", "", 1)]),
    ("M17 a finished contract beats a working one", FOR,
     [("    if working ~= nil then return working.farmId, FOR.CONTRACT, working end\n    if finished ~= nil then", "    if finished ~= nil then", 1),
      ("    if offered ~= nil then return nil, FOR.OFFERED, offered end\n", "    if working ~= nil then return working.farmId, FOR.CONTRACT, working end\n    if offered ~= nil then return nil, FOR.OFFERED, offered end\n", 1)]),
    ("M18 a dismissed mission is counted as finished", FOR,
     [("elseif isFinished == true then finished = finished or mission", "elseif true then finished = finished or mission", 1)]),
    ("M19 farm ids above MAX_FARM_ID accepted", FOR,
     [("type(FarmManager.MAX_FARM_ID) == \"number\") and FarmManager.MAX_FARM_ID or 8", "type(FarmManager.MAX_FARM_ID) == \"number\") and 13 or 13", 1)]),
    ("M20 an unreadable started mission reads as open land", FOR,
     [("    if unreadable then return nil, FOR.UNKNOWN, nil end\n", "", 1)]),
    ("M21 a fractional id is accepted", FOR,
     [(" or farmlandId ~= math.floor(farmlandId) then", " then", 1)]),
    ("M22 the reroll runs without FarmOfRecord", SFS,
     [("    if FarmOfRecord == nil then\n", "    if false then\n", 1)]),
    ("M23 a mission whose getter is missing is treated as not started", FOR,
     [("elseif inProgress == nil or isFinished == nil then unreadable = true end", "end", 1)]),
    # R-142 (2026-12-15): decisions 1, 4 and 5 as source rows (group C reads SOURCE_TEXT)
    ("M24 the helper reads contractor access (decision 5)", FOR,
     [("    if isFarmId(owner) then return owner, FOR.OWNED, nil end\n",
       "    if isFarmId(owner) then\n        local ah = g_currentMission ~= nil and g_currentMission.accessHandler or nil\n        if ah ~= nil and ah.canFarmAccessOtherId ~= nil then owner = owner end\n        return owner, FOR.OWNED, nil\n    end\n", 1)]),
    ("M25 forField takes an index of g_fieldManager.fields (decision 4)", FOR,
     [("    local id = type(field) == \"table\" and type(field.farmland) == \"table\" and field.farmland.id or nil\n",
       "    if type(field) == \"number\" and g_fieldManager ~= nil then field = g_fieldManager.fields[field] end\n    local id = type(field) == \"table\" and type(field.farmland) == \"table\" and field.farmland.id or nil\n", 1)]),
    ("M26 the canonical file logs through Soil Fertilizer (decision 1)", FOR,
     [("    if id == nil then return nil, FOR.UNKNOWN, nil end\n",
       "    if id == nil then if SoilLogger ~= nil then SoilLogger.debug(\"FarmOfRecord: no farmland\") end return nil, FOR.UNKNOWN, nil end\n", 1)]),
    ("M27 the canonical-file note is dropped (decision 1)", FOR,
     [("-- CANONICAL FILE (decision R-142", "-- SHARED FILE (decision R-142", 1)]),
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
    files = [SFS, FOR]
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
