-- SF-1192-legume_world.lua
--
-- Shared fixture for the #1192 benches (soybean and pea are not limited by soil N).
-- Not a test file: a bench loads it first with --!load.
--
-- What is modelled, and from where:
--   * Fruit descriptors. Index, name and the state layout of the base game's
--     foliage files as the spec records them (SF-83 parent, D-stand): soybean
--     1 invisible (sown, not up), 2..6 growing (6 forage ready), 7 harvest ready,
--     8 dead (withered), 9 harvested (cut); pea 1 invisible, 2..4 growing,
--     5 harvest ready, 6 dead, 7 harvested. A soybean state 10 "tireTracks" with
--     isCut false copies the SalemSD map (maps/foliage/soybean/soybean.xml:162).
--     getIsCut / getIsWithered answer from those flags, as FruitTypeDesc does.
--     Wheat, green bean, field beans and clover carry the same shape, with
--     synthetic state numbers; only their names matter to the rule under test.
--   * g_fruitTypeManager:getFruitTypeByIndex returns indexToFruitType[index], nil for
--     an unknown index (FruitTypeManager.lua :660-662 in the LUADOC).
--   * FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z) returns
--     (fruitTypeIndex, growthState), the pair ZoneYield:_readCellState documents.
--     Bare ground returns FruitType.UNKNOWN (0) and state 0. The engine's own
--     answer for bare ground is not documented in the LUADOC; every reader under
--     test treats nil and an index with no descriptor the same way, and the
--     benches also try nil.
--   * FieldState.new():update(x, z) fills fruitTypeIndex and growthState from the
--     same ground, as getFieldInfo reads the field centre (Field.posX / posZ).

SF1192 = {}

FruitType = FruitType or {}
FruitType.UNKNOWN = 0

local Desc = {}
Desc.__index = Desc
function Desc:getIsCut(state) return self.cutStates[state] == true end
function Desc:getIsWithered(state) return self.witheredStates[state] == true end

local function desc(t) return setmetatable(t, Desc) end

SF1192.WHEAT     = 2
SF1192.SOYBEAN   = 3
SF1192.PEA       = 4
SF1192.GREENBEAN = 5
SF1192.PEAS      = 6   -- a map or mod fruit type named "peas"
SF1192.BEANS     = 7
SF1192.CLOVER    = 8

SF1192.DESCS = {
  [SF1192.WHEAT]     = desc{ index = 2, name = "WHEAT", minHarvestingGrowthState = 8, maxHarvestingGrowthState = 8,
                             cutState = 10, cutStates = { [10] = true }, witheredStates = { [9] = true } },
  [SF1192.SOYBEAN]   = desc{ index = 3, name = "SOYBEAN", minHarvestingGrowthState = 7, maxHarvestingGrowthState = 7,
                             cutState = 9, cutStates = { [9] = true }, witheredStates = { [8] = true } },
  [SF1192.PEA]       = desc{ index = 4, name = "PEA", minHarvestingGrowthState = 5, maxHarvestingGrowthState = 5,
                             cutState = 7, cutStates = { [7] = true }, witheredStates = { [6] = true } },
  [SF1192.GREENBEAN] = desc{ index = 5, name = "GREENBEAN", minHarvestingGrowthState = 6, maxHarvestingGrowthState = 6,
                             cutState = 8, cutStates = { [8] = true }, witheredStates = { [7] = true } },
  [SF1192.PEAS]      = desc{ index = 6, name = "PEAS", minHarvestingGrowthState = 5, maxHarvestingGrowthState = 5,
                             cutState = 7, cutStates = { [7] = true }, witheredStates = { [6] = true } },
  [SF1192.BEANS]     = desc{ index = 7, name = "BEANS", minHarvestingGrowthState = 6, maxHarvestingGrowthState = 6,
                             cutState = 8, cutStates = { [8] = true }, witheredStates = { [7] = true } },
  [SF1192.CLOVER]    = desc{ index = 8, name = "CLOVER", minHarvestingGrowthState = 4, maxHarvestingGrowthState = 4,
                             cutState = 6, cutStates = { [6] = true }, witheredStates = {} },
}

local byName = {}
for _, d in pairs(SF1192.DESCS) do byName[d.name] = d end

g_fruitTypeManager = {
  indexToFruitType = SF1192.DESCS,
  getFruitTypeByIndex = function(self, index) return self.indexToFruitType[index] end,
  getFruitTypeByName = function(_self, name)
    if name == nil then return nil end
    return byName[string.upper(name)]
  end,
  getFillTypeIndexByName = function() return nil end,
}

-- The ground: a list of rectangles { x0, x1, z0, z1, fruit, state }; the first match
-- wins. Anything else is bare.
SF1192.ground = {}
function SF1192.setGround(rects) SF1192.ground = rects or {} end
function SF1192.cellAt(x, z)
  for _, r in ipairs(SF1192.ground) do
    if x >= r.x0 and x < r.x1 and z >= r.z0 and z < r.z1 then return r.fruit, r.state end
  end
  return FruitType.UNKNOWN, 0
end

FSDensityMapUtil = FSDensityMapUtil or {}
FSDensityMapUtil.getFruitTypeIndexAtWorldPos = function(x, z)
  if SF1192.bareReturnsNil then
    local f, s = SF1192.cellAt(x, z)
    if f == FruitType.UNKNOWN then return nil, nil end
    return f, s
  end
  return SF1192.cellAt(x, z)
end

FieldState = {}
local FieldState_mt = { __index = FieldState }
function FieldState.new()
  return setmetatable({ fruitTypeIndex = FruitType.UNKNOWN, growthState = 0 }, FieldState_mt)
end
function FieldState:update(x, z)
  local f, s = SF1192.cellAt(x, z)
  self.fruitTypeIndex = f
  self.growthState = s
end

-- One engine field per farmland, its label (posX, posZ) at the given point.
function SF1192.setFields(list)
  g_fieldManager = g_fieldManager or {}
  g_fieldManager.fields = {}
  for _, f in ipairs(list) do
    g_fieldManager.fields[#g_fieldManager.fields + 1] = { farmland = { id = f.id }, posX = f.x, posZ = f.z }
  end
end

-- A soil system with only the nutrient term switched on, so the N/P/K rule is the
-- only crop-dependent term in the yield modifier.
function SF1192.newSys(fields)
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

function SF1192.field(n, p, k, over)
  local f = { nitrogen = n, phosphorus = p, potassium = k, organicMatter = 4.0, pH = 6.8,
              fieldArea = 2.0, lastHarvest = 0, compaction = 0, weedPressure = 0, nutrientBuffer = {} }
  for key, v in pairs(over or {}) do f[key] = v end
  return f
end

function SF1192.group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- GUI base classes some screens declare at load (Class(X, Base)); nothing here runs them.
ScreenElement = ScreenElement or { new = function(_t, mt) return setmetatable({}, mt) end }
TabbedMenuFrameElement = TabbedMenuFrameElement or {}
-- SoilPDAScreen appends to three mission functions at load. Utils.appendedFunction
-- calls the old function, then the new one, with the same arguments.
Utils = Utils or {}
Utils.appendedFunction = Utils.appendedFunction or function(old, new)
  return function(...) if old then old(...) end return new(...) end
end
Mission00 = Mission00 or {}
FSBaseMission = FSBaseMission or {}

-- A text widget that records what it was given.
function SF1192.widget(name)
  local w = { name = name }
  function w:setText(t) self.text = t end
  function w:setTextColor(r, g, b, a) self.color = { r, g, b, a } end
  function w:setVisible(v) self.visible = v end
  function w:getText() return self.text end
  return w
end

-- =====================================================================
-- Assumption T: where the nutrient yield loss starts (the threshold)
-- =====================================================================
-- The yield rule takes each nutrient's deficit below a threshold, as a fraction of
-- that threshold. Two versions of the threshold can be in the code under test:
--   T50   development: YIELD_SENSITIVITY.OPTIMAL_THRESHOLD (50) for N, P and K of
--         every crop.
--   TCROP #1209 (#1196, open when this was written): each crop's own threshold,
--         read through SoilFertilitySystem.yieldThresholds(crop); with a tier
--         override (the mower's forage path) the threshold stays 50.
-- The #1192 rule does not depend on which one is in the code: the N deficit of
-- soybean and pea counts as 0, and P and K count against whatever threshold the
-- crop has. So these benches read the threshold from the code (below) and compute
-- each expected value from it. Fixed numbers from the spec's table (worked out
-- with 50) are checked only when every threshold they use is 50 (SF1192.isT50).
-- Call after SoilFertilitySystem is loaded.
function SF1192.yieldThresholds(crop, tierOverride)
  local ys = SoilConstants.YIELD_SENSITIVITY
  if type(SoilFertilitySystem) == "table" and type(SoilFertilitySystem.yieldThresholds) == "function" then
    local th = SoilFertilitySystem.yieldThresholds(tierOverride == nil and crop or nil)
    return { N = th.N, P = th.P, K = th.K }
  end
  local t = ys.OPTIMAL_THRESHOLD
  return { N = t, P = t, K = t }
end

--- True when every threshold of this crop is 50 (assumption T50 holds for it).
function SF1192.isT50(crop, tierOverride)
  local th = SF1192.yieldThresholds(crop, tierOverride)
  return th.N == 50 and th.P == 50 and th.K == 50
end

--- The rule by hand: the deficit of each nutrient below the crop's threshold, as a
--- fraction of it; the average of the three; times the tier's scale; capped at
--- MAX_PENALTY. nCounts = false gives the #1192 rule (N deficit 0). `mode` = "pk"
--- gives decision 3 as first written (average over P and K only), for contrast.
--- The tier is the one the code reports for the crop (the tier lookup is not part
--- of #1192; #1209 changes it for a crop with no tier of its own).
function SF1192.ruleByHand(crop, n, p, k, nCounts, tierOverride, mode)
  local ys = SoilConstants.YIELD_SENSITIVITY
  local th = SF1192.yieldThresholds(crop, tierOverride)
  local _, tier = SF1192.newSys():_nutrientPenalty(crop, n, p, k, tierOverride)
  local scale = ys.TIERS[tier].scale
  local function d(v, t) return math.max(0, t - v) / t end
  if mode == "pk" then
    return math.min(ys.MAX_PENALTY, (d(p, th.P) + d(k, th.K)) / 2 * scale)
  end
  local nd = nCounts and d(n, th.N) or 0
  return math.min(ys.MAX_PENALTY, (nd + d(p, th.P) + d(k, th.K)) / 3 * scale)
end
