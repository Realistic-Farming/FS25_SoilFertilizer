-- SF-73-target_entry_point_test.lua
--
-- THE ENTRY-POINT BAR for SF-73's Soil host slice. Every row drives the real
-- production path from where the engine enters it: a WorkArea tick raising
-- Sprayer.onStartWorkAreaProcessing, the processing function, and
-- Sprayer.onEndWorkAreaProcessing, through the mod's OWN installers in installAll's
-- order (the area hook, the FillUnit purchase layer, the external fill layer, the
-- rate multiplier, the actual-speed usage replacement, the SF-73 cycle start and
-- owned usage layer, R2, the SF-73 enforcement, the overlap prevention prepend, the
-- section state preserver, the drain token). The target plan,
-- the anchor, the footprint, the field baseline, the AI message registration and
-- the result are all obtained by the code under test. Nothing in a row is a
-- hand-filled plan.
--
-- The engine is MODELLED where the mod cannot supply it, from the decompiled scripts:
-- native Sprayer start / processing / end / usage (Sprayer.lua:314-340, :503-525,
-- :855-957), FillUnit:addFillUnitFillLevel's applied-delta return (FillUnit.lua,
-- "return allowFillType"), WorkArea's per-tick order (WorkArea.lua:124-206), the
-- fruit plane reader (FSDensityMapUtil.lua:2849), the farmland map and access
-- (FarmlandManager.lua:267-293), AIMessageManager's index registry (:76-107), the
-- field-id block cache (collections/MapDataGrid.lua:11-24) and the value-map rasters
-- (SF-995-engine_model.lua: 1 m pixels, pixel-centre polygons).
--
-- What this bar does NOT prove: native pixel selection and fruit-plane rounding on
-- real maps, frame cost, MP delivery, the HUD (Wizard's), or in-game money. The
-- TESTING row names the live observations.
--
--!load: tools/test/lua/SF-995-engine_model.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SprayerRateManager.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/PositionalPH.lua, src/hooks/HookManager.lua
--!text: translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_de.xml, translations/translation_ea.xml, translations/translation_en.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml

SoilLogger.debug = function() end
local WARN = {}
SoilLogger.warning = function(fmt, ...) local ok, s = pcall(string.format, fmt, ...); WARN[#WARN + 1] = ok and s or tostring(fmt) end
SoilLogger.info = function() end

local C = TargetNutrientCore
local STEP = 100 / 254

-- ── the engine's composition helpers (Utils.lua:380-400) ─────────────────────
Utils = {
  appendedFunction = function(oldFunc, newFunc)
    return oldFunc ~= nil and function(...) oldFunc(...) newFunc(...) end or newFunc
  end,
  prependedFunction = function(oldFunc, newFunc)
    return oldFunc ~= nil and function(...) newFunc(...) oldFunc(...) end or newFunc
  end,
  overwrittenFunction = function(oldFunc, newFunc)
    return oldFunc == nil and function(self, ...) return newFunc(self, nil, ...) end
      or function(self, ...) return newFunc(self, oldFunc, ...) end
  end,
}
FillType     = { UNKNOWN = 0, FERTILIZER = 1, LIQUIDFERTILIZER = 2, LIQUIDMANURE = 3, DIGESTATE = 4, MANURE = 5 }
FruitType    = { UNKNOWN = 0 }
ToolType     = { UNDEFINED = 0 }
MoneyType    = MoneyType or { PURCHASE_FERTILIZER = 1, OTHER = 2 }
UIHelper     = UIHelper or { formatCurrencyValue = function(v) return tostring(v) end }
WorkAreaType = { DEFAULT = 1, AUXILIARY = 2, SPRAYER = 3 }
g_farmManager = { updateFarmStats = function() end }
-- the effect manager the overlap hook stops and restarts nozzle effects through
g_effectManager = { startEffects = function() end, stopEffects = function() end }
g_i18n = { texts = {}, hasText = function() return false end,
           getText = function(_, k) return k end }

-- Nodes are world points; getWorldTranslation reads them (the engine's transform).
function getWorldTranslation(node)
  if type(node) == "table" then return node.x, 0, node.z end
  return 0, 0, 0
end

-- ── fill types and spray types ───────────────────────────────────────────────
-- massPerLiter in tonnes per litre, the descriptor's unit (densityOf reads it x1000).
local DECL = { UREA = 0.00077, FERTILIZER = 0.001, LIQUIDFERTILIZER = 0.001, HERBICIDE = 0.001 }
local IDX, nextIdx = {}, 100
local function indexOf(name)
  if FillType[name] ~= nil then return FillType[name] end
  if IDX[name] == nil then IDX[name] = nextIdx; nextIdx = nextIdx + 1 end
  return IDX[name]
end
local function descOf(name)
  if DECL[name] == nil then return nil end
  return { name = name, index = indexOf(name), massPerLiter = DECL[name], title = name }
end
g_fillTypeManager = {
  getFillTypeByName      = function(_, n) return descOf(n) end,
  getFillTypeIndexByName = function(_, n) if DECL[n] == nil then return nil end return indexOf(n) end,
  getFillTypeByIndex     = function(_, i) for n in pairs(DECL) do if indexOf(n) == i then return descOf(n) end end return nil end,
}
local UREA, FERT, HERB = indexOf("UREA"), indexOf("FERTILIZER"), indexOf("HERBICIDE")
local STM = { registered = {} }
function STM:getSprayTypeByName(n)
  if n == "FERTILIZER" then return { litersPerSecond = 0.02, sprayGroundType = 3, index = 1 } end
  if n == "LIQUIDFERTILIZER" then return { litersPerSecond = 0.02, sprayGroundType = 2, index = 2 } end
  return self.registered[n]
end
function STM:addSprayType(n, lps, typeName, ground)
  local count = 0
  for _ in pairs(self.registered) do count = count + 1 end
  self.registered[n] = { name = n, index = 10 + count, litersPerSecond = lps, typeName = typeName }
  return self.registered[n]
end
function STM:getSprayTypeByFillTypeIndex(i)
  if i == FERT then return self:getSprayTypeByName("FERTILIZER") end
  for n, st in pairs(self.registered) do if indexOf(n) == i then return st end end
  return nil
end
function STM:getSprayTypeIndexByFillTypeIndex(i) local st = self:getSprayTypeByFillTypeIndex(i); return st and st.index or nil end
g_sprayTypeManager = STM

-- ── the ground: fruit plane, field ground, farmland ─────────────────────────
-- Fruit plane 128 px over the 64 m terrain (0.5 m cells). Wheat everywhere on the
-- field, a barley strip at z in [12, 13). Field ground and farmland 7 (farm 1) cover
-- x, z in [-30, 30); farmland 9 (farm 2) is x >= 20.
local GROUND = {}
local function fruitDesc(index, name)
  return { index = index, name = name,
           getIsCut = function(self, s) return s == 9 end,
           getIsWithered = function(self, s) return s == 10 end }
end
local DESCS = { [1] = fruitDesc(1, "WHEAT"), [2] = fruitDesc(2, "BARLEY"), [3] = fruitDesc(3, "GRASS") }
g_fruitTypeManager = {
  getDefaultDataPlaneId = function() return 77 end,
  getFruitTypeByIndex = function(_, i) return DESCS[i] end,
}
function getDensityMapSize(id) if id == 77 then return 128 end return 0 end
-- GROUND.onField (a row's own field shape) and GROUND.offFarmland (the farmland id of
-- off-field ground, 0 by default) let a row model a field edge; newWorld clears both.
-- the edge bars keep their helpers in one table: the whole file shares one 200-local limit
local EDGE = {}
function EDGE.onFieldAt(x, z)
  if GROUND.onField then return GROUND.onField(x, z) end
  return x >= -30 and x < 30 and z >= -30 and z < 30
end
FSDensityMapUtil = {
  getFruitTypeIndexAtWorldPos = function(x, z)
    if not EDGE.onFieldAt(x, z) then return nil end
    if GROUND.fruitAt then local f, s = GROUND.fruitAt(x, z); if f ~= nil then return f, s end end
    if z >= 12 and z < 13 then return 2, 3 end
    return 1, 3
  end,
  getFieldDataAtWorldPosition = function(x, _y, z) return EDGE.onFieldAt(x, z), 0, EDGE.onFieldAt(x, z) and 1 or 0 end,
}
local FARMLAND_OWNER = { [7] = 1, [9] = 2 }
g_farmlandManager = {
  getFarmlandIdAtWorldPosition = function(_, x, z)
    if not EDGE.onFieldAt(x, z) then return GROUND.offFarmland or 0 end
    if x >= 20 then return 9 end
    return 7
  end,
  getCanAccessLandAtWorldPosition = function(self, farmId, x, z)   -- FarmlandManager.lua:267-273
    if farmId == 0 or farmId == nil then return false end
    local owner = FARMLAND_OWNER[self:getFarmlandIdAtWorldPosition(x, z)]
    return owner == farmId
  end,
  getFarmlandAtWorldPosition = function(self, x, z)             -- FarmlandManager.lua:289-292
    local id = self:getFarmlandIdAtWorldPosition(x, z)
    return id ~= 0 and { id = id, areaInHa = 30 } or nil
  end,
  getFarmlandById = function(_, id) return { id = id, areaInHa = 30 } end,
  getFarmlandOwner = function(_, id) return FARMLAND_OWNER[id] or 0 end,
}
-- The engine's field-id block cache (collections/MapDataGrid.lua:11-24): one value per
-- blockSize-metre block, read and written by world position.
MapDataGrid = {
  createFromBlockSize = function(_mapSize, blockSize)
    local g = { cells = {} }
    local function key(x, z) return math.floor(x / blockSize) .. ":" .. math.floor(z / blockSize) end
    function g:getValueAtWorldPos(x, z) return self.cells[key(x, z)] end
    function g:setValueAtWorldPos(x, z, value) self.cells[key(x, z)] = value end
    return g
  end,
}
g_fieldManager = { farmlandIdFieldMapping = { [7] = { farmland = { id = 7 }, posX = 0, posZ = 0 },
                                              [9] = { farmland = { id = 9 }, posX = 25, posZ = 0 } },
                   fields = {} }

-- ── the AI message registry (AIMessageManager.lua:76-107) ───────────────────
AIMessage = {}
local AIMessage_mt = Class(AIMessage)
function AIMessage.new(mt) return setmetatable({}, mt or AIMessage_mt) end
AIMessageErrorUnknown = {}
local AIMessageErrorUnknown_mt = Class(AIMessageErrorUnknown)
function AIMessageErrorUnknown.new() return setmetatable({ unknown = true }, AIMessageErrorUnknown_mt) end
AIMessageErrorOutOfFill = { new = function() return { outOfFill = true } end }
local function aiMessageManager()
  local m = { messages = {}, classObjectToIndex = {} }
  function m:registerMessage(name, classObject)
    for _, e in ipairs(self.messages) do if e.name == name then return nil end end
    local e = { name = name, classObject = classObject }
    table.insert(self.messages, e)
    self.classObjectToIndex[classObject] = #self.messages
    return e
  end
  function m:getMessageIndex(object)
    local mt = getmetatable(object)
    local cls = mt and mt.__index
    return cls and self.classObjectToIndex[cls] or nil
  end
  return m
end

-- ── native Sprayer / FillUnit ───────────────────────────────────────────────
local NATIVE = {}
local function nativeGetSprayerUsage(self, fillType, dt)   -- Sprayer.lua:503-525
  if fillType == FillType.UNKNOWN then return 0 end
  local spec = self.spec_sprayer
  local scale = spec.usageScale.fillTypeScales[fillType] or spec.usageScale.default
  local lps = 1
  local st = g_sprayTypeManager:getSprayTypeByFillTypeIndex(fillType)
  if st ~= nil then lps = st.litersPerSecond end
  local us = spec.usageScale
  local workWidth = (us.workAreaIndex == nil) and us.workingWidth or self:getWorkAreaWidth(us.workAreaIndex)
  return scale * lps * self.speedLimit * workWidth * dt * 0.001
end
local function nativeIsExternallyFilled(self)                 -- Sprayer.lua:341 (the buy flag, reduced)
  return self._buyMode == true
end
local function nativeGetExternalFill(self, fillType, dt)       -- Sprayer.lua:452-465, the fertilizer branch
  if g_currentMission.missionInfo.helperBuyFertilizer then
    local usage = self:getSprayerUsage(fillType, dt)
    NATIVE.money[#NATIVE.money + 1] = -usage
    return fillType, usage
  end
  return FillType.UNKNOWN, 0
end
local function nativeOnStart(self, dt)                          -- Sprayer.lua:855-936
  local spec = self.spec_sprayer
  local fui = self:getSprayerFillUnitIndex()
  local sprayVehicle, sprayVehicleFillUnitIndex = nil, nil
  local fillType = self:getFillUnitFillType(fui)
  local usage = self:getSprayerUsage(fillType, dt)
  local sprayFillLevel = self:getFillUnitFillLevel(fui)
  if sprayFillLevel > 0 then sprayVehicle = self; sprayVehicleFillUnitIndex = fui end
  local isExternallyFilled = self:getIsSprayerExternallyFilled()
  local externalFillType, externalUsage
  if isExternallyFilled and self:getIsTurnedOn() then
    externalFillType, externalUsage = self:getExternalFill(fillType, dt)
    if externalFillType == FillType.UNKNOWN then
      externalUsage = sprayFillLevel; externalFillType = fillType
    else
      sprayVehicle = nil; sprayVehicleFillUnitIndex = nil; usage = externalUsage
    end
  else
    externalUsage = sprayFillLevel; externalFillType = fillType
  end
  local wap = spec.workAreaParameters
  wap.sprayType = g_sprayTypeManager:getSprayTypeIndexByFillTypeIndex(externalFillType)
  wap.sprayFillType = externalFillType
  wap.sprayFillLevel = externalUsage
  wap.usage = usage
  wap.usagePerMin = usage / dt * 1000 * 60
  wap.sprayVehicle = sprayVehicle
  wap.sprayVehicleFillUnitIndex = sprayVehicleFillUnitIndex
  wap.lastChangedArea, wap.lastTotalArea, wap.lastStatsArea = 0, 0, 0
  wap.isActive = false
end
local function nativeProcessSprayerArea(self, workArea, dt)    -- Sprayer.lua:314-340
  local spec = self.spec_sprayer
  if self:getIsAIActive() and (spec.workAreaParameters.sprayFillType == nil or spec.workAreaParameters.sprayFillType == FillType.UNKNOWN) then
    self.rootVehicle:stopCurrentAIJob(AIMessageErrorOutOfFill.new())
    return 0, 0
  end
  if spec.workAreaParameters.sprayFillLevel <= 0 then return 0, 0 end
  NATIVE.paints = NATIVE.paints + 1
  spec.workAreaParameters.isActive = true
  return 1, 1
end
local function nativeOnEnd(self, dt)                            -- Sprayer.lua:938-957
  local spec = self.spec_sprayer
  if self.isServer and spec.workAreaParameters.isActive then
    local sv = spec.workAreaParameters.sprayVehicle
    local usage = spec.workAreaParameters.usage
    if sv ~= nil then
      sv:addFillUnitFillLevel(self:getOwnerFarmId(), spec.workAreaParameters.sprayVehicleFillUnitIndex, -usage,
        spec.workAreaParameters.sprayFillType, ToolType.UNDEFINED, nil)
    end
  end
end
local function nativeAddFillUnitFillLevel(self, farmId, fui, delta, ft, toolType, fpd)   -- FillUnit.lua
  NATIVE.fuCalls[#NATIVE.fuCalls + 1] = { delta = delta, ft = ft }
  if delta < 0 and self._accessDenied then return 0 end          -- the canFarmAccess refusal: 0 applied
  local fu = self.spec_fillUnit.fillUnits[fui]
  if fu == nil then return 0 end
  local old = fu.fillLevel
  if fu.fillType == ft then fu.fillLevel = math.max(0, math.min(fu.capacity, old + delta)) end
  if fu.fillLevel < 0.00001 then fu.fillLevel = 0 end
  if fu.fillLevel <= 0 then fu.fillType = FillType.UNKNOWN end
  return fu.fillLevel - old                                       -- "return allowFillType"
end

local function resetEngine()
  NATIVE.paints, NATIVE.fuCalls, NATIVE.money, NATIVE.stops = 0, {}, {}, {}
  FillUnit = { addFillUnitFillLevel = nativeAddFillUnitFillLevel, onPostLoad = function() end }
  Sprayer  = { getSprayerUsage = nativeGetSprayerUsage, getExternalFill = nativeGetExternalFill,
               getIsSprayerExternallyFilled = nativeIsExternallyFilled, onStartWorkAreaProcessing = nativeOnStart,
               onEndWorkAreaProcessing = nativeOnEnd, processSprayerArea = nativeProcessSprayerArea }
  -- VehicleSystem is a Class (VehicleSystem.lua:3, :6); the mission's instance reaches
  -- addVehicle through __index (the sprayer overlap gate wraps the class method)
  VehicleSystem = { addVehicle = function(_self, _vehicle) return true end }
  -- finalizeTypes: the type table reads the CLASS functions at boot
  g_vehicleTypeManager = { types = {
    sprayer = { specializationsByName = { sprayer = true, fillUnit = true, workArea = true },
                functions = { getSprayerUsage = Sprayer.getSprayerUsage, addFillUnitFillLevel = FillUnit.addFillUnitFillLevel,
                              getExternalFill = Sprayer.getExternalFill,
                              getIsSprayerExternallyFilled = Sprayer.getIsSprayerExternallyFilled,
                              processSprayerArea = Sprayer.processSprayerArea } },
  } }
end

-- ── the vehicle (Vehicle:load: raw copies of the type table) ────────────────
local BOOM_HALF = 6
local function newSprayer(opts)
  opts = opts or {}
  local v = { id = 4242, isServer = true, speedLimit = 12, lastSpeed = (opts.speedKmh or 10) / 3600,
              ownerFarmId = 1, activeFarm = opts.farm or 1, turnedOn = true, ai = false,
              specializationNames = opts.specs or { "sprayer", "fillUnit", "workArea" } }
  for name, fn in pairs(g_vehicleTypeManager.types.sprayer.functions) do v[name] = fn end
  v.rootVehicle = v
  v.spec_fillUnit = { fillUnits = { [1] = { fillLevel = opts.level or 500, fillType = opts.product or UREA, capacity = 3000 } } }
  v.spec_sprayer = { workAreaParameters = {}, usageScale = { default = 1, workingWidth = BOOM_HALF * 2, fillTypeScales = {} },
                     supportedSprayTypes = {}, fillTypeSources = {} }
  local z = opts.z or -20.03
  local x0 = opts.x0 or 0
  local wa = { type = WorkAreaType.SPRAYER, functionName = "processSprayerArea",
               start = { x = x0 - BOOM_HALF, z = z }, width = { x = x0 + BOOM_HALF, z = z }, height = { x = x0 - BOOM_HALF, z = z - 1 } }
  wa.processingFunction = v.processSprayerArea          -- WorkArea:onLoad captured the instance copy
  v.spec_workArea = { workAreas = { wa } }
  v.rootNode = { x = x0, z = z }
  if opts.vww then
    -- VariableWorkWidth: the left section tips at the work area's start corner, the
    -- right section at its width corner (the preserver's furthest-node rule)
    v.spec_variableWorkWidth = { sections = { { isActive = true, maxWidthNode = wa.start },
                                              { isActive = true, maxWidthNode = wa.width } } }
  end
  v.getSprayerFillUnitIndex = function() return 1 end
  v.getFillUnitFillType = function(self, i) return self.spec_fillUnit.fillUnits[i].fillType end
  v.getFillUnitFillLevel = function(self, i) return self.spec_fillUnit.fillUnits[i].fillLevel end
  v.getFillUnitLastValidFillType = function(self, i) return self.spec_fillUnit.fillUnits[i].fillType end
  v.getFillUnitAllowsFillType = function() return true end
  v.getOwnerFarmId = function(self) return self.ownerFarmId end
  v.getActiveFarm = function(self) return self.activeFarm end
  v.getIsTurnedOn = function(self) return self.turnedOn end
  v.getIsAIActive = function(self) return self.ai end
  v.getIsFieldWorkActive = function() return true end
  v.getIsWorkAreaActive = function(self, a) return self.turnedOn end
  v.getWorkAreaWidth = function() return BOOM_HALF * 2 end
  v.getLastSpeed = function(self) return self.lastSpeed * 3600 end
  v.getActiveSprayType = function() return nil end
  v.getSprayerDoubledAmountActive = function(self) return self._doubled == true, true end
  v.raiseDirtyFlags = function() end
  v.stopCurrentAIJob = function(self, message) NATIVE.stops[#NATIVE.stops + 1] = message end
  return v
end
local function moveBoom(v, dz)
  local wa = v.spec_workArea.workAreas[1]
  wa.start.z, wa.width.z, wa.height.z = wa.start.z + dz, wa.width.z + dz, wa.height.z + dz
  v.rootNode.z = v.rootNode.z + dz
end
local DT = 36
local function tick(v)                                         -- WorkArea.lua:124-206
  Sprayer.onStartWorkAreaProcessing(v, DT, v.spec_workArea.workAreas)
  local processed = false
  for _, wa in ipairs(v.spec_workArea.workAreas) do
    if v:getIsWorkAreaActive(wa) then wa.processingFunction(v, wa, DT); processed = true end
  end
  Sprayer.onEndWorkAreaProcessing(v, DT, processed)
end
local function travelPerTick(v) return math.abs(v.lastSpeed) * DT end   -- m/ms x ms

-- ── the world ───────────────────────────────────────────────────────────────
local W
local function newWorld(opts)
  opts = opts or {}
  resetEngine()
  GROUND.fruitAt = nil
  GROUND.onField, GROUND.offFarmland = nil, nil
  FarmlandManager = { NOT_BUYABLE_FARM_ID = 255 }   -- 2^8 - 1 (FarmlandManager.lua:106)
  ENGINE.disk = {}
  local settings = { enabled = true, autoRateControl = true, showNotifications = true, nutrientCycles = true,
                     replenishmentRate = 3, tuningFertilizerEfficiency = 3, overlapPrevention = opts.overlap == true,
                     multiTankApplication = true }
  g_currentMission = {
    time = 1000, terrainSize = ENGINE.TERRAIN,
    missionInfo = { helperBuyFertilizer = opts.buy == true, helperSlurrySource = 1, helperManureSource = 1 },
    missionDynamicInfo = { isMultiplayer = false },
    environment = { currentDay = 5 },
    addMoney = function(_, amount) NATIVE.money[#NATIVE.money + 1] = amount end,
    vehicleSystem = setmetatable({ vehicles = {} }, { __index = VehicleSystem }),
    aiMessageManager = aiMessageManager(),
    hud = { showBlinkingWarning = function(_, text) NATIVE.notices[#NATIVE.notices + 1] = text end },
  }
  NATIVE.notices = {}
  g_server = {}
  local ss = setmetatable({
    fieldData = {}, settings = settings, isInitialized = true,
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
  }, { __index = SoilFertilitySystem })
  ss.valueMaps = SoilValueMaps.new()
  ss.valueMaps:initialize("savegame")
  local hm = HookManager.new()
  hm._sectionScratch = {}
  hm.getBoomCellPositions = function() return nil end   -- display sweep, not under test
  hm.getBoomLineEndpoints = function() return nil end
  ss.hookManager = hm
  ss.targetApplication = TargetApplication.new(ss)
  local rm = SprayerRateManager.new()
  g_SoilFertilityManager = { settings = settings, soilSystem = ss, sprayerRateManager = rm }
  hm._soilSystemRef = ss
  local v = newSprayer(opts)
  g_currentMission.vehicleSystem.vehicles = { v }
  -- the mod's own install sequence for these hooks, in installAll's order (the sprayer
  -- overlap gate sits right after harvest, ahead of all of them; RSF-F226 item 3)
  local seq = { "installSprayerOverlapGate", "installSprayerAreaHook", "installPurchaseRefillHook", "installExternalFillHook",
                "installSprayerStartHook", "installSprayerUsageHook", "installTargetApplicationHooks",
                "installExternalFillOptInHook", "registerCustomSprayTypes", "installDensityRefusalHook",
                "installTargetStartEnforcement", "installOverlapPreventionHook", "installSectionStatePreserver",
                "installDrainTokenHook" }
  local failed = {}
  for _, name in ipairs(seq) do
    local ok, err = pcall(HookManager[name], hm)
    if not ok then failed[#failed + 1] = name .. ": " .. tostring(err) end
  end
  -- the fields exist as the soil system creates them (getOrCreateField)
  ss:getOrCreateField(7, true)
  ss:getOrCreateField(9, true)
  ss.targetApplication:registerAIMessage()
  W = { ss = ss, hm = hm, rm = rm, v = v, vm = ss.valueMaps, settings = settings, installFailed = failed }
  return W
end

-- paint the field's carrier the way the soil store holds it (the real writer)
local FIELD7 = { { x = -30, z = -30 }, { x = 20, z = -30 }, { x = 20, z = 30 }, { x = -30, z = 30 } }
local function paintCarrier(n, p, k, verts)
  verts = verts or FIELD7
  W.vm:paintPolygon("nitrogen", verts, n)
  W.vm:paintPolygon("phosphorus", verts, p)
  W.vm:paintPolygon("potassium", verts, k)
end
local function layer(key) return W.vm:getLayerEntry(key).bvm end
local function px(key, x, z)
  local size = ENGINE.RESOLUTION
  local ix = math.floor((x + 32) / 64 * size)
  local iz = math.floor((z + 32) / 64 * size)
  return ENGINE.pixel(layer(key), ix, iz)
end
local function autoOn(v) W.rm:setAutoMode(v.id, true) end
local function run(v, n)
  for _ = 1, n do
    moveBoom(v, travelPerTick(v))
    g_currentMission.time = g_currentMission.time + DT
    tick(v)
  end
end
--- Run until a dose closes (the result shows litres spent), at most `limit` ticks.
local function runToDose(v, limit)
  for i = 1, limit or 40 do
    run(v, 1)
    local r = W.ss:getApplicationTargetResult(v)
    if r ~= nil and (r.physicalLitres or 0) > 0 then return r, i end
  end
  return W.ss:getApplicationTargetResult(v), nil
end
local function tank(v) return v.spec_fillUnit.fillUnits[1].fillLevel end
local function nonZeroDraws()
  local n = 0
  for _, c in ipairs(NATIVE.fuCalls) do if c.delta ~= 0 then n = n + 1 end end
  return n
end

-- =====================================================================
-- E0. The install sequence
-- =====================================================================
do
  newWorld({})
  T.eq("E0.1 the install sequence ran end to end (" .. table.concat(W.installFailed, " | ") .. ")", #W.installFailed, 0)
  T.ok("E0.2 the usage slot of the live sprayer is the SF-73 owned layer", W.hm:isOwnedLayerWrapper(rawget(W.v, "getSprayerUsage")))
  T.ok("E0.3 the field records exist and froze their baselines at creation",
       TargetApplication.validBaseline(W.ss.fieldData[7]._sf73Baseline))
  T.ok("E0.4 the boundary AI message registered through the manager (the index registry)",
       g_currentMission.aiMessageManager.classObjectToIndex[SoilTargetBoundaryAIMessage] ~= nil)
end

-- =====================================================================
-- E1. Priming, hold and the closing dose (UREA, own tank, wheat)
-- =====================================================================
local E1 = {}
do
  newWorld()
  paintCarrier(40, 39.8, 39.8)
  autoOn(W.v)
  local n0 = W.ss.fieldData[7].nitrogen
  local pixN0 = px("nitrogen", 0.5, -19.5)
  local dotN0 = px("nitrogen", 0.5, 0.5)
  -- the store's additive strip primitive is what the legacy dot and boom strip write
  -- N/P/K through; on a target cycle neither may call it for N, P or K
  local legacyNPK = 0
  local realAdd = W.vm.addPaintStrip
  W.vm.addPaintStrip = function(self, key, ...)
    if key == "nitrogen" or key == "phosphorus" or key == "potassium" then legacyNPK = legacyNPK + 1 end
    return realAdd(self, key, ...)
  end
  local level0 = tank(W.v)
  run(W.v, 1)
  local r1 = W.ss:getApplicationTargetResult(W.v)
  T.eq("E1.1 the first valid line is observation only (FOOTPRINT_PRIMING)", r1 and r1.reasons[1], "FOOTPRINT_PRIMING")
  T.eq("E1.2 priming buys and draws nothing", tank(W.v), level0)
  T.eq("E1.3 priming paints no native fertilizer", NATIVE.paints, 0)
  -- the held cycles: no whole carrier pixel closed yet
  local paintsBefore = NATIVE.paints
  run(W.v, 2)
  T.eq("E1.4 a held cycle draws nothing from the tank", tank(W.v), level0)
  T.ok("E1.5 a held cycle keeps native paint going (the closing cycle pays for it)", NATIVE.paints > paintsBefore)
  local r, ticks = runToDose(W.v, 20)
  E1.r = r
  T.ok("E1.6 the swept quad closed a pixel row and dosed within the travel of one grain", ticks ~= nil and ticks <= 12)
  T.eq("E1.7 the result is a FOOTPRINT analysis", r and r.scope, "FOOTPRINT")
  T.eq("E1.8 of wheat on field 7", (r and r.cropKey or "?") .. "/" .. tostring(r and r.fieldId), "wheat/7")
  T.eq("E1.9 N is the binding nutrient (UREA carries N only)", r and r.binding, "N")
  local drawn = level0 - tank(W.v)
  T.near("E1.10 physical litres are the magnitude of FillUnit's applied delta", r and r.physicalLitres, drawn, 1e-9)
  T.near("E1.11 the physical litres are the planned quote (a full removal)", r and r.plannedLitres, drawn, 1e-9)
  T.eq("E1.12 N, P and K are all inside the wheat window after the write: REACHED", r and r.doseState, "REACHED")
  local nRaw = r and r.nutrients.N.usefulDelta / STEP
  T.near("E1.13 the useful N delta is a whole number of carrier steps", nRaw - math.floor(nRaw + 0.5), 0, 1e-6)
  local pixN1 = px("nitrogen", 0.5, -19.5)
  T.eq("E1.14 the closed row's N pixel rose by exactly the useful raw delta", pixN1 - pixN0, math.floor(nRaw + 0.5))
  T.ok("E1.15 the coarse field N scalar moved with the actual litres (kept physical consequence)", W.ss.fieldData[7].nitrogen > n0)
  T.near("E1.16 the nutrient buffer holds the actual litres, once", W.ss.fieldData[7].nutrientBuffer[UREA], drawn, 1e-9)
  T.eq("E1.17 the legacy boom strip carried no N for a target cycle",
       px("nitrogen", 0.5, -18.2), px("nitrogen", 0.5, -25.5))
  local agr = r and r.agronomicLitres
  T.ok("E1.18 agronomic litres are known and never above the physical litres", agr ~= nil and agr <= r.physicalLitres + 1e-9)
  T.eq("E1.19 no continuation litres are invented", r and r.continuationLitres, nil)
  local copy = W.ss:getApplicationTargetResult(W.v)
  copy.nutrients.N.reading = -1
  T.ok("E1.20 the getter returns a copy: mutating it leaves the host's result alone",
       W.ss:getApplicationTargetResult(W.v).nutrients.N.reading ~= -1)
  -- the next closure starts where this one ended: its pixels are written once
  local pix1 = px("nitrogen", 0.5, -19.5)
  local r2 = runToDose(W.v, 20)
  T.eq("E1.21 the next closure does not write the previous row again", px("nitrogen", 0.5, -19.5), pix1)
  T.ok("E1.22 the next closure writes the next row", px("nitrogen", 0.5, -18.5) > pixN0)
  T.ok("E1.23 the sequence advances strictly", C.seqGreater(r2.sequence, r.sequence))
  -- the spray point this bench reports (the root at the origin) is where the legacy
  -- narrow-tool dot would have added N; on a target cycle it adds none
  T.eq("E1.24 no legacy N dot on a target cycle (the spray point keeps its painted value)",
       px("nitrogen", 0.5, 0.5), dotN0)
  T.eq("E1.25 no legacy N/P/K dot or strip write was even attempted on a target cycle", legacyNPK, 0)
end

-- =====================================================================
-- E2. A refused cycle at a crop boundary spends and paints nothing
-- =====================================================================
do
  newWorld({ z = 10.03 })
  paintCarrier(40, 39.8, 39.8)
  autoOn(W.v)
  run(W.v, 1)                        -- prime
  local level0 = tank(W.v)
  local n0 = W.ss.fieldData[7].nitrogen
  local refused, paintsDuring, drawsDuring, bufferDuring = nil, 0, 0, nil
  for _ = 1, 40 do
    local p0, d0 = NATIVE.paints, nonZeroDraws()
    local buf0 = W.ss.fieldData[7].nutrientBuffer and W.ss.fieldData[7].nutrientBuffer[UREA] or 0
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r ~= nil and r.reasons[1] == "MIXED_CROP" then
      refused = r
      paintsDuring = NATIVE.paints - p0
      drawsDuring = nonZeroDraws() - d0
      local buf1 = W.ss.fieldData[7].nutrientBuffer and W.ss.fieldData[7].nutrientBuffer[UREA] or 0
      bufferDuring = buf1 - buf0
      break
    end
  end
  T.ok("E2.1 approaching the barley strip, the witness refuses with MIXED_CROP", refused ~= nil)
  T.eq("E2.2 the refusal is INACTIVE (an honest pause, not unknown)", refused and refused.doseState, "INACTIVE")
  T.eq("E2.3 the refused cycle paints no native fertilizer", paintsDuring, 0)
  T.eq("E2.4 the refused cycle draws nothing from the tank", drawsDuring, 0)
  T.eq("E2.5 the refused cycle credits no Soil nutrient buffer", bufferDuring, 0)
  T.eq("E2.6 the refused cycle spends zero target litres", refused and refused.physicalLitres, 0)
  T.eq("E2.7 the product stays resolved on the work area (no false out-of-fill)", W.v.spec_sprayer.workAreaParameters.sprayFillType, UREA)
end

-- =====================================================================
-- E2b. The refused cycle says why, throttled (R15, truthful UI (c))
-- =====================================================================
do
  newWorld({ z = 10.03 })
  paintCarrier(40, 39.8, 39.8)
  autoOn(W.v)
  local lines, realDebug = {}, SoilLogger.debug
  SoilLogger.debug = function(fmt, ...)
    local ok, s = pcall(string.format, fmt, ...)
    lines[#lines + 1] = ok and s or tostring(fmt)
  end
  local function refusalLines()
    local out = {}
    for _, l in ipairs(lines) do
      if l:find("[SF-73] target cycle refused", 1, true) and l:find("reasons MIXED_CROP", 1, true) then out[#out + 1] = l end
    end
    return out
  end
  local function mixed() local r = W.ss:getApplicationTargetResult(W.v) return r ~= nil and r.reasons[1] == "MIXED_CROP" end
  run(W.v, 1)                        -- prime
  local refusedTicks = 0
  for _ = 1, 40 do
    run(W.v, 1)
    if mixed() then refusedTicks = refusedTicks + 1 end
    if refusedTicks == 3 then break end
  end
  local got = refusalLines()
  T.eq("E2b.1 [reached] three refused MIXED_CROP cycles in a row", refusedTicks, 3)
  T.eq("E2b.2 NAMED: they log their reason once, not once per cycle (the approach's priming refusal is its own change, its own line)", #got, 1)
  T.ok("E2b.3 the line names the vehicle, the product, the state and the reason (" .. tostring(got[1]) .. ")",
       got[1] ~= nil and got[1]:find("vehicle 4242", 1, true) ~= nil and got[1]:find("product UREA", 1, true) ~= nil
       and got[1]:find("state INACTIVE", 1, true) ~= nil and got[1]:find("reasons MIXED_CROP", 1, true) ~= nil)
  g_currentMission.time = g_currentMission.time + (TargetApplication.REFUSAL_LOG_MS or 4000)
  run(W.v, 1)
  T.eq("E2b.4 the same refusal still holding 4 s later logs once more", tostring(mixed()) .. "/" .. #refusalLines(), "true/2")
  -- The key is (state, reasons, field): a new reason under the same state and field is a change.
  local before = #lines
  local st = {}
  local ta = W.ss.targetApplication
  local one = ta:noteRefusal(st, W.v, { refused = true, state = "INACTIVE", reasons = { "MIXED_CROP" }, fieldId = 7, fillType = UREA })
  local two = ta:noteRefusal(st, W.v, { refused = true, state = "INACTIVE", reasons = { "MIXED_CROP" }, fieldId = 7, fillType = UREA })
  local three = ta:noteRefusal(st, W.v, { refused = true, state = "INACTIVE", reasons = { "DENIED_SHARE" }, fieldId = 7, fillType = UREA })
  T.eq("E2b.5 a repeat is held, a new reason under the same state and field logs at once",
       tostring(one) .. "/" .. tostring(two) .. "/" .. tostring(three) .. "/" .. (#lines - before), "true/false/true/2")
  -- A machine switched off while AUTO stays armed: a native-inactive cycle, the machine not
  -- working, never a target refusal line (the R-15 build note).
  W.v.turnedOn = false
  local before6 = #lines
  run(W.v, 3)
  local r6 = W.ss:getApplicationTargetResult(W.v)
  local refusedLines6 = 0
  for k = before6 + 1, #lines do if lines[k]:find("[SF-73] target cycle refused", 1, true) then refusedLines6 = refusedLines6 + 1 end end
  T.ok("E2b.6 [reached] switched off, the cycle is native-inactive (INACTIVE, no reason)", r6 ~= nil and r6.doseState == "INACTIVE" and #r6.reasons == 0)
  T.eq("E2b.7 NAMED: and it logs no target-refusal line", refusedLines6, 0)
  SoilLogger.debug = realDebug
end

-- =====================================================================
-- E3. Actual litres are the applied delta: a short removal is APPLICATION_FAILED
-- =====================================================================
do
  newWorld()
  paintCarrier(40, 39.8, 39.8)
  autoOn(W.v)
  run(W.v, 1)
  -- the tank's owner refuses the draw this time (FillUnit returns 0 applied)
  W.v._accessDenied = true
  local r = nil
  for _ = 1, 20 do
    run(W.v, 1)
    r = W.ss:getApplicationTargetResult(W.v)
    if r and r.doseState == "APPLICATION_FAILED" then break end
  end
  T.eq("E3.1 a dose whose removal came back short is APPLICATION_FAILED", r and r.doseState, "APPLICATION_FAILED")
  T.eq("E3.2 the physical litres are what FillUnit applied (zero), never the planned quote", r and r.physicalLitres, 0)
  T.eq("E3.3 no agronomic litres are invented", r and r.agronomicLitres, nil)
  T.eq("E3.4 target automatic stopped for the vehicle", W.rm:getAutoMode(W.v.id), false)
  T.eq("E3.5 the result is the inactive final one", r and r.active, false)
  T.ok("E3.6 the farmer is told product was spent and the result is unconfirmed", #NATIVE.notices >= 1)
end
do
  -- a partial removal: another writer took stock between the quote and native's drain
  newWorld()
  paintCarrier(40, 39.8, 39.8)
  autoOn(W.v)
  run(W.v, 1)
  local r = nil
  for _ = 1, 20 do
    moveBoom(W.v, travelPerTick(W.v))
    g_currentMission.time = g_currentMission.time + DT
    Sprayer.onStartWorkAreaProcessing(W.v, DT, W.v.spec_workArea.workAreas)
    local wap = W.v.spec_sprayer.workAreaParameters
    if (wap.usage or 0) > 0 then
      W.v.spec_fillUnit.fillUnits[1].fillLevel = wap.usage * 0.4    -- the stock now covers 40 % of it
    end
    for _, wa in ipairs(W.v.spec_workArea.workAreas) do wa.processingFunction(W.v, wa, DT) end
    local bufBefore = W.ss.fieldData[7].nutrientBuffer and W.ss.fieldData[7].nutrientBuffer[UREA] or 0
    Sprayer.onEndWorkAreaProcessing(W.v, DT, true)
    r = W.ss:getApplicationTargetResult(W.v)
    if (wap.usage or 0) > 0 then
      local buf = W.ss.fieldData[7].nutrientBuffer[UREA] - bufBefore
      T.near("E3.7 the consequence path entered with the applied litres, not the request", buf, wap.usage * 0.4, 1e-9)
      break
    end
  end
  T.eq("E3.8 a partial removal is APPLICATION_FAILED", r and r.doseState, "APPLICATION_FAILED")
  T.ok("E3.9 its physical litres are the applied 40 %", r and r.physicalLitres > 0 and r.plannedLitres ~= nil and math.abs(r.physicalLitres - 0.4 * r.plannedLitres) < 1e-6)
end

-- =====================================================================
-- E4. The frozen writer: saturate the original overflow cohort, then the band
-- =====================================================================
do
  newWorld()
  -- N low enough that the useful delta exceeds 27 raw steps: only then does a pixel at
  -- raw 200 fall in the band ONE order adds to and the OTHER order then saturates
  paintCarrier(30, 39.8, 39.8)
  -- one pixel of the first closed row sits high on the N layer, one mid-high, one low,
  -- written through the engine modifier the store itself uses
  local e = W.vm:getLayerEntry("nitrogen")
  local function writeRaw(x, z, raw)
    local modifier = DensityMapModifier.new(e.bvm, 0, 8, 1)
    modifier:clearPolygonPoints()
    modifier:addPolygonPointWorldCoords(x - 0.4, z - 0.4)
    modifier:addPolygonPointWorldCoords(x + 0.4, z - 0.4)
    modifier:addPolygonPointWorldCoords(x + 0.4, z + 0.4)
    modifier:addPolygonPointWorldCoords(x - 0.4, z + 0.4)
    modifier:executeSet(raw)
  end
  writeRaw(-3.5, -19.5, 252)
  writeRaw(-2.5, -19.5, 200)
  writeRaw(-1.5, -19.5, 60)
  autoOn(W.v)
  run(W.v, 1)
  local r = runToDose(W.v, 20)
  local d = r and math.floor(r.nutrients.N.usefulDelta / STEP + 0.5) or 0
  T.ok("E4.1 a useful delta wide enough to separate the two orders was written (d >= 28)", d >= 28)
  T.eq("E4.2 a pixel in the original overflow cohort saturates at the ceiling", px("nitrogen", -3.5, -19.5), 255)
  T.eq("E4.3 a pixel below the cohort takes the whole delta once (saturate ran BEFORE the band)",
       px("nitrogen", -2.5, -19.5), math.min(255, 200 + d))
  T.eq("E4.4 an interior pixel takes the delta", px("nitrogen", -1.5, -19.5), 60 + d)
  T.eq("E4.5 raw zero outside the field stays no-data", px("nitrogen", -31.5, -31.5), 0)
end

-- =====================================================================
-- E5. SHORT_QUANTIZED is reported and never banked
-- =====================================================================
do
  newWorld()
  -- FERTILIZER (N 41.1, P 44.4, K 24.7, passthrough) on wheat. Every carrier is a
  -- whole raw value, as the store holds it. [#1263] P is 0.27 of the old 164.6, so the N
  -- carrier is one raw step lower than before (139 everywhere, not 139 / 140 in
  -- alternate columns): the N-bound dose then carries P by 44.4 / 41.1 of N's, still above
  -- the 0.236 P is short and still under one raw step.
  --   N: raw 139, so N binds with a small need;
  --   P: raw 100, 0.236 under P's lower edge; the binding dose requests enough of P
  --      to reach the window, and that is less than one raw step (0.394), so
  --      its useful write is zero;
  --   K: raw 101, inside its window, so K neither binds first nor falls short.
  W.v.spec_fillUnit.fillUnits[1].fillType = FERT
  local function valueOf(raw) return (raw - 1) / 254 * 100 end
  paintCarrier(valueOf(139), valueOf(100), valueOf(101))
  local e = W.vm:getLayerEntry("nitrogen")
  for x = -30, 19, 2 do
    local m = DensityMapModifier.new(e.bvm, 0, 8, 1)
    m:clearPolygonPoints()
    m:addPolygonPointWorldCoords(x + 0.05, -30); m:addPolygonPointWorldCoords(x + 0.95, -30)
    m:addPolygonPointWorldCoords(x + 0.95, 30);  m:addPolygonPointWorldCoords(x + 0.05, 30)
    m:executeSet(139)
  end
  autoOn(W.v)
  run(W.v, 1)
  local pBefore = px("phosphorus", 0.5, -19.5)
  local r = runToDose(W.v, 20)
  T.ok("E5.0 the blend dosed, N-bound", r ~= nil and r.binding == "N" and (r.physicalLitres or 0) > 0)
  T.ok("E5.1 P's requested delta was positive and under one raw step",
       r ~= nil and (r.nutrients.P.requestedDelta or 0) > 0 and r.nutrients.P.requestedDelta < STEP)
  T.eq("E5.2 P's useful write quantized to zero", r and r.nutrients.P.usefulDelta, 0)
  T.eq("E5.3 the pass is SHORT_QUANTIZED (reported, not hidden)", r and r.doseState, "SHORT_QUANTIZED")
  T.eq("E5.4 no P pixel moved (nothing written below one step)", px("phosphorus", 0.5, -19.5), pBefore)
  run(W.v, 30)
  T.eq("E5.5 never banked: later closures never catch the lost fraction up on that row",
       px("phosphorus", 0.5, -19.5), pBefore)
  T.eq("E5.6 no remainder is kept on the field record", W.ss.fieldData[7]._sf73Pending, nil)
end

-- =====================================================================
-- E6. The helper's boundary stop: 10 m of counted refusals (spec
-- SoilFertilizer-auto-helper-edge-stop, C; before: two refused cycles)
-- =====================================================================
-- The boom at x0 = 24 spans x 18 to 30: farmland 7 (farm 1) and farmland 9 (farm 2's field),
-- so every cycle refuses (FARM_ACCESS, MIXED_FIELD) with field ground under it.
-- the decided distance (D4); read from the code, 10 m when the code has none (development)
EDGE.STOP_M = TargetApplication.HELPER_STOP_DISTANCE or 10
function EDGE.helperRunToStop(opts, limit)
  newWorld(opts)
  paintCarrier(40, 39.8, 39.8)
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 1)
  local z0 = W.v.rootNode.z
  for _ = 1, limit or 200 do
    run(W.v, 1)
    if #NATIVE.stops > 0 then break end
  end
  return W.v.rootNode.z - z0
end
do
  local travelled = EDGE.helperRunToStop({ x0 = 24, z = -20.03 })
  T.eq("E6.1 the helper over another farm's field is stopped once", #NATIVE.stops, 1)
  T.ok("E6.1b after 10 m of travel, not before (" .. string.format("%.2f", travelled) .. " m)",
       travelled >= EDGE.STOP_M - 1e-6 and travelled < EDGE.STOP_M + 0.2)
  T.ok("E6.2 with the registered Soil boundary message, not an out-of-fill", NATIVE.stops[1] ~= nil
       and getmetatable(NATIVE.stops[1]) ~= nil and getmetatable(NATIVE.stops[1]).__index == SoilTargetBoundaryAIMessage)
  T.eq("E6.3 the message text is the Soil boundary key", NATIVE.stops[1] and NATIVE.stops[1]:getI18NText(), "sf_target_ai_boundary")
end
do
  -- the boom wholly on another farm's field: here field ground is only farm 2's farmland 9
  -- (x 20 to 32), and the boom at x0 = 26 spans it; the ring's x 19.5 column is off-field
  -- ground with no farmland (an edge cell)
  newWorld({ x0 = 26, z = -20.03 })
  GROUND.onField = function(x, z) return x >= 20 and x < 32 and z >= -30 and z < 30 end
  paintCarrier(40, 39.8, 39.8)
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 1)
  local r = W.ss:getApplicationTargetResult(W.v)
  local z0 = W.v.rootNode.z
  for _ = 1, 200 do run(W.v, 1); if #NATIVE.stops > 0 then break end end
  local travelled = W.v.rootNode.z - z0
  T.eq("E6.7 a boom wholly on another farm's field refuses: FARM_ACCESS", r and r.reasons and r.reasons[1], "FARM_ACCESS")
  T.ok("E6.8 and the helper stops there after 10 m, not before (" .. string.format("%.2f", travelled) .. " m)",
       #NATIVE.stops == 1 and travelled >= EDGE.STOP_M - 1e-6 and travelled < EDGE.STOP_M + 0.2)
end
-- The same boom on farm 2's field, other land and access cases (helper, AUTO on)
function EDGE.farm9Helper(setup)
  newWorld({ x0 = 26, z = -20.03 })
  GROUND.onField = function(x, z) return x >= 20 and x < 32 and z >= -30 and z < 30 end
  paintCarrier(40, 39.8, 39.8, { { x = -32, z = -32 }, { x = 32, z = -32 }, { x = 32, z = 32 }, { x = -32, z = 32 } })
  if setup then setup(W.v) end
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 1)
  local r = W.ss:getApplicationTargetResult(W.v)
  local z0 = W.v.rootNode.z
  local doses = 0
  for _ = 1, 200 do
    run(W.v, 1)
    local rr = W.ss:getApplicationTargetResult(W.v)
    if rr ~= nil and (rr.physicalLitres or 0) > 0 then doses = doses + 1 end
    if #NATIVE.stops > 0 then break end
  end
  return r, W.v.rootNode.z - z0, doses
end
do
  local saved9 = FARMLAND_OWNER[9]
  FARMLAND_OWNER[9] = nil                             -- farmland 9 has no owner
  local r, travelled = EDGE.farm9Helper()
  FARMLAND_OWNER[9] = saved9
  T.ok("E6.9 unowned field ground under the whole boom refuses (FARM_ACCESS) and stops the helper after 10 m (" ..
       string.format("%.2f", travelled) .. " m)", r and r.reasons and r.reasons[1] == "FARM_ACCESS"
       and #NATIVE.stops == 1 and travelled >= EDGE.STOP_M - 1e-6)
end
do
  -- a mission vehicle: the sprayer's own access test (WorkArea:getIsAccessibleAtWorldPosition)
  -- answers for the contract field
  local r, travelled = EDGE.farm9Helper(function(v)
    v.getIsAccessibleAtWorldPosition = function() return false end
  end)
  T.ok("E6.10 a contract field without access for this work refuses (FARM_ACCESS) and stops the helper after 10 m (" ..
       string.format("%.2f", travelled) .. " m)", r and r.reasons and r.reasons[1] == "FARM_ACCESS"
       and #NATIVE.stops == 1 and travelled >= EDGE.STOP_M - 1e-6)
  local _, _, doses = EDGE.farm9Helper(function(v)
    v.getIsAccessibleAtWorldPosition = function() return true end
  end)
  T.ok("E6.11 the same contract field with access doses, and the helper is not stopped (" .. doses .. " dosing results)",
       doses > 0 and #NATIVE.stops == 0)
end
do
  -- a whole grass field (not a crop AUTO feeds): every cycle refuses with field ground under it
  newWorld({ z = -20.03 })
  GROUND.fruitAt = function() return 3, 3 end
  paintCarrier(40, 39.8, 39.8)
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 1)
  local z0 = W.v.rootNode.z
  for _ = 1, 200 do run(W.v, 1); if #NATIVE.stops > 0 then break end end
  T.ok("E6.12 a helper over a whole grass field (UNSUPPORTED_CROP) stops after 10 m (" ..
       string.format("%.2f", W.v.rootNode.z - z0) .. " m)", #NATIVE.stops == 1 and W.v.rootNode.z - z0 >= EDGE.STOP_M - 1e-6)
end
do
  -- a helper refuses for 8 m, the player takes over for 1 m, then a helper again for 3 m: the
  -- hand driving resets the count, so no stop
  newWorld({ x0 = 24, z = -20.03 })
  paintCarrier(40, 39.8, 39.8)
  autoOn(W.v)
  W.v.ai = true
  run(W.v, 80)
  local before = #NATIVE.stops
  W.v.ai = false
  run(W.v, 10)
  W.v.ai = true
  run(W.v, 30)
  T.eq("E6.13 8 m of helper refusals, 1 m by hand, 3 m of helper refusals: no stop (the hand driving resets the count)",
       before .. "/" .. #NATIVE.stops, "0/0")
end
do
  -- registration failed: the native registered AIMessageErrorUnknown, never a string
  newWorld({ x0 = 24, z = -20.03 })
  paintCarrier(40, 39.8, 39.8)
  W.ss.targetApplication.aiMessageClass = nil
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 1)
  for _ = 1, 200 do run(W.v, 1); if #NATIVE.stops > 0 then break end end
  T.ok("E6.4 without a registered class the stop uses the native AIMessageErrorUnknown",
       NATIVE.stops[1] ~= nil and NATIVE.stops[1].unknown == true)
end
do
  -- #1207: ground with no crop is known ground. The stop names it, in its own registered class
  -- (AIJobStopEvent sends the class index, so a field on one instance would not reach a client).
  newWorld({ z = 10.03 })
  paintCarrier(40, 39.8, 39.8)
  GROUND.fruitAt = function() return 0, 0 end
  W.v.ai = true
  autoOn(W.v)
  for _ = 1, 200 do
    run(W.v, 1)
    if #NATIVE.stops > 0 then break end
  end
  GROUND.fruitAt = nil
  T.eq("E6.5 a helper over ground with no crop is stopped once", #NATIVE.stops, 1)
  T.eq("E6.6 the stop names unplanted ground, not unknown ground",
       NATIVE.stops[1] and NATIVE.stops[1]:getI18NText(), "sf_target_ai_bare_ground")
  T.ok("E6.7 the bare ground class is registered through the manager, after the boundary class",
       g_currentMission.aiMessageManager.classObjectToIndex[SoilTargetBareGroundAIMessage] == 2
       and g_currentMission.aiMessageManager.classObjectToIndex[SoilTargetBoundaryAIMessage] == 1)
end
do
  -- One helper stop under `fruitAt` ground: the text key of the stop, and every reason seen on the way.
  local function bareStop(opts, fruitAt, setup)
    newWorld(opts)
    paintCarrier(40, 39.8, 39.8)
    if setup then setup(W) end
    GROUND.fruitAt = fruitAt
    W.v.ai = true
    autoOn(W.v)
    local seen = {}
    for _ = 1, 200 do
      run(W.v, 1)
      local r = W.ss:getApplicationTargetResult(W.v)
      for _, x in ipairs(r and r.reasons or {}) do seen[x] = true end
      if #NATIVE.stops > 0 then break end
    end
    GROUND.fruitAt = nil
    T.eq("E6.* the helper is stopped exactly once", #NATIVE.stops, 1)
  return NATIVE.stops[1] and NATIVE.stops[1]:getI18NText(), seen
  end
  local BARE_ALL = function() return 0, 0 end
  -- precedence: the bare line only when bare ground is the reason a surface names
  local key, seen = bareStop({ z = 10.03 }, function(x) if x > 0 then return 0, 0 end return 1, 9 end)
  T.ok("E6.8 bare ground beside stubble carries both reasons", seen.BARE_GROUND == true and seen.UNSUPPORTED_CROP == true)
  T.eq("E6.9 and the stop names the bare ground (it outranks no growing crop)", key, "sf_target_ai_bare_ground")
  key, seen = bareStop({ z = 10.03, x0 = 16 }, BARE_ALL)
  T.ok("E6.10 bare ground beside another farm's land carries both reasons", seen.FARM_ACCESS == true and seen.BARE_GROUND == true)
  T.eq("E6.11 and the denied access keeps the general line", key, "sf_target_ai_boundary")
  FARMLAND_OWNER[9] = 1   -- both farmlands are ours: only the field boundary is in the way
  key, seen = bareStop({ z = 10.03, x0 = 20 }, BARE_ALL)
  FARMLAND_OWNER[9] = 2
  T.ok("E6.12 bare ground across two of our fields carries MIXED_FIELD and BARE_GROUND, with no denied access",
       seen.MIXED_FIELD == true and seen.BARE_GROUND == true and seen.FARM_ACCESS == nil)
  T.eq("E6.13 and the field boundary keeps the general line", key, "sf_target_ai_boundary")
  key = bareStop({ z = 10.03 }, BARE_ALL, function(w) w.ss.targetApplication.aiBareMessageClass = nil end)
  T.eq("E6.14 only the boundary class registered: bare ground falls back to the general line", key, "sf_target_ai_boundary")
end
do
  -- registerAIMessage twice (a mission reload): the indexes stay 1 and 2 and both classes stay set
  newWorld({})
  local ta, mgr = W.ss.targetApplication, g_currentMission.aiMessageManager
  ta:registerAIMessage()
  T.ok("E6.15 a second registerAIMessage keeps the classes at index 1, 2 and 3 (boundary, bare ground, N-fixing #1192)",
       ta.aiMessageClass == SoilTargetBoundaryAIMessage and ta.aiBareMessageClass == SoilTargetBareGroundAIMessage
       and ta.aiNFixingMessageClass == SoilTargetNFixingAIMessage
       and mgr.classObjectToIndex[SoilTargetBoundaryAIMessage] == 1 and mgr.classObjectToIndex[SoilTargetBareGroundAIMessage] == 2
       and mgr.classObjectToIndex[SoilTargetNFixingAIMessage] == 3
       and #mgr.messages == 3)
  -- the manager refuses the second name: the boundary class stays usable, the bare class is unset
  mgr.messages, mgr.classObjectToIndex = {}, {}
  local realRegister = mgr.registerMessage
  mgr.registerMessage = function(self, name, class)
    if name == TargetApplication.AI_BARE_MESSAGE_NAME then return nil end
    return realRegister(self, name, class)
  end
  local ok = ta:registerAIMessage()
  T.ok("E6.16 a refused second registration leaves the boundary class set and the bare class unset",
       ok == true and ta.aiMessageClass == SoilTargetBoundaryAIMessage and ta.aiBareMessageClass == nil)
end
do
  -- without the registered classes: the host notice carries the matching reason
  newWorld({ z = 10.03 })
  paintCarrier(40, 39.8, 39.8)
  W.ss.targetApplication.aiMessageClass = nil
  W.ss.targetApplication.aiBareMessageClass = nil
  local shown = {}
  W.ss.showNotification = function(_, _title, body) shown[#shown + 1] = body end
  GROUND.fruitAt = function() return 0, 0 end
  W.v.ai = true
  autoOn(W.v)
  for _ = 1, 200 do run(W.v, 1); if #NATIVE.stops > 0 then break end end
  GROUND.fruitAt = nil
  T.ok("E6.17 unregistered: native AIMessageErrorUnknown, and the host notice names unplanted ground",
       NATIVE.stops[1] ~= nil and NATIVE.stops[1].unknown == true and #shown == 1
       and shown[1] == g_i18n:getText("sf_target_ai_bare_ground_host"))
end
do
  -- the 1 m barley strip at z 12: a short refusal (about 3 m with the paint depth and the
  -- ring) after a dosing run does not stop the helper
  newWorld({ z = 4.03 })
  paintCarrier(40, 39.8, 39.8)
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 150)
  T.eq("E6.5 a short refusal (a 1 m crop strip) after 8 m of dosing does not stop the helper", #NATIVE.stops, 0)
end
do
  -- two grass strips (z -16 to -10 and 2 to 6; grass is not a crop AUTO feeds, so every cycle
  -- over a strip refuses): each refuses for under 10 m, together for more; the doses between
  -- them start the count again
  newWorld({ z = -20.03 })
  GROUND.fruitAt = function(_x, z)
    if (z >= -16 and z < -10) or (z >= 2 and z < 6) then return 3, 3 end
    return nil
  end
  paintCarrier(40, 39.8, 39.8)
  W.v.ai = true
  autoOn(W.v)
  local doses = 0
  for _ = 1, 300 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r ~= nil and (r.physicalLitres or 0) > 0 then doses = doses + 1 end
    if #NATIVE.stops > 0 then break end
  end
  T.ok("E6.6 two short refusals with doses between them do not add up: no stop (" .. doses .. " dosing results)",
       #NATIVE.stops == 0 and doses > 0)
end

-- =====================================================================
-- E13. The field edge (spec SoilFertilizer-auto-helper-edge-stop, B + C)
-- =====================================================================
-- The field ends at x = -30. A boom at x0 = -24.5 spans x -30.5 to -18.5: one 0.5 m column
-- of off-field cells (1 of 24 columns, about 4%) is under the paint polygon.
EDGE.WIDE = { { x = -32, z = -32 }, { x = 32, z = -32 }, { x = 32, z = 32 }, { x = -32, z = 32 } }
function EDGE.edgeRun(offFarmland, ticks)
  newWorld({ x0 = -24.5, z = -20.03 })
  GROUND.offFarmland = offFarmland
  paintCarrier(40, 39.8, 39.8, EDGE.WIDE)
  W.v.ai = true
  autoOn(W.v)
  local tank0 = tank(W.v)
  local doses = 0
  for _ = 1, ticks or 200 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r ~= nil and (r.physicalLitres or 0) > 0 then doses = doses + 1 end
    if #NATIVE.stops > 0 then break end
  end
  return doses, tank0 - tank(W.v)
end
do
  local doses, used = EDGE.edgeRun(0)
  T.eq("E13.1 NAMED: an edge pass over ground with no farmland (4% of the cells) is not stopped in 20 m", #NATIVE.stops, 0)
  T.ok("E13.2 NAMED: and it doses (" .. doses .. " dosing results, " .. string.format("%.3f", used) .. " L)", doses > 0 and used > 0)
end
do
  local doses = EDGE.edgeRun(255)
  T.ok("E13.3 the same edge over not-buyable land (a road, id 255) doses and is not stopped",
       doses > 0 and #NATIVE.stops == 0)
end
do
  local doses = EDGE.edgeRun(7)
  T.ok("E13.4 the same edge over the field's own farmland (a verge) doses and is not stopped",
       doses > 0 and #NATIVE.stops == 0)
end
do
  newWorld({ x0 = -24.5, z = -20.03 })
  GROUND.offFarmland = 5
  paintCarrier(40, 39.8, 39.8, EDGE.WIDE)
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 1)
  local r = W.ss:getApplicationTargetResult(W.v)
  local z0 = W.v.rootNode.z
  for _ = 1, 200 do run(W.v, 1); if #NATIVE.stops > 0 then break end end
  local travelled = W.v.rootNode.z - z0
  T.eq("E13.5 an edge over another farmland's ground refuses: UNKNOWN_GROUND", r and r.reasons and r.reasons[1], "UNKNOWN_GROUND")
  T.ok("E13.6 and stops the helper after 10 m, not before (" .. string.format("%.2f", travelled) .. " m)",
       #NATIVE.stops == 1 and travelled >= EDGE.STOP_M - 1e-6)
end
do
  -- the charge is the whole quad's (D3): the edge pass and the same pass inside the field
  -- draw the same litres over the same travel
  local _, usedEdge = EDGE.edgeRun(0, 120)
  newWorld({ x0 = -10, z = -20.03 })
  paintCarrier(40, 39.8, 39.8, EDGE.WIDE)
  W.v.ai = true
  autoOn(W.v)
  local tank0 = tank(W.v)
  run(W.v, 120)
  local usedInside = tank0 - tank(W.v)
  T.ok("E13.7 the edge pass is charged as the full boom width, as inside the field (" ..
       string.format("%.4f", usedEdge) .. " L and " .. string.format("%.4f", usedInside) .. " L)",
       usedInside > 0 and math.abs(usedEdge - usedInside) < 1e-6 * math.max(1, usedInside))
end
do
  -- more than 10%: x0 = -25.5 puts 1.5 m of the boom (3 of 24 columns, 12.5%) off field
  newWorld({ x0 = -25.5, z = -20.03 })
  paintCarrier(40, 39.8, 39.8, EDGE.WIDE)
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 1)
  local r = W.ss:getApplicationTargetResult(W.v)
  T.eq("E13.8 1.5 m of a 12 m boom off field (12.5%) is more than 10%: refused, UNKNOWN_GROUND",
       r and r.reasons and r.reasons[1], "UNKNOWN_GROUND")
end
do
  -- course start: the field starts at z = -10; the boom starts 14 m before it, wholly off
  -- field (neutral, no travel counted), then enters the field and doses
  newWorld({ z = -24.03 })
  GROUND.onField = function(x, z) return x >= -30 and x < 30 and z >= -10 and z < 30 end
  paintCarrier(40, 39.8, 39.8, EDGE.WIDE)
  W.v.ai = true
  autoOn(W.v)
  local doses = 0
  for _ = 1, 250 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r ~= nil and (r.physicalLitres or 0) > 0 then doses = doses + 1 end
    if #NATIVE.stops > 0 then break end
  end
  T.eq("E13.9 NAMED: a course start 14 m before the field (boom wholly off field) does not stop the helper",
       #NATIVE.stops, 0)
  T.ok("E13.10 and the helper doses once on the field", doses > 0)
end
do
  -- a boom wholly off the map is a walk that did not finish (OUTSIDE_MAP): counted, so the
  -- helper stops after 10 m (fieldCells is nil, not 0)
  local travelled = EDGE.helperRunToStop({ x0 = 40, z = -20.03 })
  T.eq("E13.11 a walk that did not finish (off the map) is counted: the helper stops", #NATIVE.stops, 1)
  T.ok("E13.12 after 10 m, not before (" .. string.format("%.2f", travelled) .. " m)",
       travelled >= EDGE.STOP_M - 1e-6)
end
do
  -- a jump longer than 10 m in one cycle (a reset or moved helper) starts the count again
  newWorld({ x0 = 24, z = -20.03 })
  paintCarrier(40, 39.8, 39.8)
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 60)                              -- 6 m of counted refusals
  moveBoom(W.v, 11)                         -- one cycle 11 m on
  run(W.v, 1)
  local z0 = W.v.rootNode.z
  T.eq("E13.13 a jump of 11 m in one cycle does not stop the helper", #NATIVE.stops, 0)
  for _ = 1, 200 do run(W.v, 1); if #NATIVE.stops > 0 then break end end
  T.ok("E13.14 the count starts again after the jump: the stop comes 10 m later (" ..
       string.format("%.2f", W.v.rootNode.z - z0) .. " m)",
       #NATIVE.stops == 1 and W.v.rootNode.z - z0 >= EDGE.STOP_M - 0.2)
end
do
  -- a manual driver is never stopped, and the edge pass doses for him too
  newWorld({ x0 = -24.5, z = -20.03 })
  paintCarrier(40, 39.8, 39.8, EDGE.WIDE)
  autoOn(W.v)
  local r = runToDose(W.v, 80)
  T.ok("E13.15 a manual driver's edge pass doses", r ~= nil and (r.physicalLitres or 0) > 0)
end

-- =====================================================================
-- E7. Refusals by actor and source
-- =====================================================================
local function firstRefusal(opts, setup)
  newWorld(opts)
  paintCarrier(40, 39.8, 39.8)
  if setup then setup(W.v) end
  autoOn(W.v)
  local level0 = tank(W.v)
  run(W.v, 8)
  return W.ss:getApplicationTargetResult(W.v), level0 - tank(W.v)
end
do
  -- E7.1, E7.2, E7.7, E7.8 (a cultivator or seeder refused by AUTO) are gone: AUTO does
  -- not take those machines at all (E15).
  local r, drawn = firstRefusal({ specs = { "sprayer", "fillUnit", "pdlc_pumpsAndHosesPack.umbilicalSprayer" } })
  T.eq("E7.3 an umbilical sprayer is outside the one litre contract", r and r.reasons[1], "SOURCE_CONTRACT_UNAVAILABLE")
  T.eq("E7.4 and spends nothing", drawn, 0)
  r, drawn = firstRefusal({}, function(v) v._doubled = true end)
  T.eq("E7.5 an effective doubled amount refuses the one-rate target", r and r.reasons[1], "DOUBLED_AMOUNT_ACTIVE")
  T.eq("E7.6 and spends nothing", drawn, 0)
  r, drawn = firstRefusal({}, function(v) v.getSprayerUsage = function() return 3 end end)
  T.eq("E7.9 a later occupant of the usage slot suspends target mode before spending", r and r.reasons[1], "SOURCE_CONTRACT_UNAVAILABLE")
  r, drawn = firstRefusal({ x0 = 16 })
  local hasAccess = false
  for _, x in ipairs(r and r.reasons or {}) do if x == "FARM_ACCESS" then hasAccess = true end end
  T.ok("E7.10 a boom reaching another farm's land pauses with FARM_ACCESS among its reasons", hasAccess)
  T.eq("E7.11 and spends nothing", drawn, 0)
  r, drawn = firstRefusal({}, function(v) GROUND.fruitAt = function(x, z) if x > 0 then return 3, 3 end end end)
  T.eq("E7.12 perennial forage under part of the boom is UNSUPPORTED_CROP", r and r.reasons[1], "UNSUPPORTED_CROP")
end

-- =====================================================================
-- E8. A non-N/P/K product is not a target product
-- =====================================================================
do
  newWorld()
  paintCarrier(40, 39.8, 39.8)
  W.v.spec_fillUnit.fillUnits[1].fillType = HERB
  autoOn(W.v)
  run(W.v, 6)
  T.eq("E8.1 a product without N/P/K opens no target plan (NOT_APPLICABLE stays on its own path)",
       W.ss:getApplicationTargetResult(W.v), nil)
end

-- =====================================================================
-- E9. Helper buy: the one quantity is bought once, at the product's price
-- =====================================================================
do
  newWorld({ buy = true })
  paintCarrier(40, 39.8, 39.8)
  local fu = W.v.spec_fillUnit.fillUnits[1]
  fu.fillLevel, fu.fillType, fu.lastValidFillType = 0, FillType.UNKNOWN, UREA
  W.v.getFillUnitLastValidFillType = function(self, i) return self.spec_fillUnit.fillUnits[i].lastValidFillType end
  W.v._buyMode, W.v.ai = true, true
  autoOn(W.v)
  run(W.v, 1)
  T.eq("E9.1 priming in buy mode buys nothing", #NATIVE.money, 0)
  local r = runToDose(W.v, 20)
  local charges, total = 0, 0
  for _, m in ipairs(NATIVE.money) do if m < 0 then charges = charges + 1; total = total - m end end
  local price = W.hm.customFillTypePrices and W.hm.customFillTypePrices[UREA]
  T.ok("E9.2 the buy-mode dose closed with physical litres", r ~= nil and (r.physicalLitres or 0) > 0)
  T.eq("E9.3 one charge was made, on the closing cycle only (held cycles bought nothing)", charges, 1)
  T.near("E9.4 the charge is the target quantity at the product's 1.5x helper price",
         total, (r and r.physicalLitres or 0) * (price or 0) * 1.5, 1e-6)
  T.near("E9.5 the physical litres are the bought litres, equal to the plan", r and r.physicalLitres, r and r.plannedLitres, 1e-9)
  T.eq("E9.6 the tank was never drawn", nonZeroDraws(), 0)
  T.eq("E9.7 the bought pass is REACHED", r and r.doseState, "REACHED")
end

-- =====================================================================
-- E10. Station supply: one capped request to the first stocked storage,
--      the removal measured on the station's own side
-- =====================================================================
local function storage(level)
  local s = { level = level }
  function s:getFillLevel(ft) return (ft == FillType.LIQUIDMANURE) and self.level or 0 end
  function s:setFillLevel(v, ft) if ft == FillType.LIQUIDMANURE then self.level = math.max(0, v) end end
  return s
end
local function station(storages)
  local st = { sourceStorages = storages }
  function st:hasFarmAccessToStorage(farmId, s) return true end
  function st:getFillLevel(ft, farmId)                     -- LoadingStation.lua:168-176
    local n = 0
    for _, s in pairs(self.sourceStorages) do if self:hasFarmAccessToStorage(farmId, s) then n = n + s:getFillLevel(ft) end end
    return n
  end
  function st:removeFillLevel(ft, delta, farmId)           -- LoadingStation.lua:220-234, as decompiled
    local remaining = delta
    for _, s in pairs(self.sourceStorages) do
      if self:hasFarmAccessToStorage(farmId, s) then
        local old = s:getFillLevel(ft)
        if old > 0 then s:setFillLevel(old - delta, ft) end
        remaining = remaining - (old - s:getFillLevel(ft))
        if remaining < 0.0001 then return 0 end
      end
    end
    return remaining
  end
  return st
end
do
  newWorld()
  DECL.LIQUIDMANURE = 0.001
  -- every nutrient below its aim, so the slurry blend doses (a satisfied nutrient
  -- it supplies would bind it at zero)
  paintCarrier(30, 30, 30)
  g_currentMission.missionInfo.helperSlurrySource = 3
  -- two small storages: whichever native's own traversal reaches first is the one
  -- the capped request touches; the other must stay untouched
  local s1, s2 = storage(0.05), storage(0.07)
  g_currentMission.liquidManureLoadingStations = { station({ s1, s2 }) }
  local fu = W.v.spec_fillUnit.fillUnits[1]
  fu.fillLevel, fu.fillType = 0, FillType.UNKNOWN
  W.v._buyMode, W.v.ai = true, true
  autoOn(W.v)
  run(W.v, 1)
  local r = runToDose(W.v, 20)
  local d1, d2 = 0.05 - s1.level, 0.07 - s2.level
  local touched = (d1 > 0 and 1 or 0) + (d2 > 0 and 1 or 0)
  T.ok("E10.1 a station dose closed", r ~= nil and (r.physicalLitres or 0) > 0)
  T.eq("E10.2 exactly one storage was touched (no repeated original request across stores)", touched, 1)
  local first = (d1 > 0) and 0.05 or 0.07
  T.ok("E10.3 the request was capped to that storage's stock", r ~= nil and r.plannedLitres <= first + 1e-9)
  T.near("E10.4 physical litres are what left the station", r and r.physicalLitres, d1 + d2, 1e-9)
  T.eq("E10.5 a supply-capped pass says SHORT_SUPPLY", r and r.doseState, "SHORT_SUPPLY")
  DECL.LIQUIDMANURE = nil
  g_currentMission.liquidManureLoadingStations = nil
end

-- =====================================================================
-- E11. Soil's own overlap prevention, installed and on: a part-suppressed boom
--      refuses NOZZLE_PARTIAL, a fully blocked pass is native inactivity. Neither
--      quotes, buys, draws or paints. The earlier passes are written by the real
--      session-coverage writer (SoilFertilitySystem:markBoomCells), and the
--      suppression is the real prepend's own verdict from them.
-- =====================================================================
-- #1098 (follow-up, 2026-10-14): markBoomCells no longer owns coverage area; the
-- 2 m overlap record does (markOverlapCells, countArea=true, the real production path
-- a sectioned pass's area now comes from). Both are real production writers a real
-- pass calls together: markBoomCells still owns field.sessionCoverageCells (the plain
-- "any ground sprayed this session" existence check the overlap prepend reads before
-- it ever looks at the fraction), markOverlapCells owns the area and the fraction.
local function stampPriorPass(points)
  W.ss:markBoomCells(7, points)
  W.ss:markOverlapCells(7, points, W.v, true)
end
local function leftStripSprayedEarlier()
  -- an earlier pass covered the strip under the LEFT section's tip (x = -6) only;
  -- the right tip shares the root's cell, which stays unsprayed. This group's own
  -- checks (E11.1-E11.11) never read coverage area, only the per-section 2 m check
  -- just below -- so this stays the plain 10 m stamp (markBoomCells, no vehicle, no
  -- area), not stampPriorPass's countArea=true writer: that one credits W.v as the
  -- stamping vehicle, which would otherwise feed the DISTANCE-graced "own vehicle"
  -- branch of the 2 m check below instead of the "another vehicle, counts at once"
  -- one this group is testing.
  W.ss:markBoomCells(7, { { x = -5, z = -15 }, { x = -5, z = -25 } })
  -- MAINTENANCE row 234: overlap prevention reads its own 2 m record; the same earlier
  -- pass covered those two 10 m cells (x -10..0, z -30..-10) whole, written by the real
  -- overlap writer (SoilFertilitySystem:markOverlapCells).
  local fine = {}
  for x = -9, -1, 2 do for z = -29, -11, 2 do fine[#fine + 1] = { x = x, z = z } end end
  W.ss:markOverlapCells(7, fine)
  g_currentMission.time = g_currentMission.time + 15000     -- older than the wing grace
end
local function bought() local n = 0 for _, m in ipairs(NATIVE.money) do if m < 0 then n = n - m end end return n end
do
  newWorld({ vww = true, overlap = true })
  paintCarrier(40, 39.8, 39.8)
  leftStripSprayedEarlier()
  autoOn(W.v)
  local level0, p0, d0 = tank(W.v), NATIVE.paints, nonZeroDraws()
  run(W.v, 3)
  local r = W.ss:getApplicationTargetResult(W.v)
  local sup = W.v._sfOverlapSuppressedSections or {}
  local buf = W.ss.fieldData[7].nutrientBuffer
  T.ok("E11.1 the real overlap prepend suppressed the left section and not the right", sup[1] ~= nil and sup[2] == nil)
  T.eq("E11.2 SF-73 refuses the part-suppressed boom with NOZZLE_PARTIAL", r and r.reasons[1], "NOZZLE_PARTIAL")
  T.eq("E11.3 as an INACTIVE pause", r and r.doseState, "INACTIVE")
  T.eq("E11.4 zero target litres", r and r.physicalLitres, 0)
  T.eq("E11.5 zero native paint on the part-blocked boom", NATIVE.paints - p0, 0)
  T.eq("E11.6 zero drain", nonZeroDraws() - d0, 0)
  T.eq("E11.7 the tank is untouched", tank(W.v), level0)
  T.eq("E11.8 no Soil nutrient credit", buf and buf[UREA] or 0, 0)
end
do
  -- the same part-blocked boom in helper-buy mode, empty tank: nothing is bought
  newWorld({ vww = true, overlap = true, buy = true })
  paintCarrier(40, 39.8, 39.8)
  local fu = W.v.spec_fillUnit.fillUnits[1]
  fu.fillLevel, fu.fillType, fu.lastValidFillType = 0, FillType.UNKNOWN, UREA
  W.v.getFillUnitLastValidFillType = function(self, i) return self.spec_fillUnit.fillUnits[i].lastValidFillType end
  W.v._buyMode, W.v.ai = true, true
  leftStripSprayedEarlier()
  autoOn(W.v)
  local p0 = NATIVE.paints
  run(W.v, 3)
  local r = W.ss:getApplicationTargetResult(W.v)
  T.eq("E11.9 helper buy: the part-blocked boom refuses NOZZLE_PARTIAL", r and r.reasons[1], "NOZZLE_PARTIAL")
  T.eq("E11.10 helper buy: zero litres bought", bought(), 0)
  T.eq("E11.11 helper buy: zero native paint", NATIVE.paints - p0, 0)
end
do
  -- R-141 on #1225 (2026-12-15): a NOZZLE_PARTIAL cycle is paused and does not count toward
  -- the helper's 10 m stop, like a cycle with no field ground under the boom. A helper whose
  -- left section stays shut by overlap prevention for 20 m (an earlier pass covered the strip
  -- under its left tip from z -30 to 30) refuses every cycle with NOZZLE_PARTIAL and is not
  -- stopped. Before: two refused cycles stopped it (development), or 10 m of them (R-117).
  newWorld({ vww = true, overlap = true })
  paintCarrier(40, 39.8, 39.8)
  W.ss:markBoomCells(7, { { x = -5, z = -25 }, { x = -5, z = -15 }, { x = -5, z = -5 },
                          { x = -5, z = 5 }, { x = -5, z = 15 }, { x = -5, z = 25 } })
  local fine = {}
  for x = -9, -1, 2 do for z = -29, 29, 2 do fine[#fine + 1] = { x = x, z = z } end end
  W.ss:markOverlapCells(7, fine)
  g_currentMission.time = g_currentMission.time + 15000     -- older than the wing grace
  W.v.ai = true
  autoOn(W.v)
  local z0, seen, other = W.v.rootNode.z, 0, {}
  for _ = 1, 200 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r and r.reasons and r.reasons[1] == "NOZZLE_PARTIAL" then seen = seen + 1
    elseif r and r.reasons and r.reasons[1] and r.reasons[1] ~= "FOOTPRINT_PRIMING" then
      other[#other + 1] = r.reasons[1]                   -- the first cycle primes; any other reason is a fault
    end
  end
  local travelled = W.v.rootNode.z - z0
  T.ok("E11.21 the helper's part-blocked boom refuses NOZZLE_PARTIAL over the whole run (" .. seen ..
       " of 200 cycles, " .. string.format("%.1f", travelled) .. " m; other reasons: " .. table.concat(other, ",") .. ")",
       seen >= 190 and travelled >= 19 and #other == 0)
  T.eq("E11.22 NAMED (R-141): 20 m of NOZZLE_PARTIAL cycles do not stop the helper", #NATIVE.stops, 0)
end
do
  -- a fully covered field: the prepend blocks the whole pass (coverage >= 99%)
  newWorld({ vww = true, overlap = true })
  paintCarrier(40, 39.8, 39.8)
  local field = W.ss.fieldData[7]
  -- #1098: the 2 m grid (OVERLAP_CELL_SIZE/OVERLAP_CELL_AREA_HA), not the old 10 m one:
  -- 25x the points, 2 m apart, to cover the same field.
  local area = (field.fieldArea and field.fieldArea > 0) and field.fieldArea or 1.0
  local cellSize, cellHa = SoilConstants.ZONE.OVERLAP_CELL_SIZE, SoilConstants.ZONE.OVERLAP_CELL_AREA_HA
  local pts = {}
  for i = 0, math.ceil(area / cellHa) do
    pts[#pts + 1] = { x = 1000 + (i % 100) * cellSize + 1, z = 1000 + math.floor(i / 100) * cellSize + 1 }
  end
  stampPriorPass(pts)
  T.ok("E11.12 the earlier passes covered the field (the writer's own fraction)", (field.sessionCoverageFraction or 0) >= 0.99)
  W.v.ai = true
  autoOn(W.v)
  local level0, p0, d0 = tank(W.v), NATIVE.paints, nonZeroDraws()
  run(W.v, 6)
  local r = W.ss:getApplicationTargetResult(W.v)
  local buf = field.nutrientBuffer
  T.ok("E11.13 the real prepend blocked the pass", W.v._sfOverlapBlockedPass == true)
  T.eq("E11.14 SF-73 reads it as native inactivity: INACTIVE", r and r.doseState, "INACTIVE")
  T.eq("E11.15 with no refusal reason (Soil blocked it, no boundary was met)", r and #r.reasons, 0)
  T.eq("E11.16 zero target litres", r and r.physicalLitres, 0)
  T.eq("E11.17 zero native paint", NATIVE.paints - p0, 0)
  T.eq("E11.18 zero drain, the tank untouched", (nonZeroDraws() - d0) .. "/" .. tostring(tank(W.v) == level0), "0/true")
  T.eq("E11.19 no Soil nutrient credit", buf and buf[UREA] or 0, 0)
  T.eq("E11.20 a blocked pass never counts toward the helper's boundary stop", #NATIVE.stops, 0)
end

-- =====================================================================
-- E12. The held region clears on a stop, a boom lift and a headland turn (Design's
-- condition on #1029, DESIGN-CHECK row 136): the unpaid native paint stays within
-- the held cycles (no whole carrier pixel) and no cycle charges for ground it did
-- not paint. The engine raises onStartWorkAreaProcessing, so getSprayerUsage, and
-- onEndWorkAreaProcessing on every tick whatever the boom does (WorkArea.lua:124-206,
-- Sprayer.lua:855-861), so a lifted or switched-off boom still reaches the plan.
-- =====================================================================
-- WorkArea:getIsWorkAreaActive (WorkArea.lua:298-306): an onlyActiveWhenLowered area
-- is inactive while the boom is lifted, the sprayer still turned on
local function liftable(v) v.getIsWorkAreaActive = function(self, a) return self.turnedOn and self.lifted ~= true end end
local function shiftBoom(v, dx)
  local wa = v.spec_workArea.workAreas[1]
  wa.start.x, wa.width.x, wa.height.x = wa.start.x + dx, wa.width.x + dx, wa.height.x + dx
  v.rootNode.x = v.rootNode.x + dx
end
local function tickAt(v, dz)
  moveBoom(v, dz)
  g_currentMission.time = g_currentMission.time + DT
  tick(v)
end
local function heldAnchor()
  local st = W.ss.targetApplication.states[W.v]
  return st ~= nil and st.hold ~= nil
end
local function reason() local r = W.ss:getApplicationTargetResult(W.v); return r and r.reasons and r.reasons[1] end
-- N pixels (1 m, pixel centres) over the old pass's width, from behind its priming
-- line to ahead of where it stopped: ground the return pass never paints
local function oldPassPixels()
  local out = {}
  for ix = -6, 5 do for iz = -23, -17 do out[#out + 1] = px("nitrogen", ix + 0.5, iz + 0.5) end end
  return out
end
local function samePixels(a, b)
  for i = 1, #a do if a[i] ~= b[i] then return false end end
  return #a == #b
end

-- A boom lift at the headland, a U-turn into the next pass, the boom lowered again.
do
  newWorld()
  liftable(W.v)
  paintCarrier(40, 39.8, 39.8)
  autoOn(W.v)
  run(W.v, 1)
  local level0 = tank(W.v)
  local p0 = NATIVE.paints
  run(W.v, 2)
  T.ok("E12.1 two held cycles: the anchor is held, native paint went on, the tank is untouched",
       heldAnchor() and NATIVE.paints > p0 and tank(W.v) == level0)
  local before = oldPassPixels()
  W.v.lifted = true
  tickAt(W.v, travelPerTick(W.v))
  T.eq("E12.2 the boom lift clears the held region", heldAnchor(), false)
  T.eq("E12.3 the lifted tick draws nothing", tank(W.v), level0)
  -- the headland turn: the boom lifted all the way round, then one boom width across
  for _ = 1, 20 do tickAt(W.v, 0) end
  shiftBoom(W.v, BOOM_HALF * 2)
  T.eq("E12.4 through the turn nothing is held and nothing is drawn",
       tostring(heldAnchor()) .. "/" .. tostring(tank(W.v) == level0), "false/true")
  W.v.lifted = false
  tickAt(W.v, -travelPerTick(W.v))
  T.eq("E12.5 lowered in the next pass, the first line is observation only (FOOTPRINT_PRIMING)", reason(), "FOOTPRINT_PRIMING")
  T.eq("E12.6 the priming line after the turn draws nothing", tank(W.v), level0)
  local dosed = false
  for _ = 1, 30 do
    tickAt(W.v, -travelPerTick(W.v))
    local r = W.ss:getApplicationTargetResult(W.v)
    if r ~= nil and (r.physicalLitres or 0) > 0 then dosed = true; break end
  end
  T.ok("E12.7 the next pass closes its own pixels and doses", dosed)
  T.ok("E12.8 no N pixel of the old pass, behind or ahead of where it stopped, was dosed from the next pass",
       samePixels(before, oldPassPixels()))
end

-- Switched off at the headland with the boom still down.
do
  newWorld()
  paintCarrier(40, 39.8, 39.8)
  autoOn(W.v)
  run(W.v, 3)
  T.ok("E12.9 held before the switch-off", heldAnchor())
  local level0 = tank(W.v)
  W.v.turnedOn = false
  tickAt(W.v, travelPerTick(W.v))
  T.eq("E12.10 switching off clears the held region", heldAnchor(), false)
  T.eq("E12.11 and draws nothing", tank(W.v), level0)
end

-- A normal stop: boom down, sprayer on, the vehicle standing still (reading A, the
-- ruling of 2026-09-26, awaiting Design's confirmation). The re-prime test measures
-- travel from the held anchor, so a stand after held travel keeps the hold rather than
-- re-priming. What must hold: nothing is drawn, the held region does not grow while
-- standing, and moving on, the closing charge covers only ground swept from the anchor,
-- all of it painted.
do
  newWorld()
  paintCarrier(40, 39.8, 39.8)
  autoOn(W.v)
  run(W.v, 3)
  local st = W.ss.targetApplication.states[W.v]
  local function quadArea() local c = st.cycle; return c and c.committed and c.committed.quadArea end
  local anchorZ = st.hold and st.hold.anchor.az
  local area0 = quadArea()
  local level0 = tank(W.v)
  local band = {}
  for ix = -6, 5 do for iz = -23, -14 do band[#band + 1] = { x = ix + 0.5, z = iz + 0.5 } end end
  for _, p in ipairs(band) do p.n0 = px("nitrogen", p.x, p.z) end
  local speed = W.v.lastSpeed
  W.v.lastSpeed = 0
  local steady = true
  for _ = 1, 5 do
    tickAt(W.v, 0)
    if not heldAnchor() or st.hold.anchor.az ~= anchorZ or quadArea() ~= area0 then steady = false end
  end
  T.ok("E12.12 standing, the anchor stays held where it was and the held quad does not grow", anchorZ ~= nil and area0 ~= nil and steady)
  T.eq("E12.13 the stand draws nothing", tank(W.v), level0)
  W.v.lastSpeed = speed
  local r, ticks = runToDose(W.v, 20)
  T.ok("E12.14 moving on, the pass closes and doses", ticks ~= nil and r ~= nil and (r.physicalLitres or 0) > 0)
  local closeZ = W.v.spec_workArea.workAreas[1].start.z
  local outside, inside = 0, 0
  for _, p in ipairs(band) do
    local changed = px("nitrogen", p.x, p.z) ~= p.n0
    if p.z < anchorZ or p.z > closeZ then
      if changed then outside = outside + 1 end
    elseif changed then
      inside = inside + 1
    end
  end
  T.eq("E12.15 the closing charge covers only ground swept from the anchor: no pixel behind it or ahead of the boom",
       outside, 0)
  T.ok("E12.16 and it doses the swept pixels", inside > 0)
end

-- A headland U-turn made with the boom DOWN and spraying (the lifted boom is E12.1-E12.8).
-- Nothing clears: the plan keeps closing and dosing through the turn, and every pixel it
-- doses is ground the boom swept. R is the turn radius at the boom's middle; at 3 m the
-- turn centre lies inside the boom and its inner end runs backwards.
local function boomAt(v, a, cx, cz, R)
  -- heading (sin a, cos a); the turn centre lies to the right, r = (cos a, -sin a)
  local hx, hz = math.sin(a), math.cos(a)
  local rx, rz = math.cos(a), -math.sin(a)
  local mx, mz = cx - R * rx, cz - R * rz
  local wa = v.spec_workArea.workAreas[1]
  wa.start.x, wa.start.z = mx - BOOM_HALF * rx, mz - BOOM_HALF * rz
  wa.width.x, wa.width.z = mx + BOOM_HALF * rx, mz + BOOM_HALF * rz
  wa.height.x, wa.height.z = wa.start.x - hx, wa.start.z - hz
  v.rootNode.x, v.rootNode.z = mx, mz
  return { ax = wa.start.x, az = wa.start.z, bx = wa.width.x, bz = wa.width.z }
end
local function segDist(x, z, s)
  local dx, dz = s.bx - s.ax, s.bz - s.az
  local L2 = dx * dx + dz * dz
  local t = L2 > 0 and ((x - s.ax) * dx + (z - s.az) * dz) / L2 or 0
  t = math.max(0, math.min(1, t))
  local qx, qz = s.ax + t * dx, s.az + t * dz
  return math.sqrt((x - qx) ^ 2 + (z - qz) ^ 2)
end
for _, R in ipairs({ 6, 3 }) do
  newWorld()
  paintCarrier(40, 39.8, 39.8)
  autoOn(W.v)
  run(W.v, 3)
  local z0 = W.v.spec_workArea.workAreas[1].start.z
  local band = {}
  for ix = -12, 19 do for iz = -30, 0 do band[#band + 1] = { x = ix + 0.5, z = iz + 0.5, n = px("nitrogen", ix + 0.5, iz + 0.5) } end end
  local level0 = tank(W.v)
  local swept = { { ax = -BOOM_HALF, az = z0, bx = BOOM_HALF, bz = z0 } }
  local steps = math.floor(math.pi * R / travelPerTick(W.v) + 0.5)
  local doses = 0
  for i = 1, steps do
    swept[#swept + 1] = boomAt(W.v, math.pi * i / steps, R, z0, R)
    g_currentMission.time = g_currentMission.time + DT
    tick(W.v)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r ~= nil and (r.physicalLitres or 0) > 0 then doses = doses + 1 end
  end
  local changed, outside = 0, 0
  for _, p in ipairs(band) do
    if px("nitrogen", p.x, p.z) ~= p.n then
      changed = changed + 1
      local d = math.huge
      for _, s in ipairs(swept) do d = math.min(d, segDist(p.x, p.z, s)) end
      -- a pixel whose centre is more than half a diagonal from every boom position was not swept
      if d > 0.75 then outside = outside + 1 end
    end
  end
  T.ok(string.format("E12.%d R=%d m, boom down through the turn: the plan keeps dosing (painted ground is paid)", R == 6 and 17 or 19, R),
       doses > 0 and tank(W.v) < level0)
  T.ok(string.format("E12.%d R=%d m: every dosed pixel is ground the boom swept (%d dosed, %d not swept)", R == 6 and 18 or 20, R, changed, outside),
       changed > 0 and outside == 0)
end

-- =====================================================================
-- E13. The crop-need reader (Design on #1029): getCropNutrientRelationship answers a
-- FIELD_REPORT for a sown field, so SeasonalCropStress #215 and DairyCore #69 move to
-- crop windows.
-- =====================================================================
-- The readers call the public contract through the mission's manager, without
-- coordinates (production sets mission.soilFertilityManager, main.lua:770).
local function read(fieldId, x, z)
  local sfm = g_currentMission.soilFertilityManager
  return sfm.soilSystem:getCropNutrientRelationship(fieldId, x, z)
end
-- Both readers' own acceptance of the answer, as merged: SeasonalCropStress
-- CropStressModifier.relationshipAvailability and DairyCore
-- DairyCoreManager:_getFieldRelationships take a FIELD_REPORT whose N, P and K each
-- carry a determinate relationship; anything else sends them down the legacy path.
local function readersSwitch(rel)
  if type(rel) ~= "table" or rel.scope ~= "FIELD_REPORT" or type(rel.nutrients) ~= "table" then return false end
  for _, n in ipairs({ "N", "P", "K" }) do
    local x = rel.nutrients[n]
    local k = type(x) == "table" and x.relationship or nil
    if k ~= "BELOW" and k ~= "APPROACHING" and k ~= "IDEAL" and k ~= "ABOVE" then return false end
  end
  return true
end
-- a world with wheat sown on field 7 through the soil system's own sowing writer
local function sownWorld(opts)
  newWorld(opts)
  g_currentMission.soilFertilityManager = g_SoilFertilityManager
  W.ss:onSowing(7, 1.0, 1)
  return W
end
do
  sownWorld()
  T.eq("E13.1 wheat is the field's sown crop (the sowing writer ran)", W.ss.fieldData[7].sownCrop, "WHEAT")
  local rel = read(7)
  T.eq("E13.6 a FIELD_REPORT of wheat on field 7",
       (rel and rel.scope or "nil") .. "/" .. tostring(rel and rel.cropKey) .. "/" .. tostring(rel and rel.fieldId), "FIELD_REPORT/wheat/7")
  T.eq("E13.7 both readers move to crop windows", readersSwitch(rel), true)
end

-- =====================================================================
-- E14. #1063 W2 (SF-73 v1.1 with RSF-F196 v0.9, Design's answer of 2026-10-02 section 2):
-- a target pass counts the ground it dosed, not its dose, and then takes the
-- pass-coverage notice, worded for the AUTO target rate.
--
-- The rig has no sections, so the pass's area comes from the litre track. A target
-- cycle's litres per hectare are its litres over the plan's accepted footprint, so the
-- area added is that footprint at any rate the cycle applied. Development divided the
-- litres by the 1x native rate, so the same strip counted its dose.
-- =====================================================================
local W2_LANGS = { "br", "cs", "ct", "cz", "da", "de", "ea", "en", "es", "fc", "fi", "fr", "hu", "id", "it", "jp",
                   "kr", "nl", "no", "pl", "pt", "ro", "ru", "sv", "tr", "uk", "vi" }
local W2_LANG = {}
for _, l in ipairs(W2_LANGS) do
  local text = (SOURCE_TEXT and SOURCE_TEXT["translations/translation_" .. l .. ".xml"]) or ""
  local m = {}
  for k, v, h in text:gmatch('<e k="([^"]+)" v="([^"]*)" eh="([^"]*)"') do m[k] = { v = v, eh = h } end
  W2_LANG[l] = m
end
local W2_EN = {}
for k, e in pairs(W2_LANG.en) do W2_EN[k] = e.v end
do
  -- #1207: the two new stop lines exist in every language file, and the English says why
  local missing, noSlot = {}, {}
  for _, l in ipairs(W2_LANGS) do
    local bare, host = W2_LANG[l].sf_target_ai_bare_ground, W2_LANG[l].sf_target_ai_bare_ground_host
    if bare == nil or host == nil then missing[#missing + 1] = l
    elseif not bare.v:find("%s", 1, true) then noSlot[#noSlot + 1] = l end
  end
  T.eq("E6.18 both bare ground stop lines are in all 27 language files (missing: " .. table.concat(missing, ",") .. ")", #missing, 0)
  T.eq("E6.19 the helper-name line keeps its %s slot in every language", #noSlot, 0)
  local hostSlot = {}
  for _, l in ipairs(W2_LANGS) do
    local host = W2_LANG[l].sf_target_ai_bare_ground_host
    if host ~= nil and host.v:find("%", 1, true) then hostSlot[#hostSlot + 1] = l end
  end
  T.eq("E6.19b the host line (no helper name passed) holds no % slot in any language", #hostSlot, 0)
  T.ok("E6.20 the English line names unplanted ground and not unknown ground",
       W2_EN.sf_target_ai_bare_ground:find("unplanted ground", 1, true) ~= nil
       and W2_EN.sf_target_ai_bare_ground:find("unknown", 1, true) == nil)
end

-- Drive the boom down field 7 for `metres` and sum, from the real commit, the accepted
-- footprint of every cycle that was credited.
local function w2Strip(opts, carrierN, metres)
  newWorld(opts)
  local missing0 = SoilFertilitySystem.coverageRateMissing or 0
  paintCarrier(carrierN, 39.8, 39.8)
  local ta = W.ss.targetApplication
  local realCommit = ta.commit
  local acc = { ha = 0, litres = 0, cycles = 0, capacity = 0 }
  ta.commit = function(t, v, cycle, credited)
    if credited == true and cycle and cycle.committed then
      acc.ha = acc.ha + (cycle.committed.acceptedHa or 0)
      acc.litres = acc.litres + (cycle.physical or 0)
      acc.capacity = acc.capacity + (cycle.committed.capacity or 0)
      acc.cycles = acc.cycles + 1
    end
    return realCommit(t, v, cycle, credited)
  end
  if opts.manual ~= true then autoOn(W.v) end
  local z0 = W.v.rootNode.z
  run(W.v, math.floor(metres / travelPerTick(W.v) + 0.5))
  acc.groundHa = (W.v.rootNode.z - z0) * BOOM_HALF * 2 / 10000
  acc.missing = (SoilFertilitySystem.coverageRateMissing or 0) - missing0
  return W.ss.fieldData[7], acc
end
local function w2near(a, b, tol) return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= tol end

do
  local f, acc = w2Strip({}, 40, 20)
  T.ok("E14.0 [reached] AUTO on, no sections: credited target cycles over the strip (" .. acc.cycles .. " cycles, "
       .. string.format("%.2f", acc.litres) .. " L)", acc.cycles > 0 and acc.litres > 0)
  T.ok("E14.1 NAMED: the pass counts exactly the ground its cycles dosed ("
       .. string.format("%.5f of %.5f ha", f.sessionCoverageHa or -1, acc.ha) .. ")",
       w2near(f.sessionCoverageHa, acc.ha, 1e-9) and acc.ha > 0)
  T.ok("E14.2 NAMED: and that is the strip's ground, short of at most one pixel row ("
       .. string.format("%.5f of %.5f ha", f.sessionCoverageHa or -1, acc.groundHa) .. ")",
       (f.sessionCoverageHa or 0) <= acc.groundHa + 1e-9
       and (f.sessionCoverageHa or 0) >= acc.groundHa - 2 * 2 * BOOM_HALF / 10000)
  T.eq("E14.3 no rate went missing on the way", acc.missing, 0)
end
do
  local _, lowNeed = w2Strip({}, 40, 20)
  local fHigh, highNeed = w2Strip({}, 36, 20)
  -- both below the machine's 1x capacity, where a dose and its ground part ways
  T.ok("E14.4 [reached] a hungrier field takes more litres over the same strip, still under 1x ("
       .. string.format("%.2f vs %.2f L, %.2fx of 1x", highNeed.litres, lowNeed.litres, fHigh.sessionCoverageHa and highNeed.capacity > 0 and highNeed.litres / highNeed.capacity or -1) .. ")",
       highNeed.litres > lowNeed.litres * 1.05 and highNeed.litres < highNeed.capacity * 0.98)
  T.ok("E14.5 NAMED: the area counted is the same: ground, not dose ("
       .. string.format("%.5f vs %.5f ha", fHigh.sessionCoverageHa or -1, lowNeed.ha) .. ")",
       w2near(fHigh.sessionCoverageHa, lowNeed.ha, 1e-9))
end
do
  local f, acc = w2Strip({}, 100, 20)
  T.ok("E14.6 ground already at its window: no target litres and no area (" .. string.format("%.2f L, %.5f ha", acc.litres, f.sessionCoverageHa or 0) .. ")",
       acc.litres == 0 and (f.sessionCoverageHa or 0) == 0)
end

-- the notice, with the shipped English
do
  T.ok("E14.7 [reached] the shipped English carries both AUTO target sentences",
       W2_EN.sf_notify_pass_body_target ~= nil and W2_EN.sf_notify_pass_body_target_est ~= nil)
  local shown = {}
  local realGetText = g_i18n.getText
  g_i18n.getText = function(_, k) return W2_EN[k] or k end
  local ok, err = pcall(function()
    newWorld({})
    paintCarrier(40, 39.8, 39.8)
    -- field 7 is a 0.024 ha map field here: the soil system's own area resolver answers it
    W.ss._resolveCropAreaHa = function() return 0.024 end
    W.ss.showNotification = function(_, title, body) shown[#shown + 1] = { title = title, body = body } end
    autoOn(W.v)
    run(W.v, math.floor(24 / travelPerTick(W.v) + 0.5))
  end)
  g_i18n.getText = realGetText
  T.ok("E14.8 the pass ran (" .. tostring(err) .. ")", ok)
  T.eq("E14.9 NAMED: the target pass takes the notice, once", #shown, 1)
  local body = shown[1] and shown[1].body or ""
  local pct = tonumber(body:match("about (%d+)%%") or "")
  local ft = g_fillTypeManager:getFillTypeByIndex(UREA)
  T.eq("E14.10 NAMED: in the AUTO target sentence, estimated on a rig without sections (" .. body .. ")",
       body, pct and string.format(W2_EN.sf_notify_pass_body_target_est or "", 7, ft.title or ft.name, pct) or "no percentage")
  T.ok("E14.11 it names no selected rate", body:find(" at x", 1, true) == nil)
  T.eq("E14.12 under the existing title", shown[1] and shown[1].title, W2_EN.sf_notify_treated_title)
  T.ok("E14.13 and the hook left no rate and no AUTO marker behind", W.ss._passRateMult == nil and W.ss._passRateTarget == nil)
end

-- both new keys in all 27 Soil languages, translated, specifiers kept, the English hash
do
  local function specs(s)
    local out = {}
    for x in s:gsub("%%%%", ""):gmatch("%%[-+ #0-9.]*[sdif]") do out[#out + 1] = x end
    return table.concat(out, ",")
  end
  local missing, copies, formats, dashes, hashes = {}, {}, {}, {}, {}
  for _, l in ipairs(W2_LANGS) do
    for _, k in ipairs({ "sf_notify_pass_body_target", "sf_notify_pass_body_target_est" }) do
      local e, x = W2_LANG.en[k], W2_LANG[l][k]
      if x == nil then missing[#missing + 1] = l .. ":" .. k
      elseif e ~= nil then
        if l ~= "en" and x.v == e.v then copies[#copies + 1] = l .. ":" .. k end
        if specs(x.v) ~= specs(e.v) then formats[#formats + 1] = l .. ":" .. k end
        if x.v:find("\226\128\148", 1, true) or x.v:find("\226\128\147", 1, true) then dashes[#dashes + 1] = l .. ":" .. k end
        if x.eh ~= e.eh then hashes[#hashes + 1] = l .. ":" .. k end
      end
    end
  end
  T.eq("E14.14 both keys in all 27 language files", table.concat(missing, ","), "")
  T.eq("E14.15 no translation is the English text", table.concat(copies, ","), "")
  T.eq("E14.16 every translation keeps %d, %s, %d in order", table.concat(formats, ","), "")
  T.eq("E14.17 no em or en dash", table.concat(dashes, ","), "")
  T.eq("E14.18 every entry carries the English text's hash", table.concat(hashes, ","), "")
end

-- =====================================================================
-- E17. One AUTO pass doses each carrier pixel once, whatever the engine's fill rule.
-- In game a driven pass on development applied about 4.8x the 1.0x rate: each cycle's
-- swept quad is a few centimetres deep, and the rows it only touched were read and
-- written again and again. 2 m pixels, a 36 m boom, the engine filling a region by
-- pixel centre or by touch.
-- =====================================================================
;(function()                    -- its own function: the main chunk is at Lua's local limit
  local savedHalf, savedDt, savedRes = BOOM_HALF, DT, ENGINE.RESOLUTION
  BOOM_HALF, ENGINE.RESOLUTION = 18, 32
  local rate                                       -- the 1.0x litres per hectare
  local function raw(i, j) return ENGINE.pixel(layer("nitrogen"), i, j) end
  local function inQuad(q, x, z)
    local hit, j = false, #q
    for i = 1, #q do
      local a, b = q[i], q[j]
      if (a.z > z) ~= (b.z > z) and x < (b.x - a.x) * (z - a.z) / (b.z - a.z) + a.x then hit = not hit end
      j = i
    end
    return hit
  end
  local function e15Pass(o)
    ENGINE.FILL, DT = o.fill, o.dt or 36
    newWorld({ level = 3000, speedKmh = 10 })
    GROUND.fruitAt = function() return 1, 3 end
    if not o.unwritten then paintCarrier(10, 39.8, 39.8) end
    autoOn(W.v)
    local dx, dz = math.sin(o.yaw or 0), math.cos(o.yaw or 0)
    local mx, mz = o.x or -6, o.z or -22.03
    local wa = W.v.spec_workArea.workAreas[1]
    local function place(s)
      local x, z = mx + dx * s, mz + dz * s
      wa.start.x, wa.start.z = x - dz * BOOM_HALF, z + dx * BOOM_HALF
      wa.width.x, wa.width.z = x + dz * BOOM_HALF, z - dx * BOOM_HALF
      wa.height.x, wa.height.z = wa.start.x - dx, wa.start.z - dz
      W.v.rootNode.x, W.v.rootNode.z = x, z
    end
    local before = {}
    for i = 0, 31 do for j = 0, 31 do before[j * 32 + i] = raw(i, j) end end
    local level0, step, first = tank(W.v), travelPerTick(W.v), nil
    for k = 1, math.floor((o.metres or 24) / step + 0.5) do
      place(k * step)
      g_currentMission.time = g_currentMission.time + DT
      tick(W.v)
      first = first or { ax = wa.start.x, az = wa.start.z, bx = wa.width.x, bz = wa.width.z }
    end
    -- the ground the closed quads cover: from the priming line to the held anchor
    local last = W.ss.targetApplication.states[W.v].hold.anchor
    local closed = { { x = first.ax, z = first.az }, { x = first.bx, z = first.bz },
                     { x = last.bx, z = last.bz }, { x = last.ax, z = last.az } }
    local out = { inside = 0, outside = 0, rises = {}, litres = level0 - tank(W.v) }
    for i = 0, 31 do for j = 0, 31 do
      local rise = raw(i, j) - before[j * 32 + i]
      if inQuad(closed, -32 + (i + 0.5) * 2, -32 + (j + 0.5) * 2) then
        out.inside = out.inside + 1
        out.rises[rise] = (out.rises[rise] or 0) + 1
      elseif rise ~= 0 then
        out.outside = out.outside + 1
      end
    end end
    local st = g_sprayTypeManager:getSprayTypeByFillTypeIndex(UREA)
    rate = st.litersPerSecond * 36000
    local unit, rr, tuning = W.ss:sf73CreditFactors(g_fillTypeManager:getFillTypeByIndex(UREA))
    out.points = C.creditFor(rate, 1, SoilConstants.FERTILIZER_PROFILES.UREA.N, unit, rr, tuning)
    return out
  end
  local function spread(rises)
    local t = {}
    for rise, n in pairs(rises) do t[#t + 1] = rise .. " steps x " .. n end
    table.sort(t)
    return table.concat(t, ", ")
  end
  local cases = {
    { id = "straight" },
    { id = "30 degrees to the grid", yaw = math.rad(30), x = -10, z = -12 },
    { id = "cycles of 2 cm (dt 8.3 ms)", dt = 8.3 },
    { id = "cycles of 2 cm, 30 degrees", dt = 8.3, yaw = math.rad(30), x = -10, z = -12 },
  }
  local n = 0
  for _, fill in ipairs({ "centre", "touch" }) do
    for _, case in ipairs(cases) do
      n = n + 1
      case.fill = fill
      local r = e15Pass(case)
      local oneDose = math.floor(r.points / STEP)
      local label = string.format("E17.%d %s fill, %s", n, fill, case.id)
      T.ok(label .. ": [reached] the pass closed pixels and drew litres (" .. r.inside .. " pixels, "
           .. string.format("%.2f L", r.litres) .. ")", r.inside > 100 and r.litres > 0)
      T.eq(label .. ": NAMED: every swept pixel got one 1.0x dose",
           spread(r.rises), oneDose .. " steps x " .. r.inside)
      T.eq(label .. ": NAMED: and no pixel outside the swept ground changed", r.outside, 0)
      local perHa = r.litres / (r.inside * 4 / 10000)
      T.ok(label .. string.format(": the tank gave the 1.0x rate over those pixels (%.1f of %.1f L/ha)", perHa, rate),
           math.abs(perHa / rate - 1) < 0.01)
    end
    local r = e15Pass({ fill = fill, unwritten = true })
    local rises, kinds = r.rises, 0
    for _ in pairs(rises) do kinds = kinds + 1 end
    T.ok("E17 " .. fill .. " fill, unwritten carrier: the swept pixels take the baseline and one dose (" .. spread(rises) .. ")",
         kinds == 1 and rises[0] == nil)
    T.eq("E17 " .. fill .. " fill, unwritten carrier: NAMED: the baseline is written on no pixel outside them", r.outside, 0)
  end

  -- a square that does not select exactly its own pixel: refuse, spend nothing
  ENGINE.FILL, DT = "centre", 36
  newWorld({ level = 3000 })
  paintCarrier(10, 39.8, 39.8)
  autoOn(W.v)
  local real = W.vm.readPolygonStrict
  local reads = 0
  W.vm.readPolygonStrict = function(self, key, verts)
    local sum, written, total = real(self, key, verts)
    reads = reads + 1
    return sum, written, total + 1
  end
  local level0 = tank(W.v)
  run(W.v, 40)
  T.ok("E17 [reached] the over-selecting read was asked (" .. reads .. ")", reads > 0)
  T.eq("E17 a square that selects two pixels draws nothing", tank(W.v), level0)

  -- every region the target path hands the engine lies strictly inside one pixel, so
  -- a fill rule that takes an edge it only touches still takes one pixel
  newWorld({ level = 3000 })
  autoOn(W.v)
  local regions, loose = 0, 0
  local function inside(verts)
    local lo, hi = {}, {}
    for _, v in ipairs(verts) do
      for _, a in ipairs({ "x", "z" }) do
        local u = (v[a] + 32) / 2                     -- in pixels
        if lo[a] == nil or u < lo[a] then lo[a] = u end
        if hi[a] == nil or u > hi[a] then hi[a] = u end
      end
    end
    for _, a in ipairs({ "x", "z" }) do
      local edge = math.floor(lo[a])
      if lo[a] - edge < 0.2 or edge + 1 - hi[a] < 0.2 then return false end
    end
    return true
  end
  for _, name in ipairs({ "readPolygonStrict", "setPolygonWhere", "applyRawDeltaToPolygonBand" }) do
    local real = W.vm[name]
    W.vm[name] = function(self, key, verts, ...)
      regions = regions + 1
      if not inside(verts) then loose = loose + 1 end
      return real(self, key, verts, ...)
    end
  end
  run(W.v, 60)                                       -- unwritten carrier: the baseline write too
  T.ok("E17 [reached] the pass read and wrote regions (" .. regions .. ")", regions > 100)
  T.eq("E17 NAMED: every one lies inside one pixel, clear of its edges", loose, 0)

  -- a jump of more than three boom widths is observation only: nothing between is dosed
  BOOM_HALF = 6
  newWorld({ level = 3000, z = -28.03 })
  paintCarrier(10, 39.8, 39.8)
  autoOn(W.v)
  run(W.v, 30)
  local level1 = tank(W.v)
  T.ok("E17 [reached] dosing before the jump", level1 < 3000)
  local mid = px("nitrogen", 1, 1)
  moveBoom(W.v, 45)
  tick(W.v)
  T.eq("E17 NAMED: after the jump the cycle only observes its line", reason(), "FOOTPRINT_PRIMING")
  T.eq("E17 the jump draws nothing", tank(W.v), level1)
  T.eq("E17 and doses nothing under the ground jumped over", px("nitrogen", 1, 1), mid)

  -- one pixel's write refused: the application fails, AUTO goes off, nothing is retried
  BOOM_HALF = 18
  newWorld({ level = 3000 })
  paintCarrier(10, 39.8, 39.8)
  autoOn(W.v)
  local adds, realAdd = 0, W.vm.applyRawDeltaToPolygonBand
  W.vm.applyRawDeltaToPolygonBand = function(self, ...)
    adds = adds + 1
    if adds == 3 then return nil end
    return realAdd(self, ...)
  end
  run(W.v, 60)
  local result = W.ss:getApplicationTargetResult(W.v)
  T.eq("E17 NAMED: the third pixel's refused write is APPLICATION_FAILED", result and result.doseState, "APPLICATION_FAILED")
  T.eq("E17 AUTO is off and no further pixel is written", tostring(W.rm:getAutoMode(W.v.id)) .. "/" .. adds, "false/3")
  T.eq("E17 the half-written map is not told as a known reading", result and result.knowledgeState, "UNAVAILABLE")

  -- most cycles of a pass are holds. The server's clients get the last outcome at the
  -- display cadence, not an event at every pixel row; the L/min reading stays steady.
  local realNet, realEvent = NetworkUtil, SoilApplicationTargetResultEvent
  NetworkUtil = { getObjectId = function() return 1 end }
  SoilApplicationTargetResultEvent = { new = function(_, result) return { sent = C.copy(result) } end }
  for _, deg in ipairs({ 0, 30 }) do
    DT = 16.7
    newWorld({ level = 3000, z = -22.03 })
    GROUND.fruitAt = function() return 1, 3 end       -- no barley strip under the turned boom
    paintCarrier(10, 39.8, 39.8)
    autoOn(W.v)
    g_currentMission.missionDynamicInfo.isMultiplayer = true
    local sent = {}
    g_server.broadcastEvent = function(_, event) if event.sent then sent[#sent + 1] = event.sent end end
    local dx, dz = math.sin(math.rad(deg)), math.cos(math.rad(deg))
    local wa = W.v.spec_workArea.workAreas[1]
    local ticks, step, dosedAt = 420, travelPerTick(W.v), nil
    local lo, hi
    for k = 1, ticks do
      local x, z = -10 + dx * k * step, -12 + dz * k * step
      wa.start.x, wa.start.z = x - dz * BOOM_HALF, z + dx * BOOM_HALF
      wa.width.x, wa.width.z = x + dz * BOOM_HALF, z - dx * BOOM_HALF
      wa.height.x, wa.height.z = wa.start.x - dx, wa.start.z - dz
      W.v.rootNode.x, W.v.rootNode.z = x, z
      g_currentMission.time = g_currentMission.time + DT
      tick(W.v)
      local perMin = W.v.spec_sprayer.workAreaParameters.usagePerMin
      if dosedAt == nil and perMin > 0 then dosedAt = k end
      if dosedAt ~= nil then
        lo, hi = math.min(lo or perMin, perMin), math.max(hi or perMin, perMin)
      end
    end
    local label = "E17 " .. deg .. " degrees: "
    local st = g_sprayTypeManager:getSprayTypeByFillTypeIndex(UREA)
    local want = st.litersPerSecond * 36000 * (2 * BOOM_HALF) * (step / DT * 1000) * 60 / 10000
    T.ok(label .. string.format("NAMED: the L/min reading holds at the 1.0x flow on every cycle (%.1f to %.1f, want %.1f)", lo or -1, hi or -1, want),
         lo ~= nil and lo > want * 0.97 and hi < want * 1.03)
    local holds, first = 0, nil
    for i, r in ipairs(sent) do
      if C.isOutcome(r) then first = first or i end
      if first ~= nil and C.isHold(r) then holds = holds + 1 end
    end
    local seconds = ticks * DT / 1000
    T.ok(label .. "[reached] the server sent outcomes (" .. #sent .. " events in " .. string.format("%.1f", seconds) .. " s)", first ~= nil)
    T.ok(label .. "NAMED: about the display cadence, not an event at every pixel row", #sent <= seconds * 2 + 4 and #sent >= seconds * 2 - 3)
    T.eq(label .. "and after the first outcome no client is sent a hold", holds, 0)
    -- the boom lifts and lowers again: the pass's old outcome is not sent as current
    liftable(W.v)
    local function aheadTick(lifted)
      W.v.lifted = lifted
      for _, n in ipairs({ wa.start, wa.width, wa.height }) do n.x, n.z = n.x + dx * step, n.z + dz * step end
      g_currentMission.time = g_currentMission.time + DT
      tick(W.v)
    end
    aheadTick(true)
    aheadTick(false)                                  -- observes its line
    aheadTick(false)                                  -- holds
    g_currentMission.time = g_currentMission.time + TargetApplication.RESULT_INTERVAL_MS
    aheadTick(false)
    local last = sent[#sent]
    T.ok(label .. "NAMED: after a lift the clients are told of a hold, not the last pass's outcome ("
         .. tostring(last and last.doseState) .. ")", last ~= nil and C.isHold(last))
  end
  NetworkUtil, SoilApplicationTargetResultEvent = realNet, realEvent

  ENGINE.FILL, BOOM_HALF, DT, ENGINE.RESOLUTION = nil, savedHalf, savedDt, savedRes
  GROUND.fruitAt = nil
end)()
-- E16. #1205: UAN32 on one nitrogen scale. IN THIS BENCH a deep N need is dosed
-- at the full 1.0x rate of 185 L/ha, about 26 points in the one pass (before:
-- 60.8 L/ha, about 15 points), measured at the tank over the travel. The bench
-- counts a map pixel only when its centre is inside the swept area. In game AUTO
-- drains more than this on both builds (#1230), so these rows do not prove the
-- ground dose.
-- =====================================================================
do
  DECL.UAN32 = 0.00132
  local UAN = indexOf("UAN32")
  newWorld({ product = UAN, level = 2000 })
  paintCarrier(10, 39.8, 39.8)
  autoOn(W.v)
  run(W.v, 1)                                   -- prime
  local r = runToDose(W.v, 40)
  T.eq("E16.1 N binds", r and r.binding, "N")
  T.near("E16.2 one pass requests the full 1.0x dose: 26 points of N", r and r.nutrients.N.requestedDelta, 185 * 0.1408, 0.5)
  local level0, ticks = tank(W.v), 200
  run(W.v, ticks)
  local ha = travelPerTick(W.v) * ticks * (2 * BOOM_HALF) / 10000
  T.near("E16.3 the tank drains 185 L/ha under AUTO", (level0 - tank(W.v)) / ha, 185, 185 * 0.04)
  DECL.UAN32 = nil
end
-- E15. Planters, drills and fertilizing cultivators: AUTO does not take them
-- =====================================================================
-- A refused AUTO cycle writes sprayFillLevel 0. Courseplay 8.1.0.3 reads that as an empty
-- tank and stops the job with a full tank (FertilizingSowingMachineController.lua:40,
-- FertilizingCultivatorController.lua:21). AUTO is stored on the TRACTOR, so it is on for a
-- planter hung where a sprayer was.
--
-- Courseplay is modelled at its two real seams, in its real order: it sources its
-- controllers at mod load, BEFORE this mod installs its hooks at mission load, so its
-- start wrapper sits under every Soil start hook, and its area wrapper over the native
-- processor. Native processors: FertilizingSowingMachine:processSowingMachineArea and
-- FertilizingCultivator:processCultivatorArea (they paint fertilizer only above level 0,
-- and stop a helper when the sprayer fill type is UNKNOWN after it had sprayed).
local function toolWorld(opts)
  local kind = opts.kind or "planter"
  newWorld({ product = FERT, buy = opts.buy, level = opts.level })
  paintCarrier(40, 39.8, 39.8)
  local v = W.v
  local tractor = { id = 77, ai = opts.driver ~= nil, cp = opts.driver == "courseplay",
                    cpFertilize = opts.cpFertilize ~= false, getLastSpeed = function() return 10 end }
  tractor.getIsAIActive = function(self) return self.ai end
  tractor.getIsCpActive = function(self) return self.cp end
  tractor.stopCurrentAIJob = function(_, message) NATIVE.stops[#NATIVE.stops + 1] = message end
  v.rootVehicle, v.ai = tractor, tractor.ai
  v._buyMode = opts.buy == true
  local specName = kind == "cultivator" and "spec_cultivator" or "spec_sowingMachine"
  v[specName] = { workAreaParameters = { lastChangedArea = 0 } }
  local function nativeProcess(self)
    local p = self.spec_sprayer.workAreaParameters
    if self:getIsAIActive() and not g_currentMission.missionInfo.helperBuyFertilizer then
      if p.sprayFillType == nil or p.sprayFillType == FillType.UNKNOWN then
        if p.lastAIHasSprayed ~= nil then self.rootVehicle:stopCurrentAIJob(AIMessageErrorOutOfFill.new()); p.lastAIHasSprayed = nil end
      else
        p.lastAIHasSprayed = true
      end
    end
    self[specName].workAreaParameters.lastChangedArea = 1      -- the seed or tillage work itself
    if p.sprayFillLevel > 0 then NATIVE.paints = NATIVE.paints + 1; p.isActive = true end
    return 1, 1
  end
  local process = Utils.overwrittenFunction(nativeProcess, function(tool, superFunc, ...)
    local root = tool.rootVehicle
    if root.getIsCpActive and root:getIsCpActive() then
      local p = tool.spec_sprayer.workAreaParameters
      if not root.cpFertilize then p.sprayFillLevel = 0
      elseif p.sprayFillLevel <= 0 and not tool:getIsSprayerExternallyFilled() then
        root:stopCurrentAIJob(AIMessageErrorOutOfFill.new())
      end
    end
    return superFunc(tool, ...)
  end)
  local wa = v.spec_workArea.workAreas[1]
  wa.functionName = kind == "cultivator" and "processCultivatorArea" or "processSowingMachineArea"
  v[wa.functionName], wa.processingFunction = process, process
  if opts.rateIndex then W.rm:setIndex(tractor.id, opts.rateIndex) end
  if opts.auto then W.rm:setAutoMode(tractor.id, true) end
  return v
end
--- Courseplay's own start wrapper is under Soil's hooks: install it before the world's
--- installers by wrapping the native start the world builds from.
local realNativeOnStart = nativeOnStart
nativeOnStart = function(self, dt)
  realNativeOnStart(self, dt)
  local root = self.rootVehicle
  -- only the sowing machine: Courseplay's start wrapper returns for any other implement
  if self.spec_sowingMachine and root.getIsCpActive and root:getIsCpActive()
      and not root.cpFertilize then
    self.spec_sprayer.workAreaParameters.sprayFillLevel = 0
  end
end
local function toolPass(opts, n)
  local v = toolWorld(opts)
  local level0, n0 = tank(v), W.ss.fieldData[7].nitrogen
  run(v, n or 30)
  local money = 0
  for _, m in ipairs(NATIVE.money) do money = money + m end
  return { stops = #NATIVE.stops, drawn = level0 - tank(v), paints = NATIVE.paints, money = money,
           nitrogen = W.ss.fieldData[7].nitrogen - n0, result = W.ss:getApplicationTargetResult(v), v = v }
end

for _, kind in ipairs({ "planter", "cultivator" }) do
  for _, driver in ipairs({ "courseplay", "helper" }) do
    local off = toolPass({ kind = kind, driver = driver })
    local on = toolPass({ kind = kind, driver = driver, auto = true })
    local who = kind .. ", " .. driver
    T.ok("E15.0 [reached] " .. who .. ", AUTO off: the tool fertilizes (" .. string.format("%.3f L", off.drawn) .. ")",
         off.drawn > 0 and off.paints > 0 and off.stops == 0)
    T.eq("E15.1 " .. who .. ", AUTO on: the driver is not stopped", on.stops, 0)
    T.near("E15.2 " .. who .. ", AUTO on: draws the litres it draws with AUTO off", on.drawn, off.drawn, 1e-9)
    T.eq("E15.3 " .. who .. ", AUTO on: paints what it paints with AUTO off", on.paints, off.paints)
    T.near("E15.4 " .. who .. ", AUTO on: the soil gets the same nitrogen", on.nitrogen, off.nitrogen, 1e-9)
    T.eq("E15.5 " .. who .. ", AUTO on: no target result for a machine AUTO does not take", on.result, nil)
  end
end
do
  -- the ordinary rate step applies, as on the HUD
  local low = toolPass({ driver = "courseplay", auto = true, rateIndex = 5 })
  local std = toolPass({ driver = "courseplay", auto = true })
  local lowOff = toolPass({ driver = "courseplay", rateIndex = 5 })
  T.near("E15.6 AUTO on: the tractor's rate step sizes the planter's draw", low.drawn, lowOff.drawn, 1e-9)
  T.ok("E15.7 and a lower step draws less (" .. string.format("%.3f < %.3f", low.drawn, std.drawn) .. ")", low.drawn < std.drawn)
  -- helper buys fertilizer: billed as with AUTO off, never free
  local off = toolPass({ driver = "courseplay", buy = true })
  local on = toolPass({ driver = "courseplay", buy = true, auto = true })
  T.ok("E15.8 [reached] helper buys fertilizer: AUTO off pays", off.money < 0)
  T.near("E15.9 AUTO on pays the same", on.money, off.money, 1e-9)
  -- Courseplay's own fertilizer setting still turns the fertilizer off, with no stop
  local cpOff = toolPass({ driver = "courseplay", auto = true, cpFertilize = false })
  T.eq("E15.10 Courseplay fertilizer off: no draw, no stop", cpOff.drawn .. "/" .. cpOff.stops, "0/0")
  -- the stop is Courseplay's and still works on a tank that is really empty
  local empty = toolPass({ driver = "courseplay", auto = true, level = 0 }, 3)
  T.ok("E15.11 an empty tank still stops the Courseplay driver", empty.stops > 0)
  -- manual driving
  local handOff, handOn = toolPass({}), toolPass({ auto = true })
  T.near("E15.12 hand driven: AUTO on draws as AUTO off", handOn.drawn, handOff.drawn, 1e-9)
end
nativeOnStart = realNativeOnStart

T.summary()
