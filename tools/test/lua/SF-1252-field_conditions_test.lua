-- SF-1252-field_conditions_test.lua - #1252 (decision R-144): SoilFertilitySystem:getFieldConditions(x, z).
--   One read of the ground state at a point: water (mm and tawMm passed through from
--   Seasonal Crop Stress, aboveFcMm derived here as max(0, mm - tawMm)), frozen, compaction,
--   each with a named source. nil for what has no source, never a default. A point outside
--   any field is nil and creates nothing. A client answers from local data or nil.
--   The bar goes through the real method on the real SoilFertilitySystem class.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/FrozenGround.lua, src/SoilFertilitySystem.lua, src/FieldConditions.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end

-- The loam numbers from the proposal: tawMm 155, 0.8 of the value scale; moisture 0.9 is
-- 155 + (0.9 - 0.8) / 0.2 * 213 = 261.5 mm.
local LOAM_TAW, LOAM_ABOVE = 155, 213
local function mmOf(v) -- the valueToMm shape of Seasonal Crop Stress, loam
  if v <= 0.8 then return v / 0.8 * LOAM_TAW end
  return LOAM_TAW + (v - 0.8) / 0.2 * LOAM_ABOVE
end

local scsCalls
local function installScs(valueFn)
  scsCalls = {}
  g_currentMission.cropStressManager = {
    getFieldWater = function(self, fieldId, x, z)
      scsCalls[#scsCalls + 1] = { fieldId, x, z }
      local v = valueFn(fieldId, x, z)
      if v == nil then return nil end
      -- the real shape: aboveFcMm is the per soil class CONSTANT (213), not a reading
      return { mm = mmOf(v), tawMm = LOAM_TAW, aboveFcMm = LOAM_ABOVE, fieldCapacity = 0.8 }
    end,
  }
end

local function newSystem(opts)
  opts = opts or {}
  local s = setmetatable({ settings = {}, fieldData = {} }, { __index = SoilFertilitySystem })
  local fields = opts.fields or { [7] = true }
  s.hookManager = { getFieldIdAtWorldPosition = function(_, x, z)
    if x >= 0 and x <= 100 and fields[7] then return 7 end
    return nil
  end }
  if opts.field ~= false then s.fieldData[7] = { compaction = 33 } end
  if opts.vm then
    s.valueMaps = { available = true, readValueAtWorld = function(_, layer, x, z) return opts.vm(layer, x, z) end }
  end
  if opts.frozen ~= nil then
    s.frozenGround = { isFrozen = function() return opts.frozen end,
      hasReading = function() return opts.reading ~= false end }
  end
  return s
end

g_currentMission = {}

-- 1. Moisture 0.9 on loam: mm 261.5, tawMm 155, aboveFcMm 106.5 (the proposal's example).
installScs(function() return 0.9 end)
local s = newSystem({ frozen = false })
local c = s:getFieldConditions(50, 50)
T.ok("a point in a field answers", c ~= nil)
T.eq("fieldId", c.fieldId, 7)
T.near("mm passed through", c.mm, 261.5)
T.eq("tawMm passed through", c.tawMm, 155)
T.eq("fieldCapacity passed through", c.fieldCapacity, 0.8)
T.near("aboveFcMm is derived: 106.5, not the 213 class constant", c.aboveFcMm, 106.5)

-- 2. At and below field capacity the excess is 0 (0.8 and 0.6).
installScs(function() return 0.8 end)
c = s:getFieldConditions(50, 50)
T.near("at field capacity aboveFcMm is 0", c.aboveFcMm, 0)
T.near("at field capacity mm is tawMm", c.mm, 155)
installScs(function() return 0.6 end)
c = s:getFieldConditions(50, 50)
T.eq("below field capacity aboveFcMm is 0, not negative", c.aboveFcMm, 0)
T.near("below field capacity mm passes through", c.mm, 116.25)
T.eq("below field capacity tawMm passes through", c.tawMm, 155)

-- 3. The point goes to Seasonal Crop Stress with the field id.
installScs(function() return 0.9 end)
s:getFieldConditions(12, 34)
T.eq("getFieldWater got the field id", scsCalls[1][1], 7)
T.eq("getFieldWater got x", scsCalls[1][2], 12)
T.eq("getFieldWater got z", scsCalls[1][3], 34)

-- 4. No Seasonal Crop Stress: mm, tawMm, aboveFcMm nil. No fallback to a fraction.
g_currentMission.cropStressManager = nil
c = s:getFieldConditions(50, 50)
T.ok("no SCS: the table still answers", c ~= nil)
T.eq("no SCS: mm nil", c.mm, nil)
T.eq("no SCS: tawMm nil", c.tawMm, nil)
T.eq("no SCS: aboveFcMm nil", c.aboveFcMm, nil)
T.eq("no SCS: fieldCapacity nil", c.fieldCapacity, nil)
T.eq("no SCS: water source nil", c.sources.water, nil)
T.eq("no SCS: compaction still read", c.compaction, 33)

-- 4b. SCS without getFieldWater (an older build): nil, even with getMoisture present.
g_currentMission.cropStressManager = { getMoisture = function() return 0.9 end }
c = s:getFieldConditions(50, 50)
T.eq("old SCS (getMoisture only): mm nil", c.mm, nil)
T.eq("old SCS (getMoisture only): aboveFcMm nil", c.aboveFcMm, nil)

-- 4c. SCS switched off or untracked field answers nil: passed through as nil.
installScs(function() return nil end)
c = s:getFieldConditions(50, 50)
T.eq("SCS answers nil: mm nil", c.mm, nil)
T.eq("SCS answers nil: aboveFcMm nil", c.aboveFcMm, nil)

-- 4d. SCS that throws: no error reaches the caller, water is nil.
g_currentMission.cropStressManager = { getFieldWater = function() error("boom") end }
c = s:getFieldConditions(50, 50)
T.ok("a throwing SCS read does not throw", c ~= nil)
T.eq("a throwing SCS read leaves mm nil", c.mm, nil)

-- 4e. A malformed answer (a string mm, NaN tawMm) is nil, not passed on.
g_currentMission.cropStressManager = { getFieldWater = function() return { mm = "x", tawMm = 155 } end }
T.eq("string mm: mm nil", s:getFieldConditions(50, 50).mm, nil)
g_currentMission.cropStressManager = { getFieldWater = function() return { mm = 100, tawMm = 0 / 0 } end }
c = s:getFieldConditions(50, 50)
T.eq("NaN tawMm: aboveFcMm nil", c.aboveFcMm, nil)

-- 5. Outside any field: nil, and no field is created.
installScs(function() return 0.9 end)
s = newSystem({ field = false })
local before = 0
for _ in pairs(s.fieldData) do before = before + 1 end
T.eq("a point outside any field is nil", s:getFieldConditions(500, 500), nil)
T.eq("outside a field SCS is not asked", #scsCalls, 0)
-- a field with no soil record: still answers, and the lookup creates none
c = s:getFieldConditions(50, 50)
T.ok("a field with no soil record answers", c ~= nil)
T.eq("no soil record: compaction nil", c.compaction, nil)
T.near("no soil record: water still read", c.mm, 261.5)
local after = 0
for _ in pairs(s.fieldData) do after = after + 1 end
T.eq("the lookup creates no field", after, before)
T.eq("still no field 7", s.fieldData[7], nil)

-- 5b. Bad coordinates.
s = newSystem()
T.eq("nil x", s:getFieldConditions(nil, 5), nil)
T.eq("nil z", s:getFieldConditions(5, nil), nil)
T.eq("NaN x", s:getFieldConditions(0 / 0, 5), nil)
T.eq("inf z", s:getFieldConditions(5, math.huge), nil)
T.eq("string x", s:getFieldConditions("a", 5), nil)

-- 6. Frozen: true, false, and nil when the rule is not there.
s = newSystem({ frozen = true })
T.eq("frozen true", s:getFieldConditions(50, 50).frozen, true)
s = newSystem({ frozen = false })
T.eq("frozen false", s:getFieldConditions(50, 50).frozen, false)
T.ok("frozen has a source", s:getFieldConditions(50, 50).sources.frozen ~= nil)
-- a tracker with no temperature read yet cannot say "not frozen": nil, not false
s = newSystem({ frozen = false, reading = false })
c = s:getFieldConditions(50, 50)
T.eq("no temperature read: frozen nil, not false", c.frozen, nil)
T.eq("no temperature read: no frozen source", c.sources.frozen, nil)
-- the real tracker: new has no reading; one sampled hour gives one
s = newSystem()
s.frozenGround = FrozenGround.new()
T.eq("a new FrozenGround has no reading: nil", s:getFieldConditions(50, 50).frozen, nil)
s.frozenGround:sample(1, 5)
T.eq("after a reading, thawed is false", s:getFieldConditions(50, 50).frozen, false)
s = newSystem()
c = s:getFieldConditions(50, 50)
T.eq("no frozen rule: frozen nil", c.frozen, nil)
T.eq("no frozen rule: source nil", c.sources.frozen, nil)

-- 7. Compaction: the point first, else the field value.
s = newSystem({ vm = function(layer) if layer == "compaction" then return 61 end end })
c = s:getFieldConditions(50, 50)
T.eq("compaction from the value map at the point", c.compaction, 61)
T.eq("compaction source is the point", c.sources.compaction, "value map at the point")
s = newSystem({ vm = function() return nil end })
c = s:getFieldConditions(50, 50)
T.eq("an unwritten pixel falls back to the field value", c.compaction, 33)
T.eq("fallback source is the field", c.sources.compaction, "field value")
s = newSystem()
c = s:getFieldConditions(50, 50)
T.eq("no value map: the field value", c.compaction, 33)
s = newSystem({ vm = function() return 0 end })
T.eq("a pixel reading 0 is 0, not the field value", s:getFieldConditions(50, 50).compaction, 0)

s = newSystem({ vm = function() error("layer missing") end })
c = s:getFieldConditions(50, 50)
T.ok("a throwing value map read does not throw", c ~= nil)
T.eq("a throwing value map read falls back to the field value", c.compaction, 33)

-- 8. A client in multiplayer holds no field record and no value map: nil, no error.
g_server = nil
g_currentMission.missionDynamicInfo = { isMultiplayer = true }
installScs(function() return 0.9 end)
s = newSystem({ field = false })
c = s:getFieldConditions(50, 50)
T.ok("client: answers from what it holds", c ~= nil)
T.eq("client: compaction nil", c.compaction, nil)
T.eq("client: no field created", s.fieldData[7], nil)
g_currentMission.missionDynamicInfo = nil

-- 9. One result table, reused: no allocation per call, and a later call leaves no stale value.
installScs(function() return 0.9 end)
s = newSystem({ frozen = true })
local a = s:getFieldConditions(50, 50)
local aSources = a.sources
g_currentMission.cropStressManager = nil
s.frozenGround = nil
local b = s:getFieldConditions(60, 60)
T.ok("the result table is reused", a == b)
T.ok("the sources table is reused", aSources == b.sources)
T.eq("no stale mm from the earlier call", b.mm, nil)
T.eq("no stale frozen from the earlier call", b.frozen, nil)
T.eq("no stale water source", b.sources.water, nil)

-- 10. The console text names every value and source, and "nil" where there is none.
installScs(function() return 0.9 end)
s = newSystem({ frozen = false })
local text = FieldConditions.describe(s, 50, 50)
T.ok("console shows aboveFcMm", text:find("aboveFcMm 106.50", 1, true) ~= nil)
T.ok("console shows the water source", text:find("SeasonalCropStress.getFieldWater", 1, true) ~= nil)
T.ok("console shows compaction", text:find("compaction 33.0", 1, true) ~= nil)
T.ok("console outside a field says so", FieldConditions.describe(s, 500, 5):find("no field", 1, true) ~= nil)
g_currentMission.cropStressManager = nil
T.ok("console shows nil for no water", FieldConditions.describe(s, 50, 50):find("mm nil", 1, true) ~= nil)
-- the registered console entry
g_currentMission.soilFertilityManager = { soilSystem = s }
T.ok("console entry with a point", consoleFieldConditions(50, 50):find("field 7", 1, true) ~= nil)
T.ok("console entry as strings", consoleFieldConditions("50", "50"):find("field 7", 1, true) ~= nil)

T.summary()
