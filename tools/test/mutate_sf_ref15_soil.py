#!/usr/bin/env python3
"""Reference month 15: Soil's season-scaled chemical durations (SoilDuration, SoilConstants.DURATION).
Each mutant is a plausible wrong version and must turn the bars red. Anchors are exact and must
apply exactly once. Restore is proved by sha256 per file.
Run from the repo root:  python3 tools/test/mutate_sf_ref15_soil.py   (--list prints the ids)"""
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DS = os.path.join("src", "utils", "DurationScaling.lua")
CO = os.path.join("src", "config", "Constants.lua")
RUN = ["node", os.path.join(ROOT, "tools", "test", "run-tests.mjs"),
       "--loads", DS, "--loads", CO]

TG_LINE = "    local tg = (g_currentMission ~= nil and g_currentMission.timeGuard) or g_timeGuard\n    if tg == nil then\n        return fallback"
MUTANTS = [
 ("S01 reference left at 3",               CO, [("    REFERENCE_DPP = 15,\n", "    REFERENCE_DPP = 3,\n", 1)]),
 ("S02 fungicide count left at 35",        CO, [("FUNGICIDE_DURATION_DAYS = 175,", "FUNGICIDE_DURATION_DAYS = 35,", 1)]),
 ("S03 herbicide count left at 14",        CO, [("HERBICIDE_DURATION_DAYS = 70,", "HERBICIDE_DURATION_DAYS = 14,", 1)]),
 ("S04 insecticide count left at 30",      CO, [("INSECTICIDE_DURATION_DAYS = 150,", "INSECTICIDE_DURATION_DAYS = 30,", 1)]),
 ("S05 drilling horizon left at 7",        CO, [("ESTABLISHMENT_HORIZON_DAYS = 35,", "ESTABLISHMENT_HORIZON_DAYS = 7,", 1)]),
 ("S06 absent plays the reference month",  CO, [("    ABSENT_DPP = 3,\n", "    ABSENT_DPP = 15,\n", 1)]),
 ("S07 absent plays a 1 day month",        CO, [("    ABSENT_DPP = 3,\n", "    ABSENT_DPP = 1,\n", 1)]),
 ("S08 Time Guard's reference ignored",    DS, [("    local ok, ref = pcall(function() return tg.REFERENCE_DAYS_PER_PERIOD end)\n", "    local ok, ref = false, nil\n", 1)]),
 ("S09 seasonScaled drops the reference",  DS, [("SoilDuration.getDaysPerPeriod(), SoilDuration.getReferenceDays())", "SoilDuration.getDaysPerPeriod())", 1)]),
 ("S10 reference below 1 accepted",        DS, [("or ref < 1 or ref ~= ref", "or ref ~= ref", 1)]),
 ("S11 NaN reference accepted",            DS, [(" or ref ~= ref or ref == math.huge", " or ref == math.huge", 1)]),
 ("S12 infinite reference accepted",       DS, [(" or ref ~= ref or ref == math.huge", " or ref ~= ref", 1)]),
 ("S13 non-number reference accepted",     DS, [('or type(ref) ~= "number"', "", 1)]),
 ("S15 no round (floor)",                  DS, [("baseDays * daysPerPeriod / ref + 0.5", "baseDays * daysPerPeriod / ref", 1)]),
 ("S16 no floor of one day",               DS, [("    if scaled < 1 then scaled = 1 end      -- floor", "    if false then scaled = 1 end      -- floor", 1)]),
 ("S17 divide by days-per-period",         DS, [("baseDays * daysPerPeriod / ref", "baseDays / daysPerPeriod / ref", 1)]),
 ("S18 g_timeGuard global not read",       DS, [("    local tg = (g_currentMission ~= nil and g_currentMission.timeGuard) or g_timeGuard\n    if tg == nil then\n        return fallback", "    local tg = (g_currentMission ~= nil and g_currentMission.timeGuard)\n    if tg == nil then\n        return fallback", 1)]),
 ("S19 Time Guard absent returns the unscaled count", DS, [("daysPerPeriod = (D and D.ABSENT_DPP) or 3   -- Time Guard absent: as before the move\n", "return baseDays\n", 1)]),
]

def sha(p): return hashlib.sha256(open(p, "rb").read()).hexdigest()

def main():
    if "--list" in sys.argv:
        for m in MUTANTS: print(m[0])
        return 0
    paths = {f: os.path.join(ROOT, f) for f in (DS, CO)}
    orig = {f: open(p, "rb").read().decode("utf-8") for f, p in paths.items()}
    hashes = {f: sha(p) for f, p in paths.items()}
    killed = 0
    try:
        for name, f, edits in MUTANTS:
            s = orig[f]
            for needle, rep, n in edits:
                if s.count(needle) != n:
                    print("ANCHOR FAIL", name, repr(needle), s.count(needle)); return 2
                s = s.replace(needle, rep)
            open(paths[f], "wb").write(s.encode("utf-8"))
            r = subprocess.run(RUN, cwd=ROOT, capture_output=True, text=True)
            red = r.returncode != 0
            print(("KILLED   " if red else "SURVIVED ") + name, flush=True)
            killed += red
            open(paths[f], "wb").write(orig[f].encode("utf-8"))
    finally:
        for f, p in paths.items():
            open(p, "wb").write(orig[f].encode("utf-8"))
    for f, p in paths.items():
        assert sha(p) == hashes[f], "restore failed " + f
    print("%d/%d killed, sources restored (sha256 ok)" % (killed, len(MUTANTS)))
    return 0 if killed == len(MUTANTS) else 1

sys.exit(main())
