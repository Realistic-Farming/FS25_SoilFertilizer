-- SF-MAINT66-narrow_tool_ph_dot_test.lua: lime from a narrow tool moves the field's pH.
--
-- THE REPORT. applyFertilizer's narrow-tool dot (no boom line within 500 ms) wrote the pH
-- dose through the positional writer as a POINT delta: this tick's FIELD-AVERAGE dose,
-- (liters / 1000) / areaHa * rates, on one grain cell. A point delta below one raw step
-- (0.0098 pH) is dropped as NO_CHANGE and never banked, and a realistic tick is about
-- 1/1,800 of a step on 1 ha, so the dot never wrote. pH is not mutated as a scalar in
-- applyFertilizer (the map owns it and the scalar is republished from the derived report),
-- so lime from a narrow tool did nothing to the reported pH, while N, P, K and OM still moved.
--
-- THE FIX. The dot goes through the field-scope writer, _phApplyField, with source
-- 'application': the part of a dose below one raw step is banked per cause and kind (saved,
-- as for rain, burn and scorch), the rest is applied across the whole parcel, and the scalar
-- is republished. isTrueLime still rides on the request, unread by the writer.
--
-- THE BAR. Every call runs the REAL onFertilizerApplied with a boom-less spray position, so
-- the dot is the writer. The native map is a recorder (as in every SF-79 bar) and the real
-- _applyPHFootprint runs over a one-parcel field. The dose of a call is read from
-- _sprayDose.dPH, the expression applyFertilizer records, so the bar does not assume profile
-- numbers or tuning multipliers and reads the same with or without the bank.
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
-- Bar fixtures: a one-parcel field so the field-scope writer has a domain, and helpers.
-- ---------------------------------------------------------------------------
local PARCEL = { { { x = 0, z = 0 }, { x = 100, z = 0 }, { x = 100, z = 100 }, { x = 0, z = 100 } } }
local UPS = PositionalPH.unitsPerRaw()
local FRAC = 0.3125   -- a dot of this fraction of one raw step; 40 of them are 12.5 steps, far from a rounding edge

local function newField()
  local s, reqs = newSys()
  s._getFarmlandPolygons = function() return PARCEL end
  return s, reqs
end

local function dotCalls(s, product, litres, calls)
  s._lastSprayX, s._lastSprayZ = 20, 20
  local quiet = print
  print = function() end
  for k = 1, calls do
    g_currentMission.time = 500000 + k * 5000
    s:onFertilizerApplied(FID, FT[product].index, litres, nil)
  end
  print = quiet
end

-- The raw steps the native map was asked to add over the parcel, from the recorder.
local function addedRaw(s)
  local sum = 0
  for _, op in ipairs(s.valueMaps.ops) do
    local d = op:match("^add|[^|]*|(-?%d+)|")
    if d ~= nil then sum = sum + tonumber(d) end
  end
  return sum
end

local function pending(s)
  local total = 0
  for _, p in ipairs(s.fieldData[FID]._phPending or {}) do total = total + (p.amount or 0) end
  return total
end

local function countScope(reqs, scope)
  local n = 0
  for _, r in ipairs(reqs) do if r.scope == scope then n = n + 1 end end
  return n
end

-- The dose of one litre of a product, read from the dose record the call leaves.
local function dosePerLitre(product)
  local s = newField()
  dotCalls(s, product, 1, 1)
  local sd = s.fieldData[FID]._sprayDose
  return sd ~= nil and sd.dPH or nil
end

local LIME_PER_L = dosePerLitre("LIME")
T.ok("ML0 [reached: the dot dose of 1 litre of LIME is " .. tostring(LIME_PER_L) .. " pH]", LIME_PER_L ~= nil and LIME_PER_L > 0)
local GYP_PER_L = dosePerLitre("GYPSUM")
T.ok("ML0 [reached: the dot dose of 1 litre of GYPSUM is " .. tostring(GYP_PER_L) .. " pH]", GYP_PER_L ~= nil and GYP_PER_L < 0)
local LITRES = (LIME_PER_L and LIME_PER_L > 0) and (FRAC * UPS / LIME_PER_L) or nil
local LITRES_G = (GYP_PER_L and GYP_PER_L < 0) and (FRAC * UPS / -GYP_PER_L) or nil

-- P1: one sub-step dot is banked on the field, not dropped and not written.
do
  local s, reqs = newField()
  dotCalls(s, "LIME", LITRES or 1, 1)
  T.eq("ML P1a: a sub-step dot reaches no writer request", #reqs, 0)
  T.eq("ML P1b: and the native map is not asked to add anything", addedRaw(s), 0)
  T.ok(string.format("ML P1c: the dose waits in the bank (%.6f of %.6f pH)", pending(s), FRAC * UPS),
       math.abs(pending(s) - FRAC * UPS) < 1e-9)
end

-- P2: forty dots of 0.3125 of a step (12.5 steps) hand over 12 raw steps over the whole parcel.
do
  local s, reqs = newField()
  dotCalls(s, "LIME", LITRES or 1, 40)
  local steps = addedRaw(s)
  T.ok(string.format("ML P2a: the map is asked to add %d raw steps over the parcel (12 due)", steps), steps == 12)
  T.ok(string.format("ML P2b: steps and bank add up to the dose (%.6f of %.6f pH)", steps * UPS + pending(s), 40 * FRAC * UPS),
       math.abs(steps * UPS + pending(s) - 40 * FRAC * UPS) < 1e-9)
  T.ok(string.format("ML P2c: the half step left over (%.3f of a step) is banked", pending(s) / UPS),
       math.abs(pending(s) - 0.5 * UPS) < 1e-9)
  local fieldReqs, bad = 0, 0
  for _, r in ipairs(reqs) do
    if r.scope == PositionalPH.SCOPE_FIELD and r.operation == PositionalPH.OP_DELTA and r.source == 'application' then
      fieldReqs = fieldReqs + 1
    else
      bad = bad + 1
    end
  end
  T.ok(string.format("ML P2d: every request is a field-scope delta from the application cause (%d, %d other)", fieldReqs, bad),
       fieldReqs > 0 and bad == 0)
  T.eq("ML P2e: no point-scope write at all", countScope(reqs, PositionalPH.SCOPE_POINT), 0)
end

-- P3: an acidifying product (GYPSUM) steps the other way by the same rule.
do
  local s = newField()
  dotCalls(s, "GYPSUM", LITRES_G or 1, 40)
  local steps = addedRaw(s)
  T.ok(string.format("ML P3a: forty sub-step GYPSUM dots hand over %d raw steps toward lower pH (-12 due)", steps), steps == -12)
  T.ok(string.format("ML P3b: the half step left over (%.3f of a step) is banked", pending(s) / UPS),
       math.abs(pending(s) + 0.5 * UPS) < 1e-9)
end

-- P4: a dot of more than a step writes its whole steps at once and banks the rest.
do
  local s, reqs = newField()
  dotCalls(s, "LIME", (LITRES or 1) * (2.5 / FRAC), 1)
  T.eq("ML P4a: two whole steps are written at once", addedRaw(s), 2)
  T.ok(string.format("ML P4b: the rest (%.3f of a step) is banked", pending(s) / UPS), math.abs(pending(s) / UPS - 0.5) < 1e-6)
  T.eq("ML P4c: through one field-scope request", countScope(reqs, PositionalPH.SCOPE_FIELD), 1)
end

-- P5: isTrueLime still rides on the dot's request (SF-79 3.A): true for LIME, false for GYPSUM.
for _, c in ipairs({ { "LIME", true }, { "GYPSUM", false } }) do
  local s, reqs = newField()
  dotCalls(s, c[1], 1000, 1)
  local req
  for _, r in ipairs(reqs) do if r.scope == PositionalPH.SCOPE_FIELD and r.source == 'application' then req = r end end
  T.ok("ML P5a " .. c[1] .. ": the dot's request reached the writer", req ~= nil)
  T.eq("ML P5b " .. c[1] .. ": and carries isTrueLime=" .. tostring(c[2]), req and req.isTrueLime, c[2])
end

-- P6: the bank does not mix with the rain cause: a rain remainder is not taken by the dot.
do
  local s = newField()
  local domain = s:_phDomainKey(FID)
  s:_phAddPending(FID, 'rain', PositionalPH.OP_DELTA, -0.004, domain)
  dotCalls(s, "LIME", LITRES or 1, 1)
  local rainLeft, appLeft = 0, 0
  for _, p in ipairs(s.fieldData[FID]._phPending or {}) do
    if p.cause == 'rain' then rainLeft = rainLeft + p.amount end
    if p.cause == 'application' then appLeft = appLeft + p.amount end
  end
  T.ok("ML P6a: the rain remainder is left alone", math.abs(rainLeft + 0.004) < 1e-12)
  T.ok("ML P6b: the dot's own remainder is banked under the application cause", math.abs(appLeft - FRAC * UPS) < 1e-9)
end

g_server, g_fillTypeManager, g_sprayTypeManager = saved.g_server, saved.g_fillTypeManager, saved.g_sprayTypeManager
g_farmlandManager, g_currentMission.time, print = saved.g_farmlandManager, saved.time, saved.print
