-- sf_leach_month_length_test.lua - a year's rain leaching on long months.
--   Leach time is per game hour, so a 28-day month carried 28/15 of the rain hours of a
--   15-day month and leached that much more for the same crop cycle. Below 15 days the
--   short-month fill (#740) already tops up the sky; from 15 days up it is off. So on
--   months longer than 15 days the leach time is also multiplied by 15 / daysPerPeriod.
--   Driven through the real onEnvironmentUpdate; the year rows use the real fill weight
--   and climate table with the base maps' rain table (mapUS config/environment.xml).
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua
g_server = {}   -- the leach runs on the server only (single player, host, dedicated); a client has g_server nil

local RAIN = SoilConstants.RAIN
local HOUR = 3600000

-- A mission whose time scale the test controls. ts == nil leaves the method off.
local function mission(ts, opts)
  opts = opts or {}
  local env = { currentDay = 1, currentMonotonicDay = 1, daysPerPeriod = opts.dpp,
                weather = { getRainFallScale = function() return opts.rain or 0 end } }
  g_currentMission = { time = 1000, environment = env, missionInfo = { timeScale = opts.infoTs } }
  if ts ~= nil then
    g_currentMission.getEffectiveTimeScale = function(_self)
      if opts.throws then error("boom") end
      return ts
    end
  end
  if opts.moisture then
    g_currentMission.cropStressManager = {
      getMoisture = function(_self, _fid) return opts.moisture end,
      getIrrigationRate = function(_self, _fid) return 0 end,
    }
  end
  return env
end

local function sys()
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.settings = { enabled = true, rainEffects = true, weatherSource = 1 }
  s.vmAvailable = function() return false end
  s.activeFieldIds = { [1] = true }
  s.fieldData = { [1] = { nitrogen = 80, potassium = 80, phosphorus = 80, pH = 6.5, organicMatter = 3 } }
  s._rainWasFilled = false
  s.lastUpdateDay = 1       -- same day: no daily pass
  return s
end

-- The per-call N amount for `ms` of leach time at rain scale `rs` (no SCS, tuning 1.0).
local function oldN(ms, rs)
  return ms * RAIN.LEACH_BASE_FACTOR * rs * RAIN.NITROGEN_MULTIPLIER
end

-- N lost when `realMs` real ms of frames of `frameMs` run through onEnvironmentUpdate.
local function runFrames(s, env, realMs, frameMs)
  local n = math.floor(realMs / frameMs + 0.5)
  for _ = 1, n do s:onEnvironmentUpdate(env, frameMs) end
  return 80 - s.fieldData[1].nitrogen
end

local function factor(ts, opts) mission(ts, opts); return (sys():_leachTimeFactor()) end

-- ── A. the constant ──
T.eq("A1 a month longer than 15 days is scaled", RAIN.LEACH_FULL_DAYS_PER_MONTH, 15)
T.eq("A2 the month limit is where the short-month fill stops",
     RAIN.LEACH_FULL_DAYS_PER_MONTH, SoilConstants.SHORT_MONTH_FILL.SAMPLING_REFERENCE)

-- ── B. the factor ──
for _, dpp in ipairs({ 1, 2, 3, 5, 10, 14, 15 }) do
  T.near(string.format("B1 %d days per month: no month scaling", dpp), factor(30, { dpp = dpp }), 1, 1e-12)
end
T.near("B2 16 days per month: 15/16", factor(30, { dpp = 16 }), 15 / 16, 1e-12)
T.near("B3 28 days per month: 15/28", factor(30, { dpp = 28 }), 15 / 28, 1e-12)
T.near("B4 28 days per month at 120x: 4 x 15/28", factor(120, { dpp = 28 }), 4 * 15 / 28, 1e-12)
T.near("B5 no time scale known on a 28-day month: 15/28", factor(nil, { dpp = 28 }), 15 / 28, 1e-12)
T.eq("B6 days per month 0: no month scaling", factor(30, { dpp = 0 }), 1)
T.eq("B7 days per month NaN: no month scaling", factor(30, { dpp = 0 / 0 }), 1)
T.eq("B8 days per month infinite: no month scaling (never a zero leach)", factor(30, { dpp = math.huge }), 1)
T.eq("B9 days per month negative: no month scaling", factor(30, { dpp = -3 }), 1)
T.eq("B10 days per month not a number: no month scaling", factor(30, { dpp = "28" }), 1)
T.eq("B11 days per month unknown: no month scaling", factor(30), 1)

-- ── C. through onEnvironmentUpdate ──
local function hour(dpp, opts)
  opts.dpp = dpp
  local env = mission(120, opts)
  local s = sys()
  for _ = 1, 1000 do s:onEnvironmentUpdate(env, HOUR / 120 / 1000) end
  return s.fieldData[1]
end
do
  local a, b = hour(15, { rain = 0.5 }), hour(28, { rain = 0.5 })
  T.ok("C0 not vacuous", 80 - a.nitrogen > 0.01)
  T.near("C1 rain N: a game hour at 28 days leaches 15/28", 80 - b.nitrogen, (80 - a.nitrogen) * 15 / 28, 1e-9)
  T.near("C2 potassium takes the month factor", 80 - b.potassium, (80 - a.potassium) * 15 / 28, 1e-9)
  T.near("C3 phosphorus takes the month factor", 80 - b.phosphorus, (80 - a.phosphorus) * 15 / 28, 1e-9)
  T.near("C4 pH takes the month factor", 6.5 - b.pH, (6.5 - a.pH) * 15 / 28, 1e-9)
  T.near("C5 a month of the same weather costs the same N at 15 and 28 days", (80 - b.nitrogen) * 28, (80 - a.nitrogen) * 15, 1e-8)
  local i15, i28 = hour(15, { moisture = 0.95 }), hour(28, { moisture = 0.95 })
  T.ok("C6 irrigation not vacuous", 80 - i15.nitrogen > 0.0001)
  T.near("C7 irrigation pass: a game hour at 28 days leaches 15/28", 80 - i28.nitrogen, (80 - i15.nitrogen) * 15 / 28, 1e-9)
end

-- The game-hour trigger counts game time, not leach time: on a 28-day month sleep
-- still reads the moisture about once per game hour.
do
  local env = mission(5000, { moisture = 0.95, dpp = 28 })
  local s = sys()
  local passes = 0
  local orig = s.applyRainEffects
  s.applyRainEffects = function(self, ...) passes = passes + 1; return orig(self, ...) end
  for _ = 1, math.floor(19 * HOUR / 5000 / 16 + 0.5) do s:onEnvironmentUpdate(env, 16) end
  T.ok("C8 28 days per month, sleep over 19 game hours: 18 to 19 passes", passes >= 18 and passes <= 19, "passes=" .. passes)
end

-- ── H. a year of rain on the Normal climate, by days per month ──
do
  -- Base maps: rainScale-hours per game day and share of time with rain, spring to winter.
  local REAL    = { 1.40, 1.24, 1.08, 0 }
  local WETFRAC = { 0.073, 0.065, 0.055, 0 }
  local normal = SoilConstants.CLIMATE_PRECIP[3]
  local expect = { { 1, 2.9 }, { 2, 5.0 }, { 3, 6.4 }, { 5, 7.7 }, { 7, 7.8 }, { 10, 7.1 }, { 15, 8.0 }, { 28, 8.0 } }
  for _, row in ipairs(expect) do
    local dpm = row[1]
    mission(30, { dpp = dpm })
    local s = sys()
    local rsHours = 0
    for season = 1, 4 do
      local fill = (1 - WETFRAC[season]) * s:_fillWeight(dpm) * normal.PROB[season] * 24 * normal.INTENSITY
      rsHours = rsHours + 3 * dpm * (REAL[season] + fill)
    end
    local factor = s:_leachTimeFactor()
    -- One rainScale-hour is HOUR / 30 real ms at the 30x this mission runs.
    s:applyRainEffects(rsHours * HOUR / 30 * factor, 1)
    T.near(string.format("H %d days per month: a Normal year leaches about %.1f N points", dpm, row[2]), 80 - s.fieldData[1].nitrogen, row[2], 0.1)
  end
end

g_currentMission = nil
