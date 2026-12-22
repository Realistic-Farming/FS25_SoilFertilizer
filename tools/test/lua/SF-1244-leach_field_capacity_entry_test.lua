-- SF-1244-leach_field_capacity_entry_test.lua - #1244: the no-rain leach from soil water starts at
-- Seasonal Crop Stress's field capacity on its millimetre scale.
--
--   THE DEFECT THIS PINS: with SCS loaded and no rain, SoilFertilitySystem:onEnvironmentUpdate runs
--   applyRainEffects(dt, 0) every 30 s, and a field leaches when SCS moisture is above
--   RAIN.IRRIGATION_LEACH_THRESHOLD = 0.55. That number was set when moisture above 0.55 meant
--   "irrigated". SCS water part A publishes getMoisture as 0 = wilting point, 0.8 = field capacity,
--   1 = saturation, and a winter field sits at 0.5 to 0.8, so every field leached on every dry day
--   (FAO-56: no drainage at or below field capacity).
--   THE FIX: when SCS publishes getFieldWater, the pass starts at that field's fieldCapacity
--   (drive = (m - fc) / (1 - fc) * 0.40). An SCS without getFieldWater keeps 0.55.
--   Driven through the real entry, onEnvironmentUpdate, with no rain.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/FrozenGround.lua, src/SoilFertilitySystem.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end

local RAIN = SoilConstants.RAIN
local DT = RAIN.IRRIGATION_LEACH_INTERVAL_MS

-- scale: "mm" (getFieldWater with fieldCapacity fc), "old" (getMoisture only), "raise", "nil",
-- "badfc" (fieldCapacity is not usable).
local function world(scale, moisture, fc, opts)
  opts = opts or {}
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.settings = { enabled = true, rainEffects = true, weatherSource = 1 }
  s.vmAvailable = function() return false end
  s.activeFieldIds = { [1] = true }
  s.fieldData = { [1] = { nitrogen = 50, potassium = 50, phosphorus = 50, pH = 6.5, organicMatter = 3 } }
  s._rainWasFilled = opts.filled == true
  s.frozenGround = FrozenGround.new()
  s.lastUpdateDay = 0
  s.lastUpdateMonotonicDay = 0
  s.updateDailySoil = function() end
  s._currentMonotonicDay = function() return 0 end
  local env = { currentDay = 1, currentHour = 0,
                weather = { getRainFallScale = function() return 0 end } }
  local cs = {
    getMoisture = function() return moisture end,
    getIrrigationRate = function() return 0 end,
  }
  local calls = { fw = 0 }
  if scale == "mm" then cs.getFieldWater = function() calls.fw = calls.fw + 1; return { fieldCapacity = fc or 0.8 } end
  elseif scale == "badfc" then cs.getFieldWater = function() return { fieldCapacity = fc } end
  elseif scale == "raise" then cs.getFieldWater = function() error("no record") end
  elseif scale == "nil" then cs.getFieldWater = function() return nil end end
  g_server = {}   -- the leach runs on the server only (development)
  g_currentMission = { environment = env, cropStressManager = (scale ~= "none") and cs or nil }
  return s, env, calls
end

-- One no-rain pass through the real entry; returns the nitrogen lost.
local function lost(s, env)
  local before = s.fieldData[1].nitrogen
  s:onEnvironmentUpdate(env, DT)
  return before - s.fieldData[1].nitrogen
end

local function leach(scale, moisture, fc, opts)
  local s, env = world(scale, moisture, fc, opts)
  local n = lost(s, env)
  return n, s
end

-- the drive formula, written out: the loss scales with drive * multiplier
local function expected(moisture, start)
  local drive = ((moisture - start) / (1 - start)) * RAIN.IRRIGATION_LEACH_SCALE
  local omBuffer = 1.0 - (3 / 10.0) * RAIN.OM_LEACH_DAMPEN
  local mult = 1.0 + moisture * RAIN.MOISTURE_LEACH_GAIN * omBuffer
  return DT * RAIN.LEACH_BASE_FACTOR * drive * mult * RAIN.NITROGEN_MULTIPLIER
end

-- A: the constant
T.eq("const: SCS's own field capacity is the default", RAIN.IRRIGATION_LEACH_FIELD_CAPACITY_DEFAULT, 0.8)
T.eq("const: the old threshold is unchanged", RAIN.IRRIGATION_LEACH_THRESHOLD, 0.55)

-- B: mm scale, nothing leaches at or below field capacity
for _, m in ipairs({ 0.0, 0.3, 0.5, 0.55, 0.6, 0.7, 0.75, 0.79, 0.8 }) do
  T.eq("mm: moisture " .. m .. " leaches nothing with no rain", (leach("mm", m, 0.8)), 0)
end

-- C: mm scale, above field capacity the drive starts at fc
for _, m in ipairs({ 0.82, 0.85, 0.9, 1.0 }) do
  local n = leach("mm", m, 0.8)
  T.near("mm: moisture " .. m .. " leaches by the drive from fc 0.8", n, expected(m, 0.8), 1e-12)
end
T.ok("mm: 0.82 leaches", (leach("mm", 0.82, 0.8)) > 0)
T.ok("mm: more water above fc leaches more", (leach("mm", 0.9, 0.8)) > (leach("mm", 0.85, 0.8)))

-- D: a published field capacity other than 0.8 is the start
T.eq("fc 0.7: moisture 0.7 leaches nothing", (leach("mm", 0.7, 0.7)), 0)
T.near("fc 0.7: moisture 0.85 leaches from 0.7", (leach("mm", 0.85, 0.7)), expected(0.85, 0.7), 1e-12)
T.eq("fc 0.9: moisture 0.85 leaches nothing", (leach("mm", 0.85, 0.9)), 0)

-- E: the old scale is unchanged
T.eq("old: moisture 0.55 leaches nothing", (leach("old", 0.55)), 0)
T.near("old: moisture 0.6 leaches from 0.55", (leach("old", 0.6)), expected(0.6, 0.55), 1e-12)
T.near("old: moisture 0.9 leaches from 0.55", (leach("old", 0.9)), expected(0.9, 0.55), 1e-12)
T.ok("old: moisture 0.7 leaches (it did before)", (leach("old", 0.7)) > 0)

-- F: getFieldWater present but unusable is still the mm scale, SCS's own 0.8
do
  local ok, n = pcall(leach, "raise", 0.7)
  T.ok("raise: the pass does not raise when getFieldWater raises", ok)
  T.eq("raise: 0.7 leaches nothing", ok and n or -1, 0)
end
T.near("raise: 0.9 leaches from 0.8", (leach("raise", 0.9)), expected(0.9, 0.8), 1e-12)
T.eq("nil answer: 0.7 leaches nothing", (leach("nil", 0.7)), 0)
for _, bad in ipairs({ 0, 1, 1.5, -0.2 }) do
  T.near("fieldCapacity " .. bad .. " is ignored: 0.9 leaches from 0.8", (leach("badfc", 0.9, bad)), expected(0.9, 0.8), 1e-12)
end
do
  local ok, n = pcall(leach, "badfc", 0.7, "0.8")
  T.ok("fieldCapacity as text: the pass does not raise", ok)
  T.eq("fieldCapacity as text is ignored: 0.7 leaches nothing", ok and n or -1, 0)
end

-- G: the rest of the pass is unchanged
do
  local _, s = leach("mm", 0.9, 0.8)
  local f = s.fieldData[1]
  T.ok("mm: P, K and pH move as well when it leaches", f.phosphorus < 50 and f.potassium < 50 and f.pH < 6.5)
  local fz, envz = world("mm", 0.9, 0.8)
  fz.frozenGround:fromTable({ frozen = true })
  g_currentMission.weatherGuard = { getCurrentSky = function() return { temperature = -6 } end }
  T.eq("mm: frozen ground still pauses it", lost(fz, envz), 0)
  T.eq("no SCS: no leach with no rain", (leach("none", 0.9)), 0)
end

-- H: a rain day is not moved by the threshold (rain drive stays, amplifier stays)
do
  local function rainLoss(scale, m)
    local s = world(scale, m, 0.8)
    local before = s.fieldData[1].nitrogen
    s:applyRainEffects(DT, 0.5)
    return before - s.fieldData[1].nitrogen
  end
  T.near("rain: with moisture below fc the rain drive is 0.5 and the amplifier applies", rainLoss("mm", 0.6),
         DT * RAIN.LEACH_BASE_FACTOR * 0.5 * (1 + 0.6 * RAIN.MOISTURE_LEACH_GAIN * (1 - 0.3 * RAIN.OM_LEACH_DAMPEN)) * RAIN.NITROGEN_MULTIPLIER, 1e-12)
  T.near("rain: the scale does not change a rain day at 0.6", rainLoss("mm", 0.6), rainLoss("old", 0.6), 1e-12)
end

-- I: a filled day (applyRainEffects called directly: the entry rolls its own fill) reads the irrigation rate, not the level: unchanged and no getFieldWater read
do
  local s, _env, calls = world("mm", 0.95, 0.8, { filled = true })
  local before = s.fieldData[1].nitrogen
  s:applyRainEffects(DT, 0)
  local n = before - s.fieldData[1].nitrogen
  T.eq("filled day: the level is not read, so no getFieldWater call", calls.fw, 0)
  T.eq("filled day: no irrigation rate, no leach", n, 0)
end
g_currentMission = nil
