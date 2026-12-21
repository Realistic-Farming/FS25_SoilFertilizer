-- tools/test/lua/SF-perf-daily_rollover_test.lua  (the path is named so the mutation prescreen can select this one file with --loads)
--
-- Day-rollover hitches. A new day that arrives while the day before is still being
-- processed used to finish the old batch in ONE frame (_drainDailyBatchSync, every field
-- left, up to 10 repeats each; 21 ms measured for 91 fields at one repeat, 66 ms worst), and
-- every normal frame ran up to 25 fields whatever they cost. Now the old batch finishes
-- by a wall-clock budget a frame, the new day waits behind it (day, season and repeat taken
-- when it arrived) and starts when the old one is done.
--
-- The rows drive production's own entries: updateDailySoil for each day and update() for each
-- frame. The per-field pass is replaced by a deterministic order-sensitive function that costs
-- a set number of fake milliseconds; a digest of the final state (every field's value and pass
-- count, the running accumulator, lastSeason) is compared with an oracle that applies each
-- day's batch whole, in arrival order, the way development did.
--
-- Rows that must hold on development AND on the fix (digest, passes owed): they prove the fix
-- changes no result. Rows that must FAIL on development (the trigger call and every frame
-- bounded): they prove the hitch.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/FieldSentry.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/DiseaseSystem.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/hooks/HookManager.lua, tools/test/lua/SF-A3-host_world.lua

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

local MOD = 1000003
local savedClock = getTimeSec
local clockNow = 0                       -- fake seconds

-- One system with `n` fields, the per-field pass stubbed. costMs: fake ms one pass costs.
local function build(n, costMs)
  HW.reset()
  local fields = {}
  for id = 1, n do fields[id] = { v = id, n = 0 } end
  local sys = HW.system(fields)
  sys._acc = 7
  sys.lastSeason = 0
  sys.passLog = {}                       -- per pass: the batch day it ran for
  sys._vmSnapshotField = function() return nil end
  sys._vmApplySnapshotDeltas = function() end
  sys._vmMirrorDisplayField = function() end
  sys.vmAvailable = function() return false end
  sys._processOneDailyField = function(self, fid, fd)
    clockNow = clockNow + costMs / 1000
    self._acc = (self._acc * 31 + fid * 13 + (self._dailyBatchDay or 0) * 5
                 + (self._dailyBatchSeason or 0) * 3 + (self._batchLastSeason or 0)) % MOD
    fd.v = (fd.v * 17 + self._acc) % MOD
    fd.n = fd.n + 1
    self.passLog[#self.passLog + 1] = self._dailyBatchDay
  end
  return sys, fields
end

local function digest(sys, fields, n)
  local parts = { tostring(sys._acc), tostring(sys.lastSeason) }
  for id = 1, n do parts[#parts + 1] = id .. ":" .. fields[id].v .. ":" .. fields[id].n end
  return table.concat(parts, ",")
end

-- The oracle: each day's batch applied whole, in arrival order (what development's drain
-- plus update loop come to), with lastSeason committed when a batch completes.
local function oracle(n, days)
  local acc, last, v, cnt = 7, 0, {}, {}
  for id = 1, n do v[id] = id; cnt[id] = 0 end
  for _, d in ipairs(days) do
    local batchLast = last
    for id = 1, n do
      for _ = 1, d.elapsed do
        acc = (acc * 31 + id * 13 + d.day * 5 + d.season * 3 + batchLast) % MOD
        v[id] = (v[id] * 17 + acc) % MOD
        cnt[id] = cnt[id] + 1
      end
    end
    last = d.season
  end
  local parts = { tostring(acc), tostring(last) }
  for id = 1, n do parts[#parts + 1] = id .. ":" .. v[id] .. ":" .. cnt[id] end
  return table.concat(parts, ",")
end

-- Run: days arrive `gap` frames apart (gap 0: in the same frame), then frames until idle.
-- Returns frames used, the most fake ms one update() frame spent, the most passes in one frame,
-- and the passes the trigger calls themselves ran.
local function run(sys, days, gap)
  local env = g_currentMission.environment
  local stats = { frames = 0, maxMs = 0, maxPasses = 0, triggerPasses = 0 }
  local function frame()
    local c0, p0 = clockNow, #sys.passLog
    sys:update(16)
    stats.frames = stats.frames + 1
    local ms = (clockNow - c0) * 1000
    if ms > stats.maxMs then stats.maxMs = ms end
    if #sys.passLog - p0 > stats.maxPasses then stats.maxPasses = #sys.passLog - p0 end
  end
  for i, d in ipairs(days) do
    env.currentDay = d.day
    env.currentSeason = d.season
    env.currentMonotonicDay = d.day
    local p0 = #sys.passLog
    sys:updateDailySoil(d.elapsed)
    stats.triggerPasses = stats.triggerPasses + (#sys.passLog - p0)
    if i < #days then for _ = 1, gap do frame() end end
  end
  local guard = 0
  while (sys._pendingDailyUpdate or sys._dailyDeferred ~= nil) and guard < 200000 do frame(); guard = guard + 1 end
  stats.idle = not sys._pendingDailyUpdate and sys._dailyDeferred == nil
  return stats
end

local N = 60
local SLEEP = {                                   -- a sleep through three nights, each day arriving at once
  { day = 11, season = 1, elapsed = 3 },
  { day = 12, season = 1, elapsed = 2 },
  { day = 13, season = 2, elapsed = 10 },         -- a season change inside the backlog
}
local TWO = { { day = 21, season = 3, elapsed = 1 }, { day = 22, season = 3, elapsed = 1 } }
local ONE = { { day = 31, season = 0, elapsed = 1 } }

-- ── the digest is the oracle's, for every clock speed, with the clock stopped and with none ──
for _, sc in ipairs({ { "sleep", SLEEP }, { "two", TWO }, { "one", ONE } }) do
  for _, cost in ipairs({ 0, 0.05, 0.3, 5 }) do
    for _, gap in ipairs({ 0, 1, 7 }) do
      group("digest " .. sc[1], function()
        getTimeSec = function() return clockNow end
        local sys, fields = build(N, cost)
        local st = run(sys, sc[2], gap)
        T.ok(string.format("D %s cost=%s gap=%d: every day done, idle", sc[1], cost, gap), st.idle)
        T.eq(string.format("D %s cost=%s gap=%d: final state digest equals the whole-batch oracle", sc[1], cost, gap),
             digest(sys, fields, N), oracle(N, sc[2]))
        getTimeSec = savedClock
      end)
    end
  end
end

group("digest without a clock", function()
  getTimeSec = nil
  local sys, fields = build(N, 0.3)
  local st = run(sys, SLEEP, 1)
  T.ok("D no clock: idle", st.idle)
  T.eq("D no clock: digest equals the oracle", digest(sys, fields, N), oracle(N, SLEEP))
  getTimeSec = savedClock
end)

-- ── no pass lost, none twice, each on its own day's context ──
group("passes owed", function()
  getTimeSec = function() return clockNow end
  local sys, fields = build(N, 0.3)
  run(sys, SLEEP, 0)
  local bad = 0
  for id = 1, N do if fields[id].n ~= 3 + 2 + 10 then bad = bad + 1 end end
  T.eq("P every field ran 3 + 2 + 10 passes", bad, 0)
  -- the passes ran in batch order: all of day 11, then 12, then 13
  local last, inOrder = 0, true
  for _, d in ipairs(sys.passLog) do if d < last then inOrder = false end; last = d end
  T.ok("P the days ran in arrival order, never interleaved", inOrder)
  T.eq("P the pass count per day: 3 x N, 2 x N, 10 x N",
       (function() local c = {}; for _, d in ipairs(sys.passLog) do c[d] = (c[d] or 0) + 1 end; return c[11] .. "," .. c[12] .. "," .. c[13] end)(),
       (3 * N) .. "," .. (2 * N) .. "," .. (10 * N))
  getTimeSec = savedClock
end)

-- ── the same day twice while it waits is not queued twice ──
group("duplicate trigger", function()
  getTimeSec = function() return clockNow end
  local sys, fields = build(N, 0.3)
  local env = g_currentMission.environment
  env.currentDay = 41; env.currentSeason = 1; sys:updateDailySoil(1)
  env.currentDay = 42; env.currentSeason = 1; sys:updateDailySoil(1)
  sys:updateDailySoil(1)                       -- the same new day again, while it waits
  sys:updateDailySoil(1)
  local guard = 0
  while (sys._pendingDailyUpdate or sys._dailyDeferred ~= nil) and guard < 100000 do sys:update(16); guard = guard + 1 end
  T.eq("X a duplicate trigger of a waiting day adds no pass", fields[1].n, 2)
  getTimeSec = savedClock
end)

-- ── the bound: the trigger call and every frame ──
group("bounds", function()
  getTimeSec = function() return clockNow end
  local sys = build(N, 0.3)
  local st = run(sys, SLEEP, 1)
  T.eq("B the trigger calls run no field pass (the old batch is not drained in them)", st.triggerPasses, 0)
  -- a frame may overshoot the drain budget by one field's passes (the last field it began)
  local bound = (sys.DAILY_DRAIN_BUDGET_MS or 2.0) + 10 * 0.3 + 0.001
  T.ok(string.format("B no frame spends more than the drain budget plus one field (%.2f ms <= %.2f)", st.maxMs, bound), st.maxMs <= bound)
  -- 4 passes of 0.3 ms fit 1 ms; the unit cap never lets a frame run more than a cap and a field
  T.ok(string.format("B no frame runs more than %d passes (%d)", math.max(sys.DAILY_BATCH_SIZE, 10) + 9, st.maxPasses),
       st.maxPasses <= math.max(sys.DAILY_BATCH_SIZE, 10) + 9)
end)

group("bound, a stopped clock", function()
  getTimeSec = function() return 5 end         -- never advances: only the unit cap can stop a frame
  local sys, fields = build(N, 0)
  local st = run(sys, SLEEP, 1)
  T.ok(string.format("S the unit cap alone bounds a frame (%d passes)", st.maxPasses), st.maxPasses <= math.max(sys.DAILY_BATCH_SIZE, 10) + 9)
  T.eq("S and the digest still equals the oracle", digest(sys, fields, N), oracle(N, SLEEP))
  getTimeSec = savedClock
end)

group("bound, a normal day", function()
  getTimeSec = function() return clockNow end
  local sys = build(N, 0.3)
  local st = run(sys, ONE, 0)
  T.ok(string.format("N a normal day's frame stays within the budget plus one pass (%.2f ms)", st.maxMs), st.maxMs <= (sys.DAILY_BUDGET_MS or 1.0) + 0.3 + 0.001)
  getTimeSec = savedClock
end)


-- ── a day arriving in the gap between the old batch ending and the waiting day starting ──
group("trigger in the gap", function()
  getTimeSec = function() return clockNow end
  local sys, fields = build(N, 0.3)
  local env = g_currentMission.environment
  local function trig(day, season, el) env.currentDay = day; env.currentSeason = season; sys:updateDailySoil(el) end
  trig(61, 1, 2); trig(62, 2, 3)               -- 62 waits behind 61
  local guard = 0
  while sys._pendingDailyUpdate and guard < 100000 do sys:update(16); guard = guard + 1 end
  T.ok("G the frame that ends the old batch does not also start the waiting day", sys._dailyDeferred ~= nil and not sys._pendingDailyUpdate)
  trig(63, 3, 1)                               -- arrives in the gap: it waits behind 62
  T.eq("G it queues behind the waiting day, it does not start first", sys._dailyBatchDay, 61)
  guard = 0
  while (sys._pendingDailyUpdate or sys._dailyDeferred ~= nil) and guard < 100000 do sys:update(16); guard = guard + 1 end
  T.eq("G the three days end in the oracle's state", digest(sys, fields, N),
       oracle(N, { { day = 61, season = 1, elapsed = 2 }, { day = 62, season = 2, elapsed = 3 }, { day = 63, season = 3, elapsed = 1 } }))
  getTimeSec = savedClock
end)

-- ── a save finishes the waiting days first ──
group("flush", function()
  getTimeSec = function() return clockNow end
  local sys, fields = build(N, 0.3)
  local env = g_currentMission.environment
  for i, d in ipairs(SLEEP) do env.currentDay = d.day; env.currentSeason = d.season; sys:updateDailySoil(d.elapsed); if i == 1 then sys:update(16) end end
  sys:_flushDailyBacklog()
  T.ok("F no day waits after the flush", sys._dailyDeferred == nil)
  local guard = 0
  while sys._pendingDailyUpdate and guard < 100000 do sys:update(16); guard = guard + 1 end
  T.eq("F the flushed days end in the oracle's state", digest(sys, fields, N), oracle(N, SLEEP))
  getTimeSec = savedClock
end)

-- The fine-grid writer must reach the same day as the legacy writer before emitting XML.
group("fine-grid save during rollover", function()
  getTimeSec = function() return clockNow end
  local sys, fields = build(N, 0.3)
  local env = g_currentMission.environment
  for i, d in ipairs(SLEEP) do
    env.currentDay, env.currentSeason = d.day, d.season
    sys:updateDailySoil(d.elapsed)
    if i == 1 then sys:update(16) end
  end
  T.ok("FS two days wait before the save", sys._dailyDeferred and #sys._dailyDeferred == 2)
  local oldInt, oldOwner = setXMLInt, SoilFineGridSave
  local stop = {}
  SoilFineGridSave = {}
  setXMLInt = function(_, key)
    if key == "soilData#lastUpdateDay" then error(stop) end
  end
  local ok, err = pcall(sys.saveToXMLFile, sys, 1, "soilData")
  setXMLInt, SoilFineGridSave, getTimeSec = oldInt, oldOwner, savedClock
  T.ok("FS reached the first serialized day marker", not ok and err == stop)
  T.ok("FS no deferred day remains at that marker", sys._dailyDeferred == nil)
  T.eq("FS final day started before serialization", sys._dailyBatchDay, 13)
  local guard = 0
  while sys._pendingDailyUpdate and guard < 100000 do sys:update(16); guard = guard + 1 end
  T.eq("FS saved batch ends in the oracle's state", digest(sys, fields, N), oracle(N, SLEEP))
end)


-- ── a pass that raises is not run again every frame ──
group("raising pass", function()
  getTimeSec = function() return clockNow end
  local sys, fields = build(10, 0.3)
  local inner = sys._processOneDailyField
  local boom = true
  sys._processOneDailyField = function(self, fid, fd) if fid == 5 and boom then boom = false; error("bad field") end return inner(self, fid, fd) end
  local env = g_currentMission.environment
  env.currentDay = 71; env.currentSeason = 1; sys:updateDailySoil(1)
  env.currentDay = 72; env.currentSeason = 1; sys:updateDailySoil(1)
  for _ = 1, 20 do pcall(sys.update, sys, 16) end
  T.eq("R fields before the raising one ran once each for the old day", fields[1].n, 2)
  T.eq("R the field after it ran for both days", fields[6].n, 2)
  getTimeSec = savedClock
end)

-- ── a client never simulates, and a waiting day does not outlive that ──
group("client", function()
  getTimeSec = function() return clockNow end
  local sys = build(5, 0.3)
  local env = g_currentMission.environment
  env.currentDay = 51; sys:updateDailySoil(1)
  env.currentDay = 52; sys:updateDailySoil(1)
  local srv = g_server
  g_server = nil
  sys:update(16)
  g_server = srv
  T.ok("C a client drops the batch and the waiting day", not sys._pendingDailyUpdate and sys._dailyDeferred == nil)
  getTimeSec = savedClock
end)

getTimeSec = savedClock
