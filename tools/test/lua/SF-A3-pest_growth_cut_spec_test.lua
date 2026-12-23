-- SF-A3-pest_growth_cut_spec_test.lua: the season's pest loss at the harvest
-- (spec SF-A3 pest growth, section 2 rule 8, section 7 rule 8; acceptance G10, G19, G20).
--
-- Before this change the pest penalty sat inside _yieldModifierFromNutrients: tiers at
-- 20/50/75 read on the pressure at the first cut, on the fallback path only with nutrient
-- cycles on, and on the spatial path from when ZoneYield wrote the region. Now the loss
-- is min(L, k x J) of the season injury J, frozen by pestKeepAtCut in the cutter wrapper
-- on the first positive matching cut, on the spatial and the fallback path; 1 on the
-- contract path, with nutrient cycles off, and when the injured crop is not the cut fruit.
-- The forecast (getFieldInfo.yieldEfficiency) reads _pestKeepNow and never freezes.
--
-- ENTRY-POINT BAR: the real install (HookManager.new, installZoneYieldCutterHook) over a
-- harvester whose work area holds the processingFunction copied at load, driven in
-- WorkArea:onUpdateTick's order, with the real ZoneYield and the real settings (the
-- bench of MAINT-210-yield_fallback_gate_test.lua). The fields have full N, P and K and
-- OM 4 (the healthy band), so the nutrient scalar is 1 and the cut shows only the pest keep.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/maps/SoilValueMaps.lua, src/ViabilityMask.lua, src/integrations/OptionScalingResolver.lua, src/ZoneYield.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/PositionalPH.lua, src/hooks/HookManager.lua, src/HarvestContractUnderwrite.lua

SoilLogger.info = function() end
SoilLogger.warning = function() end
local LOG = {}
SoilLogger.debug = function(fmt, ...)
  local ok, s = pcall(string.format, fmt, ...)
  LOG[#LOG + 1] = ok and s or tostring(fmt)
end

local WHEAT, BARLEY = 14, 15
local LPA = 2.0
local FIELD, CONTRACT, SLEPT = 22, 9, 5
local CUT = 10

local WORLD = {}
local function resetWorld(fruit)
  WORLD.fields = {
    [FIELD]    = { x0 = 0,   x1 = 100, fruit = fruit or WHEAT, standing = 1000 },
    [CONTRACT] = { x0 = 400, x1 = 500, fruit = fruit or WHEAT, standing = 1000 },
    [SLEPT]    = { x0 = 600, x1 = 700, fruit = fruit or WHEAT, standing = 1000 },
  }
end
local function farmlandAt(x)
  for id, f in pairs(WORLD.fields) do if x >= f.x0 and x <= f.x1 then return id end end
  return 0
end
function getWorldTranslation(node) return node.x, 0, node.z end
g_fieldManager = { getFieldAtWorldPosition = function(_, x, _z)
  local id = farmlandAt(x)
  if id > 0 then return { farmland = { id = id } } end
  return nil
end }
g_farmlandManager = {
  getFarmlandAtWorldPosition = function(_, x, _z) local id = farmlandAt(x); return id > 0 and { id = id } or nil end,
  getFarmlandIdAtWorldPosition = function(_, x, _z) return farmlandAt(x) end,
  getFarmlandById = function() return nil end,
}
local function desc(index, name)
  return { index = index, name = name, terrainDataPlaneId = 5, startStateChannel = 0, numStateChannels = 4,
           cutState = 9, numGrowthStates = 8, minHarvestingGrowthState = 6, maxHarvestingGrowthState = 8,
           minForageGrowthState = 0, regrows = false, fillType = { title = name },
           getIsCut = function() return false end, getIsWithered = function() return false end }
end
g_fruitTypeManager = {
  getFruitTypeByIndex = function(_, i) if i == WHEAT then return desc(WHEAT, "WHEAT") elseif i == BARLEY then return desc(BARLEY, "BARLEY") end return nil end,
  getFruitTypeByName = function(_, n) if n == "WHEAT" then return desc(WHEAT, "WHEAT") elseif n == "BARLEY" then return desc(BARLEY, "BARLEY") end return nil end,
  getFruitTypeAreaLiters = function(_, _fruit, area, _w) return area * LPA end,
}
FSDensityMapUtil = { getFruitArea = function(fruit, sx, _sz, ...)
  local f = WORLD.fields[farmlandAt(sx)]
  if f ~= nil and f.fruit == fruit and f.standing > 0 then return f.standing end
  return 0
end }

Cutter = {}
function Cutter:processCutterArea(workArea, _dt)
  local spec = self.spec_cutter
  if spec.workAreaParameters.combineVehicle == nil then return 0, 0 end
  local xs = getWorldTranslation(workArea.start)
  local lastArea, lastMultiplierArea = 0, 0
  for _, fruitTypeIndex in ipairs(spec.workAreaParameters.fruitTypeIndicesToUse) do
    local f = WORLD.fields[farmlandAt(xs)]
    if f ~= nil and f.fruit == fruitTypeIndex and f.standing > 0 then
      local area = math.min(workArea.cut, f.standing)
      f.standing = f.standing - area
      lastArea, lastMultiplierArea = area, area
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
  spec.workAreaParameters.lastArea = 0
  spec.workAreaParameters.lastMultiplierArea = 0
  spec.workAreaParameters.fruitTypeIndicesToUse = spec.fruitTypeIndices
  spec.workAreaParameters.lastFruitType = nil
end
function Cutter:onEndWorkAreaProcessing(_dt)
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
VehicleSystem = { addVehicle = function(self, v) self.vehicles[#self.vehicles + 1] = v; return true end }

local function loadHarvester(x, fruit)
  local v = { isServer = true, typeName = "harvester", id = 1 }
  for name, fn in pairs(g_vehicleTypeManager.types.harvester.functions) do rawset(v, name, fn) end
  v.spec_cutter = { fruitTypeIndices = { fruit or WHEAT }, allowsForageGrowthState = false,
                    workAreaParameters = { lastArea = 0, lastMultiplierArea = 0, lastLiters = 0 } }
  v.spec_combine = { fill = 0 }
  v.combine = v
  local wa = { functionName = "processCutterArea", cut = CUT,
               start = { x = x, z = 50 }, width = { x = x + 1, z = 50 }, height = { x = x, z = 51 } }
  wa.processingFunction = v[wa.functionName]
  v.spec_workArea = { workAreas = { wa } }
  VehicleSystem.addVehicle(g_currentMission.vehicleSystem, v)
  return v
end
local function tick(v)
  Cutter.onStartWorkAreaProcessing(v, 16)
  for _, wa in ipairs(v.spec_workArea.workAreas) do wa.processingFunction(v, wa, 16) end
  local area = v.spec_cutter.workAreaParameters.lastMultiplierArea
  Cutter.onEndWorkAreaProcessing(v, 16)
  return area
end

local W
local REAL_STANDING = HarvestContractUnderwrite.onStandingArea
--- A field under wheat with injury J (wheat k 1.4: J 5 is a 7% loss).
local function fieldRecord(J, fruit)
  return { pH = 6.5, nitrogen = 100, phosphorus = 100, potassium = 100, organicMatter = 4,
           fieldArea = 2.0, lastHarvest = 0, nutrientBuffer = {},
           hostLive = true, hostCrop = fruit or "wheat", pestPressure = 30, pestGeneralist = 0,
           pestInjury = J, pestInjuryFruit = fruit or "wheat", pestEnemies = 1 }
end
local function newWorld(opts)
  opts = opts or {}
  resetWorld(opts.fruit)
  for k in pairs(LOG) do LOG[k] = nil end
  g_server = {}
  g_currentMission = { vehicleSystem = { vehicles = {} }, getIsServer = function() return true end,
                       missionInfo = {}, time = 0, environment = { currentDay = 1, daysPerPeriod = 3 } }
  local manager = {}
  local settings = Settings.new(manager)
  if opts.nutrientCycles == false then settings.nutrientCycles = false end
  if opts.pest == false then settings.pestPressure = false end
  local soil = setmetatable({
    settings = settings,
    fieldData = { [FIELD] = fieldRecord(5), [CONTRACT] = fieldRecord(5), [SLEPT] = fieldRecord(5) },
    lastUpdateDay = 0, herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
    harvestListeners = {},
  }, { __index = SoilFertilitySystem })
  soil.pestYearBands = { cereal = 1, maize = 1, pulse = 1, brassica = 1, potato = 1 }
  local vm = {
    available = true, resolution = 2048,
    getGrowthInputToken = function() return { farmlandRevision = 1, unscopedRevision = 1 } end,
    readAverageOfPolygon = function(_self, key) if key == "yieldEfficiency" then return 100, 1 end return nil, 0 end,
    readValueAtWorld = function(_self, key) if key == "yieldEfficiency" then return 100 end return nil end,
  }
  soil.valueMaps = vm
  soil._getFarmlandPolygons = function() return {} end
  manager.settings = settings
  manager.soilSystem = soil
  manager.viability = { enabled = true, getCellGrowthInfo = function() return {} end }
  manager.getGrowthEligibleRegionPlan = function(_self, fieldId)
    local f = WORLD.fields[fieldId]
    if f == nil then return nil end
    return { planId = "p" .. fieldId, planContentHash = "h", polygonUnionFingerprint = "g", carrierOwnershipHash = "o",
             farmlandInputRevision = 1, unscopedInputRevision = 1, settingsFingerprint = "", executionGrainMetres = 4,
             regions = { { key = math.floor(f.x0 / 4) .. ":12", sourcePolygonFingerprint = "fp" .. fieldId, blocked = false,
                           area = 16, carrierOwnerFarmlandId = fieldId, writableForFarmland = true } } }
  end
  g_SoilFertilityManager = manager
  manager.zoneYield = ZoneYield.new(manager)
  manager.zoneYield:initialize()
  FieldSentry_API = { refreshContract = function() end,
                      isFieldSimDisabled = function(fieldId)
                        if fieldId == CONTRACT then return true, "npc", false, nil end
                        if fieldId == SLEPT then return true, "manual", false, nil end
                        return false, nil, false, nil
                      end }
  FieldSentry_Core = { BLACKLIST = { NPC = "npc", MANUAL = "manual" }, reasonName = function(r) return tostring(r or "active") end }
  W = { manager = manager, soil = soil, settings = settings, zy = manager.zoneYield }
  HarvestContractUnderwrite.onStandingArea = function(...) return REAL_STANDING(...) end
  local fruitIdx = opts.fruit or WHEAT
  W.v = loadHarvester(WORLD.fields[opts.field or FIELD].x0, fruitIdx)
  if opts.spatial then
    W.zy._receipts[ZoneYield.receiptKey(opts.field or FIELD, "fp" .. (opts.field or FIELD), fruitIdx)] = {
      farmlandId = opts.field or FIELD, sourcePolygonFingerprint = "fp" .. (opts.field or FIELD),
      fruitTypeIndex = fruitIdx, status = ZoneYield.STATUS_READY,
    }
  end
  local hm = HookManager.new()
  W.installed = hm:installZoneYieldCutterHook()
  return W
end
local function pathOf()
  for _, l in ipairs(LOG) do
    local p = l:match("SF14_CUT .* path=(%a+)")
    if p then return p end
  end
  return nil
end
local GROUP_N = 0
local function group(fn)
  GROUP_N = GROUP_N + 1
  local ok, err = pcall(fn)
  HarvestContractUnderwrite.onStandingArea = REAL_STANDING
  if not ok then T.ok("group " .. GROUP_N .. " ran to its end without a Lua error", false, tostring(err)) end
end
local KEEP = 1 - 1.4 * 5 / 100        -- 0.93

-- G10a: the fallback path
group(function()
  newWorld({})
  local area = tick(W.v)
  T.eq("G10.0 [reached] the fallback path", pathOf(), "fallback")
  T.near("G10.1 NAMED: the cut is scaled by the season's pest keep 1 - 1.4 x 5 / 100 = 0.93", area, CUT * KEEP, 1e-9)
  local fd = W.soil.fieldData[FIELD]
  T.near("G10.2 the keep froze on the first positive cut", fd.frozenPestKeep, KEEP, 1e-12)
  fd.pestInjury = 0                                   -- the injury cannot change mid-harvest, but a freeze holds anyway
  fd.pestPressure = 2                                 -- a spray after the first cut
  area = tick(W.v)
  T.near("G10.3 NAMED: a spray after the first cut does not change the harvest", area, CUT * KEEP, 1e-9)
  T.near("G10.4 the combine took the scaled litres", W.v.spec_combine.fill, 2 * CUT * KEEP * LPA, 1e-9)
end)

-- G10b: the spatial path
group(function()
  newWorld({ spatial = true })
  local area = tick(W.v)
  T.eq("G10.5 [reached] the spatial path", pathOf(), "spatial")
  T.near("G10.6 NAMED: the spatial path takes the same keep", area, CUT * KEEP, 1e-9)
end)

-- G10c: the contract path
group(function()
  newWorld({ field = CONTRACT })
  local area = tick(W.v)
  T.eq("G10.7 [reached] the contract path", pathOf(), "contract")
  T.near("G10.8 NAMED: no pest loss on a contract field", area, CUT, 1e-9)
  T.eq("G10.9 and no freeze", W.soil.fieldData[CONTRACT].frozenPestKeep, nil)
end)

-- G10d: nutrient cycles off
group(function()
  newWorld({ nutrientCycles = false })
  local area = tick(W.v)
  T.near("G10.10 NAMED: nutrient cycles off: no pest loss", area, CUT, 1e-9)
end)
group(function()
  newWorld({ nutrientCycles = false, spatial = true })
  local area = tick(W.v)
  T.near("G10.11 nutrient cycles off, spatial path: no pest loss either", area, CUT, 1e-9)
end)

-- G10e: the injured crop is not the cut fruit
group(function()
  newWorld({ fruit = BARLEY })
  local area = tick(W.v)
  T.near("G10.12 NAMED: J belongs to wheat, barley is cut: keep 1", area, CUT, 1e-9)
end)

-- G10f: the pest setting off
group(function()
  newWorld({ pest = false })
  local area = tick(W.v)
  T.near("G10.13 the pest setting off: keep 1", area, CUT, 1e-9)
end)

-- G10g: the cap L (wheat 30%)
group(function()
  newWorld({})
  W.soil.fieldData[FIELD].pestInjury = 50
  local area = tick(W.v)
  T.near("G10.14 the loss is capped at L (wheat 30%)", area, CUT * 0.70, 1e-9)
end)

-- G19: a slept field keeps its J and takes the loss at the cut
group(function()
  newWorld({ field = SLEPT })
  local area = tick(W.v)
  T.ok("G19.3 [reached] a slept field is not the contract path (" .. tostring(pathOf()) .. ")", pathOf() ~= "contract")
  T.near("G19.4 NAMED: a slept field gets the pest loss at the cut", area, CUT * KEEP, 1e-9)
end)

-- G20: the forecast does not freeze
group(function()
  newWorld({})
  local fd = W.soil.fieldData[FIELD]
  fd.lastCrop = "WHEAT"
  local info = W.soil:getFieldInfo(FIELD)
  T.eq("G20.1 NAMED: getFieldInfo before the harvest does not set frozenPestKeep", fd.frozenPestKeep, nil)
  T.eq("G20.2 the forecast includes the pest keep (93%)", info and info.yieldEfficiency, 93)
  fd.pestInjury = 10
  info = W.soil:getFieldInfo(FIELD)
  T.eq("G20.3 the forecast follows J as it builds (86%)", info and info.yieldEfficiency, 86)
  local area = tick(W.v)
  T.near("G20.4 and the cut freezes the live J, not an earlier forecast", area, CUT * (1 - 0.14), 1e-9)
  W.settings.pestPressure = false
  info = W.soil:getFieldInfo(FIELD)
  area = tick(W.v)
  T.near("G20.5 the setting off mid-harvest: the next cut keeps 1", area, CUT, 1e-9)
  T.eq("G20.6 and the forecast agrees with the cut (100%)", info and info.yieldEfficiency, 100)
end)

T.summary()
