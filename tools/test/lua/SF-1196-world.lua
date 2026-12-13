-- SF-1196-world.lua
--
-- Shared fixture for the #1196 benches (the crop target table and the yield rule
-- that reads it). Not a test file: a bench loads it first with --!load.
--
-- What is modelled, and from where:
--   * Fruit descriptors: index, name and a state layout. Growing states 1 .. H-1,
--     harvest ready H, withered H+1, cut H+2. getIsCut and getIsWithered answer from
--     those flags, as FruitTypeDesc does (FruitTypeDesc.lua, the state tests). The
--     state numbers are synthetic; only the names and the cut and withered flags
--     matter to the code under test.
--   * g_fruitTypeManager:getFruitTypeByIndex returns indexToFruitType[index], nil for
--     an unknown index (FruitTypeManager.lua :660-662 in the LUADOC).
--   * FieldState.new():update(x, z) fills fruitTypeIndex and growthState from the
--     ground, as getFieldInfo reads the field centre (Field.posX / posZ). Bare ground
--     is FruitType.UNKNOWN (0), state 0.
--   * g_fieldManager.fields: one engine field per farmland, with its label point;
--     farmlandIdFieldMapping maps the farmland id to it (TargetApplication's read).

SF1196 = {}

FruitType = FruitType or {}
FruitType.UNKNOWN = 0

local Desc = {}
Desc.__index = Desc
function Desc:getIsCut(state) return self.cutStates[state] == true end
function Desc:getIsWithered(state) return self.witheredStates[state] == true end
function Desc:getIsGrowing(state) return state > 0 and state < self.minHarvestingGrowthState end

local function desc(index, name, h)
  return setmetatable({
    index = index, name = name,
    minHarvestingGrowthState = h, maxHarvestingGrowthState = h,
    witheredState = h + 1, cutState = h + 2,
    witheredStates = { [h + 1] = true }, cutStates = { [h + 2] = true },
  }, Desc)
end

SF1196.FRUITS = {
  { "WHEAT", 8 }, { "BARLEY", 8 }, { "MAIZE", 8 }, { "CANOLA", 8 }, { "SOYBEAN", 7 },
  { "SUNFLOWER", 8 }, { "POTATO", 6 }, { "SUGARBEET", 6 }, { "OAT", 8 }, { "RYE", 8 },
  { "TRITICALE", 8 }, { "SORGHUM", 8 }, { "PEA", 5 }, { "GREENBEAN", 6 }, { "CARROT", 6 },
  { "GRASS", 4 }, { "CLOVER", 4 }, { "ALFALFA", 4 },
}
SF1196.DESCS = {}
SF1196.IDX = {}
for i, f in ipairs(SF1196.FRUITS) do
  local index = i + 1
  SF1196.DESCS[index] = desc(index, f[1], f[2])
  SF1196.IDX[f[1]] = index
end
--- A growing state of a fruit (state 2), its harvest-ready, withered and cut states.
function SF1196.growing(name) return 2 end
function SF1196.ready(name) return SF1196.DESCS[SF1196.IDX[name]].minHarvestingGrowthState end
function SF1196.withered(name) return SF1196.DESCS[SF1196.IDX[name]].witheredState end
function SF1196.cut(name) return SF1196.DESCS[SF1196.IDX[name]].cutState end

local byName = {}
for _, d in pairs(SF1196.DESCS) do byName[d.name] = d end

g_fruitTypeManager = {
  indexToFruitType = SF1196.DESCS,
  getFruitTypeByIndex = function(self, index) return self.indexToFruitType[index] end,
  getFruitTypeByName = function(_self, name)
    if name == nil then return nil end
    return byName[string.upper(name)]
  end,
  getFillTypeIndexByName = function() return nil end,
}

-- The ground: a list of rectangles { x0, x1, z0, z1, fruit, state }; the first match
-- wins. Anything else is bare.
SF1196.ground = {}
function SF1196.setGround(rects) SF1196.ground = rects or {} end
function SF1196.cellAt(x, z)
  for _, r in ipairs(SF1196.ground) do
    if x >= r.x0 and x < r.x1 and z >= r.z0 and z < r.z1 then return r.fruit, r.state end
  end
  return FruitType.UNKNOWN, 0
end
--- One fruit over the whole of field `id`'s square (fields sit at x = id * 100).
function SF1196.plant(id, name, state)
  local rects = {}
  for _, r in ipairs(SF1196.ground) do
    if not (r.x0 == id * 100) then rects[#rects + 1] = r end
  end
  if name ~= nil then
    rects[#rects + 1] = { x0 = id * 100, x1 = id * 100 + 100, z0 = 0, z1 = 100,
                          fruit = SF1196.IDX[name], state = state }
  end
  SF1196.ground = rects
end

FSDensityMapUtil = FSDensityMapUtil or {}
FSDensityMapUtil.getFruitTypeIndexAtWorldPos = function(x, z) return SF1196.cellAt(x, z) end

FieldState = {}
local FieldState_mt = { __index = FieldState }
function FieldState.new()
  return setmetatable({ fruitTypeIndex = FruitType.UNKNOWN, growthState = 0 }, FieldState_mt)
end
function FieldState:update(x, z)
  local f, s = SF1196.cellAt(x, z)
  self.fruitTypeIndex = f
  self.growthState = s
end

--- Engine fields 1 .. n, one per farmland, each a 100 m square at x = id * 100, its
--- label at the centre.
function SF1196.setFields(n)
  g_fieldManager = g_fieldManager or {}
  g_fieldManager.fields = {}
  g_fieldManager.farmlandIdFieldMapping = {}
  for id = 1, n do
    local f = { farmland = { id = id }, posX = id * 100 + 50, posZ = 50 }
    g_fieldManager.fields[#g_fieldManager.fields + 1] = f
    g_fieldManager.farmlandIdFieldMapping[id] = f
  end
end

--- A soil system with only the nutrient term switched on, so the N/P/K rule is the
--- only crop-dependent term in the yield modifier.
function SF1196.newSys(fields)
  return setmetatable({
    settings = {
      enabled = true, nutrientCycles = true,
      weedPressure = false, pestPressure = false, diseasePressure = false, compactionEnabled = false,
    },
    fieldData = fields or {},
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
    harvestListeners = {},
  }, { __index = SoilFertilitySystem })
end

function SF1196.field(n, p, k, over)
  local f = { nitrogen = n, phosphorus = p, potassium = k, organicMatter = 4.0, pH = 6.8,
              fieldArea = 2.0, lastHarvest = 0, compaction = 0, weedPressure = 0, nutrientBuffer = {} }
  for key, v in pairs(over or {}) do f[key] = v end
  return f
end

-- GUI base classes some screens declare at load (Class(X, Base)); nothing here runs them.
ScreenElement = ScreenElement or { new = function(_t, mt) return setmetatable({}, mt) end }
TabbedMenuFrameElement = TabbedMenuFrameElement or {}

-- A text widget that records what it was given.
function SF1196.widget(name)
  local w = { name = name }
  function w:setText(t) self.text = t end
  function w:setTextColor(r, g, b, a) self.color = { r, g, b, a } end
  function w:setVisible(v) self.visible = v end
  function w:getText() return self.text end
  return w
end

function SF1196.group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end
