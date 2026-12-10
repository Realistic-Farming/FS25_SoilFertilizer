#!/usr/bin/env python3
"""Reference month 15: Organic Certification's no-Time-Guard fallback. Each mutant is a plausible
wrong version of OrganicCertification:getTransitionDays and must turn the bars red.
Anchors are exact and must apply exactly once. Restore is proved by sha256.
Run from the repo root:  python3 tools/test/mutate_sf_ref15_orgcert.py   (--list prints ids)"""
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, "src", "OrganicCertification.lua")
RUN = ["node", os.path.join(ROOT, "tools", "test", "run-tests.mjs"), "--loads", "src/OrganicCertification.lua"]

D = "    local daysPerMonth = 15\n"
MUTANTS = [
 ("M01 old 30 fallback",            [(D, "    local daysPerMonth = 30\n", 1)]),
 ("M02 fallback 1",                 [(D, "    local daysPerMonth = 1\n", 1)]),
 ("M03 fallback 14",                [(D, "    local daysPerMonth = 14\n", 1)]),
 ("M04 fallback 16",                [(D, "    local daysPerMonth = 16\n", 1)]),
 ("M05 fallback 3 (Soil's old reference)", [(D, "    local daysPerMonth = 3\n", 1)]),
 ("M06 fallback 0 (floors to 1 day)", [(D, "    local daysPerMonth = 0\n", 1)]),
 ("M07 drop the 12 months",         [("years * 12 * daysPerMonth", "years * daysPerMonth", 1)]),
 ("M08 11 months a year",           [("years * 12 * daysPerMonth", "years * 11 * daysPerMonth", 1)]),
 ("M09 zero days-per-period accepted", [("ctx.daysPerPeriod > 0", "ctx.daysPerPeriod >= 0", 1)]),
 ("M10 Time Guard never read",      [("if tg ~= nil and tg.getContext ~= nil then", "if false and tg ~= nil and tg.getContext ~= nil then", 1)]),
 ("M11 small months ignored",       [("ctx.daysPerPeriod > 0", "ctx.daysPerPeriod > 15", 1)]),
 ("M12 Time Guard value capped at the reference", [("daysPerMonth = ctx.daysPerPeriod\n", "daysPerMonth = math.min(15, ctx.daysPerPeriod)\n", 1)]),
 ("M13 floor replaced by ceil of a halved term", [("math.floor(years * 12 * daysPerMonth)", "math.floor(years * 12 * daysPerMonth / 2)", 1)]),
]

def sha(p): return hashlib.sha256(open(p, "rb").read()).hexdigest()

def main():
    if "--list" in sys.argv:
        for m in MUTANTS: print(m[0])
        return 0
    orig = open(SRC, "rb").read().decode("utf-8"); h = sha(SRC)
    killed = 0
    try:
        for name, edits in MUTANTS:
            s = orig
            for needle, rep, n in edits:
                if s.count(needle) != n:
                    print("ANCHOR FAIL", name, repr(needle), s.count(needle)); return 2
                s = s.replace(needle, rep)
            open(SRC, "wb").write(s.encode("utf-8"))
            r = subprocess.run(RUN, cwd=ROOT, capture_output=True, text=True)
            red = r.returncode != 0
            print(("KILLED   " if red else "SURVIVED ") + name)
            killed += red
    finally:
        open(SRC, "wb").write(orig.encode("utf-8"))
    assert sha(SRC) == h, "restore failed"
    print("%d/%d killed, source restored (sha256 ok)" % (killed, len(MUTANTS)))
    return 0 if killed == len(MUTANTS) else 1

sys.exit(main())
