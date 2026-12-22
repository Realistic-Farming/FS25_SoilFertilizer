-- =========================================================
-- DurationScaling.lua - season-scaled durations (SF-31 / #740)
-- =========================================================
-- A day of chemical protection should feel the same length relative to the
-- farming calendar on any save. A fungicide written as 175 days of the reference
-- month (15 days per month) covers 175 days at that season length, and
-- proportionally fewer on a short 1-day-month save (where 175 absolute days is
-- ~15 game years, the #639/#740 problem).
--
-- MECHANISM (Arissani's ruling; the reference constant):
--     effectiveDays = max(1, round(baseDays * daysPerPeriod / REFERENCE_DPP))
-- REFERENCE_DPP is the suite's reference month (15 days, Time Guard #11), read
-- from Time Guard (TimeGuard.REFERENCE_DAYS_PER_PERIOD) with 15 as the fallback.
--
-- Season length is read from TIME GUARD'S CONTEXT, the suite's single
-- days-per-period authority (a locked ecosystem rule: never query the calendar
-- privately). When Time Guard is absent the duration DEGRADES to the count at
-- DURATION.ABSENT_DPP (3) days per month, i.e. 35/14/30/7: what the mod played
-- before the reference moved from 3 to 15 days.
--
-- ONLY the absolute chemical day-counts scale here (fungicide, herbicide,
-- insecticide). The organic transition (TRANSITION_YEARS, year-normalised via
-- Time Guard at OrganicCertification:getTransitionDays) and the fallow
-- threshold are ALREADY season-honest at their read sites and must NOT pass
-- through this, or they double-scale.
-- =========================================================

SoilDuration = SoilDuration or {}

--- Days-per-period from Time Guard's context, or nil when Time Guard is absent.
-- Reads the suite's single season-length authority; never queries the calendar
-- directly. Returns nil (not a default) so callers degrade to the absolute count.
function SoilDuration.getDaysPerPeriod()
    local tg = (g_currentMission ~= nil and g_currentMission.timeGuard) or g_timeGuard
    if tg == nil or type(tg.getContext) ~= "function" then
        return nil
    end
    local ok, ctx = pcall(function() return tg:getContext() end)
    if not ok or type(ctx) ~= "table" then
        return nil
    end
    local dpp = ctx.daysPerPeriod
    if type(dpp) ~= "number" or dpp < 1 then
        return nil
    end
    return dpp
end

--- The suite's reference month length in days. Reads Time Guard's own constant
-- (TimeGuard.REFERENCE_DAYS_PER_PERIOD, reached through the instance) so a later move
-- of the suite reference needs no change here. Falls back to DURATION.REFERENCE_DPP
-- (15) when Time Guard is absent, or gives anything but a number of at least 1.
function SoilDuration.getReferenceDays()
    local fallback = (SoilConstants and SoilConstants.DURATION and SoilConstants.DURATION.REFERENCE_DPP) or 15
    local tg = (g_currentMission ~= nil and g_currentMission.timeGuard) or g_timeGuard
    if tg == nil then
        return fallback
    end
    local ok, ref = pcall(function() return tg.REFERENCE_DAYS_PER_PERIOD end)
    if not ok or type(ref) ~= "number" or ref < 1 or ref ~= ref or ref == math.huge then
        return fallback
    end
    return ref
end

--- Pure season-scaling. `daysPerPeriod == nil` (Time Guard absent) plays the count at
-- DURATION.ABSENT_DPP days per month. `referenceDays` defaults to DURATION.REFERENCE_DPP.
-- Kept free of globals (beyond the DURATION constants) so it is unit-testable.
function SoilDuration.scaledDays(baseDays, daysPerPeriod, referenceDays)
    if type(baseDays) ~= "number" then
        return baseDays
    end
    local D = SoilConstants and SoilConstants.DURATION
    if daysPerPeriod == nil then
        daysPerPeriod = (D and D.ABSENT_DPP) or 3   -- Time Guard absent: as before the move
    end
    local ref = referenceDays or (D and D.REFERENCE_DPP) or 15
    if ref < 1 then ref = 1 end
    local scaled = math.floor(baseDays * daysPerPeriod / ref + 0.5)   -- round half up
    if scaled < 1 then scaled = 1 end      -- floor: never below one day
    return scaled
end

--- Read Time Guard and season-scale a base duration in one call.
function SoilDuration.seasonScaled(baseDays)
    return SoilDuration.scaledDays(baseDays, SoilDuration.getDaysPerPeriod(), SoilDuration.getReferenceDays())
end
