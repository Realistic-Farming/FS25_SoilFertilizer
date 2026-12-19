-- SF-ref15-duration_reference_test.lua
-- The suite's reference month is 15 days (Time Guard issue #11, decided 2026-12-10).
-- Soil's chemical durations were written against a 3-day reference (REFERENCE_DPP = 3).
-- They now take the reference from Time Guard (TimeGuard.REFERENCE_DAYS_PER_PERIOD), with
-- 15 as the fallback, and the shipped counts are written in reference-month days (x5), so a
-- save plays the same on every days-per-month setting. These rows go through the real
-- entry, SoilDuration.seasonScaled, with the shipped constants.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/utils/DurationScaling.lua

local C = SoilConstants
local function tgWith(dpp, ref)
  return { REFERENCE_DAYS_PER_PERIOD = ref, getContext = function() return { daysPerPeriod = dpp } end }
end
local function setTG(tg) g_currentMission = { timeGuard = tg }; g_timeGuard = nil end

local fung = C.DISEASE_PRESSURE.FUNGICIDE_DURATION_DAYS
local herb = C.WEED_PRESSURE.HERBICIDE_DURATION_DAYS
local insc = C.PEST_PRESSURE.INSECTICIDE_DURATION_DAYS
local hor  = C.DRILLING.ESTABLISHMENT_HORIZON_DAYS

-- 1. The shipped constants are the old counts x (15 / 3).
T.eq("REFERENCE_DPP", C.DURATION.REFERENCE_DPP, 15)
T.eq("fungicide count", fung, 175)
T.eq("herbicide count", herb, 70)
T.eq("insecticide count", insc, 150)
T.eq("drilling horizon", hor, 35)

-- 2. What the player gets per days-per-month, with Time Guard at 15. Old rule: round(old * dpp / 3).
local function old(b, dpp) return math.max(1, math.floor(b * dpp / 3 + 0.5)) end
for _, dpp in ipairs({ 1, 3, 15, 28 }) do
  setTG(tgWith(dpp, 15))
  T.eq("fungicide at " .. dpp .. " d/month same as before", SoilDuration.seasonScaled(fung), old(35, dpp))
  T.eq("herbicide at " .. dpp .. " d/month same as before", SoilDuration.seasonScaled(herb), old(14, dpp))
  T.eq("insecticide at " .. dpp .. " d/month same as before", SoilDuration.seasonScaled(insc), old(30, dpp))
  T.eq("drilling horizon at " .. dpp .. " d/month same as before", SoilDuration.seasonScaled(hor), old(7, dpp))
end
setTG(tgWith(3, 15));  T.eq("fungicide 35 d at a 3 day month", SoilDuration.seasonScaled(fung), 35)
setTG(tgWith(15, 15)); T.eq("fungicide 175 d at a 15 day month", SoilDuration.seasonScaled(fung), 175)
setTG(tgWith(28, 15)); T.eq("fungicide 327 d at a 28 day month", SoilDuration.seasonScaled(fung), 327)
setTG(tgWith(1, 15));  T.eq("fungicide 12 d at a 1 day month", SoilDuration.seasonScaled(fung), 12)

-- 3. The reference comes from Time Guard when it gives one.
setTG(tgWith(15, 15)); T.eq("getReferenceDays reads Time Guard (15)", SoilDuration.getReferenceDays(), 15)
setTG(tgWith(15, 20))
T.eq("getReferenceDays follows a Time Guard reference of 20", SoilDuration.getReferenceDays(), 20)
T.eq("durations follow a Time Guard reference of 20 (175*15/20)", SoilDuration.seasonScaled(fung), 131)

-- 4. The fallback is 15 whenever Time Guard gives no usable reference.
g_currentMission = nil; g_timeGuard = nil
T.eq("no Time Guard -> 15", SoilDuration.getReferenceDays(), 15)
for label, ref in pairs({ missing = false, zero = 0, negative = -3, string = "15", nan = 0/0, inf = math.huge }) do
  setTG(tgWith(15, ref ~= false and ref or nil))
  T.eq("unusable reference (" .. label .. ") -> 15", SoilDuration.getReferenceDays(), 15)
end
setTG(7); T.eq("Time Guard that is not a table -> 15", SoilDuration.getReferenceDays(), 15)
g_currentMission = { timeGuard = nil }; g_timeGuard = tgWith(15, 20)
T.eq("global g_timeGuard is read like the mission one", SoilDuration.getReferenceDays(), 20)
g_timeGuard = nil

-- 5. Time Guard absent plays the old absolute counts (35/14/30/7).
g_currentMission = nil
T.eq("absent: fungicide 35", SoilDuration.seasonScaled(fung), 35)
T.eq("absent: herbicide 14", SoilDuration.seasonScaled(herb), 14)
T.eq("absent: insecticide 30", SoilDuration.seasonScaled(insc), 30)
T.eq("absent: drilling horizon 7", SoilDuration.seasonScaled(hor), 7)
-- Time Guard present but its context has no days-per-period: same as absent.
setTG({ REFERENCE_DAYS_PER_PERIOD = 15, getContext = function() return {} end })
T.eq("context without daysPerPeriod: fungicide 35", SoilDuration.seasonScaled(fung), 35)

-- 6. A non-number passes through untouched.
T.eq("nil base is returned as is", SoilDuration.scaledDays(nil, 3), nil)
g_currentMission = nil
T.summary()
