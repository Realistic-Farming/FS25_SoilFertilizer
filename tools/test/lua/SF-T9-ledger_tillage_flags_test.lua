-- SF-T9-ledger_tillage_flags_test.lua - the StateLedger table round-trip carries the #738
-- tillage flags (tilledSinceHarvest, noTillActive) the XML save and load already write.
-- Without them a ploughed field came back from a ledger load with no flags, and a later
-- no-till crop on it was read as no-till (daily OM credit) when the field had been tilled.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua

local function newSys(fields)
  return setmetatable({
    fieldData = fields or {}, lastUpdateDay = 0,
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
  }, { __index = SoilFertilitySystem })
end

local function base(over)
  local f = { fieldArea = 1.0, nitrogen = 20, phosphorus = 20, potassium = 20,
              organicMatter = 5.0, pH = 6.8, coverageFraction = 0, lastHarvest = 100 }
  for k, v in pairs(over or {}) do f[k] = v end
  return f
end

local function roundTrip(field)
  local src = newSys({ [1] = field })
  local snap = src:getSoilStateTable()
  local dst = newSys()
  dst:applySoilStateTable(snap)
  return dst.fieldData[1], snap
end

-- A: the four flag states survive the round trip.
do
  local a = roundTrip(base({ tilledSinceHarvest = true, noTillActive = false }))
  T.eq("A1 ploughed: tilledSinceHarvest true", a.tilledSinceHarvest, true)
  T.eq("A2 ploughed: noTillActive false", a.noTillActive, false)
  local b = roundTrip(base({ tilledSinceHarvest = false, noTillActive = true }))
  T.eq("A3 no-till: tilledSinceHarvest false", b.tilledSinceHarvest, false)
  T.eq("A4 no-till: noTillActive true", b.noTillActive, true)
  local c = roundTrip(base({ tilledSinceHarvest = true, noTillActive = true }))
  T.eq("A5 both set: tilledSinceHarvest", c.tilledSinceHarvest, true)
  T.eq("A6 both set: noTillActive", c.noTillActive, true)
end

-- B: the snapshot itself holds the keys (what StateLedger stores).
do
  local _, snap = roundTrip(base({ tilledSinceHarvest = true, noTillActive = false }))
  T.eq("B1 snapshot has tilledSinceHarvest", snap.fields[1].tilledSinceHarvest, true)
  T.eq("B2 snapshot has noTillActive", snap.fields[1].noTillActive, false)
end

-- C: an old ledger block without the keys loads as before (flags stay nil, nothing else moves).
do
  local dst = newSys()
  dst:applySoilStateTable({ lastUpdateDay = 5, fields = { [2] = { nitrogen = 30, organicMatter = 4 } } })
  local f = dst.fieldData[2]
  T.ok("C1 old block: tilledSinceHarvest stays nil", f.tilledSinceHarvest == nil)
  T.ok("C2 old block: noTillActive stays nil", f.noTillActive == nil)
  T.near("C3 old block: nitrogen unchanged", f.nitrogen, 30)
  -- a field with neither flag set round-trips to false (the XML route gives false too)
  local g, gsnap = roundTrip(base({}))
  T.eq("C4 unset flags save as false", gsnap.fields[1].noTillActive, false)
  T.eq("C4b unset tilled flag saves as false", gsnap.fields[1].tilledSinceHarvest, false)
  T.eq("C4c unset flags load as false", g.noTillActive, false)
  -- a junk value in a snapshot is ignored, not stored
  local d2 = newSys()
  d2:applySoilStateTable({ lastUpdateDay = 5, fields = { [3] = { nitrogen = 30, noTillActive = "yes", tilledSinceHarvest = 1 } } })
  T.ok("C5 non-boolean noTillActive ignored", d2.fieldData[3].noTillActive == nil)
  T.ok("C6 non-boolean tilledSinceHarvest ignored", d2.fieldData[3].tilledSinceHarvest == nil)
end

-- D: through the real daily entry: a ploughed field reloaded from the ledger gets no
-- no-till OM credit, a no-till field keeps it.
do
  local om = SoilConstants.OM_DYNAMICS
  local function daily()
    local s = setmetatable({}, { __index = SoilFertilitySystem })
    s.vmAvailable = function() return false end
    s.settings = {}
    s._dailyBatchDay = 100
    s._dailyBatchSeason = 2
    s.herbicideAppliedDay = {}
    s.getFieldInfo = function() return { yieldEfficiency = 0 } end
    return s
  end
  local plough = roundTrip(base({ tilledSinceHarvest = true, noTillActive = false }))
  local notill = roundTrip(base({ tilledSinceHarvest = false, noTillActive = true }))
  local s = daily()
  s:_processOneDailyField(1, plough)
  s:_processOneDailyField(2, notill)
  local credit = om.NO_TILL_DAILY_CREDIT / g_currentMission.environment.daysPerPeriod
  T.near("D1 reloaded no-till field earns exactly the credit over the ploughed one",
         notill.organicMatter - plough.organicMatter, credit, 1e-6)
  T.ok("D2 the ploughed field is not credited", plough.organicMatter < 5.0)
end

-- E: save, XML-style flag parity: the table writes what the XML writes (booleans, always present).
do
  local _, snap = roundTrip(base({}))
  T.eq("E1 type of saved tilledSinceHarvest", type(snap.fields[1].tilledSinceHarvest), "boolean")
  T.eq("E2 type of saved noTillActive", type(snap.fields[1].noTillActive), "boolean")
end
