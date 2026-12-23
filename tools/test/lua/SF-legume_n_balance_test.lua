-- SF-legume_n_balance_test.lua: the legume N balance (soybean, pea and beans).
--
-- THE PROBLEM. A legume was the worst crop for soil N. A full 1 ha soybean harvest
-- removed 3.20 x 8 = 25.6 N (wheat 16.0), and the spring credit after a legume was
-- 0.5 per spring period x 3 periods = 1.5 N. So soybean then wheat ended with less N than wheat then
-- wheat. The credit also re-armed: every spring on a fallow field after a legume, and
-- after a save and reload in spring (lastSeason is not saved).
--
-- THE CHANGE. CROP_EXTRACTION stays the gross removal (and a player's soilCropTuning.xml
-- values keep their meaning). At harvest, a legume removes its net soil N: gross N x
-- LEGUME_N_BALANCE.NET_N_FACTOR. The FS25 PEA fruit reads the N of the peas row (P and K
-- stay on the default row). The credit is 1.5 per spring period (4.5 N in all), scaled by the legume
-- share of the farmland record (the soil record is per farmland), paid once per legume
-- harvest (legumeCreditHa), whatever is grown before or after. Green beans earn half
-- (CREDIT_WEIGHT). Forage legumes (alfalfa, clover, luzerne) keep the
-- older rule. The rotation status follows.
--
-- The checks drive the real updateFieldNutrients and the real _processOneDailyField.
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilCropTuning.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/DiseaseSystem.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/config/SettingsSchema.lua
--!text: src/ui/SoilSettingsPanel.lua, src/ui/SoilGuideDialog.lua, translations/translation_en.xml, translations/translation_de.xml, translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_ea.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml

local CE     = SoilConstants.CROP_EXTRACTION
local CR     = SoilConstants.CROP_ROTATION
local LNB    = SoilConstants.LEGUME_N_BALANCE
local SPRING = SoilConstants.SEASONAL_EFFECTS.SPRING_SEASON
local SUMMER = SPRING + 1
local WINTER = SoilConstants.SEASONAL_EFFECTS.WINTER_SEASON

local saved = { ftm = g_fruitTypeManager, env = g_currentMission.environment,
                px = g_currentMission.getFruitPixelsToSqm, MathUtil = MathUtil,
                getXMLBool = getXMLBool, setXMLBool = setXMLBool }
getXMLBool = getXMLBool or function(h, key) if h then return h[key] end end
setXMLBool = setXMLBool or function(h, key, v) if h then h[key] = v end end

local FRUITS = {
  [1] = { index = 1, name = "WHEAT" },
  [2] = { index = 2, name = "SOYBEAN" },
  [3] = { index = 3, name = "PEA" },          -- the FS25 base-game fruit name
  [4] = { index = 4, name = "PEAS" },         -- the name some maps use
  [5] = { index = 5, name = "BEANS" },
  [6] = { index = 6, name = "GREENBEAN" },    -- FS25 base game
  [7] = { index = 7, name = "GREEN_BEANS" },
  [8] = { index = 8, name = "MAIZE" },
  [9] = { index = 9, name = "ALFALFA" },
  [10] = { index = 10, name = "CLOVER" },
}
g_fruitTypeManager = {
  getFruitTypeByIndex = function(_self, i) return FRUITS[i] end,
  getFruitTypeByName = function(_self, n)
    for _, f in pairs(FRUITS) do if f.name == n then return f end end
  end,
}
g_currentMission.environment = { currentDay = 10, daysPerPeriod = 1 }
g_currentMission.getFruitPixelsToSqm = function() return 1 end
if MathUtil == nil or MathUtil.areaToHa == nil then
  MathUtil = MathUtil or {}
  MathUtil.areaToHa = function(area, pixelToSqm) return area * pixelToSqm / 10000 end
end

local function newSys(fields)
  local s = setmetatable({
    fieldData = fields or {}, lastUpdateDay = 0,
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
    settings = { enabled = true, nutrientCycles = true, cropRotation = true },
  }, { __index = SoilFertilitySystem })
  s.vmAvailable  = function() return false end
  s.getFieldInfo = function() return { yieldEfficiency = 0 } end
  return s
end

local function newField(t)
  local f = { fieldArea = 1.0, nitrogen = 60, phosphorus = 40, potassium = 45,
              organicMatter = 3.0, pH = 6.5, compaction = 0, weedPressure = 0 }
  -- false in a fixture means "no such key" (an old save, or no older crop).
  for k, v in pairs(t or {}) do if v ~= false then f[k] = v end end
  return f
end

-- One full 1 ha harvest of fruit index fi on game day `day`; returns N, P, K removed.
local function harvest(s, fi, day, fid)
  fid = fid or 1
  g_currentMission.environment.currentDay = day
  local f = s.fieldData[fid]
  local n0, p0, k0 = f.nitrogen, f.phosphorus, f.potassium
  s:updateFieldNutrients(fid, fi, 1, 0, 10000)
  return n0 - f.nitrogen, p0 - f.phosphorus, k0 - f.potassium
end

-- `days` daily batches in spring. The first is the spring transition (the batch before
-- was `before`, default winter). dpm days per month.
local function springDays(s, days, dpm, before, firstDay)
  g_currentMission.environment.daysPerPeriod = dpm
  s._dailyBatchSeason = SPRING
  for d = 1, days do
    s._batchLastSeason = (d == 1) and (before or WINTER) or SPRING
    s._dailyBatchDay = (firstDay or 1000) + d
    s:_processOneDailyField(1, s.fieldData[1])
  end
  g_currentMission.environment.daysPerPeriod = 1
end

-- The credit a field earns over `days` spring days: N of the field minus N of the same
-- field with crop rotation off (all other daily terms are the same in both).
local function creditOver(fieldT, days, dpm, before)
  local on  = newSys({ [1] = newField(fieldT) })
  local off = newSys({ [1] = newField(fieldT) })
  off.settings.cropRotation = false
  springDays(on, days, dpm, before)
  springDays(off, days, dpm, before)
  return on.fieldData[1].nitrogen - off.fieldData[1].nitrogen, on.fieldData[1]
end

-- ── A. the constants ──────────────────────────────────────
local NF = LNB and LNB.NET_N_FACTOR or {}
T.ok("A0 LEGUME_N_BALANCE exists", type(LNB) == "table" and type(LNB.NET_N_FACTOR) == "table")
T.eq("A1 soybean net N factor 0.25", NF.soybean, 0.25)
T.eq("A2 pea net N factor 0.15", NF.pea, 0.15)
T.eq("A3 peas net N factor 0.15", NF.peas, 0.15)
T.eq("A4 beans (field/faba) net N factor 0.20", NF.beans, 0.20)
T.eq("A4b greenbean and green_beans (Phaseolus) 0.25", (NF.greenbean == 0.25 and NF.green_beans == 0.25), true)
T.eq("A5 the credit is 1.5 N a day (4.5 N over a one-day-month window)", LNB and LNB.BONUS_N_PER_DAY, 1.5)
local W = LNB and LNB.CREDIT_WEIGHT or {}
T.eq("A5b greenbean and green_beans earn half the credit", (W.greenbean == 0.5 and W.green_beans == 0.5), true)
T.eq("A5c no other legume has a weight", (W.soybean == nil and W.pea == nil and W.peas == nil and W.beans == nil), true)
T.eq("A6 the shipped gross table is unchanged: soybean N 3.20", CE.soybean.N, 3.20)
T.eq("A7 the shipped gross table is unchanged: peas 2.90, beans 3.00", CE.peas.N + CE.beans.N, 5.90)
T.eq("A8 the forage legume credit constant stays 0.5", CR.LEGUME_BONUS_N_PER_DAY, 0.5)
T.eq("A9 no new crop row (pea uses the alias, not a table row)", CE.pea, nil)
T.eq("A10 the forage legumes have no factor (mower path unchanged)",
     (NF.alfalfa == nil and NF.clover == nil and NF.luzerne == nil), true)

-- ── B. harvest removal (Realistic difficulty, no compaction, tuning 1.0) ──
local function removal(fi)
  local s = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "WHEAT", lastHarvest = 1 }) })
  return harvest(s, fi, 100)
end
do
  local n, p, k = removal(2)
  T.near("B1 a full 1 ha soybean harvest removes 3.20 x 0.25 x 8 = 6.4 N", n, 6.4, 1e-9)
  T.near("B2 soybean P is unchanged (1.30 x 8)", p, 10.4, 1e-9)
  T.near("B3 soybean K is unchanged (1.70 x 8)", k, 13.6, 1e-9)
  T.near("B4 wheat still removes 16.0 N", (removal(1)), 16.0, 1e-9)
  T.near("B5 maize still removes 2.30 x 8 N", (removal(8)), 2.30 * 8, 1e-9)
  T.near("B6 PEA removes the peas N x 0.15: 2.90 x 0.15 x 8 = 3.48 N", (removal(3)), 3.48, 1e-9)
  local _, pp, pk = removal(3)
  local d = SoilConstants.CROP_EXTRACTION_DEFAULT
  T.near("B7 PEA P is unchanged: the default row (0.90 x 8)", pp, d.P * 8, 1e-9)
  T.near("B7b PEA K is unchanged: the default row (1.70 x 8)", pk, d.K * 8, 1e-9)
  T.near("B8 PEAS removes 3.48 N", (removal(4)), 3.48, 1e-9)
  T.near("B9 BEANS removes 3.00 x 0.20 x 8 = 4.8 N", (removal(5)), 4.8, 1e-9)
  T.near("B10 GREENBEAN removes 3.00 x 0.25 x 8 = 6.0 N", (removal(6)), 6.0, 1e-9)
  T.near("B11 GREEN_BEANS removes 6.0 N", (removal(7)), 6.0, 1e-9)
  T.near("B12 ALFALFA through the harvest path: unchanged (default row)", (removal(9)), d.N * 8, 1e-9)
  T.eq("B13 the harvest leaves CROP_EXTRACTION.soybean.N at 3.20", CE.soybean.N, 3.20)
end
-- A player's soilCropTuning value is the gross rate, and the factor applies to it.
do
  local old = CE.soybean
  CE.soybean = { N = 2.0, P = 1.3, K = 1.7 }
  T.near("B14 a tuned soybean N 2.0 removes 2.0 x 0.25 x 8 = 4.0", (removal(2)), 4.0, 1e-9)
  CE.soybean = old
  -- A custom Crop Tuning row named pea is used, and the factor keys on the fruit name.
  CE.pea = { N = 4.0, P = 1.0, K = 2.0 }
  local n, p = removal(3)
  T.near("B15b a custom pea row (N 4.0) removes 4.0 x 0.15 x 8 = 4.8", n, 4.8, 1e-9)
  T.near("B15c and its own P (1.0 x 8)", p, 8.0, 1e-9)
  CE.pea = nil
end
do
  local s = newSys({ [1] = newField({ lastCrop = "SOYBEAN", lastCrop2 = "MAIZE", lastHarvest = 1 }) })
  T.near("B16 soybean after soybean: 6.4 x the fatigue factor",
         (harvest(s, 2, 100)), 6.4 * CR.FATIGUE_MULTIPLIER, 1e-9)
end

-- ── D. the value maps get the same net N as the field average, both branches ──
do
  local s = newSys({ [1] = newField({ lastCrop = "MAIZE", lastCrop2 = "WHEAT", lastHarvest = 1 }) })
  local queued = {}
  s.vmAvailable = function() return true end
  s._vmQueueFieldDelta  = function(_self, _f, key, d) queued[key] = (queued[key] or 0) + d end
  s._vmFlushFieldDeltas = function() end
  local savedSN = SpatialNutrients
  SpatialNutrients = nil
  local n = harvest(s, 2, 100)
  SpatialNutrients = savedSN
  T.near("D1 uniform branch: the map N delta equals the field N change (-6.4)", queued.nitrogen or 0, -n, 1e-9)
  T.near("D2 uniform branch: the map N delta is the net, not the gross", queued.nitrogen or 0, -6.4, 1e-9)
end
do
  local s = newSys({ [1] = newField({ lastCrop = "MAIZE", lastCrop2 = "WHEAT", lastHarvest = 1,
                                      _snBands = { {}, {} } }) })
  local banded = {}
  s.vmAvailable = function() return true end
  s._vmQueueFieldDelta  = function() end
  s._vmFlushFieldDeltas = function() end
  local savedSN = SpatialNutrients
  SpatialNutrients = { ENABLED = true,
    queueBandedDelta = function(_self, _sys, _fid, _f, key, d) banded[key] = (banded[key] or 0) + d end,
    flushBands = function() end }
  harvest(s, 2, 100)
  SpatialNutrients = savedSN
  T.near("D3 banded branch: the map N delta is the net (-6.4)", banded.nitrogen or 0, -6.4, 1e-9)
end

-- ── E. the spring credit ──────────────────────────────────
-- legumeCreditHa = 1.0 on a 1 ha record: the whole record grew the legume.
local function soyField(t)
  local f = { lastCrop = "SOYBEAN", lastCrop2 = "WHEAT", lastHarvest = 900, legumeCreditHa = 1.0 }
  for k, v in pairs(t or {}) do f[k] = v end
  return f
end
local function forageField(t)
  local f = { lastCrop = "ALFALFA", lastCrop2 = "WHEAT", lastHarvest = 900, legumeCreditHa = 0 }
  for k, v in pairs(t or {}) do f[k] = v end
  return f
end
for _, dpm in ipairs({ 1, 3, 28 }) do
  local c, f = creditOver(soyField(), 3 * dpm + 2, dpm)
  T.near(string.format("E1 soybean then the next crop: the credit is 4.5 N (%d-day month)", dpm), c, 4.5, 1e-9)
  T.eq(string.format("E2 the window is closed after it (%d-day month)", dpm), f.rotationBonusDaysLeft, 0)
end
do
  local c = creditOver(soyField({ lastCrop = "PEA" }), 5, 1)
  T.near("E4 PEA then the next crop: 4.5 N", c, 4.5, 1e-9)
  c = creditOver(soyField({ lastCrop2 = "PEA" }), 5, 1)
  T.near("E5 a legume after a legume: its residue is credited too", c, 4.5, 1e-9)
  c = creditOver(soyField({ lastCrop2 = "ALFALFA" }), 5, 1)
  T.near("E5b a soybean after alfalfa: 4.5 N", c, 4.5, 1e-9)
  c = creditOver(soyField({ lastCrop = "WHEAT", lastCrop2 = "SOYBEAN", legumeCreditHa = 0 }), 5, 1)
  T.near("E6 wheat after a soybean already paid: no credit", c, 0, 1e-9)
  c = creditOver(soyField({ lastCrop = "WHEAT", lastCrop2 = "SOYBEAN", legumeCreditHa = 0.5 }), 5, 1)
  T.near("E6b another crop harvested after the soybean, before spring: its half record is still credited", c, 2.25, 1e-9)
  c = creditOver(soyField({ lastCrop = "ALFALFA", lastCrop2 = "WHEAT", legumeCreditHa = 1.0 }), 5, 1)
  T.near("E6c an owed soybean area on a record whose last crop is alfalfa: the legume credit", c, 4.5, 1e-9)
  c = creditOver(soyField({ lastCrop2 = false }), 5, 1)
  T.near("E7 a first soybean with no older crop earns 4.5 N", c, 4.5, 1e-9)
  c = creditOver({ lastCrop = "WHEAT", lastHarvest = 900, legumeCreditHa = 0 }, 5, 1)
  T.near("E9 a first wheat with no older crop earns nothing", c, 0, 1e-9)
  -- The soil record is per farmland: a soybean strip of 2 ha on a 10 ha record earns 20%.
  c = creditOver(soyField({ fieldArea = 10.0, legumeCreditHa = 2.0 }), 5, 1)
  T.near("E10 2 ha of soybean on a 10 ha record earns 4.5 x 0.2 = 0.9 N", c, 0.9, 1e-9)
  c = creditOver(soyField({ fieldArea = 10.0, legumeCreditHa = 14.0 }), 5, 1)
  T.near("E11 more legume area than the record (overlap) is capped at 4.5 N", c, 4.5, 1e-9)
  c = creditOver(soyField({ legumeCreditHa = false }), 5, 1)
  T.near("E12 an old save (no legumeCreditHa) owes nothing (the old version may have paid it)", c, 0, 1e-9)
end
-- Forage legumes keep the older rule, with or without any legume bookkeeping.
for _, crop in ipairs({ "ALFALFA", "CLOVER", "LUZERNE" }) do
  for _, dpm in ipairs({ 1, 3 }) do
    local c = creditOver(forageField({ lastCrop = crop }), 3 * dpm + 2, dpm)
    T.near(string.format("E13 %s after wheat earns 1.5, as before (%d-day month)", crop, dpm), c, 1.5, 1e-9)
  end
end
do
  local c = creditOver(forageField({ legumeCreditHa = false }), 5, 1)
  T.near("E13b alfalfa on an old save earns 1.5, as before", c, 1.5, 1e-9)
  c = creditOver(forageField({ lastCrop2 = false }), 5, 1)
  T.near("E13c a first alfalfa with no older crop earns nothing, as before", c, 0, 1e-9)
  c = creditOver(forageField({ lastCrop2 = "SOYBEAN", legumeCreditHa = 0 }), 5, 1)
  T.near("E13d alfalfa after a legume earns nothing, as before", c, 0, 1e-9)
  c = creditOver(forageField({ legumeCreditRate = 3.0 }), 5, 1)
  T.near("E13e a forage window drops a stale stored rate", c, 1.5, 1e-9)
end
do
  local s = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "MAIZE", lastHarvest = 1 }) })
  harvest(s, 9, 100)
  T.eq("E13f an alfalfa cut through the harvest path records no legume area", s.fieldData[1].legumeCreditHa, nil)
end
-- The harvest keeps the legume area: a 0.25 ha soybean cut on a 1 ha record.
do
  local s = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "MAIZE", lastHarvest = 1 }) })
  g_currentMission.environment.currentDay = 100
  s:updateFieldNutrients(1, 2, 1, 0, 2500)
  T.near("E15 a 0.25 ha soybean cut records 0.25 ha of legume", s.fieldData[1].legumeCreditHa, 0.25, 1e-9)
  s:updateFieldNutrients(1, 2, 1, 0, 2500)
  T.near("E16 a second cut adds to it (0.5 ha)", s.fieldData[1].legumeCreditHa, 0.5, 1e-9)
  g_currentMission.environment.currentDay = 101
  s:updateFieldNutrients(1, 1, 1, 0, 2500)
  T.near("E17 a wheat cut after it leaves it (another field of the farmland, or the next crop)", s.fieldData[1].legumeCreditHa, 0.5, 1e-9)
end
-- One farmland with a soybean field and a wheat field: the harvest order does not matter.
for _, order in ipairs({ { 2, 1, "soybean first" }, { 1, 2, "wheat first" } }) do
  local s = newSys({ [1] = newField({ fieldArea = 2.0, lastCrop = "MAIZE", lastCrop2 = "BARLEY", lastHarvest = 1 }) })
  harvest(s, order[1], 100)
  harvest(s, order[2], 101)
  local fT = {}
  for k, v in pairs(s.fieldData[1]) do fT[k] = v end
  fT.nitrogen = 60
  T.near("E18 two fields on one farmland, " .. order[3] .. ": half the credit", (creditOver(fT, 5, 1)), 2.25, 1e-9)
end
-- Green beans: half the weight, through the real harvest and daily paths.
local function harvestThenSpring(fi)
  local s = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "MAIZE", lastHarvest = 1 }) })
  harvest(s, fi, 100)
  local ha = s.fieldData[1].legumeCreditHa
  local fT = {}
  for k, v in pairs(s.fieldData[1]) do fT[k] = v end
  fT.nitrogen = 60
  return ha, (creditOver(fT, 5, 1))
end
for _, row in ipairs({ { 2, "SOYBEAN", 1.0, 4.5 }, { 3, "PEA", 1.0, 4.5 }, { 4, "PEAS", 1.0, 4.5 },
                       { 5, "BEANS", 1.0, 4.5 }, { 6, "GREENBEAN", 0.5, 2.25 }, { 7, "GREEN_BEANS", 0.5, 2.25 } }) do
  local ha, c = harvestThenSpring(row[1])
  T.near("E19 " .. row[2] .. " full harvest records the weighted area", ha, row[3], 1e-9)
  T.near("E20 " .. row[2] .. " full harvest then spring: the credit", c, row[4], 1e-9)
end

-- ── F. one credit per legume harvest ──────────────────────
local function twoSprings(fieldT, between)
  local on  = newSys({ [1] = newField(fieldT) })
  local off = newSys({ [1] = newField(fieldT) })
  off.settings.cropRotation = false
  for _, s in ipairs({ on, off }) do
    springDays(s, 5, 1, WINTER, 1000)
    if between then between(s) end
  end
  local after1 = on.fieldData[1].nitrogen - off.fieldData[1].nitrogen
  for _, s in ipairs({ on, off }) do springDays(s, 5, 1, WINTER, 1400) end
  return after1, on.fieldData[1].nitrogen - off.fieldData[1].nitrogen - after1, on.fieldData[1]
end
do
  local first, second, f = twoSprings(soyField())
  T.near("F1 fallow after soybean: the first spring pays 4.5", first, 4.5, 1e-9)
  T.near("F2 the second spring pays nothing", second, 0, 1e-9)
  T.eq("F3 the legume area is settled to 0 after the credit arms", f.legumeCreditHa, 0)
  local _, secondOld = twoSprings(soyField({ legumeCreditHa = false }))
  T.near("F4b an old save is paid in neither spring", secondOld, 0, 1e-9)
  local a1, a2 = twoSprings(forageField())
  T.near("F4c alfalfa: 1.5 in the first spring", a1, 1.5, 1e-9)
  T.near("F4d alfalfa: 1.5 again in the second, as before", a2, 1.5, 1e-9)
end
-- F5: reload in spring: lastSeason is not saved, so the next batch looks like a spring
-- transition (before = nil).
do
  local first, second = twoSprings(soyField(), function(s) springDays(s, 3, 1, nil, 1100) end)
  T.near("F5 a reload in spring after the credit pays nothing more", first, 4.5, 1e-9)
  T.near("F5b and the next spring nothing either", second, 0, 1e-9)
end
-- F7: a time skip repeats the field day more times than the window in one batch.
do
  local on  = newSys({ [1] = newField(soyField()) })
  local off = newSys({ [1] = newField(soyField()) })
  off.settings.cropRotation = false
  for _, s in ipairs({ on, off }) do
    s._dailyBatchSeason, s._batchLastSeason, s._dailyBatchDay = SPRING, WINTER, 1001
    for _ = 1, 8 do s:_processOneDailyField(1, s.fieldData[1]) end
  end
  T.near("F7 a skip of 8 days in one batch pays 4.5, not 9", on.fieldData[1].nitrogen - off.fieldData[1].nitrogen, 4.5, 1e-9)
end
-- F8: a new legume harvest earns a new credit.
do
  local first, second = twoSprings(soyField(), function(s)
    s.fieldData[1].lastCrop2 = "WHEAT"
    s.fieldData[1].lastCrop  = "SOYBEAN"
    s.fieldData[1].legumeCreditHa = 1.0
  end)
  T.near("F8 a new soybean harvest pays again the next spring", second, 4.5, 1e-9)
  T.near("F8b (first spring 4.5)", first, 4.5, 1e-9)
end
-- F9: a window already open in an old save keeps paying, at the old 0.5 a day.
do
  local c = creditOver(soyField({ rotationBonusDaysLeft = 2, legumeCreditHa = false }), 3, 1, SPRING)
  T.near("F9 an open window from an older version pays its 2 days at 0.5", c, 1.0, 1e-9)
  -- An owed legume credit replaces a window with no stored rate (an older version's).
  local first, second = twoSprings(soyField({ rotationBonusDaysLeft = 2 }))
  T.near("F9b an owed credit replaces the older window: 4.5 at the spring start", first, 4.5, 1e-9)
  T.near("F9c and nothing the next spring", second, 0, 1e-9)
  -- A rated window still running (a load in spring) is not replaced: the new harvest
  -- stays owed for the next spring start.
  local c2, f2 = creditOver(soyField({ rotationBonusDaysLeft = 2, legumeCreditRate = 1.5 }), 2, 1, nil)
  T.near("F9d a running rated window pays its 2 days", c2, 3.0, 1e-9)
  T.near("F9e and the new harvest stays owed", f2.legumeCreditHa, 1.0, 1e-9)
end
-- F9f: crop rotation turned off during a window: the rated window still lapses.
do
  local s = newSys({ [1] = newField(soyField({ rotationBonusDaysLeft = 2, legumeCreditRate = 1.5 })) })
  s.settings.cropRotation = false
  s._dailyBatchSeason, s._batchLastSeason, s._dailyBatchDay = SUMMER, SPRING, 2000
  s:_processOneDailyField(1, s.fieldData[1])
  T.eq("F9f crop rotation off: the window closes when spring ends", s.fieldData[1].rotationBonusDaysLeft, 0)
end
-- F10: unpaid days of a new window lapse when spring ends; other windows carry over as before.
do
  local function lapse(t)
    local s = newSys({ [1] = newField(soyField(t)) })
    s._dailyBatchSeason, s._batchLastSeason, s._dailyBatchDay = SUMMER, SPRING, 2000
    s:_processOneDailyField(1, s.fieldData[1])
    return s.fieldData[1].rotationBonusDaysLeft, s.fieldData[1].legumeCreditRate
  end
  local days, rate = lapse({ rotationBonusDaysLeft = 2, legumeCreditRate = 1.5 })
  T.eq("F10 a new window closes when spring ends", days, 0)
  T.eq("F10a and drops its rate", rate, nil)
  T.eq("F10b a window with no stored rate carries over (as before)", (lapse({ rotationBonusDaysLeft = 2 })), 2)
end
-- F11: the rate is fixed when the credit arms; a 20% record pays 0.3 a day all window.
do
  local _, f = creditOver(soyField({ fieldArea = 10.0, legumeCreditHa = 2.0 }), 1, 1)
  T.near("F11 the window holds its per-day rate (1.5 x 0.2)", f.legumeCreditRate, 0.3, 1e-9)
end

-- ── G. whole rotations through the real paths ─────────────
local function rotation(firstFruit)
  local s = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "MAIZE", lastHarvest = 1 }) })
  harvest(s, firstFruit, 100)
  springDays(s, 5, 1)
  harvest(s, 1, 200)
  return s.fieldData[1].nitrogen
end
do
  local soyWheat, wheatWheat = rotation(2), rotation(1)
  T.ok("G1 soybean then wheat ends with more N than wheat then wheat", soyWheat > wheatWheat,
       string.format("soy-wheat %.2f wheat-wheat %.2f", soyWheat, wheatWheat))
  T.ok("G2 PEA then wheat ends with more N than wheat then wheat", rotation(3) > wheatWheat)
  -- Harvest and credit terms: (-6.4 + 4.5 - 16.0) against two wheat harvests at x1.15.
  T.near("G3 soybean-wheat ends 18.9 N above wheat-wheat after wheat", soyWheat - wheatWheat,
         (-6.4 + 4.5 - 16.0) - (-2 * 16.0 * CR.FATIGUE_MULTIPLIER), 1e-9)
end
-- G4: one whole legume cycle: the standing trickle, the harvest and the credit.
local function cycle(fruitName, fi, standingPeriods)
  local function fieldN(sown)
    local s = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "MAIZE", lastHarvest = 1,
                                        sownCrop = sown }) })
    s._dailyBatchSeason, s._batchLastSeason = SUMMER, SUMMER
    for d = 1, standingPeriods do s._dailyBatchDay = 50 + d; s:_processOneDailyField(1, s.fieldData[1]) end
    return s.fieldData[1].nitrogen
  end
  local trickle = fieldN(fruitName) - fieldN("WHEAT")
  local n = removal(fi)
  local _, c = harvestThenSpring(fi)
  return trickle - n + c
end
T.near("G4 soybean standing 6 periods: +0.9 - 6.4 + 4.5 = -1.0 N a cycle", cycle("SOYBEAN", 2, 6), -1.0, 1e-9)
T.near("G4b pea standing 4 periods: +0.6 - 3.48 + 4.5 = +1.62 N a cycle", cycle("PEA", 3, 4), 1.62, 1e-9)
T.near("G4c green bean standing 3 periods: +0.45 - 6 + 2.25 = -3.3 N a cycle", cycle("GREENBEAN", 6, 3), -3.3, 1e-9)

-- ── R. the rotation status follows the credit (on the server) ──
local savedServer = g_server
g_server = {}
do
  local function status(fieldT, rotationOff)
    local s = newSys({ [1] = newField(fieldT) })
    s.settings.cropRotation = not rotationOff
    s.getFieldInfo = SoilFertilitySystem.getFieldInfo
    local ok, info = pcall(s.getFieldInfo, s, 1)
    if ok and info then return tostring(info.rotationStatus) end
    return "ERR " .. tostring(info)
  end
  T.eq("R1 a credit owed shows Bonus", status(soyField()), "Bonus")
  T.eq("R2 a credit already paid (fallow) shows OK", status(soyField({ legumeCreditHa = 0 })), "OK")
  T.eq("R4 a first legume with the credit owed shows Bonus", status(soyField({ lastCrop2 = false })), "Bonus")
  T.eq("R5 a window paying now shows Bonus", status(soyField({ legumeCreditHa = 0, rotationBonusDaysLeft = 2 })), "Bonus")
  T.eq("R6 soybean after soybean stays Fatigue", status(soyField({ lastCrop2 = "SOYBEAN", rotationBonusDaysLeft = 2 })), "Fatigue")
  T.eq("R7 alfalfa after wheat shows Bonus, as before", status(forageField()), "Bonus")
  T.eq("R7a a first alfalfa shows no status, as before", status(forageField({ lastCrop2 = false })), "nil")
  T.eq("R7b an old save (no legumeCreditHa) shows OK (nothing is owed)", status(soyField({ legumeCreditHa = false })), "OK")
  T.eq("R7c a pea after a soybean with the credit owed shows Bonus", status(soyField({ lastCrop = "PEA", lastCrop2 = "SOYBEAN" })), "Bonus")
  T.eq("R7d wheat harvested after an owed soybean shows Bonus", status(soyField({ lastCrop = "WHEAT", lastCrop2 = "SOYBEAN" })), "Bonus")
  T.eq("R7e alfalfa with a paying window keeps its history status", status(forageField({ lastCrop2 = "SOYBEAN", rotationBonusDaysLeft = 2 })), "OK")
  T.eq("R12 crop rotation off: a first legume is not shown as Bonus", status(soyField({ lastCrop2 = false }), true), "nil")
  -- A client has the same synced values, so it reads the same status.
  g_server = nil
  T.eq("R8 client: a first soybean with the credit owed shows Bonus", status(soyField({ lastCrop2 = false })), "Bonus")
  T.eq("R8b client: soybean after wheat, credit paid, shows OK", status(soyField({ legumeCreditHa = 0 })), "OK")
  g_server = {}
  local s = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", legumeCreditHa = 0, lastHarvest = 50 }) })
  s.getFieldInfo = SoilFertilitySystem.getFieldInfo
  local okA, pa = pcall(s.projectRotation, s, 1, "alfalfa")
  local okS, ps = pcall(s.projectRotation, s, 1, "soybean")
  T.eq("R9 planting alfalfa after wheat projects Bonus, as before", okA and pa and pa.status or tostring(pa), "Bonus")
  T.eq("R10 planting soybean after wheat projects Bonus", okS and ps and ps.status, "Bonus")
  local l = newSys({ [1] = newField({ lastCrop = "PEA", lastCrop2 = "BARLEY", legumeCreditHa = 0, lastHarvest = 50 }) })
  l.getFieldInfo = SoilFertilitySystem.getFieldInfo
  local _, pl = pcall(l.projectRotation, l, 1, "soybean")
  T.eq("R10b planting soybean after pea projects Bonus", type(pl) == "table" and pl.status, "Bonus")
  local _, pw = pcall(l.projectRotation, l, 1, "wheat")
  T.eq("R10c planting wheat after pea projects OK", type(pw) == "table" and pw.status, "OK")
  local _, pp = pcall(l.projectRotation, l, 1, "pea")
  T.eq("R10d planting pea after pea projects Fatigue", type(pp) == "table" and pp.status, "Fatigue")
  l.settings.cropRotation = false
  local _, po = pcall(l.projectRotation, l, 1, "soybean")
  T.eq("R10e crop rotation off: planting soybean after pea is not projected as Bonus", type(po) == "table" and po.status, "OK")
end
g_server = savedServer

-- ── M. other paths that touch the owed area ──
do
  -- A mow records no legume harvest.
  local s = newSys({ [1] = newField({ lastCrop = "SOYBEAN", lastCrop2 = "WHEAT", legumeCreditHa = 1.0 }) })
  g_currentMission.environment.currentDay = 300
  s:onMow(1, 2, 0.5)
  T.eq("M1 a mow does not take an owed legume area away", s.fieldData[1].legumeCreditHa, 1.0)
  local s2 = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY" }) })
  s2:onMow(1, 2, 0.5)
  local c = creditOver({ lastCrop = s2.fieldData[1].lastCrop, lastCrop2 = "WHEAT", legumeCreditHa = s2.fieldData[1].legumeCreditHa or false }, 5, 1)
  T.near("M2 a mown soybean on a record with nothing owed earns no credit", c, 0, 1e-9)
  -- With crop rotation off, the spring start settles the owed area, so turning rotation on
  -- later does not pay an old harvest.
  local r = newSys({ [1] = newField(soyField()) })
  r.settings.cropRotation = false
  springDays(r, 2, 1)
  T.eq("M6 crop rotation off: the spring start settles the owed area", r.fieldData[1].legumeCreditHa, 0)
  -- A harvest with crop rotation off, then on before spring: the credit.
  local h = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "MAIZE", lastHarvest = 1 }) })
  h.settings.cropRotation = false
  harvest(h, 2, 100)
  T.near("M7 the harvest records its area also with crop rotation off", h.fieldData[1].legumeCreditHa or -1, 1.0, 1e-9)
  -- An old save with no bookkeeping: not owed, however old or new the harvest.
  g_currentMission.environment.currentDay = 2000
  local c8 = creditOver(soyField({ legumeCreditHa = false, lastHarvest = 900 }), 5, 1)
  T.near("M8 old save, legume harvest over a year ago: no credit", c8, 0, 1e-9)
  g_currentMission.environment.currentDay = 905
  local c9 = creditOver(soyField({ legumeCreditHa = false, lastHarvest = 900 }), 5, 1)
  T.near("M9 old save, legume harvest 5 days ago: nothing (no double pay after a load in spring)", c9, 0, 1e-9)
  -- The window rate is cleared when the window ends.
  local _, fw = creditOver(soyField(), 5, 1)
  T.eq("M10 the window rate is cleared when the window ends", fw.legumeCreditRate, nil)
end

-- ── H. persistence: savegame XML and the StateLedger table ──
local function fieldIndexOf(handle, id)
  for i = 0, 20 do
    if handle["soilData.field(" .. i .. ")#id"] == id then return i end
  end
end
do
  local src = newSys({
    [1] = newField({ lastCrop = "SOYBEAN", lastHarvest = 900, legumeCreditHa = 2.5, legumeCreditRate = 0.3 }),
    [2] = newField({ lastCrop = "WHEAT", lastHarvest = 50 }),
  })
  local h = {}
  local okS, errS = pcall(src.saveToXMLFile, src, h, "soilData")
  T.ok("H0 saveToXMLFile runs (" .. tostring(errS) .. ")", okS)
  local i2 = fieldIndexOf(h, 2)
  T.eq("H1 no legume area writes no attribute", i2 and h["soilData.field(" .. i2 .. ")#legumeCreditHa"], nil)
  local dst = newSys()
  local okL, errL = pcall(dst.loadFromXMLFile, dst, h, "soilData")
  T.ok("H2 loadFromXMLFile runs (" .. tostring(errL) .. ")", okL)
  T.near("H3 the legume area saves and loads", dst.fieldData[1] and dst.fieldData[1].legumeCreditHa or -1, 2.5, 1e-6)
  T.near("H3b the window rate saves and loads", dst.fieldData[1] and dst.fieldData[1].legumeCreditRate or -1, 0.3, 1e-6)
  T.eq("H4 no legume area loads as nil (an old save)", dst.fieldData[2] and dst.fieldData[2].legumeCreditHa, nil)

  local snap = src:getSoilStateTable()
  local led = newSys()
  led:applySoilStateTable(snap)
  T.eq("H5 ledger: the legume area round-trips", led.fieldData[1] and led.fieldData[1].legumeCreditHa, 2.5)
  T.eq("H5b ledger: the window rate round-trips", led.fieldData[1] and led.fieldData[1].legumeCreditRate, 0.3)
  T.eq("H6 ledger: no legume area gives nil", led.fieldData[2] and led.fieldData[2].legumeCreditHa, nil)
  snap.fields[1].legumeCreditHa = "x"
  local bad = newSys()
  bad:applySoilStateTable(snap)
  T.eq("H7 ledger: a value that is not a number gives nil", bad.fieldData[1] and bad.fieldData[1].legumeCreditHa, nil)
end

-- ── S. no setting; the help strings ───────────────────────
do
  local found
  for _, d in ipairs(SettingsSchema.definitions) do if d.id == "legumeNitrogen" then found = d end end
  T.eq("S1 there is no legumeNitrogen setting", found, nil)
  local panel = SOURCE_TEXT["src/ui/SoilSettingsPanel.lua"]
  T.ok("S2 the panel does not list one", panel and panel:find("legumeNitrogen", 1, true) == nil)

  local KEYS = { "helpLine_sf_nu_p4_bonus_text", "helpLine_sf_gs_p2_harvest_text", "sf_guide_p3_30" }
  local LANGS = { "en", "de", "br", "cs", "ct", "cz", "da", "ea", "es", "fc", "fi", "fr", "hu", "id",
                  "it", "jp", "kr", "nl", "no", "pl", "pt", "ro", "ru", "sv", "tr", "uk", "vi" }
  T.eq("S8 27 language files", #LANGS, 27)
  local en = SOURCE_TEXT["translations/translation_en.xml"] or ""
  local function value(x, k) return x:match('k="' .. k .. '" v="([^"]*)"') end
  local function hash(x, k) return x:match('k="' .. k .. '" v="[^"]*" eh="(%x+)"') end
  for _, k in ipairs(KEYS) do
    T.ok("S10 en " .. k .. " carries an eh hash", hash(en, k) ~= nil)
    for _, lang in ipairs(LANGS) do
      local x = SOURCE_TEXT["translations/translation_" .. lang .. ".xml"] or ""
      T.eq("S11 " .. lang .. " " .. k .. " eh matches en", hash(x, k), hash(en, k))
      if k == "helpLine_sf_nu_p4_bonus_text" then
        local v = value(x, k) or ""
        T.ok("S12 " .. lang .. " bonus help states 4.5 points", v:find("4[%.,]5") ~= nil)
      end
    end
  end
  local bonus = value(en, "helpLine_sf_nu_p4_bonus_text") or ""
  T.ok("S13 en bonus help no longer says 3 days", bonus:find("3 days", 1, true) == nil)
  T.ok("S13b en bonus help states no legume-after-legume gate", bonus:find("after a legume", 1, true) == nil)
  local harv = value(en, "helpLine_sf_gs_p2_harvest_text") or ""
  T.ok("S14 en harvest help no longer lists soybean as a demanding crop",
       harv:find("sugar beet, soybean", 1, true) == nil)
  T.ok("S15 en guide line no longer says clover",
       (value(en, "sf_guide_p3_30") or "clover"):find("clover", 1, true) == nil)
  local guide = SOURCE_TEXT["src/ui/SoilGuideDialog.lua"]
  T.ok("S16 the guide fallback matches the string",
       guide and guide:find('v="2. Legume crops (soy, peas) add free N"', 1, true) ~= nil)
end

g_fruitTypeManager = saved.ftm
g_currentMission.environment = saved.env
g_currentMission.getFruitPixelsToSqm = saved.px
MathUtil = saved.MathUtil
getXMLBool, setXMLBool = saved.getXMLBool, saved.setXMLBool
