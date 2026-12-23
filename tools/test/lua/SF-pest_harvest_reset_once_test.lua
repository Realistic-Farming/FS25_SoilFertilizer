-- SF-pest_harvest_reset_once_test.lua: a harvest multiplies the pest pressure by
-- HARVEST_RESET_FRACTION (0.60) one time, not one time for each cut.
--
-- THE BUG. onHarvest runs once for each frame of cutting (HookManager calls it from
-- the Combine.addCutterArea wrapper). It multiplied pestPressure by 0.60 on each
-- call, with no guard. One helper harvest of a 0.96 ha wheat field called it 2,970
-- times, and 0.60 to the power 2,970 is 0. So every harvest set the pests to 0, and
-- the #737 steady state (P = A / (1 - 0.60) = 21.3, one reset a year) never came.
--
-- THE FIX. A per-field flag, pestHarvestResetDone: the first onHarvest of a crop
-- cycle applies the 0.60 and sets it; onSowing clears it (the same cycle boundary
-- as the #598 yield freeze). It is saved in soilData.xml and in the ledger table,
-- so a save in the middle of a harvest does not give a second reset.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/DiseaseSystem.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/PositionalPH.lua

local saved = { ftm = g_fruitTypeManager, env = g_currentMission.environment,
                px = g_currentMission.getFruitPixelsToSqm, MathUtil = MathUtil,
                getXMLBool = getXMLBool, setXMLBool = setXMLBool }
-- The prelude's XML mock has no bool pair; the save and the load use it.
getXMLBool = getXMLBool or function(h, key) if h then return h[key] end end
setXMLBool = setXMLBool or function(h, key, v) if h then h[key] = v end end

local FRUITS = {
  [1] = { index = 1, name = "WHEAT" },
  [2] = { index = 2, name = "BARLEY" },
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

local function newSys(fields, pestOn)
  if pestOn == nil then pestOn = true end
  return setmetatable({
    fieldData = fields or {}, lastUpdateDay = 0, harvestListeners = {},
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
    settings = { enabled = true, nutrientCycles = true, cropRotation = true, pestPressure = pestOn },
  }, { __index = SoilFertilitySystem })
end

local function newField(t)
  local f = { fieldArea = 10.0, nitrogen = 80, phosphorus = 60, potassium = 60,
              organicMatter = 3.0, pH = 6.5, lastCrop = "BARLEY", lastHarvest = 1 }
  for k, v in pairs(t or {}) do f[k] = v end
  return f
end

-- n cuts of one harvest, each through the real onHarvest (a small area per cut).
local function harvest(sys, fieldId, n, fruit)
  for _ = 1, n do
    sys:onHarvest(fieldId, fruit or 1, 1, 1, 10)
  end
end

local pp = SoilConstants.PEST_PRESSURE
local F = pp.HARVEST_RESET_FRACTION

-- =====================================================================
-- 1. One harvest of 300 cuts resets the pressure one time (30 -> 18)
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ pestPressure = 30, insecticideDaysLeft = 9 }) })
  setDay(10)
  harvest(sys, 1, 300)
  local f = sys.fieldData[1]
  T.near("PH 1a: 300 cuts of one harvest: pest 30 -> 18.0 (one 0.60 reset)", f.pestPressure, 18.0, 1e-9)
  T.eq("PH 1b: the flag is set after the first cut", f.pestHarvestResetDone, true)
  T.eq("PH 1c: insecticideDaysLeft is 0 after the harvest", f.insecticideDaysLeft, 0)
  -- Pests grow during a harvest that takes days; the later cuts do not reset again.
  setDay(11)
  f.pestPressure = 20
  harvest(sys, 1, 50)
  T.near("PH 1d: the same harvest past midnight does not reset again", f.pestPressure, 20, 1e-9)
  setDay(15)
  harvest(sys, 1, 50)
  T.near("PH 1e: the same harvest after a 4-day pause does not reset again", f.pestPressure, 20, 1e-9)
  -- The insecticide counter is a counter reset: it stays 0 on each cut (idempotent).
  f.insecticideDaysLeft = 7
  harvest(sys, 1, 1)
  T.eq("PH 1f: a later cut of the harvest still clears the insecticide counter", f.insecticideDaysLeft, 0)
end

-- =====================================================================
-- 2. A sowing opens a new crop cycle: the next harvest resets one more time
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ pestPressure = 30 }) })
  setDay(10)
  harvest(sys, 1, 300)
  local f = sys.fieldData[1]
  T.near("PH 2a: first harvest: 30 -> 18", f.pestPressure, 18.0, 1e-9)
  setDay(40)
  sys:onSowing(1, 10.0, 1, 0)
  T.eq("PH 2b: onSowing clears the flag", sys.fieldData[1].pestHarvestResetDone, nil)
  T.near("PH 2c: onSowing does not change the pressure", f.pestPressure, 18.0, 1e-9)
  setDay(300)
  harvest(sys, 1, 300)
  T.near("PH 2d: the next harvest resets one time: 18 -> 10.8", f.pestPressure, 10.8, 1e-9)
  T.eq("PH 2e: and sets the flag again", f.pestHarvestResetDone, true)
end

-- =====================================================================
-- 3. Two fields harvested in turn: each resets one time
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ pestPressure = 30 }), [2] = newField({ pestPressure = 50 }) })
  setDay(10)
  for _ = 1, 150 do
    harvest(sys, 1, 1)
    harvest(sys, 2, 1)
  end
  T.near("PH 3a: field 1 resets one time: 30 -> 18", sys.fieldData[1].pestPressure, 30 * F, 1e-9)
  T.near("PH 3b: field 2 resets one time: 50 -> 30", sys.fieldData[2].pestPressure, 50 * F, 1e-9)
  -- A third field that no combine touched keeps its pressure and has no flag.
  local sys2 = newSys({ [1] = newField({ pestPressure = 30 }), [3] = newField({ pestPressure = 40 }) })
  harvest(sys2, 1, 10)
  T.near("PH 3c: a field that is not harvested keeps its pressure", sys2.fieldData[3].pestPressure, 40, 1e-9)
  T.eq("PH 3d: and has no flag", sys2.fieldData[3].pestHarvestResetDone, nil)
  -- A sowing on one field does not open the cycle of another field.
  sys:onSowing(1, 10.0, 1, 0)
  harvest(sys, 2, 10)
  T.near("PH 3e: a sowing on field 1 does not give field 2 a second reset", sys.fieldData[2].pestPressure, 50 * F, 1e-9)
end

-- =====================================================================
-- 4. A save and a load in the middle of a harvest: no second reset
-- =====================================================================
local function fieldIndexOf(handle, id)
  for i = 0, 20 do
    if handle["soilData.field(" .. i .. ")#id"] == id then return i end
  end
end
do
  -- 4a. soilData.xml
  local sys = newSys({ [1] = newField({ pestPressure = 30 }) })
  setDay(10)
  harvest(sys, 1, 100)
  local h = {}
  local okS, errS = pcall(sys.saveToXMLFile, sys, h, "soilData")
  T.ok("PH 4a: saveToXMLFile runs (" .. tostring(errS) .. ")", okS)
  local i1 = fieldIndexOf(h, 1)
  T.eq("PH 4b: the set flag is written to soilData.xml", i1 and h["soilData.field(" .. i1 .. ")#pestHarvestResetDone"], true)
  local dst = newSys()
  local okL, errL = pcall(dst.loadFromXMLFile, dst, h, "soilData")
  T.ok("PH 4c: loadFromXMLFile runs (" .. tostring(errL) .. ")", okL)
  T.eq("PH 4d: the flag loads as true", dst.fieldData[1] and dst.fieldData[1].pestHarvestResetDone, true)
  T.near("PH 4e: the pressure loads as 18", dst.fieldData[1] and dst.fieldData[1].pestPressure, 18.0, 1e-6)
  harvest(dst, 1, 200)
  T.near("PH 4f: after a load, the rest of the harvest does not reset again", dst.fieldData[1].pestPressure, 18.0, 1e-6)
  -- And the loaded cycle still ends at the next sowing.
  setDay(40); dst:onSowing(1, 10.0, 1, 0)
  setDay(200); harvest(dst, 1, 10)
  T.near("PH 4g: after a load and a sowing, the next harvest resets", dst.fieldData[1].pestPressure, 18.0 * F, 1e-6)
end
do
  -- 4h. The ledger table (StateLedger payload)
  local sys = newSys({ [1] = newField({ pestPressure = 30 }) })
  setDay(10)
  harvest(sys, 1, 100)
  local snap = sys:getSoilStateTable()
  T.eq("PH 4h: the ledger table carries the set flag", snap.fields[1] and snap.fields[1].pestHarvestResetDone, true)
  local led = newSys()
  led:applySoilStateTable(snap)
  T.eq("PH 4i: the ledger restore gives the flag true", led.fieldData[1] and led.fieldData[1].pestHarvestResetDone, true)
  harvest(led, 1, 200)
  T.near("PH 4j: after a ledger restore, the rest of the harvest does not reset again", led.fieldData[1].pestPressure, 18.0, 1e-9)
end
do
  -- 4k. A field with no flag writes no attribute and no ledger key; both load as nil,
  -- so its next harvest resets one time (an old save behaves as a new cycle).
  local src = newSys({ [3] = newField({ pestPressure = 40 }) })
  local h = {}
  pcall(src.saveToXMLFile, src, h, "soilData")
  local i3 = fieldIndexOf(h, 3)
  T.ok("PH 4k: the field is in the save", i3 ~= nil)
  T.eq("PH 4l: a clear flag writes no attribute", i3 and h["soilData.field(" .. i3 .. ")#pestHarvestResetDone"], nil)
  local dst = newSys()
  pcall(dst.loadFromXMLFile, dst, h, "soilData")
  T.eq("PH 4m: a clear flag loads as nil", dst.fieldData[3] and dst.fieldData[3].pestHarvestResetDone, nil)
  local snap = src:getSoilStateTable()
  T.eq("PH 4n: a clear flag puts no key in the ledger table", snap.fields[3] and snap.fields[3].pestHarvestResetDone, nil)
  snap.fields[3].pestHarvestResetDone = "yes"
  local led = newSys()
  led:applySoilStateTable(snap)
  T.eq("PH 4o: a ledger value that is not true restores as nil", led.fieldData[3] and led.fieldData[3].pestHarvestResetDone, nil)
  -- An old soilData.xml: no attribute at all.
  local old = {
    ["soilData#lastUpdateDay"] = 3,
    ["soilData.field(0)#id"] = 7,
    ["soilData.field(0)#pestPressure"] = 25,
  }
  local o = newSys()
  local ok, err = pcall(o.loadFromXMLFile, o, old, "soilData")
  T.ok("PH 4p: an old soilData.xml loads (" .. tostring(err) .. ")", ok)
  T.eq("PH 4q: an old soilData.xml loads the flag as nil", o.fieldData[7] and o.fieldData[7].pestHarvestResetDone, nil)
  harvest(o, 7, 50)
  T.near("PH 4r: and its next harvest resets one time (25 -> 15)", o.fieldData[7].pestPressure, 15, 1e-6)
end

-- =====================================================================
-- 5. The pest setting is off: no change, and the flag is not set
-- =====================================================================
do
  local sys = newSys({ [1] = newField({ pestPressure = 30, insecticideDaysLeft = 9 }) }, false)
  harvest(sys, 1, 300)
  local f = sys.fieldData[1]
  T.near("PH 5a: setting off: the pressure does not change", f.pestPressure, 30, 1e-9)
  T.eq("PH 5b: setting off: the flag is not set", f.pestHarvestResetDone, nil)
  T.eq("PH 5c: setting off: the insecticide counter is not touched (today's gate)", f.insecticideDaysLeft, 9)
end

-- =====================================================================
-- 6. Invariants: no record, no crash; the #737 constant stays
-- =====================================================================
do
  local sys = newSys({})
  local ok = pcall(harvest, sys, 99, 5)
  T.ok("PH 6a: a cut on a field with no record does not raise", ok)
  T.near("PH 6b: the #737 reset fraction stays 0.60", F, 0.60, 1e-12)
end

g_fruitTypeManager = saved.ftm
g_currentMission.environment = saved.env
g_currentMission.getFruitPixelsToSqm = saved.px
MathUtil = saved.MathUtil
getXMLBool, setXMLBool = saved.getXMLBool, saved.setXMLBool

T.summary()
