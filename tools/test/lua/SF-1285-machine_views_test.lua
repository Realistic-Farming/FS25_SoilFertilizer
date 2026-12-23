-- SF-1285-machine_views_test.lua
--
-- #1285 (decision R-145): two read-only getters on the Soil manager, getSprayerView and
-- getHarvestView, so a companion mod can read the state of the machine the local player
-- drives without reading Soil's HUD objects (private fields, the inline 8 % row filter).
--
-- ENTRY POINT. The real SoilFertilityManager:getSprayerView / :getHarvestView on a manager
-- whose soilHUD, harvesterPanel and sprayerRateManager are the real SoilHUD, SoilHarvesterPanel
-- and SprayerRateManager. The world is the engine's: g_localPlayer, vehicles with the fill unit
-- calls the HUD makes, the fill-type, fruit-type and spray-type managers. Every expected value
-- is what the HUD or the panel returns for the same machine, not a hand-typed copy.
--
-- Groups:
--   S  sprayer view: nil with no machine; the product, rate key, rate values, base rate, rows
--   F  the nutrient row filter: one function, the view uses it
--   W  the panel's draw uses that same function (source witness: the inline filter is gone)
--   T  the target view is a copy, only for the applicator it was built for
--   R  the view reads only: no rate state, no HUD field changes, a new table every call
--   H  harvest view: nil with no combine; crop, tank-less crop, yield estimate, session counters
--   E  a throwing HUD or panel gives nil, never an error to the caller
--
-- Not covered: a running game (the TESTING row and the in-game run), multiplayer.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/utils/SoilUtils.lua, src/SprayerRateManager.lua, src/hooks/HookManager.lua, src/ui/SoilHUD.lua, src/ui/SoilSprayerInfoPanel.lua, src/ui/SoilHarvesterPanel.lua, src/SoilFertilityManager.lua
--!text: src/ui/SoilSprayerInfoPanel.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end
SoilLogger.error = function() end

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " ran to its end without a Lua error (" .. tostring(err) .. ")", false) end
end

-- ── the world ───────────────────────────────────────────────────────────────
FillType = FillType or {}
FillType.UNKNOWN = 0
local UREA   = { name = "UREA",  index = 50, massPerLiter = 0.00077 }
local MAP    = { name = "MAP",   index = 51, massPerLiter = 0.00077 }
local WHEAT  = { name = "WHEAT", index = 60, massPerLiter = 0.00079 }
local BARLEY = { name = "BARLEY", index = 61, massPerLiter = 0.00069 }
local DIESEL = { name = "DIESEL", index = 70, massPerLiter = 0.00083 }
local FT_BY_INDEX = { [50] = UREA, [51] = MAP, [60] = WHEAT, [61] = BARLEY, [70] = DIESEL }
local FT_BY_NAME = { UREA = UREA, MAP = MAP, WHEAT = WHEAT, BARLEY = BARLEY, DIESEL = DIESEL }
g_fillTypeManager = { getFillTypeByIndex = function(_, i) return FT_BY_INDEX[i] end,
                      getFillTypeByName  = function(_, n) return FT_BY_NAME[n] end }
g_sprayTypeManager = { getSprayTypeByFillTypeIndex = function(_, i)
  if i == 50 or i == 51 then return { litersPerSecond = 0.02 } end end }
-- fruit types: WHEAT has literPerSqm 1.2 and a yield scale at growth state 7 only
local FRUIT = {
  [60] = { literPerSqm = 1.2, yieldScales = { [7] = 1.0 }, name = "WHEAT" },
  [61] = { literPerSqm = 1.1, yieldScales = { [7] = 1.0 }, name = "BARLEY" },
}
g_fruitTypeManager = {
  getFruitTypeByFillTypeIndex = function(_, i) return FRUIT[i] end,
  getFruitTypeByIndex = function(_, i) return FRUIT[i] end,
}

-- the map's native rate: HookManager asks the engine; the bench models it as 100 L/ha
HookManager.getNativeSprayRatePerHa = function(_, idx) return (idx == 50 or idx == 51) and 100 or nil end

local function newSprayer(id, ftIndex, level)
  local v = { id = id, spec_sprayer = { workAreaParameters = { sprayFillType = ftIndex } } }
  v.rootVehicle = v
  v.getSprayerFillUnitIndex = function() return 1 end
  v.getFillUnitFillType = function() return ftIndex or 0 end
  v.getFillUnitLastValidFillType = function() return ftIndex or 0 end
  v.getFillUnitFillLevel = function() return level or (ftIndex and 500 or 0) end
  return v
end

local function newCombine(ftIndex, level)
  local c = { id = 900, spec_combine = {}, rootNode = 1 }
  c.getFillUnits = function() return { {} } end
  c.getFillUnitCapacity = function() return 10000 end
  c.getFillUnitFillType = function() return ftIndex or FillType.UNKNOWN end
  c.getFillUnitFillLevel = function() return level or 0 end
  return c
end

local settings = { enabled = true, autoRateControl = false, hudPosition = 1, replenishmentRate = 3 }
local function world(vehicle)
  g_server = {}
  g_currentMission = { time = 1000 }
  local rm = SprayerRateManager.new()
  g_localPlayer = vehicle and {
    getIsInVehicle = function() return true end, getCurrentVehicle = function() return vehicle end,
  } or { getIsInVehicle = function() return false end, getCurrentVehicle = function() return nil end }
  local hud = SoilHUD.new({}, settings)
  local hp = SoilHarvesterPanel.new({}, settings)
  local mgr = setmetatable({ soilHUD = hud, harvesterPanel = hp, sprayerRateManager = rm },
                           { __index = SoilFertilityManager })
  g_SoilFertilityManager = mgr
  return mgr, hud, hp, rm
end

local function names(rows) return table.concat(rows or {}, ",") end

-- =====================================================================
-- S: sprayer view
-- =====================================================================
group("S none", function()
  local mgr = world(nil)
  T.eq("S1 player not in a vehicle: nil", mgr:getSprayerView(), nil)
  g_localPlayer = nil
  T.eq("S2 no local player (a dedicated server): nil", mgr:getSprayerView(), nil)
  local tractor = { id = 5, rootVehicle = nil }
  local m2 = world(tractor)
  T.eq("S3 a vehicle that is no applicator: nil", m2:getSprayerView(), nil)
  local m3 = world(newSprayer(10, 50))
  m3.soilHUD = nil
  T.eq("S4 no HUD (a server manager): nil", m3:getSprayerView(), nil)
end)

group("S urea", function()
  local sp = newSprayer(4242, 50)
  local mgr, hud, _, rm = world(sp)
  rm:setIndex(4242, 9)
  rm:setAutoMode(4242, true)
  local v = mgr:getSprayerView()
  T.ok("S5 [reached] a view is returned", v ~= nil)
  v = v or {}
  T.eq("S6 vehicle is the applicator", v.vehicle, hud:getCurrentSprayer())
  T.eq("S7 rate key is the vehicle id", v.rateVehicleId, 4242)
  T.eq("S8 product name", v.fillTypeName, hud:getSprayerFillType(sp).name)
  T.eq("S9 product index", v.fillTypeIndex, hud:getSprayerFillType(sp).index)
  T.eq("S10 rate index is the manager's", v.rateIndex, rm:getIndex(4242))
  T.eq("S11 rate index was the one set", v.rateIndex, 9)
  T.eq("S12 rate multiplier is the manager's", v.rateMultiplier, rm:getMultiplier(4242))
  T.eq("S13 auto mode is the manager's", v.autoMode, true)
  local base = hud:getRateConfig(hud:getSprayerFillType(sp), sp)
  T.ok("S14 the bench map gives a base rate", base ~= nil)
  T.eq("S15 base rate value equals the HUD's", v.baseRate and v.baseRate.value, base and base.value)
  T.eq("S16 base rate unit equals the HUD's", v.baseRate and v.baseRate.unit, base and base.unit)
  T.eq("S17 UREA carries N only", names(v.nutrientRows), "N")
end)

group("S base rate copy", function()
  -- the map's rate table is the HUD's to keep: the view copies it
  local shared = { value = 111, unit = "dry" }
  local saved = HookManager.getMapBaseRate
  HookManager.getMapBaseRate = function() return shared end
  local mgr = world(newSprayer(6, 50))
  local v = mgr:getSprayerView()
  HookManager.getMapBaseRate = saved
  T.eq("S18 the base rate value is the map's", v and v.baseRate and v.baseRate.value, 111)
  T.ok("S18b the base rate is a copy, not the map's table", v and v.baseRate ~= shared)
end)

group("S rate off the default", function()
  -- the unchanged default for an applicator nobody set
  local mgr, _, _, rm = world(newSprayer(77, 50))
  local v = mgr:getSprayerView()
  T.eq("S19 default index", v and v.rateIndex, SoilConstants.SPRAYER_RATE.DEFAULT_INDEX)
  T.eq("S20 default multiplier", v and v.rateMultiplier, rm:getMultiplier(77))
  T.eq("S21 auto off by default", v and v.autoMode, false)
end)

group("S no product", function()
  local mgr = world(newSprayer(8, nil))
  local v = mgr:getSprayerView()
  T.ok("S22 [reached] an empty applicator still gives a view", v ~= nil)
  T.eq("S23 no product name", v and v.fillTypeName, nil)
  T.eq("S24 no product index", v and v.fillTypeIndex, nil)
  T.eq("S25 no rows", v and names(v.nutrientRows), "")
  T.eq("S26 no base rate", v and v.baseRate, nil)
  T.eq("S27 rate fields still read", v and v.rateIndex, SoilConstants.SPRAYER_RATE.DEFAULT_INDEX)
end)

group("S separate tanker", function()
  -- a boom on a tractor: the rate key is the root vehicle (#754)
  local root = { id = 31 }
  local boom = newSprayer(32, 50)
  boom.rootVehicle = root
  local mgr, _, _, rm = world(boom)
  rm:setIndex(31, 7)
  rm:setIndex(32, 3)
  local v = mgr:getSprayerView()
  T.eq("S28 rate key is the root vehicle's id", v and v.rateVehicleId, 31)
  T.eq("S29 the rate read is the root's", v and v.rateIndex, 7)
  local orphan = newSprayer(33, 50)
  orphan.rootVehicle = { }  -- a root with no id
  local m2 = world(orphan)
  T.eq("S30 a root with no id keys 0, as the HUD does", m2:getSprayerView().rateVehicleId, 0)
  local anon = newSprayer(nil, 50)
  anon.id = nil
  local m3 = world(anon)
  local av = m3:getSprayerView()
  T.eq("S31 an applicator with no id keys 0 (the HUD's key), not nil", av and av.rateVehicleId, 0)
end)

-- =====================================================================
-- F: the row filter
-- =====================================================================
group("F", function()
  local rows = SoilSprayerInfoPanel.activeNutrientRows(SoilConstants.FERTILIZER_PROFILES.MAP)
  T.eq("F1 MAP (N 11, P 111): the trace N row is filtered", #rows == 1 and rows[1].label or names({ #rows }), "P")
  local npk = SoilSprayerInfoPanel.activeNutrientRows(SoilConstants.FERTILIZER_PROFILES.FERTILIZER)
  local l = {}
  for _, r in ipairs(npk) do l[#l + 1] = r.label end
  T.eq("F2 an NPK product shows N, P, K", names(l), "N,P,K")
  T.eq("F3 no profile: no rows", #SoilSprayerInfoPanel.activeNutrientRows(nil), 0)
  T.eq("F4 an empty profile: no rows", #SoilSprayerInfoPanel.activeNutrientRows({}), 0)
  -- the boundary: exactly 20 % of the primary stays, just under goes
  local edge = SoilSprayerInfoPanel.activeNutrientRows({ N = 100, P = 20, K = 19.99 })
  local e = {}
  for _, r in ipairs(edge) do e[#e + 1] = r.label end
  T.eq("F5 exactly 20 % stays, below 20 % goes", names(e), "N,P")
  local lime = SoilSprayerInfoPanel.activeNutrientRows(SoilConstants.FERTILIZER_PROFILES.LIME)
  T.eq("F6 lime shows pH", lime[1] and lime[1].label, "pH")
  -- the view uses it
  local mgr = world(newSprayer(1, 51))
  T.eq("F7 the view's rows for MAP equal the filter's", names(mgr:getSprayerView().nutrientRows), "P")
  local m2 = world(newSprayer(1, 50))
  local ur = m2:getSprayerView()
  T.eq("F8 the view's rows for UREA", names(ur.nutrientRows), "N")
  -- a product with no profile (diesel in a tank, say): a name and no rows
  FT_BY_INDEX[70] = DIESEL
  local m3 = world(newSprayer(1, 70))
  local dv = m3:getSprayerView()
  T.eq("F9 a product with no Soil profile: its name, no rows", (dv and dv.fillTypeName or "?") .. "|" .. names(dv and dv.nutrientRows), "DIESEL|")
end)

-- =====================================================================
-- T: the target view
-- =====================================================================
group("T", function()
  local sp = newSprayer(4, 50)
  local mgr, hud = world(sp)
  hud._cachedSprayer = sp
  hud._cachedTargetView = { kind = "ready", line = "L", rows = { { text = "a" }, { text = "b" } } }
  local v = mgr:getSprayerView()
  T.eq("T1 the cached target view is returned", v.targetView and v.targetView.kind, "ready")
  T.ok("T2 it is a copy (top table)", v.targetView ~= hud._cachedTargetView)
  T.ok("T3 it is a copy (rows)", v.targetView.rows ~= hud._cachedTargetView.rows)
  v.targetView.rows[1].text = "changed"
  v.targetView.kind = "x"
  T.eq("T4 a caller's edit does not reach the HUD (row)", hud._cachedTargetView.rows[1].text, "a")
  T.eq("T5 nor the HUD's kind", hud._cachedTargetView.kind, "ready")
  -- built for another applicator: not offered
  hud._cachedSprayer = newSprayer(5, 50)
  T.eq("T6 a view built for another applicator is not returned", mgr:getSprayerView().targetView, nil)
  hud._cachedSprayer = sp
  hud._cachedTargetView = nil
  T.eq("T7 no cached view: nil", mgr:getSprayerView().targetView, nil)
  -- only plain data goes out
  local engineObj = setmetatable({ id = 1 }, { __index = {} })
  local deep = { l1 = { l2 = { l3 = { l4 = { l5 = { l6 = { l7 = { l8 = "deep" } } } } } } } }
  local shared = { n = 1 }
  local cyc = { kind = "ready", vehicle = engineObj, fn = function() end, deep = deep, a = shared, b = shared }
  cyc.self = cyc
  hud._cachedTargetView = cyc
  local c = mgr:getSprayerView().targetView
  T.ok("T8 [reached] a cyclic view is copied without hanging", c ~= nil and c.kind == "ready")
  T.eq("T9 an object with a metatable is left out, not handed over", c and c.vehicle, nil)
  T.eq("T10 a function is left out", c and c.fn, nil)
  T.ok("T11 a table deeper than the limit is left out, never the live one", c and c.deep.l1.l2.l3.l4.l5 ~= nil and c.deep.l1.l2.l3.l4.l5.l6 == nil)
  T.ok("T12 a cycle points at the copy, not the HUD's table", c and c.self == c)
  T.ok("T13 a shared child stays shared in the copy, and is not the HUD's", c and c.a == c.b and c.a ~= shared)
  T.eq("T14 and the HUD's own view is untouched", cyc.vehicle, engineObj)
end)

-- =====================================================================
-- R: reads only
-- =====================================================================
group("R", function()
  local sp = newSprayer(4, 50)
  local mgr, hud, hp, rm = world(sp)
  rm:setIndex(4, 5)
  hud._cachedSprayer = sp
  hud._cachedTargetView = { kind = "ready", rows = {} }
  local function snap()
    local parts = {}
    for k, x in pairs(rm.vehicleRates) do parts[#parts + 1] = "r" .. k .. "=" .. x end
    for k, x in pairs(rm.vehicleAutoModes) do parts[#parts + 1] = "a" .. k .. "=" .. tostring(x) end
    parts[#parts + 1] = "tv=" .. tostring(hud._cachedTargetView) .. " cs=" .. tostring(hud._cachedSprayer)
    parts[#parts + 1] = "sess=" .. tostring(hp._sessGrainL) .. "/" .. tostring(hp._lastHarvFId)
    table.sort(parts)
    return table.concat(parts, ";")
  end
  local before = snap()
  local a, b = mgr:getSprayerView(), mgr:getSprayerView()
  mgr:getHarvestView()
  T.eq("R1 two calls change no rate state and no HUD field", snap(), before)
  T.ok("R2 a new table each call", a ~= b)
  T.ok("R3 and a new rows table each call", a.nutrientRows ~= b.nutrientRows)
  a.nutrientRows[1] = "Z"
  T.eq("R4 editing a returned table changes nothing for the next call", names(mgr:getSprayerView().nutrientRows), "N")
  -- an applicator nobody has set a rate for gets no rate entry from the read
  local m2, _, _, rm2 = world(newSprayer(99, 50))
  m2:getSprayerView()
  T.eq("R5 a read does not create a rate entry", rm2.vehicleRates[99], nil)
end)

-- =====================================================================
-- H: harvest view
-- =====================================================================
group("H none", function()
  local mgr = world(nil)
  T.eq("H1 not in a vehicle: nil", mgr:getHarvestView(), nil)
  local m2 = world({ id = 3 })
  T.eq("H2 not a combine: nil", m2:getHarvestView(), nil)
  local m3 = world(newCombine(60, 100))
  m3.harvesterPanel = nil
  T.eq("H3 no panel: nil", m3:getHarvestView(), nil)
end)

group("H crop", function()
  local c = newCombine(60, 1500)
  local mgr, _, hp = world(c)
  hp._cachedCombine = c
  hp._fieldInfo = { growthState = 7, yieldEfficiency = 100 }
  hp._sessGrainL, hp._lastHarvFId = 2500, 12
  local v = mgr:getHarvestView()
  T.ok("H4 [reached] a view is returned", v ~= nil)
  v = v or {}
  T.eq("H5 vehicle is the combine", v.vehicle, c)
  T.eq("H6 crop name from the tank", v.cropFillTypeName, "WHEAT")
  T.eq("H7 crop index", v.cropFillTypeIndex, 60)
  local want = hp:computeYieldEstimate(WHEAT, hp._fieldInfo)
  T.ok("H8 the panel computes an estimate here", want ~= nil and want > 0)
  T.eq("H9 yield estimate equals the panel's", v.yieldEstimate, want)
  T.eq("H10 session litres", v.sessionGrainLitres, 2500)
  T.eq("H11 session field", v.sessionFieldId, 12)
  -- the panel never scanned this combine: its counter belongs to a past harvest
  hp._cachedCombine = newCombine(60, 1)
  local past = mgr:getHarvestView()
  T.ok("H11b [reached] the view is still returned", past ~= nil and past.cropFillTypeName == "WHEAT")
  T.eq("H11c a past harvest's litres are not reported for this combine", past and past.sessionGrainLitres, nil)
  T.eq("H11d nor its field", past and past.sessionFieldId, nil)
end)

group("H no estimate", function()
  local c = newCombine(60, 1500)
  local mgr, _, hp = world(c)
  hp._cachedCombine = c
  hp._fieldInfo = nil
  T.eq("H12 no field info: crop reported, estimate nil", (mgr:getHarvestView().cropFillTypeName or "?") .. "|" .. tostring(mgr:getHarvestView().yieldEstimate), "WHEAT|nil")
  -- field info left from another combine is not used
  local other = newCombine(60, 10)
  hp._cachedCombine = other
  hp._fieldInfo = { growthState = 7, yieldEfficiency = 100 }
  T.eq("H13 field info of another combine gives no estimate", mgr:getHarvestView().yieldEstimate, nil)
  hp._cachedCombine = c
  hp._fieldInfo = { growthState = 7, yieldEfficiency = 0 }
  T.eq("H14 zero yield efficiency: a zero estimate, no error", mgr:getHarvestView().yieldEstimate, 0)
  hp._fieldInfo = { growthState = 3 }
  T.eq("H15 an unripe state has no yield scale: nil", mgr:getHarvestView().yieldEstimate, nil)
end)

group("H no crop", function()
  -- empty tank, no cutter, no field: the view still names the combine
  local c = newCombine(nil, 0)
  local mgr, _, hp = world(c)
  hp._cachedCombine = c
  local v = mgr:getHarvestView()
  T.ok("H16 [reached] an empty combine still gives a view", v ~= nil)
  T.eq("H17 no crop name", v and v.cropFillTypeName, nil)
  T.eq("H18 no estimate", v and v.yieldEstimate, nil)
  T.eq("H19 session litres is the panel's start value", v and v.sessionGrainLitres, 0)
  T.eq("H20 session field is nil before any field", v and v.sessionFieldId, nil)
  -- no tank, crop from the field's last crop, as the panel does
  hp._fieldInfo = { lastCrop = "BARLEY", growthState = 7 }
  local v2 = mgr:getHarvestView()
  T.eq("H21 the crop falls back like the panel's", v2.cropFillTypeName, hp:getCropFillType(c, hp:getGrainTank(c)).name)
  -- a combine seen through an attached header of the tractor
  local tractor = { id = 8, spec_attacherJoints = { attachedImplements = { { object = c } } } }
  local m3 = world(tractor)
  T.eq("H22 a combine behind another vehicle is found", m3:getHarvestView() and m3:getHarvestView().vehicle, c)
end)

-- =====================================================================
-- E: errors
-- =====================================================================
group("E", function()
  local mgr, hud, hp = world(newSprayer(1, 50))
  hud.getSprayerFillType = function() error("boom") end
  T.eq("E1 a throwing HUD: nil, no error", mgr:getSprayerView(), nil)
  local m2, _, hp2 = world(newCombine(60, 10))
  hp2.getGrainTank = function() error("boom") end
  T.eq("E2 a throwing panel: nil, no error", m2:getHarvestView(), nil)
  local m3 = world(newSprayer(1, 50))
  m3.sprayerRateManager = nil
  local v = m3:getSprayerView()
  T.eq("E3 no rate manager: a view with no rate fields", v and (tostring(v.rateIndex) .. tostring(v.autoMode)), "nilnil")
  HookManager_saved = HookManager
  local sav = HookManager.getMapBaseRate
  HookManager.getMapBaseRate = nil
  local m4 = world(newSprayer(1, 50))
  T.eq("E4 no map rate function: the view has no base rate", m4:getSprayerView() and m4:getSprayerView().baseRate, nil)
  HookManager.getMapBaseRate = sav
  -- a failing view is logged once per getter, and still returns nil
  local warned = 0
  local savedWarn = SoilLogger.warning
  SoilLogger.warning = function() warned = warned + 1 end
  SoilFertilityManager._viewFailedLogged = nil
  local m5, hud5 = world(newSprayer(1, 50))
  hud5.getSprayerFillType = function() error("boom") end
  m5:getSprayerView(); m5:getSprayerView(); m5:getSprayerView()
  T.eq("E5 three failures log once", warned, 1)
  local m6, _, hp6 = world(newCombine(60, 10))
  hp6.getGrainTank = function() error("boom") end
  m6:getHarvestView(); m6:getHarvestView()
  T.eq("E6 the other getter logs its own first failure once", warned, 2)
  SoilLogger.warning = savedWarn
  SoilFertilityManager._viewFailedLogged = nil
end)

-- =====================================================================
-- W: the panel's draw shares the filter
-- =====================================================================
group("W", function()
  local text = ((SOURCE_TEXT and SOURCE_TEXT["src/ui/SoilSprayerInfoPanel.lua"]) or ""):gsub("\r\n", "\n")
  local function count(needle)
    local n, from = 0, 1
    while true do
      local k = text:find(needle, from, true)
      if k == nil then return n end
      n, from = n + 1, k + 1
    end
  end
  T.eq("W1 draw takes its rows from activeNutrientRows", count("local activeRows = SoilSprayerInfoPanel.activeNutrientRows(profile, fillType and fillType.name)"), 1)
  T.eq("W2 the trace filter is written once, in that function", count("maxProfileVal * 0.2"), 1)
end)
