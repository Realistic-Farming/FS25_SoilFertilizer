# Mutation battery for the ZoneYield capture read stage (growth step read sliced by the engine clock).
# Rows live in tools/test/lua/SF-perf-zy_capture_slices_test.lua (plus the SF-1206, SF-1128 and sf14 ZoneYield bars).
# Each mutant runs the tests that can reach src/ZoneYield.lua (run-tests.mjs --loads). The edit is proved to
# land (exact occurrence count) and the restore is proved by a hash. KILLED* = killed only by a Lua error.
#
# NOT COVERED OFFLINE: the frame time in game (the in-game A/B covers it).
#
# Usage (repo root):  python3 tools/test/mutate_zy_capture_slices.py <id> | --check | --baseline | --list
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
VM = os.path.join(ROOT, "src/ZoneYield.lua")

MUTATIONS = [
 ("M01-no-cap", [("while i < count and n < maxRegions do", "while i < count do", 1)], "a slice ignores the per-call cap (B2)"),
 ("M02-no-clock-check", [("if t0 ~= nil and n % every == 0 and (ZoneYield._now() - t0) * 1000 >= budgetMs then break end", "", 1)], "a slice never looks at the clock (B4)"),
 ("M03-clock-inverted", [("(ZoneYield._now() - t0) * 1000 >= budgetMs then break end\n    end\n    ctx.i = i", "(ZoneYield._now() - t0) * 1000 <= budgetMs then break end\n    end\n    ctx.i = i", 1)], "a slice stops while the budget is still free (B4, B5)"),
 ("M04-step-reads-all", [("self:_enqueueRead(farmlandId, generation, variationScale, keysByFarmland[farmlandId] or {})\n        elseif", "local c = self:_beginRead(farmlandId, variationScale, generation); if c then self:_readSlice(c, c.count, nil); self:_finishRead(c) end\n        elseif", 1)], "the growth step reads every region again (A2, A3)"),
 ("M05-generation-at-read", [("        generation = generation,\n        growthStep = self._growthStep,", "        generation = self._captureGeneration,\n        growthStep = self._growthStep,", 1)], "a job takes the generation at read time, not the step's (C2)"),
 ("M06-no-drift-check", [("if ctx ~= nil and self:_jobDrifted(ctx) then", "if false then", 1)], "a read keeps running on a plan a new pass replaced (D4)"),
 ("M07-no-wait-on-stale-begin", [("if self._wanted[entry.farmlandId] == nil then self._wanted[entry.farmlandId] = { starts = 0 } end", "", 1)], "a farmland whose plan went stale before its read is dropped (D11, D13)"),
 ("M08-observed-not-kept", [("o[fruitIndex] = true", "o[fruitIndex] = nil", 1)], "no observed fruit: no receipt is minted (C1, C2)"),
 ("M10-read-list-dedupe-off", [("    if self._readSet[farmlandId] then return end\n", "", 1)], "a farmland is listed twice in the read stage (F11)"),
 ("M11-step-keeps-read", [("    self._readSet = {}\n    self._readCtx = nil\n    local generation = self._captureGeneration", "    self._readSet = {}\n    local generation = self._captureGeneration", 1)], "a new step does not drop the read in progress (E2)"),
 ("M12-step-keeps-list", [("    self._readList = {}\n    self._readSet = {}\n    self._readCtx = nil\n    local generation = self._captureGeneration", "    self._readSet = {}\n    self._readCtx = nil\n    local generation = self._captureGeneration", 1)], "a new step keeps the old step's list (E3)"),
 ("M13-cap-huge", [("ZoneYield.READ_MAX_PER_UPDATE = 512", "ZoneYield.READ_MAX_PER_UPDATE = 100000", 1)], "the shipped cap is no cap (E6)"),
 ("M14-pump-skips-reads", [("local okReads, errReads = pcall(self._advanceReads, self)", "local okReads, errReads = true, nil", 1)], "advanceJobs never runs the read stage (B1, C1)"),
 ("M15-serve-wanted-no-enqueue", [("            self:_enqueueRead(farmlandId, self._captureGeneration, variationScale)\n            self._wanted[farmlandId] = nil", "            self._wanted[farmlandId] = nil", 1)], "a farmland whose plan became current is never read (C1 stale, D12)"),
 ("M16-drift-unbounded", [("        and n <= ZoneYield.PLAN_WAIT_MAX_STARTS then\n        self._wanted[farmlandId] = { starts = 0 }", "        then\n        self._wanted[farmlandId] = { starts = 0 }", 1)], "a cancelled read is wanted again without bound (D9)"),
 ("M17-empty-read-queues-job", [("    if #regions == 0 then return false, ZoneYield.WHY_NO_CROP end\n\n    -- Regrowth thaw", "    -- Regrowth thaw", 1)], "a farmland with no standing crop queues an empty job (C2 harvested)"),
 ("M18-no-clock-check-after-farmland", [("            self:_finishRead(ctx)\n            ctx = nil\n            if (ZoneYield._now() - t0) * 1000 >= budgetMs then break end", "            self:_finishRead(ctx)\n            ctx = nil", 1)], "the next farmland starts after the budget is spent (B4)"),
 ("M19-job-step-unstamped", [("        growthStep = ctx.growthStep,\n        variationScale = ctx.variationScale,", "        growthStep = nil,\n        variationScale = ctx.variationScale,", 1)], "a job carries no growth step: a cancelled job is never wanted again (G8.7 of SF-1206)"),
 ("M20-token-not-checked-at-begin", [("    if plan.farmlandInputRevision ~= token.farmlandRevision\n        or plan.unscopedInputRevision ~= token.unscopedRevision then return nil, nil, ZoneYield.WHY_STALE end", "", 1)], "a stale plan is read as if current (G1 of SF-1206, D11)"),
 ("M21-pump-no-pcall", [("local okReads, errReads = pcall(self._advanceReads, self)", "local okReads, errReads = true, self:_advanceReads()", 1)], "a throw in a read escapes the manager update (F12)"),
 ("M22-begin-fail-uses-drift-bound", [("if self._wanted[entry.farmlandId] == nil then self._wanted[entry.farmlandId] = { starts = 0 } end", "self:_wantAgain(entry.farmlandId, self._growthStep, false)", 1)], "a plan that went stale before its read uses up the cancel bound (D15)"),
 ("M23-step-no-pending", [("            if pre[key] == nil then pre[key] = r.status end\n            r.status = ZoneYield.STATUS_PENDING", "            if pre[key] == nil then pre[key] = r.status end", 1)], "the step no longer marks the receipts PENDING: a harvest before the read applies last step's capture (H1, H2)"),
 ("M24-no-restore", [("    self:_restoreUnobserved(ctx)\n    if #regions == 0", "    if #regions == 0", 1)], "a receipt the read did not observe stays PENDING (H4, H5, C2 cutthenstep)"),
 ("M25-pre-overwritten", [("if pre[key] == nil then pre[key] = r.status end", "pre[key] = r.status", 1)], "a second step records PENDING as the old status (H5)"),
 ("M26-step-keeps-old-job", [("    for i = #self._queue, 1, -1 do\n        if self._queue[i].farmlandId == farmlandId then table.remove(self._queue, i) end\n    end\n", "", 1)], "the step leaves an older job of the farmland queued (H6)"),
 ("M27-no-restore-at-begin-fail", [("                else\n                    self:_restoreAll(entry.farmlandId)\n                end", "                end", 1)], "a farmland with no crop at its read keeps PENDING receipts (H8)"),
 ("M28-no-restore-at-step", [("if not self._readSet[farmlandId] and self._wanted[farmlandId] == nil then self:_restoreAll(farmlandId) end", "", 1)], "a farmland a new step does not list keeps PENDING receipts (H10)"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def run():
    r = subprocess.run(["node", "tools/test/run-tests.mjs", "--loads", "src/ViabilityMask.lua"], cwd=ROOT, capture_output=True, text=True, timeout=300)
    out = r.stdout + r.stderr
    return r.returncode, out

def apply(src, edits):
    for old, new, n in edits:
        if src.count(old) != n: return None, old
        src = src.replace(old, new)
    return src, None

def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else "--list"
    orig = open(VM, "rb").read(); text = orig.decode()
    if arg == "--list":
        for m in MUTATIONS: print(m[0], "-", m[2]); return 0
    if arg == "--check":
        bad = 0
        for m in MUTATIONS:
            _, miss = apply(text, m[1])
            if miss is not None: print("ANCHOR MISS", m[0], repr(miss[:50])); bad += 1
        print("anchors ok" if not bad else "anchors BAD"); return 1 if bad else 0
    if arg == "--baseline":
        rc, out = run(); print(out[-400:]); return rc
    ms = [m for m in MUTATIONS if m[0].startswith(arg)]
    if len(ms) != 1: print("need exactly one match"); return 2
    m = ms[0]
    mutated, miss = apply(text, m[1])
    if mutated is None: print("ANCHOR MISS", repr(miss)); return 2
    try:
        open(VM, "w").write(mutated)
        try: rc, out = run()
        except subprocess.TimeoutExpired: rc, out = 1, "TIMEOUT (hang)"
    finally:
        open(VM, "wb").write(orig)
    assert sha(open(VM, "rb").read()) == sha(orig), "restore failed"
    fails = [l.strip() for l in out.splitlines() if "FAIL" in l or "TIMEOUT" in l]
    errs = [l for l in out.splitlines() if "Lua error" in l]
    status = "SURVIVED" if rc == 0 else ("KILLED*" if errs and not any(l.startswith("FAIL") for l in fails) else "KILLED")
    print(m[0], status, "-", m[2]); [print("   ", f[:150]) for f in fails[:3]]
    return 0
sys.exit(main())
