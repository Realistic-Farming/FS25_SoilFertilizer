-- SF-1346-band_cache_test.lua
--
-- #1346 item 1: SpatialNutrients keeps two caches beside field._snBands: the hull of each band
-- (field._snBandHull, built the first time a band key is queued) and the amounts not yet applied
-- per band (field._snPend). Neither was cleared when the bands were replaced by the daily
-- refresh or dropped by a sale, so the first hull of a band key was painted for ever and an
-- amount stayed under a key whose band had gone.
--
-- THE ENTRY-POINT BAR: a day is the real updateDailySoil followed by update(dt) frames until the
-- batch drains; rain is the real applyRainEffects; a sale and a purchase are the real
-- onFieldOwnershipChanged. The fixture supplies what the engine supplies: a Seasonal Crop Stress
-- manager with a positional getMoisture, the field polygon, and a value map that records the
-- polygon of every banded write. The uniform queue (_vmQueueFieldDelta) is the real one; its
-- flush is a no-op here, so what reached it stays readable in field._vmPend.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/SpatialNutrients.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua

local saved = {
  g_server = g_server, cropStressManager = g_currentMission.cropStressManager,
  environment = g_currentMission.environment, g_SoilFertilityManager = g_SoilFertilityManager,
  resolverMult = SpatialNutrients._resolverMult,
}
g_SoilFertilityManager = nil
g_server = {}
SpatialNutrients._resolverMult = nil
g_currentMission.environment = { currentDay = 10, currentSeason = 1, daysPerPeriod = 1 }

local SIDE = 100        -- field side (m); a test changes it to change the band count
local WET_EAST = true   -- which edge is wet; a test flips it to move the bands
local function installScs()
  g_currentMission.cropStressManager = {
    getMoisture = function(_self, _fid, x, _z)
      if x == nil then return nil end   -- the field-level read of the rain pass
      local f = math.max(0, math.min(1, x / 100))
      return WET_EAST and (0.1 + 0.4 * f) or (0.5 - 0.4 * f), nil
    end,
  }
end

local PAINT = {}        -- banded writes: { key, minX, maxX, amount }
local APPLIES = true    -- false: every amount is below one raw step, so all of it stays pending
local function newSystem()
  local sys = setmetatable({
    fieldData = { [1] = { nitrogen = 50, phosphorus = 50, potassium = 50, organicMatter = 3, pH = 6.5 } },
    activeFieldIds = { [1] = true }, _activeListDirty = true,
    settings = { enabled = true, weedPressure = false, nutrientCycles = true, rainEffects = true, weatherSource = 3 },
    herbicideAppliedDay = {}, lastUpdate = 0, updateInterval = 1e9, DAILY_BATCH_SIZE = 25,
    _rainWasFilled = false,
  }, { __index = SoilFertilitySystem })
  sys.vmAvailable = function() return true end
  sys.valueMaps = { applyDeltaToPolygon = function(_self, key, verts, amount)
    local lo, hi = math.huge, -math.huge
    for _, v in ipairs(verts) do lo = math.min(lo, v.x); hi = math.max(hi, v.x) end
    PAINT[#PAINT + 1] = { key = key, minX = lo, maxX = hi, amount = amount }
    return APPLIES and amount or 0
  end }
  sys._vmSnapshotField = function() return nil end
  sys._vmApplySnapshotDeltas = function() end
  sys._vmMirrorDisplayField = function() end
  sys._vmFlushFieldDeltas = function() end
  sys._phApplyField = function() end
  sys._processOneDailyField = function() end
  sys._getFieldPolyVerts = function()
    return { {x=0,z=0}, {x=SIDE,z=0}, {x=SIDE,z=SIDE}, {x=0,z=SIDE} }
  end
  return sys
end

local DAY = 10
local function runDay(sys)
  DAY = DAY + 1
  g_currentMission.environment.currentDay = DAY
  sys:updateDailySoil(1)
  local n = 0
  while sys._pendingDailyUpdate and n < 50 do sys:update(16); n = n + 1 end
end

local function rain(sys)
  PAINT = {}
  sys:applyRainEffects(1e6, 0.5)
end

-- The x extent of each band's own sample points, in band order.
local function bandExtents(field)
  local out = {}
  for i, band in ipairs(field._snBands) do
    local lo, hi = math.huge, -math.huge
    for _, p in ipairs(band.points) do lo = math.min(lo, p.x); hi = math.max(hi, p.x) end
    out[i] = lo .. ".." .. hi
  end
  return table.concat(out, " ")
end

-- The ground each banded write of one nutrient covered, smallest amount first. A band's share
-- grows with its moisture and band 1 is the driest, so this is band order.
local function paintedExtents(mapKey)
  local mine = {}
  for _, p in ipairs(PAINT) do
    if p.key == mapKey then mine[#mine + 1] = p end
  end
  table.sort(mine, function(a, b) return math.abs(a.amount) < math.abs(b.amount) end)
  local out = {}
  for i, p in ipairs(mine) do out[i] = p.minX .. ".." .. p.maxX end
  return table.concat(out, " ")
end

local function pendTotal(field, mapKey, bandKey)
  local total = 0
  for k, keys in pairs(field._snPend or {}) do
    if bandKey == nil or k == bandKey then total = total + (keys[mapKey] or 0) end
  end
  return total
end

local function uniform(field, mapKey) return (field._vmPend and field._vmPend[mapKey]) or 0 end

-- ── H. a refresh that moves the bands: the writes follow the new bands ──────────
do
  installScs(); SIDE, WET_EAST, APPLIES = 100, true, true
  local sys = newSystem()
  local field = sys.fieldData[1]
  runDay(sys)
  rain(sys)
  local first = bandExtents(field)
  local firstBand1 = bandExtents(field):match("^%S+")
  T.eq("H1 control: the first day paints each band on its own ground", paintedExtents("nitrogen"), first)
  WET_EAST = false
  runDay(sys)
  T.ok("H2 control: the refresh moved band 1 to other ground", bandExtents(field):match("^%S+") ~= firstBand1)
  rain(sys)
  T.eq("H3 after the refresh each band's nitrogen is written on that band's current ground",
       paintedExtents("nitrogen"), bandExtents(field))
  local hull1 = field._snBandHull and field._snBandHull[1]
  local lo = math.huge
  for _, v in ipairs(hull1 or {}) do lo = math.min(lo, v.x) end
  T.eq("H4 band 1's cached hull starts where band 1's points start",
       lo, tonumber(bandExtents(field):match("^([%d%.]-)%.%.")))
end

-- ── K. a band key disappears: its pending amount moves to the uniform queue ──────
do
  installScs(); SIDE, WET_EAST, APPLIES = 100, true, false
  local sys = newSystem()
  local field = sys.fieldData[1]
  runDay(sys)
  local before = #field._snBands
  rain(sys)
  local lost = pendTotal(field, "nitrogen", before)
  local all = pendTotal(field, "nitrogen")
  local kept1 = pendTotal(field, "nitrogen", 1)
  T.ok("K1 control: the highest band holds a pending amount", before == 5 and lost < 0)
  SIDE = 60                                   -- 36 samples: four bands, key 5 is gone
  runDay(sys)
  T.eq("K2 control: four bands after the refresh", #field._snBands, 4)
  T.eq("K3 no pending amount is left under the vanished key", (field._snPend or {})[5], nil)
  T.near("K4 the vanished key's amount is in the uniform queue", uniform(field, "nitrogen"), lost, 1e-12)
  T.near("K5 a surviving key keeps its amount", pendTotal(field, "nitrogen", 1), kept1, 1e-12)
  T.near("K6 nothing is lost or counted twice", pendTotal(field, "nitrogen") + uniform(field, "nitrogen"), all, 1e-12)
  T.ok("K7 potassium follows the same rule", (field._snPend or {})[5] == nil and uniform(field, "potassium") < 0)
  APPLIES, field._snPend = true, nil
  rain(sys)
  T.eq("K8 the next write uses the four current bands only", paintedExtents("nitrogen"), bandExtents(field))
end

-- ── O. the refresh gives no banded split (SCS gone): all pending goes uniform ────
do
  installScs(); SIDE, WET_EAST, APPLIES = 100, true, false
  local sys = newSystem()
  local field = sys.fieldData[1]
  runDay(sys)
  rain(sys)
  local all = pendTotal(field, "nitrogen")
  g_currentMission.cropStressManager = nil
  runDay(sys)
  T.eq("O1 control: one band after the refresh", #field._snBands, 1)
  T.near("O2 the pending amounts are in the uniform queue", uniform(field, "nitrogen"), all, 1e-12)
  T.eq("O3 no band keeps a pending amount", pendTotal(field, "nitrogen"), 0)
  T.eq("O4 no hull is kept", field._snBandHull, nil)
end

-- ── S. a sale drops the bands: pending settles uniform, hulls go ────────────────
do
  installScs(); SIDE, WET_EAST, APPLIES = 100, true, false
  local sys = newSystem()
  local field = sys.fieldData[1]
  runDay(sys)
  rain(sys)
  local all = pendTotal(field, "nitrogen")
  T.ok("S1 control: the field holds hulls and pending amounts", field._snBandHull ~= nil and all < 0)
  field._vmPend = { nitrogen = -0.25 }        -- an amount already waiting on the uniform path
  sys:onFieldOwnershipChanged(1, 1, 0)
  T.eq("S2 the bands are dropped", field._snBands, nil)
  T.eq("S3 the hulls are dropped", field._snBandHull, nil)
  T.eq("S4 no band keeps a pending amount", pendTotal(field, "nitrogen"), 0)
  T.near("S5 the pending amounts are added to the uniform queue", uniform(field, "nitrogen"), all - 0.25, 1e-12)
  sys:onFieldOwnershipChanged(1, 1, 0)
  T.near("S6 a second sale event moves nothing twice", uniform(field, "nitrogen"), all - 0.25, 1e-12)
  -- bought again with the wet edge moved: the first write is on the new ground
  sys._removeFromActiveSet = SoilFertilitySystem._removeFromActiveSet
  WET_EAST, APPLIES, field._snPend = false, true, nil
  sys:onFieldOwnershipChanged(1, 1, 1)
  rain(sys)
  T.eq("S7 after a purchase the writes use the new bands", paintedExtents("nitrogen"), bandExtents(field))
end

-- ── E. nothing there: a field that never queued anything ────────────────────────
do
  local field = {}
  SpatialNutrients:clearFieldBands(newSystem(), field)
  T.eq("E1 a field with no caches is left with none", field._vmPend, nil)
  SpatialNutrients:clearFieldBands(newSystem(), nil)
  T.ok("E2 a nil field does not raise", true)
end

g_server = saved.g_server
g_currentMission.cropStressManager = saved.cropStressManager
g_currentMission.environment = saved.environment
g_SoilFertilityManager = saved.g_SoilFertilityManager
SpatialNutrients._resolverMult = saved.resolverMult
