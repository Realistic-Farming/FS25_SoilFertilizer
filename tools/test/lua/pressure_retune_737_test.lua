-- pressure_retune_737_test.lua - issue #737, option D as ruled by Design and
-- derived as a ratio pass.
--
-- The defect: pest and disease could never reach their own first effect tier.
-- Pest grows A pts/year and a harvest resets it to fraction f, so the pre-harvest
-- steady state is the geometric limit
--
--     P = A / (1 - f)
--
-- At A = 8.52 (the low-tier seasonal sum) and f = 0.30 that is 12.2, against a
-- first costing tier of 20. Unreachable at any save length. Disease was suppressed
-- separately by a plough reset worth ~6 years and by a dry branch that REPLACED
-- growth instead of damping it.
--
-- This test locks the three constants that were changed and the arithmetic that
-- justifies them, so a future tuning drift fails a line rather than silently
-- re-breaking the feature. The pest growth arithmetic of section 1 was replaced by the
-- in-season pest model (SF-A3 pest growth); the pest harvest reset of option D stays (section 2).
--
--!load: src/utils/Logger.lua, src/config/Constants.lua

local pp = SoilConstants.PEST_PRESSURE
local dp = SoilConstants.DISEASE_PRESSURE

-- ── 1. Pest: the #737 growth arithmetic is replaced (SF-A3 pest growth) ─────────
-- The tier rates and season multipliers that gave A = 8.52 points a year are gone. Pest
-- growth is now an in-season model under a living host (SoilConstants.PEST_GROWTH); its
-- rows are SF-A3-pest_growth_model_spec_test.lua (G1 to G5) and the six-year runs of
-- SF-A3-pest_growth_longrun_spec_test.lua (G12).
T.ok("the #737 pest tier growth constants are gone", pp.GROWTH_RATE_LOW == nil and pp.SEASONAL_SPRING == nil
     and pp.RAIN_BONUS == nil and pp.YIELD_PENALTY_MID == nil)
T.ok("the in-season pest model replaced them (20 is the economic threshold)",
     SoilConstants.PEST_GROWTH ~= nil and SoilConstants.PEST_GROWTH.ET == pp.LOW)

-- ── 2. The harvest reset stays (development #1221, kept by SF-A3) ───────────
T.near("pest harvest reset is still 0.60", pp.HARVEST_RESET_FRACTION, 0.60, 0.0001)
-- The steady-state arithmetic of option D (P = A / (1 - f), A the tier growth per year)
-- belonged to the #737 tier growth that the in-season pest model replaced (section 1),
-- so only the reset fraction and its dispersal are locked here.

-- A harvest must remain a meaningful dispersal, not a no-op.
T.ok("a harvest still disperses at least a third", (1.0 - pp.HARVEST_RESET_FRACTION) >= 0.33)

-- ── 3. Plough disease relief is a reset, not an erase ────────────────────────
-- Disease accrues ~6.8 pts/year, so 40 cleared roughly six years in one pass.
local diseaseYearly = dp.GROWTH_RATE_LOW * 3 * (dp.SEASONAL_SPRING + dp.SEASONAL_SUMMER
                                              + dp.SEASONAL_FALL   + dp.SEASONAL_WINTER)
T.near("disease gains ~6.8 pts/year before rain", diseaseYearly, 6.84, 0.05)
T.near("plough disease relief is now 18", SoilConstants.PLOWING.DISEASE_PRESSURE_REDUCTION, 18, 0.0001)
local yearsCleared = SoilConstants.PLOWING.DISEASE_PRESSURE_REDUCTION / diseaseYearly
T.ok("a plough now clears about 2.6 years, not six", yearsCleared > 2.0 and yearsCleared < 3.2)

-- STRICT physical ordering by how much infected residue each implement buries.
-- The #737 ruling first cited "the cultivator's 10"; 10 is actually STRIP-TILL's
-- disease figure (it leaves residue on the surface) and the cultivator's is 15.
-- Locked as strict > at both seams so neither end can drift into equality again.
local plough     = SoilConstants.PLOWING.DISEASE_PRESSURE_REDUCTION
local cultivator = SoilConstants.CULTIVATION.DISEASE_PRESSURE_REDUCTION
local stripTill  = SoilConstants.STRIP_TILL.DISEASE_PRESSURE_REDUCTION
T.ok("a plough buries strictly more infected residue than a cultivator", plough > cultivator)
T.ok("a cultivator buries strictly more than a strip-till pass", cultivator > stripTill)
T.near("strip-till disease relief is 10 (the figure the ruling first cited)", stripTill, 10, 0.0001)

-- ── 4. A dry spell damps growth, it no longer replaces it ────────────────────
T.near("dry-day growth is 40% of the wet base rate", dp.DRY_GROWTH_MULT, 0.40, 0.0001)
T.ok("a dry day still GROWS disease rather than losing it", dp.DRY_GROWTH_MULT > 0)
T.ok("but grows it more slowly than a wet day", dp.DRY_GROWTH_MULT < 1.0)

-- Decay now waits for a genuine drought at a strictly higher threshold, so there
-- is always a damped band between "dry" and "drought".
T.ok("the drought threshold is strictly above the dry threshold", dp.DROUGHT_THRESHOLD_MULT > 1.0)
for climate = 1, 4 do
  local cm = SoilConstants.DISEASE_CLIMATE_MOISTURE[climate]
  local dry     = cm.dryThreshold
  local drought = dry * dp.DROUGHT_THRESHOLD_MULT
  T.ok("climate " .. climate .. " keeps a damped band before decay", drought > dry)
end

-- Climate scaling survives the change: a wet map still tolerates far longer dry
-- spells before anything decays than an arid one.
local aridDrought = SoilConstants.DISEASE_CLIMATE_MOISTURE[1].dryThreshold * dp.DROUGHT_THRESHOLD_MULT
local wetDrought  = SoilConstants.DISEASE_CLIMATE_MOISTURE[4].dryThreshold * dp.DROUGHT_THRESHOLD_MULT
T.ok("wet climates still resist drought decay far longer than arid", wetDrought > aridDrought * 3)

T.summary()
