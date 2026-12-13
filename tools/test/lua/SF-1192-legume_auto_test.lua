-- SF-1192-legume_auto_test.lua: AUTO target mode over standing soybean or pea (#1192,
-- the owner's decision 4: a product that carries only N pauses; a product that also carries
-- P or K doses to P and K, and its N never sets the dose; organic products and products with
-- N, P and K all three pause, as before planting). A helper stops at once with its own message.
--
-- THE ENTRY-POINT BAR: every group except A, E rule, G4/G5 and L drives the mod's own
-- installers in installAll's order and WorkArea's tick into TargetApplication's plan,
-- enforcement, write, result and publish, then the HUD's own update() and draw.
--
-- The engine fixture is the SF-73 W1a bench's (SF-73-W1a-hud_target_block_spec_test.lua, its
-- lines 46-485 and 498-656, copied verbatim): native Sprayer and FillUnit from the decompiled
-- scripts, WorkArea's per-tick order, the fruit plane, the farmland map and access, the AI
-- message registry, the HUD frame and draw, the server and client worlds. This file adds
-- soybean (states 1 to 7 to harvest, 8 withered, 9 cut), pea (1 to 5, 6, 7), green bean and
-- the products of the rule.
--
-- Groups:
--   A  the witness marks standing soybean and pea (AC 1)
--   B  urea over standing soybean pauses: N_FIXING_CROP, quote 0, no supply read, no paint (AC 2, 11)
--   C  every cycle pauses; no priming, no anchor (AC 3)
--   D  MAP, DAP and their liquid forms dose to the P need; N need 0; the product's N lands (AC 4, 11)
--   E  every other N product pauses; the product rule over the shipped profiles (AC 5)
--   F  soybean and pea at state 1, green bean, wheat, withered and cut: plan, quote and result
--      equal the same pass with the standing test switched off (AC 6; the other edits are
--      pinned by the W1a and #1182 benches, which change only by the new reason's rows and counts)
--   G  no N shortfall on an exempt pass (AC 7)
--   H  the result event round trip keeps the reason (AC 8)
--   I  the HUD: the line, the AUTO-off note three ways, one notice, no N row (AC 9)
--   J  a helper stops at once with SoilTargetNFixingAIMessage; with MAP it drives on (AC 10)
--   K  land: another farm's, a contract field, unowned; the half-cut field (AC 12)
--   L  the six strings in 27 files
--
-- Not proven here: the game's own fruit plane and growth states (the in-game test drives
-- them), the HUD text width with the game's font, a real AI job and its message on screen,
-- and multiplayer delivery between machines.
--
--!load: tools/test/lua/SF-995-engine_model.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/NExempt.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SprayerRateManager.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/PositionalPH.lua, src/hooks/HookManager.lua, src/network/NetworkEvents.lua, src/ui/SoilHUD.lua
--!text: translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_de.xml, translations/translation_ea.xml, translations/translation_en.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml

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
local function onFieldAt(x, z) return x >= -30 and x < 30 and z >= -30 and z < 30 end
FSDensityMapUtil = {
  getFruitTypeIndexAtWorldPos = function(x, z)
    if not onFieldAt(x, z) then return nil end
    if GROUND.fruitAt then local f, s = GROUND.fruitAt(x, z); if f ~= nil then return f, s end end
    if z >= 12 and z < 13 then return 2, 3 end
    return 1, 3
  end,
  getFieldDataAtWorldPosition = function(x, _y, z) return onFieldAt(x, z), 0, onFieldAt(x, z) and 1 or 0 end,
}
local FARMLAND_OWNER = { [7] = 1, [9] = 2 }
g_farmlandManager = {
  getFarmlandIdAtWorldPosition = function(_, x, z)
    if not onFieldAt(x, z) then return 0 end
    if x >= 20 then return 9 end
    return 7
  end,
  getCanAccessLandAtWorldPosition = function(self, farmId, x, z)   -- FarmlandManager.lua:374-386
    if farmId == 0 or farmId == nil then return false end
    local owner = FARMLAND_OWNER[self:getFarmlandIdAtWorldPosition(x, z)]
    -- land that no farm owns answers true here (seen in game, #1184)
    return owner == nil or owner == farmId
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
  -- WorkArea:getIsAccessibleAtWorldPosition (Community LUADOC, Specializations/WorkArea.md),
  -- the sprayer's own test: the land has an owner this farm can use, or a mission allows it
  v.getIsAccessibleAtWorldPosition = function(self, farmId, x, z, workAreaType)
    local id = g_farmlandManager:getFarmlandIdAtWorldPosition(x, z)
    local owner = g_farmlandManager:getFarmlandOwner(id)
    local mission = self._missionAllowed == true and workAreaType == WorkAreaType.SPRAYER
    return (owner ~= 0 and owner == farmId) or mission, owner, true
  end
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
-- #1182: the player's preplantBuild setting in the bench worlds. true is the shipped
-- default; false is the player's off; "absent" is a settings table from before the setting.
local BUILD_SETTING = true
local function newWorld(opts)
  opts = opts or {}
  resetEngine()
  GROUND.fruitAt = nil
  ENGINE.disk = {}
  local settings = { enabled = true, autoRateControl = true, showNotifications = true, nutrientCycles = true,
                     replenishmentRate = 3, tuningFertilizerEfficiency = 3, overlapPrevention = opts.overlap == true,
                     multiTankApplication = true }
  if BUILD_SETTING ~= "absent" then settings.preplantBuild = BUILD_SETTING end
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

local function LEGUME_AUTO_BENCH()
local LANGS = { "br", "cs", "ct", "cz", "da", "de", "ea", "en", "es", "fc", "fi", "fr", "hu", "id", "it", "jp",
                "kr", "nl", "no", "pl", "pt", "ro", "ru", "sv", "tr", "uk", "vi" }
local function unescape(v)
  return (v:gsub("&quot;", '"'):gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&amp;", "&"))
end
local LANG = {}
for _, l in ipairs(LANGS) do
  local text = SOURCE_TEXT["translations/translation_" .. l .. ".xml"] or ""
  local m = {}
  for k, v, h in text:gmatch('<e k="([^"]+)" v="([^"]*)" eh="([^"]*)"') do m[k] = { v = unescape(v), eh = h } end
  LANG[l] = m
end
local EN = {}
for k, e in pairs(LANG.en) do EN[k] = e.v end
-- the engine's I18N: the loaded language file's text, and its Missing sentence for an
-- absent key (I18N.lua:186), so a key the file lacks shows up as such
g_i18n = { texts = {}, hasText = function(_, k) return EN[k] ~= nil end,
           getText = function(_, k) return EN[k] or ("Missing '" .. tostring(k) .. "'") end }

-- The fixture's crops carry their fill type titles, as the engine's fruit types do.
DESCS[1].fillType = { title = "Wheat" }
DESCS[2].fillType = { title = "Barley" }
-- The reported product: liquid DAP, one of Soil's custom N/P/K products.
DECL.LIQUID_DAP = 0.0013
local DAP = indexOf("LIQUID_DAP")
-- #1182: a K-only mineral product, for the pre-plant build (group PB).
DECL.LIQUID_POTASH = 0.0013
local POTASH_L = indexOf("LIQUID_POTASH")
local CUT_BARLEY = function() return 2, 9 end     -- the fixture's cut state (getIsCut: s == 9)

-- Every key the block reads, collected from the real module's own tables.
local function hudKeys()
  local keys, seen = {}, {}
  local function add(k) if type(k) == "string" and not seen[k] then seen[k] = true; keys[#keys + 1] = k end end
  for _, c in pairs(SoilHUD.TARGET_REASON_COPY) do add(c.line); add(c.note) end
  for _, c in pairs(SoilHUD.TARGET_STATE_COPY) do add(c.line); add(c.note) end
  for _, c in pairs(SoilHUD.TARGET_VIEW_COPY) do add(c.line); add(c.note) end
  for _, k in pairs(SoilHUD.TARGET_REL_COPY) do add(k) end
  for _, k in pairs(SoilHUD.TARGET_KEYS) do add(k) end
  add(SoilHUD.TARGET_MANUAL_HINT)
  add(SoilHUD.TARGET_MANUAL_HINT_KEY)
  add(SoilHUD.TARGET_MANUAL_HINT_BIND)
  table.sort(keys)
  return keys
end

-- ── the HUD, its frame and its draw ─────────────────────────────────────────
local function hudFor(vehicle, settings, ss)
  g_localPlayer = { getIsInVehicle = function() return true end, getCurrentVehicle = function() return vehicle end }
  local hud = SoilHUD.new(ss, settings)
  hud.lastHudPosition = settings.hudPosition
  hud._heightDirty = false
  return hud
end
--- One frame of the HUD's own update(). Layout and the field-detect timer are set
--- aside (not under test) so update() reaches its sprayer cache.
local function frame(hud)
  hud.fieldDetectTimer = 0
  hud._heightDirty = false
  hud:update(16)
end
local function draw(hud, widthOf)
  local texts = {}
  local saved = { renderText, setTextAlignment, setTextColor, setTextBold, getTextWidth }
  renderText = function(x, y, size, t) texts[#texts + 1] = { x = x, y = y, size = size, text = t } end
  setTextAlignment = function() end
  setTextColor = function() end
  setTextBold = function() end
  getTextWidth = widthOf or function(size, t) return size * 0.3 * #t end
  RenderText = RenderText or { ALIGN_LEFT = 1, ALIGN_RIGHT = 2, ALIGN_CENTER = 3 }
  local ok, err = pcall(hud.drawSprayerRatePanel, hud)
  renderText, setTextAlignment, setTextColor, setTextBold, getTextWidth = saved[1], saved[2], saved[3], saved[4], saved[5]
  return { ok = ok, err = err, texts = texts, rect = hud.appRateDrawRect, view = hud._cachedTargetView }
end
local function find(d, s) for _, t in ipairs(d.texts) do if t.text == s then return t end end return nil end
local function has(d, s) return find(d, s) ~= nil end
local function hasPrefix(d, p)
  for _, t in ipairs(d.texts) do if type(t.text) == "string" and t.text:sub(1, #p) == p then return true end end
  return false
end
local function count(d, s) local n = 0 for _, t in ipairs(d.texts) do if t.text == s then n = n + 1 end end return n end
--- Any text the block could draw: a key's English text, or a detail row's shape.
local function blockText(d)
  local exact, pats = {}, {}
  for _, k in ipairs(hudKeys()) do
    local v = EN[k]
    -- the notice's join ("%s. %s") has no words and is never drawn in the panel: as a
    -- pattern it would match any sentence, so it is left out
    if v ~= nil and v:gsub("%%s", ""):find("%a") then
      if v:find("%%") then
        pats[#pats + 1] = "^" .. v:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", ".-") .. "$"
      else
        exact[v] = k
      end
    end
  end
  for _, t in ipairs(d.texts) do
    if exact[t.text] then return t.text end
    for _, p in ipairs(pats) do if type(t.text) == "string" and t.text:find(p) then return t.text end end
  end
  return nil
end
local function litres(x) return string.format(math.abs(x) < 10 and "%.2f" or "%.1f", x) end
local function f1(x) return string.format("%.1f", x) end

-- ── the worlds: the server or host, and a client ────────────────────────────
local NET_ID = 77
NetworkUtil = NetworkUtil or {}
local function serverWorld(opts)
  opts = opts or {}
  newWorld(opts)
  W.settings.hudPosition = 1
  W.settings.showNotifications = opts.notices ~= false
  if opts.ground then GROUND.fruitAt = opts.ground end
  -- the engine sends each event as it is broadcast: the stream is written there
  W.sent = {}
  g_server = { broadcastEvent = function(_, ev)
    if getmetatable(ev) == SoilApplicationTargetResultEvent_mt then
      local s = _sfMockStream()
      ev:writeStream(s, nil)
      W.sent[#W.sent + 1] = { stream = s, result = ev.result and ev.result.doseState }
    end
  end }
  g_currentMission.missionDynamicInfo.isMultiplayer = opts.mp == true
  NetworkUtil.getObjectId = function(v) if v == W.v then return NET_ID end return nil end
  paintCarrier(40, 39.8, 39.8)
  W.hud = hudFor(W.v, W.settings, W.ss)
  return W
end

local CLIENT_CONN = { getIsServer = function() return true end }   -- the client's connection to its server
local CW
local function clientWorld(opts)
  opts = opts or {}
  g_server = nil
  local settings = { enabled = true, autoRateControl = true, showNotifications = true, hudPosition = 1 }
  local notices = {}
  g_currentMission = { time = opts.time or 50000, missionDynamicInfo = { isMultiplayer = true },
                       hud = { showBlinkingWarning = function(_, text) notices[#notices + 1] = text end } }
  local ss = setmetatable({ fieldData = {}, settings = settings, isInitialized = true }, { __index = SoilFertilitySystem })
  ss.targetApplication = TargetApplication.new(ss)
  local rm = SprayerRateManager.new()
  g_SoilFertilityManager = { settings = settings, soilSystem = ss, sprayerRateManager = rm }
  local cv = newSprayer({ product = opts.product or DAP })
  cv.isServer = false
  NetworkUtil.getObject = function(id) if id == NET_ID then return cv end return nil end
  -- AUTO is the vehicle's synced mode (SoilSprayerAutoModeEvent); the player turned it on
  if opts.auto ~= false then rm:setAutoMode(cv.id, true) end
  CW = { ss = ss, rm = rm, v = cv, settings = settings, notices = notices }
  CW.hud = hudFor(cv, settings, ss)
  return CW
end
--- The engine's delivery: the server wrote the stream as it sent the event; the client
--- reads it into a fresh instance, whose readStream runs it (Client.lua:418).
local function deliver(sentStream)
  local dst = SoilApplicationTargetResultEvent.emptyNew()
  dst:readStream(sentStream, CLIENT_CONN)
  return dst, _sfStreamFaults(sentStream), sentStream.r == #sentStream.q + 1
end


-- =====================================================================
-- #1192: the crops and products of this bench
-- =====================================================================
-- Soybean and pea as the base game defines them for this rule: state 1 is sown, not up;
-- emergence is state 2; the last harvest-ready state is maxHarvestingGrowthState (soybean 7,
-- pea 5); then withered and cut. Green bean keeps the N rules (decision 1).
local function legumeDesc(index, name, maxState)
  return { index = index, name = name, maxHarvestingGrowthState = maxState,
           getIsWithered = function(_, s) return s == maxState + 1 end,
           getIsCut = function(_, s) return s == maxState + 2 end,
           fillType = { title = name } }
end
DESCS[4] = legumeDesc(4, "SOYBEAN", 7)
DESCS[5] = legumeDesc(5, "PEA", 5)
DESCS[6] = legumeDesc(6, "GREENBEAN", 7)
DESCS[1].maxHarvestingGrowthState = 8
local function SOY(state) return function() return 4, state end end
local function PEA(state) return function() return 5, state end end
local GREENBEAN = function() return 6, 4 end
local WHEAT = function() return 1, 3 end

-- every product the rule names, as fill types of this bench (mass per litre, t/L)
for name, m in pairs({ MAP = 0.001, DAP = 0.001, LIQUID_MAP = 0.0013, POTASH = 0.001, STARTER = 0.0012,
                       UAN32 = 0.00132, AMS = 0.001, AN = 0.001, ANHYDROUS = 0.0006, LIQUID_UREA = 0.0011,
                       POLIFOSKA = 0.001, LIQUIDMANURE = 0.001, DIGESTATE = 0.001, MANURE = 0.001,
                       COMPOST = 0.0006, BIOSOLIDS = 0.0008, CHICKEN_MANURE = 0.0007 }) do
  DECL[name] = m
end
local FT = setmetatable({}, { __index = function(_, n) return indexOf(n) end })

local function reasonsOf(r) return r and table.concat(r.reasons or {}, ",") or "nil" end
local function st(v) return W.ss.targetApplication.states[v] end

--- Capture every plan the real buildPlan returns (the plan is the thing under test).
local PLANS
local function capturePlans()
  PLANS = {}
  local ta = W.ss.targetApplication
  local real = TargetApplication.buildPlan
  ta.buildPlan = function(self, ...)
    local plan = real(self, ...)
    PLANS[#PLANS + 1] = plan
    return plan
  end
end
local function lastDosePlan()
  for i = #PLANS, 1, -1 do if PLANS[i].dose then return PLANS[i] end end
  return nil
end
--- The litres that raise P by the plan's P need: the P-limited dose.
local function pLimited(plan)
  return C.litresFor(plan.needs.P, plan.acceptedHa, plan.coefs.P, plan.unitFactor, plan.rr, plan.tuning)
end

local LEG_N = 0
local function lgroup(name, fn)
  LEG_N = LEG_N + 1
  local ok, err = pcall(fn)
  if not ok then T.ok("group " .. name .. " ran to its end without a Lua error", false, tostring(err)) end
end

-- =====================================================================
-- A. The witness marks standing soybean and pea (AC 1). The real witness over a stub plane.
-- =====================================================================
lgroup("A", function()
  local function witness(cellAt)
    local env = {
      terrainSize = function() return 64 end, fruitGrain = function() return 0.5 end,
      fruitAt = function(x, z) return cellAt(x, z) end,
      fruitDesc = function(i) return DESCS[i] end,
      onField = function() return true end, farmlandAt = function() return 7 end,
      canAccess = function() return true end, engineFieldFor = function() return {} end,
    }
    local poly = { { x = -2, z = -2 }, { x = 2, z = -2 }, { x = 2, z = 2 }, { x = -2, z = 2 } }
    return TargetFootprint.witness({ poly }, { farmId = 1, env = env, nExemptFor = TargetApplication.nExemptFor,
      cropKeyFor = function(desc) return W.ss.targetApplication:cropKeyForDesc(desc) end })
  end
  newWorld({})
  T.eq("A0 [reached] the real witness takes the standing test (TargetApplication.nExemptFor)",
       type(TargetApplication.nExemptFor), "function")
  local soy, pea = {}, {}
  for s = 1, 9 do
    local v = witness(function() return 4, s end)
    soy[#soy + 1] = s .. "=" .. tostring(v.nExempt == true) .. (v.accepted and "" or "(" .. reasonsOf(v) .. ")")
  end
  for s = 1, 7 do
    local v = witness(function() return 5, s end)
    pea[#pea + 1] = s .. "=" .. tostring(v.nExempt == true) .. (v.accepted and "" or "(" .. reasonsOf(v) .. ")")
  end
  T.eq("A1 NAMED: soybean stands from state 2 to 7; state 1 (sown, not up), withered and cut do not",
       table.concat(soy, " "),
       "1=false 2=true 3=true 4=true 5=true 6=true 7=true 8=false(UNSUPPORTED_CROP) 9=false(UNSUPPORTED_CROP)")
  T.eq("A2 NAMED: pea stands from state 2 to 5 (the pea crop key, peas)",
       table.concat(pea, " "), "1=false 2=true 3=true 4=true 5=true 6=false(UNSUPPORTED_CROP) 7=false(UNSUPPORTED_CROP)")
  local mixed = witness(function(x) if x < 0 then return 4, 1 end return 4, 4 end)
  T.eq("A3 NAMED: a boom over sown-not-up and emerged soybean is exempt (any emerged cell, OD4)",
       tostring(mixed.accepted) .. "/" .. tostring(mixed.nExempt), "true/true")
  -- a map whose soybean marks a state inside 2..7 as withered (the engine's own test): not standing (OD1)
  local savedW = DESCS[4].getIsWithered
  DESCS[4].getIsWithered = function(_, st0) return st0 == 6 end
  local w6 = witness(function() return 4, 6 end)
  DESCS[4].getIsWithered = savedW
  T.eq("A7 NAMED: a state the engine calls withered is not standing, inside the range too",
       tostring(w6.nExempt == true) .. "/" .. reasonsOf(w6), "false/UNSUPPORTED_CROP")
  T.eq("A4 green bean keeps the N rules", tostring(witness(GREENBEAN).nExempt == true), "false")
  T.eq("A5 wheat is not exempt", tostring(witness(WHEAT).nExempt == true), "false")
  local nb = witness(function(x) if x < 0 then return 4, 4 end return 1, 3 end)
  T.eq("A6 soybean beside wheat: the crop boundary as today", reasonsOf(nb), "MIXED_CROP")
end)

-- =====================================================================
-- B. Urea over standing soybean pauses with its own reason (AC 2, AC 11 urea half)
-- =====================================================================
lgroup("B", function()
  serverWorld({ product = UREA, ground = SOY(4) })
  paintCarrier(10, 30, 40)
  local supplyCalls = 0
  local ta = W.ss.targetApplication
  local realSupply = TargetApplication.sourceSupply
  ta.sourceSupply = function(...) supplyCalls = supplyCalls + 1; return realSupply(...) end
  autoOn(W.v)
  local level0 = tank(W.v)
  local n0 = px("nitrogen", 0, -22)
  run(W.v, 1)
  local r = W.ss:getApplicationTargetResult(W.v)
  T.eq("B1 [reached] NAMED: urea over soybean at state 4 is refused with N_FIXING_CROP alone", reasonsOf(r), "N_FIXING_CROP")
  T.eq("B2 INACTIVE, quote 0", tostring(r and r.doseState) .. "/" .. tostring(r and r.plannedLitres), "INACTIVE/0")
  T.eq("B3 the result names field 7 and the soybean crop", tostring(r and r.fieldId) .. "/" .. tostring(r and r.cropKey), "7/soybean")
  T.eq("B4 NAMED: the supply is never read for a paused product", supplyCalls, 0)
  for _ = 1, 30 do run(W.v, 1) end
  T.eq("B5 NAMED: 30 more cycles (about 3 m): the tank is unchanged", tank(W.v), level0)
  T.eq("B6 NAMED: native painted nothing (no spray level written, the sprayer's fill level is zeroed)", NATIVE.paints, 0)
  T.eq("B7 no fill unit draw", nonZeroDraws(), 0)
  T.eq("B8 the N map under the boom is unchanged", px("nitrogen", 0, -22), n0)
  T.eq("B9 not the PDA's no-crop pause", W.ss.targetApplication:getLastPauseForField(7), nil)
  T.eq("B10 and the result is a refusal, not a footprint outcome", C.isOutcome(r), false)
  T.eq("B11 the reason a surface names is N_FIXING_CROP", C.primaryReason(r), "N_FIXING_CROP")
end)

-- =====================================================================
-- C. Every cycle pauses: the pause comes before the priming return (AC 3)
-- =====================================================================
lgroup("C", function()
  serverWorld({ product = UREA, ground = SOY(4) })
  paintCarrier(10, 30, 40)
  autoOn(W.v)
  local seq, holds = {}, 0
  for _ = 1, 3 do
    run(W.v, 1)
    seq[#seq + 1] = reasonsOf(W.ss:getApplicationTargetResult(W.v))
    if st(W.v).hold ~= nil then holds = holds + 1 end
  end
  T.eq("C1 NAMED: three cycles from a fresh hold: all three N_FIXING_CROP, none FOOTPRINT_PRIMING",
       table.concat(seq, " "), "N_FIXING_CROP N_FIXING_CROP N_FIXING_CROP")
  T.eq("C2 no anchor is kept after any of them", holds, 0)
  -- from sown soybean (state 1, not exempt), where AUTO holds an anchor, onto emerged soybean
  -- (the same crop, so no crop boundary between them): the pause drops the anchor
  serverWorld({ product = UREA, ground = function(_, z) if z < -17 then return 4, 1 end return 4, 4 end })
  paintCarrier(10, 30, 40)
  autoOn(W.v)
  local held = false
  for _ = 1, 6 do run(W.v, 1); if st(W.v).hold ~= nil then held = true end end
  T.ok("C3 [reached] over sown soybean the pass holds an anchor (" .. reasonsOf(W.ss:getApplicationTargetResult(W.v)) .. ")", held)
  local paused = false
  for _ = 1, 120 do
    run(W.v, 1)
    if reasonsOf(W.ss:getApplicationTargetResult(W.v)) == "N_FIXING_CROP" then paused = true break end
  end
  T.ok("C4 [reached] the boom reached the soybean and paused", paused)
  T.eq("C5 NAMED: the pause drops the anchor", st(W.v).hold, nil)
end)

-- =====================================================================
-- D. A mineral P/K product doses to P and K only (AC 4, AC 11 MAP half)
-- =====================================================================
for _, name in ipairs({ "MAP", "DAP", "LIQUID_MAP", "LIQUID_DAP" }) do
  lgroup("D " .. name, function()
    serverWorld({ product = FT[name], ground = SOY(4) })
    paintCarrier(10, 30, 40)
    capturePlans()
    autoOn(W.v)
    local level0 = tank(W.v)
    local r = runToDose(W.v, 40)
    local plan = lastDosePlan()
    T.ok("D1 " .. name .. " [reached] NAMED: doses over standing soybean (" .. tostring(r and r.doseState) .. ", "
         .. reasonsOf(r) .. ")", r ~= nil and (r.physicalLitres or 0) > 0 and plan ~= nil)
    T.ok("D2 " .. name .. " the tank dropped", tank(W.v) < level0)
    T.eq("D3 " .. name .. " NAMED: the N need is 0 and P sets the dose", tostring(plan and plan.needs.N) .. "/" .. tostring(plan and plan.binding),
         "0/P")
    local want = plan and pLimited(plan)
    T.ok("D4 " .. name .. " NAMED: the target is the P-limited litres (" .. tostring(plan and plan.target) .. " vs "
         .. tostring(want) .. ")", plan ~= nil and want ~= nil and want > 0 and math.abs(plan.target - want) < 1e-6)
    T.ok("D5 " .. name .. " the plan is marked nExempt and keeps the product's N coefficient for the write",
         plan ~= nil and plan.nExempt == true and plan.coefs.N == SoilConstants.FERTILIZER_PROFILES[name].N)
    local n, p = r and r.nutrients.N, r and r.nutrients.P
    T.ok("D6 " .. name .. " NAMED: P rose", p ~= nil and p.after > p.reading)
    T.ok("D7 " .. name .. " NAMED: N rose, only by the product's own N (N delta / P delta = the coefficient ratio)",
         n ~= nil and n.after > n.reading and p.requestedDelta > 0
         and math.abs(n.requestedDelta / p.requestedDelta - plan.coefs.N / plan.coefs.P) < 1e-6)
    T.eq("D8 " .. name .. " the outcome carries the N_FIXING_CROP marker", reasonsOf(r):find("N_FIXING_CROP", 1, true) ~= nil, true)
    T.eq("D9 " .. name .. " an outcome: no surface names it as a refusal", tostring(C.isOutcome(r)) .. "/" .. tostring(C.primaryReason(r)),
         "true/nil")
  end)
end
lgroup("D pea", function()
  serverWorld({ product = FT.MAP, ground = PEA(3) })
  paintCarrier(10, 20, 40)
  capturePlans()
  autoOn(W.v)
  local r = runToDose(W.v, 40)
  local plan = lastDosePlan()
  T.ok("D10 NAMED: MAP over pea at state 3 doses to P (" .. reasonsOf(r) .. ")",
       r ~= nil and plan ~= nil and plan.binding == "P" and plan.needs.N == 0 and plan.cropKey == "peas")
end)
lgroup("D potash", function()
  serverWorld({ product = FT.POTASH, ground = SOY(5) })
  paintCarrier(10, 60, 30)
  capturePlans()
  autoOn(W.v)
  local r = runToDose(W.v, 40)
  local plan = lastDosePlan()
  T.ok("D11 potash (no N) over soybean doses to K (" .. reasonsOf(r) .. ")",
       r ~= nil and plan ~= nil and plan.binding == "K" and (r.physicalLitres or 0) > 0)
end)

-- =====================================================================
-- E. Every other N product pauses over standing soybean (AC 5, decision 4)
-- =====================================================================
local PAUSES = { "UREA", "LIQUID_UREA", "UAN32", "AMS", "AN", "ANHYDROUS", "FERTILIZER", "LIQUIDFERTILIZER", "POLIFOSKA",
                 "LIQUIDMANURE", "DIGESTATE", "MANURE", "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE" }
for _, name in ipairs(PAUSES) do
  lgroup("E " .. name, function()
    serverWorld({ product = FT[name], ground = SOY(4) })
    paintCarrier(10, 30, 40)
    autoOn(W.v)
    local level0 = tank(W.v)
    for _ = 1, 10 do run(W.v, 1) end
    local r = W.ss:getApplicationTargetResult(W.v)
    T.eq("E " .. name .. " NAMED: pauses with N_FIXING_CROP and spends nothing",
         reasonsOf(r) .. "/" .. tostring(tank(W.v) == level0) .. "/" .. NATIVE.paints, "N_FIXING_CROP/true/0")
  end)
end
lgroup("E rule", function()
  local pauses, doses = {}, {}
  for name, profile in pairs(SoilConstants.FERTILIZER_PROFILES) do
    if type(profile.N) == "number" and profile.N > 0 then
      if TargetApplication.nFixingPauses(profile) then pauses[#pauses + 1] = name else doses[#doses + 1] = name end
    end
  end
  table.sort(doses)
  T.eq("E20 NAMED: of the shipped N-carrying products, exactly the mineral P/K ones dose",
       table.concat(doses, ","), "DAP,LIQUID_DAP,LIQUID_MAP,MAP,STARTER")
  T.ok("E21 and every other one pauses (" .. #pauses .. ")", #pauses >= 15)
  T.eq("E22 a product with no N never pauses here", TargetApplication.nFixingPauses({ N = 0, P = 0, K = 100 }), false)
  T.eq("E23 no profile, no pause", TargetApplication.nFixingPauses(nil), false)
  T.eq("E24 an N+K mineral product doses (decision 4: it also carries K)", TargetApplication.nFixingPauses({ N = 13, P = 0, K = 44 }), false)
end)

-- =====================================================================
-- F. Nothing changes where soybean or pea does not stand (AC 6)
-- =====================================================================
local function snapshot(product, ground, n, p, k, exemptOff)
  local saved = TargetApplication.nExemptFor
  if exemptOff then TargetApplication.nExemptFor = function() return false end end
  local ok, out = pcall(function()
    serverWorld({ product = product, ground = ground })
    paintCarrier(n, p, k)
    autoOn(W.v)
    local level0 = tank(W.v)
    local lines = {}
    for _ = 1, 25 do
      run(W.v, 1)
      local r = W.ss:getApplicationTargetResult(W.v)
      lines[#lines + 1] = string.format("%s|%s|%s|%.6f|%.6f", tostring(r and r.doseState), reasonsOf(r),
        tostring(r and r.binding), r and r.plannedLitres or -1, r and r.physicalLitres or -1)
    end
    return table.concat(lines, ";") .. "|tank " .. string.format("%.6f", level0 - tank(W.v))
  end)
  TargetApplication.nExemptFor = saved
  return ok and out or ("error: " .. tostring(out))
end
for _, case in ipairs({
  { "soybean state 1, urea", UREA, SOY(1) }, { "soybean state 1, MAP", FT.MAP, SOY(1) },
  { "pea state 1, urea", UREA, PEA(1) }, { "green bean, urea", UREA, GREENBEAN },
  { "wheat, urea", UREA, WHEAT }, { "wheat, MAP", FT.MAP, WHEAT },
  { "soybean withered, MAP (the pre-plant build)", FT.MAP, SOY(8) }, { "soybean cut, urea", UREA, SOY(9) },
}) do
  lgroup("F " .. case[1], function()
    local now = snapshot(case[2], case[3], 10, 30, 40, false)
    local today = snapshot(case[2], case[3], 10, 30, 40, true)
    T.ok("F " .. case[1] .. " [reached] the pass ran", now:find("error", 1, true) == nil and #now > 50)
    T.eq("F " .. case[1] .. " NAMED: plan, quote and result equal the pass with the standing test off", now, today)
  end)
end
lgroup("F dose", function()
  serverWorld({ product = UREA, ground = SOY(1) })
  paintCarrier(10, 30, 40)
  autoOn(W.v)
  local level0 = tank(W.v)
  local r = runToDose(W.v, 40)
  T.ok("F20 NAMED: urea over soybean at state 1 doses N as before (sown, not up: counts as bare for N, decision 6)",
       r ~= nil and (r.physicalLitres or 0) > 0 and tank(W.v) < level0 and r.binding == "N")
end)

-- =====================================================================
-- G. No N shortfall on an exempt pass (AC 7)
-- =====================================================================
lgroup("G", function()
  serverWorld({ product = FT.MAP, ground = SOY(4) })
  paintCarrier(5, 46, 60)   -- N far under its window; P a little under; K above
  autoOn(W.v)
  local seen, last = {}, nil
  for _ = 1, 40 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r and C.isOutcome(r) then seen[r.doseState] = true; last = r end
  end
  T.ok("G1 [reached] an outcome closed (" .. tostring(last and last.doseState) .. ")", last ~= nil)
  T.eq("G2 NAMED: no SHORT_* state from N on the exempt pass: REACHED once P is in its window",
       tostring(seen.SHORT_BINDING == true) .. "/" .. tostring(last and last.doseState), "false/REACHED")
  T.ok("G3 and N is still under its window (the case is real)", last ~= nil and last.nutrients.N.after < last.nutrients.N.lower)
  -- the same ground, wheat: N short binds the shortfall (the rule is what makes G2 pass)
  local plan = { windows = last.nutrients and { N = { lower = last.nutrients.N.lower, upper = last.nutrients.N.upper },
                   P = { lower = 0, upper = 100 }, K = { lower = 0, upper = 100 } },
                 readings = { N = 5, P = 50, K = 60 }, quote = 1, target = 1 }
  local cls = W.ss.targetApplication:classify(plan, 0, nil, true)
  T.eq("G4 control: without the mark, N under its window is counted short", cls.state, "SHORT_BINDING")
  plan.nExempt = true
  cls = W.ss.targetApplication:classify(plan, 0, nil, true)
  T.eq("G5 with the mark: REACHED, and the outcome carries N_FIXING_CROP", cls.state .. "/" .. table.concat(cls.reasons, ","),
       "REACHED/N_FIXING_CROP")
end)

-- =====================================================================
-- H. The result event keeps the reason (AC 8), host to client
-- =====================================================================
lgroup("H", function()
  serverWorld({ product = UREA, ground = SOY(4), mp = true })
  paintCarrier(10, 30, 40)
  autoOn(W.v)
  run(W.v, 1)
  local sent = W.sent[#W.sent]
  T.ok("H1 [reached] the server's real publish sent the pause", sent ~= nil)
  local serverTime = g_currentMission.time
  clientWorld({ product = UREA, time = serverTime })
  local _, faults, whole = deliver(sent.stream)
  T.eq("H2 the stream read back whole, no fault", tostring(faults) .. "/" .. tostring(whole), "0/true")
  local cr = CW.ss:getApplicationTargetResult(CW.v)
  T.eq("H3 NAMED: the client holds N_FIXING_CROP", reasonsOf(cr), "N_FIXING_CROP")
  frame(CW.hud)
  local d = draw(CW.hud)
  T.ok("H4 NAMED: the client draws the line and the plain note",
       has(d, "AUTO paused: the crop fixes its own nitrogen") and has(d, "To apply anyway, turn AUTO off."))
  -- an outcome's marker survives the trip too
  serverWorld({ product = FT.MAP, ground = SOY(4), mp = true })
  paintCarrier(10, 30, 40)
  autoOn(W.v)
  local r = runToDose(W.v, 40)
  local last
  for i = #W.sent, 1, -1 do if W.sent[i].result ~= "INACTIVE" then last = W.sent[i] break end end
  T.ok("H5 [reached] the server sent the MAP outcome (" .. tostring(r and r.doseState) .. ")", last ~= nil)
  clientWorld({ product = FT.MAP, time = g_currentMission.time })
  deliver(last.stream)
  local co = CW.ss:getApplicationTargetResult(CW.v)
  T.ok("H6 the client's outcome keeps the marker (" .. reasonsOf(co) .. ")", reasonsOf(co):find("N_FIXING_CROP", 1, true) ~= nil)
end)

-- =====================================================================
-- I. The HUD (AC 9): the line, the AUTO-off note three ways, one notice, no N row
-- =====================================================================
lgroup("I", function()
  local saved = SoilLiveHint
  SoilLiveHint = nil
  serverWorld({ product = UREA, ground = SOY(4) })
  paintCarrier(10, 30, 40)
  autoOn(W.v)
  run(W.v, 1)
  frame(W.hud)
  local d = draw(W.hud)
  T.ok("I1 [reached] the rate panel drew (" .. tostring(d.err) .. ")", d.ok)
  T.ok("I2 NAMED: the line 'AUTO paused: the crop fixes its own nitrogen'", has(d, "AUTO paused: the crop fixes its own nitrogen"))
  T.ok("I3 NAMED: the note names only how to turn AUTO off", has(d, "To apply anyway, turn AUTO off."))
  T.eq("I4 NAMED: never the manual-application hint", has(d, "Turn AUTO off for manual application."), false)
  for _ = 1, 20 do run(W.v, 1); frame(W.hud) end
  T.eq("I5 NAMED: one notice in the activation, with the line and the note",
       table.concat(NATIVE.notices, " | "),
       "Target fertilizer: AUTO paused: the crop fixes its own nitrogen. To apply anyway, turn AUTO off.")
  T.eq("I6 the rate panel counts it as a pause (the rate reads 0 in the paused colour)",
       SoilHUD.isTargetPauseView(d.view), true)
  local function view(active)
    return SoilHUD.targetViewForResult({ epoch = "1", active = active ~= false, doseState = "INACTIVE",
                                         reasons = { "N_FIXING_CROP" } }, nil)
  end
  local function rendered(v) return v.note and string.format(EN[v.note], tostring(v.noteArg)) or "nil" end
  SoilLiveHint = { chordKind = function(a) if a == "SF_TOGGLE_AUTO" then return "Shift+L", "live" end return nil, "absent" end }
  T.eq("I7 NAMED: a live key: the note names it", rendered(view()), "To apply anyway, press Shift+L to turn AUTO off.")
  SoilLiveHint = { chordKind = function() return "unassigned", "unassigned" end }
  T.eq("I8 NAMED: an unbound action: where to bind it", rendered(view()),
       "To apply anyway, assign a key to Toggle Auto Rate in Controls and turn AUTO off.")
  SoilLiveHint = { chordKind = function() error("binding read failed") end }
  T.eq("I9 an unreadable binding: the plain note", rendered(view()), "To apply anyway, turn AUTO off.")
  T.eq("I10 the final result (AUTO already off): no note", view(false).note, nil)
  SoilLiveHint = saved
  -- an exempt outcome: no N row; P and K rows stay
  serverWorld({ product = FT.MAP, ground = SOY(4) })
  paintCarrier(10, 30, 40)
  autoOn(W.v)
  local r = runToDose(W.v, 40)
  local rows = SoilHUD.formatTargetRows({ details = true, result = r, line = "sf_tgt_title_last" })
  local nRow, pRow, kRow = false, false, false
  for _, row in ipairs(rows) do
    if row.text:sub(1, 2) == "N " then nRow = true end
    if row.text:sub(1, 2) == "P " then pRow = true end
    if row.text:sub(1, 2) == "K " then kRow = true end
  end
  T.eq("I11 NAMED: the exempt MAP outcome draws no N row, and its P and K rows", tostring(nRow) .. "/" .. tostring(pRow) .. "/" .. tostring(kRow),
       "false/true/true")
  local wheatRows = SoilHUD.formatTargetRows({ details = true, result = { doseState = "REACHED", reasons = {}, fieldId = 7,
    cropKey = "wheat", cropFruitIndex = 1, nutrients = r.nutrients } , line = "sf_tgt_title_last" })
  local wheatN = false
  for _, row in ipairs(wheatRows) do if row.text:sub(1, 2) == "N " then wheatN = true end end
  T.eq("I12 control: the same nutrients on a wheat outcome draw the N row", wheatN, true)
  T.eq("I13 PDA: the N-fixing pause is not a no-crop pause",
       TargetApplication.isCropPause({ fieldId = 7, doseState = "INACTIVE", reasons = { "N_FIXING_CROP" } }), false)
  T.eq("I14 not in the no-crop set, so never the manual hint", SoilHUD.TARGET_NO_CROP.N_FIXING_CROP, nil)
end)

-- =====================================================================
-- J. A helper stops at once with its own message (AC 10)
-- =====================================================================
lgroup("J", function()
  serverWorld({ product = UREA, ground = SOY(4) })
  paintCarrier(10, 30, 40)
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 1)
  local m = NATIVE.stops[1]
  local cls = m and getmetatable(m) and getmetatable(m).__index
  T.eq("J1 [reached] NAMED: the helper stops on the first paused cycle", #NATIVE.stops, 1)
  T.eq("J1b NAMED: the stop leaves no counted refusal behind for the helper's next job", st(W.v).guard.blocked, false)
  T.eq("J2 NAMED: with SoilTargetNFixingAIMessage, not the boundary message",
       tostring(cls == SoilTargetNFixingAIMessage) .. "/" .. tostring(cls == SoilTargetBoundaryAIMessage), "true/false")
  T.eq("J3 its text", m and EN[m:getI18NText()] or (m and m:getI18NText()),
       "%s stopped: soybean and pea fix their own nitrogen, so AUTO does not apply this product.")
  local mgr = g_currentMission.aiMessageManager
  local names = {}
  for _, e in ipairs(mgr.messages) do names[#names + 1] = e.name end
  T.eq("J4 the classes registered, boundary, bare ground, then N-fixing (the same index on every peer)", table.concat(names, ","),
       "SOIL_TARGET_BOUNDARY,SOIL_TARGET_BARE_GROUND,SOIL_TARGET_N_FIXING")
  W.ss.targetApplication:registerAIMessage()
  T.eq("J5 a second registration adds nothing", #mgr.messages, 3)
  T.ok("J6 and keeps both classes", W.ss.targetApplication.aiMessageClass == SoilTargetBoundaryAIMessage
       and W.ss.targetApplication.aiNFixingMessageClass == SoilTargetNFixingAIMessage)
  -- MAP: the helper drives on and doses
  serverWorld({ product = FT.MAP, ground = SOY(4) })
  paintCarrier(10, 30, 40)
  W.v.ai = true
  autoOn(W.v)
  local level0 = tank(W.v)
  for _ = 1, 40 do run(W.v, 1) end
  T.eq("J7 NAMED: with MAP the helper drives on (no stop) and doses", tostring(#NATIVE.stops) .. "/" .. tostring(tank(W.v) < level0),
       "0/true")
  -- urea over wheat and over sown soybean: no stop
  for _, g in ipairs({ { "wheat", WHEAT }, { "soybean state 1", SOY(1) } }) do
    serverWorld({ product = UREA, ground = g[2] })
    paintCarrier(10, 30, 40)
    W.v.ai = true
    autoOn(W.v)
    for _ = 1, 20 do run(W.v, 1) end
    T.eq("J8 urea over " .. g[1] .. ": the helper drives on", #NATIVE.stops, 0)
  end
  -- registration failed: the engine's unknown message, and the host is told why
  serverWorld({ product = UREA, ground = SOY(4) })
  paintCarrier(10, 30, 40)
  W.ss.targetApplication.aiNFixingMessageClass = nil
  local shown = {}
  W.ss.showNotification = function(_, title, body) shown[#shown + 1] = body end
  W.v.ai = true
  autoOn(W.v)
  run(W.v, 1)
  T.eq("J9 no class: the engine's unknown message", tostring(NATIVE.stops[1] and NATIVE.stops[1].unknown), "true")
  T.ok("J10 and the host notice says why", table.concat(shown, " | "):find(
       "A helper stopped: soybean and pea fix their own nitrogen", 1, true) ~= nil)
end)

-- =====================================================================
-- K. Land: a contract field, another farm's land, half-cut fields (AC 12)
-- =====================================================================
lgroup("K", function()
  local savedOwner = FARMLAND_OWNER[7]
  local ok, err = pcall(function()
    FARMLAND_OWNER[7] = 2
    serverWorld({ product = UREA, ground = SOY(4) })
    paintCarrier(10, 30, 40)
    autoOn(W.v)
    run(W.v, 1)
    T.eq("K1 another farm's land: FARM_ACCESS first, as today", reasonsOf(W.ss:getApplicationTargetResult(W.v)), "FARM_ACCESS")
    serverWorld({ product = UREA, ground = SOY(4) })
    paintCarrier(10, 30, 40)
    W.v._missionAllowed = true
    autoOn(W.v)
    local level0 = tank(W.v)
    for _ = 1, 10 do run(W.v, 1) end
    T.eq("K2 NAMED: a contract (mission) field: the rule applies, urea pauses, nothing spent",
         reasonsOf(W.ss:getApplicationTargetResult(W.v)) .. "/" .. tostring(tank(W.v) == level0), "N_FIXING_CROP/true")
    serverWorld({ product = FT.MAP, ground = SOY(4) })
    paintCarrier(10, 30, 40)
    W.v._missionAllowed = true
    autoOn(W.v)
    local r = runToDose(W.v, 40)
    T.ok("K3 and MAP doses there (" .. reasonsOf(r) .. ")", r ~= nil and (r.physicalLitres or 0) > 0)
    FARMLAND_OWNER[7] = nil
    serverWorld({ product = UREA, ground = SOY(4) })
    paintCarrier(10, 30, 40)
    autoOn(W.v)
    run(W.v, 1)
    T.eq("K4 unowned land: FARM_ACCESS, as today", reasonsOf(W.ss:getApplicationTargetResult(W.v)), "FARM_ACCESS")
  end)
  FARMLAND_OWNER[7] = savedOwner
  if not ok then T.ok("K land cases ran", false, tostring(err)) end
  -- half cut: the field centre (0, 0) cut, the boom over a standing strip at z = -20
  serverWorld({ product = UREA, ground = function(x, z) if math.abs(z) < 5 then return 4, 9 end return 4, 4 end })
  paintCarrier(10, 30, 40)
  autoOn(W.v)
  run(W.v, 1)
  T.eq("K5 NAMED: field centre cut, boom over standing soybean: the pause", reasonsOf(W.ss:getApplicationTargetResult(W.v)), "N_FIXING_CROP")
  serverWorld({ product = UREA, ground = function(x, z) if math.abs(z) < 5 then return 4, 4 end return 4, 9 end })
  paintCarrier(10, 30, 40)
  autoOn(W.v)
  run(W.v, 1)
  T.eq("K6 NAMED: field centre standing, boom over a cut strip: today's no-crop result",
       reasonsOf(W.ss:getApplicationTargetResult(W.v)), "UNSUPPORTED_CROP")
end)

-- =====================================================================
-- L. The strings: six keys in 27 files, English in en, "[EN] ..." placeholders elsewhere
-- =====================================================================
lgroup("L", function()
  local KEYS = { "sf_tgt_r_n_fixing", "sf_tgt_n_n_fixing", "sf_tgt_n_n_fixing_key", "sf_tgt_n_n_fixing_bind",
                 "sf_target_ai_n_fixing", "sf_target_ai_n_fixing_host" }
  local bad = {}
  for _, l in ipairs(LANGS) do
    local text = SOURCE_TEXT["translations/translation_" .. l .. ".xml"] or ""
    for _, k in ipairs(KEYS) do
      local n = 0
      for _ in text:gmatch('<e k="' .. k .. '" ') do n = n + 1 end
      local e, en = LANG[l][k], LANG.en[k]
      if n ~= 1 or e == nil or en == nil then bad[#bad + 1] = l .. ":" .. k .. ":missing"
      else
        local want = (l == "en") and en.v or ("[EN] " .. en.v)
        if e.v ~= want then bad[#bad + 1] = l .. ":" .. k .. ":text" end
        if e.eh ~= en.eh then bad[#bad + 1] = l .. ":" .. k .. ":eh" end
      end
    end
  end
  T.eq("L1 NAMED: all six keys once in all 27 files, the placeholder of the English, the English hash", table.concat(bad, " "), "")
  T.eq("L2 the line's English", EN.sf_tgt_r_n_fixing, "AUTO paused: the crop fixes its own nitrogen")
  local longest = 0
  for k, v in pairs(EN) do
    if k:sub(1, 9) == "sf_tgt_r_" and k ~= "sf_tgt_r_n_fixing" and #v > longest then longest = #v end
  end
  T.ok("L3 the line is no longer than the longest existing pause line (" .. #EN.sf_tgt_r_n_fixing .. " <= " .. longest .. ")",
       #EN.sf_tgt_r_n_fixing <= longest)
  local manual = false
  for _, k in ipairs(KEYS) do
    if (EN[k] or ""):lower():find("manual", 1, true) or (EN[k] or ""):lower():find("by hand", 1, true) then manual = true end
  end
  T.eq("L4 NAMED: no new string says to apply by hand (OD7)", manual, false)
end)
end
LEGUME_AUTO_BENCH()
