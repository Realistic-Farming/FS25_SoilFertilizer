#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""OM map precision: does SF-OM-map_sub_step_pass_test.lua catch the wrong fixes?

Fourteen mutants of the organic matter pass write in _nutrientPassStrip and of
_addOMStripBanked. Each must send the bar RED. Every edit asserts it landed by exact
occurrence count; the source is restored and proved by sha256 after each run.

Run from the repo root:  python3 tools/test/mutate_sf_om_map_precision.py
"""
import hashlib, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
SFS = os.path.join(ROOT, "src", "SoilFertilitySystem.lua")
BAR = "SF-OM-map_sub_step_pass_test.lua"
BAR_RE = re.compile(re.escape(BAR) + r"[^\n(]*\((\d+) passed, (\d+) failed")

ACC   = "                    acc = acc + perCell\n"
NDEF  = "                    local n = acc >= 0 and math.floor(acc) or -math.floor(-acc)\n"
SUB   = "                    acc = acc - n\n"
D     = "                        local d = (n > 0 and (n + 0.5) or (n - 0.5)) * upr\n"
SAVE  = "                pass.omRemainder = acc\n"
LOAD  = "                local acc = pass.omRemainder or 0\n"
KEYIF = '            if key == "organicMatter" and hasDef then\n'
BTOT  = "    local total = (field._omMapBank or 0) + delta\n"
BSET  = "    field._omMapBank = total - n * upr\n"
BN    = "    local n = total >= 0 and math.floor(total / upr) or -math.floor(-total / upr)\n"
BCALL = "if sd.dOM ~= 0 then self:_addOMStripBanked(field, sx, sz, wx, wz, hx, hz, sd.dOM * scale) end"
DCALL = "if dotOM ~= 0 then self:_addOMStripBanked(field, sx, sz, wx, wz, hx, hz, dotOM) end"

M = [
 ("M1 back to nearest-step rounding for OM (the bug)", [(KEYIF, '            if false then\n', 1)]),
 ("M2 floor instead of diffusion (n = floor(perCell))", [(NDEF, "                    local n = math.floor(perCell)\n", 1)]),
 ("M3 the remainder is not subtracted", [(SUB, "", 1)]),
 ("M4 the remainder is not carried to the next tick", [(SAVE, "", 1)]),
 ("M5 the carried remainder is not read", [(LOAD, "                local acc = 0\n", 1)]),
 ("M6 diffusion adds one step too many (ceil)", [(NDEF, "                    local n = acc >= 0 and math.ceil(acc) or -math.ceil(-acc)\n", 1)]),
 ("M7 d lands n-1 steps (no half step guard)", [(D, "                        local d = n * upr\n", 1)]),
 ("M8 negative n written as positive", [(D, "                        local d = (math.abs(n) + 0.5) * upr\n", 1)]),
 ("M9 dose per cell halved", [(ACC, "                    acc = acc + perCell * 0.5\n", 1)]),
 ("M10 dose per cell doubled", [(ACC, "                    acc = acc + perCell * 2\n", 1)]),
 ("M11 diffusion applied to N, P and K too", [(KEYIF, '            if hasDef then\n', 1)]),
 ("M12 bank not kept (remainder dropped)", [(BSET, "    field._omMapBank = 0\n", 1)]),
 ("M13 bank not read", [(BTOT, "    local total = delta\n", 1)]),
 ("M14 bank hands over one step too many", [(BN, "    local n = total >= 0 and math.ceil(total / upr) or -math.ceil(-total / upr)\n", 1)]),
 ("M15 the dot keeps the unbanked write", [(DCALL, 'if dotOM ~= 0 then vm:addPaintStrip("organicMatter", sx, sz, wx, wz, hx, hz, dotOM) end', 1)]),
]

def sha(p):
    return hashlib.sha256(open(p, "rb").read()).hexdigest()

def run_bar():
    r = subprocess.run(["node", "tools/test/run-tests.mjs", "--loads", "src/SoilFertilitySystem.lua"],
                       cwd=ROOT, capture_output=True, text=True)
    m = BAR_RE.search(r.stdout)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 999)

def main():
    if os.path.exists(SFS + ".bak"):
        sys.exit("stale .bak: restore by hand")
    orig = open(SFS, encoding="utf-8").read()
    h0 = sha(SFS)
    p, f = run_bar()
    print("baseline: %d passed, %d failed" % (p, f))
    if f != 0:
        sys.exit("baseline is red")
    survived = 0
    for name, edits in M:
        src = orig
        for old, new, cnt in edits:
            if src.count(old) != cnt:
                sys.exit("anchor for %s found %d times, want %d" % (name, src.count(old), cnt))
            src = src.replace(old, new)
        open(SFS, "w", encoding="utf-8", newline="").write(src)
        try:
            p, f = run_bar()
        finally:
            open(SFS, "w", encoding="utf-8", newline="").write(orig)
        assert sha(SFS) == h0, "restore failed"
        print("%-60s %s (%d failed)" % (name, "KILLED" if f > 0 else "SURVIVED", f))
        if f == 0:
            survived += 1
    print("%d of %d killed" % (len(M) - survived, len(M)))
    sys.exit(1 if survived else 0)

main()
