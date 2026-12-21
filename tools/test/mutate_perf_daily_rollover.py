# Mutation battery for the day-rollover change (a late day's batch drains by a clock budget; the new day
# waits behind it). Rows live in tools/test/lua/SF-perf-daily_rollover_test.lua; the host-grid and the
# stranded-tail rows are in SF-A3-host_step_spec_test.lua and daily_catchup_test.lua. A mutant is run
# against the new bar only (default) or against every test that reaches src/SoilFertilitySystem.lua (--full).
# The edit is proved to land (exact occurrence count) and the restore is proved by a hash.
# KILLED* = killed only by a Lua error or a hang.
#
# Usage (repo root):  python3 tools/test/mutate_perf_daily_rollover.py <id-prefix> [--full] | --check | --baseline | --list
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, "src/SoilFertilitySystem.lua")
BAR = "tools/test/lua/SF-perf-daily_rollover_test.lua"

MUTATIONS = [
 ("M01-drain-cursor-behind", [("        self._dailyBatchCursor = cursor   -- kept before the pass: a pass that raises is not run again next frame\n    ", "        self._dailyBatchCursor = cursor - 1\n    ", 1), ("    self._hostNoGrid = nil\n    self._dailyBatchCursor = cursor\n    if cursor >= n then", "    self._hostNoGrid = nil\n    self._dailyBatchCursor = cursor - 1\n    if cursor >= n then", 1)],
  "the drain keeps its cursor one field behind: the last field of a frame is passed again next frame"),
 ("M02-drain-no-clock", [("            if deadline ~= nil and clock() >= deadline then break end\n        end\n    end\n    self._hostNoGrid = nil", "        end\n    end\n    self._hostNoGrid = nil", 1)],
  "the drain ignores the clock budget (only the pass cap bounds a frame)"),
 ("M03-drain-no-cap", [("            if passes >= maxUnits then break end", "            if false then break end", 1)],
  "the drain ignores the pass cap (a stopped clock drains the whole backlog in one frame)"),
 ("M04-loop-no-clock", [("                    if deadline ~= nil and clock() >= deadline then break end\n                end\n            end\n\n            self._dailyBatchCursor = cursor", "                end\n            end\n\n            self._dailyBatchCursor = cursor", 1)],
  "the normal batch frame ignores the clock budget"),
 ("M05-loop-no-cap", [("                    if processed * repeats >= maxUnits then break end", "                    if false then break end", 1)],
  "the normal batch frame ignores the pass cap"),
 ("M06-season-from-now", [("self._dailyBatchSeason = seasonOverride or (g_currentMission", "self._dailyBatchSeason = (g_currentMission", 1)],
  "the waiting day starts with the season of the frame it starts in, not the season it arrived with"),
 ("M07-day-from-now", [("local currentDay = dayOverride or (g_currentMission and g_currentMission.environment and\n                        g_currentMission.environment.currentDay) or 0",
   "local currentDay = (g_currentMission and g_currentMission.environment and\n                        g_currentMission.environment.currentDay) or 0", 1)],
  "the waiting day starts with the day of the frame it starts in"),
 ("M08-lifo", [("local nxt = table.remove(q, 1)", "local nxt = table.remove(q)", 1)],
  "waiting days start newest first"),
 ("M09-duplicate-waits-twice", [("if #q > 0 and q[#q].day == currentDay then", "if false then", 1)],
  "the same new day triggered twice while it waits is applied twice"),
 ("M10-drain-no-season", [("        self._pendingDailyUpdate = false\n        self.lastSeason          = self._dailyBatchSeason\n    end\nend", "        self._pendingDailyUpdate = false\n    end\nend", 1)],
  "the late batch does not commit its season (the next day's spring check reads a stale one)"),
 ("M11-drain-grid-on", [("    -- #1210: no point-grid host reads in a late day's drain (see _livingHostAt).\n    self._hostNoGrid = true", "    self._hostNoGrid = nil", 1)],
  "the late batch reads a point grid for every field it drains"),
 ("M12-repeat-at-start", [("q[#q + 1] = { elapsed = repeatDays, day = currentDay,", "q[#q + 1] = { elapsed = 1, day = currentDay,", 1)],
  "a waiting day forgets how many days it stands for"),
 ("M13-never-drain", [("            if self._pendingDailyUpdate then\n                self:_drainDailyBatchSync()\n            else", "            if self._pendingDailyUpdate then\n            else", 1)],
  "the old batch is never finished while a day waits (the stranded tail returns)"),
 ("M14-trigger-while-waiting-runs", [("if dayOverride == nil and (self._pendingDailyUpdate or self._dailyDeferred ~= nil) then", "if dayOverride == nil and self._pendingDailyUpdate then", 1)],
  "a day arriving while another waits (the old batch just finished) starts at once, ahead of the one waiting"),
 ("M15-client-keeps-queue", [("            self._pendingDailyUpdate = false\n            self._dailyDeferred = nil\n            return", "            self._pendingDailyUpdate = false\n            return", 1)],
  "a client keeps a waiting day for ever"),
 ("M16-drain-skips-first", [("    while cursor < n do\n        cursor = cursor + 1\n        self._dailyBatchCursor = cursor   -- kept before the pass: a pass that raises is not run again next frame\n        local fid = list[cursor]\n        local fd  = self.fieldData[fid]\n        if fd then\n            local vmSnap = self:_vmSnapshotField(fd)\n            for _ = 1, repeatDays do",
   "    while cursor < n do\n        cursor = cursor + 1\n        self._dailyBatchCursor = cursor   -- kept before the pass: a pass that raises is not run again next frame\n        local fid = list[cursor]\n        local fd  = self.fieldData[fid]\n        if fd and cursor > 1 then\n            local vmSnap = self:_vmSnapshotField(fd)\n            for _ = 1, repeatDays do", 1)],
  "the drain skips the first field"),
 ("M17-drain-pass-count", [("            passes = passes + repeatDays", "            passes = passes + 1", 1)],
  "the drain counts a field with 10 repeats as one pass (a frame can run 25 fields of 10 days)"),
 ("M18-start-before-done", [("            if self._pendingDailyUpdate then\n                self:_drainDailyBatchSync()\n            else\n                self:_startDeferredDay()\n            end",
   "            self:_drainDailyBatchSync()\n            if not self._pendingDailyUpdate then self:_startDeferredDay() end", 1)],
  "the waiting day starts in the frame the old batch ends (the frame pays both)"),
 ("M19-cursor-after-pass", [("        self._dailyBatchCursor = cursor   -- kept before the pass: a pass that raises is not run again next frame\n", "", 1)],
  "the drain keeps its cursor only after the loop: a pass that raises is re-run (and the fields before it re-applied) every frame"),
 ("M20-flush-noop", [("    while self._dailyDeferred ~= nil and guard < 1000000 do", "    while false and self._dailyDeferred ~= nil and guard < 1000000 do", 1)],
  "a save does not finish the waiting days (they are lost)"),
 ("M21-flush-no-start", [("        if self._pendingDailyUpdate then\n            self:_drainDailyBatchSync()\n        else\n            self:_startDeferredDay()\n        end\n    end\nend", "        if self._pendingDailyUpdate then\n            self:_drainDailyBatchSync()\n        else\n            self._dailyDeferred = nil\n        end\n    end\nend", 1)],
  "the flush drops the waiting days instead of starting them"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def run(full):
    args = ["--loads", "src/SoilFertilitySystem.lua"] if full else ["--loads", BAR]
    r = subprocess.run(["node", "tools/test/run-tests.mjs"] + args, cwd=ROOT, capture_output=True, text=True, timeout=900)
    return r.returncode, r.stdout + r.stderr

def apply(src, edits):
    for old, new, n in edits:
        if src.count(old) != n: return None, old
        src = src.replace(old, new)
    return src, None

def main():
    argv = [a for a in sys.argv[1:] if a != "--full"]; full = "--full" in sys.argv
    arg = argv[0] if argv else "--list"
    orig = open(SRC, "rb").read(); text = orig.decode()
    if arg == "--list":
        for m in MUTATIONS: print(m[0], "-", m[2]); return 0
    if arg == "--check":
        bad = 0
        for m in MUTATIONS:
            _, miss = apply(text, m[1])
            if miss is not None: print("ANCHOR MISS", m[0], repr(miss[:50])); bad += 1
        print("anchors ok" if not bad else "anchors BAD"); return 1 if bad else 0
    if arg == "--baseline":
        rc, out = run(full); print(out[-400:]); return rc
    ms = [m for m in MUTATIONS if m[0].startswith(arg)]
    if len(ms) != 1: print("need exactly one match"); return 2
    m = ms[0]
    mutated, miss = apply(text, m[1])
    if mutated is None: print("ANCHOR MISS", repr(miss)); return 2
    try:
        open(SRC, "w").write(mutated)
        try: rc, out = run(full)
        except subprocess.TimeoutExpired: rc, out = 1, "TIMEOUT (hang)"
    finally:
        open(SRC, "wb").write(orig)
    assert sha(open(SRC, "rb").read()) == sha(orig), "restore failed"
    fails = [l.strip() for l in out.splitlines() if "FAIL" in l or "TIMEOUT" in l]
    errs = [l for l in out.splitlines() if "Lua error" in l]
    if full: fails = [f for f in fails if "too many local" not in f]
    status = "SURVIVED" if rc == 0 else ("KILLED*" if errs and not any(l.startswith("FAIL") for l in fails) else "KILLED")
    print(m[0], status, "-", m[2]); [print("   ", f[:150]) for f in fails[:3]]
    return 0
sys.exit(main())
