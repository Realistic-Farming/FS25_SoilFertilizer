-- SF-1206-monthly_capture_entry_test.lua
--
-- #1206: the per-square yield capture (ZoneYield) did not run at the monthly growth step, so
-- the 0.70 to 1.15 yield limit never applied in normal play, and the field forecast and the
-- harvest disagreed once a capture did run.
--
-- THE DEFECT (development c03fc5eb):
--   * The growth step calls ZoneYield:onFinishedGrowthPeriod, which queued a capture only for a
--     farmland whose region plan was CURRENT. The plan pass is daily and sliced (#1128), and a
--     daily N, P or K write with no farmland (applyDeltaToPolygon with no growth domain) makes
--     every plan stale until the next pass commits. At the growth step the plan was missing
--     (first steps after a load) or stale, so the capture queued nothing and was never tried
--     again. Every harvest took the field-average fallback.
--   * The monitor forecast (getFieldInfo.yieldEfficiency) showed the field average, 50 on a
--     poor field. With a capture the harvest applies the limited value, 70.
--
-- THE DECISION (maintainer, issue #1206): the capture runs at the growth step, and the forecast
-- shows the number the harvest applies, so the forecast equals the grain the combine receives.
--
-- THE ENTRY POINT of every group is the growth step itself: MessageCenter:publish of
-- FINISHED_GROWTH_PERIOD reaches the REAL SoilFertilityManager:onGrowthFinished through the
-- subscription the REAL SoilFertilityManager:registerGrowthFamilyDispatch files. Nothing sets
-- a plan, a receipt or a revision by hand. The plans are the REAL ViabilityMask passes over a
-- map of three owned fields; the revisions are the REAL SoilValueMaps growth-input family
-- (establishGrowthInputRevisions, _observeGrowthWrite, getGrowthInputToken); the stale plan is
-- made by the same unscoped N write the daily flush makes. The frames after the step are the
-- two calls SoilFertilityManager:update makes in its order (zoneYield:advanceJobs, then
-- viability:stepPass); update() itself is not loaded (its closure is the whole mod). The harvest
-- is the REAL installZoneYieldCutterHook wrapper over a harvester modelled as in MAINT-210, and
-- the forecast is the REAL SoilFertilitySystem:getFieldInfo.
--
-- MODELLED: the density-map value reads and writes (a 4 m cell store), the polygon mean read
-- (the cell under the cut), the fruit reads, FieldState, the cutter and the combine. Frame time,
-- the real GRLE bytes and the real engine growth system are in-game proof, not proved here.
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/maps/SoilValueMaps.lua, src/ViabilityMask.lua, src/integrations/OptionScalingResolver.lua, src/ZoneYield.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/PositionalPH.lua, src/hooks/HookManager.lua, src/HarvestContractUnderwrite.lua, src/SoilFertilityManager.lua

SoilLogger.info = function() end
SoilLogger.warning = function() end
SoilLogger.debug = function() end

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end
local function near(a, b, eps) return type(a) == "number" and math.abs(a - b) < (eps or 1e-6) end

local WHEAT = 14
local CUT = 10
local GRAIN = 4
local LPA = 2.0
local POOR, MEDIUM, GOOD, BLOCKED, BARE = 22, 8, 7, 9, 11
-- x0 of each field's 40 m square; z 40..80.
local X0 = { [POOR] = 0, [MEDIUM] = 100, [GOOD] = 200, [BLOCKED] = 300, [BARE] = 400 }
-- Nitrogen, phosphorus, potassium and organic matter on each field.
-- POOR: 25/15/15 on wheat (moderate tier, scale 1.0): deficits 0.5, 0.7, 0.7, mean 0.633, penalty
--       capped at MAX_PENALTY 0.50, so 0.50 field average; the limit lifts it to 0.70.
-- MEDIUM: 40/40/40: inside the band (0.80 with the shared tier targets).
-- GOOD: 60/60/60: 1.00.
-- BLOCKED: N 10 (below the 20 that blocks growth squares) with P and K 15: 0.50, no capture squares.
local SOIL = {
  [POOR]    = { 25, 25, 15, 15 },
  [MEDIUM]  = { 40, 40, 40, 3.5 },
  [GOOD]    = { 60, 60, 60, 3.5 },
  [BLOCKED] = { 10, 10, 15, 15 },
  [BARE]    = { 60, 60, 60, 3.5 },
}
SOIL[POOR] = { 25, 15, 15, 3.5 }
SOIL[BLOCKED] = { 10, 15, 15, 3.5 }

local WORLD = {}
local function fieldAt(x)
  for id, x0 in pairs(X0) do if x >= x0 and x <= x0 + 40 then return id end end
  return 0
end

-- ── engine enums and models ─────────────────────────────────────────────────
FruitType = { UNKNOWN = 0 }
FieldGroundType = { NONE = 0 }
AccessHandler = { EVERYONE = 0, NOBODY = 255 }
MessageType = { START_GROWTH_PERIOD = "START_GROWTH_PERIOD", FINISHED_GROWTH_PERIOD = "FINISHED_GROWTH_PERIOD" }

-- MessageCenter, modelled on MessageCenter.lua:27-68 and its publish (callback(target, ...)).
local MC = { subs = {} }
function MC:subscribe(messageType, callback, target)
  local list = self.subs[messageType] or {}
  self.subs[messageType] = list
  list[#list + 1] = { callback = callback, target = target }
end
function MC:unsubscribe(messageType, target)
  local list = self.subs[messageType] or {}
  for i = #list, 1, -1 do if list[i].target == target then table.remove(list, i) end end
end
function MC:publish(messageType, ...)
  for _, s in ipairs(self.subs[messageType] or {}) do s.callback(s.target, ...) end
end

local function wheatDesc()
  return { index = WHEAT, name = "WHEAT", terrainDataPlaneId = 5, startStateChannel = 0, numStateChannels = 4,
           cutState = 9, numGrowthStates = 8, minHarvestingGrowthState = 6, maxHarvestingGrowthState = 8,
           minForageGrowthState = 0, regrows = false, fillType = { title = "Wheat" },
           getIsCut = function() return false end, getIsWithered = function() return false end }
end

function getWorldTranslation(node) return node.x, 0, node.z end

local function install()
  g_fruitTypeManager = {
    getFruitTypeByIndex = function(_, i) if i == WHEAT then return wheatDesc() end return nil end,
    getFruitTypeByName = function(_, n) if n == "WHEAT" then return wheatDesc() end return nil end,
    getFruitTypeAreaLiters = function(_, fruit, area) if fruit ~= WHEAT then return 0 end return area * LPA end,
  }
  FSDensityMapUtil = {
    getFruitArea = function(fruit, sx, sz)
      local id = fieldAt(sx)
      local f = WORLD.fields[id]
      if f ~= nil and f.fruit == fruit and f.standing > 0 then return f.standing end
      return 0
    end,
    getFruitTypeIndexAtWorldPos = function(x, _z)
      local f = WORLD.fields[fieldAt(x)]
      if f ~= nil and f.fruit ~= nil and f.standing > 0 then return f.fruit, 6 end
      return nil, nil
    end,
  }
  g_fieldManager = { fields = {}, getFieldAtWorldPosition = function(_, x, _z)
    local id = fieldAt(x)
    if id > 0 then return { farmland = { id = id } } end
    return nil
  end }
  for id, x0 in pairs(X0) do
    g_fieldManager.fields[#g_fieldManager.fields + 1] = { farmland = { id = id }, posX = x0 + 20, posZ = 60 }
  end
  g_farmlandManager = {
    getFarmlandAtWorldPosition = function(_, x, _z) local id = fieldAt(x); return id > 0 and { id = id } or nil end,
    getFarmlandIdAtWorldPosition = function(_, x, _z) return fieldAt(x) end,
    getFarmlandOwner = function() return 1 end,
    farmlands = (function() local t = {} for id in pairs(X0) do t[id] = { id = id } end return t end)(),
  }
  FieldState = {}
  FieldState.__index = FieldState
  function FieldState.new()
    return setmetatable({ isValid = false, fruitTypeIndex = FruitType.UNKNOWN, growthState = 0 }, FieldState)
  end
  function FieldState:update(x, z)
    self.isValid = true
    local fruit, state = FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
    self.fruitTypeIndex = fruit or FruitType.UNKNOWN
    self.growthState = state or 0
  end
end

-- ── the harvester, as MAINT-210 models it (Cutter.lua :584-666, :729-840) ──────
Cutter = {}
function Cutter:processCutterArea(workArea, _dt)
  local spec = self.spec_cutter
  if spec.workAreaParameters.combineVehicle == nil then return 0, 0 end
  local xs = getWorldTranslation(workArea.start)
  local lastArea, lastMultiplierArea = 0, 0
  for _, fruitTypeIndex in ipairs(spec.workAreaParameters.fruitTypeIndicesToUse) do
    local f = WORLD.fields[fieldAt(xs)]
    if f ~= nil and f.fruit == fruitTypeIndex and f.standing > 0 then
      local area = math.min(workArea.cut, f.standing)
      f.standing = f.standing - area
      lastArea = area
      lastMultiplierArea = area * 1.0
      spec.workAreaParameters.lastFruitType = fruitTypeIndex
      break
    end
  end
  spec.workAreaParameters.lastArea = spec.workAreaParameters.lastArea + lastArea
  spec.workAreaParameters.lastMultiplierArea = spec.workAreaParameters.lastMultiplierArea + lastMultiplierArea
  return spec.workAreaParameters.lastArea, 0
end
function Cutter:onStartWorkAreaProcessing(_dt)
  local spec = self.spec_cutter
  spec.workAreaParameters.combineVehicle = self.combine
  spec.workAreaParameters.lastLiters = 0
  spec.workAreaParameters.lastArea = 0
  spec.workAreaParameters.lastMultiplierArea = 0
  if spec.workAreaParameters.lastFruitType == nil then
    spec.workAreaParameters.fruitTypeIndicesToUse = spec.fruitTypeIndices
  else
    spec.workAreaParameters.fruitTypeIndicesToUse = { spec.workAreaParameters.lastFruitType }
  end
  spec.workAreaParameters.lastFruitType = nil
end
function Cutter:onEndWorkAreaProcessing(_dt)
  if not self.isServer then return end
  local spec = self.spec_cutter
  if spec.workAreaParameters.lastArea > 0 and spec.workAreaParameters.combineVehicle ~= nil then
    local liters = g_fruitTypeManager:getFruitTypeAreaLiters(spec.workAreaParameters.lastFruitType,
      spec.workAreaParameters.lastMultiplierArea, false)
    spec.workAreaParameters.combineVehicle:addCutterArea(spec.workAreaParameters.lastArea, liters)
  end
end
Combine = {}
function Combine:addCutterArea(_area, liters) self.spec_combine.fill = self.spec_combine.fill + liters; return liters end

g_vehicleTypeManager = { types = {
  harvester = { specializationsByName = { cutter = true, combine = true, workArea = true },
                functions = { processCutterArea = Cutter.processCutterArea, addCutterArea = Combine.addCutterArea } },
} }

--- A harvester as FS25 holds it after load, its work area a 1 m strip at the field's x0 + 2.
local function loadHarvester(fieldId)
  local x = X0[fieldId] + 2
  local v = { isServer = true, typeName = "harvester", id = 1 }
  for name, fn in pairs(g_vehicleTypeManager.types.harvester.functions) do rawset(v, name, fn) end
  v.spec_cutter = { fruitTypeIndices = { WHEAT }, allowsForageGrowthState = false,
                    workAreaParameters = { lastArea = 0, lastMultiplierArea = 0, lastLiters = 0 } }
  v.spec_combine = { fill = 0 }
  v.combine = v
  local wa = { functionName = "processCutterArea", cut = CUT,
               start = { x = x, z = 50 }, width = { x = x + 1, z = 50 }, height = { x = x, z = 51 } }
  wa.processingFunction = v[wa.functionName]
  v.spec_workArea = { workAreas = { wa } }
  g_currentMission.vehicleSystem.vehicles[#g_currentMission.vehicleSystem.vehicles + 1] = v
  return v
end
local function tick(v)
  Cutter.onStartWorkAreaProcessing(v, 16)
  for _, wa in ipairs(v.spec_workArea.workAreas) do wa.processingFunction(v, wa, 16) end
  local area = v.spec_cutter.workAreaParameters.lastMultiplierArea
  Cutter.onEndWorkAreaProcessing(v, 16)
  return area
end

-- ── the value maps: the REAL growth-input family over a 4 m cell store ─────────
local function cellKey(x, z) return math.floor(x / GRAIN) .. ":" .. math.floor(z / GRAIN) end
local function newValueMaps(opts)
  local store = {}
  local vm = setmetatable({ available = true, resolution = 2048, _store = store, writes = 0 },
                          { __index = SoilValueMaps })
  function vm:getGrainMetres() return GRAIN end
  function vm:readValueAtWorld(key, x, z)
    if key == "yieldEfficiency" then return store[cellKey(x, z)] end
    local id = fieldAt(x)
    local s = SOIL[id]
    if s == nil or z < 40 or z > 80 then return nil end
    if key == "nitrogen" then return s[1] end
    if key == "phosphorus" then return s[2] end
    if key == "potassium" then return s[3] end
    if key == "compaction" then return 0 end
    return nil
  end
  function vm:writeValueAtWorld(key, x, z, value, _radius, growthDomain)
    self.writes = self.writes + 1
    if key == "yieldEfficiency" then store[cellKey(x, z)] = value end
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
  end
  -- The mean of the captured layer under the cut: the cell holding the footprint centre.
  function vm:readAverageOfPolygon(key, verts)
    if key ~= "yieldEfficiency" then return nil, 0 end
    local cx, cz = (verts[1].x + verts[3].x) / 2, (verts[1].z + verts[3].z) / 2
    local v = store[cellKey(cx, cz)]
    if v == nil then return nil, 0 end
    return v, 1
  end
  return vm
end

-- ── the world: production's manager, soil system, viability mask and zone yield ───
local W
local function fieldRecord(id)
  local s = SOIL[id]
  return { pH = 7.0, nitrogen = s[1], phosphorus = s[2], potassium = s[3], organicMatter = s[4],
           fieldArea = 2.0, lastHarvest = 0, nutrientBuffer = {} }
end
local function polygon(id)
  local x0 = X0[id]
  return { { x = x0, z = 40 }, { x = x0 + 40, z = 40 }, { x = x0 + 40, z = 80 }, { x = x0, z = 80 } }
end

local function newWorld(opts)
  opts = opts or {}
  install()
  WORLD.fields = {}
  for _, id in ipairs({ POOR, MEDIUM, GOOD, BLOCKED }) do
    WORLD.fields[id] = { fruit = WHEAT, standing = 1000 }
  end
  WORLD.fields[BARE] = { fruit = nil, standing = 0 }
  g_server = {}
  g_currentMission = { vehicleSystem = { vehicles = {} }, getIsServer = function() return opts.client ~= true end,
                       missionInfo = { growthMode = GrowthMode.SEASONAL }, time = 0,
                       environment = { currentMonotonicDay = 10, currentDay = 10 } }
  g_messageCenter = MC
  MC.subs = {}

  local manager = setmetatable({ modName = "FS25_SoilFertilizer" }, { __index = SoilFertilityManager })
  local settings = Settings.new(manager)
  if opts.nutrientCycles == false then settings.nutrientCycles = false end
  manager.settings = settings
  local soil = setmetatable({
    settings = settings, fieldData = {},
    lastUpdateDay = 0, herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
    harvestListeners = {},
  }, { __index = SoilFertilitySystem })
  for _, id in ipairs({ POOR, MEDIUM, GOOD, BLOCKED, BARE }) do soil.fieldData[id] = fieldRecord(id) end
  soil._getFarmlandPolygons = function(_, id)
    if SOIL[id] == nil then return nil end
    return { polygon(id) }
  end
  local vm = newValueMaps(opts)
  soil.valueMaps = vm
  vm.layers = {}
  manager.soilSystem = soil
  manager.viability = ViabilityMask.new(manager)
  manager.viability:initialize()
  manager.getGrowthEligibleRegionPlan = function(self, id)
    local v = self.viability
    if v == nil then return nil end
    return v:getGrowthEligibleRegionPlan(id)
  end
  g_SoilFertilityManager = manager
  manager.zoneYield = ZoneYield.new(manager)
  manager.zoneYield:initialize()
  if opts.noViability then manager.viability = nil end
  manager:registerGrowthFamilyDispatch()
  FieldSentry_API, FieldSentry_Core = nil, nil
  HarvestContractUnderwrite.onStandingArea = function() end

  W = { manager = manager, soil = soil, vm = vm, zy = manager.zoneYield, viability = manager.viability,
        frames = 0 }
  W.hm = HookManager.new()
  W.installed = W.hm:installZoneYieldCutterHook()
  return W
end

--- The first plan pass, as the daily accrual of the previous night finished it.
local function dailyPassDone()
  if W.viability then W.viability:runPass() end
end
--- The daily nutrient flush: applyDeltaToPolygon(key, verts, delta) with no growth domain.
local function dailyNitrogenWrite()
  W.vm:_observeGrowthWrite("nitrogen", SoilValueMaps.GROWTH_WRITE_EXECUTED, nil)
end
--- The growth step: the engine publishes FINISHED_GROWTH_PERIOD with the pending flag false.
local function growthStep(pending)
  g_messageCenter:publish(MessageType.FINISHED_GROWTH_PERIOD, 7, pending == true)
end
--- One manager frame's growth work, in SoilFertilityManager:update's order.
local function frame()
  W.frames = W.frames + 1
  W.zy:advanceJobs(ZoneYield.JOB_OPS_PER_UPDATE)
  if W.viability then W.viability:stepPass(ViabilityMask.PASS_SQUARES_PER_UPDATE) end
end
local function frames(n, between)
  for i = 1, n do
    frame()
    if between then between(i) end
  end
end
local function quiet()
  return #W.zy._queue == 0 and next(W.zy._wanted or {}) == nil and #W.zy._readList == 0 and W.zy._readCtx == nil and (W.viability == nil or W.viability._pass == nil)
end
local function runUntilQuiet(max)
  for _ = 1, max or 3000 do
    if quiet() then return true end
    frame()
  end
  return quiet()
end
local function receipt(id)
  return W.zy._receipts[ZoneYield.receiptKey(id, W.viability._plans[id] and W.viability._plans[id].regions
    and select(7, ViabilityMask.regionAt(W.viability._plans[id], 1)) or "?", WHEAT)]
end
-- A READY or FROZEN_SPATIAL receipt for the farmland: the field state both builds carry.
local function hasReceipt(id)
  for _, r in pairs(W.zy._receipts) do
    if r.farmlandId == id and (r.status == ZoneYield.STATUS_READY or r.status == ZoneYield.STATUS_FROZEN_SPATIAL) then
      return true
    end
  end
  return false
end
local function forecast(id)
  local info = W.soil:getFieldInfo(id)
  return info and info.yieldEfficiency
end
local function cutArea(id)
  local v = loadHarvester(id)
  return tick(v) / CUT, v
end

-- Hand derivation, independent of the code under test (constants checked in G0).
local POOR_RAW, GOOD_RAW, BLOCKED_RAW = 0.50, 1.00, 0.50
local MEDIUM_RAW

-- =====================================================================
-- G0. The world and the constants the hand derivation rests on
-- =====================================================================
group("G0", function()
  newWorld()
  local ys = SoilConstants.YIELD_SENSITIVITY
  T.ok("G0.1 constants: threshold 50, penalty cap 0.50, wheat on the scale-1.0 tier",
       ys.OPTIMAL_THRESHOLD == 50 and ys.MAX_PENALTY == 0.50 and ys.TIERS[ys.CROP_TIERS.wheat].scale == 1.0)
  T.near("G0.2 band floor 0.70", ZoneYield.BAND_FLOOR, 0.70, 1e-9)
  T.near("G0.3 band ceiling 1.15", ZoneYield.BAND_CEILING, 1.15, 1e-9)
  T.ok("G0.4 the install wrapped the cutter", W.installed == true)
  T.ok("G0.5 the real manager filed the growth subscription", W.manager._growthDispatchSubscribed == true)
  T.near("G0.6 the field average on the poor field, hand derived", W.soil:computeYieldModifier(POOR, WHEAT), POOR_RAW, 1e-9)
  W.soil.fieldData[POOR].frozenYieldModifier = nil
  -- The medium field's own value depends on the crop targets in force, so it is read from the real
  -- helper and only required to sit inside the band (the limit leaves it alone).
  MEDIUM_RAW = W.soil:computeYieldModifier(MEDIUM, WHEAT)
  T.ok("G0.7 the field average on the medium field is inside the band (" .. tostring(MEDIUM_RAW) .. ")",
       MEDIUM_RAW > ZoneYield.BAND_FLOOR and MEDIUM_RAW < ZoneYield.BAND_CEILING)
  T.near("G0.8 the field average on the good field", W.soil:computeYieldModifier(GOOD, WHEAT), GOOD_RAW, 1e-9)
end)

-- =====================================================================
-- G1. The growth step after a daily write: the plan is stale, the capture still runs
-- =====================================================================
group("G1", function()
  newWorld()
  dailyPassDone()
  local plan = W.viability:getGrowthEligibleRegionPlan(POOR)
  T.ok("G1.0 [reached] the plan pass made a plan for the poor field c=" .. tostring(W.viability._lastPassCommitted) .. " tok=" .. tostring(W.vm:getGrowthInputToken(POOR)) .. " pend=" .. tostring(W.viability._pendingFarmlands[POOR]) .. " pass=" .. tostring(W.viability._pass) .. " srv=" .. tostring(g_server), plan ~= nil and ViabilityMask.regionCount(plan) > 0)
  dailyNitrogenWrite()
  local token = W.vm:getGrowthInputToken(POOR)
  plan = W.viability:getGrowthEligibleRegionPlan(POOR)
  T.ok("G1.1 [reached] the daily write made the plan stale", plan.unscopedInputRevision ~= token.unscopedRevision)
  growthStep()
  T.eq("G1.2 nothing was queued at the step, the plan was stale", #W.zy._queue, 0)
  T.ok("G1.3 the step kept the capture wanted for the poor field", (W.zy._wanted or {})[POOR] ~= nil)
  T.ok("G1.4 the plan pass was asked to start at the step", W.viability._pass ~= nil)
  T.ok("G1.5 the capture runs and the queue and the pass end", runUntilQuiet())
  for _, id in ipairs({ POOR, MEDIUM, GOOD }) do
    T.ok("G1.6 field " .. id .. " holds a READY capture", hasReceipt(id))
  end
  T.eq("G1.7 nothing is left waiting", next(W.zy._wanted or {}), nil)
  local cellsAt70 = 0
  for _, v in pairs(W.vm._store) do if near(v, 70) then cellsAt70 = cellsAt70 + 1 end end
  T.ok("G1.8 the poor field's cells carry the limited 70 (" .. cellsAt70 .. " cells)", cellsAt70 >= 100)
end)

-- =====================================================================
-- G2. The very first growth step after a load: no plan exists at all
-- =====================================================================
group("G2", function()
  newWorld()
  T.eq("G2.0 [reached] no plan before the first step", W.viability:getGrowthEligibleRegionPlan(POOR), nil)
  growthStep()
  T.ok("G2.1 the capture is wanted, not dropped", (W.zy._wanted or {})[POOR] ~= nil)
  T.ok("G2.2 it runs after the plan pass", runUntilQuiet())
  T.ok("G2.3 the poor field is captured", hasReceipt(POOR))
end)

-- =====================================================================
-- G3. The forecast is the number the harvest applies
-- =====================================================================
group("G3", function()
  newWorld()
  dailyPassDone()
  dailyNitrogenWrite()
  growthStep()
  runUntilQuiet()
  T.eq("G3.1 poor field forecast is the limited 70, not 50", forecast(POOR), 70)
  T.eq("G3.2 medium field forecast is its field average, unlimited", forecast(MEDIUM), math.floor(MEDIUM_RAW * 100 + 0.5))
  T.eq("G3.3 good field forecast is 100", forecast(GOOD), 100)
  for _, case in ipairs({ { POOR, "poor", 0.70 }, { MEDIUM, "medium", MEDIUM_RAW }, { GOOD, "good", 1.00 } }) do
    local id, name, want = case[1], case[2], case[3]
    local fc = forecast(id) / 100
    local applied, v = cutArea(id)
    T.ok("G3.4 " .. name .. ": the harvest applies " .. want .. " (" .. tostring(applied) .. ")", near(applied, want))
    T.ok("G3.5 " .. name .. ": the forecast equals the harvest (a whole percent)", near(fc, applied, 0.005))
    T.ok("G3.6 " .. name .. ": the combine took the litres of that factor",
         near(v.spec_combine.fill, CUT * applied * LPA))
  end
  -- the forecast during the harvest (the field's modifier is frozen) still shows the applied value
  T.eq("G3.7 poor field forecast during the harvest is still 70", forecast(POOR), 70)
end)

-- =====================================================================
-- G4. A cut that falls back to the field average takes the same limit
-- =====================================================================
group("G4", function()
  newWorld()
  dailyPassDone()
  dailyNitrogenWrite()
  growthStep()
  runUntilQuiet()
  -- A cut the spatial read cannot answer (the cell under it holds no value): the fallback path.
  for k in pairs(W.vm._store) do W.vm._store[k] = nil end
  local applied = cutArea(POOR)
  T.ok("G4.1 the fallback cut on a captured field applies the limited 0.70 (" .. tostring(applied) .. ")", near(applied, 0.70))
  T.eq("G4.2 and the forecast agrees", forecast(POOR), 70)
end)

-- =====================================================================
-- G5. Ground with no capture (N below 20, or no crop) keeps the field average, forecast equal
-- =====================================================================
group("G5", function()
  newWorld()
  dailyPassDone()
  dailyNitrogenWrite()
  growthStep()
  runUntilQuiet()
  T.ok("G5.1 the N-below-20 field has no capture (its squares are blocked)", not hasReceipt(BLOCKED))
  T.eq("G5.2 and is not left waiting", (W.zy._wanted or {})[BLOCKED], nil)
  T.eq("G5.3 its forecast is the plain field average, 50", forecast(BLOCKED), 50)
  local applied = cutArea(BLOCKED)
  T.ok("G5.4 its harvest applies the same 0.50 (" .. tostring(applied) .. ")", near(applied, BLOCKED_RAW))
  -- plans current at the step: ground with no crop or no capture square waits for nothing
  newWorld()
  dailyPassDone()
  growthStep()
  T.eq("G5.6 current plans: the blocked field is not waited for", (W.zy._wanted or {})[BLOCKED], nil)
  T.eq("G5.7 current plans: the bare field is not waited for", (W.zy._wanted or {})[BARE], nil)
  T.eq("G5.8 current plans: no plan pass was asked for", W.viability._pass, nil)
  T.ok("G5.9 current plans: the three fields wait in the read list at the step", #W.zy._readList >= 3)
  W.zy:_advanceReads()
  T.ok("G5.9b current plans: one frame of the read stage queued the capture", #W.zy._queue >= 3)
  T.eq("G5.5 the bare field has no capture and is not waiting", (W.zy._wanted or {})[BARE], nil)
end)

-- =====================================================================
-- G6. A write while the capture job runs cancels it, and it runs again
-- =====================================================================
group("G6", function()
  newWorld()
  dailyPassDone()
  dailyNitrogenWrite()
  growthStep()
  -- let the pass finish and the job start, then a daily write lands under the running job
  local jobSeen = false
  for _ = 1, 3000 do
    frame()
    if #W.zy._queue > 0 and W.zy._queue[1].cursor > 0 then jobSeen = true; break end
  end
  T.ok("G6.0 [reached] a capture job was running", jobSeen)
  -- a daily write lands and the night's plan pass commits a new plan under the running job
  dailyNitrogenWrite()
  W.viability:runPass()
  W.viability:runPass()
  T.ok("G6.0b [reached] the running job's plan is no longer the current one",
       W.zy:_jobDrifted(W.zy._queue[1]))
  T.ok("G6.1 the capture settles", runUntilQuiet())
  for _, id in ipairs({ POOR, MEDIUM, GOOD }) do
    T.ok("G6.2 field " .. id .. " is captured after the cancelled job", hasReceipt(id))
  end
  T.eq("G6.3 the poor field forecast is 70", forecast(POOR), 70)
end)

-- =====================================================================
-- G7. Edges
-- =====================================================================
group("G7a", function()
  -- no plan pass available at all: the wait ends, no spin
  newWorld({ noViability = true })
  growthStep()
  T.ok("G7.1 [reached] with no plan source the capture is wanted", (W.zy._wanted or {})[POOR] ~= nil)
  frames(50)
  T.ok("G7.2 a farmland that never gets a plan stays wanted but queues nothing and costs no job", #W.zy._queue == 0)
  T.ok("G7.3 and no capture exists", not hasReceipt(POOR))
  T.eq("G7.4 the forecast stays the plain field average", forecast(POOR), 50)
end)
group("G7b", function()
  -- a plan that a write keeps cancelling: the plan pass is asked a bounded number of times
  newWorld()
  growthStep()
  local starts = 0
  local real = W.viability.startPass
  W.viability.startPass = function(self, ...)
    local r = real(self, ...)
    if r then starts = starts + 1 end
    return r
  end
  for _ = 1, 4000 do
    frame()
    dailyNitrogenWrite()          -- a write every frame, so no plan is ever current
  end
  T.ok("G7.5 the plan pass was started a bounded number of times (" .. starts .. ")",
       starts <= (ZoneYield.PLAN_WAIT_MAX_STARTS or 0) + 1)
  T.eq("G7.6 and the wait ended", next(W.zy._wanted or {}), nil)
end)
group("G7c", function()
  -- a second growth step replaces a wait from the first
  newWorld()
  growthStep()
  T.ok("G7.7 [reached] first step wants all captured fields", (W.zy._wanted or {})[POOR] ~= nil)
  runUntilQuiet()
  dailyNitrogenWrite()
  growthStep()
  T.ok("G7.8 the second step queues from a fresh wait", (W.zy._wanted or {})[POOR] ~= nil or #W.zy._queue > 0)
  T.ok("G7.9 and settles", runUntilQuiet())
  T.ok("G7.10 captured again", hasReceipt(POOR))
end)
group("G7d", function()
  -- growth still pending (not drained): nothing is wanted
  newWorld()
  growthStep(true)
  T.eq("G7.11 an undrained step wants nothing", next(W.zy._wanted or {}), nil)
  T.eq("G7.12 and queues nothing", #W.zy._queue, 0)
end)
group("G7e", function()
  -- a client never captures and never waits; its forecast is the plain field average
  newWorld({ client = true })
  growthStep()
  T.eq("G7.13 a client keeps no wait", next(W.zy._wanted or {}), nil)
  T.eq("G7.14 a client queues nothing", #W.zy._queue, 0)
  T.eq("G7.15 a client forecast is the plain field average", forecast(POOR), 50)
end)
group("G7f", function()
  -- nutrient cycles off: no forecast, no limit
  newWorld({ nutrientCycles = false })
  dailyPassDone()
  dailyNitrogenWrite()
  growthStep()
  runUntilQuiet()
  T.eq("G7.16 with nutrient cycles off the forecast is nil", forecast(POOR), nil)
  local applied = cutArea(POOR)
  T.ok("G7.17 and the cut applies nothing (" .. tostring(applied) .. ")", near(applied, 1.0))
end)
group("G7g", function()
  -- the capture of another fruit does not limit this one; limitedScalar guards nil and non-numbers
  newWorld()
  dailyPassDone()
  growthStep()
  runUntilQuiet()
  T.ok("G7.18 no capture for another fruit", not W.zy:hasCapture(POOR, 99))
  T.near("G7.19 limitedScalar passes another fruit through", W.zy:limitedScalar(POOR, 99, 0.5), 0.5, 1e-9)
  T.near("G7.20 limitedScalar lifts a low value", W.zy:limitedScalar(POOR, WHEAT, 0.5), 0.70, 1e-9)
  T.near("G7.21 limitedScalar caps a high value", W.zy:limitedScalar(POOR, WHEAT, 1.4), 1.15, 1e-9)
  T.eq("G7.22 limitedScalar returns nil for nil", W.zy:limitedScalar(POOR, WHEAT, nil), nil)
  T.eq("G7.23 hasCapture is false for nil ids", W.zy:hasCapture(nil, WHEAT), false)
  W.zy:delete()
  T.eq("G7.24 delete clears the wait", next(W.zy._wanted or {}), nil)
  T.eq("G7.25 a deleted yield reports no capture", W.zy:hasCapture(POOR, WHEAT), false)
end)
group("G7h", function()
  -- a save and reload: receipts persist, the wait does not
  newWorld()
  dailyPassDone()
  growthStep()
  runUntilQuiet()
  local xml = {}
  W.zy:saveToXMLFile(xml, "z")
  W.zy._wanted = { [POOR] = { starts = 0 } }
  W.zy:loadFromXMLFile(xml, "z")
  T.eq("G7.26 a reload keeps no wait", next(W.zy._wanted or {}), nil)
  T.ok("G7.27 the loaded receipts still count as a capture", hasReceipt(POOR))
end)

group("G8", function()
  -- a write and a new plan after every frame cancel every job: the retries are bounded
  newWorld()
  dailyPassDone()
  dailyNitrogenWrite()
  local queuedPoor = 0
  local realQueue = W.zy._finishRead
  W.zy._finishRead = function(self, ctx, ...)
    local ok, why = realQueue(self, ctx, ...)
    if ok and ctx.farmlandId == POOR then queuedPoor = queuedPoor + 1 end
    return ok, why
  end
  growthStep()
  for _ = 1, 3000 do
    if #W.zy._queue > 0 then break end
    frame()
  end
  for _ = 1, 60 do
    -- a daily write lands and the night's plan pass commits a new plan under the queued job
    dailyNitrogenWrite()
    W.viability:runPass()
    W.viability:runPass()
    frame()
  end
  T.ok("G8.1 [reached] the poor field was queued at least once (" .. queuedPoor .. ")", queuedPoor >= 1)
  T.ok("G8.2 the cancelled capture is queued a bounded number of times (" .. queuedPoor .. ")",
       queuedPoor <= (ZoneYield.PLAN_WAIT_MAX_STARTS or 0) + 2)
  W.zy._finishRead = realQueue
  T.ok("G8.3 and a quiet map then settles", runUntilQuiet())

  -- a drifted job of an older growth step does not want itself again
  newWorld()
  dailyPassDone()
  growthStep()
  W.zy:_advanceReads()
  local old
  for _, q in ipairs(W.zy._queue) do if q.farmlandId == POOR then old = q end end
  T.ok("G8.4 [reached] the step queued a job for the poor field", old ~= nil)
  growthStep()                      -- a second step: the old job is replaced in the queue
  W.zy._queue = { old }             -- only the old job is left in the pump
  old.planContentHash = "drifted"
  W.zy:_advanceJob(old, W.vm, 1)
  T.eq("G8.5 a drifted job of an older step wants nothing", (W.zy._wanted or {})[POOR], nil)

  -- a drifted job of this step does not want itself while a newer job is queued
  newWorld()
  dailyPassDone()
  growthStep()
  W.zy:_advanceReads()
  old = nil
  for _, q in ipairs(W.zy._queue) do if q.farmlandId == POOR then old = q end end
  local twin = {}
  for k, v in pairs(old) do twin[k] = v end
  W.zy._queue = { old, twin }
  old.planContentHash = "drifted"
  W.zy:_advanceJob(old, W.vm, 1)
  T.eq("G8.6 a drifted job with a newer job queued wants nothing", (W.zy._wanted or {})[POOR], nil)
  -- and with no newer job and the same step it does want itself again (the positive control)
  W.zy._queue = { twin }
  twin.planContentHash = "drifted"
  W.zy:_advanceJob(twin, W.vm, 1)
  T.ok("G8.7 a drifted job of this step with nothing newer is wanted again", (W.zy._wanted or {})[POOR] ~= nil)
end)
