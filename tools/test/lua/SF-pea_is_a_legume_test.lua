-- SF-pea_is_a_legume_test.lua: a pea crop counts as a legume.
--
-- THE BUG. FS25 names the pea fruit PEA. The readers of CROP_ROTATION.LEGUMES lower-case
-- the fruit name, so they look up "pea". The table had "peas" only, so a pea crop never
-- counted as a legume: no spring rotation bonus after it, no live N trickle while it
-- stands, and no "Bonus" status (getFieldInfo, the rotation foresight).
--
-- THE FIX. LEGUMES also has "pea". "peas" stays, for maps and mods that use that name.
--
-- The checks drive the real _processOneDailyField (the spring bonus and the live
-- trickle) and the real _rotationStatusFor / projectRotation. Each daily check runs two
-- fields that differ only in the crop, so the N difference isolates the legume rule.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua

local cr       = SoilConstants.CROP_ROTATION
local seasonal = SoilConstants.SEASONAL_EFFECTS

-- A daily system with only the crop rotation setting on, so the legume rules are the
-- only crop-dependent N terms. The value map is off; getFieldInfo is stubbed (the daily
-- pass ends with a yield-layer refresh that reads it).
local function newDailySys(season, lastSeason)
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.vmAvailable         = function() return false end
  s.settings            = { cropRotation = true }
  s._dailyBatchDay      = 100
  s._dailyBatchSeason   = season
  s._batchLastSeason    = lastSeason
  s.herbicideAppliedDay = {}
  s.getFieldInfo        = function() return { yieldEfficiency = 0 } end
  return s
end

local function newField(over)
  local f = {
    organicMatter = 5.0, nitrogen = 50, phosphorus = 50, potassium = 50,
    pH = 6.8, lastHarvest = 100, compaction = 0, weedPressure = 0,
  }
  for k, v in pairs(over or {}) do f[k] = v end
  return f
end

local dpp        = g_currentMission.environment.daysPerPeriod
local timeFactor = 1.0 / dpp

-- ── The table ─────────────────────────────────────────────
do
  T.ok("P0: LEGUMES has pea (the FS25 fruit name, lower-cased)", cr.LEGUMES.pea == true)
  T.ok("P0b: LEGUMES keeps peas", cr.LEGUMES.peas == true)
end

-- ── Spring rotation bonus after a pea harvest ─────────────
-- First day of spring (last season winter): a field whose last crop is a legume and
-- whose crop before it is not gets the bonus window, and the first bonus day runs.
do
  local s = newDailySys(seasonal.SPRING_SEASON, seasonal.WINTER_SEASON)
  local pea   = newField({ lastCrop = "PEA",   lastCrop2 = "WHEAT" })
  local wheat = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY" })
  local soy   = newField({ lastCrop = "SOYBEAN", lastCrop2 = "WHEAT" })
  s:_processOneDailyField(1, pea)
  s:_processOneDailyField(2, wheat)
  s:_processOneDailyField(3, soy)

  T.eq("B1: pea after wheat opens the spring bonus window",
       pea.rotationBonusDaysLeft, cr.LEGUME_BONUS_DAYS * dpp - 1)
  T.near("B2: pea after wheat gets the first bonus day of N",
         pea.nitrogen - wheat.nitrogen, cr.LEGUME_BONUS_N_PER_DAY * timeFactor, 1e-9)
  T.eq("B3: wheat after barley gets no bonus window (control)",
       wheat.rotationBonusDaysLeft or 0, 0)
  T.near("B4: soybean after wheat gets the bonus day of N (control)",
         soy.nitrogen - wheat.nitrogen, cr.LEGUME_BONUS_N_PER_DAY * timeFactor, 1e-9)
end

-- Pea after pea is legume after legume: no bonus, as for soybean after soybean.
do
  local s = newDailySys(seasonal.SPRING_SEASON, seasonal.WINTER_SEASON)
  local f = newField({ lastCrop = "PEA", lastCrop2 = "PEAS" })
  s:_processOneDailyField(1, f)
  T.eq("B5: pea after a legume opens no bonus window", f.rotationBonusDaysLeft or 0, 0)
end

-- Wheat after pea: the bonus belongs to the crop after the legume, and lastCrop is
-- the crop just harvested, so wheat (lastCrop) after pea (lastCrop2) gets none.
do
  local s = newDailySys(seasonal.SPRING_SEASON, seasonal.WINTER_SEASON)
  local f = newField({ lastCrop = "WHEAT", lastCrop2 = "PEA" })
  s:_processOneDailyField(1, f)
  T.eq("B6: wheat after pea opens no bonus window", f.rotationBonusDaysLeft or 0, 0)
end

-- ── Live N trickle while pea stands ───────────────────────
do
  local s = newDailySys(seasonal.SPRING_SEASON + 1, seasonal.SPRING_SEASON + 1)  -- summer, no transition
  local pea   = newField({ sownCrop = "PEA",   lastCrop = "WHEAT", lastCrop2 = "BARLEY" })
  local wheat = newField({ sownCrop = "WHEAT", lastCrop = "WHEAT", lastCrop2 = "BARLEY" })
  local soy   = newField({ sownCrop = "SOYBEAN", lastCrop = "WHEAT", lastCrop2 = "BARLEY" })
  local peas  = newField({ sownCrop = "PEAS",  lastCrop = "WHEAT", lastCrop2 = "BARLEY" })
  s:_processOneDailyField(1, pea)
  s:_processOneDailyField(2, wheat)
  s:_processOneDailyField(3, soy)
  s:_processOneDailyField(4, peas)

  T.near("T1: standing pea fixes the daily legume N trickle",
         pea.nitrogen - wheat.nitrogen, cr.LEGUME_GROWTH_N_PER_DAY * timeFactor, 1e-9)
  T.near("T2: standing soybean gets the trickle (control)",
         soy.nitrogen - wheat.nitrogen, cr.LEGUME_GROWTH_N_PER_DAY * timeFactor, 1e-9)
  T.near("T3: a crop named PEAS still gets the trickle (control)",
         peas.nitrogen - wheat.nitrogen, cr.LEGUME_GROWTH_N_PER_DAY * timeFactor, 1e-9)
end

-- In winter the trickle pauses for pea as for every legume.
do
  local s = newDailySys(seasonal.WINTER_SEASON, seasonal.WINTER_SEASON)
  local pea   = newField({ sownCrop = "PEA",   lastCrop = "WHEAT", lastCrop2 = "BARLEY" })
  local wheat = newField({ sownCrop = "WHEAT", lastCrop = "WHEAT", lastCrop2 = "BARLEY" })
  s:_processOneDailyField(1, pea)
  s:_processOneDailyField(2, wheat)
  T.near("T4: no pea trickle in winter", pea.nitrogen, wheat.nitrogen, 1e-9)
end

-- ── Rotation status and the pre-plant foresight ───────────
do
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  T.eq("S1: pea after wheat is Bonus",            s:_rotationStatusFor("PEA", "WHEAT"),   "Bonus")
  T.eq("S2: lower-case pea after wheat is Bonus", s:_rotationStatusFor("pea", "wheat"),   "Bonus")
  T.eq("S3: wheat after pea is OK",               s:_rotationStatusFor("WHEAT", "PEA"),   "OK")
  T.eq("S4: pea after soybean is OK (legume after legume)", s:_rotationStatusFor("PEA", "SOYBEAN"), "OK")
  T.eq("S5: pea after pea is Fatigue",            s:_rotationStatusFor("PEA", "PEA"),     "Fatigue")
  T.eq("S6: peas after wheat is still Bonus (control)", s:_rotationStatusFor("PEAS", "WHEAT"), "Bonus")
  T.eq("S7: soybean after wheat is still Bonus (control)", s:_rotationStatusFor("SOYBEAN", "WHEAT"), "Bonus")
end

do
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.getFieldInfo = function() return { lastCrop = "WHEAT", lastCrop2 = "BARLEY" } end
  local p = s:projectRotation(1, "PEA")
  T.eq("F1: planting pea after wheat projects Bonus", p and p.status, "Bonus")
  T.eq("F2: and projects nitrogen up",                 p and p.nitrogen, "up")
end
