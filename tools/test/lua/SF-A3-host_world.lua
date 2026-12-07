-- SF-A3-host_world.lua
--
-- The world for the #1210 host step bars (SF-A3-host_step_spec_test.lua and the carry
-- bars that stack on it). Loaded after the src files with --!load; the bars read it
-- through the HW table and call HW.restore() at the end. Its own file so a mutation
-- battery can select a bar alone with --loads, and so other carry bars drive the real
-- _livingHostAt and _hostStep on the same ground.
--
-- What the fixture supplies is what the engine supplies (probe 2026-12-06 on development
-- 9b36da8c, FS25 in game):
--   * fruit types with their own data plane (getDataPlaneInfo), a type filter
--     (getFilter), cutStates, witheredState, wheelDestructionState and
--     minHarvestingGrowthState. Wheat's wheel state IS its cut state (10), as in game;
--   * a pixel map of 2 m pixels: each pixel holds at most one fruit and its growth state,
--     and a raw ground value. MEADOW grows on bare pixels as on the save's fallow fields;
--   * the density-map objects (DensityMapModifier, DensityMapFilter,
--     DensityMapMultiModifier) as a counter over that map: a modifier counts only pixels
--     of its own plane, a type filter only its fruit, a state filter by compare. executeGet
--     returns (sum, pixels that pass, pixels in the area); a multi execute returns nothing
--     and fills the stats table per get since resetStats; the polygon's points bound the
--     pixels and the clip region bounds a slice;
--   * the ground map (FieldDensityMap.GROUND_TYPE) with RAW values that differ from the
--     FieldGroundType numbers (getFieldGroundValue), as the probe found;
--   * engine fields with a density-map polygon and polygon nodes inside farmlands that
--     can be larger than the field, and FieldState at a point: farmlandId from the
--     farmland, groundType NONE off the field, the pixel's fruit and state.
--
-- Helpers:
--   HW.reset()                                clear fields, farmlands and pixels
--   HW.farmland(id, x0, z0, w, h)            a farmland rectangle
--   HW.field(farmlandId, x0, z0, w, h)       an engine field (rectangle) on that farmland
--   HW.paint(farmlandId, crop, state, frac, opts)  crop over the first `frac` of the
--                                             field pixels in row order (crop nil = bare);
--                                             opts.from (0..1) starts later; opts.field = n
--   HW.system(fields)                         a SoilFertilitySystem with fieldData = fields
--   HW.pumpReads(sys, max)                    run _hostReadTick until no read is queued
--   HW.runDay(sys, day, opts)                 updateDailySoil(1) then update() frames until
--                                             the batch drains and the reads finish
--   HW.stats                                  frames, executes, pixels seen

HW = {}

local saved = {
  g_server = g_server, g_fieldManager = g_fieldManager, g_fruitTypeManager = g_fruitTypeManager,
  g_farmlandManager = g_farmlandManager, g_terrainNode = g_terrainNode, FieldState = FieldState,
  FruitType = FruitType, FieldGroundType = FieldGroundType, FieldDensityMap = FieldDensityMap,
  DensityMapModifier = DensityMapModifier, DensityMapFilter = DensityMapFilter,
  DensityMapMultiModifier = DensityMapMultiModifier, DensityValueCompareType = DensityValueCompareType,
  getWorldTranslation = getWorldTranslation, environment = g_currentMission.environment,
  fieldGroundSystem = g_currentMission.fieldGroundSystem, g_SoilFertilityManager = g_SoilFertilityManager,
}

function HW.restore()
  for k, v in pairs(saved) do
    if k == "environment" then g_currentMission.environment = v
    elseif k == "fieldGroundSystem" then g_currentMission.fieldGroundSystem = v
    else _G[k] = v end
  end
end

g_SoilFertilityManager = nil
g_terrainNode = 1
FruitType = FruitType or {}
FruitType.UNKNOWN = FruitType.UNKNOWN or 0
g_currentMission.environment = { currentDay = 100, currentMonotonicDay = 100, currentSeason = 1, daysPerPeriod = 1 }

-- ── Fruit types ──────────────────────────────────────────────────────────────
local function set(t) local s = {}; for _, v in ipairs(t) do s[v] = true end; return s end
HW.FRUITS = {}
HW.BY_INDEX = {}
--- Add a fruit type (a bar may add its own: HW.addFruit(index, NAME, plane, cutStates,
--- witheredState, wheelState, minHarvestingGrowthState)). Call before the first read.
function HW.addFruit(index, name, plane, cut, withered, wheel, minHarvest)
  local d = { index = index, name = name, terrainDataPlaneId = plane, startStateChannel = 0,
              numStateChannels = 4, cutStates = set(cut), witheredState = withered,
              wheelDestructionState = wheel, minHarvestingGrowthState = minHarvest }
  function d:getDataPlaneInfo() return self.terrainDataPlaneId, self.startStateChannel, self.numStateChannels end
  function d:getFilter()
    self._filter = self._filter or { kind = "type", fruit = self.name }
    return self._filter
  end
  HW.FRUITS[name] = d
  HW.BY_INDEX[index] = d
  return d
end
local fruit = HW.addFruit
fruit(2,  "WHEAT",         101, { 10 },    9,   10, 8)   -- wheel state 10 = cut state 10 (probe P1)
fruit(3,  "BARLEY",        102, { 10 },    9,   10, 8)
fruit(4,  "CANOLA",        103, { 10 },    9,   10, 8)
fruit(5,  "MAIZE",         104, { 9, 10 }, 8,   nil, 7)
fruit(6,  "SOYBEAN",       105, { 10 },    9,   10, 8)
fruit(7,  "SORGHUM",       106, { 9, 10 }, 8,   nil, 7)
fruit(8,  "GRASS",         107, { 5 },     nil, nil, 3)  -- perennial forage: mown is living
fruit(9,  "MEADOW",        108, { },       4,   nil, 3)  -- fallow foliage: state 4 withered
fruit(10, "OILSEEDRADISH", 109, { },       nil, nil, 2)
fruit(11, "POTATO",        110, { 10 },    9,   nil, 7)
fruit(12, "OAT",           111, { 10 },    9,   10,  8)
g_fruitTypeManager = {
  getFruitTypes = function() local l = {}; for i, d in pairs(HW.BY_INDEX) do l[#l + 1] = d end; return l end,
  getFruitTypeByIndex = function(_, i) return HW.BY_INDEX[i] end,
  getFruitTypeByName = function(_, n) return HW.FRUITS[n] end,
}

-- ── Ground types: enum numbers and RAW map values differ (probe) ────────────
FieldGroundType = { NONE = 0, STUBBLE_TILLAGE = 1, CULTIVATED = 2, SEEDBED = 3, PLOWED = 4,
                    SOWN = 7, HARVEST_READY = 13, HARVEST_READY_OTHER = 14, GRASS = 15, GRASS_CUT = 16 }
local GROUND_RAW = { [0] = 0, [1] = 1, [2] = 2, [3] = 3, [4] = 4, [7] = 7, [13] = 12, [14] = 13, [15] = 14, [16] = 15 }
FieldDensityMap = { GROUND_TYPE = 1, STUBBLE_SHRED_LEVEL = 2 }
local GROUND_PLANE = 900
g_currentMission.fieldGroundSystem = {
  getDensityMapData = function(_, which)
    if which == FieldDensityMap.GROUND_TYPE then return GROUND_PLANE, 0, 4 end
    return nil
  end,
  getFieldGroundValue = function(_, t) return GROUND_RAW[t] end,
}

-- ── The pixel map ────────────────────────────────────────────────────────────
local PX = 2
HW.PX = PX
local PIX = {}          -- PIX[i][j] = { fruit = name|nil, state = n, ground = enum }
HW.PIX = PIX
local function pixel(i, j)
  PIX[i] = PIX[i] or {}
  local p = PIX[i][j]
  if p == nil then p = { fruit = nil, state = 0, ground = FieldGroundType.NONE }; PIX[i][j] = p end
  return p
end
HW.pixelAt = function(x, z) return pixel(math.floor(x / PX), math.floor(z / PX)) end

HW.stats = { executes = 0, pixels = 0 }

local function inRect(x, z, r) return x >= r.x0 and x < r.x0 + r.w and z >= r.z0 and z < r.z0 + r.h end

-- ── Fields and farmlands ─────────────────────────────────────────────────────
local FARMLANDS = {}
HW.FARMLANDS = FARMLANDS
local NODES = {}        -- node id -> { x, z }
local nextNode = 5000

getWorldTranslation = function(node)
  if type(node) == "table" then return node.x, node.y or 0, node.z end
  local n = NODES[node]
  if n then return n.x, 0, n.z end
  return 0, 0, 0
end

local function polygonOf(rect)
  return {
    rect = rect,
    applyToModifier = function(self, modifier)
      modifier:clearPolygonPoints()
      for _, p in ipairs({ { rect.x0, rect.z0 }, { rect.x0 + rect.w, rect.z0 },
                           { rect.x0 + rect.w, rect.z0 + rect.h }, { rect.x0, rect.z0 + rect.h } }) do
        modifier:addPolygonPointWorldCoords(p[1], p[2])
      end
    end,
  }
end

function HW.reset()
  for k in pairs(PIX) do PIX[k] = nil end
  for k in pairs(FARMLANDS) do FARMLANDS[k] = nil end
  g_fieldManager = { fields = {} }
  g_farmlandManager = {
    getFarmlandById = function(_, id) local f = FARMLANDS[id]; return f and { id = id, areaInHa = f.w * f.h / 10000 } end,
    getFarmlandOwner = function() return 1 end,
  }
end

function HW.farmland(id, x0, z0, w, h)
  FARMLANDS[id] = { id = id, x0 = x0, z0 = z0, w = w, h = h }
end

--- Polygon nodes for a rectangle (an engine field's polygonPoints). A bar can give a
--- field nodes whose bounding box is larger than its ground, as a concave field has.
function HW.nodesFor(x0, z0, w, h)
  local nodes = {}
  for _, p in ipairs({ { x0, z0 }, { x0 + w, z0 }, { x0 + w, z0 + h }, { x0, z0 + h } }) do
    nextNode = nextNode + 1
    NODES[nextNode] = { x = p[1], z = p[2] }
    nodes[#nodes + 1] = nextNode
  end
  return nodes
end

--- An engine field: a rectangle on a farmland. Its pixels get field ground (cultivated).
function HW.field(farmlandId, x0, z0, w, h)
  local rect = { x0 = x0, z0 = z0, w = w, h = h }
  local nodes = {}
  for _, p in ipairs({ { x0, z0 }, { x0 + w, z0 }, { x0 + w, z0 + h }, { x0, z0 + h } }) do
    nextNode = nextNode + 1
    NODES[nextNode] = { x = p[1], z = p[2] }
    nodes[#nodes + 1] = nextNode
  end
  local f = { farmland = { id = farmlandId }, posX = x0 + w / 2, posZ = z0 + h / 2, areaHa = w * h / 10000,
              rect = rect, polygonPoints = nodes, _poly = polygonOf(rect) }
  function f:getDensityMapPolygon() return self._poly end
  table.insert(g_fieldManager.fields, f)
  for i = math.floor(x0 / PX), math.floor((x0 + w) / PX) - 1 do
    for j = math.floor(z0 / PX), math.floor((z0 + h) / PX) - 1 do
      pixel(i, j).ground = FieldGroundType.CULTIVATED
    end
  end
  return f
end

local function fieldsOf(farmlandId)
  local out = {}
  for _, f in ipairs(g_fieldManager.fields) do
    if f.farmland.id == farmlandId then out[#out + 1] = f end
  end
  return out
end

--- Paint a crop and state over a share of a farmland's field pixels, in row order (by x,
--- then z). crop nil makes the pixels bare. opts.from (0..1) starts at that share;
--- opts.field picks the n-th field of the farmland (default: every field).
function HW.paint(farmlandId, crop, state, frac, opts)
  opts = opts or {}
  local list = fieldsOf(farmlandId)
  if opts.field then list = { list[opts.field] } end
  for _, f in ipairs(list) do
    local r = f.rect
    local cols = {}
    for i = math.floor(r.x0 / PX), math.floor((r.x0 + r.w) / PX) - 1 do
      for j = math.floor(r.z0 / PX), math.floor((r.z0 + r.h) / PX) - 1 do
        cols[#cols + 1] = { i, j }
      end
    end
    local n = #cols
    local a = math.floor((opts.from or 0) * n + 0.5)
    local b = math.floor(((opts.from or 0) + (frac or 1)) * n + 0.5)
    for k = a + 1, math.min(b, n) do
      local p = pixel(cols[k][1], cols[k][2])
      p.fruit = crop
      p.state = crop and state or 0
      if opts.ground then p.ground = opts.ground end
    end
  end
end

--- Paint a crop on farmland ground OUTSIDE every field (a point the grid must skip).
function HW.paintOffField(farmlandId, crop, state)
  local fl = FARMLANDS[farmlandId]
  for i = math.floor(fl.x0 / PX), math.floor((fl.x0 + fl.w) / PX) - 1 do
    for j = math.floor(fl.z0 / PX), math.floor((fl.z0 + fl.h) / PX) - 1 do
      local p = pixel(i, j)
      if p.ground == FieldGroundType.NONE then p.fruit = crop; p.state = state end
    end
  end
end

-- ── The density-map objects ─────────────────────────────────────────────────
DensityValueCompareType = { EQUAL = 1, GREATER = 2, BETWEEN = 3 }

DensityMapModifier = {
  new = function(mapId, first, num, terrain)
    assert(terrain == g_terrainNode, "a modifier on the terrain node")
    local m = { mapId = mapId, first = first, num = num, xs = {}, zs = {} }
    function m:clearPolygonPoints() self.xs, self.zs = {}, {} end
    function m:addPolygonPointWorldCoords(x, z) self.xs[#self.xs + 1] = x; self.zs[#self.zs + 1] = z end
    function m:executeGet(f1, f2)
      HW.stats.executes = HW.stats.executes + 1
      local n, total, sum = 0, 0, 0
      HW._eachPixel(self, nil, nil, function(p)
        total = total + 1
        if HW._passes(self, p, f1) and HW._passes(self, p, f2) then
          n = n + 1
          sum = sum + HW._valueOf(self, p)
        end
      end)
      return sum, n, total
    end
    return m
  end,
}

DensityMapFilter = {
  new = function(modifier)
    local f = { kind = "value", modifier = modifier }
    function f:setValueCompareParams(cmp, a, b) self.cmp, self.a, self.b = cmp, a, b end
    return f
  end,
}

function HW._valueOf(modifier, p)
  if modifier.mapId == GROUND_PLANE then return GROUND_RAW[p.ground] or 0 end
  local d = p.fruit and HW.FRUITS[p.fruit]
  if d and d.terrainDataPlaneId == modifier.mapId then return p.state end
  return 0
end

function HW._passes(modifier, p, f)
  if f == nil then return true end
  if f.kind == "type" then
    local d = p.fruit and HW.FRUITS[p.fruit]
    return d ~= nil and p.fruit == f.fruit and d.terrainDataPlaneId == modifier.mapId
  end
  local v = HW._valueOf(f.modifier or modifier, p)
  if f.cmp == DensityValueCompareType.EQUAL then return v == f.a end
  if f.cmp == DensityValueCompareType.GREATER then return v > f.a end
  if f.cmp == DensityValueCompareType.BETWEEN then return v >= f.a and v <= f.b end
  return false
end

function HW._eachPixel(holder, lo, hi, fn)
  if #holder.xs == 0 then return end
  local x0, x1 = math.min(unpack(holder.xs)), math.max(unpack(holder.xs))
  local z0, z1 = math.min(unpack(holder.zs)), math.max(unpack(holder.zs))
  lo, hi = lo or z0, hi or z1
  for i = math.floor(x0 / PX), math.floor(x1 / PX) - 1 do
    local x = i * PX + PX / 2
    for j = math.floor(z0 / PX), math.floor(z1 / PX) - 1 do
      local z = j * PX + PX / 2
      if x >= x0 and x < x1 and z >= z0 and z < z1 and z >= lo and z < hi then
        HW.stats.pixels = HW.stats.pixels + 1
        fn(pixel(i, j))
      end
    end
  end
end

DensityMapMultiModifier = {
  new = function()
    local m = { gets = {}, xs = {}, zs = {}, running = {} }
    function m:addExecuteGet(name, modifier, f1, f2)
      self.gets[#self.gets + 1] = { name = name, modifier = modifier,
        f1 = f1 and { kind = f1.kind, fruit = f1.fruit, cmp = f1.cmp, a = f1.a, b = f1.b, modifier = f1.modifier },
        f2 = f2 and { kind = f2.kind, fruit = f2.fruit, cmp = f2.cmp, a = f2.a, b = f2.b, modifier = f2.modifier } }
    end
    function m:clearPolygonPoints() self.xs, self.zs = {}, {} end
    function m:addPolygonPointWorldCoords(x, z) self.xs[#self.xs + 1] = x; self.zs[#self.zs + 1] = z end
    function m:getPolygonMinMaxZ()
      if #self.zs == 0 then return nil, nil end
      return math.min(unpack(self.zs)), math.max(unpack(self.zs))
    end
    function m:setPolygonClipRegion(lo, hi) self.clipLo, self.clipHi = lo, hi end
    function m:resetStats() self.running = {} end
    function m:execute(_, stats)
      HW.stats.executes = HW.stats.executes + 1
      HW._eachPixel(self, self.clipLo, self.clipHi, function(p)
        for _, g in ipairs(self.gets) do
          if HW._passes(g.modifier, p, g.f1) and HW._passes(g.modifier, p, g.f2) then
            self.running[g.name] = (self.running[g.name] or 0) + 1
          end
        end
      end)
      for name, n in pairs(self.running) do stats[name] = n end
    end
    return m
  end,
}

-- ── FieldState at a point ────────────────────────────────────────────────────
FieldState = {
  new = function()
    local s = {}
    function s:update(x, z)
      self.isValid = true
      self.farmlandId = 0
      for id, fl in pairs(FARMLANDS) do
        if inRect(x, z, fl) then self.farmlandId = id end
      end
      local p = HW.pixelAt(x, z)
      self.groundType = p.ground
      local d = p.fruit and HW.FRUITS[p.fruit]
      self.fruitTypeIndex = d and d.index or FruitType.UNKNOWN
      self.growthState = d and p.state or 0
    end
    return s
  end,
}

-- ── The system ───────────────────────────────────────────────────────────────
function HW.newField(extra)
  local f = { nitrogen = 50, phosphorus = 50, potassium = 50, organicMatter = 3.0, pH = 6.5,
              lastHarvest = 99, fieldArea = 1.0, weedPressure = 0, pestPressure = 0,
              diseasePressure = 0, herbicideDaysLeft = 0, fungicideDaysLeft = 0 }
  for k, v in pairs(extra or {}) do f[k] = v end
  return f
end

function HW.system(fields, settings)
  g_server = { broadcastEvent = function() end }
  local active = {}
  for id in pairs(fields) do active[id] = true end
  local st = { enabled = true, nutrientCycles = true, diseasePressure = true, pestPressure = true,
               weedPressure = false, cropRotation = true, diseaseDifficulty = 2, diseaseMoisture = 2 }
  for k, v in pairs(settings or {}) do st[k] = v end
  return setmetatable({
    fieldData = fields, activeFieldIds = active, _activeListDirty = true,
    settings = st, herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
    lastUpdate = 0, updateInterval = 1e9, harvestListeners = {},
    DAILY_BATCH_SIZE = 25,
  }, { __index = SoilFertilitySystem })
end

function HW.pumpReads(sys, max)
  local n = 0
  max = max or 100000
  while (sys._hostReadActive ~= nil or (sys._hostReadQueue ~= nil and #sys._hostReadQueue > 0)) and n < max do
    sys:_hostReadTick()
    n = n + 1
  end
  return n
end

--- One game day: the real queue step, then update() frames until the batch drains, then
--- frames until no host read is queued or running. opts.monotonic sets the monotonic day
--- (default: day). opts.readsFirst pumps the queued reads before the batch runs.
function HW.runDay(sys, day, opts)
  opts = opts or {}
  local env = g_currentMission.environment
  env.currentDay = day
  env.currentMonotonicDay = opts.monotonic or day
  sys:updateDailySoil(opts.elapsed or 1)
  if opts.readsFirst then HW.pumpReads(sys) end
  local frames = 0
  while sys._pendingDailyUpdate and frames < 100000 do sys:update(16); frames = frames + 1 end
  HW.pumpReads(sys)
  return frames
end

HW.reset()
