# #1198 battery: the growth hold and the growth credit ship OFF (decision R-153). The bar is
# SF-1198-growth_writes_off_test.lua. For each mutation: assert the edit LANDED (exact occurrence
# count), run the tests that can reach the file (run-tests.mjs --loads), record KILLED or SURVIVED
# by the new bar's rows, restore the file byte for byte and prove the restore with a hash.
# RUN IT ALONE: a battery edits production files in place.
# Usage: python3 tools/test/mutate_1198_writes_off.py [id-prefix ...]
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
GB, GC = "src/GrowthBlock.lua", "src/GrowthCredit.lua"
GB_GUARD = "    if GrowthBlock.WRITES_ENABLED ~= true then return false end\n"
GC_GUARD = "    if GrowthCredit.WRITES_ENABLED ~= true then return false end\n"

MUTATIONS = [
 ("B1-hold-default-on", GB, [("GrowthBlock.WRITES_ENABLED = false", "GrowthBlock.WRITES_ENABLED = true", 1)], "the hold ships on"),
 ("B2-hold-guard-removed", GB, [(GB_GUARD, "", 1)], "isLive ignores the value"),
 ("B3-hold-guard-wrong-module", GB, [(GB_GUARD, "    if GrowthCredit.WRITES_ENABLED ~= true then return false end\n", 1)], "the hold reads the credit's value"),
 ("B4-hold-guard-inverted", GB, [(GB_GUARD, "    if GrowthBlock.WRITES_ENABLED == true then return false end\n", 1)], "the guard is inverted"),
 ("B5-hold-default-nil", GB, [("GrowthBlock.WRITES_ENABLED = false", "GrowthBlock.WRITES_ENABLED = nil", 1)], "the shipped value is unset"),
 ("B7-hold-guard-only-at-start", GB, [(GB_GUARD, "", 1),
    ("    if not self:isLive() then return end\n\n    if self._envelope ~= nil then",
     "    if not self:isLive() or GrowthBlock.WRITES_ENABLED ~= true then return end\n\n    if self._envelope ~= nil then", 1)],
  "only START is gated: FINISHED still restores"),
 ("C1-credit-default-on", GC, [("GrowthCredit.WRITES_ENABLED = false", "GrowthCredit.WRITES_ENABLED = true", 1)], "the credit ships on"),
 ("C2-credit-guard-removed", GC, [(GC_GUARD, "", 1)], "isLive ignores the value"),
 ("C3-credit-guard-wrong-module", GC, [(GC_GUARD, "    if GrowthBlock.WRITES_ENABLED ~= true then return false end\n", 1)], "the credit reads the hold's value"),
 ("C4-credit-guard-inverted", GC, [(GC_GUARD, "    if GrowthCredit.WRITES_ENABLED == true then return false end\n", 1)], "the guard is inverted"),
 ("C5-credit-default-nil", GC, [("GrowthCredit.WRITES_ENABLED = false", "GrowthCredit.WRITES_ENABLED = nil", 1)], "the shipped value is unset"),
 ("C7-credit-daily-pass-ungated", GC, [(GC_GUARD, "", 1),
    ("    if not self.isInitialized then return 0 end\n    if not self:isLive() then return 0 end\n    local daysPerPeriod",
     "    if not self.isInitialized then return 0 end\n    local daysPerPeriod", 1)],
  "isLive guard and the daily pass gate both gone: accrual runs"),
 ("C8-credit-spend-ungated", GC, [("    if not self:isLive() then return end\n    local pending = (hasPendingGrowth == true)\n",
    "    local pending = (hasPendingGrowth == true)\n", 1), (GC_GUARD, "", 1)],
  "FINISHED spends with the credit off"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def run():
    r = subprocess.run(["node", "tools/test/run-tests.mjs", "--loads", GB, "--loads", GC], cwd=ROOT, capture_output=True, text=True)
    out = r.stdout + r.stderr
    new = [l for l in out.splitlines() if "SF-1198-growth_writes_off_test.lua" in l]
    rows = [l.strip() for l in out.splitlines() if l.strip().startswith("FAIL") and ":: " in l]
    return r.returncode, new, rows

prefixes = sys.argv[1:]
bad = 0
for mid, rel, edits, what in MUTATIONS:
    if prefixes and not any(mid.startswith(x) for x in prefixes): continue
    path = os.path.join(ROOT, rel)
    orig = open(path, "rb").read(); h = sha(orig)
    text = orig.decode("utf-8")
    ok = True
    for a, b, n in edits:
        if text.count(a) != n:
            print(f"{mid}: ANCHOR count {text.count(a)} != {n}"); ok = False; break
        text = text.replace(a, b)
    if not ok: bad += 1; continue
    try:
        open(path, "wb").write(text.encode("utf-8"))
        code, new, rows = run()
    finally:
        open(path, "wb").write(orig)
    assert sha(open(path, "rb").read()) == h, "restore failed"
    newfail = any("✗" in l for l in new)
    status = "KILLED" if newfail else "SURVIVED"
    if not newfail: bad += 1
    print(f"{mid}: {status} (new bar fail rows: {len([r for r in rows])} total fails, exit {code}) - {what}")
print("ALL KILLED" if bad == 0 else f"{bad} PROBLEM(S)")
sys.exit(1 if bad else 0)
