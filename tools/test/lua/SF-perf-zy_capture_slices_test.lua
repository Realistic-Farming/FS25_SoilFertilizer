-- SF-perf-zy_capture_slices_test.lua
--
-- PERF: ZoneYield:onFinishedGrowthPeriod read the standing fruit of every plan region of every
-- farmland in ONE frame (one getFruitTypeIndexAtWorldPos per region, 50,000 for 20 ha at a 2 m
-- grain; measured in game: 267 to 283 ms in one frame at the growth step on a save with 91 owned
-- farmlands). The write phase was already budgeted (JOB_OPS_PER_UPDATE) but its read phase was not.
--
-- THE FIX: the step keeps only the cheap plan checks; the read runs a slice per manager update
-- (ZoneYield:_advanceReads, from advanceJobs) by the engine clock (READ_MS_PER_UPDATE) with a
-- per-call cap (READ_MAX_PER_UPDATE), then queues the same job the step queued before.
--
-- THE ENTRY POINT is the growth step (MessageCenter publish of FINISHED_GROWTH_PERIOD, through the
-- real SoilFertilityManager dispatch) and the manager frame (advanceJobs, then stepPass), as in
-- SF-1206_monthly_capture_entry_test.lua, whose world this file reuses.
--
-- WHAT IS PROVED: (A) the step reads no region; (B) every frame reads at most the cap, and at most
-- what the clock budget allows; (C) the receipts, the captured generation and the captured layer after
-- the capture equal GOLDEN digests recorded on development (47c9e471) over the same world, and equal
-- the same digests at every slice size (1, 7, 64, 512 regions); (D) a write or a new plan under a read in
-- progress cancels it and the capture is made again, bounded; (E) a second step replaces a read in
-- progress; (F) edges: clients, no plan source, delete, reload.
-- NOT PROVED here: the frame time in game (in-game A/B), multiplayer, a 16x map.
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


-- ── frames, steps, counters ───────────────────────────────────────────────────
local function growthStep(pending)
  g_messageCenter:publish(MessageType.FINISHED_GROWTH_PERIOD, 7, pending == true)
end
local function frame()
  W.frames = W.frames + 1
  W.zy:advanceJobs(ZoneYield.JOB_OPS_PER_UPDATE)
  if W.viability then W.viability:stepPass(ViabilityMask.PASS_SQUARES_PER_UPDATE) end
end
local function dailyPassDone() if W.viability then W.viability:runPass() end end
local function dailyNitrogenWrite()
  W.vm:_observeGrowthWrite("nitrogen", SoilValueMaps.GROWTH_WRITE_EXECUTED, nil)
end
local function quiet()
  return #W.zy._queue == 0 and next(W.zy._wanted or {}) == nil and (W.viability == nil or W.viability._pass == nil)
    and #(W.zy._readList or {}) == 0 and W.zy._readCtx == nil
end
local function runUntilQuiet(max)
  for _ = 1, max or 4000 do
    if quiet() then return true end
    frame()
  end
  return quiet()
end
local function hasReceipt(id)
  for _, r in pairs(W.zy._receipts) do
    if r.farmlandId == id and r.status == ZoneYield.STATUS_READY then return true end
  end
  return false
end

-- Count the engine's standing-fruit reads (the read the step used to make for every region).
local READS = { n = 0 }
local function countReads()
  READS.n = 0
  local real = FSDensityMapUtil.getFruitTypeIndexAtWorldPos
  FSDensityMapUtil.getFruitTypeIndexAtWorldPos = function(x, z)
    READS.n = READS.n + 1
    if READS.tick then READS.tick() end
    return real(x, z)
  end
end

-- A digest of what the capture leaves: every receipt, the captured generation, the captured layer.
local function digest()
  local keys = {}
  for k in pairs(W.zy._receipts) do keys[#keys + 1] = k end
  table.sort(keys)
  local rows = {}
  for _, k in ipairs(keys) do
    local r = W.zy._receipts[k]
    rows[#rows + 1] = table.concat({ k, tostring(r.status), tostring(r.captureGeneration), tostring(r.planContentHash),
      tostring(r.carrierOwnershipHash), tostring(r.polygonUnionFingerprint), tostring(r.settingsFingerprint),
      tostring(r.forageRoute), tostring(r.fallbackScalar) }, "|")
  end
  rows[#rows + 1] = "gen=" .. tostring(W.zy._captureGeneration)
  local cells = {}
  for k in pairs(W.vm._store) do cells[#cells + 1] = k end
  table.sort(cells)
  for _, k in ipairs(cells) do rows[#rows + 1] = string.format("%s=%.6f", k, W.vm._store[k]) end
  local h1, h2 = 7, 11
  for _, row in ipairs(rows) do
    for i = 1, #row do
      local b = row:byte(i)
      h1 = (h1 * 31 + b) % 67108859
      h2 = (h2 * 37 + b) % 67108837
    end
    h1 = (h1 * 31 + 10) % 67108859
    h2 = (h2 * 37 + 10) % 67108837
  end
  return string.format("%07x%07x", h1, h2), #keys, #cells
end

-- The scenarios (each ends quiet). GOLDEN values were recorded on development 47c9e471 by this
-- same file (the printed "recorded" rows), before the fix existed.
local SCEN = {}
SCEN.current = function()          -- plans current at the step
  newWorld(); dailyPassDone(); growthStep(); return runUntilQuiet()
end
SCEN.stale = function()            -- a daily write made every plan stale: the capture waits for the pass
  newWorld(); dailyPassDone(); dailyNitrogenWrite(); growthStep(); return runUntilQuiet()
end
SCEN.noplan = function()           -- the first step after a load: no plan yet
  newWorld(); growthStep(); return runUntilQuiet()
end
SCEN.twice = function()            -- a second step after the first has settled
  newWorld(); dailyPassDone(); growthStep(); runUntilQuiet()
  dailyNitrogenWrite(); growthStep(); return runUntilQuiet()
end
SCEN.harvested = function()        -- a field cut before the step: no standing fruit, no capture
  newWorld(); WORLD.fields[MEDIUM].standing = 0; dailyPassDone(); growthStep(); return runUntilQuiet()
end
SCEN.cutthenstep = function()      -- a field is cut after the first capture, then the second step: its receipt is not observed
  newWorld(); dailyPassDone(); growthStep(); runUntilQuiet()
  WORLD.fields[MEDIUM].standing = 0
  growthStep(); return runUntilQuiet()
end
local HARVEST_BETWEEN = 0.5
local SHIPPED_CAP, SHIPPED_MS = ZoneYield.READ_MAX_PER_UPDATE, ZoneYield.READ_MS_PER_UPDATE
local GOLDEN = {
  current = "1c226800932ebd", stale = "1a368660649926", noplan = "1a368660649926", twice = "087c64a3b866d0", harvested = "064121c12af4c9", cutthenstep = "228631c00c9cf4",
}
local ORDER = { "current", "stale", "noplan", "twice", "harvested", "cutthenstep" }

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- =====================================================================
-- A. The growth step reads no region
-- =====================================================================
group("A", function()
  newWorld(); dailyPassDone()
  countReads()
  local n0 = READS.n
  growthStep()
  T.ok("A1 [reached] the step ran and the plans are current (the read list or the queue holds the fields)",
       (#(W.zy._readList or {}) + #W.zy._queue) >= 3)
  T.eq("A2 the growth step reads no region (reads in the step call)", READS.n - n0, 0)
  T.eq("A3 and queues no job in the step call", #W.zy._queue, 0)
end)

-- =====================================================================
-- B. A frame reads a bounded number of regions
-- =====================================================================
group("B", function()
  local realCap, realNow = ZoneYield.READ_MAX_PER_UPDATE, ZoneYield._now
  -- B1: the cap bounds a frame when the clock is missing (returns 0)
  ZoneYield.READ_MAX_PER_UPDATE = 24
  ZoneYield._now = function() return 0 end
  newWorld(); dailyPassDone(); growthStep(); countReads()
  local maxPerFrame, frames, total = 0, 0, 0
  for _ = 1, 400 do
    local before = READS.n
    frame()
    local d = READS.n - before
    if d > maxPerFrame then maxPerFrame = d end
    total = total + d
    if d > 0 then frames = frames + 1 end
    if quiet() then break end
  end
  T.ok("B1 [reached] the capture read every region in several frames (frames=" .. frames .. " reads=" .. total .. ")",
       frames >= 10 and total >= 300)
  T.ok("B2 no frame read more than the cap of 24 (max " .. maxPerFrame .. ")", maxPerFrame <= 24)
  T.ok("B3 the capture finished", quiet())

  -- B4: the clock budget bounds a frame when the cap is large: each read costs 0.25 ms of clock,
  -- the budget is 1 ms, the clock is read every 8 regions: a frame reads at most 8
  ZoneYield.READ_MAX_PER_UPDATE = 512
  local clockNow = 0
  ZoneYield._now = function() return clockNow end
  newWorld(); dailyPassDone(); growthStep(); countReads()
  READS.tick = function() clockNow = clockNow + 0.00025 end
  maxPerFrame, frames, total = 0, 0, 0
  for _ = 1, 400 do
    local before = READS.n
    frame()
    local d = READS.n - before
    if d > maxPerFrame then maxPerFrame = d end
    total = total + d
    if d > 0 then frames = frames + 1 end
    if quiet() then break end
  end
  T.ok("B4 a slice stopped at the 1 ms clock budget (max reads in a frame " .. maxPerFrame .. ", cap 512)", maxPerFrame <= 8 and maxPerFrame >= 1)
  T.ok("B5 and the capture still finished (" .. frames .. " frames, " .. total .. " reads)", quiet() and total >= 300)
  READS.tick = nil
  ZoneYield.READ_MAX_PER_UPDATE, ZoneYield._now = realCap, realNow
end)

-- =====================================================================
-- C. The capture equals development's, scenario by scenario
-- =====================================================================
group("C", function()
  for _, name in ipairs(ORDER) do
    local settled = SCEN[name]()
    local d, nr, nc = digest()
    -- the printed row is how the golden was recorded on development
    print("recorded " .. name .. " " .. d .. " receipts=" .. nr .. " cells=" .. nc)
    T.ok("C1 [reached] " .. name .. ": the capture settled with receipts and cells (receipts=" .. nr .. " cells=" .. nc .. ")",
         settled and (nr > 0 or name == "harvested") and nc > 0)
    T.eq("C2 " .. name .. ": the digest of receipts, generation and captured layer equals development's", d, GOLDEN[name])
  end
end)

group("C3", function()
  -- the sliced capture equals development's at every slice size
  local realCap = ZoneYield.READ_MAX_PER_UPDATE
  for _, cap in ipairs({ 1, 7, 64, 512 }) do
    ZoneYield.READ_MAX_PER_UPDATE = cap
    SCEN.current()
    local sliced = digest()
    T.eq("C3 cap " .. cap .. ": the sliced capture equals the golden of development", sliced, GOLDEN.current)
  end
  ZoneYield.READ_MAX_PER_UPDATE = realCap
end)

-- =====================================================================
-- D. A write or a new plan under a read in progress
-- =====================================================================
group("D", function()
  local realCap = ZoneYield.READ_MAX_PER_UPDATE
  ZoneYield.READ_MAX_PER_UPDATE = 16
  ZoneYield._now = ZoneYield._now
  newWorld(); dailyPassDone(); growthStep()
  local running = false
  for _ = 1, 400 do
    frame()
    if W.zy._readCtx ~= nil and W.zy._readCtx.i > 0 then running = true; break end
  end
  T.ok("D1 [reached] a read was in progress", running)
  local fid = W.zy._readCtx and W.zy._readCtx.farmlandId
  -- a daily write lands and the night's plan pass commits a new plan under the running read
  dailyNitrogenWrite()
  W.viability:runPass()
  W.viability:runPass()
  T.ok("D2 [reached] the read's plan is no longer the current one", W.zy:_jobDrifted(W.zy._readCtx))
  frame()
  T.ok("D3 the next frame cancelled the read (no job was built from the old plan)",
       W.zy._readCtx == nil or W.zy._readCtx.farmlandId ~= fid or W.zy._readCtx.i <= 16)
  for _, q in ipairs(W.zy._queue) do
    T.ok("D4 no queued job carries the old plan (" .. tostring(q.farmlandId) .. ")",
         q.planContentHash == W.viability._plans[q.farmlandId].planContentHash)
  end
  T.ok("D5 the capture settles", runUntilQuiet())
  for _, id in ipairs({ POOR, MEDIUM, GOOD }) do
    T.ok("D6 field " .. id .. " holds a READY capture after the cancelled read", hasReceipt(id))
  end
  T.eq("D7 nothing is left waiting or reading", next(W.zy._wanted or {}), nil)

  -- a write and a new plan after every frame cancel every read: the retries are bounded
  newWorld(); dailyPassDone(); dailyNitrogenWrite()
  local began = 0
  local realBegin = W.zy._beginRead
  W.zy._beginRead = function(self, id, ...)
    local ctx, why = realBegin(self, id, ...)
    if ctx ~= nil and id == POOR then began = began + 1 end
    return ctx, why
  end
  growthStep()
  for _ = 1, 3000 do
    if #W.zy._readList > 0 or W.zy._readCtx ~= nil or #W.zy._queue > 0 then break end
    frame()
  end
  for _ = 1, 80 do
    dailyNitrogenWrite()
    W.viability:runPass()
    W.viability:runPass()
    frame()
  end
  T.ok("D8 [reached] the poor field was read at least once (" .. began .. ")", began >= 1)
  T.ok("D9 the cancelled read begins a bounded number of times (" .. began .. ")",
       began <= (ZoneYield.PLAN_WAIT_MAX_STARTS or 0) + 2)
  W.zy._beginRead = realBegin
  T.ok("D10 and a quiet map then settles", runUntilQuiet())
  ZoneYield.READ_MAX_PER_UPDATE = realCap

  -- a write lands between the step and the first read: the plan is stale when the read would begin,
  -- so the farmland waits for the next plan (as it would at the step) and is captured after it
  newWorld(); dailyPassDone(); growthStep()
  dailyNitrogenWrite()
  frame()
  T.ok("D11 [reached] a plan that went stale after the step makes the farmland wait, not read (wanted=" ..
       tostring((W.zy._wanted or {})[POOR] ~= nil) .. ")", (W.zy._wanted or {})[POOR] ~= nil and #W.zy._queue == 0)
  T.ok("D12 and the capture is made once the plan pass has run", runUntilQuiet())
  for _, id in ipairs({ POOR, MEDIUM, GOOD }) do
    T.ok("D13 field " .. id .. " holds a READY capture", hasReceipt(id))
  end
  T.eq("D15 a plan that went stale before its read does not use up the cancel bound", W.zy._driftCount[POOR], nil)
  T.eq("D14 the capture equals the stale-plan scenario's digest on development", (digest()), GOLDEN.stale)
end)

-- =====================================================================
-- E. A second growth step replaces a read in progress
-- =====================================================================
group("E", function()
  local realCap = ZoneYield.READ_MAX_PER_UPDATE
  ZoneYield.READ_MAX_PER_UPDATE = 16
  newWorld(); dailyPassDone(); growthStep()
  local g0 = W.zy._captureGeneration
  for _ = 1, 600 do
    frame()
    if W.zy._captureGeneration > g0 and #W.zy._readList > 0 then break end
  end
  T.ok("E1 [reached] a capture committed while other farmlands still wait for their read",
       W.zy._captureGeneration > g0 and #W.zy._readList > 0)
  growthStep()
  T.eq("E2 the new step dropped the read in progress", W.zy._readCtx, nil)
  T.ok("E3 and listed the fields again", #W.zy._readList >= 3)
  local stale = 0
  for _, e in ipairs(W.zy._readList) do if e.generation ~= W.zy._captureGeneration then stale = stale + 1 end end
  T.eq("E3b every listed field carries the generation of the new step (none from the old list)", stale, 0)
  T.ok("E4 and settles", runUntilQuiet())
  T.ok("E6 the shipped limits: a frame reads at most 1024 regions and spends at most 2 ms",
       SHIPPED_CAP <= 1024 and SHIPPED_MS <= 2)
  for _, id in ipairs({ POOR, MEDIUM, GOOD }) do T.ok("E5 field " .. id .. " captured", hasReceipt(id)) end

  -- a job of the old step still queued is replaced when the new step's read of that farmland finishes
  newWorld(); dailyPassDone(); growthStep()
  for _ = 1, 100 do
    W.zy:_advanceReads()
    if #W.zy._queue > 0 then break end
  end
  T.ok("E7 [reached] a job of the first step is waiting in the queue", #W.zy._queue > 0)
  local fid = W.zy._queue[1] and W.zy._queue[1].farmlandId
  local oldJob = W.zy._queue[1]
  growthStep()
  for _ = 1, 100 do
    W.zy:_advanceReads()
    if #W.zy._readList == 0 and W.zy._readCtx == nil then break end
  end
  local perFarmland = {}
  for _, q in ipairs(W.zy._queue) do perFarmland[q.farmlandId] = (perFarmland[q.farmlandId] or 0) + 1 end
  T.eq("E8 the farmland of the old job has exactly one job queued", perFarmland[fid], 1)
  local still = false
  for _, q in ipairs(W.zy._queue) do if q == oldJob then still = true end end
  T.ok("E9 and it is the new step's job, not the old one", not still)
  ZoneYield.READ_MAX_PER_UPDATE = realCap
end)

-- =====================================================================
-- F. Edges
-- =====================================================================
group("F", function()
  newWorld({ client = true })
  growthStep()
  T.eq("F1 a client lists no read", #W.zy._readList, 0)
  T.eq("F2 a client queues nothing", #W.zy._queue, 0)
  newWorld(); growthStep(true)
  T.eq("F3 an undrained step lists no read", #W.zy._readList, 0)
  newWorld(); dailyPassDone(); growthStep()
  T.ok("F4 [reached] fields wait for a read", #W.zy._readList >= 3)
  T.eq("F5 a zero budget reads nothing", (W.zy:advanceJobs(0)), 0)
  T.ok("F6 and leaves the read list alone", #W.zy._readList >= 3)
  W.zy:delete()
  T.eq("F7 delete clears the read list", #W.zy._readList, 0)
  T.eq("F8 delete clears the read in progress", W.zy._readCtx, nil)
  newWorld(); dailyPassDone(); growthStep()
  local xml = {}
  W.zy:saveToXMLFile(xml, "z")
  W.zy:loadFromXMLFile(xml, "z")
  T.eq("F9 a reload keeps no read list", #W.zy._readList, 0)
  newWorld({ noViability = true }); growthStep()
  T.ok("F10 with no plan source the capture is wanted and nothing is read", (W.zy._wanted or {})[POOR] ~= nil and #W.zy._readList == 0)
  -- a read that raises does not raise out of the pump and leaves no stuck state
  newWorld(); dailyPassDone(); growthStep()
  local realSlice = W.zy._readSlice
  W.zy._readSlice = function() error("boom") end
  local okPump = pcall(function() W.zy:advanceJobs(ZoneYield.JOB_OPS_PER_UPDATE) end)
  W.zy._readSlice = realSlice
  T.ok("F12 a read that raises does not raise out of advanceJobs", okPump)
  T.ok("F13 and the read stage is left empty", #W.zy._readList == 0 and W.zy._readCtx == nil and next(W.zy._readSet) == nil)
  newWorld(); dailyPassDone(); growthStep()
  W.zy:_advanceReads(); W.zy:_advanceReads()
  W.zy._readList[#W.zy._readList + 1] = { farmlandId = POOR, generation = 0, variationScale = 1 }
  W.zy._readSet[POOR] = true
  W.zy:_enqueueRead(POOR, 0, 1)
  local c = 0
  for _, e in ipairs(W.zy._readList) do if e.farmlandId == POOR then c = c + 1 end end
  T.ok("F11 a farmland already in the read stage is not listed twice (" .. c .. ")", c <= 1)
end)

-- =====================================================================
-- H. A harvest between the step and the read behaves as on development
-- =====================================================================
local function statuses(id)
  local out = {}
  for _, r in pairs(W.zy._receipts) do if r.farmlandId == id then out[#out + 1] = r.status end end
  return out
end
group("H", function()
  newWorld(); dailyPassDone(); growthStep(); runUntilQuiet()
  T.eq("H0 [reached] after the first capture the poor field forecasts its limited 70", forecast(POOR), 70)
  growthStep()                       -- the second step: no frame has run, no read has started
  for _, id in ipairs({ POOR, MEDIUM, GOOD }) do
    local st = statuses(id)
    local allPending = #st > 0
    for _, v in ipairs(st) do if v ~= ZoneYield.STATUS_PENDING then allPending = false end end
    T.ok("H1 field " .. id .. ": every receipt is PENDING at the step, before any read (" .. table.concat(st, ",") .. ")", allPending)
  end
  local applied = cutArea(POOR)
  print("recorded harvest-between " .. tostring(applied))
  T.ok("H2 a harvest between the step and the read does not apply last step's capture (" .. tostring(applied) .. ")", near(applied, HARVEST_BETWEEN))
  -- a field cut before the step keeps its old receipt (nothing standing is observed)
  newWorld(); dailyPassDone(); growthStep(); runUntilQuiet()
  local gen = nil
  for _, r in pairs(W.zy._receipts) do if r.farmlandId == MEDIUM then gen = r.captureGeneration end end
  WORLD.fields[MEDIUM].standing = 0
  growthStep()
  runUntilQuiet()
  local st = statuses(MEDIUM)
  T.ok("H3 [reached] the cut field has a receipt", #st > 0)
  local readyOld = #st > 0
  for _, r in pairs(W.zy._receipts) do
    if r.farmlandId == MEDIUM and not (r.status == ZoneYield.STATUS_READY and r.captureGeneration == gen) then readyOld = false end
  end
  T.ok("H4 the cut field's receipt is READY with the old generation, as on development (the read observed nothing)", readyOld)
  -- the old status is also kept when a read is cancelled and the step repeats
  newWorld(); dailyPassDone(); growthStep(); runUntilQuiet()
  WORLD.fields[MEDIUM].standing = 0
  growthStep(); growthStep()
  runUntilQuiet()
  local readyOld2 = true
  for _, r in pairs(W.zy._receipts) do
    if r.farmlandId == MEDIUM and r.status ~= ZoneYield.STATUS_READY then readyOld2 = false end
  end
  T.ok("H5 two steps in a row keep the cut field's original status", readyOld2)
  -- an older job of the farmland still queued at the step is dropped at once
  newWorld(); dailyPassDone(); growthStep()
  for _ = 1, 100 do W.zy:_advanceReads(); if #W.zy._queue > 0 then break end end
  local fid = W.zy._queue[1] and W.zy._queue[1].farmlandId
  growthStep()
  local left = 0
  for _, q in ipairs(W.zy._queue) do if q.farmlandId == fid then left = left + 1 end end
  T.eq("H6 the step drops the farmland's older queued job (as the step that read at once did)", left, 0)

  -- a farmland that leaves the read stage with nothing to capture gets its old receipt status back
  newWorld(); dailyPassDone()
  local key = "bare-receipt"
  W.zy._receipts[key] = { farmlandId = BARE, sourcePolygonFingerprint = "x", fruitTypeIndex = WHEAT, status = ZoneYield.STATUS_READY, captureGeneration = 3 }
  W.zy:_enqueueRead(BARE, 0, 1, { key })
  T.eq("H7 [reached] the listing marked the receipt PENDING", W.zy._receipts[key].status, ZoneYield.STATUS_PENDING)
  local realPlan = W.manager.getGrowthEligibleRegionPlan
  W.manager.getGrowthEligibleRegionPlan = function(self, id)
    if id == BARE then return { regionCount = 0 } end
    return realPlan(self, id)
  end
  W.zy:_advanceReads()
  W.manager.getGrowthEligibleRegionPlan = realPlan
  T.eq("H8 a farmland with no crop at its read gets its receipt back as READY", W.zy._receipts[key].status, ZoneYield.STATUS_READY)
  T.eq("H9 and the remembered status is gone", W.zy._preStatus[BARE], nil)
  -- a farmland an earlier step listed and a new step does not list gets its receipts back
  W.zy._receipts[key] = { farmlandId = 9999, sourcePolygonFingerprint = "x", fruitTypeIndex = WHEAT, status = ZoneYield.STATUS_PENDING }
  W.zy._preStatus[9999] = { [key] = ZoneYield.STATUS_READY }
  growthStep()
  T.eq("H10 a farmland the new step does not list gets its receipt back as READY", W.zy._receipts[key].status, ZoneYield.STATUS_READY)
end)
