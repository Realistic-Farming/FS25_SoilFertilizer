-- SF-history_shift_once_per_cycle_test.lua: one crop cycle shifts the crop
-- history one time, also when the harvest continues past midnight.
--
-- THE BUG. updateFieldNutrients runs for every cut. It shifted the history
-- (lastCrop -> lastCrop2 -> lastCrop3) when the crop differed from lastCrop OR the
-- game day differed from lastHarvest. A harvest that continued past midnight met the
-- second condition on its first cut after 00:00, so it shifted again: lastCrop2
-- became the crop that was on the field, and the fatigue factor (x1.15) and the
-- "Fatigue" status came after one crop.
--
-- THE FIX. A per-field flag, historyShiftedThisCycle: set at the shift, cleared
-- (false) at sowing, saved in soilData.xml and in the ledger table. Rules:
--   - a different crop from lastCrop always shifts (a missed sowing cannot freeze
--     the history);
--   - the flag nil (an old save, or a field with no harvest since the update) uses
--     the same rule as a set flag (below), so an old save also finds monoculture and
--     an old save loaded during a harvest does not shift again past midnight;
--   - a perennial forage has no sowing between cuts: it shifts when more than one
--     period passed since its last cut. Other crops that regrow use the flag rules;
--   - a sowing during an unfinished harvest (historyCycleCrop is the new crop) does
--     not make the rest of the old standing crop shift again.
--   - the flag clear and 2 periods or less since the first sowing pass: no crop can
--     be ready that soon, so the cut is the rest of the old crop;
--   - a flag that is set (or nil) shifts only after more than 6 periods with no cut:
--     that is a new crop that no sowing reached.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/PositionalPH.lua

local saved = { ftm = g_fruitTypeManager, env = g_currentMission.environment,
                px = g_currentMission.getFruitPixelsToSqm, MathUtil = MathUtil,
                getXMLBool = getXMLBool, setXMLBool = setXMLBool }
-- The prelude's XML mock has no bool pair; saveToXMLFile/loadFromXMLFile use it for
-- other attributes. The flag itself is stored as an int (absent, 0 or 1).
getXMLBool = getXMLBool or function(h, key) if h then return h[key] end end
setXMLBool = setXMLBool or function(h, key, v) if h then h[key] = v end end

local FRUITS = {
  [1] = { index = 1, name = "WHEAT" },
  [2] = { index = 2, name = "BARLEY" },
  [3] = { index = 3, name = "GRASS", regrows = true },
  -- Test fixtures: a crop that is not a perennial forage but has regrows = true, and a
  -- perennial forage with no regrows flag. The rules must not depend on the flag.
  [4] = { index = 4, name = "SUGARCANE", regrows = true },
  [5] = { index = 5, name = "SOYBEAN" },
  [6] = { index = 6, name = "ALFALFA" },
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

local function setDay(d) g_currentMission.environment.currentDay = d end

local function newSys(fields)
  return setmetatable({
    fieldData = fields or {}, lastUpdateDay = 0,
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
    settings = { enabled = true, nutrientCycles = true, cropRotation = true },
  }, { __index = SoilFertilitySystem })
end

local function newField(t)
  local f = { fieldArea = 10.0, nitrogen = 80, phosphorus = 60, potassium = 60,
              organicMatter = 3.0, pH = 6.5 }
  for k, v in pairs(t or {}) do f[k] = v end
  return f
end

-- One cut of `ha` hectares; returns the N that the cut removed.
local function cut(sys, fieldId, fruit, ha)
  local f = sys.fieldData[fieldId]
  local before = f.nitrogen
  sys:updateFieldNutrients(fieldId, fruit, 1, 0, (ha or 0.1) * 10000)
  return before - f.nitrogen
end

local function history(f) return tostring(f.lastCrop) .. "/" .. tostring(f.lastCrop2) .. "/" .. tostring(f.lastCrop3) end

-- =====================================================================
-- A. THE BUG: one wheat harvest that continues past midnight
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5)
  sys:onSowing(1, 10.0, 1, 0)
  local f = sys.fieldData[1]
  T.eq("HS A0: sowing opens the cycle (flag false)", f.historyShiftedThisCycle, false)
  setDay(10)
  local n1 = cut(sys, 1, 1)
  cut(sys, 1, 1)
  T.eq("HS A1: the first day of harvest shifts the history one time", history(f), "WHEAT/BARLEY/CANOLA")
  T.eq("HS A2: the flag is set after the shift", f.historyShiftedThisCycle, true)
  setDay(11)   -- past midnight, same harvest
  local n3 = cut(sys, 1, 1)
  T.eq("HS A3: a cut after midnight does not shift the history again", history(f), "WHEAT/BARLEY/CANOLA")
  T.eq("HS A4: lastCrop2 is still the previous crop, not wheat", f.lastCrop2, "BARLEY")
  T.near("HS A5: the cut after midnight gets no fatigue factor", n3, n1, 1e-9)
  T.eq("HS A6: the field shows no Fatigue after one wheat crop",
       sys:_rotationStatusFor(f.lastCrop, f.lastCrop2), "OK")
  setDay(12)
  cut(sys, 1, 1)
  T.eq("HS A7: a third day of the same harvest does not shift either", history(f), "WHEAT/BARLEY/CANOLA")
  setDay(16)   -- the harvest stopped for 4 days (rain) and resumes
  cut(sys, 1, 1)
  T.eq("HS A8: the same harvest after a 4-day pause does not shift", history(f), "WHEAT/BARLEY/CANOLA")
end

-- =====================================================================
-- B. Real monoculture is still found: wheat sown again after wheat
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(10); local n1 = cut(sys, 1, 1)
  setDay(300); sys:onSowing(1, 10.0, 1, 0)
  T.eq("HS B0: the next sowing clears the flag", sys.fieldData[1].historyShiftedThisCycle, false)
  setDay(400)
  local n2 = cut(sys, 1, 1)
  local f = sys.fieldData[1]
  T.eq("HS B1: the next wheat harvest shifts the history", history(f), "WHEAT/WHEAT/BARLEY")
  T.near("HS B2: and gets the fatigue factor", n2 / n1, SoilConstants.CROP_ROTATION.FATIGUE_MULTIPLIER, 1e-6)
  T.eq("HS B3: and shows Fatigue", sys:_rotationStatusFor(f.lastCrop, f.lastCrop2), "Fatigue")
end

-- =====================================================================
-- C. An old save: the flag is nil, and the first harvest uses the 6-period rule
-- =====================================================================
do
  -- C1: a later-day harvest of the same crop shifts one time, as before.
  local sys = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", lastHarvest = 5 }) })
  T.eq("HS C0: an old-save field has no flag", sys.fieldData[1].historyShiftedThisCycle, nil)
  setDay(300)
  cut(sys, 1, 1)
  T.eq("HS C1: old save, later day, same crop: shifts one time as before", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
  setDay(301)
  cut(sys, 1, 1)
  T.eq("HS C2: and after midnight it does not shift again", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
end
do
  -- C3: loaded in the middle of a harvest on the same day: no shift, as before.
  local sys = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", lastCrop3 = "CANOLA", lastHarvest = 10 }) })
  setDay(10)
  cut(sys, 1, 1)
  T.eq("HS C3: old save, same day, same crop: no shift, as before", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  setDay(11)
  cut(sys, 1, 1)
  T.eq("HS C4: and after midnight it does not shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
end
do
  -- C5: a different crop on an old save shifts, as before.
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 10 }) })
  setDay(10)
  cut(sys, 1, 1)
  T.eq("HS C5: old save, different crop on the same day: shifts, as before", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
end
do
  -- C6: an old save written during a harvest on day 10 and loaded after midnight.
  -- The old day rule shifted here (the bug, one more time for each old save).
  local sys = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", lastCrop3 = "CANOLA", lastHarvest = 10 }) })
  setDay(11)
  cut(sys, 1, 1)
  T.eq("HS C6: old save loaded during a harvest: the cut past midnight does not shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  T.eq("HS C7: and the flag is set after that cut", sys.fieldData[1].historyShiftedThisCycle, true)
end
do
  -- C8: an old save written during a harvest on day 10; the harvest continues after a
  -- 2-day rain pause.
  local sys = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", lastCrop3 = "CANOLA", lastHarvest = 10 }) })
  setDay(12)
  cut(sys, 1, 1)
  T.eq("HS C8: old save, a 2-day pause in the harvest: no shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
end

-- =====================================================================
-- D. A different crop always shifts, also with the flag set (a missed sowing)
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 10,
                                        historyShiftedThisCycle = true }) })
  setDay(200)
  cut(sys, 1, 1)
  T.eq("HS D1: a different crop shifts even if no sowing cleared the flag", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  setDay(201)
  cut(sys, 1, 1)
  T.eq("HS D2: and the next day of that harvest does not shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
end

-- =====================================================================
-- E. Regrowth: a perennial forage uses the one-period rule; another crop that
--    regrows uses the flag rules (it shifts after more than 6 periods)
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ lastCrop = "SUGARCANE", lastCrop2 = "WHEAT", lastHarvest = 10,
                                        historyShiftedThisCycle = true }) })
  setDay(10)
  cut(sys, 1, 4)
  T.eq("HS E1: a regrowing crop on the same day does not shift", history(sys.fieldData[1]), "SUGARCANE/WHEAT/nil")
  setDay(11)
  cut(sys, 1, 4)
  T.eq("HS E1b: a regrowing crop harvest past midnight does not shift", history(sys.fieldData[1]), "SUGARCANE/WHEAT/nil")
  setDay(400)
  cut(sys, 1, 4)
  T.eq("HS E2: a regrowing crop more than 6 periods later shifts with no sowing", history(sys.fieldData[1]), "SUGARCANE/SUGARCANE/WHEAT")
end
do
  local sys = newSys({ [1] = newField({ lastCrop = "GRASS", lastCrop2 = "WHEAT", lastHarvest = 10,
                                        historyShiftedThisCycle = true }) })
  setDay(11)
  cut(sys, 1, 3)
  T.eq("HS E3a: a perennial forage cut past midnight does not shift", history(sys.fieldData[1]), "GRASS/WHEAT/nil")
  setDay(40)
  cut(sys, 1, 3)
  T.eq("HS E3: a perennial forage on a later day shifts, as before", history(sys.fieldData[1]), "GRASS/GRASS/WHEAT")
end
do
  -- E4: a regrowth cut 3 days after the last one (less than 6 periods at 1 day per
  -- period) is a new harvest: the regrowth rule, not the 6-period rule, decides.
  local sys = newSys({ [1] = newField({ lastCrop = "GRASS", lastCrop2 = "WHEAT", lastHarvest = 10,
                                        historyShiftedThisCycle = true }) })
  setDay(13)
  cut(sys, 1, 3)
  T.eq("HS E4: a perennial forage regrowth cut 3 days later shifts", history(sys.fieldData[1]), "GRASS/GRASS/WHEAT")
end
do
  -- E5: a perennial forage with no regrows flag uses the forage rule too.
  local sys = newSys({ [1] = newField({ lastCrop = "ALFALFA", lastCrop2 = "WHEAT", lastHarvest = 10,
                                        historyShiftedThisCycle = true }) })
  setDay(13)
  cut(sys, 1, 6)
  T.eq("HS E5: a perennial forage with no regrows flag, cut 3 days later, shifts", history(sys.fieldData[1]), "ALFALFA/ALFALFA/WHEAT")
end
do
  -- E6: sugarcane at 1 day per period, a 2-day rain pause inside one harvest.
  local sys = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", lastHarvest = 1 }) })
  setDay(50); sys:onSowing(1, 10.0, 4, 0)
  setDay(100); cut(sys, 1, 4)
  setDay(102); local n2 = cut(sys, 1, 4)
  local f = sys.fieldData[1]
  T.eq("HS E6: a regrowing crop harvest after a 2-day pause does not shift again", history(f), "SUGARCANE/WHEAT/BARLEY")
  T.eq("HS E7: and the field shows no Fatigue", sys:_rotationStatusFor(f.lastCrop, f.lastCrop2), "OK")
end

-- =====================================================================
-- S. The next crop is sown while the old harvest is not finished
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  T.eq("HS S0: sowing records the crop of the cycle", sys.fieldData[1].historyCycleCrop, "WHEAT")
  setDay(10); cut(sys, 1, 1)
  sys:onSowing(1, 2.0, 2, 0)      -- barley drilled on the cut part, wheat still standing
  local n = cut(sys, 1, 1)        -- the rest of the wheat, same day
  setDay(11); cut(sys, 1, 1)      -- and past midnight
  local f = sys.fieldData[1]
  T.eq("HS S1: the rest of the old crop does not shift after the next sowing", history(f), "WHEAT/BARLEY/CANOLA")
  T.eq("HS S2: and the flag stays clear for the new crop", f.historyShiftedThisCycle, false)
  T.eq("HS S3: the field shows no Fatigue", sys:_rotationStatusFor(f.lastCrop, f.lastCrop2), "OK")
  setDay(100); cut(sys, 1, 2)
  T.eq("HS S4: the new barley harvest shifts one time", history(f), "BARLEY/WHEAT/BARLEY")
  setDay(101); cut(sys, 1, 2)
  T.eq("HS S5: and not again past midnight", history(f), "BARLEY/WHEAT/BARLEY")
end

do
  -- The next crop is sown, then the old harvest stops for 3 days (rain) and resumes.
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(10); cut(sys, 1, 1)
  sys:onSowing(1, 2.0, 2, 0)      -- barley drilled on the cut part
  setDay(13); cut(sys, 1, 1)      -- the rest of the wheat, 3 days later
  T.eq("HS S10: the old harvest that resumes days after the next sowing does not shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  setDay(100); cut(sys, 1, 2)
  T.eq("HS S11: and the barley harvest then shifts one time", history(sys.fieldData[1]), "BARLEY/WHEAT/BARLEY")
end
do
  -- The next crop is sown during the harvest, but it is lost (the field is sold, and
  -- the game plants wheat again). A wheat cut more than 6 periods later is a new crop.
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(10); cut(sys, 1, 1)
  sys:onSowing(1, 2.0, 2, 0)      -- barley drilled on the cut part
  setDay(16); cut(sys, 1, 1)      -- 6 days later: still the rest of the wheat
  T.eq("HS S12: the rest of the old crop 6 periods after the next sowing does not shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  setDay(23); cut(sys, 1, 1)      -- 7 days after that cut: a new wheat crop
  T.eq("HS S13: the same old crop more than 6 periods later shifts", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
  setDay(24); cut(sys, 1, 1)
  T.eq("HS S14: and that harvest does not shift again past midnight", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
end
do
  -- The same crop is sown on the cut part while the old harvest is not finished.
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(10); cut(sys, 1, 1)
  sys:onSowing(1, 2.0, 1, 0)      -- wheat drilled behind the combine
  local n1 = cut(sys, 1, 1)
  setDay(11); local n2 = cut(sys, 1, 1)
  local f = sys.fieldData[1]
  T.eq("HS S6: the same crop sown during the harvest does not shift the rest of it", history(f), "WHEAT/BARLEY/CANOLA")
  T.near("HS S7: and the rest of the old crop gets no fatigue factor", n2, n1, 1e-9)
  setDay(300); cut(sys, 1, 1)
  T.eq("HS S8: the new wheat harvest shifts one time", history(f), "WHEAT/WHEAT/BARLEY")
end
do
  -- A short crop drilled again behind the combine and cut again 4 periods later (two
  -- crops of it in one year). The next cut is a new crop, inside the 6-period limit.
  g_currentMission.environment.daysPerPeriod = 10
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(100); cut(sys, 1, 1)
  sys:onSowing(1, 2.0, 1, 0)      -- the same crop drilled behind the combine
  cut(sys, 1, 1)                  -- the rest of the first crop, same day
  setDay(140); cut(sys, 1, 1)     -- 4 periods (40 days) later: the second crop
  T.eq("HS S15: the second crop of the year, cut 4 periods later, shifts", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
  g_currentMission.environment.daysPerPeriod = 1
end
do
  -- A sowing with no known seed (seedsFruitType nil) during the harvest.
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(10); cut(sys, 1, 1)
  sys:onSowing(1, 2.0, nil, 0)
  cut(sys, 1, 1)
  setDay(11); cut(sys, 1, 1)
  T.eq("HS S9: a sowing with no known seed during the harvest does not shift the rest", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
end

-- =====================================================================
-- N. A new crop that no sowing reached (the game plants land that no farm owns;
--    gsFieldSetState): a flag still set after more than 6 periods shifts
-- =====================================================================
do
  -- 1 day per period: the limit is 6 days.
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(10); cut(sys, 1, 1)                 -- a harvest mission cuts the wheat: flag set
  setDay(16); cut(sys, 1, 1)                 -- 6 days later: still the same harvest
  T.eq("HS N1: a cut exactly 6 periods after the last one does not shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  setDay(23); cut(sys, 1, 1)                 -- 7 days later, no sowing: wheat again
  T.eq("HS N2: the same crop more than 6 periods later shifts with no sowing", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
  T.eq("HS N3: and shows Fatigue", sys:_rotationStatusFor(sys.fieldData[1].lastCrop, sys.fieldData[1].lastCrop2), "Fatigue")
  setDay(24); cut(sys, 1, 1)
  T.eq("HS N4: and that harvest does not shift again past midnight", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
end
do
  -- 3 days per period: the limit is 18 days.
  g_currentMission.environment.daysPerPeriod = 3
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(10); cut(sys, 1, 1)
  setDay(25); cut(sys, 1, 1)                 -- 15 days: more than 6 but not more than 18
  T.eq("HS N5: the limit scales with the days per period (15 days at 3 per period)", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  setDay(44); cut(sys, 1, 1)                 -- 19 days
  T.eq("HS N6: and 19 days at 3 per period shifts", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
  g_currentMission.environment.daysPerPeriod = 1
end

-- =====================================================================
-- M. A save and a load in the middle of a harvest that crosses midnight
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(10); cut(sys, 1, 1)
  local h = {}
  local okS = pcall(sys.saveToXMLFile, sys, h, "soilData")
  local dst = newSys()
  local okL = pcall(dst.loadFromXMLFile, dst, h, "soilData")
  T.ok("HS M0: the save and the load run", okS and okL)
  setDay(11); cut(dst, 1, 1)
  T.eq("HS M1: after a load, the rest of the harvest past midnight does not shift", history(dst.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  local snap = sys:getSoilStateTable()
  local led = newSys()
  led:applySoilStateTable(snap)
  setDay(11); cut(led, 1, 1)
  T.eq("HS M2: after a ledger restore, the rest of the harvest does not shift", history(led.fieldData[1]), "WHEAT/BARLEY/CANOLA")
end

-- =====================================================================
-- P. More days per period: a pause is the same harvest
-- =====================================================================
do
  -- A crop that regrows and is not a perennial forage, at 10 days per period.
  g_currentMission.environment.daysPerPeriod = 10
  local sys = newSys({ [1] = newField({ lastCrop = "SUGARCANE", lastCrop2 = "WHEAT", lastHarvest = 10,
                                        historyShiftedThisCycle = true }) })
  setDay(13); cut(sys, 1, 4)      -- 3 days of rain, then the same harvest
  T.eq("HS P1: a regrowing crop harvest after a 3-day pause (10 days per period) does not shift", history(sys.fieldData[1]), "SUGARCANE/WHEAT/nil")
  setDay(23); cut(sys, 1, 4)      -- exactly one period after the last cut
  T.eq("HS P2: and a cut exactly one period later does not shift", history(sys.fieldData[1]), "SUGARCANE/WHEAT/nil")
  setDay(34); cut(sys, 1, 4)      -- 11 days (more than one period) after the last cut
  T.eq("HS P3: a regrowing crop that is not a forage, cut 11 days later, does not shift", history(sys.fieldData[1]), "SUGARCANE/WHEAT/nil")
  g_currentMission.environment.daysPerPeriod = 1
end
do
  -- A perennial forage at 10 days per period: the window is one period.
  g_currentMission.environment.daysPerPeriod = 10
  local sys = newSys({ [1] = newField({ lastCrop = "GRASS", lastCrop2 = "WHEAT", lastHarvest = 10,
                                        historyShiftedThisCycle = true }) })
  setDay(13); cut(sys, 1, 3)
  T.eq("HS P6: a forage cut after a 3-day pause (10 days per period) does not shift", history(sys.fieldData[1]), "GRASS/WHEAT/nil")
  setDay(24); cut(sys, 1, 3)
  T.eq("HS P7: a forage regrowth cut 11 days later (10 days per period) shifts", history(sys.fieldData[1]), "GRASS/GRASS/WHEAT")
  g_currentMission.environment.daysPerPeriod = 1
end
do
  -- The same crop drilled behind the combine, then 3 days of rain, at 10 days per period.
  g_currentMission.environment.daysPerPeriod = 10
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(100); cut(sys, 1, 1)
  sys:onSowing(1, 2.0, 1, 0)
  setDay(103); cut(sys, 1, 1)
  T.eq("HS P4: the rest of the old crop after a 3-day pause (10 days per period) does not shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  T.eq("HS P5: and the flag stays clear for the new crop", sys.fieldData[1].historyShiftedThisCycle, false)
  g_currentMission.environment.daysPerPeriod = 1
end

-- =====================================================================
-- W. The sowing day tells the rest of the old crop from a new crop
-- =====================================================================
do
  -- The same crop drilled behind the combine, then 2 days of rain (1 day per period).
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(100); cut(sys, 1, 1)
  sys:onSowing(1, 2.0, 1, 0)
  T.eq("HS W0: the first sowing pass of the cycle records its day", sys.fieldData[1].historyCycleSowDay, 100)
  setDay(102); cut(sys, 1, 1)
  T.eq("HS W1: the rest of the old crop 2 days after the sowing does not shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  setDay(103); cut(sys, 1, 1)
  T.eq("HS W2: a cut 3 days (3 periods) after the sowing can be the new crop: it shifts", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
end
do
  -- A sowing over several days: the first pass sets the day.
  g_currentMission.environment.daysPerPeriod = 10
  local sys = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", lastHarvest = 50,
                                        historyShiftedThisCycle = true }) })
  setDay(100); sys:onSowing(1, 3.0, 1, 0)
  setDay(105); sys:onSowing(1, 3.0, 1, 0)
  T.eq("HS W3: a later sowing pass keeps the day of the first pass", sys.fieldData[1].historyCycleSowDay, 100)
  setDay(121); cut(sys, 1, 1)     -- 21 days after the first pass: the first cells can be ready
  T.eq("HS W4: the new crop 2 periods and 1 day after the first pass shifts", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
  g_currentMission.environment.daysPerPeriod = 1
end
do
  -- A mow of the standing crop on the day of the combine harvest. The mow writes
  -- lastCrop and lastHarvest (onMow, not changed here: it does not shift), but the
  -- cycle began with a sowing long before. The mow's day must not hold back the
  -- cycle's one shift.
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(300)
  sys.fieldData[1].lastCrop = "WHEAT"       -- what onMow writes
  sys.fieldData[1].lastHarvest = 300
  cut(sys, 1, 1)
  T.eq("HS W5: a combine cut after a mow on the same day shifts the cycle one time", sys.fieldData[1].lastCrop3, "CANOLA")
  T.eq("HS W6: and sets the flag", sys.fieldData[1].historyShiftedThisCycle, true)
  setDay(301); cut(sys, 1, 1)
  T.eq("HS W6b: and the next day of that harvest does not shift", sys.fieldData[1].lastCrop3, "CANOLA")
end
do
  -- The DAILY growth mode: a crop can be ready 3 days after sowing at any month length.
  local mi = g_currentMission.missionInfo
  g_currentMission.missionInfo = { growthMode = GrowthMode.DAILY }
  g_currentMission.environment.daysPerPeriod = 10
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(100); cut(sys, 1, 1)
  sys:onSowing(1, 2.0, 1, 0)
  setDay(102); cut(sys, 1, 1)
  T.eq("HS W7: DAILY growth: the rest of the old crop 2 days after the sowing does not shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
  setDay(103); cut(sys, 1, 1)
  T.eq("HS W8: DAILY growth: a cut 3 days after the sowing shifts", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
  g_currentMission.missionInfo = mi
  g_currentMission.environment.daysPerPeriod = 1
end

do
  -- An old save (flag nil) loaded during a harvest; the same crop is drilled behind
  -- the combine, and the harvest continues 2 days later.
  local sys = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", lastCrop3 = "CANOLA", lastHarvest = 100 }) })
  setDay(100); sys:onSowing(1, 2.0, 1, 0)
  T.eq("HS W9: a sowing on an old-save field records the day", sys.fieldData[1].historyCycleSowDay, 100)
  setDay(102); cut(sys, 1, 1)
  T.eq("HS W10: and the rest of the old crop 2 days later does not shift", history(sys.fieldData[1]), "WHEAT/BARLEY/CANOLA")
end
do
  -- A sowing pass with no known seed replaces the crop of the cycle (now unknown).
  g_currentMission.environment.daysPerPeriod = 10
  local sys = newSys({ [1] = newField({ lastCrop = "BARLEY", lastCrop2 = "CANOLA", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 1, 0)
  setDay(100); cut(sys, 1, 1)                  -- the wheat harvest
  setDay(102); sys:onSowing(1, 3.0, 2, 0)      -- barley
  setDay(103); sys:onSowing(1, 7.0, nil, 0)    -- a seed that does not resolve
  T.eq("HS W11: a sowing with no known seed clears the crop of the cycle", sys.fieldData[1].historyCycleCrop, nil)
  setDay(130); cut(sys, 1, 1)                  -- wheat, 28 days after the first pass
  T.eq("HS W12: a wheat cut after the sowing window then shifts", history(sys.fieldData[1]), "WHEAT/WHEAT/BARLEY")
  g_currentMission.environment.daysPerPeriod = 1
end

-- =====================================================================
-- R. A cut that depletes nothing does not shift the history
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", lastHarvest = 10 }) })
  setDay(300)
  sys:updateFieldNutrients(1, 2, 1, 0, 0)          -- barley, no area
  T.eq("HS R1: a cut with no area does not shift the history", history(sys.fieldData[1]), "WHEAT/BARLEY/nil")
  T.eq("HS R2: and does not set the flag", sys.fieldData[1].historyShiftedThisCycle, nil)
  local px = g_currentMission.getFruitPixelsToSqm
  g_currentMission.getFruitPixelsToSqm = nil
  local okR = pcall(sys.updateFieldNutrients, sys, 1, 2, 1, 0, 1000)   -- barley, no pixel scale
  g_currentMission.getFruitPixelsToSqm = px
  T.ok("HS R3a: a cut with no pixel scale returns with no error", okR)
  T.eq("HS R3: a cut with no pixel scale does not shift the history", history(sys.fieldData[1]), "WHEAT/BARLEY/nil")
  cut(sys, 1, 2)
  T.eq("HS R4: the next real cut shifts one time", history(sys.fieldData[1]), "BARLEY/WHEAT/BARLEY")
  sys:updateFieldNutrients(1, 1, 1, 0, 0/0)       -- wheat, a NaN area
  T.eq("HS R5: a cut with a NaN area does not shift the history", history(sys.fieldData[1]), "BARLEY/WHEAT/BARLEY")
end

-- =====================================================================
-- F. Legume edge: soybean after wheat across midnight
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", lastHarvest = 1 }) })
  setDay(5); sys:onSowing(1, 10.0, 5, 0)
  setDay(10); cut(sys, 1, 5)
  setDay(11); cut(sys, 1, 5)
  local f = sys.fieldData[1]
  T.eq("HS F1: soybean across midnight shifts one time", history(f), "SOYBEAN/WHEAT/BARLEY")
  T.eq("HS F2: and keeps the legume Bonus", sys:_rotationStatusFor(f.lastCrop, f.lastCrop2), "Bonus")
end

-- =====================================================================
-- G. soilData.xml: the flag saves and loads; an old save loads it as nil
-- =====================================================================
local function fieldIndexOf(handle, id)
  for i = 0, 20 do
    if handle["soilData.field(" .. i .. ")#id"] == id then return i end
  end
end
do
  local src = newSys({
    [1] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", historyShiftedThisCycle = true }),
    [2] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY", historyShiftedThisCycle = false, historyCycleCrop = "BARLEY",
                     historyCycleSowDay = 77 }),
    [3] = newField({ lastCrop = "WHEAT", lastCrop2 = "BARLEY" }),
  })
  local h = {}
  local okS, errS = pcall(src.saveToXMLFile, src, h, "soilData")
  T.ok("HS G0: saveToXMLFile runs (" .. tostring(errS) .. ")", okS)
  local i3 = fieldIndexOf(h, 3)
  T.eq("HS G1: a nil flag writes no attribute", i3 and h["soilData.field(" .. i3 .. ")#historyShiftedThisCycle"], nil)
  local dst = newSys()
  local okL, errL = pcall(dst.loadFromXMLFile, dst, h, "soilData")
  T.ok("HS G2: loadFromXMLFile runs (" .. tostring(errL) .. ")", okL)
  T.eq("HS G3: true saves and loads as true", dst.fieldData[1] and dst.fieldData[1].historyShiftedThisCycle, true)
  T.eq("HS G4: false saves and loads as false", dst.fieldData[2] and dst.fieldData[2].historyShiftedThisCycle, false)
  T.eq("HS G5: nil saves and loads as nil", dst.fieldData[3] and dst.fieldData[3].historyShiftedThisCycle, nil)
  T.eq("HS G6: lastCrop2 still loads", dst.fieldData[1] and dst.fieldData[1].lastCrop2, "BARLEY")
  T.eq("HS G6b: the crop of the cycle saves and loads", dst.fieldData[2] and dst.fieldData[2].historyCycleCrop, "BARLEY")
  T.eq("HS G6c: no crop of the cycle loads as nil", dst.fieldData[3] and dst.fieldData[3].historyCycleCrop, nil)
  T.eq("HS G6d: the sowing day saves and loads", dst.fieldData[2] and dst.fieldData[2].historyCycleSowDay, 77)
  T.eq("HS G6e: no sowing day loads as nil", dst.fieldData[3] and dst.fieldData[3].historyCycleSowDay, nil)
end
do
  -- An old soilData.xml: a field with no flag attribute at all.
  local h = {
    ["soilData#lastUpdateDay"] = 3,
    ["soilData.field(0)#id"] = 7,
    ["soilData.field(0)#lastCrop"] = "WHEAT",
    ["soilData.field(0)#lastCrop2"] = "BARLEY",
    ["soilData.field(0)#lastHarvest"] = 10,
  }
  local dst = newSys()
  local ok, err = pcall(dst.loadFromXMLFile, dst, h, "soilData")
  T.ok("HS G7: an old soilData.xml loads (" .. tostring(err) .. ")", ok)
  T.eq("HS G8: an old soilData.xml loads the flag as nil", dst.fieldData[7] and dst.fieldData[7].historyShiftedThisCycle, nil)
end

-- =====================================================================
-- H. The ledger table: the flag round-trips; an old snapshot gives nil
-- =====================================================================
do
  local src = newSys({
    [1] = newField({ lastCrop = "WHEAT", historyShiftedThisCycle = true }),
    [2] = newField({ lastCrop = "WHEAT", historyShiftedThisCycle = false, historyCycleCrop = "BARLEY", historyCycleSowDay = 77 }),
    [3] = newField({ lastCrop = "WHEAT" }),
  })
  local snap = src:getSoilStateTable()
  local dst = newSys()
  dst:applySoilStateTable(snap)
  T.eq("HS H1: ledger: true round-trips", dst.fieldData[1] and dst.fieldData[1].historyShiftedThisCycle, true)
  T.eq("HS H2: ledger: false round-trips", dst.fieldData[2] and dst.fieldData[2].historyShiftedThisCycle, false)
  T.eq("HS H3: ledger: nil round-trips", dst.fieldData[3] and dst.fieldData[3].historyShiftedThisCycle, nil)
  T.eq("HS H3b: ledger: the crop of the cycle round-trips", dst.fieldData[2] and dst.fieldData[2].historyCycleCrop, "BARLEY")
  T.eq("HS H3c: ledger: the sowing day round-trips", dst.fieldData[2] and dst.fieldData[2].historyCycleSowDay, 77)
  T.eq("HS H3d: ledger: no sowing day gives nil", dst.fieldData[3] and dst.fieldData[3].historyCycleSowDay, nil)
  snap.fields[1].historyShiftedThisCycle = nil
  snap.fields[2].historyShiftedThisCycle = "yes"
  local old = newSys()
  old:applySoilStateTable(snap)
  T.eq("HS H4: ledger: an old snapshot with no key gives nil", old.fieldData[1] and old.fieldData[1].historyShiftedThisCycle, nil)
  T.eq("HS H5: ledger: a value that is not a boolean gives nil", old.fieldData[2] and old.fieldData[2].historyShiftedThisCycle, nil)
end

g_fruitTypeManager = saved.ftm
g_currentMission.environment = saved.env
g_currentMission.getFruitPixelsToSqm = saved.px
MathUtil = saved.MathUtil
getXMLBool, setXMLBool = saved.getXMLBool, saved.setXMLBool
