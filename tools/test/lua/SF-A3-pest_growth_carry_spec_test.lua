-- SF-A3-pest_growth_carry_spec_test.lua: the pest carry-over feeds the in-season model
-- (spec SF-A3 pest growth, section 7 rules 1 and 2; acceptance G6 and G18).
--
-- The carry-over PR makes a group share of the pressure stay in the field at the host end and
-- gives it to the next host: the same group in full (into pestPressure), another group a fifth.
-- This PR changes one rule of it: another group's fifth goes into pestGeneralist as well as
-- pestPressure, so it does not multiply and a foliar spray does not reach it. Host start also
-- starts the growth state (J 0, E 0.5, no residual, no frozen keep); host end and the level rule
-- zero pestGeneralist with pestPressure.
--
-- ENTRY-POINT BAR: the real daily pass (_processOneDailyField) with the real carry-over rules and
-- the real growth; only the host read is stubbed (_hostStep returns the event the read would give,
-- and sets hostCrop / hostLive / the growth state as the read sets them).
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/DiseaseSystem.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end

local GROUP_N = 0
local function group(name, fn)
  GROUP_N = GROUP_N + 1
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " ran to its end without a Lua error", false, tostring(err)) end
end

local function newSys(dpm, T)
  g_currentMission = { environment = { currentDay = 1, currentMonotonicDay = 1, daysPerPeriod = dpm or 3,
                                       currentSeason = 2, currentPeriod = 4 }, missionInfo = {}, time = 0 }
  FieldSentry_API, FieldSentry_Core = nil, nil
  local sys = setmetatable({ fieldData = {}, settings = Settings.new({}), _dailyBatchDay = 1, _dailyBatchSeason = 2,
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {} }, { __index = SoilFertilitySystem })
  sys.getEffectiveRainScale = function() return 0 end
  sys.pestYearBands = { cereal = 1, maize = 1, pulse = 1, brassica = 1, potato = 1 }
  sys._pestBatchTemp = T or 22
  sys._carryElapsedMonths = function(_, f) f._carryMonths = 0; return 0 end
  sys.NEXT = {}
  -- the host read, stubbed: the next event and the state it leaves on the field
  sys._hostStep = function(self, _fid, f)
    local ev = table.remove(self.NEXT, 1) or {}
    if ev.started then f.hostCrop, f.hostLive = ev.started, true end
    if ev.ended and not ev.started then f.hostCrop, f.hostLive = nil, false end
    if ev.state then f.hostGrowthState, f.hostMinHarvestState = ev.state, ev.mh end
    return { ended = ev.ended, started = ev.started, pendingEnd = ev.pendingEnd == true }
  end
  return sys
end
local function pass(sys, f, ev) sys.NEXT[#sys.NEXT + 1] = ev or {}; sys:_processOneDailyField(1, f) end

-- G18: same group, through the host end, the host start and the first growth pass
group("G18", function()
  local sys = newSys(3, 22)
  local f = sys:getOrCreateField(1, true)
  f.hostCrop, f.hostLive, f.pestPressure, f.pestGeneralist = "maize", true, 20, 0
  f.pestInjury, f.pestInjuryFruit, f.pestEnemies = 5, "maize", 0.9
  pass(sys, f, { ended = "maize" })
  T.near("G18.1 [reached] maize host end at 20 makes a carry of 10", sys:_pestCarryEffective(f), 10, 1e-6)
  T.eq("G18.2 the pressure is 0 after the host end", f.pestPressure, 0)
  T.eq("G18.3 and the generalist part is 0", f.pestGeneralist, 0)
  pass(sys, f, { started = "maize", state = 3, mh = 7 })
  -- one pass of 1/3 month at 22 C on maize at state 3 of 7: from 10 it grows to about 12;
  -- from 0 it would be immigration only (about 0.09)
  T.ok("G18.4 NAMED: the next maize starts at the carry 10 and grows from it, not from 0 (" .. f.pestPressure .. ")",
       f.pestPressure > 11 and f.pestPressure < 13)
  T.eq("G18.5 a same-group carry is the field's own population (generalist 0)", f.pestGeneralist, 0)
  T.ok("G18.6 host start reset J (the old crop's 5): after one pass J is small (" .. f.pestInjury .. ")", f.pestInjury < 0.05)
  T.near("G18.7 host start set enemies to 0.5: one third of a month later 1 - 0.5 e^-1/3",
         f.pestEnemies, 1 - 0.5 * math.exp(-1 / 3), 1e-9)
end)

-- G6: another group's carry goes into pestGeneralist and pestPressure, a fifth
group("G6", function()
  local sys = newSys(3, 0)                       -- below every Tb: no own growth
  local f = sys:getOrCreateField(1, true)
  f.hostCrop, f.hostLive, f.pestPressure, f.pestGeneralist = "maize", true, 40, 0
  pass(sys, f, { ended = "maize" })
  T.near("G6.5 [reached] a maize carry of 20", sys:_pestCarryEffective(f), 20, 1e-6)
  f.insecticideMonthsLeft, f.frozenPestKeep, f.frozenPestKeepFruit, f.pestInjury = 0.2, 0.9, "maize", 3
  sys:_processOneDailyField(1, f) -- a bare day
  sys.NEXT[1] = { started = "soybean", state = 4, mh = 7 }
  sys:_processOneDailyField(1, f)
  T.near("G6.6 NAMED: maize carry 20 into soybean: pestGeneralist 4 (less one pass of decay)", f.pestGeneralist, 4 * math.exp(-math.log(2) / 3), 1e-6)
  T.near("G6.7 NAMED: and pestPressure the same (no own population yet)", f.pestPressure, f.pestGeneralist, 1e-9)
  T.ok("G6.8 the carry stays for a later host of its group", sys:_pestCarryEffective(f) > 19)
  T.eq("G6.9 host start: J 0", f.pestInjury, 0)
  T.eq("G6.10 host start: the residual from before the host is gone", f.insecticideMonthsLeft, 0)
  T.eq("G6.11 host start: no frozen keep", f.frozenPestKeep, nil)
  T.eq("G6.12 host start: the injured crop is the new host", f.pestInjuryFruit, "soybean")
  local g0 = f.pestGeneralist
  f.sessionCoverageFraction = 1
  sys:_pestSpray(f, 1, 1)
  T.near("G6.13 a spray leaves the generalist part", f.pestGeneralist, g0, 1e-12)
end)

-- a host end that waits for the combine (pendingEnd): no growth on that pass
group("PE", function()
  local sys = newSys(3, 22)
  local f = sys:getOrCreateField(1, true)
  f.hostCrop, f.hostLive, f.pestPressure, f.pestGeneralist = "maize", true, 20, 0
  f.hostGrowthState, f.hostMinHarvestState = 4, 7
  pass(sys, f, { pendingEnd = true })
  T.eq("PE1 NAMED: no growth on the pass where the host end waits for the combine", f.pestPressure, 20)
  pass(sys, f, {})
  T.ok("PE2 [reached] the next pass grows again", f.pestPressure > 20)
end)

-- host start with the pest setting off: the growth state still starts again
group("HS", function()
  local sys = newSys(3, 22)
  local f = sys:getOrCreateField(1, true)
  f.hostCrop, f.hostLive, f.pestPressure = "wheat", true, 10
  f.pestInjury, f.pestInjuryFruit, f.frozenPestKeep, f.frozenPestKeepFruit, f.pestEnemies = 4, "wheat", 0.9, "wheat", 0.9
  sys.settings.pestPressure = false
  pass(sys, f, { ended = "wheat" })
  pass(sys, f, { started = "canola", state = 2, mh = 9 })
  T.eq("HS1 NAMED: setting off on the host-start day: the injured crop is the new host", f.pestInjuryFruit, "canola")
  T.eq("HS2 J starts again", f.pestInjury, 0)
  T.eq("HS3 the last crop's frozen keep is gone", f.frozenPestKeep, nil)
  T.eq("HS4 natural enemies start at 0.5", f.pestEnemies, 0.5)
end)

-- the same crop sown again: the host step's resow rule emits an end and a start of the
-- same fruit on one pass; the season starts again and the carry-over is made and taken
group("RW", function()
  local sys = newSys(3, 22)
  local f = sys:getOrCreateField(1, true)
  f.hostCrop, f.hostLive, f.pestPressure, f.pestGeneralist = "wheat", true, 10, 0
  f.pestInjury, f.pestInjuryFruit, f.frozenPestKeep, f.frozenPestKeepFruit = 5, "wheat", 0.93, "wheat"
  pass(sys, f, { ended = "wheat", started = "wheat", state = 1, mh = 8 })
  T.eq("RW1 NAMED: wheat after wheat on one pass: last season's frozen keep is gone", f.frozenPestKeep, nil)
  T.ok("RW2 and J starts again (" .. f.pestInjury .. ")", f.pestInjury < 0.05)
  -- from 3, one pass of 1/3 month at 22 C at the autumn-aphid stage gives about 4.4; from
  -- 0 it would be immigration only (about 0.16)
  T.ok("RW3 the new wheat starts from the cereal carry-over (10 x 0.3 = 3), then one pass (" .. f.pestPressure .. ")",
       f.pestPressure > 3 and f.pestPressure < 5)
end)

-- the level rule zeroes the generalist part with the pressure
group("LR", function()
  local sys = newSys(3, 22)
  local f = sys:getOrCreateField(1, true)
  f.hostLive, f.hostCrop, f.lastCrop = false, nil, "WHEAT"
  f.pestPressure, f.pestGeneralist = 12, 3
  pass(sys, f, {})
  T.eq("LR1 no host and pressure above 0: the level rule makes a carry; pressure 0", f.pestPressure, 0)
  T.eq("LR2 and the generalist part 0", f.pestGeneralist, 0)
end)

T.summary()
