-- SF-1249-drilling_advice_mm_scale_test.lua
-- Soil #1249 rule 5: the drilling advice "risky ground" threshold on SCS's millimetre scale.
-- An SCS that publishes getFieldWater reads 0 = wilting point, 0.8 = field capacity, 1 = saturation,
-- so the old 0.5 is a moist field with much room left (58 mm on loam, by the arithmetic in #1249). On that scale "risky" starts at 0.75.
-- The old scale (no getFieldWater) keeps 0.5. Advice only: nothing is written.
-- Every row goes through the real entry, SoilFertilitySystem:_drillingAdvisory.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/DurationScaling.lua, src/SoilFertilitySystem.lua

g_currentMission = { _isServer = true, environment = { currentMonotonicDay = 10 } }
function g_currentMission:getIsServer() return self._isServer end

local RISKY = "sf_notify_drill_risky"
local FORECAST = "sf_notify_drill_forecast_only"
local GOOD = "sf_notify_drill_good"

local function advice(cs)
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  g_currentMission.cropStressManager = cs
  return s:_drillingAdvisory(1)
end

-- likelihood: rain likelihood; moist: getMoisture value (nil = unreadable); gfw: nil (old scale),
-- or a function (millimetre scale)
local function scs(likelihood, moist, gfw)
  local cs = {
    getRainOutlook = function() return { likelihood = likelihood, approximate = true } end,
    getMoisture = function() return moist end,
  }
  if gfw ~= nil then cs.getFieldWater = gfw end
  return cs
end
local function gfwOk() return { fieldCapacity = 0.8, aboveFcMm = 0, tawMm = 120 } end

-- 1. MILLIMETRE SCALE: a moist field below the new trip point is not risky.
for _, m in ipairs({ 0.5, 0.6, 0.7, 0.74 }) do
  T.eq('mm.below.' .. m, advice(scs(0.7, m, gfwOk)), FORECAST)
end

-- 2. MILLIMETRE SCALE: from 0.75 on it is risky (field capacity, above it, saturation).
for _, m in ipairs({ 0.75, 0.8, 0.9, 1.0 }) do
  T.eq('mm.atOrAbove.' .. m, advice(scs(0.7, m, gfwOk)), RISKY)
end

-- 3. OLD SCALE UNCHANGED: 0.5 still trips, 0.49 does not.
T.eq('old.0.49', advice(scs(0.7, 0.49)), FORECAST)
T.eq('old.0.5', advice(scs(0.7, 0.5)), RISKY)
T.eq('old.0.7', advice(scs(0.7, 0.7)), RISKY)

-- 4. getFieldWater PRESENT BUT FAILING OR EMPTY: still the mm scale (never the old number).
T.eq('mm.raises.0.6', advice(scs(0.7, 0.6, function() error("no record") end)), FORECAST)
T.eq('mm.raises.0.8', advice(scs(0.7, 0.8, function() error("no record") end)), RISKY)
T.eq('mm.nil.0.6', advice(scs(0.7, 0.6, function() return nil end)), FORECAST)

-- 5. A getFieldWater that is not a function is not the mm scale.
do
  local cs = scs(0.7, 0.6)
  cs.getFieldWater = true
  T.eq('notFunction.0.6', advice(cs), RISKY)
end

-- 6. RAIN NOT LIKELY: good on both scales whatever the ground says.
T.eq('mm.rainUnlikely.wet', advice(scs(0.2, 0.95, gfwOk)), GOOD)
T.eq('old.rainUnlikely.wet', advice(scs(0.2, 0.95)), GOOD)
T.eq('mm.atRiskyLikelihood', advice(scs(0.4, 0.9, gfwOk)), RISKY)
T.eq('mm.justBelowRiskyLikelihood', advice(scs(0.39, 0.9, gfwOk)), GOOD)

-- 7. MOISTURE UNREADABLE: the weaker form on both scales.
T.eq('mm.noMoisture', advice(scs(0.7, nil, gfwOk)), FORECAST)
T.eq('old.noMoisture', advice(scs(0.7, nil)), FORECAST)

-- 8. ADVICE ONLY: the call writes nothing to the SCS manager.
do
  local cs = scs(0.7, 0.8, gfwOk)
  local before = {}
  for k, v in pairs(cs) do before[k] = v end
  advice(cs)
  local same = true
  for k, v in pairs(cs) do if before[k] ~= v then same = false end end
  for k in pairs(before) do if cs[k] == nil then same = false end end
  T.ok('advice.writesNothing', same)
end

-- 9. THE CONSTANTS: new value 0.75 on the mm scale, old 0.5 kept.
T.eq('const.mm', SoilConstants.DRILLING.WET_GROUND_MOISTURE_MM, 0.75)
T.eq('const.old', SoilConstants.DRILLING.WET_GROUND_MOISTURE, 0.5)

T.summary()
