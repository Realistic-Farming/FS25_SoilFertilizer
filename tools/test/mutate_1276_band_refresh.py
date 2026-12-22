# #1276 battery: the moisture band refresh runs per field inside the daily batch, for the active
# set only, once per field per batch, with a cap on the samples one field takes; a bought field is
# refreshed at once and a sold field's bands are dropped (server only).
# The bar is SF-1276-band_refresh_batch_test.lua. For each mutation: assert the edit LANDED (exact
# occurrence count), run ONLY that bar through a filtered copy of run-tests.mjs (written beside it,
# deleted in finally), record KILLED or SURVIVED, restore the file byte for byte and prove the
# restore with a hash.
# RUN IT ALONE: a battery edits production files in place.
# Usage: py tools/test/mutate_1276_band_refresh.py [id-prefix ...]
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SYS, SN = "src/SoilFertilitySystem.lua", "src/SpatialNutrients.lua"
BARS = ["SF-1276-band_refresh_batch_test.lua"]
HELPER_GUARD = "    if g_server ~= nil and SpatialNutrients and SpatialNutrients.ENABLED\n       and self.activeFieldIds"
BATCH_LINE = "                    self:_refreshFieldBandsForBatch(fid, fd)   -- #1276: once, outside the repeat loop\n"
DRAIN_LINE = "\n            self:_refreshFieldBandsForBatch(fid, fd)   -- #1276: once, outside the repeat loop\n"

MUTATIONS = [
 ("R1-rollover-refreshes-all", SYS, [("not here in the day-rollover frame (#1276).\n", "not here in the day-rollover frame (#1276).\n    for fid, f in pairs(self.fieldData) do SpatialNutrients:refreshFieldBands(self, fid, f) end\n", 1)], "the day-rollover frame refreshes every field again"),
 ("R2-batch-refresh-dropped", SYS, [(BATCH_LINE, "", 1)], "the batch never refreshes a field"),
 ("R3-batch-refresh-in-repeat", SYS, [(BATCH_LINE + "                    for _ = 1, (self._dailyBatchRepeat or 1) do\n", "                    for _ = 1, (self._dailyBatchRepeat or 1) do\n                        self:_refreshFieldBandsForBatch(fid, fd)\n", 1)], "a skipped-days batch refreshes once per repeat"),
 ("D1-drain-refresh-dropped", SYS, [(DRAIN_LINE, "\n", 1)], "the synchronous drain never refreshes"),
 ("D2-drain-refresh-in-repeat", SYS, [(DRAIN_LINE + "            for _ = 1, repeatDays do\n", "\n            for _ = 1, repeatDays do\n                self:_refreshFieldBandsForBatch(fid, fd)\n", 1)], "the drain refreshes once per repeat"),
 ("S1-helper-server-guard-dropped", SYS, [(HELPER_GUARD, "    if SpatialNutrients and SpatialNutrients.ENABLED\n       and self.activeFieldIds", 1)], "a client refreshes bands"),
 ("S2-active-check-dropped", SYS, [("\n       and self.activeFieldIds and self.activeFieldIds[fieldId] then", " then", 1)], "a field sold mid-batch is refreshed again from the stale list"),
 ("B1-buy-refresh-dropped", SYS, [("        self:_refreshFieldBandsForBatch(fieldId, field)\n        SoilLogger.debug(\"[PERF-P1] Field %d acquired", "        SoilLogger.debug(\"[PERF-P1] Field %d acquired", 1)], "a bought field waits for the next batch"),
 ("B2-sale-clear-dropped", SYS, [("            SpatialNutrients:clearFieldBands(self.fieldData[fieldId])\n", "", 1)], "a sold field keeps its old bands"),
 ("B3-sale-clear-no-server-guard", SYS, [("        if g_server ~= nil and SpatialNutrients and SpatialNutrients.ENABLED then\n            SpatialNutrients:clearFieldBands", "        if SpatialNutrients and SpatialNutrients.ENABLED then\n            SpatialNutrients:clearFieldBands", 1)], "a client clears bands on a sale"),
 ("B4-npc-field-cleared", SYS, [("        if NpcSoilBridge and NpcSoilBridge:isNPCManaged(fieldId) == true then\n            SoilLogger.debug(\"[PERF-P1] Field %d released by farm but NPC-managed", "        if g_server ~= nil then SpatialNutrients:clearFieldBands(self.fieldData[fieldId]) end\n        if NpcSoilBridge and NpcSoilBridge:isNPCManaged(fieldId) == true then\n            SoilLogger.debug(\"[PERF-P1] Field %d released by farm but NPC-managed", 1)], "an NPC-managed field released by its farm loses its bands while still active"),
 ("C1-cap-off", SN, [("        if cap and cap >= 1 then\n", "        if false then\n", 1)], "no cap: a large field takes the whole 10 m grid"),
 ("C2-cap-doubled", SN, [("* (math.floor(h / step) + 1) > cap and guard < 400 do", "* (math.floor(h / step) + 1) > cap * 2 and guard < 400 do", 1)], "the grid holds twice the stated cap"),
 ("C3-height-ignored", SN, [("(math.floor(h / step) + 1) > cap and guard < 400 do", "1 > cap and guard < 400 do", 1)], "only the width is capped, so a square field takes the full grid in the other axis"),
 ("C5-cap-under-one-accepted", SN, [("        if cap and cap >= 1 then\n", "        if cap and cap > 0 then\n", 1)], "a cap under 1 widens the step to nothing instead of being ignored"),
 ("C4-step-floor-changed", SN, [("SpatialNutrients.SAMPLE_STEP_M   = 10 ", "SpatialNutrients.SAMPLE_STEP_M   = 20 ", 1)], "a small field is sampled coarser than today"),
 ("F1-bands-not-stored", SN, [("    field._snBands = self:refreshBands(fieldId, field, poly)\n", "    self:refreshBands(fieldId, field, poly)\n", 1)], "the refresh computes bands and throws them away"),
 ("F2-clear-keeps-bands", SN, [("    if field then field._snBands = nil end\n", "    if field then field._snBands = field._snBands end\n", 1)], "clearFieldBands does nothing"),
]

def sha(b): return hashlib.sha256(b).hexdigest()

def make_runner():
    src = open(os.path.join(ROOT, "tools/test/run-tests.mjs"), "r", encoding="utf-8").read()
    anchor = "let testFiles = allTestFiles;"
    assert src.count(anchor) == 1, "runner anchor"
    dst = src.replace(anchor, 'let testFiles = allTestFiles.filter((f) => %s.includes(f));' % repr(BARS).replace("'", '"'))
    path = os.path.join(ROOT, "tools/test/_run-1276-selected.mjs")
    open(path, "w", encoding="utf-8").write(dst)
    return path

def run(runner):
    r = subprocess.run(["node", runner], cwd=os.path.join(ROOT, "tools/test"), capture_output=True, text=True)
    out = r.stdout + r.stderr
    fails = [l.strip() for l in out.splitlines() if l.strip().startswith("FAIL") and ":: " in l]
    return r.returncode, fails, out

prefixes = sys.argv[1:]
bad = 0
runner = make_runner()
try:
    code, fails, out = run(runner)
    if code != 0:
        print("CONTROL: the bar does not pass on the unmutated tree"); print(out[-1500:]); sys.exit(2)
    print("CONTROL: the bar passes unmutated")
    for mid, rel, edits, what in MUTATIONS:
        if prefixes and not any(mid.startswith(x) for x in prefixes): continue
        path = os.path.join(ROOT, rel)
        orig = open(path, "rb").read(); h = sha(orig)
        crlf = b"\r\n" in orig
        text = orig.decode("utf-8")
        ok = True
        for a, b, n in edits:
            if crlf:
                a = a.replace("\n", "\r\n"); b = b.replace("\n", "\r\n")
            if text.count(a) != n:
                print(f"{mid}: ANCHOR count {text.count(a)} != {n}"); ok = False; break
            text = text.replace(a, b)
        if not ok: bad += 1; continue
        try:
            open(path, "wb").write(text.encode("utf-8"))
            assert sha(open(path, "rb").read()) != h, "the mutation did not change the file"
            code, fails, out = run(runner)
        finally:
            open(path, "wb").write(orig)
        assert sha(open(path, "rb").read()) == h, "restore failed"
        killed = code != 0
        if not killed: bad += 1
        print(f"{mid}: {'KILLED' if killed else 'SURVIVED'} ({len(fails)} failing rows, exit {code}) - {what}")
finally:
    try: os.remove(runner)
    except OSError: pass
print("ALL KILLED" if bad == 0 else f"{bad} PROBLEM(S)")
sys.exit(1 if bad else 0)
