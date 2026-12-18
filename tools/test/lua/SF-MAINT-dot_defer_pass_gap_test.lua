-- SF-MAINT-dot_defer_pass_gap_test.lua: the narrow-tool dot defers for as long as a boom pass
-- is open, so a tick is written once.
--
-- THE REPORT. applyFertilizer's narrow-tool dot (N, P, K, OM and pH, one guard for all five)
-- skipped only when a boom paint had happened under 500 ms ago. A boom pass, though, stays open
-- for PositionalPH.PASS_GAP_MS = 1000 ms: the pass writers end it only when the gap is strictly
-- greater. So a boom tick 500 to 1000 ms after the previous one was written by the open pass
-- (or carried by it) AND by the dot: one tick's dose counted twice.
--
-- THE FIX. The dot defers while (now - last boom paint) <= PASS_GAP_MS, the exact comparison the
-- pass writers use to keep a pass open.
--
-- THE BAR. Every tick runs the REAL onFertilizerApplied then the REAL paintBoomStrip, the order
-- the sprayer hook uses. The dot is counted through _addStripBanked (N, P, K, OM), which only the
-- dot calls, and through the pH request the real writer receives (field scope from the
-- application cause for the dot, cells for the pass). The product carries all five layers so one
-- run sees every layer the guard governs. Tick 3 comes a given gap after tick 2.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/hooks/HookManager.lua

local saved = {
  g_server = g_server, g_fillTypeManager = g_fillTypeManager, g_sprayTypeManager = g_sprayTypeManager,
  g_farmlandManager = g_farmlandManager, time = g_currentMission.time, print = print,
}
g_server = true
g_farmlandManager = nil     -- no burn verdict on this path: the burn is not what this bar tests
FillType = FillType or { UNKNOWN = 0 }

local PF = SoilConstants.FERTILIZER_PROFILES

-- ---------------------------------------------------------------------------
-- Fill types. Indices are fixtures; names are shipped profile keys, plus two
-- SYNTHETIC products for group B.
-- ---------------------------------------------------------------------------
local FT, BY_INDEX = {}, {}
local function declare(name, index, massPerLiter)
  FT[name] = { name = name, index = index, massPerLiter = massPerLiter }
  BY_INDEX[index] = FT[name]
end
declare("LIQUIDFERTILIZER", 1, 0.001)
declare("FERTILIZER",       2, 0.001)
declare("LIME",             3, 0.001)
declare("LIQUIDLIME",      10, 0.001)
declare("GYPSUM",          11, 0.0011)
declare("SF79_SYNTH_RAISER",  20, 0.001)   -- SYNTHETIC: raises pH, registered as FERTILIZER
declare("SF79_SYNTH_NOSPRAY", 21, 0.001)   -- SYNTHETIC: raises pH, no spray type at all
g_fillTypeManager = {
  getFillTypeByName      = function(_s, n) return FT[n] end,
  getFillTypeByIndex     = function(_s, i) return BY_INDEX[i] end,
  getFillTypeIndexByName = function(_s, n) return FT[n] and FT[n].index end,
}

-- ---------------------------------------------------------------------------
-- The spray-type manager: the engine's addSprayType rule, verbatim in behaviour.
-- ---------------------------------------------------------------------------
local STM = { sprayTypes = {}, nameToSprayType = {}, fillTypeIndexToSprayType = {}, numSprayTypes = 0 }
function STM:addSprayType(name, litersPerSecond, typeName, sprayGroundType, isBaseType)
  local key = string.upper(name)
  local fillType = g_fillTypeManager:getFillTypeByName(key)
  if fillType == nil then return nil end
  if isBaseType and self.nameToSprayType[key] ~= nil then return nil end
  local st = self.nameToSprayType[key]
  if st == nil then
    self.numSprayTypes = self.numSprayTypes + 1
    st = { name = key, index = self.numSprayTypes, fillType = key, litersPerSecond = litersPerSecond or 0 }
    local t = string.upper(typeName)
    st.isFertilizer = t == "FERTILIZER"
    st.isLime       = t == "LIME"
    st.isHerbicide  = t == "HERBICIDE"
    if not (st.isFertilizer or st.isLime or st.isHerbicide) then return nil end
    table.insert(self.sprayTypes, st)
    self.nameToSprayType[key] = st
    self.fillTypeIndexToSprayType[fillType.index] = st
  end
  st.litersPerSecond = litersPerSecond or st.litersPerSecond or 0
  st.sprayGroundType = sprayGroundType or st.sprayGroundType or 1
  return st
end
function STM:getSprayTypeByName(n) if n == nil then return nil end return self.nameToSprayType[string.upper(n)] end
function STM:getSprayTypeByIndex(i) if i == nil then return nil end return self.sprayTypes[i] end
function STM:getSprayTypeByFillTypeIndex(i) if i == nil then return nil end return self.fillTypeIndexToSprayType[i] end
g_sprayTypeManager = STM

-- The base types the engine supplies (map sprayTypes XML), through the same rule.
STM:addSprayType("LIQUIDFERTILIZER", 0.0081, "FERTILIZER", 2, true)
STM:addSprayType("FERTILIZER",       0.0060, "FERTILIZER", 3, true)
STM:addSprayType("LIME",             0.0040, "LIME",       4, true)

-- The mod's OWN registration registers LIQUIDLIME and GYPSUM.
local hm = HookManager.new()
local regOk, regErr = pcall(HookManager.registerCustomSprayTypes, hm)
T.ok("TL R0: the mod's own registerCustomSprayTypes ran (" .. tostring(regErr) .. ")", regOk)
local llST = STM:getSprayTypeByFillTypeIndex(FT.LIQUIDLIME.index)
local gyST = STM:getSprayTypeByFillTypeIndex(FT.GYPSUM.index)
T.ok("TL R1: LIQUIDLIME's spray type was created by that registration", llST ~= nil and llST.name == "LIQUIDLIME")
T.ok("TL R2: GYPSUM's spray type was created by that registration", gyST ~= nil and gyST.name == "GYPSUM")

-- Group B's synthetic spray type goes through the same engine rule, as FERTILIZER.
PF.SF79_SYNTH_RAISER  = { pH = 0.20 }
PF.SF79_SYNTH_NOSPRAY = { pH = 0.20 }
STM:addSprayType("SF79_SYNTH_RAISER", 0.005, "FERTILIZER", 3, false)

-- ---------------------------------------------------------------------------
-- The native map: a recorder. Every pH write the real writer asks for is kept,
-- with its geometry, so group C can compare two writes exactly.
-- ---------------------------------------------------------------------------
local function vertsKey(verts)
  local parts = {}
  for _, v in ipairs(verts) do parts[#parts + 1] = string.format("%.6f,%.6f", v.x, v.z) end
  return table.concat(parts, ";")
end
local function newVM()
  local vm = { available = true, ops = {}, terrainSize = 2048 }   -- the pass write needs the grid (SF-1098)
  local def = PositionalPH.phDef()
  function vm:getLayerEntry(layer) if layer == PositionalPH.PH_LAYER then return { def = def } end return nil end
  function vm:getGrainMetres() return 2 end
  function vm:setPolygonWhere(layer, verts, raw, lo, hi, gd)
    self.ops[#self.ops + 1] = string.format("set|%s|%d|%d|%d|%s|%s", layer, raw, lo, hi, vertsKey(verts), tostring(gd))
    return true
  end
  function vm:applyRawDeltaToPolygonBand(layer, verts, d, lo, hi, _opts, gd)
    self.ops[#self.ops + 1] = string.format("add|%s|%d|%d|%d|%s|%s", layer, d, lo, hi, vertsKey(verts), tostring(gd))
    return {}
  end
  function vm:addPaintStrip(layer) self.ops[#self.ops + 1] = "strip|" .. tostring(layer) end
  return vm
end

local FID = 7
local function newSys()
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.settings  = { enabled = true, replenishmentRate = 3 }
  s.fieldData = { [FID] = { fieldArea = 2.0, _farmlandAreaConfirmed = true, sessionCoverageCells = { seeded = true },
                            nitrogen = 50, phosphorus = 50, potassium = 50, organicMatter = 3.0, pH = 6.0 } }
  s.valueMaps   = newVM()
  s.hookManager = hm
  s._lastSprayX, s._lastSprayZ = 20, 20
  s.showNotification = function() end
  -- The report refresh runs after the request and is outside this item.
  s._phRefreshScalar = function() end
  local reqs = {}
  s._applyPHFootprint = function(self, fieldId, req)
    reqs[#reqs + 1] = req
    return SoilFertilitySystem._applyPHFootprint(self, fieldId, req)
  end
  return s, reqs
end

-- ---------------------------------------------------------------------------
-- Bar fixtures: a product carrying all five layers, a one-parcel field, a spy on the dot.
-- ---------------------------------------------------------------------------
declare("MT_ALL", 40, 0.001)
PF.MT_ALL = { N = 1.0, P = 1.0, K = 1.0, OM = 0.05, pH = 0.2 }
STM:addSprayType("MT_ALL", 0.005, "FERTILIZER", 3, false)

local PARCEL = { { { x = 0, z = 0 }, { x = 100, z = 0 }, { x = 100, z = 100 }, { x = 0, z = 100 } } }

local function newField()
  local s, reqs = newSys()
  s._getFarmlandPolygons = function() return PARCEL end
  local layers = {}
  s._addStripBanked = function(self, field, layer, ...)
    layers[#layers + 1] = layer
    return SoilFertilitySystem._addStripBanked(self, field, layer, ...)
  end
  return s, reqs, layers
end

-- One sprayer tick through production's entry point, boom line at z.
local function tick(s, t, z, litres, boom)
  g_currentMission.time = t
  s._lastSprayX, s._lastSprayZ = 20, z
  local quiet = print
  print = function() end
  s:onFertilizerApplied(FID, FT.MT_ALL.index, litres, nil)
  if boom then
    s:paintBoomStrip(FID, { { x = 14, z = z }, { x = 26, z = z } }, "MT_ALL", { ax = 14, az = z, bx = 26, bz = z })
  end
  print = quiet
end

local function count(reqs, scope, source)
  local n = 0
  for _, r in ipairs(reqs) do
    if r.scope == scope and (source == nil or r.source == source) then n = n + 1 end
  end
  return n
end

-- Ticks 1 and 2 open a pass (the dot fires once on tick 1, before the strip); tick 3 comes
-- `gap` ms after tick 2. Returns what the DOT and what the PASS wrote on tick 3 alone.
local function thirdTick(gap)
  local s, reqs, layers = newField()
  tick(s, 5000, 20, 1000, true)
  tick(s, 5016, 22.5, 1000, true)
  local l0 = #layers
  local dotPH0 = count(reqs, PositionalPH.SCOPE_FIELD, 'application')
  local passPH0 = count(reqs, PositionalPH.SCOPE_CELLS)
  tick(s, 5016 + gap, 25, 1000, true)
  return {
    dotLayers = #layers - l0,
    dotPH = count(reqs, PositionalPH.SCOPE_FIELD, 'application') - dotPH0,
    passPH = count(reqs, PositionalPH.SCOPE_CELLS) - passPH0,
    firstTickDot = l0,
  }
end

-- G0: the setup itself: the dot fires once on tick 1 (all four per-pixel layers) and not on tick 2.
do
  local s, reqs, layers = newField()
  tick(s, 5000, 20, 1000, true)
  local afterOne = #layers
  tick(s, 5016, 22.5, 1000, true)
  T.eq("DF G0a [reached]: the dot writes N, P, K and OM once on the first tick of a pass", afterOne, 4)
  T.eq("DF G0b: and not on the second tick, 16 ms later", #layers - afterOne, 0)
end

-- G: gaps inside the pass: the pass writes the tick and the dot does not.
for _, gap in ipairs({ 400, 700, 1000 }) do
  local r = thirdTick(gap)
  T.eq(string.format("DF G %d ms: the dot writes none of N, P, K, OM on tick 3", gap), r.dotLayers, 0)
  T.eq(string.format("DF G %d ms: the dot writes no pH on tick 3", gap), r.dotPH, 0)
  T.ok(string.format("DF G %d ms: the open pass still writes the tick (%d cells request)", gap, r.passPH), r.passPH >= 1)
end

-- H: a gap past the pass: the pass is over, the strip drops its first tick and the dot catches it once.
do
  local r = thirdTick(1200)
  T.eq("DF H 1200 ms: the dot writes N, P, K and OM once (a new pass starts)", r.dotLayers, 4)
  T.eq("DF H 1200 ms: and its pH dose once", r.dotPH, 1)
  T.eq("DF H 1200 ms: while the new pass drops its first tick (no cells request)", r.passPH, 0)
end

-- N: a narrow tool never paints a boom strip: the dot fires on every tick, whatever the gap.
do
  local s, reqs, layers = newField()
  tick(s, 5000, 20, 1000, false)
  tick(s, 5016, 20, 1000, false)
  tick(s, 5716, 20, 1000, false)
  T.eq("DF N: a tool with no boom line writes N, P, K and OM on all three ticks", #layers, 12)
  T.eq("DF N: and its pH dose on all three", count(reqs, PositionalPH.SCOPE_FIELD, 'application'), 3)
  T.eq("DF N: and the pass writer never wrote", count(reqs, PositionalPH.SCOPE_CELLS), 0)
end

PF.MT_ALL = nil
g_server, g_fillTypeManager, g_sprayTypeManager = saved.g_server, saved.g_fillTypeManager, saved.g_sprayTypeManager
g_farmlandManager, g_currentMission.time, print = saved.g_farmlandManager, saved.time, saved.print
