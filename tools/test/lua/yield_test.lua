-- yield_test.lua - the shared field-average yield helper _yieldModifierFromNutrients.
-- Guards the one formula that the harvest path and the soil monitor both read (see the
-- "yield is field-average, monitor mirrors it" project note). Expected values are derived
-- from the constants so tuning changes don't false-fail the test - it checks the formula.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua

local ys     = SoilConstants.YIELD_SENSITIVITY
local thresh = ys.OPTIMAL_THRESHOLD
local scale  = ys.TIERS[ys.DEFAULT_TIER].scale

-- Only the nutrient term active; pressures off so the test is about N/P/K → yield.
local function newSys()
  return setmetatable({
    settings = {
      nutrientCycles  = true,
      weedPressure    = false,
      pestPressure    = false,
      diseasePressure = false,
    },
  }, { __index = SoilFertilitySystem })
end

local UNKNOWN = "zzz_not_a_real_crop"  -- → DEFAULT_TIER via CROP_TIERS fallback

-- Nutrients at/above the optimal threshold → no penalty.
do
  local sys = newSys()
  local m = sys:_yieldModifierFromNutrients({}, UNKNOWN, thresh, thresh, thresh, nil)
  T.near("yield: nutrients at 50 (at or above every default-row threshold) → 1.0 (no penalty)", m, 1.0)
end

-- Partial deficiency → penalty follows min(MAX_PENALTY, avgDef * tierScale).
-- [#1196] Each nutrient's threshold is the crop's own (an unknown crop reads the default
-- row): SoilFertilitySystem.yieldThresholds.
do
  local sys = newSys()
  local th = SoilFertilitySystem.yieldThresholds(UNKNOWN)
  local avgDef = 0.25                           -- 25% short of each threshold
  local expected = 1.0 - math.min(ys.MAX_PENALTY, avgDef * scale)
  local m = sys:_yieldModifierFromNutrients({}, UNKNOWN, th.N * 0.75, th.P * 0.75, th.K * 0.75, nil)
  T.near("yield: 25%-deficient nutrients match the formula", m, expected)
end

-- Fully depleted → penalty saturates at MAX_PENALTY.
do
  local sys = newSys()
  local m = sys:_yieldModifierFromNutrients({}, UNKNOWN, 0, 0, 0, nil)
  T.near("yield: depleted nutrients cap at MAX_PENALTY", m, 1.0 - ys.MAX_PENALTY)
end

-- Grass / non-crop fields are exempt from the nutrient penalty entirely.
do
  local grassName = next(ys.NON_CROP_NAMES)      -- whatever the first non-crop key is
  T.ok("yield: NON_CROP_NAMES is populated", grassName ~= nil)
  local sys = newSys()
  local m = sys:_yieldModifierFromNutrients({}, grassName, 0, 0, 0, nil)
  T.near("yield: grass/non-crop ignores nutrient deficiency", m, 1.0)
end

-- Amendment burn penalty multiplies the modifier (lime/OM on a growing crop).
do
  local sys = newSys()
  local field = { amendBurnPenalty = 0.20 }
  local m = sys:_yieldModifierFromNutrients(field, UNKNOWN, thresh, thresh, thresh, nil)
  T.near("yield: amendment burn penalty multiplies (0.20 → x0.80)", m, 0.80)
end

-- Soil compaction cuts yield even with nutrients fully topped up (#713). This is the
-- exact bug report: high compaction + all nutrients applied was still yielding max.
local cp = SoilConstants.COMPACTION
do
  local sys = newSys()
  sys.settings.compactionEnabled = true
  local m = sys:_yieldModifierFromNutrients({ compaction = 100 }, UNKNOWN, thresh, thresh, thresh, nil)
  T.near("yield: 100% compaction with full nutrients → -YIELD_PENALTY_MAX", m, 1.0 - cp.YIELD_PENALTY_MAX)
end

-- Penalty scales linearly with compaction.
do
  local sys = newSys()
  sys.settings.compactionEnabled = true
  local m = sys:_yieldModifierFromNutrients({ compaction = 50 }, UNKNOWN, thresh, thresh, thresh, nil)
  T.near("yield: 50% compaction is half the max penalty", m, 1.0 - 0.5 * cp.YIELD_PENALTY_MAX)
end

-- Disabling the setting removes the penalty entirely.
do
  local sys = newSys()
  sys.settings.compactionEnabled = false
  local m = sys:_yieldModifierFromNutrients({ compaction = 100 }, UNKNOWN, thresh, thresh, thresh, nil)
  T.near("yield: compaction penalty off when setting disabled", m, 1.0)
end

-- Stray values above MAX_COMPACTION (e.g. the old 105% reading) are capped.
do
  local sys = newSys()
  sys.settings.compactionEnabled = true
  local m = sys:_yieldModifierFromNutrients({ compaction = 150 }, UNKNOWN, thresh, thresh, thresh, nil)
  T.near("yield: compaction penalty caps at MAX_COMPACTION", m, 1.0 - cp.YIELD_PENALTY_MAX)
end

-- Grass / non-crop fields are exempt from the compaction penalty too.
do
  local grassName = next(ys.NON_CROP_NAMES)
  local sys = newSys()
  sys.settings.compactionEnabled = true
  local m = sys:_yieldModifierFromNutrients({ compaction = 100 }, grassName, thresh, thresh, thresh, nil)
  T.near("yield: grass ignores compaction penalty", m, 1.0)
end

-- ── SCS-002: SeasonalCropStress keep-factor read ────────────────────────────
-- _scsYieldKeepFactor is a DISPLAY-path read. It must be perfectly neutral when
-- SCS is absent (the overwhelmingly common case) and must never let a broken or
-- version-skewed sibling mod corrupt our forecast.
do
  local sys  = newSys()
  local prev = g_currentMission

  -- No mission at all → neutral.
  g_currentMission = nil
  T.near("scs: no mission → 1.0", sys:_scsYieldKeepFactor(1), 1.0)

  -- Mission present, SCS not installed → neutral.
  g_currentMission = {}
  T.near("scs: SCS absent → 1.0", sys:_scsYieldKeepFactor(1), 1.0)

  -- OLDER SCS that predates the getter → neutral (version-skew safety).
  g_currentMission = { cropStressManager = {} }
  T.near("scs: getter missing → 1.0", sys:_scsYieldKeepFactor(1), 1.0)

  -- Getter throws → pcall swallows it, forecast unaffected.
  g_currentMission = { cropStressManager = {
    getYieldKeepFactor = function() error("boom") end } }
  T.near("scs: getter errors → 1.0", sys:_scsYieldKeepFactor(1), 1.0)

  -- Getter returns a non-number or an out-of-range value → rejected, not trusted.
  g_currentMission = { cropStressManager = {
    getYieldKeepFactor = function() return "nope" end } }
  T.near("scs: non-numeric → 1.0", sys:_scsYieldKeepFactor(1), 1.0)
  g_currentMission = { cropStressManager = {
    getYieldKeepFactor = function() return 1.8 end } }
  T.near("scs: out-of-range → 1.0", sys:_scsYieldKeepFactor(1), 1.0)

  -- A healthy SCS value passes through untouched.
  g_currentMission = { cropStressManager = {
    getYieldKeepFactor = function() return 0.82 end } }
  T.near("scs: valid keep-factor passes through", sys:_scsYieldKeepFactor(1), 0.82)

  g_currentMission = prev
end
