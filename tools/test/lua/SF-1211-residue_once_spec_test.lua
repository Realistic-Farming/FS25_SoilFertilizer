-- SF-1211-residue_once_spec_test.lua - #1211: a tillage pass pays the residue credit only
-- for the harvest residue it works, one time.
--
-- The rule under test (rule R, branch a): a pixel is residue when it holds a fruit in one
-- of that fruit's cut states, the fruit leaves straw or stover (not forage, grass, a root
-- crop or poplar), AND the pixel's ground is a harvested ground type (the RAW values of
-- HARVEST_READY and HARVEST_READY_OTHER from fieldGroundSystem:getFieldGroundValue).
-- The hook counts these pixels in the vehicle's active work areas at the start of the
-- tick and again at the end, over the same parallelograms; the residue of the tick is
-- start minus end. Only the residue organic matter is paid (no N, P or K), one amount per
-- residue whatever the tool, and not under the per-day tillage cap.
--
-- WHAT IS MODELLED (the engine is not available to this harness):
--   * A pixel world W: 1 m pixels, each with a fruit (name + growth state), a RAW ground
--     value and a shred level. DensityMapModifier / DensityMapFilter below answer
--     executeGet from W: a modifier is on a map id (the fruit plane, the ground map or the
--     shred map); setParallelogramWorldCoords sets the parallelogram; executeGet(...)
--     counts the pixels whose centre is in the parallelogram and that pass every filter.
--     A fruit type filter (desc:getFilter()) passes the pixels of that fruit. A filter on
--     a map compares that map's value at the pixel (EQUAL, GREATER, BETWEEN).
--   * The ground map holds RAW values that differ from the FieldGroundType numbers (as in
--     the game: HARVEST_READY is 13 as a type, 12 in the map). A build that filters on the
--     enum numbers counts nothing.
--   * A tool "clears" the pixels of its work areas between the start and the end events
--     (fruit removed, ground set to the worked type), as the engine's work areas do. A
--     tool that does not clear leaves the pixels as they were.
--   * Utils.appendedFunction is the engine's own body (utils/Utils.lua:380-401).
--
-- ENTRY POINTS (production's real functions):
--   S*  SoilFertilitySystem:onPlowing / onCultivation / onSowing / onStripTill.
--   H*  Cultivator / Plow / SowingMachine onStartWorkAreaProcessing and
--       onEndWorkAreaProcessing as installed by HookManager, invoked as
--       WorkArea:onUpdateTick invokes them (start, the work areas, end).
--   E*  the hook and the real system together (acceptance 4: the field gain).
--   C*  constants, the #738 order (D2) and the setting text (acceptance 18).
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/hooks/HookManager.lua
--!text: translations/translation_en.xml, translations/translation_de.xml, translations/translation_fr.xml, translations/translation_nl.xml, translations/translation_it.xml, translations/translation_pl.xml, translations/translation_es.xml, translations/translation_ea.xml, translations/translation_pt.xml, translations/translation_br.xml, translations/translation_ru.xml, translations/translation_uk.xml, translations/translation_cz.xml, translations/translation_hu.xml, translations/translation_ro.xml, translations/translation_tr.xml, translations/translation_fi.xml, translations/translation_no.xml, translations/translation_sv.xml, translations/translation_da.xml, translations/translation_kr.xml, translations/translation_jp.xml, translations/translation_ct.xml, translations/translation_cs.xml, translations/translation_fc.xml, translations/translation_id.xml, translations/translation_vi.xml

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group crashed: " .. tostring(err) .. "]", false) end
end

local RI  = SoilConstants.RESIDUE_INCORPORATION
PositionalPH = PositionalPH or { OP_NORMALIZE = 1 }   -- onPlowing's pH op name; _phApplyField is stubbed below
local OX  = SoilConstants.OM_DYNAMICS.OXIDATION
local FID = 7

-- =====================================================================
-- Engine stand-ins
-- =====================================================================
Utils = Utils or {}
function Utils.appendedFunction(oldFunc, newFunc)
  return oldFunc ~= nil and function(...)
    oldFunc(...)
    return newFunc(...)
  end or newFunc
end
WorkAreaType = { AUXILIARY = 2, CULTIVATOR = 3 }
MathUtil = MathUtil or {}
function MathUtil.areaToHa(pixels, sqmPerPixel) return (pixels or 0) * (sqmPerPixel or 1) / 10000 end
_G.getWorldTranslation = function(node)
  if type(node) == "table" then return node.x, node.y or 0, node.z end
  return nil
end
g_currentMission.getFruitPixelsToSqm = function() return 1 end   -- 1 px = 1 m2
g_currentMission.environment = { currentDay = 1, daysPerPeriod = 1 }
g_time = 1000

-- Maps and ground types. RAW is what the ground map stores; it differs from the enum.
local FRUIT_PLANE, GROUND_MAP, SHRED_MAP = 50, 60, 70
FieldDensityMap = { GROUND_TYPE = 1, SPRAY_TYPE = 2, STUBBLE_SHRED_LEVEL = 3 }
FieldGroundType = { STUBBLE_TILLAGE = 1, CULTIVATED = 2, SEEDBED = 3, PLOWED = 4,
                    SOWN = 6, DIRECT_SOWN = 7, HARVEST_READY = 13, HARVEST_READY_OTHER = 14 }
local RAW = { [1] = 40, [2] = 41, [3] = 42, [4] = 43, [6] = 45, [7] = 46, [13] = 12, [14] = 31 }
local function raw(t) return RAW[t] end
local groundValueCalls = 0
g_currentMission.fieldGroundSystem = {
  getDensityMapData = function(_self, which)
    if which == FieldDensityMap.GROUND_TYPE then return GROUND_MAP, 0, 6 end
    if which == FieldDensityMap.STUBBLE_SHRED_LEVEL then return SHRED_MAP, 0, 2 end
    return nil
  end,
  getFieldGroundValue = function(_self, t) groundValueCalls = groundValueCalls + 1; return RAW[t] end,
}
DensityCoordType = { POINT_POINT_POINT = 1 }
DensityValueCompareType = { GREATER = 1, BETWEEN = 2, EQUAL = 3, NOTEQUAL = 4 }
g_terrainNode = 1

-- The pixel world.
local W = { px = {}, gets = 0, coordTypes = {} }
local function resetWorld() W.px = {}; W.gets = 0; W.coordTypes = {} end
local function fill(x0, x1, z0, z1, a)
  for x = x0, x1 - 1 do
    for z = z0, z1 - 1 do
      local key = x .. ":" .. z
      local p = W.px[key] or { x = x + 0.5, z = z + 0.5, state = 0, ground = raw(FieldGroundType.CULTIVATED), shred = 0 }
      for k, v in pairs(a) do p[k] = v end
      if a.crop == false then p.crop = nil end
      W.px[key] = p
    end
  end
end
local function inPara(p, para)
  local sx, sz, wx, wz, hx, hz = para[1], para[2], para[3], para[4], para[5], para[6]
  local ax, az, bx, bz = wx - sx, wz - sz, hx - sx, hz - sz
  local det = ax * bz - az * bx
  if det == 0 then return false end
  local dx, dz = p.x - sx, p.z - sz
  local u = (dx * bz - dz * bx) / det
  local v = (ax * dz - az * dx) / det
  return u >= 0 and u < 1 and v >= 0 and v < 1
end
local function cmp(f, v)
  if f.op == DensityValueCompareType.EQUAL then return v == f.a end
  if f.op == DensityValueCompareType.GREATER then return v > f.a end
  if f.op == DensityValueCompareType.BETWEEN then return v >= f.a and v <= f.b end
  if f.op == DensityValueCompareType.NOTEQUAL then return v ~= f.a end
  return true
end
local function passes(p, f)
  if f.kind == "type" then return p.crop == f.crop end
  if f.op == nil then return true end
  if f.map == FRUIT_PLANE then return cmp(f, p.crop and p.state or 0) end
  if f.map == GROUND_MAP then return cmp(f, p.ground) end
  if f.map == SHRED_MAP then return cmp(f, p.shred or 0) end
  return false
end
DensityMapModifier = { new = function(map, _first, _num, _node)
  local m = { map = map }
  m.setParallelogramWorldCoords = function(self, sx, sz, wx, wz, hx, hz, ct)
    self.para = { sx, sz, wx, wz, hx, hz }
    W.coordTypes[#W.coordTypes + 1] = ct
  end
  m.executeGet = function(self, ...)
    W.gets = W.gets + 1
    local filters = { ... }
    -- The engine returns (sum of the modifier's values over the passing pixels, the
    -- number of passing pixels, the number of pixels in the area); the count is the second.
    local n, total, sum = 0, 0, 0
    if self.para == nil then return 0, 0, 0 end
    for _, p in pairs(W.px) do
      if inPara(p, self.para) then
        total = total + 1
        local ok = true
        for _, f in ipairs(filters) do if not passes(p, f) then ok = false; break end end
        if ok then
          n = n + 1
          if self.map == FRUIT_PLANE then sum = sum + (p.crop and p.state or 0)
          elseif self.map == GROUND_MAP then sum = sum + (p.ground or 0)
          elseif self.map == SHRED_MAP then sum = sum + (p.shred or 0) end
        end
      end
    end
    return sum, n, total
  end
  return m
end }
DensityMapFilter = { new = function(arg)
  local f = { map = type(arg) == "table" and arg.map or arg }
  f.setValueCompareParams = function(self, op, a, b) self.op, self.a, self.b = op, a, b end
  return f
end }

-- Fruit types. Maize has two cut states (9 and 10), as in the game.
local function fdesc(name, idx, cuts, mulchedState)
  local d = { name = string.upper(name), index = idx, terrainDataPlaneId = FRUIT_PLANE,
              startStateChannel = 0, numStateChannels = 4, cutStates = {}, cutState = cuts[#cuts],
              minHarvestingGrowthState = 6, maxHarvestingGrowthState = 7, mulchedState = mulchedState or 0 }
  for _, s in ipairs(cuts) do d.cutStates[s] = true end
  local tf = { kind = "type", crop = d.name }
  d.getFilter = function(_self) return tf end
  return d
end
local FRUITS = {
  fdesc("wheat", 1, { 10 }), fdesc("maize", 2, { 9, 10 }, 11), fdesc("canola", 3, { 11 }),
  fdesc("grass", 4, { 8 }), fdesc("sugarbeet", 5, { 8 }), fdesc("soybean", 6, { 10 }),
}
g_fruitTypeManager = {
  getFruitTypes = function() return FRUITS end,
  getFruitTypeByIndex = function(_self, i) return FRUITS[i] end,
  getFruitTypeByName = function(_self, n) for _, d in ipairs(FRUITS) do if d.name == n then return d end end end,
  getFillTypeIndexByName = function() return nil end,
}
FruitType = { UNKNOWN = 0 }

-- Ground shorthands.
local HR, HRO = raw(FieldGroundType.HARVEST_READY), raw(FieldGroundType.HARVEST_READY_OTHER)
local STUBBLE   = { crop = "WHEAT", state = 10, ground = HR }
local BARE      = { crop = false, state = 0, ground = raw(FieldGroundType.CULTIVATED) }

-- A work area along +z: start (x0, z0), width to x0 + w, height to z0 + len.
local function wa(x0, z0, w, len, active)
  return { type = WorkAreaType.CULTIVATOR,
           start = { x = x0, y = 0, z = z0 }, width = { x = x0 + w, y = 0, z = z0 },
           height = { x = x0, y = 0, z = z0 + len }, _active = active ~= false }
end
-- The tool clears every pixel centre inside its active areas: fruit gone, ground worked.
local function clearAreas(areas, groundType)
  for _, a in ipairs(areas) do
    if a._active then
      local para = { a.start.x, a.start.z, a.width.x, a.width.z, a.height.x, a.height.z }
      for _, p in pairs(W.px) do
        if inPara(p, para) then p.crop = nil; p.state = 0; p.ground = raw(groundType or FieldGroundType.SEEDBED) end
      end
    end
  end
end

-- A recording soil system: what the hooks pass on.
local function recSys()
  local s = { calls = {} }
  local function rec(fn) return function(_self, fid, area, a3, a4, a5)
    s.calls[#s.calls + 1] = { fn = fn, fid = fid, area = area, a3 = a3, a4 = a4, residueHa = a5 }
  end end
  s.onCultivation = rec("cult"); s.onPlowing = rec("plow"); s.onSowing = rec("sow")
  s.recordTillageTrailPoint = function() end
  s.relieveCompactionInQuad = function() return 0 end
  return s
end
local function residueSum(s, fn)
  local t = 0
  for _, c in ipairs(s.calls) do if fn == nil or c.fn == fn then t = t + (c.residueHa or 0) end end
  return t
end
local function px(ha) return math.floor(ha * 10000 + 0.5) end

local function newMgr(sys, settings)
  g_SoilFertilityManager = { soilSystem = sys,
    settings = settings or { enabled = true, residueIncorporation = true, compactionEnabled = false } }
end
local function newHM(fieldIdFn)
  local hm = HookManager.new()
  hm.getFieldIdAtWorldPosition = function(_self, x, z) return fieldIdFn and fieldIdFn(x, z) or FID end
  hm._recordTillagePoint = function() end
  hm._seedRateSoilFactor = function() return 1.0 end
  return hm
end
local function newClass()
  return { onStartWorkAreaProcessing = function() end, onEndWorkAreaProcessing = function() end }
end
-- Install the production hooks on fresh class tables.
local function installAll(hm)
  Cultivator = newClass(); Plow = newClass(); SowingMachine = newClass()
  hm:installPlowingHook()
  hm:installDedicatedPlowHook()
  hm:installSowingHook()
  hm:installCropBiomassProbe(Cultivator, "Cultivator")
  hm:installCropBiomassProbe(Plow, "Plow")
  hm:installCropBiomassProbe(SowingMachine, "SowingMachine")
  hm:installResidueCountHook(Cultivator, "Cultivator")
  hm:installResidueCountHook(Plow, "Plow")
  hm:installResidueCountHook(SowingMachine, "SowingMachine")
end

local function cultivator(areas, changed)
  local v = { isServer = true, id = 11, rootNode = { x = 0, y = 0, z = 0 },
    spec_cultivator = { workAreaParameters = { lastChangedArea = changed or 100 } },
    spec_workArea = { workAreas = areas } }
  v.getIsWorkAreaActive = function(_self, a) return a._active end
  return v, { Cultivator }
end
local function plough(areas, changed)
  local v = { isServer = true, id = 12, rootNode = { x = 0, y = 0, z = 0 },
    spec_plow = { workAreaParameters = { lastChangedArea = changed or 100 } },
    spec_workArea = { workAreas = areas } }
  v.getIsWorkAreaActive = function(_self, a) return a._active end
  return v, { Plow }
end
local function drill(areas, changed)
  local v = { isServer = true, id = 13, rootNode = { x = 0, y = 0, z = 0 },
    spec_sowingMachine = { workAreaParameters = { lastChangedArea = changed or 100, lastStatsArea = 100, seedsFruitType = 1 } },
    spec_workArea = { workAreas = areas } }
  v.getIsWorkAreaActive = function(_self, a) return a._active end
  return v, { SowingMachine }
end

-- One tick as WorkArea:onUpdateTick runs it: start event, the work areas, end event.
local function tick(veh, classes, work)
  g_time = g_time + 16
  for _, C in ipairs(classes) do C.onStartWorkAreaProcessing(veh, 16, veh.spec_workArea.workAreas) end
  if work then work() end
  for _, C in ipairs(classes) do C.onEndWorkAreaProcessing(veh, 16, true) end
end
-- Drive a tool along +z from z0 to z1 in 1 m steps; the work area is w wide, 1 m long.
local function pass(veh, classes, x0, w, z0, z1, groundType, noClear)
  for z = z0, z1 - 1 do
    veh.spec_workArea.workAreas[1] = wa(x0, z, w, 1)
    tick(veh, classes, function() if not noClear then clearAreas(veh.spec_workArea.workAreas, groundType) end end)
  end
end

-- =====================================================================
-- C: constants, D2 (#738 order), setting text (acceptance 18)
-- =====================================================================
group("C constants", function()
  T.ok("C1 one residue OM amount for every tool (D5a): RESIDUE_INCORPORATION.OM > 0", type(RI.OM) == "number" and RI.OM > 0)
  local sk = RI.SKIP_CROPS or {}
  T.ok("C1b crops with no straw or stover pay nothing: root, bulb, leaf and permanent crops (FS25 cut-state crops seen in game)",
    sk.potato and sk.sugarbeet and sk.onion and sk.spinach and sk.grape and sk.olive and sk.poplar)
  T.ok("C1c straw and stover crops are not skipped", not sk.wheat and not sk.maize and not sk.canola and not sk.rice and not sk.cotton and not sk.sugarcane)
  T.ok("C2 no N, P or K at tillage (D1 O1): no N/P/K amount and no per-tool table",
    RI.N == nil and RI.P == nil and RI.K == nil and RI.PLOW == nil and RI.CULTIVATOR == nil and RI.DIRECT_DRILL == nil)
  -- D2: the first pass on residue nets positive OM for every tilled type; the season order holds.
  local netPlow, netCult, netStrip, netDrill = RI.OM - OX.PLOW, RI.OM - OX.CULTIVATOR, RI.OM - OX.STRIP_TILL, RI.OM - OX.DIRECT_DRILL
  T.ok("C3 D2: the first pass on residue nets positive for every tilled type", netPlow > 0 and netCult > 0 and netStrip > 0 and netDrill > 0)
  local PASSES, DAYS = 3, 60
  local sPlow  = RI.OM - PASSES * OX.PLOW
  local sCult  = RI.OM - PASSES * OX.CULTIVATOR
  local sStrip = RI.OM - PASSES * OX.STRIP_TILL
  local sDrill = RI.OM - PASSES * OX.DIRECT_DRILL + DAYS * SoilConstants.OM_DYNAMICS.NO_TILL_DAILY_CREDIT
  T.ok("C4 D2: season (residue once, three passes) ranks direct drill > strip-till > cultivator > plough",
    sDrill > sStrip and sStrip > sCult and sCult > sPlow)
  T.ok("C5 D2: later passes on bare ground net negative (plough and cultivator, oxidation only)",
    sPlow < 0 and sCult < 0)
end)

group("C setting text", function()
  local function entries(path)
    local m = {}
    local text = SOURCE_TEXT and SOURCE_TEXT[path] or ""
    for k, v, h in text:gmatch('<e k="([^"]+)" v="([^"]*)" eh="([^"]*)"') do m[k] = { v = v, eh = h } end
    return m
  end
  local en = entries("translations/translation_en.xml")
  local long = en.sf_residue_incorporation_long and en.sf_residue_incorporation_long.v or ""
  local desc = en.sf_desc_residueIncorporation and en.sf_desc_residueIncorporation.v or ""
  T.ok("C6 [reached] the English setting texts are read", long ~= "" and desc ~= "")
  local function saysNPK(s)
    local l = string.lower(s)
    return l:find("nutrient", 1, true) ~= nil or l:find("nitrogen", 1, true) ~= nil
      or s:find("N, P", 1, true) ~= nil and l:find("no n, p", 1, true) == nil
  end
  T.ok("C7 acceptance 18: the long text says stubble pays no N, P or K (" .. long .. ")",
    long:find("no N, P or K", 1, true) ~= nil and string.lower(long):find("nutrient release", 1, true) == nil)
  T.ok("C8 the description no longer promises nutrients (" .. desc .. ")", not saysNPK(desc))
  T.ok("C9 the long text names organic matter", string.lower(long):find("organic matter", 1, true) ~= nil)
  local stale = {}
  for _, l in ipairs({ "de", "fr", "nl", "it", "pl", "es", "ea", "pt", "br", "ru", "uk", "cz", "hu", "ro", "tr",
                       "fi", "no", "sv", "da", "kr", "jp", "ct", "cs", "fc", "id", "vi" }) do
    local m = entries("translations/translation_" .. l .. ".xml")
    for _, k in ipairs({ "sf_residue_incorporation_long", "sf_desc_residueIncorporation" }) do
      if m[k] == nil or m[k].eh ~= en[k].eh then stale[#stale + 1] = l .. ":" .. k end
    end
  end
  T.eq("C10 every translation file has both texts, translated from the current English (eh)", table.concat(stale, " "), "")
end)

-- =====================================================================
-- S: the soil system (real SoilFertilitySystem)
-- =====================================================================
local function newSys(over)
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.settings = { residueIncorporation = true, plowingBonus = false, weedPressure = true,
                 pestPressure = true, diseasePressure = true }
  for k, v in pairs(over or {}) do s.settings[k] = v end
  s.fieldData = { [FID] = { fieldArea = 2.0, organicMatter = 3.0, nitrogen = 40, phosphorus = 30,
                            potassium = 50, pH = 6.5, weedPressure = 50, pestPressure = 40,
                            diseasePressure = 30 } }
  s.vmAvailable = function() return false end
  s.bumps = {}
  s.vmLocalBump = function(_self, x, z, deltas) s.bumps[#s.bumps + 1] = deltas end
  s._phApplyField = function() end
  s._tillageDecompMult = function() return 1.0 end   -- SF-56 tillage-class scale: not under test
  return s, s.fieldData[FID]
end
local function bumpSum(s, key)
  local t = 0
  for _, d in ipairs(s.bumps) do t = t + (d[key] or 0) end
  return t
end
local function noNPK(s)
  for _, d in ipairs(s.bumps) do
    if (d.nitrogen or 0) ~= 0 or (d.phosphorus or 0) ~= 0 or (d.potassium or 0) ~= 0 then return false end
  end
  return true
end

group("S1 bare ground pays no residue (acceptance 1)", function()
  local s, f = newSys({ plowingBonus = true })
  s:onPlowing(FID, 0.1, false, 0, 0)
  T.near("S1a plough on bare ground: N unchanged", f.nitrogen, 40)
  T.near("S1b plough on bare ground: P unchanged", f.phosphorus, 30)
  T.near("S1c plough on bare ground: K unchanged", f.potassium, 50)
  T.near("S1d plough on bare ground: OM falls by the plough oxidation only", f.organicMatter, 3.0 - OX.PLOW * 0.1 / 2.0, 1e-9)
  local s2, f2 = newSys()
  s2:onCultivation(FID, 0.1, false, 0, 0)
  T.near("S1e cultivator on bare ground: N unchanged", f2.nitrogen, 40)
  T.near("S1f cultivator on bare ground: K unchanged", f2.potassium, 50)
  T.near("S1g cultivator on bare ground: OM falls by the cultivator oxidation only (acceptance 11)",
    f2.organicMatter, 3.0 - OX.CULTIVATOR * 0.1 / 2.0, 1e-9)
  local s3, f3 = newSys()
  s3:onSowing(FID, 0.1, nil, 0, 0)
  T.near("S1h direct drill into bare ground: OM unchanged (acceptance 10)", f3.organicMatter, 3.0)
  T.near("S1i direct drill into bare ground: N unchanged", f3.nitrogen, 40)
  T.ok("S1j no N, P or K is painted on the map by any of the three", noNPK(s) and noNPK(s2) and noNPK(s3))
  T.near("S1k no residue OM is painted on bare ground (cultivator: oxidation only)", bumpSum(s2, "organicMatter"), 0)
end)

group("S2 stubble pays the residue OM once, no N/P/K (acceptance 4, D1 O1)", function()
  local s, f = newSys()
  s._lastTillageX, s._lastTillageZ = 5, 5
  s:onCultivation(FID, 0.1, false, 0, 0.1)
  local want = 3.0 + RI.OM * 0.1 / 2.0 - OX.CULTIVATOR * 0.1 / 2.0
  T.near("S2a cultivator on stubble: OM = residue OM x residue ha / field ha, less the oxidation", f.organicMatter, want, 1e-9)
  T.near("S2b cultivator on stubble: N unchanged", f.nitrogen, 40)
  T.near("S2c cultivator on stubble: P unchanged", f.phosphorus, 30)
  T.near("S2d cultivator on stubble: K unchanged", f.potassium, 50)
  T.ok("S2e the map gets no N, P or K", noNPK(s))
  local zone = SoilConstants.ZONE
  T.near("S2f the map OM bump is the residue OM x residue ha / cell ha, less the oxidation",
    bumpSum(s, "organicMatter"), (RI.OM - OX.CULTIVATOR) * 0.1 / zone.CELL_AREA_HA, 1e-9)
end)

group("S3 one amount per residue, whatever the tool (D5a)", function()
  local gains = {}
  for _, which in ipairs({ "plow", "cult", "sow", "strip" }) do
    local s, f = newSys({ plowingBonus = false })
    local before = f.organicMatter
    -- the residue credit alone: changed area 0 so no oxidation and no cap
    if which == "plow" then s:onPlowing(FID, 0, false, 0, 0.2)
    elseif which == "cult" then s:onCultivation(FID, 0, false, 0, 0.2)
    elseif which == "sow" then s:onSowing(FID, 0.0001, nil, 0, 0.2)
    else s:onStripTill(FID, 0, 0.2) end
    gains[which] = f.organicMatter - before
  end
  local want = RI.OM * 0.2 / 2.0
  T.near("S3a plough residue OM", gains.plow, want, 1e-9)
  T.near("S3b cultivator residue OM (same amount)", gains.cult, want, 1e-9)
  T.near("S3c direct drill residue OM (same amount)", gains.sow, want, 1e-9)
  T.near("S3d strip-till residue OM (same amount)", gains.strip, want, 1e-9)
end)

group("S4 the day cap does not bind the residue (acceptance 15)", function()
  local s, f = newSys()
  s._cultivAreaToday = { [FID] = { day = 1, used = 2.0 } }
  s:onCultivation(FID, 0.1, false, 0, 0.1)
  T.near("S4a cap used up, stubble pass: the residue OM still pays", f.organicMatter, 3.0 + RI.OM * 0.1 / 2.0, 1e-9)
  T.near("S4b cap used up: the weed reduction stays capped (unchanged)", f.weedPressure, 50)
  local s2, f2 = newSys({ plowingBonus = true })
  s2._plowAreaToday = { [FID] = { day = 1, used = 2.0 } }
  s2:onPlowing(FID, 0.1, false, 0, 0.1)
  T.near("S4c plough, cap used up: the residue OM still pays, no oxidation", f2.organicMatter, 3.0 + RI.OM * 0.1 / 2.0, 1e-9)
end)

group("S5 residue with no changed area pays (acceptance 14, system side)", function()
  local s, f = newSys()
  s:onPlowing(FID, 0, false, 0, 0.05)
  T.near("S5a plough, changed area 0, residue 0.05 ha: OM rises by the residue", f.organicMatter, 3.0 + RI.OM * 0.05 / 2.0, 1e-9)
  T.near("S5b and the pressures are not touched (no changed area)", f.weedPressure, 50)
  T.ok("S5c and the field counts as tilled since the harvest (#738: no no-till credit for the next crop)",
    f.tilledSinceHarvest == true and f.noTillActive == false)
  local s2, f2 = newSys()
  s2:onCultivation(FID, 0, false, 0, 0.05)
  T.ok("S5d the same for a cultivator", f2.tilledSinceHarvest == true and f2.noTillActive == false)
  local s3, f3 = newSys()
  s3:onCultivation(FID, 0, false, 0, 0)
  T.ok("S5e a tick with no changed area and no residue does not mark the field tilled", f3.tilledSinceHarvest ~= true)
end)

group("S6 setting off (acceptance 12)", function()
  local s, f = newSys({ residueIncorporation = false, plowingBonus = true })
  s:onPlowing(FID, 0.1, false, 0, 0.1)
  T.near("S6a plough, setting off: no residue credit; plough oxidation as today", f.organicMatter, 3.0 - OX.PLOW * 0.1 / 2.0, 1e-9)
  local s2, f2 = newSys({ residueIncorporation = false })
  s2:onCultivation(FID, 0.1, false, 0, 0.1)
  T.near("S6b cultivator, setting off: no residue credit and no oxidation (as today)", f2.organicMatter, 3.0, 1e-9)
  local s3, f3 = newSys({ residueIncorporation = false })
  s3:onSowing(FID, 0.1, nil, 0, 0.1)
  T.near("S6c direct drill, setting off: no residue credit", f3.organicMatter, 3.0, 1e-9)
end)

group("S7 pressure cells on bare ground as today (acceptance 13)", function()
  local zone = SoilConstants.ZONE
  local function cellOf(s, f)
    local key = tostring(math.floor(5 / zone.CELL_SIZE) * 10000 + math.floor(5 / zone.CELL_SIZE))
    return f.zoneData and f.zoneData[key]
  end
  -- As today, a new cell starts from the field value after the field-level reduction above it.
  local s, f = newSys()
  s._lastTillageX, s._lastTillageZ = 5, 5
  s:onPlowing(FID, 0.005, false, 0, 0)
  local c = cellOf(s, f)
  T.ok("S7a plough on bare ground: the zone cell exists", c ~= nil)
  local cf = 0.005 / zone.CELL_AREA_HA
  T.near("S7b plough on bare ground: the cell weed falls as today", c and c.weedPressure or -1,
    math.max(0, f.weedPressure - f.weedPressure * cf), 1e-9)
  -- SF-A3 (#1216): tillage no longer lowers pest pressure by a flat amount; the pass
  -- counts through the pest carry-over's tillage factor (as disease in S7d).
  T.near("S7c plough on bare ground: the cell pest is not lowered by tillage", c and c.pestPressure or -1,
    f.pestPressure, 1e-9)
  -- #1210: tillage no longer lowers disease pressure; burial goes through the worked share.
  T.near("S7d plough on bare ground: the cell disease is not lowered by tillage", c and c.diseasePressure or -1,
    f.diseasePressure, 1e-9)
  T.ok("S7d2 [reached] the plough lowered the field weed value first", f.weedPressure < 50)
  local s2, f2 = newSys()
  s2._lastTillageX, s2._lastTillageZ = 5, 5
  s2:onCultivation(FID, 0.005, false, 0, 0)
  local c2 = cellOf(s2, f2)
  local C = SoilConstants.CULTIVATION
  T.near("S7e cultivator on bare ground: the cell weed falls as today", c2 and c2.weedPressure or -1,
    math.max(0, f2.weedPressure - C.WEED_PRESSURE_REDUCTION * cf), 1e-9)
  T.near("S7f cultivator on bare ground: the cell disease is not lowered by tillage", c2 and c2.diseasePressure or -1,
    f2.diseasePressure, 1e-9)
  local s3, f3 = newSys()
  s3._lastTillageX, s3._lastTillageZ = 5, 5
  local key = tostring(math.floor(5 / zone.CELL_SIZE) * 10000 + math.floor(5 / zone.CELL_SIZE))
  f3.zoneData = { [key] = { weedPressure = 60 } }
  s3:onSowing(FID, 0.005, nil, 0, 0)
  T.near("S7g direct drill on bare ground: the cell weed falls as today", f3.zoneData[key].weedPressure, 60 - 60 * cf, 1e-9)
end)

group("S8 soybean stubble: no residue N (acceptance 9)", function()
  local s, f = newSys()
  s:onCultivation(FID, 0.1, false, 0, 0.3)
  T.near("S8a any residue (soybean included) pays no N", f.nitrogen, 40)
end)

-- =====================================================================
-- H: the hooks (real HookManager, modelled pixel world)
-- =====================================================================
group("H1 stubble: the first pass pays the cleared stubble; the second pays nothing (acceptance 2, 4)", function()
  resetWorld(); fill(0, 6, 0, 20, STUBBLE)
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v, cls = cultivator({ wa(0, 0, 3, 1) })
  pass(v, cls, 0, 3, 0, 10)
  T.eq("H1a pass 1: residue = the stubble pixels the tool cleared (3 x 10)", px(residueSum(sys)), 30)
  T.eq("H1b [reached] the cultivator end hook called onCultivation each tick", #sys.calls, 10)
  sys.calls = {}
  pass(v, cls, 0, 3, 0, 10)
  T.eq("H1c pass 2, same strip, same day: no residue", px(residueSum(sys)), 0)
  T.eq("H1d pass 2 still calls onCultivation (changed area > 0, pressures as today)", #sys.calls, 10)
  g_currentMission.environment.currentDay = 2
  sys.calls = {}
  pass(v, cls, 0, 3, 0, 10)
  T.eq("H1e day 2, same strip: no residue (acceptance 3)", px(residueSum(sys)), 0)
  g_currentMission.environment.currentDay = 1
  T.ok("H1f the parallelograms are set POINT_POINT_POINT", #W.coordTypes > 0 and W.coordTypes[1] == DensityCoordType.POINT_POINT_POINT)
end)

group("H2 bare ground: nothing (acceptance 1)", function()
  resetWorld(); fill(0, 6, 0, 20, BARE)
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v, cls = cultivator({ wa(0, 0, 3, 1) })
  pass(v, cls, 0, 3, 0, 10)
  T.eq("H2a cultivator on bare ground: residue 0", px(residueSum(sys)), 0)
  local p, pcls = plough({ wa(0, 0, 3, 1) })
  pass(p, pcls, 0, 3, 0, 10, FieldGroundType.PLOWED)
  T.eq("H2b plough on bare ground: residue 0", px(residueSum(sys, "plow")), 0)
end)

group("H3 a tool that does not clear pays nothing, however long it stands (acceptance 19)", function()
  resetWorld(); fill(0, 6, 0, 20, STUBBLE)
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local d, dcls = drill({ wa(0, 0, 3, 5) })
  for _ = 1, 50 do tick(d, dcls, nil) end
  T.eq("H3a 50 ticks on stubble with no clear: residue 0", px(residueSum(sys)), 0)
  T.ok("H3b [reached] the sowing hook called onSowing", #sys.calls == 50)
end)

group("H4 wheel tracks in a growing crop are not residue (acceptance 20)", function()
  resetWorld(); fill(0, 6, 0, 20, { crop = "WHEAT", state = 10, ground = raw(FieldGroundType.SOWN) })
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v, cls = cultivator({ wa(0, 0, 3, 1) })
  pass(v, cls, 0, 3, 0, 10)
  T.eq("H4a cut-state wheat on SOWN ground (wheel tracks): residue 0", px(residueSum(sys)), 0)
end)

group("H5 the ground filter uses the raw map values (acceptance 21)", function()
  resetWorld()
  fill(0, 3, 0, 10, { crop = "WHEAT", state = 10, ground = HR })                       -- raw 12
  fill(3, 6, 0, 10, { crop = "WHEAT", state = 10, ground = FieldGroundType.HARVEST_READY }) -- enum number 13 in the map: not harvested ground here
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  groundValueCalls = 0
  local v, cls = cultivator({ wa(0, 0, 6, 1) })
  pass(v, cls, 0, 6, 0, 10)
  T.eq("H5a only the pixels with the raw harvest value count", px(residueSum(sys)), 30)
  T.ok("H5b the raw values come from getFieldGroundValue", groundValueCalls > 0)
  resetWorld(); fill(0, 6, 0, 10, { crop = "MAIZE", state = 10, ground = HRO })
  sys.calls = {}
  pass(v, cls, 0, 6, 0, 10)
  T.eq("H5c HARVEST_READY_OTHER (raw 31) counts too (maize, canola)", px(residueSum(sys)), 60)
end)

group("H6 crops: every cut state counts; forage and root crops do not (acceptance 17)", function()
  resetWorld()
  fill(0, 2, 0, 10, { crop = "MAIZE", state = 9, ground = HRO })
  fill(2, 4, 0, 10, { crop = "MAIZE", state = 10, ground = HRO })
  fill(4, 6, 0, 10, { crop = "CANOLA", state = 11, ground = HRO })
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v, cls = cultivator({ wa(0, 0, 6, 1) })
  pass(v, cls, 0, 6, 0, 10)
  T.eq("H6a maize in both cut states (9 and 10) and canola: all count", px(residueSum(sys)), 60)
  resetWorld()
  fill(0, 3, 0, 10, { crop = "GRASS", state = 8, ground = HR })
  fill(3, 6, 0, 10, { crop = "SUGARBEET", state = 8, ground = HR })
  sys.calls = {}
  pass(v, cls, 0, 6, 0, 10)
  T.eq("H6b a forage cut state and a root crop: residue 0", px(residueSum(sys)), 0)
  resetWorld(); fill(0, 6, 0, 10, { crop = "WHEAT", state = 7, ground = HR })
  sys.calls = {}
  pass(v, cls, 0, 6, 0, 10)
  T.eq("H6c a ripe standing crop (not a cut state) is not residue", px(residueSum(sys)), 0)
end)

group("H7 mulched stubble pays nothing in this build (acceptance 8h)", function()
  resetWorld(); fill(0, 6, 0, 20, { crop = false, state = 0, ground = HR, shred = 1 })
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v, cls = cultivator({ wa(0, 0, 3, 1) })
  pass(v, cls, 0, 3, 0, 10)
  T.eq("H7a no fruit, harvested ground, shred 1, then a cultivator: residue 0", px(residueSum(sys)), 0)
end)

group("H8 tillage leaves the shred mark: a later pass is not residue (wrong build: shred mark alone)", function()
  resetWorld(); fill(0, 6, 0, 20, { crop = "WHEAT", state = 10, ground = HR, shred = 1 })
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v, cls = cultivator({ wa(0, 0, 3, 1) })
  pass(v, cls, 0, 3, 0, 10)
  T.eq("H8a chopped stubble, pass 1: the stubble pays", px(residueSum(sys)), 30)
  sys.calls = {}
  pass(v, cls, 0, 3, 0, 10)
  T.eq("H8b pass 2 (shred still 1, ground worked): residue 0", px(residueSum(sys)), 0)
end)

group("H9 a combination drill pays once (acceptance 16)", function()
  resetWorld(); fill(0, 6, 0, 20, STUBBLE)
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v = { isServer = true, id = 21, rootNode = { x = 0, y = 0, z = 0 },
    spec_cultivator = { workAreaParameters = { lastChangedArea = 100 } },
    spec_sowingMachine = { workAreaParameters = { lastChangedArea = 100, lastStatsArea = 100, seedsFruitType = 1 } },
    spec_workArea = { workAreas = { wa(0, 0, 3, 1) } } }
  v.getIsWorkAreaActive = function(_self, a) return a._active end
  pass(v, { Cultivator, SowingMachine }, 0, 3, 0, 10)
  T.eq("H9a cultivator + seeder on one vehicle: the stubble pays once in total", px(residueSum(sys)), 30)
  local sowFirst = recSys(); newMgr(sowFirst)
  resetWorld(); fill(0, 6, 0, 20, STUBBLE)
  pass(v, { SowingMachine, Cultivator }, 0, 3, 0, 10)
  T.eq("H9b the same with the seeder's events first: once in total", px(residueSum(sowFirst)), 30)
end)

group("H10 residue with no changed area still pays (acceptance 14)", function()
  resetWorld(); fill(0, 6, 0, 20, STUBBLE)
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v, cls = cultivator({ wa(0, 0, 3, 1) }, 0)
  pass(v, cls, 0, 3, 0, 10)
  T.eq("H10a cultivator, lastChangedArea 0, stubble cleared: residue paid", px(residueSum(sys, "cult")), 30)
  resetWorld(); fill(0, 6, 0, 20, STUBBLE)
  local p, pcls = plough({ wa(0, 0, 3, 1) }, 0)
  pass(p, pcls, 0, 3, 0, 10, FieldGroundType.PLOWED)
  T.eq("H10b dedicated plough, lastChangedArea 0, stubble cleared: residue paid", px(residueSum(sys, "plow")), 30)
  sys.calls = {}
  resetWorld(); fill(0, 6, 0, 20, BARE)
  pass(v, cls, 0, 3, 0, 10)
  T.eq("H10c no changed area and no residue: the system is not called", #sys.calls, 0)
end)

group("H11 a pass from stubble into bare ground pays the stubble part (acceptance 7)", function()
  resetWorld(); fill(0, 6, 0, 8, STUBBLE); fill(0, 6, 8, 20, BARE)
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v, cls = cultivator({ wa(0, 0, 3, 1) })
  pass(v, cls, 0, 3, 0, 20)
  T.eq("H11a 8 m of stubble then 12 m bare, 3 m wide: residue = 24 px", px(residueSum(sys)), 24)
end)

group("H12 the end count reuses the start parallelograms", function()
  resetWorld(); fill(0, 6, 0, 20, STUBBLE)
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v, cls = cultivator({ wa(0, 0, 3, 5) })
  -- the tool lifts within the tick and clears nothing: start 15 px, end over the SAME areas 15 px.
  tick(v, cls, function() v.spec_workArea.workAreas[1]._active = false end)
  T.eq("H12a an area that turns off in the tick and clears nothing: residue 0", px(residueSum(sys)), 0)
end)

group("H13 setting off, lifted tool, other land", function()
  resetWorld(); fill(0, 6, 0, 20, STUBBLE)
  local sys = recSys()
  newMgr(sys, { enabled = true, residueIncorporation = false, compactionEnabled = false })
  local hm = newHM(); installAll(hm)
  local v, cls = cultivator({ wa(0, 0, 3, 1) })
  pass(v, cls, 0, 3, 0, 5)
  T.eq("H13a residue setting off: residue 0 (the count does not run)", px(residueSum(sys)), 0)
  newMgr(sys)
  sys.calls = {}
  local lifted = { wa(0, 10, 3, 5, false) }
  local v2, cls2 = cultivator(lifted)
  tick(v2, cls2, function() clearAreas(lifted) end)
  T.eq("H13b a lifted tool (no active work area): residue 0", px(residueSum(sys)), 0)
  local other = recSys(); newMgr(other)
  local hm2 = newHM(function() return 99 end); installAll(hm2)
  local v3, cls3 = cultivator({ wa(3, 0, 3, 1) })
  pass(v3, cls3, 3, 3, 0, 4)
  local fids = {}
  for _, c in ipairs(other.calls) do fids[c.fid] = true end
  T.eq("H13c land of another farm the tool may work (a contract field, contractor access): paid to the farmland under the tool (as today)", px(residueSum(other)), 12)
  T.ok("H13d and to that farmland's record", fids[99] == true)
end)

group("H14 cost: one count per vehicle and tick, start and end", function()
  resetWorld(); fill(0, 6, 0, 20, STUBBLE)
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v = { isServer = true, id = 31, rootNode = { x = 0, y = 0, z = 0 },
    spec_cultivator = { workAreaParameters = { lastChangedArea = 100 } },
    spec_sowingMachine = { workAreaParameters = { lastChangedArea = 100, lastStatsArea = 100, seedsFruitType = 1 } },
    spec_workArea = { workAreas = { wa(0, 0, 3, 1) } } }
  v.getIsWorkAreaActive = function(_self, a) return a._active end
  W.gets = 0
  tick(v, { Cultivator, SowingMachine }, function() clearAreas(v.spec_workArea.workAreas) end)
  local oneTick = W.gets
  local single, scls = cultivator({ wa(0, 10, 3, 1) })
  W.gets = 0
  tick(single, scls, function() clearAreas(single.spec_workArea.workAreas) end)
  T.eq("H14a a two-spec vehicle reads the maps as often as a one-spec vehicle", oneTick, W.gets)
  T.ok("H14b [reached] the count reads the maps", oneTick > 0)
end)

group("H15 harvest stubble is never green manure (D3)", function()
  local hm = newHM()
  local at = {}
  FieldState = { new = function()
    return { update = function(self) self.fruitTypeIndex = at.idx; self.growthState = at.gs; self.groundType = at.gt end }
  end }
  local HRT, HROT, SOWNT = FieldGroundType.HARVEST_READY, FieldGroundType.HARVEST_READY_OTHER, FieldGroundType.SOWN
  at = { idx = 1, gs = 10, gt = HRT }
  T.eq("H15a wheat stubble (cut state on harvested ground): the green-manure probe reads 0", hm:sampleCropBiomassAt(1, 1), 0)
  at = { idx = 2, gs = 9, gt = HROT }
  T.eq("H15b maize stubble (its other cut state, HARVEST_READY_OTHER): 0", hm:sampleCropBiomassAt(1, 1), 0)
  at = { idx = 1, gs = 5, gt = SOWNT }
  T.ok("H15c a standing wheat crop still has biomass (#674 unchanged)", hm:sampleCropBiomassAt(1, 1) > 0)
  at = { idx = 4, gs = 8, gt = HRT }
  T.ok("H15d a mown grass sward (a forage cut state) still has biomass", hm:sampleCropBiomassAt(1, 1) > 0)
  at = { idx = 1, gs = 10, gt = SOWNT }
  T.ok("H15e a wheel track in a growing crop (cut state on SOWN ground) keeps its biomass", hm:sampleCropBiomassAt(1, 1) > 0)
  at = { idx = 2, gs = 11, gt = HROT }
  T.eq("H15f mulched maize stubble (the mulched state on harvested ground): 0, not green manure", hm:sampleCropBiomassAt(1, 1), 0)
  FieldState = nil
end)

group("H16 overlapping work areas count once (the union)", function()
  resetWorld(); fill(0, 10, 0, 20, STUBBLE)
  local sys = recSys(); newMgr(sys); local hm = newHM(); installAll(hm)
  local v = { isServer = true, id = 41, rootNode = { x = 0, y = 0, z = 0 },
    spec_cultivator = { workAreaParameters = { lastChangedArea = 100 } },
    spec_sowingMachine = { workAreaParameters = { lastChangedArea = 100, lastStatsArea = 100, seedsFruitType = 1 } },
    spec_workArea = { workAreas = {} } }
  v.getIsWorkAreaActive = function(_self, a) return a._active end
  local function run(mk)
    sys.calls = {}
    resetWorld(); fill(0, 10, 0, 20, STUBBLE)
    for z = 0, 9 do
      v.spec_workArea.workAreas = mk(z)
      tick(v, { Cultivator, SowingMachine }, function() clearAreas(v.spec_workArea.workAreas) end)
    end
    return px(residueSum(sys))
  end
  T.eq("H16a a cultivator area and a seeding area on the same ground: the stubble pays once", run(function(z) return { wa(0, z, 3, 1), wa(0, z, 3, 1) } end), 30)
  T.eq("H16b two sections side by side: both pay", run(function(z) return { wa(0, z, 3, 1), wa(3, z, 3, 1) } end), 60)
  T.eq("H16c two areas that overlap by 1 m: the union pays (5 m wide)", run(function(z) return { wa(0, z, 3, 1), wa(2, z, 3, 1) } end), 50)
  T.eq("H16d a short area inside a long one: the long one pays", run(function(z) return { wa(0, z, 3, 1), wa(1, z, 1, 0.5) } end), 30)
end)

group("H17 residueUnionParas geometry", function()
  local U = HookManager.residueUnionParas
  local function para(x0, z0, w, len) return { x0, z0, x0 + w, z0, x0, z0 + len } end
  local same = U({ para(0, 0, 3, 1), para(0, 0, 3, 1) })
  T.eq("H17a two equal areas give one parallelogram", #same, 1)
  local side = U({ para(0, 0, 3, 1), para(3, 0, 3, 1) })
  T.eq("H17b two side-by-side areas merge into one parallelogram", #side, 1)
  T.near("H17c and it is 6 m wide", side[1] and (side[1][3] - side[1][1]) or -1, 6, 1e-9)
  local turned = { 0, 0, 0.7071, 0.7071, -0.7071, 0.7071 }
  local mixed = U({ para(0, 0, 3, 1), turned })
  T.eq("H17d an area at another angle is kept as it is", #mixed, 2)
  T.eq("H17e one area is returned unchanged", #U({ para(0, 0, 3, 1) }), 1)
end)

-- =====================================================================
-- E: the hook and the real system together
-- =====================================================================
group("E1 one stubble strip, three tools: paid once, OM only (acceptance 4, 5)", function()
  resetWorld(); fill(0, 6, 0, 40, STUBBLE)
  local s, f = newSys()
  s._lastTillageX, s._lastTillageZ = 1, 1
  newMgr(s); local hm = newHM(); installAll(hm)
  hm._recordTillagePoint = function() end
  local v, cls = cultivator({ wa(0, 0, 3, 1) })
  local omBefore = f.organicMatter
  pass(v, cls, 0, 3, 0, 20)
  local workedHa = 3 * 20 / 10000
  local oxid = OX.CULTIVATOR * (100 / 10000) / 2.0 * 20   -- changed area 100 px a tick, 20 ticks
  local want = omBefore + RI.OM * workedHa / 2.0 - oxid
  T.ok("E1a disc on stubble: field OM gain = residue OM x worked ha / field ha, within 5 %",
    math.abs((f.organicMatter - omBefore + oxid) - RI.OM * workedHa / 2.0) <= 0.05 * RI.OM * workedHa / 2.0)
  T.near("E1b and exactly so here", f.organicMatter, want, 1e-9)
  T.near("E1c no N", f.nitrogen, 40); T.near("E1d no P", f.phosphorus, 30); T.near("E1e no K", f.potassium, 50)
  local omAfterDisc = f.organicMatter
  local p, pcls = plough({ wa(0, 0, 3, 1) })
  s.settings.plowingBonus = false
  pass(p, pcls, 0, 3, 0, 20, FieldGroundType.PLOWED)
  T.near("E1f then a plough on the same strip: no second residue credit (acceptance 5)", f.organicMatter, omAfterDisc, 1e-9)
  local d, dcls = drill({ wa(0, 0, 3, 1) })
  pass(d, dcls, 0, 3, 0, 20, FieldGroundType.DIRECT_SOWN)
  T.near("E1g then a drill: no residue either", f.organicMatter, omAfterDisc, 1e-9)
end)

g_SoilFertilityManager = nil
