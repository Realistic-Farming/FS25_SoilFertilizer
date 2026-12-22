-- Each game source() runs in its own chunk. Keep the HUD outside the
-- concatenated fixture chunk to respect Lua's 200-local limit.
for _, path in ipairs({"src/ui/SoilPalette.lua", "src/ui/SoilHUDStyleRenderer.lua", "src/ui/SoilHUD.lua"}) do
    assert(load(SOURCE_TEXT[path], "@" .. path))()
end
-- SF-73-W1a-hud_target_block_spec_test.lua
--
-- SF-73 section 7, W1a: the HUD's target block, the host's own floor for target
-- automatic (Implementation v1.1 section 7, the Wizard brief sections 2 and 3, Iris's
-- answer of 2026-10-02 section 1; the W1 build intake).
-- In the rate panel, under the AUTO header, the block reads the soil system's result
-- for the sprayer the player sits in and replaces the legacy "Target:" line, which is
-- built from field info and defaults and cannot stand in for a confirmed footprint.
--
-- THE ENTRY-POINT BAR is groups E (host) and C (client). E drives the pause over a cut
-- crop with AUTO on (urea, an N-only product: since #1182 a mineral P/K product BUILDS
-- there, group PB), through the mod's own installers in installAll's
-- order and WorkArea's tick into TargetApplication's refusal, setResult and publish;
-- the HUD's own update() and drawSprayerRatePanel then draw what production draws. C
-- takes the stream the server's real publish wrote, reads it into the real
-- SoilApplicationTargetResultEvent on a client, through TA:receive, and draws the
-- client's HUD. No group hands the block a result, except N's notice sequence and the
-- table rows T and M, which pin the pure mapping the entry groups already reach.
--
-- The engine fixture is the SF-73 entry bench's (SF-73-target_entry_point_test.lua,
-- lines 30-458, copied verbatim): native Sprayer and FillUnit from the decompiled
-- scripts, WorkArea's per-tick order, the fruit plane, the farmland map and access.
-- The language files are the shipped translations, read as text.
--
-- Groups:
--   E  host: the reported case, the line, the hint, one notice, the layout; denied access
--   C  client: the real stream, the line, one notice, expiry, waiting, a failure
--   P  priming and the pending hold
--   R  the confirmed outcome and its detail rows, kept through holds, the final
--      result, a new epoch
--   F  a post-spend failure on the host
--   T  every reason its own text, the four shortfalls apart
--   M  the manual hint only for no growing crop alone
--   N  the notice: the setting, once per reason in an activation, never per cycle
--   W  a row too wide is drawn smaller
--   X  every key in all 27 languages, translated, specifiers kept, no dashes
--
-- What this bar does NOT prove: the look of the panel on screen, fonts and real text
-- widths, controller and viewport behaviour, and real dedicated-server delivery. The
-- TESTING row names those observations.
--
--!load: tools/test/lua/SF-995-engine_model.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SprayerRateManager.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/hooks/HookManager.lua, src/network/NetworkEvents.lua, src/PlannedCrop.lua
--!text: translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_de.xml, translations/translation_ea.xml, translations/translation_en.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml, src/ui/SoilPalette.lua, src/ui/SoilHUDStyleRenderer.lua, src/ui/SoilHUD.lua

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

local function W1A_BENCH()
local GROUP_N = 0
local function group(fn)
  GROUP_N = GROUP_N + 1
  local ok, err = pcall(fn)
  if not ok then T.ok("group " .. GROUP_N .. " ran to its end without a Lua error", false, tostring(err)) end
end

-- =====================================================================
-- W1a: the language files, the HUD and the client
-- =====================================================================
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
-- E. THE ENTRY-POINT BAR, host: the pause over a cut crop (the field-2 check). Urea, an
--    N-only product, with AUTO on over a cut crop: N needs a planned crop, so AUTO pauses
--    (a mineral P/K product builds there since #1182, group PB). The mod's own installers in installAll's order,
--    WorkArea's tick through the real usage hook into TA's refusal, setResult and
--    publish; then the HUD's own update() and drawSprayerRatePanel. Nothing in the
--    block is handed a result: it reads the soil system as production does.
-- =====================================================================
group(function()
  serverWorld({ product = UREA, ground = CUT_BARLEY })
  autoOn(W.v)
  local level0 = tank(W.v)
  run(W.v, 1)
  local r = W.ss:getApplicationTargetResult(W.v)
  T.eq("E0 the install sequence ran end to end (" .. table.concat(W.installFailed, " | ") .. ")", #W.installFailed, 0)
  T.eq("E1 [reached] the real hooks refused the cycle over the cut crop: UNSUPPORTED_CROP",
       r and table.concat(r.reasons, ","), "UNSUPPORTED_CROP")
  T.eq("E2 and spent nothing", tank(W.v), level0)
  frame(W.hud)
  local d = draw(W.hud)
  T.ok("E3 the rate panel drew (" .. tostring(d.err) .. ")", d.ok)
  T.ok("E4 NAMED: the state line is Iris's floor, 'AUTO paused: no growing crop'", has(d, "AUTO paused: no growing crop"))
  T.ok("E5 NAMED: with her manual hint, 'Turn AUTO off for manual application.'",
       has(d, "Turn AUTO off for manual application."))
  T.eq("E6 the legacy 'Target:' line is not drawn under target mode", hasPrefix(d, EN.sf_sprayer_target), false)
  T.eq("E7 NAMED: one notice, Iris's sentence, through the soil system's notification helper",
       table.concat(NATIVE.notices, " | "), "Target fertilizer: AUTO paused: no growing crop. Turn AUTO off for manual application.")
  for _ = 1, 30 do run(W.v, 1); frame(W.hud) end
  T.eq("E8 NAMED: thirty more refused cycles and frames, still one notice (never per cycle)", #NATIVE.notices, 1)
  -- the block sits inside the panel, under the header and above the rate row
  local header = find(d, EN.sf_sprayer_auto_on)
  local inside, below, above = true, true, true
  local rateRow = nil
  -- a paused cycle draws nothing, so the rate row reads 0 (#1182)
  for _, t in ipairs(d.texts) do if t.text == W.hud:formatRate(0, W.hud:getRateConfig(W.hud._cachedFillType)) then rateRow = t end end
  for _, row in ipairs(d.view and d.view.rows or {}) do
    local t = find(d, row.text)
    if t == nil or t.y < d.rect.y or t.y > d.rect.y + d.rect.h then inside = false end
    if t ~= nil and header ~= nil and t.y >= header.y then below = false end
    if t ~= nil and rateRow ~= nil and t.y <= rateRow.y then above = false end
  end
  T.ok("E9 [reached] the header and the rate row were drawn", header ~= nil and rateRow ~= nil)
  T.ok("E10 every block row is drawn inside the panel's rectangle (the panel grew by them)", inside and #(d.view and d.view.rows or {}) == 2)
  T.ok("E11 and between the header and the rate row (a height change, no overlap)", below and above)
end)
group(function()
  -- the boom reaching another farm's land: denied access is never pointed at manual
  serverWorld({ x0 = 16 })
  autoOn(W.v)
  run(W.v, 1)
  local r = W.ss:getApplicationTargetResult(W.v)
  local reasons = r and table.concat(r.reasons, ",") or "?"
  T.ok("E12 [reached] the real witness refused with FARM_ACCESS among its reasons (" .. reasons .. ")",
       reasons:find("FARM_ACCESS", 1, true) ~= nil)
  frame(W.hud)
  local d = draw(W.hud)
  T.ok("E13 NAMED: the line names denied access, 'AUTO paused: no access to this land'", has(d, "AUTO paused: no access to this land"))
  T.eq("E14 NAMED: and never the manual hint", has(d, "Turn AUTO off for manual application."), false)
  T.eq("E15 its one notice carries no manual hint either", table.concat(NATIVE.notices, " | "),
       "Target fertilizer: AUTO paused: no access to this land")
end)

-- =====================================================================
-- C. THE ENTRY-POINT BAR, client: the server's real publish, the event's real stream,
--    TA:receive, then the client's HUD (a dedicated server's player)
-- =====================================================================
group(function()
  serverWorld({ product = UREA, ground = CUT_BARLEY, mp = true })
  autoOn(W.v)
  run(W.v, 1)
  local sent = W.sent[#W.sent]
  T.ok("C1 [reached] the server's real publish sent the refused result", sent ~= nil and sent.result == "INACTIVE")
  local serverTime = g_currentMission.time
  clientWorld({ product = UREA, time = serverTime })
  local dst, faults, whole = deliver(sent.stream)
  T.eq("C2 the event read back through its real stream with no fault, every field consumed",
       tostring(faults) .. "/" .. tostring(whole) .. "/" .. tostring(dst.refused), "0/true/nil")
  local cr = CW.ss:getApplicationTargetResult(CW.v)
  T.eq("C3 [reached] the client's TargetApplication holds it", cr and table.concat(cr.reasons, ","), "UNSUPPORTED_CROP")
  frame(CW.hud)
  local d = draw(CW.hud)
  T.ok("C4 NAMED: the client draws Iris's line and hint", has(d, "AUTO paused: no growing crop")
       and has(d, "Turn AUTO off for manual application."))
  T.eq("C5 NAMED: the client hears it once, from the received result's change",
       table.concat(CW.notices, " | "), "Target fertilizer: AUTO paused: no growing crop. Turn AUTO off for manual application.")
  for _ = 1, 10 do frame(CW.hud) end
  T.eq("C6 ten more frames: still one notice", #CW.notices, 1)
  g_currentMission.time = g_currentMission.time + TargetApplication.RESULT_EXPIRY_MS
  frame(CW.hud)
  d = draw(CW.hud)
  T.ok("C7 NAMED: an active result past two display intervals is unavailable, never the stale line",
       has(d, "AUTO: target unavailable") and has(d, "No current result from the server.")
       and not has(d, "AUTO paused: no growing crop"))
end)
group(function()
  clientWorld({ product = DAP })
  frame(CW.hud)
  local d = draw(CW.hud)
  T.ok("C8 NAMED: a client with no snapshot waits for the server", has(d, "AUTO: waiting for the server"))
  T.eq("C9 and predicts nothing (no legacy target line, no notice)",
       tostring(hasPrefix(d, EN.sf_sprayer_target)) .. "/" .. #CW.notices, "false/0")
end)
group(function()
  -- AUTO does not take a planter or a cultivator: no result ever comes for one
  for _, spec in ipairs({ "spec_sowingMachine", "spec_cultivator" }) do
    clientWorld({ product = DAP })
    CW.v[spec] = { workAreaParameters = {} }
    frame(CW.hud)
    T.eq("C10 NAMED: a client shows no waiting block for a machine with " .. spec, blockText(draw(CW.hud)), nil)
    serverWorld({ product = DAP })
    W.v[spec] = { workAreaParameters = {} }
    autoOn(W.v)
    run(W.v, 4)
    frame(W.hud)
    T.eq("C11 and neither does the host, with " .. spec, blockText(draw(W.hud)), nil)
  end
end)
group(function()
  -- a post-spend failure reaches a client: product spent, local N/P/K not confirmed
  serverWorld({ mp = true })
  autoOn(W.v)
  run(W.v, 1)
  W.v._accessDenied = true
  local failed = nil
  for _ = 1, 20 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r and r.doseState == "APPLICATION_FAILED" then failed = r break end
  end
  local sent = nil
  for _, s in ipairs(W.sent) do if s.result == "APPLICATION_FAILED" then sent = s end end
  T.ok("C10 [reached] the server's real drain failed and published APPLICATION_FAILED", failed ~= nil and sent ~= nil)
  clientWorld({ time = g_currentMission.time })
  deliver(sent.stream)
  frame(CW.hud)
  local d = draw(CW.hud)
  T.ok("C11 NAMED: the client says product was spent and local N/P/K is not confirmed",
       has(d, "AUTO stopped: product spent") and has(d, "Local N/P/K is not confirmed."))
  T.eq("C12 NAMED: and hears it once, in the existing failure notice with the field",
       table.concat(CW.notices, " | "), "Target fertilizer: " .. string.format(EN.sf_target_failed_body, 7))
end)

-- =====================================================================
-- P, R. Priming, the pending hold, the confirmed outcome, the final result, a new epoch
-- (UREA over wheat, own tank: the dose the entry bench's E1 closes)
-- =====================================================================
group(function()
  serverWorld({})
  autoOn(W.v)
  run(W.v, 1)
  frame(W.hud)
  local d = draw(W.hud)
  local r = W.ss:getApplicationTargetResult(W.v)
  T.eq("P1 [reached] the first line primes", r and r.reasons[1], "FOOTPRINT_PRIMING")
  T.ok("P2 NAMED: 'AUTO: preparing the footprint', 'First boom line, nothing charged.' (not a paid pass)",
       has(d, "AUTO: preparing the footprint") and has(d, "First boom line, nothing charged."))
  T.eq("P3 priming is not a refusal: no notice", #NATIVE.notices, 0)
  run(W.v, 1)
  r = W.ss:getApplicationTargetResult(W.v)
  frame(W.hud)
  d = draw(W.hud)
  T.ok("P4 [reached] the next cycle holds: INACTIVE, no reason, on field 7",
       r ~= nil and r.doseState == "INACTIVE" and #r.reasons == 0 and r.fieldId == 7)
  T.ok("P5 NAMED: with nothing confirmed yet, 'AUTO: dose pending', charged at the closure",
       has(d, "AUTO: dose pending") and has(d, "Charged when the boom closes a soil cell."))

  local dose = runToDose(W.v, 20)
  frame(W.hud)
  d = draw(W.hud)
  T.eq("R1 [reached] the real dose closed REACHED", dose and dose.doseState, "REACHED")
  T.ok("R2 NAMED: 'AUTO: target reached' for this footprint, not the field",
       has(d, "AUTO: target reached") and has(d, "Confirmed for this footprint, not the whole field."))
  T.ok("R3 the pass row: product on crop, field", has(d, "UREA on Wheat, field 7"))
  T.ok("R4 the footprint row carries the carrier grain", has(d, string.format(EN.sf_tgt_d_footprint, f1(dose.grainMetres))))
  local nOk, relOk = 0, true
  for _, n in ipairs({ "N", "P", "K" }) do
    local x = dose.nutrients[n]
    local ppm = SoilConstants.PPM_DISPLAY[n]
    local want = string.format(EN.sf_tgt_d_nutrient, n, f1(x.after * ppm), f1(x.lower * ppm), f1(x.upper * ppm),
      EN[SoilHUD.TARGET_REL_COPY[x.relationship]])
    if has(d, want) then nOk = nOk + 1 end
    if x.relationship ~= "IDEAL" then relOk = false end
  end
  T.eq("R5 one row per nutrient: the after-write value, its crop window and the relationship", nOk, 3)
  T.ok("R6 [reached] the three relationships are the result's own (IDEAL here)", relOk)
  T.ok("R7 the limiting nutrient", has(d, "Limiting nutrient: N"))
  T.ok("R8 NAMED: planned against physically applied litres, the result's own",
       has(d, string.format(EN.sf_tgt_d_litres, litres(dose.plannedLitres), litres(dose.physicalLitres))))
  T.ok("R9 useful litres shown because the result knows them", dose.agronomicLitres ~= nil
       and has(d, string.format(EN.sf_tgt_d_useful, litres(dose.agronomicLitres))))
  T.eq("R10 the legacy 'Target:' line is gone", hasPrefix(d, EN.sf_sprayer_target), false)

  run(W.v, 1)
  r = W.ss:getApplicationTargetResult(W.v)
  frame(W.hud)
  d = draw(W.hud)
  T.ok("R11 [reached] the next cycle is a hold again", r ~= nil and r.doseState == "INACTIVE" and #r.reasons == 0 and r.fieldId ~= nil)
  T.ok("R12 NAMED: the hold confirms nothing new, so the block keeps the confirmed outcome",
       has(d, "AUTO: target reached") and has(d, string.format(EN.sf_tgt_d_litres, litres(dose.plannedLitres), litres(dose.physicalLitres)))
       and not has(d, "AUTO: dose pending"))

  W.rm:setAutoMode(W.v.id, false)
  run(W.v, 1)
  r = W.ss:getApplicationTargetResult(W.v)
  frame(W.hud)
  d = draw(W.hud)
  T.eq("R13 [reached] AUTO off: the result is the inactive final one", r and r.active, false)
  T.ok("R14 NAMED: the final result stays inspectable as the last AUTO pass",
       has(d, "Last AUTO pass") and has(d, "AUTO: target reached"))

  autoOn(W.v)
  run(W.v, 1)
  r = W.ss:getApplicationTargetResult(W.v)
  frame(W.hud)
  d = draw(W.hud)
  T.eq("R15 [reached] AUTO on again: a new epoch primes", r and r.reasons[1], "FOOTPRINT_PRIMING")
  local stale = SoilHUD.targetViewForResult({ epoch = "2", active = true, doseState = "INACTIVE", reasons = {}, fieldId = 7 },
                                            { epoch = "1", active = true, doseState = "REACHED", reasons = {} })
  T.eq("R17 a hold never shows another epoch's outcome", stale.kind, "pending")
  T.ok("R16 NAMED: the new epoch replaces the old result (no last pass, no old outcome)",
       has(d, "AUTO: preparing the footprint") and not has(d, "Last AUTO pass") and not has(d, "AUTO: target reached"))
end)

group(function()
  serverWorld({})
  autoOn(W.v)
  frame(W.hud)
  local d = draw(W.hud)
  T.ok("P0 NAMED: AUTO on, no pass yet: 'AUTO: target dose starts when spraying', never the legacy line",
       has(d, "AUTO: target dose starts when spraying") and not hasPrefix(d, EN.sf_sprayer_target))
  run(W.v, 2)                        -- prime, then the first hold
  W.rm:setAutoMode(W.v.id, false)
  run(W.v, 1)
  local r = W.ss:getApplicationTargetResult(W.v)
  frame(W.hud)
  d = draw(W.hud)
  T.ok("P6 [reached] AUTO off in the first hold: the final result is that hold",
       r ~= nil and r.active == false and r.doseState == "INACTIVE" and #r.reasons == 0 and r.fieldId ~= nil)
  T.ok("P7 NAMED: an uncharged final hold confirms nothing: last pass, target unavailable, never 'dose pending'",
       has(d, "Last AUTO pass") and has(d, "AUTO: target unavailable") and not has(d, "AUTO: dose pending"))
end)
group(function()
  serverWorld({})
  autoOn(W.v)
  W.v.turnedOn = false
  run(W.v, 2)
  local r = W.ss:getApplicationTargetResult(W.v)
  frame(W.hud)
  local d = draw(W.hud)
  T.ok("P8 [reached] switched off with AUTO on: INACTIVE, no reason, no field",
       r ~= nil and r.doseState == "INACTIVE" and #r.reasons == 0 and r.fieldId == nil)
  T.ok("P9 NAMED: 'AUTO: not spraying', never 'dose pending'", has(d, "AUTO: not spraying") and not has(d, "AUTO: dose pending"))
end)
group(function()
  -- a product without N/P/K is not a target product: today's panel, on both peers
  serverWorld({ product = HERB })
  autoOn(W.v)
  run(W.v, 2)
  frame(W.hud)
  local d = draw(W.hud)
  T.ok("P10 [reached] AUTO on with herbicide: target mode on, no target result", W.ss:isTargetModeForDisplay(W.v)
       and W.ss:getApplicationTargetResult(W.v) == nil)
  T.eq("P11 NAMED: the host draws no block for it", blockText(d), nil)
  clientWorld({ product = HERB })
  frame(CW.hud)
  d = draw(CW.hud)
  T.eq("P12 NAMED: nor does a client wait for one", blockText(d), nil)
end)
group(function()
  -- a product with a profile but no N/P/K (gypsum: pH and organic matter only)
  DECL.GYPSUM = 0.001
  local GYP = indexOf("GYPSUM")
  serverWorld({ product = GYP })
  autoOn(W.v)
  run(W.v, 2)
  frame(W.hud)
  local d = draw(W.hud)
  T.ok("P13 [reached] gypsum has a fertilizer profile and no target result", SoilConstants.FERTILIZER_PROFILES.GYPSUM ~= nil
       and W.ss:isTargetModeForDisplay(W.v) and W.ss:getApplicationTargetResult(W.v) == nil)
  T.eq("P14 NAMED: a profile without N/P/K gets no block on the host", blockText(d), nil)
  clientWorld({ product = GYP })
  frame(CW.hud)
  d = draw(CW.hud)
  T.eq("P15 NAMED: nor a waiting line on a client", blockText(d), nil)
end)

-- =====================================================================
-- F. A post-spend failure on the host: product spent, local N/P/K not confirmed
-- =====================================================================
group(function()
  serverWorld({})
  autoOn(W.v)
  run(W.v, 1)
  frame(W.hud)
  W.v._accessDenied = true
  local r = nil
  for _ = 1, 20 do
    run(W.v, 1)
    frame(W.hud)
    r = W.ss:getApplicationTargetResult(W.v)
    if r and r.doseState == "APPLICATION_FAILED" then break end
  end
  for _ = 1, 5 do frame(W.hud) end
  local d = draw(W.hud)
  T.eq("F1 [reached] the real drain came back short: APPLICATION_FAILED", r and r.doseState, "APPLICATION_FAILED")
  T.ok("F2 NAMED: 'AUTO stopped: product spent', 'Local N/P/K is not confirmed.'",
       has(d, "AUTO stopped: product spent") and has(d, "Local N/P/K is not confirmed."))
  T.eq("F3 NAMED: never REACHED", has(d, "AUTO: target reached"), false)
  local nutrientRow = false
  for _, t in ipairs(d.texts) do
    if type(t.text) == "string" and t.text:find("^[NPK] .*, window ") then nutrientRow = true end
  end
  T.eq("F4 no N/P/K reading is shown as if confirmed", nutrientRow, false)
  T.ok("F5 the physical litres are the drain's (zero applied), and no useful litres are invented",
       has(d, string.format(EN.sf_tgt_d_litres, litres(r.plannedLitres or 0), litres(0)))
       and not hasPrefix(d, "Useful "))
  T.eq("F6 and no repair hint: no manual suggestion", has(d, "Turn AUTO off for manual application."), false)
  T.eq("F7 the host hears it once: TA:notifyFailure's notice, and the HUD adds none",
       #NATIVE.notices .. "/" .. tostring(NATIVE.notices[1] and NATIVE.notices[1]:find(EN.sf_target_failed_title, 1, true) == 1),
       "1/true")
  T.ok("F8 target automatic stopped, so it is the last AUTO pass", has(d, "Last AUTO pass"))
end)

-- =====================================================================
-- T. Every reason has its own text (table-driven: a reason falling to a generic line fails)
-- =====================================================================
local EXPECT = {
  UNKNOWN_PRODUCT             = { "sf_tgt_r_unknown_product" },
  UNSUPPORTED_CROP            = { "sf_tgt_r_unsupported_crop", "sf_tgt_n_manual" },
  MIXED_CROP                  = { "sf_tgt_r_mixed_crop" },
  MIXED_FIELD                 = { "sf_tgt_r_mixed_field" },
  UNKNOWN_GROUND              = { "sf_tgt_r_unavailable", "sf_tgt_n_unknown_ground" },
  BARE_GROUND                 = { "sf_tgt_r_bare_ground", "sf_tgt_n_manual" },
  OUTSIDE_MAP                 = { "sf_tgt_r_unavailable", "sf_tgt_n_outside_map" },
  FARM_ACCESS                 = { "sf_tgt_r_farm_access" },
  SOWABILITY_UNKNOWN          = { "sf_tgt_r_sowability" },
  NOZZLE_PARTIAL              = { "sf_tgt_r_nozzle_partial" },
  CELL_OVERLAP                = { "sf_tgt_r_cell_overlap" },
  CULTIVATION_NO_TARGET       = { "sf_tgt_r_cultivation" },
  SOURCE_CONTRACT_UNAVAILABLE = { "sf_tgt_r_source_contract" },
  DOUBLED_AMOUNT_ACTIVE       = { "sf_tgt_r_doubled" },
  FOOTPRINT_PRIMING           = { "sf_tgt_r_priming", "sf_tgt_n_priming" },
}
group(function()
  local seen, distinct, fallback = {}, true, false
  local fallbackLine = EN[SoilHUD.TARGET_VIEW_COPY.unavailable.line]
  for i, reason in ipairs(TargetNutrientCore.REASON_ORDER) do
    local state = (reason == "UNKNOWN_GROUND" or reason == "OUTSIDE_MAP" or reason == "UNKNOWN_PRODUCT"
                   or reason == "SOWABILITY_UNKNOWN") and "UNDETERMINED" or "INACTIVE"
    local v = SoilHUD.targetViewForResult({ epoch = "1", active = true, doseState = state, reasons = { reason } }, nil)
    local want = EXPECT[reason] or {}
    T.eq(string.format("T%d %s has its own line and note", i, reason),
         tostring(v.line) .. "/" .. tostring(v.note), tostring(want[1]) .. "/" .. tostring(want[2]))
    local rendered = tostring(EN[v.line]) .. " / " .. tostring(v.note and EN[v.note])
    if seen[rendered] then distinct = false end
    seen[rendered] = true
    if EN[v.line] == fallbackLine or EN[v.line] == nil then fallback = true end
  end
  T.eq("T15c [reached] the core names fifteen reasons (BARE_GROUND, #1182)", #TargetNutrientCore.REASON_ORDER, 15)
  T.ok("T16 NAMED: the fifteen rendered texts are pairwise distinct", distinct)
  T.eq("T17 NAMED: none falls to the generic unavailable line or a missing key", fallback, false)
  local notes, sameLine = {}, true
  for _, s in ipairs({ "SHORT_BINDING", "SHORT_HARDWARE", "SHORT_SUPPLY", "SHORT_QUANTIZED" }) do
    local v = SoilHUD.targetViewForResult({ epoch = "1", active = true, doseState = s, reasons = {}, binding = "P" }, nil)
    notes[#notes + 1] = EN[v.note] and string.format(EN[v.note], tostring(v.noteArg)) or "?"
    if v.line ~= "sf_tgt_state_short" then sameLine = false end
  end
  local dup = false
  for a = 1, 4 do for b = a + 1, 4 do if notes[a] == notes[b] then dup = true end end end
  T.ok("T18 NAMED: the four shortfalls share 'AUTO: short of target' and name their kind apart (" .. table.concat(notes, " | ") .. ")",
       sameLine and not dup)
  T.eq("T19 the binding shortfall names the nutrient it would overshoot", notes[1], "More of this blend would overshoot P.")
  local v = SoilHUD.targetViewForResult({ epoch = "1", active = true, doseState = "APPLICATION_FAILED", reasons = {} }, nil)
  T.eq("T20 APPLICATION_FAILED is its own line, never REACHED", tostring(v.line) .. "/" .. tostring(v.note),
       "sf_tgt_state_failed/sf_tgt_n_failed")
end)

-- =====================================================================
-- M. The manual hint: only when no growing crop is the cycle's one reason
-- =====================================================================
group(function()
  local function view(reasons, state, active)
    return SoilHUD.targetViewForResult({ epoch = "1", active = active ~= false, doseState = state or "INACTIVE", reasons = reasons }, nil)
  end
  T.eq("M1 no growing crop alone: the hint", view({ "UNSUPPORTED_CROP" }).note, "sf_tgt_n_manual")
  local v = view({ "UNSUPPORTED_CROP", "FARM_ACCESS" })
  T.eq("M2 NAMED: no growing crop on land the farm cannot work: denied access, no hint",
       tostring(v.line) .. "/" .. tostring(v.note), "sf_tgt_r_farm_access/nil")
  v = view({ "UNSUPPORTED_CROP", "MIXED_CROP" })
  T.eq("M3 a crop boundary: the boundary, no hint", tostring(v.line) .. "/" .. tostring(v.note), "sf_tgt_r_mixed_crop/nil")
  v = view({ "UNKNOWN_PRODUCT", "UNSUPPORTED_CROP" }, "UNDETERMINED")
  T.eq("M4 NAMED: an invalid product: no hint", tostring(v.line) .. "/" .. tostring(v.note), "sf_tgt_r_unknown_product/nil")
  T.eq("M5 the final result of a refused pass: no hint once AUTO is off", view({ "UNSUPPORTED_CROP" }, nil, false).note, nil)
  local hintOnly = true
  for _, reason in ipairs(TargetNutrientCore.REASON_ORDER) do
    if not SoilHUD.TARGET_NO_CROP[reason] and view({ reason }).note == SoilHUD.TARGET_MANUAL_HINT then hintOnly = false end
  end
  for s in pairs(SoilHUD.TARGET_STATE_COPY) do
    if SoilHUD.TARGET_STATE_COPY[s].note == SoilHUD.TARGET_MANUAL_HINT then hintOnly = false end
  end
  T.ok("M6 NAMED: no reason but the two no-crop ones, and no outcome, carries the hint", hintOnly)
  v = view({ "UNSUPPORTED_CROP", "CELL_OVERLAP" })
  T.eq("M7 no growing crop beside another reason: its line, no hint (the hint needs it alone)",
       tostring(v.line) .. "/" .. tostring(v.note), "sf_tgt_r_unsupported_crop/nil")
end)

-- =====================================================================
-- N. The notice: once per reason in an activation, never per cycle; the setting holds
-- =====================================================================
group(function()
  serverWorld({ product = UREA, ground = CUT_BARLEY, notices = false })
  autoOn(W.v)
  run(W.v, 3)
  frame(W.hud)
  local d = draw(W.hud)
  T.ok("N1 NAMED: notifications off: the line still draws and no notice is shown",
       has(d, "AUTO paused: no growing crop") and #NATIVE.notices == 0)
end)
group(function()
  -- the HUD's own memory across a scripted sequence of results for one vehicle
  local shown = {}
  local CUR
  local ss = { getApplicationTargetResult = function() return CUR end,
               showNotification = function(_, t, b) shown[#shown + 1] = b end }
  g_server = {}
  local hud = SoilHUD.new(ss, { autoRateControl = true })
  local v = { id = 5 }
  local function step(r) CUR = r; hud:buildTargetView(v, ss, nil, 5, nil) end
  local function res(epoch, reasons, active) return { epoch = epoch, active = active ~= false, doseState = "INACTIVE", reasons = reasons } end
  step(res("1", { "UNSUPPORTED_CROP" }))
  for _ = 1, 5 do step(res("1", { "UNSUPPORTED_CROP" })) end
  T.eq("N2 a refusal held over six frames: one notice", #shown, 1)
  step(res("1", { "FOOTPRINT_PRIMING" }))
  step(res("1", { "UNSUPPORTED_CROP" }))
  T.eq("N3 NAMED: back into the same refusal in the same activation: no second notice", #shown, 1)
  step(res("1", { "MIXED_CROP" }))
  T.eq("N4 a different reason: its own notice", #shown, 2)
  step(res("2", { "UNSUPPORTED_CROP" }))
  T.eq("N5 a new activation (epoch): the refusal is news again", #shown, 3)
  step(res("3", { "MIXED_FIELD" }, false))
  T.eq("N6 a final (inactive) result never notifies", #shown, 3)
  v.isDeleted = true
  CUR = nil
  hud:buildTargetView(nil, ss, nil, 0, nil)
  T.eq("N7 a deleted vehicle's memory is dropped", hud._targetMemory[v], nil)
end)

-- =====================================================================
-- U. #1182: land that no farm owns. The sprayer's own test refuses it, so AUTO says no
--    access and never tells the player to turn AUTO off: manual application does not work
--    there. A contract (mission) that allows the work is not refused.
-- =====================================================================
local UNOWNED = {
  { name = "unsown", ground = function() return 0, 0 end },
  { name = "stubble", ground = function() return 2, 9 end },
  { name = "a growing crop" },
}
for _, case in ipairs(UNOWNED) do
  group(function()
    FARMLAND_OWNER[7] = nil
    local ok, err = pcall(function()
      serverWorld({ product = DAP, ground = case.ground })
      autoOn(W.v)
      local level0 = tank(W.v)
      run(W.v, 3)
      local r = W.ss:getApplicationTargetResult(W.v)
      local reasons = r and table.concat(r.reasons, ",") or "nil"
      local tag = " (unowned, " .. case.name .. ")"
      T.ok("U1 NAMED: refused for farm access (" .. reasons .. ")" .. tag, reasons:find("FARM_ACCESS", 1, true) ~= nil)
      T.eq("U2 nothing spent" .. tag, tank(W.v), level0)
      frame(W.hud)
      local d = draw(W.hud)
      T.ok("U3 NAMED: the line is 'AUTO paused: no access to this land'" .. tag, has(d, EN.sf_tgt_r_farm_access))
      T.eq("U4 NAMED: no turn-AUTO-off hint" .. tag, has(d, "Turn AUTO off for manual application."), false)
      T.eq("U5 nor in the notice" .. tag, table.concat(NATIVE.notices, " | "):lower():find("auto off", 1, true), nil)
    end)
    FARMLAND_OWNER[7] = 1
    assert(ok, err)
  end)
end
group(function()
  FARMLAND_OWNER[7] = nil
  BUILD_SETTING = false      -- the access answer is read from the pause, not the pre-plant build
  local ok, err = pcall(function()
    serverWorld({ product = DAP, ground = UNOWNED[1].ground })
    W.v.spec_workArea.workAreas[1].requiresOwnedFarmland = false
    autoOn(W.v)
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    T.eq("U7 NAMED: a work area with requiresOwnedFarmland false is not refused (native does not ask)", r and table.concat(r.reasons, ","), "BARE_GROUND")
  end)
  FARMLAND_OWNER[7] = 1
  BUILD_SETTING = true
  assert(ok, err)
end)
group(function()
  FARMLAND_OWNER[7] = nil
  BUILD_SETTING = false      -- the access answer is read from the pause, not the pre-plant build
  local ok, err = pcall(function()
    serverWorld({ product = DAP, ground = UNOWNED[1].ground })
    W.v._missionAllowed = true
    autoOn(W.v)
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    T.eq("U6 NAMED: a mission that allows the work is not refused for access", r and table.concat(r.reasons, ","), "BARE_GROUND")
  end)
  FARMLAND_OWNER[7] = 1
  BUILD_SETTING = true
  assert(ok, err)
end)

-- =====================================================================
-- B. #1182: AUTO over a field with no crop. The reported case: the real hooks over bare
--    ground (the fruit plane answers 0, or nil), the line names unplanted ground, not
--    "No soil reading", the manual hint follows, the rate row reads 0 in place of the
--    selected step, and no PDA pause is stored (a positional refusal, like a boundary).
-- =====================================================================
-- (A nil fruit answer is the witness bench's case, SF-1182-bare_ground_witness_test.lua: this
-- fixture's plane reads a nil override as "no override" and falls through to wheat.)
local BARE = function() return 0, 0 end
-- B, K and Z pin the bare-ground PAUSE with liquid DAP: the player's preplantBuild setting
-- is OFF for them. They are the "setting off restores the pause" rows.
BUILD_SETTING = false
for _, case in ipairs({ { name = "0", ground = BARE } }) do
  group(function()
    serverWorld({ product = DAP, ground = case.ground })
    autoOn(W.v)
    local level0 = tank(W.v)
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    local tag = " (fruit " .. case.name .. ")"
    T.eq("B1 [reached] the real hooks refused the cycle over bare ground: BARE_GROUND" .. tag,
         r and table.concat(r.reasons, ","), "BARE_GROUND")
    T.eq("B2 and spent nothing" .. tag, tank(W.v), level0)
    T.eq("B3 the result names the field it read" .. tag, r and r.fieldId, 7)
    frame(W.hud)
    local d = draw(W.hud)
    T.ok("B4 the rate panel drew (" .. tostring(d.err) .. ")" .. tag, d.ok)
    T.ok("B5 NAMED: the line is 'AUTO paused: unplanted ground'" .. tag, has(d, "AUTO paused: unplanted ground"))
    T.eq("B6 NAMED: never 'No soil reading under the boom.'" .. tag, has(d, EN.sf_tgt_n_unknown_ground), false)
    T.ok("B7 the manual hint follows (no binding reader on this bench: the plain hint)" .. tag,
         has(d, "Turn AUTO off for manual application."))
    T.eq("B8 NAMED: one notice, the bare-ground sentence" .. tag, table.concat(NATIVE.notices, " | "),
         "Target fertilizer: AUTO paused: unplanted ground. Turn AUTO off for manual application.")
    local zero = W.hud:formatRate(0, W.hud:getRateConfig(W.hud._cachedFillType))
    local step = W.hud:formatRate(SoilConstants.SPRAYER_RATE.STEPS[SoilConstants.SPRAYER_RATE.DEFAULT_INDEX] or 1,
                                  W.hud:getRateConfig(W.hud._cachedFillType))
    T.ok("B9 NAMED: the rate row reads " .. zero .. ", what the paused sprayer applies" .. tag, has(d, zero))
    T.eq("B10 and not the selected step " .. step .. tag, has(d, step), false)
    T.eq("B11 no PDA pause is stored for unplanted ground" .. tag,
         W.ss.targetApplication:getLastPauseForField(7), nil)
    T.eq("B12 and it is not a crop pause" .. tag, TargetApplication.isCropPause(r), false)
  end)
end
group(function()
  -- AUTO off again over bare ground: the final result keeps its line, the rate is the step again
  serverWorld({ product = DAP, ground = BARE })
  autoOn(W.v)
  run(W.v, 1)
  frame(W.hud)
  W.rm:setAutoMode(W.v.id, false)
  run(W.v, 1)
  frame(W.hud)
  local d = draw(W.hud)
  local zero = W.hud:formatRate(0, W.hud:getRateConfig(W.hud._cachedFillType))
  T.eq("B13 with AUTO off the rate row is no longer forced to " .. zero, has(d, zero), false)
end)

-- =====================================================================
-- K. #1182: the manual hint names the way to turn AUTO off. The live key when there is
--    one; the Controls entry when the action has no key; the plain hint when the binding
--    cannot be read. Never a key that is not live.
-- =====================================================================
group(function()
  local saved = SoilLiveHint
  local function view(reasons, active)
    return SoilHUD.targetViewForResult({ epoch = "1", active = active ~= false, doseState = "INACTIVE", reasons = reasons }, nil)
  end
  local function rendered(v) return v.note and string.format(EN[v.note], tostring(v.noteArg)) or nil end
  SoilLiveHint = { chordKind = function(a) if a == "SF_TOGGLE_AUTO" then return "Shift+L", "live" end return nil, "absent" end }
  local v = view({ "BARE_GROUND" })
  T.eq("K1 a live key: the hint names it", rendered(v), "Press Shift+L to turn AUTO off for manual application.")
  T.eq("K2 the same for no growing crop", rendered(view({ "UNSUPPORTED_CROP" })), "Press Shift+L to turn AUTO off for manual application.")
  T.eq("K3 and for bare ground beside stubble", rendered(view({ "BARE_GROUND", "UNSUPPORTED_CROP" })),
       "Press Shift+L to turn AUTO off for manual application.")
  T.eq("K4 never past another reason", view({ "BARE_GROUND", "CELL_OVERLAP" }).note, nil)
  T.eq("K5 never on the final result", view({ "BARE_GROUND" }, false).note, nil)
  SoilLiveHint = { chordKind = function() return "unassigned", "unassigned" end }
  T.eq("K6 an unbound action: where to bind it, by its own name", rendered(view({ "BARE_GROUND" })),
       "Assign a key to Toggle Auto Rate in Controls to turn AUTO off.")
  SoilLiveHint = { chordKind = function() return nil, "absent" end }
  T.eq("K7 an action not in the session: the plain hint", view({ "BARE_GROUND" }).note, SoilHUD.TARGET_MANUAL_HINT)
  SoilLiveHint = { chordKind = function() error("binding read failed") end }
  T.eq("K8 a binding reader that throws: the plain hint, no error", view({ "BARE_GROUND" }).note, SoilHUD.TARGET_MANUAL_HINT)
  SoilLiveHint = { chordKind = function() return "", "live" end }
  T.eq("K9 an empty live chord is not a key", view({ "BARE_GROUND" }).note, SoilHUD.TARGET_MANUAL_HINT)
  T.eq("K11 isNoCropOnly: no reason is not no crop", SoilHUD.isNoCropOnly({ reasons = {} }), false)
  T.eq("K12 isNoCropOnly: no result is not no crop", SoilHUD.isNoCropOnly(nil), false)
  T.eq("K13 isNoCropOnly: both no-crop reasons are", SoilHUD.isNoCropOnly({ reasons = { "BARE_GROUND", "UNSUPPORTED_CROP" } }), true)
  -- the notice carries the formatted hint, not the raw format
  SoilLiveHint = { chordKind = function() return "Shift+L", "live" end }
  serverWorld({ product = DAP, ground = BARE })
  autoOn(W.v)
  run(W.v, 1)
  frame(W.hud)
  T.eq("K10 NAMED: the notice says the key, formatted", table.concat(NATIVE.notices, " | "),
       "Target fertilizer: AUTO paused: unplanted ground. Press Shift+L to turn AUTO off for manual application.")
  SoilLiveHint = saved
end)

-- =====================================================================
-- Z. #1182: which views count as a live pause for the rate row
-- =====================================================================
group(function()
  local function v(reasons, active, state)
    return SoilHUD.targetViewForResult({ epoch = "1", active = active ~= false, doseState = state or "INACTIVE",
                                         reasons = reasons, fieldId = 7 }, nil)
  end
  T.eq("Z1 a refusal is a pause", SoilHUD.isTargetPauseView(v({ "BARE_GROUND" })), true)
  T.eq("Z2 so is any other refusal", SoilHUD.isTargetPauseView(v({ "MIXED_FIELD" })), true)
  T.eq("Z3 the final result is not", SoilHUD.isTargetPauseView(v({ "BARE_GROUND" }, false)), false)
  T.eq("Z4 priming is not (its own neutral words)", SoilHUD.isTargetPauseView(v({ "FOOTPRINT_PRIMING" })), false)
  T.eq("Z5 a hold is not", SoilHUD.isTargetPauseView(v({})), false)
  T.eq("Z6 an outcome is not", SoilHUD.isTargetPauseView(v({}, true, "REACHED")), false)
  T.eq("Z7 no view is not", SoilHUD.isTargetPauseView(nil), false)
end)

BUILD_SETTING = true

-- =====================================================================
-- PB. #1182, the pre-plant build (the player setting preplantBuild, ON by default): AUTO
--     over bare ground or stubble doses a MINERAL P/K product to the build window and never
--     doses for N. An N-only, organic or mixed NPK product keeps the pause, and so does
--     every product with the setting off.
-- =====================================================================
local PB_BARE_WIN = nil
local function C_isOutcome(r) return TargetNutrientCore.isOutcome(r) end
T.eq("PB48 NAMED: the build window is the default row, P 40 and K 40 (the owner's decision 2)",
     tostring(SoilConstants.SF73_BARE_BUILD.targets.P.opt) .. "/" .. tostring(SoilConstants.SF73_BARE_BUILD.targets.K.opt), "40/40")
T.eq("PB0 the bench runs these rows with the setting at its shipped default, on (S3 of the setting bench pins the default)",
     BUILD_SETTING, true)
group(function()
  serverWorld({ product = DAP, ground = BARE })
  paintCarrier(40, 15, 15)   -- P and K well under the build window; N under its window too, which a build ignores
  autoOn(W.v)
  local level0 = tank(W.v)
  local r = runToDose(W.v, 40)
  T.ok("PB1 [reached] liquid DAP over bare ground doses (" .. tostring(r and r.doseState) .. ", "
       .. tostring(r and table.concat(r.reasons or {}, ",")) .. ")", r ~= nil and (r.physicalLitres or 0) > 0)
  T.ok("PB2 product left the tank", tank(W.v) < level0)
  T.ok("PB3 the binding nutrient is P or K, never N", r ~= nil and (r.binding == nil or r.binding == "P" or r.binding == "K"))
  T.eq("PB4 the pass names its field and no crop", tostring(r and r.fieldId) .. "/" .. tostring(r and r.cropKey), "7/nil")
  T.ok("PB6 the N the product carries still lands (N after > N before)",
       r ~= nil and r.nutrients and r.nutrients.N and r.nutrients.N.after > r.nutrients.N.reading)
  T.eq("PB7 no PDA pause", W.ss.targetApplication:getLastPauseForField(7), nil)
  -- the HUD's last-pass rows for the build (the server's own result, as production draws it)
  T.eq("PB38 [reached] the result is a build outcome", TargetApplication.isBuildOutcome(r), true)
  PB_BARE_WIN = r and r.nutrients and r.nutrients.P and (tostring(r.nutrients.P.lower) .. "/" .. tostring(r.nutrients.P.upper)
    .. "|" .. tostring(r.nutrients.K.lower) .. "/" .. tostring(r.nutrients.K.upper))
  local rows = SoilHUD.formatTargetRows({ details = true, result = r, line = "sf_tgt_title_last" })
  local text, nRow = {}, false
  for _, row in ipairs(rows) do
    text[#text + 1] = row.text
    if row.text:sub(1, 2) == "N " then nRow = true end
  end
  local all = table.concat(text, " | ")
  T.ok("PB39 NAMED: the pass row says 'pre-plant build, field 7', never 'on ?' (" .. all .. ")",
       all:find(", pre-plant build, field 7", 1, true) ~= nil and all:find(" on ?", 1, true) == nil)
  T.eq("PB40 NAMED: and draws no N row (a build has no N target)", nRow, false)
  local pRow = false
  for _, t in ipairs(text) do if t:sub(1, 2) == "P " then pRow = true end end
  T.ok("PB41 the P row is still drawn", pRow)
end)
group(function()
  serverWorld({ product = DAP, ground = BARE })   -- the bench soil: P and K already at the build window
  autoOn(W.v)
  local level0 = tank(W.v)
  local seen = {}
  for _ = 1, 8 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r then seen[r.doseState] = true end
  end
  T.eq("PB7b P and K already built: a pass closes REACHED and nothing is spent",
       tostring(seen.REACHED == true) .. "/" .. tostring(tank(W.v) == level0), "true/true")
end)
group(function()
  -- N far below any window, P low, K already built: a crop pass would stay short on N; the
  -- build has no N target, so the pass reaches once P is in its window.
  serverWorld({ product = DAP, ground = BARE })
  paintCarrier(5, 15, 45)
  autoOn(W.v)
  local seen, last = {}, nil
  for _ = 1, 40 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r and (r.physicalLitres or 0) > 0 then seen[r.doseState] = true; last = r end
  end
  T.ok("PB5 [reached] a dose closed (" .. tostring(last and last.doseState) .. ")", last ~= nil)
  T.eq("PB5b N is never counted short on a build: no SHORT_BINDING with N alone under its window",
       seen.SHORT_BINDING == true and last and last.nutrients.P.after >= last.nutrients.P.lower, false)
  T.ok("PB5c and N is still under its window (the case is real)",
       last ~= nil and last.nutrients.N.after < last.nutrients.N.lower)
end)
group(function()
  serverWorld({ product = UREA, ground = BARE })
  autoOn(W.v)
  local level0 = tank(W.v)
  for _ = 1, 5 do run(W.v, 1) end
  local r = W.ss:getApplicationTargetResult(W.v)
  T.eq("PB8 [reached] urea (N only) over bare ground keeps the pause", r and table.concat(r.reasons or {}, ","), "BARE_GROUND")
  T.eq("PB9 and spends nothing", tank(W.v), level0)
end)
group(function()
  -- the eligibility rule itself
  local E = TargetApplication.bareBuildEligible
  local P = { N = 1, P = 1, K = 0 }
  T.eq("PB10 bare ground alone, a P product: eligible", E({ farmlandId = 7, reasons = { "BARE_GROUND" } }, P), true)
  T.eq("PB11 a K-only product: eligible", E({ farmlandId = 7, reasons = { "BARE_GROUND" } }, { N = 0, P = 0, K = 2 }), true)
  T.eq("PB12 an N-only product: not", E({ farmlandId = 7, reasons = { "BARE_GROUND" } }, { N = 3, P = 0, K = 0 }), false)
  T.eq("PB13 bare beside stubble: eligible", E({ farmlandId = 7, reasons = { "UNSUPPORTED_CROP", "BARE_GROUND" } }, P), true)
  T.eq("PB13b stubble alone: eligible", E({ farmlandId = 7, reasons = { "UNSUPPORTED_CROP" } }, P), true)
  T.eq("PB13c a growing, perennial or unknown crop under the width: not",
       E({ farmlandId = 7, reasons = { "UNSUPPORTED_CROP" }, notBuildable = true }, P), false)
  T.eq("PB13d two stubbles (a crop boundary): not", E({ farmlandId = 7, reasons = { "UNSUPPORTED_CROP", "MIXED_CROP" } }, P), false)
  T.eq("PB13e no reason at all: not", E({ farmlandId = 7, reasons = {} }, P), false)
  T.eq("PB14 bare on another farm's land: not", E({ farmlandId = 7, reasons = { "BARE_GROUND", "FARM_ACCESS" } }, P), false)
  T.eq("PB15 bare across a field boundary: not", E({ farmlandId = 7, reasons = { "MIXED_FIELD", "BARE_GROUND" } }, P), false)
  T.eq("PB16 no field named: not", E({ reasons = { "BARE_GROUND" } }, P), false)
  T.eq("PB17 any other single reason: not", E({ farmlandId = 7, reasons = { "UNKNOWN_GROUND" } }, P), false)
  local sfm = g_SoilFertilityManager
  g_SoilFertilityManager = { settings = { preplantBuild = false } }
  T.eq("PB18 the setting off: not", E({ farmlandId = 7, reasons = { "BARE_GROUND" } }, P), false)
  g_SoilFertilityManager = sfm
  T.eq("PB19 a NaN coefficient is not a product", E({ farmlandId = 7, reasons = { "BARE_GROUND" } }, { N = 0, P = 0/0, K = 0 }), false)
end)
group(function()
  -- the fall case: P/K on the stubble of a harvested crop (the E floor's ground, build on)
  serverWorld({ product = DAP, ground = CUT_BARLEY })
  paintCarrier(40, 15, 15)
  autoOn(W.v)
  local level0 = tank(W.v)
  local r = runToDose(W.v, 40)
  T.ok("PB20 [reached] liquid DAP on cut barley stubble doses (" .. tostring(r and r.doseState) .. ")",
       r ~= nil and (r.physicalLitres or 0) > 0)
  T.ok("PB21 product left the tank", tank(W.v) < level0)
  local win = r and r.nutrients and r.nutrients.P and (tostring(r.nutrients.P.lower) .. "/" .. tostring(r.nutrients.P.upper)
    .. "|" .. tostring(r.nutrients.K.lower) .. "/" .. tostring(r.nutrients.K.upper))
  T.eq("PB49 NAMED: stubble builds to the default row's window, not the stubble crop's row (barley P 35, K 35)",
       tostring(win), tostring(PB_BARE_WIN))
  T.ok("PB49b [reached] the bare-ground window was recorded", PB_BARE_WIN ~= nil)
  T.eq("PB22 the pass names its field and no crop (stubble is not the target)",
       tostring(r and r.fieldId) .. "/" .. tostring(r and r.cropKey) .. "/" .. tostring(r and r.cropFruitIndex), "7/nil/nil")
  T.eq("PB23 no PDA pause on a dosed pass", W.ss.targetApplication:getLastPauseForField(7), nil)
end)
group(function()
  -- urea on stubble: N needs a planned crop, so the stubble pause stays (fall anhydrous's case)
  serverWorld({ product = UREA, ground = CUT_BARLEY })
  autoOn(W.v)
  local level0 = tank(W.v)
  for _ = 1, 5 do run(W.v, 1) end
  local r = W.ss:getApplicationTargetResult(W.v)
  T.eq("PB24 [reached] urea (N only) on stubble keeps the no-growing-crop pause", r and table.concat(r.reasons or {}, ","), "UNSUPPORTED_CROP")
  T.eq("PB25 and spends nothing", tank(W.v), level0)
end)
group(function()
  -- the setting off: liquid DAP on cut barley stubble pauses as before #1182 (the old E floor)
  BUILD_SETTING = false
  serverWorld({ product = DAP, ground = CUT_BARLEY })
  BUILD_SETTING = true
  autoOn(W.v)
  local level0 = tank(W.v)
  for _ = 1, 5 do run(W.v, 1) end
  local r = W.ss:getApplicationTargetResult(W.v)
  T.eq("PB26 [reached] NAMED: setting off: liquid DAP on stubble keeps the no-growing-crop pause",
       r and table.concat(r.reasons or {}, ","), "UNSUPPORTED_CROP")
  T.eq("PB27 and spends nothing", tank(W.v), level0)
  frame(W.hud)
  local d = draw(W.hud)
  T.ok("PB28 with the line and the manual hint", has(d, "AUTO paused: no growing crop")
       and has(d, "Turn AUTO off for manual application."))
end)
group(function()
  -- a settings table from before the setting (no key): the build runs, the default
  BUILD_SETTING = "absent"
  serverWorld({ product = DAP, ground = BARE })
  BUILD_SETTING = true
  paintCarrier(40, 15, 15)
  autoOn(W.v)
  local r = runToDose(W.v, 40)
  T.eq("PB29 the bench's settings carry no preplantBuild key", W.settings.preplantBuild, nil)
  T.ok("PB30 NAMED: an older settings table builds (the default is on)", r ~= nil and (r.physicalLitres or 0) > 0)
end)
group(function()
  -- liquid potash (K only) on bare ground builds, through the real hooks
  serverWorld({ product = POTASH_L, ground = BARE })
  paintCarrier(40, 39.8, 15)   -- K under the build window, P in it
  autoOn(W.v)
  local level0 = tank(W.v)
  local r = runToDose(W.v, 40)
  T.ok("PB31 [reached] liquid potash over bare ground doses (" .. tostring(r and r.doseState) .. ", "
       .. tostring(r and table.concat(r.reasons or {}, ",")) .. ")", r ~= nil and (r.physicalLitres or 0) > 0)
  T.ok("PB32 product left the tank", tank(W.v) < level0)
  T.eq("PB33 the binding nutrient is K", r and r.binding, "K")
end)
group(function()
  -- the base game's NPK fertilizer on bare ground: a mixed NPK, it pauses (decision 3)
  serverWorld({ product = FERT, ground = BARE })
  paintCarrier(40, 15, 15)
  autoOn(W.v)
  local level0 = tank(W.v)
  for _ = 1, 5 do run(W.v, 1) end
  local r = W.ss:getApplicationTargetResult(W.v)
  T.eq("PB34 [reached] NAMED: the base-game NPK fertilizer on bare ground keeps the pause",
       r and table.concat(r.reasons or {}, ","), "BARE_GROUND")
  T.eq("PB35 and spends nothing", tank(W.v), level0)
end)
group(function()
  -- the priming result of a build names no crop either (stubble is not the target)
  serverWorld({ product = DAP, ground = CUT_BARLEY })
  paintCarrier(40, 15, 15)
  autoOn(W.v)
  local primed = nil
  for _ = 1, 10 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r and table.concat(r.reasons or {}, ",") == "FOOTPRINT_PRIMING" then primed = r break end
  end
  T.ok("PB50 [reached] the build's first cycle primes", primed ~= nil)
  T.eq("PB51 NAMED: the priming result names its field and no crop",
       tostring(primed and primed.fieldId) .. "/" .. tostring(primed and primed.cropKey) .. "/" .. tostring(primed and primed.cropFruitIndex), "7/nil/nil")
end)
group(function()
  -- potash cannot raise P: with P low the build closes SHORT_BINDING, never REACHED (P counts)
  serverWorld({ product = POTASH_L, ground = BARE })
  paintCarrier(40, 15, 38)   -- K just under its window (a full dose fits one pass), P far under
  autoOn(W.v)
  local seen, last = {}, nil
  for _ = 1, 40 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r and TargetApplication.isBuildOutcome(r) then seen[r.doseState] = true; last = r end
  end
  T.ok("PB52 [reached] a build outcome closed (" .. tostring(last and last.doseState) .. ")", last ~= nil)
  local states = {}
  for k in pairs(seen) do states[#states + 1] = k end
  table.sort(states)
  T.eq("PB53 NAMED: P low under a K-only product: SHORT_BINDING, not REACHED (" .. table.concat(states, ",") .. ", P "
       .. tostring(last and last.nutrients.P.after) .. " < " .. tostring(last and last.nutrients.P.lower) .. ")",
       tostring(seen.SHORT_BINDING == true) .. "/" .. tostring(seen.REACHED == true), "true/false")
end)
group(function()
  -- a supply-limited build (a nearly empty tank): SHORT_*, and still a build on every surface
  serverWorld({ product = DAP, ground = BARE, level = 0.05 })
  paintCarrier(40, 15, 15)
  autoOn(W.v)
  local last = nil
  for _ = 1, 40 do
    run(W.v, 1)
    local r = W.ss:getApplicationTargetResult(W.v)
    if r and C_isOutcome(r) then last = r end
  end
  local state = last and last.doseState or "none"
  T.ok("PB54 [reached] NAMED: a supply- or hardware-limited build reports SHORT_* (" .. state .. ", "
       .. table.concat(last and last.reasons or {}, ",") .. ")", state == "SHORT_SUPPLY" or state == "SHORT_HARDWARE")
  T.eq("PB55 and it is a build outcome", TargetApplication.isBuildOutcome(last), true)
end)
group(function()
  -- a build outcome carrying SHORT_* reasons (classify can add SHORT_QUANTIZED beside the state)
  local r = { doseState = "SHORT_SUPPLY", reasons = { "SHORT_QUANTIZED" }, fieldId = 7, productName = "LIQUID_DAP",
              plannedLitres = 2, physicalLitres = 1,
              nutrients = { N = { reading = 0.1, after = 0.1, lower = 0.2, upper = 0.3, relationship = "BELOW" },
                            P = { reading = 0.1, after = 0.15, lower = 0.2, upper = 0.3, relationship = "BELOW" } } }
  T.eq("PB56 NAMED: a build outcome with SHORT_QUANTIZED among its reasons is still a build", TargetApplication.isBuildOutcome(r), true)
  local rows = SoilHUD.formatTargetRows({ details = true, result = r, line = "sf_tgt_title_last" })
  local all, nRow = {}, false
  for _, row in ipairs(rows) do all[#all + 1] = row.text; if row.text:sub(1, 2) == "N " then nRow = true end end
  local text = table.concat(all, " | ")
  T.ok("PB57 its pass row reads 'pre-plant build, field 7', not 'on ?' (" .. text .. ")",
       text:find(", pre-plant build, field 7", 1, true) ~= nil and text:find(" on ?", 1, true) == nil)
  T.eq("PB58 and no N row", nRow, false)
  local ta = W.ss.targetApplication
  ta.lastPauseByField = { [7] = { result = { fieldId = 7, reasons = { "UNSUPPORTED_CROP" } }, at = 1, fieldCrop = "barley" } }
  ta:noteFieldOutcome(r)
  T.eq("PB59 and it clears the field's PDA pause", ta:getLastPauseForField(7), nil)
  T.eq("PB60 a crop outcome with the same reasons is not a build",
       TargetApplication.isBuildOutcome({ doseState = "SHORT_SUPPLY", reasons = { "SHORT_QUANTIZED" }, fieldId = 7, cropKey = "wheat", cropFruitIndex = 1 }), false)
end)
group(function()
  -- the PDA: a build outcome on a field ends that field's no-crop pause; a crop outcome does not
  local ta = W.ss.targetApplication
  local function pause() ta.lastPauseByField = { [7] = { result = { fieldId = 7, reasons = { "UNSUPPORTED_CROP" } }, at = 1, fieldCrop = "barley" } } end
  pause()
  ta:noteFieldOutcome({ doseState = "REACHED", fieldId = 7, reasons = {} })
  T.eq("PB42 NAMED: a build outcome clears the field's stale no-crop pause", ta:getLastPauseForField(7), nil)
  pause()
  ta:noteFieldOutcome({ doseState = "REACHED", fieldId = 7, reasons = {}, cropKey = "wheat", cropFruitIndex = 1 })
  T.ok("PB43 a crop outcome leaves it (the card's newer-of rule decides)", ta:getLastPauseForField(7) ~= nil)
  pause()
  ta:noteFieldOutcome({ doseState = "REACHED", fieldId = 9, reasons = {} })
  T.ok("PB44 a build on another field leaves it", ta:getLastPauseForField(7) ~= nil)
  local B = TargetApplication.isBuildOutcome
  T.eq("PB45 a refusal is not a build outcome", B({ doseState = "INACTIVE", fieldId = 7, reasons = { "BARE_GROUND" } }), false)
  T.eq("PB46 a hold is not", B({ doseState = "INACTIVE", fieldId = 7, reasons = {} }), false)
  T.eq("PB47 an outcome with no field is not", B({ doseState = "REACHED", reasons = {} }), false)
end)
group(function()
  -- the gate over the shipped profiles: organic and NPK never build; potash and DAP do
  local E = TargetApplication.bareBuildEligible
  local v = { farmlandId = 7, reasons = { "BARE_GROUND" } }
  local FP = SoilConstants.FERTILIZER_PROFILES
  local sfm = g_SoilFertilityManager
  g_SoilFertilityManager = { settings = { preplantBuild = true } }
  for _, n in ipairs({ "LIQUIDMANURE", "MANURE", "DIGESTATE", "COMPOST", "POLIFOSKA", "FERTILIZER", "LIQUIDFERTILIZER" }) do
    T.eq("PB36 NAMED: " .. n .. " on bare ground, setting on: not a build", E(v, FP[n]), false)
  end
  for _, n in ipairs({ "POTASH", "LIQUID_POTASH", "DAP", "LIQUID_DAP", "MAP" }) do
    T.eq("PB37 NAMED: " .. n .. " on bare ground, setting on: a build", E(v, FP[n]), true)
  end
  g_SoilFertilityManager = sfm
end)

-- =====================================================================
-- W. A row too wide for the panel is drawn smaller, never past its edge
-- =====================================================================
group(function()
  serverWorld({ product = UREA, ground = CUT_BARLEY })
  autoOn(W.v)
  run(W.v, 1)
  frame(W.hud)
  local wide = function(size, t) return size * 2.5 * #t end
  local d = draw(W.hud, wide)
  local pw = d.rect.w
  local fits, checked = true, 0
  for _, row in ipairs(d.view and d.view.rows or {}) do
    local t = find(d, row.text)
    if t ~= nil then
      checked = checked + 1
      if wide(t.size, t.text) > pw * 0.94 + 1e-9 then fits = false end
    end
  end
  T.ok("W1 every block row fits the panel's width (" .. checked .. " rows)", fits and checked == 2)
end)

-- =====================================================================
-- X. Every key the block reads ships in all 27 Soil languages, translated
-- =====================================================================
group(function()
  local keys = hudKeys()
  T.eq("X0 the block reads 51 keys (from the module's own tables)", #keys, 51)
  for _, l in ipairs(LANGS) do
    local missing = {}
    for _, k in ipairs(keys) do if LANG[l][k] == nil then missing[#missing + 1] = k end end
    for _, k in ipairs({ "sf_target_failed_title", "sf_target_failed_body" }) do
      if LANG[l][k] == nil then missing[#missing + 1] = k end
    end
    T.eq("X " .. l .. ": every key present", table.concat(missing, ","), "")
  end
  local copies, formats, dashes, hashes = {}, {}, {}, {}
  local function specs(s) local out = {} for f in s:gmatch("%%[-+ #0-9.]*[sdif]") do out[#out + 1] = f end return table.concat(out, ",") end
  for _, l in ipairs(LANGS) do
    for _, k in ipairs(keys) do
      local e, x = LANG.en[k], LANG[l][k]
      if e ~= nil and x ~= nil then
        if l ~= "en" and x.v == e.v and k ~= "sf_tgt_notify" then copies[#copies + 1] = l .. ":" .. k end
        if specs(x.v) ~= specs(e.v) then formats[#formats + 1] = l .. ":" .. k end
        if x.v:find("\226\128\148", 1, true) or x.v:find("\226\128\147", 1, true) or x.v:find("\226\128\156", 1, true)
           or x.v:find("\226\128\157", 1, true) or x.v:find("\226\128\152", 1, true) or x.v:find("\226\128\153", 1, true) then
          dashes[#dashes + 1] = l .. ":" .. k
        end
        if x.eh ~= e.eh then hashes[#hashes + 1] = l .. ":" .. k end
      end
    end
  end
  T.eq("X28 NAMED: no translation is the English text (the join format excepted)", table.concat(copies, ","), "")
  T.eq("X29 every translation keeps the English format specifiers in order", table.concat(formats, ","), "")
  T.eq("X30 no em dash, en dash or smart quote", table.concat(dashes, ","), "")
  T.eq("X31 every entry carries the English text's hash", table.concat(hashes, ","), "")
end)

end
W1A_BENCH()
