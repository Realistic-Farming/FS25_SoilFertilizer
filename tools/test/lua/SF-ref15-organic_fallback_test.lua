-- SF-ref15-organic_fallback_test.lua
-- The suite's reference month is 15 days (Time Guard issue #11, decided 2026-12-10).
-- The organic transition term is TRANSITION_YEARS * 12 * days-per-month. When Time Guard
-- gives no usable days-per-month, the fallback month is the reference month: 15 days.
-- These rows go through the real entry, OrganicCertification:getTransitionDays, and
-- through getFieldOrganicState, which reports the same threshold.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/OrganicCertification.lua

g_SoilFertilityManager = { settings = { difficulty = 2 } }
g_currentMission = { environment = { currentMonotonicDay = 10 } }
g_timeGuard = nil

local function org()
  return setmetatable({}, { __index = OrganicCertification })
end
local function withTG(tg)
  g_currentMission.timeGuard = tg
end
local o = org()

-- 1. Time Guard absent: 15-day month for each difficulty (2y, 3y, 5y).
withTG(nil)
for diff, days in pairs({ [1] = 360, [2] = 540, [3] = 900 }) do
  g_SoilFertilityManager.settings.difficulty = diff
  T.eq("absent TG, difficulty " .. diff .. " = " .. days .. " days", o:getTransitionDays(), days)
end
g_SoilFertilityManager.settings.difficulty = 2

-- 2. Time Guard present but no usable days-per-month: same fallback.
withTG({ getContext = function() return {} end })
T.eq("ctx without daysPerPeriod -> 540", o:getTransitionDays(), 540)
withTG({ getContext = function() return { daysPerPeriod = 0 } end })
T.eq("daysPerPeriod 0 -> 540 (no divide, no zero threshold)", o:getTransitionDays(), 540)
withTG({ getContext = function() return { daysPerPeriod = "15" } end })
T.eq("daysPerPeriod as a string -> 540", o:getTransitionDays(), 540)
withTG({ getContext = function() error("boom") end })
T.eq("getContext raising -> 540", o:getTransitionDays(), 540)
withTG({})
T.eq("TG table without getContext -> 540", o:getTransitionDays(), 540)

-- 3. Time Guard present and usable: the player's own days-per-month, unchanged by this fix.
for _, dpm in ipairs({ 1, 3, 15, 28 }) do
  withTG({ getContext = function() return { daysPerPeriod = dpm } end })
  T.eq("TG at " .. dpm .. " days per month -> " .. (36 * dpm), o:getTransitionDays(), 36 * dpm)
end

-- 4. The state machine reports the same threshold (fixture as in organic_transition_timeguard_test).
withTG(nil)
do
  local cert = setmetatable({}, { __index = OrganicCertification })
  cert.soilSystem = {
    fieldData = { [1] = { organic = { state = SoilConstants.ORGANIC.STATE_TRANSITION, startDay = 0 } } },
  }
  cert.getCurrentDay = function() return 500 end
  cert.getDifficulty = function() return 2 end
  cert.ensureState = function() end
  local st = cert:getFieldOrganicState(1)
  T.eq("transitionDaysNeeded = 540 without Time Guard", st.transitionDaysNeeded, 540)
end

T.summary()
