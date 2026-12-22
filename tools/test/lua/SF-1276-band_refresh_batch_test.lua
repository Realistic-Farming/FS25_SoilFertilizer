-- SF-1276-band_refresh_batch_test.lua
--
-- #1276: the midnight moisture band refresh ran for EVERY field in the day-rollover frame
-- (240.8 ms on the USMB map). It now runs per field inside the daily batch, only for the
-- active set, once per field whatever the repeat count, with a cap on the samples one field
-- takes; a bought field is refreshed at once and a sold field's bands are dropped.
--
-- THE ENTRY-POINT BAR: a day is the real updateDailySoil followed by SoilFertilitySystem:update(dt)
-- frames until the batch drains; a purchase and a sale are the real onFieldOwnershipChanged.
-- The fixture supplies what the engine supplies: a Seasonal Crop Stress manager whose getMoisture
-- is counted (the cost the issue measured), and each field's polygon. _processOneDailyField is
-- replaced by a recorder (the leach and harvest paths are other bars) that also notes which bands
-- the field held when its pass ran, so "the bands are fresh before the pass" is checked.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/SpatialNutrients.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua

local saved = {
  g_server = g_server, cropStressManager = g_currentMission.cropStressManager,
  environment = g_currentMission.environment, g_SoilFertilityManager = g_SoilFertilityManager,
}
g_SoilFertilityManager = nil
g_server = {}
g_currentMission.environment = { currentDay = 10, currentSeason = 1, daysPerPeriod = 1 }

local CAP = SpatialNutrients.MAX_SAMPLE_POINTS or 100   -- the stated cap (100 on the base: no cap there)
local READS = 0          -- getMoisture calls: the cost the issue measured
local READS_BY_FIELD = {}
local function installScs()
  READS, READS_BY_FIELD = 0, {}
  g_currentMission.cropStressManager = {
    getMoisture = function(_self, fid, x, _z)
      READS = READS + 1
      READS_BY_FIELD[fid] = (READS_BY_FIELD[fid] or 0) + 1
      return 0.2 + 0.6 * ((x % 400) / 400), nil     -- a west to east gradient
    end,
  }
end

local function square(side)
  return { {x=0,z=0}, {x=side,z=0}, {x=side,z=side}, {x=0,z=side} }
end

-- n fields of side metres. owned = which ids sit in the active set.
local function newSystem(n, side, owned)
  local fieldData, active = {}, {}
  for id = 1, n do
    fieldData[id] = { nitrogen = 50, phosphorus = 50, potassium = 50, organicMatter = 3, pH = 6.5 }
    if owned[id] then active[id] = true end
  end
  local sys = setmetatable({
    fieldData = fieldData, activeFieldIds = active, _activeListDirty = true,
    settings = { enabled = true, weedPressure = false, nutrientCycles = true },
    herbicideAppliedDay = {}, lastUpdate = 0, updateInterval = 1e9,
    DAILY_BATCH_SIZE = 25,
  }, { __index = SoilFertilitySystem })
  sys.vmAvailable = function() return false end
  sys._vmSnapshotField = function() return nil end
  sys._vmApplySnapshotDeltas = function() end
  sys._vmMirrorDisplayField = function() end
  sys._getFieldPolyVerts = function(_self, _fid, _field) return square(side) end
  sys.PASSES, sys.BANDS_AT_PASS = {}, {}
  sys._processOneDailyField = function(self2, fid, fd)
    self2.PASSES[fid] = (self2.PASSES[fid] or 0) + 1
    self2.BANDS_AT_PASS[fid] = fd._snBands
  end
  return sys
end

-- One day: the real queue step, then frames until the batch drains.
-- Returns the frames taken, the most reads in one frame, and the reads made by updateDailySoil itself.
local function runDay(sys, day, elapsed)
  g_currentMission.environment.currentDay = day
  local r0 = READS
  sys:updateDailySoil(elapsed or 1)
  local rolloverReads = READS - r0
  local frames, worst = 0, 0
  while sys._pendingDailyUpdate and frames < 200 do
    local before = READS
    sys:update(16)
    frames = frames + 1
    worst = math.max(worst, READS - before)
  end
  return frames, worst, rolloverReads
end

-- ── R. the rollover frame reads nothing; the cost moves into the batch ───────────
do
  installScs()
  local owned = {}
  for id = 1, 15 do owned[id] = true end
  local sys = newSystem(18, 400, owned)           -- the USMB shape: 18 fields, 15 owned, 16 ha each
  local frames, worst, rolloverReads = runDay(sys, 11)
  T.eq("R1 the day-rollover frame reads no moisture", rolloverReads, 0)
  T.eq("R2 every active field was passed once", (function() local c = 0 for id = 1, 15 do c = c + (sys.PASSES[id] or 0) end return c end)(), 15)
  local fresh = 0
  for id = 1, 15 do if sys.BANDS_AT_PASS[id] and #sys.BANDS_AT_PASS[id] > 1 then fresh = fresh + 1 end end
  T.eq("R3 each active field held fresh multi-band bands when its pass ran", fresh, 15)
  -- Sizing: without a cap a 400 m square takes 41 x 41 = 1681 reads; with the cap at most the cap.
  T.ok("R4 no field takes more than the sample cap", (function()
    for id = 1, 15 do if (READS_BY_FIELD[id] or 0) > CAP then return false end end
    return true end)())
  T.ok("R5 one frame reads at most 15 fields x the cap", worst <= 15 * CAP)
  T.ok("R6 the whole day reads far fewer than the 31,210 of the issue", READS <= 15 * CAP)
end

-- ── A. inactive fields are not refreshed ────────────────────────────────────────
do
  installScs()
  local sys = newSystem(4, 100, { [1] = true, [2] = true })
  runDay(sys, 21)
  T.eq("A1 an unowned field 3 took no moisture read", READS_BY_FIELD[3], nil)
  T.eq("A2 an unowned field 4 took no moisture read", READS_BY_FIELD[4], nil)
  T.eq("A3 an unowned field keeps no bands", sys.fieldData[3]._snBands, nil)
  T.ok("A4 an owned field has bands", sys.fieldData[1]._snBands ~= nil)
end

-- ── P. one refresh per field per batch, whatever the repeat count ────────────────
do
  installScs()
  local sys = newSystem(2, 100, { [1] = true, [2] = true })
  runDay(sys, 31, 1)
  local one = READS_BY_FIELD[1]
  installScs()
  local sys10 = newSystem(2, 100, { [1] = true, [2] = true })
  runDay(sys10, 32, 10)
  T.eq("P1 ten skipped days run the pass ten times", sys10.PASSES[1], 10)
  T.eq("P2 but refresh the bands once (same reads as one day)", READS_BY_FIELD[1], one)
end

-- ── D. the synchronous drain refreshes too, once per field ────────────────────
do
  installScs()
  local sys = newSystem(3, 100, { [1] = true, [2] = true, [3] = true })
  sys:_rebuildActiveList()
  sys._pendingDailyUpdate = true
  sys._dailyBatchCursor, sys._dailyBatchRepeat = 1, 3      -- field 1 done, 2 and 3 stranded
  sys:_drainDailyBatchSync()
  T.eq("D1 a drained field is passed 3 times", sys.PASSES[2], 3)
  T.ok("D2 a drained field has its bands", sys.fieldData[2]._snBands ~= nil)
  T.eq("D3 a field already done is not refreshed", READS_BY_FIELD[1], nil)
  local one = READS_BY_FIELD[2]
  T.ok("D4 the refresh ran once for it, not 3 times", one ~= nil and one <= CAP)
end

-- ── S. a field sold while the batch runs keeps its cleared bands ──────────────────
do
  installScs()
  local sys = newSystem(3, 100, { [1] = true, [2] = true, [3] = true })
  g_currentMission.environment.currentDay = 41
  sys:updateDailySoil(1)
  sys:update(16)                                   -- the whole list fits one frame: all three passed
  sys:onFieldOwnershipChanged(3, 3, 0)             -- sold after its pass, before the batch is closed
  T.eq("S1 the sold field's bands are cleared", sys.fieldData[3]._snBands, nil)
  -- a second batch whose list still holds the sold field (the list is rebuilt lazily)
  sys._pendingDailyUpdate, sys._dailyBatchCursor, sys._dailyBatchRepeat = true, 0, 1
  sys._activeFieldList, sys._activeListDirty = { 1, 2, 3 }, false
  READS_BY_FIELD = {}
  sys:update(16)
  T.eq("S2 the stale list does not refresh the sold field", READS_BY_FIELD[3], nil)
  T.eq("S3 the sold field is still passed (unchanged behaviour)", sys.PASSES[3], 2)
  T.ok("S4 an active field in the same batch is refreshed", READS_BY_FIELD[1] ~= nil)
end

-- ── B. a bought field is refreshed at once, a sold field is cleared ─────────────
do
  installScs()
  local sys = newSystem(3, 100, { [1] = true })
  sys:onFieldOwnershipChanged(2, 2, 1)             -- farm 1 buys field 2
  T.ok("B1 the bought field has bands at once", sys.fieldData[2]._snBands ~= nil and #sys.fieldData[2]._snBands > 1)
  T.eq("B2 the bought field joined the active set", sys.activeFieldIds[2], true)
  T.ok("B3 the purchase read the field within the cap", (READS_BY_FIELD[2] or 0) > 0 and READS_BY_FIELD[2] <= CAP)

  sys.fieldData[1]._snBands = { { key = 1, moisture = 0.3, points = {} }, { key = 2, moisture = 0.6, points = {} } }
  sys:onFieldOwnershipChanged(1, 1, 0)             -- field 1 is sold
  T.eq("B4 the sold field's bands are cleared", sys.fieldData[1]._snBands, nil)
  T.eq("B5 the sold field left the active set", sys.activeFieldIds[1], nil)
  T.ok("B6 the sold field's data is kept", sys.fieldData[1] ~= nil)

  -- a client never refreshes or clears (the daily pass is server only)
  -- an NPC-managed field released by its farm stays in the active set, so it keeps its bands
  local savedNpc = NpcSoilBridge
  NpcSoilBridge = { isNPCManaged = function() return true end }
  local npc = newSystem(2, 100, { [2] = true })
  npc.fieldData[2]._snBands = { { key = 1, moisture = 0.3, points = {} }, { key = 2, moisture = 0.6, points = {} } }
  npc:onFieldOwnershipChanged(2, 2, 0)
  T.ok("B9 an NPC-managed field keeps its bands and stays active", npc.fieldData[2]._snBands ~= nil and npc.activeFieldIds[2] == true)
  NpcSoilBridge = savedNpc

  g_server = nil
  local c = newSystem(2, 100, {})
  READS = 0
  c:onFieldOwnershipChanged(1, 1, 1)
  T.eq("B7 a client does not refresh on a purchase", READS, 0)
  c.fieldData[2]._snBands = { { key = 1, moisture = 0.3, points = {} }, { key = 2, moisture = 0.6, points = {} } }
  c.activeFieldIds[2] = true
  c:onFieldOwnershipChanged(2, 2, 0)
  T.ok("B8 a client does not clear on a sale", c.fieldData[2]._snBands ~= nil)
  g_server = {}
end

-- ── C. the sample cap, and bands unchanged for a small field ───────────────────
do
  installScs()
  local SN = SpatialNutrients
  local field = { organicMatter = 3 }
  -- a small field (60 x 60 at 10 m = 49 points) is sampled exactly as before the cap
  local bands = SN:refreshBands(1, field, square(60))
  local n = 0
  for _, b in ipairs(bands) do n = n + #b.points end
  T.eq("C1 a small field keeps the old 10 m grid (inside points)", n, 36)   -- x,z in {0..50}: the 60 edge is not inside
  -- a huge field stays inside the cap
  installScs()
  SN:refreshBands(1, field, square(2000))
  T.ok("C2 a 400 ha field reads at most the cap", READS <= CAP)
  -- a long thin field is bounded too
  installScs()
  SN:refreshBands(1, field, { {x=0,z=0}, {x=3000,z=0}, {x=3000,z=30}, {x=0,z=30} })
  T.ok("C3 a long thin field reads at most the cap", READS <= CAP)
  -- a capped field still splits into the full band count
  installScs()
  local big = SN:refreshBands(1, field, square(2000))
  T.ok("C4 a capped field still gets more than one band", #big > 1)
end

-- ── H. a tuned cap or a bad polygon cannot hang the tick ───────────────────────
do
  local SN = SpatialNutrients
  local field = { organicMatter = 3 }
  local savedCap = SN.MAX_SAMPLE_POINTS
  installScs()
  SN.MAX_SAMPLE_POINTS = 0.5                       -- under 1: the cap is ignored, the old grid runs
  SN:refreshBands(1, field, square(60))
  T.eq("H1 a cap under 1 returns, with the old 10 m grid", READS, 36)
  SN.MAX_SAMPLE_POINTS = savedCap
  installScs()
  local nanBands = SN:refreshBands(1, field, { {x=0,z=0}, {x=0/0,z=0}, {x=50,z=50} })
  T.ok("H2 a polygon with a nan vertex returns (the nan is skipped by the extent scan)", type(nanBands) == "table" and #nanBands >= 1)
end

g_server = saved.g_server
g_currentMission.cropStressManager = saved.cropStressManager
g_currentMission.environment = saved.environment
g_SoilFertilityManager = saved.g_SoilFertilityManager
