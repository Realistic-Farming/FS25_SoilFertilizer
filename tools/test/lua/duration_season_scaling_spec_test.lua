-- duration_season_scaling_spec_test.lua - SF-31 / #740
--
-- A chemical's protection is an in-game-day count written against the suite's
-- reference month (REFERENCE_DPP = 15 days per month; it was 3 before Time Guard #11). On a short 1-day-month
-- save an absolute 35-day fungicide covers ~3 game years (the #639/#740 bug), so
-- the application sites pass the count through SoilDuration.seasonScaled():
--
--     effectiveDays = max(1, round(baseDays * daysPerPeriod / REFERENCE_DPP))
--
-- daysPerPeriod comes from Time Guard's context; Time Guard absent means the
-- absolute count (today's behaviour). This test locks the mechanism and its two
-- deliberate exclusions (organic transition + fallow), so a tuning drift fails a
-- line rather than silently re-breaking short-calendar balance.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/utils/DurationScaling.lua

local scaled = SoilDuration.scaledDays
local REF = SoilConstants.DURATION.REFERENCE_DPP

-- ── 1. The reference constant is the suite's reference month ─────────────────
T.eq("REFERENCE_DPP is 15 (Time Guard #11, 2026-12-10)", REF, 15)

-- ── 2. Reference-identity: a save at REFERENCE_DPP plays the written count ────
-- The counts are the old 35/14/30 multiplied by 5 (15 / 3).
T.eq("fungicide 175 unchanged at the reference season", scaled(175, 15), 175)
T.eq("herbicide 70 unchanged at the reference season", scaled(70, 15), 70)
T.eq("insecticide 150 unchanged at the reference season", scaled(150, 15), 150)

-- ── 3. The 12-day-year table (daysPerPeriod = 1) ─────────────────────────────
-- round(175/15)=12, round(70/15)=5, round(150/15)=10: the same as before the move
T.eq("fungicide 175 -> 12 days at 1 day/month", scaled(175, 1), 12)
T.eq("herbicide 70 -> 5 days at 1 day/month", scaled(70, 1), 5)
T.eq("insecticide 150 -> 10 days at 1 day/month", scaled(150, 1), 10)

-- ── 4. Long-year growth (daysPerPeriod = 30) ─────────────────────────────────
T.eq("fungicide 175 -> 350 days at 30 days/month", scaled(175, 30), 350)

-- ── 5. The floor: never below one day ────────────────────────────────────────
T.eq("a 1-day base floors to 1 on a short save (round 0.07 -> 0 -> 1)", scaled(1, 1), 1)
T.eq("a 7-day base rounds to 0 then floors to 1 on a 1-day save", scaled(7, 1), 1)

-- ── 6. Degrade: Time Guard absent (daysPerPeriod nil) = the old absolute count ─
T.eq("nil daysPerPeriod plays fungicide as the old 35", scaled(175, nil), 35)
T.eq("nil daysPerPeriod plays herbicide as the old 14", scaled(70, nil), 14)
T.eq("nil daysPerPeriod plays insecticide as the old 30", scaled(150, nil), 30)

-- ── 7. Same-fraction-of-any-year property ────────────────────────────────────
-- Doubling the season length doubles the cover; the ratio to the calendar holds.
T.eq("2x reference season doubles fungicide cover", scaled(175, 30), 350)
T.eq("2x reference season doubles insecticide cover", scaled(150, 30), 300)

-- ── 8. Exclusions: these are already season-honest and must NOT scale here ────
-- The organic transition normalises to YEARS via Time Guard at its own site;
-- the fallow threshold is multiplied by daysPerMonth at its read site. If either
-- ever gets wrapped in seasonScaled() it double-scales. We assert the raw
-- constants stay put as a drift tripwire.
T.eq("organic TRANSITION_YEARS untouched (excluded)", SoilConstants.ORGANIC.TRANSITION_YEARS[2], 3)
T.eq("fallow threshold untouched (excluded, scaled by daysPerMonth at its site)", SoilConstants.TIMING.FALLOW_THRESHOLD, 7)

-- ── 9. The Time Guard read wrapper (mocked mission) ──────────────────────────
local savedMission = g_currentMission

g_currentMission = nil
T.eq("getDaysPerPeriod is nil with no Time Guard", SoilDuration.getDaysPerPeriod(), nil)
T.eq("seasonScaled degrades to the old absolute 35 with no Time Guard", SoilDuration.seasonScaled(175), 35)

g_currentMission = { timeGuard = { getContext = function() return { daysPerPeriod = 1 } end } }
T.eq("getDaysPerPeriod reads Time Guard's context", SoilDuration.getDaysPerPeriod(), 1)
T.eq("seasonScaled scales fungicide 175 -> 12 at 1 day/month via Time Guard", SoilDuration.seasonScaled(175), 12)

g_currentMission = savedMission
