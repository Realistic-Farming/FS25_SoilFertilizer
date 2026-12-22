-- SF-1198 growth hold and growth credit writes OFF (decision R-153, sasha-rf on #1198).
-- Both modules' _strokeBucket changed 0 of 104 points while reporting success, and a correct
-- write would start both effects untuned. The shipped value of GrowthBlock.WRITES_ENABLED and
-- GrowthCredit.WRITES_ENABLED is false. The bar goes through the real entries the manager
-- dispatch and Time Guard call: onStartGrowthPeriod, onFinishedGrowthPeriod, runDailyPass,
-- getGrowthSurfaceWitness. Each OFF row has an ON control on the same fixture, so a row that
-- never reaches the code cannot pass.
--!load: src/utils/Logger.lua, src/maps/SoilValueMaps.lua, src/ViabilityMask.lua, src/integrations/OptionScalingResolver.lua, src/GrowthBlock.lua, src/GrowthCredit.lua

local oldMission = g_currentMission
g_currentMission = { getIsServer = function() return true end,
                     missionInfo = { growthMode = GrowthMode.SEASONAL } }

local plan = {
  planId = 'p1', planContentHash = 'h', polygonUnionFingerprint = 'g',
  farmlandInputRevision = 1, unscopedInputRevision = 1, settingsFingerprint = '', regions = {},
}
local function vmFixture()
  return { available = true,
    getGrowthInputToken = function() return { farmlandRevision = 1, unscopedRevision = 1 } end }
end
local function newBlock()
  local gb = GrowthBlock.new({
    soilSystem = { valueMaps = vmFixture(), fieldData = { [7] = {} },
                   _getFarmlandPolygons = function() return {} end },
    viability = { getCellGrowthInfo = function() return { blocked = true } end },
    getGrowthEligibleRegionPlan = function() return plan end,
  })
  gb:initialize()
  gb._captureGeneration = 3
  gb._envelope = GrowthBlock.openBracket(4, true, 'SEASONAL', 3, {
    { farmlandId = 7, planId = 'p1', planContentHash = 'h', polygonUnionFingerprint = 'g',
      farmlandInputRevision = 1, unscopedInputRevision = 1, transitionCount = 1, stale = false },
  })
  return gb
end
local function newCredit()
  local gc = GrowthCredit.new({
    soilSystem = { fieldData = { [7] = true }, valueMaps = vmFixture(),
                   _getFarmlandPolygons = function() return {} end },
    getGrowthEligibleRegionPlan = function() return plan end,
  })
  gc:initialize()
  return gc
end

T.eq("shipped GrowthBlock value is off", GrowthBlock.WRITES_ENABLED, false)
T.eq("shipped GrowthCredit value is off", GrowthCredit.WRITES_ENABLED, false)

-- Growth hold, shipped value: START does nothing, FINISHED restores nothing.
do
  local gb = newBlock()
  T.eq("hold off: isLive false", gb:isLive(), false)
  gb:onStartGrowthPeriod(5)
  T.eq("hold off: START does not advance the bracket", gb._envelope.lastStartPeriod, 4)
  local restores = 0
  gb._restoreBracket = function() restores = restores + 1; return true end
  local outcome = gb:onFinishedGrowthPeriod(4, false)
  T.eq("hold off: FINISHED restores nothing", restores, 0)
  T.eq("hold off: FINISHED closes the bracket locked", outcome, GrowthBlock.CLOSE_LOCKED)
  T.eq("hold off: the envelope is cleared", gb._envelope, nil)
  T.eq("hold off: no growth surface witness", gb:getGrowthSurfaceWitness(7, 10, 10), nil)
end

-- Growth hold, control (value on): the same fixture reaches START and the restore.
do
  local prev = GrowthBlock.WRITES_ENABLED
  GrowthBlock.WRITES_ENABLED = true
  local gb = newBlock()
  gb:onStartGrowthPeriod(5)
  T.eq("hold on (control): START advances the bracket", gb._envelope.lastStartPeriod, 5)
  local restores = 0
  gb._restoreBracket = function() restores = restores + 1; return true end
  gb:onFinishedGrowthPeriod(5, false)
  T.eq("hold on (control): FINISHED restores", restores, 1)
  GrowthBlock.WRITES_ENABLED = prev
end

-- Growth credit, shipped value: no bracket, no daily accrual, no spend, no bank read.
do
  local gc = newCredit()
  T.eq("credit off: isLive false", gc:isLive(), false)
  gc:onStartGrowthPeriod(4)
  T.eq("credit off: START opens no bracket", #gc._brackets.open, 0)
  local accrued, spent = 0, 0
  gc._accrueFarmland = function() accrued = accrued + 1; return true end
  gc._spendBracket = function() spent = spent + 1; return false end
  T.eq("credit off: daily pass accrues nothing", gc:runDailyPass({ daysPerPeriod = 1 }), 0)
  T.eq("credit off: _accrueFarmland never called", accrued, 0)
  gc:onFinishedGrowthPeriod(4, false)
  T.eq("credit off: FINISHED spends nothing", spent, 0)
  T.eq("credit off: no bank read", gc:readCreditAt(7, 10, 10), nil)
end

-- Growth credit, control (value on): START opens the bracket and FINISHED spends it.
do
  local prev = GrowthCredit.WRITES_ENABLED
  GrowthCredit.WRITES_ENABLED = true
  local gc = newCredit()
  gc:onStartGrowthPeriod(4)
  T.eq("credit on (control): START opens a bracket", #gc._brackets.open, 1)
  local spent = 0
  gc._spendBracket = function() spent = spent + 1; return false end
  gc:onFinishedGrowthPeriod(4, false)
  T.eq("credit on (control): FINISHED spends", spent, 1)
  GrowthCredit.WRITES_ENABLED = prev
end

g_currentMission = oldMission
