-- SF-WG12-material_wetness_day_read_test.lua - material wetness reads the real day, not the filled slot.
--
-- Weather Guard #12 (option B) added getForecastDayRain, and #13 (option E) decided: a per-day
-- reader reads the real forecast with no climate fill; only per-season totals keep the fill
-- through getEffectiveRain. Material wetness is a per-day reader. Before this change it asked
-- getEffectiveRain(0) when the day turned over, and that answer is wrong two ways:
--   * the dry-slot read: at 00:00 the one-moment forecast can be dry while the day has a shower
--     at 06:00, so the day's rain was missed;
--   * the fill: on a day the forecast shows dry, getEffectiveRain adds climate rain (one day per
--     month), so the hay was wetted by rain the forecast never showed.
--
-- ENTRY POINT: the real MaterialWetness armed by its real arm(), driven by the Time Guard accrual
-- that SoilMaterialDownBridge.registerConditionAccrual registers (the production caller). The
-- fixture supplies the world only: a Weather Guard whose reads are scripted, a Time Guard that
-- records the registration, and one active field whose polygon the value map records the dose on.
--
--!load: src/utils/Logger.lua, src/maps/SoilValueMaps.lua, src/MaterialWetness.lua, src/integrations/SoilMaterialDownBridge.lua

SoilLogger.info = function() end; SoilLogger.debug = function() end; SoilLogger.warning = function() end
g_server = {}

local SKY = { humidity = 0.6, temperature = 15, cloudCoverage = 0.3 }
local POLY = { {x=0,z=0}, {x=10,z=0}, {x=10,z=10}, {x=0,z=10} }

-- opts: day (value of getForecastDayRain, or "absent" / "throws"), effective (getEffectiveRain value)
local calls
local function weather(opts)
  local wg = {
    getCurrentSky = function() return SKY end,
    getEffectiveRain = function(_, d) calls.effective = calls.effective + 1; calls.effectiveArg = d
      return opts.effective or { rainScale = 0, isRaining = false } end,
    getClimate = function() return { meanTemp = 12, rainDayFraction = 0.2 } end,
  }
  if opts.day ~= "absent" then
    wg.getForecastDayRain = function(_, d)
      calls.day = calls.day + 1; calls.dayArg = d
      if opts.day == "throws" then error("boom") end
      return opts.day
    end
  end
  return wg
end

local registered
local function world(today, wg)
  calls = { day = 0, effective = 0 }
  registered = {}
  g_currentMission = {
    environment = { currentSeason = 2, currentMonotonicDay = today, daysPerPeriod = 3 },
    weatherGuard = wg,
    timeGuard = { registerAccrual = function(_, id, spec) registered[id] = spec; return true end,
                  unregisterAccrual = function() end },
  }
end

local function armed()
  local mw = MaterialWetness.new()
  local doses = {}
  local vm = { available = true, getLayerEntry = function() return {} end,
               applyRawDeltaToPolygonBand = function(_, key, verts, delta) doses[#doses + 1] = delta; return 0 end }
  local down = { isArmed = function() return true end,
                 enumerateActiveFields = function(_, fn) fn(1) end,
                 onAgeTick = function(self, ctx) self.ageAppliedThroughDay = ctx.monotonicDay end }
  T.ok("world: the real arm() arms the owner", mw:arm(vm, down, {}) == true)
  mw.wettableVerts = function() return POLY end
  mw.fieldVerts = function() return POLY end
  mw:deserialize({ appliedThroughDay = (g_currentMission.environment.currentMonotonicDay or 1) - 1 })
  SoilMaterialDownBridge.registerConditionAccrual(mw)
  return mw, doses
end
local function settle(day)
  registered[SoilMaterialDownBridge.ACCRUAL_CONDITION].onSettle({ monotonicDay = day, boundariesCrossed = 1 })
end
-- the wet pass's own doses are the positive ones (the dry pass subtracts)
local function wetDoses(doses)
  local t = {}
  for _, d in ipairs(doses) do if d > 0 then t[#t + 1] = d end end
  return t
end

-- =====================================================================
-- A. THE FILL: the forecast shows a dry day, getEffectiveRain adds climate rain
-- =====================================================================
do
  world(101, weather({ day = { rainScale = 0, rainHours = 0, coveredHours = 24 },
                       effective = { rainScale = 0.5, isRaining = true, source = "climate", rainWasFilled = true } }))
  local mw, doses = armed()
  settle(101)
  T.eq("A1 a forecast-dry day with a filled getEffectiveRain brings NO water", mw.waterRecord[101].water, false)
  T.eq("A2 no wet dose reached the value map", #wetDoses(doses), 0)
  T.eq("A3 the day read is asked about today (0)", calls.dayArg, 0)
  T.eq("A4 and the filled read is not asked at all", calls.effective, 0)
end

-- =====================================================================
-- B. THE DRY SLOT: at the day change the one-moment read is dry, the day has a shower
-- =====================================================================
do
  world(101, weather({ day = { rainScale = 0.45, rainHours = 3, coveredHours = 24 },
                       effective = { rainScale = 0, isRaining = false, source = "real", rainWasFilled = false } }))
  local mw, doses = armed()
  settle(101)
  T.eq("B1 a day with a 3-hour shower brings water", mw.waterRecord[101].water, true)
  T.eq("B2 and the source is rain", mw.waterRecord[101].source, "rain")
  local w = wetDoses(doses)
  T.eq("B3 one wet dose on the one active field", #w, 1)
  T.eq("B4 sized by the day's rain scale (0.45), not by the dry slot",
    w[1], MaterialWetness.pointsToRawDelta(MaterialWetness.RAIN_SETBACK_PER_DAY * 0.45))
end

-- =====================================================================
-- C. THE RAIN THRESHOLD AND THE SCALE
-- =====================================================================
do
  world(101, weather({ day = { rainScale = 0.08, rainHours = 0, coveredHours = 24 } }))
  local mw = armed()
  settle(101)
  T.eq("C1 a scale below Weather Guard's rain threshold (rainHours 0) is a dry day", mw.waterRecord[101].water, false)

  world(101, weather({ day = { rainScale = 1.7, rainHours = 5, coveredHours = 24 } }))
  local mw2, doses2 = armed()
  settle(101)
  T.eq("C2 a scale above 1 wets, clamped like any rain", mw2.waterRecord[101].water, true)
  T.eq("C3 clamped dose equals the full-day setback", wetDoses(doses2)[1],
    MaterialWetness.pointsToRawDelta(MaterialWetness.RAIN_SETBACK_PER_DAY))

  world(101, weather({ day = { rainScale = 0.45, rainHours = 3, coveredHours = 6 } }))
  local mw3 = armed()
  settle(101)
  T.eq("C4 a partly covered day still counts the rain it does cover", mw3.waterRecord[101].water, true)

  world(101, weather({ day = { rainScale = 0.3, rainHours = 0.5, coveredHours = 24 } }))
  local mw4 = armed()
  settle(101)
  T.eq("C5 a half-hour shower is rain (any rain hour counts)", mw4.waterRecord[101].water, true)
end

-- =====================================================================
-- D. NIL AND BAD READS: no known rain, and the fill is not a second opinion
-- =====================================================================
do
  local rainy = { rainScale = 0.5, isRaining = true, source = "climate", rainWasFilled = true }
  world(101, weather({ day = nil, effective = rainy }))
  local mw = armed()
  settle(101)
  T.eq("D1 a nil day read is a dry day, not a call to getEffectiveRain", mw.waterRecord[101].water, false)
  T.eq("D2 getEffectiveRain was not consulted", calls.effective, 0)

  world(101, weather({ day = "throws", effective = rainy }))
  local mw2 = armed()
  settle(101)
  T.eq("D3 a day read that errors is a dry day and does not break the settle", mw2.waterRecord[101].water, false)

  world(101, weather({ day = { rainScale = "x", rainHours = 3, coveredHours = 24 } }))
  local mw4 = armed()
  settle(101)
  T.eq("D4 an unreadable rain scale is a dry day", mw4.waterRecord[101].water, false)

  world(101, weather({ day = { rainScale = 0.4, rainHours = nil, coveredHours = 24 } }))
  local mw5 = armed()
  settle(101)
  T.eq("D5 an unreadable rainHours is a dry day", mw5.waterRecord[101].water, false)

  world(101, weather({ day = { rainScale = 0.4, rainHours = 3, coveredHours = 24 } }))
  T.eq("D6 the sky read is unchanged: a settle on a live sky is not climate-derived",
    (function() local m = armed(); settle(101); return m.waterRecord[101].derived end)(), false)
end

-- =====================================================================
-- E. NO DAY READS (an older Weather Guard): today's read, as before
-- =====================================================================
do
  world(101, weather({ day = "absent", effective = { rainScale = 0.5, isRaining = true, source = "climate", rainWasFilled = true } }))
  local mw = armed()
  settle(101)
  T.eq("E1 without day reads the old getEffectiveRain(0) read is used", mw.waterRecord[101].water, true)
  T.eq("E2 asked about today", calls.effectiveArg, 0)

  world(101, weather({ day = "absent" }))
  local mw2 = armed()
  settle(101)
  T.eq("E3 and a dry answer there is a dry day", mw2.waterRecord[101].water, false)

  world(101, nil)
  local mw3 = armed()
  T.eq("E4 no Weather Guard at all: no rain read", mw3:readRainToday(), nil)
  settle(101)
  T.eq("E5 and the day HOLDS (cursor stays)", mw3.appliedThroughDay, 100)

  world(101, { getCurrentSky = function() return SKY end })
  T.eq("E6 a Weather Guard with neither rain read: no rain read", MaterialWetness.new():readRainToday(), nil)
end

-- =====================================================================
-- F. A CATCH-UP: only today reads the day; skipped days stay on the climate
-- =====================================================================
do
  world(103, weather({ day = { rainScale = 0.45, rainHours = 3, coveredHours = 24 } }))
  local mw = armed()
  mw:deserialize({ appliedThroughDay = 100 })
  registered[SoilMaterialDownBridge.ACCRUAL_CONDITION].onSettle({ monotonicDay = 103, boundariesCrossed = 3 })
  T.eq("F1 the day read is asked once, for today", calls.day, 1)
  T.eq("F2 skipped days are climate-derived", mw.waterRecord[101].derived, true)
  T.eq("F3 today settles on the real day", mw.waterRecord[103].derived == false and mw.waterRecord[103].water, true)
end
