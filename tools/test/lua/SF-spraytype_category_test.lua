-- SF-spraytype_category_test.lua: a fill type in the FERTILIZER or LIQUIDFERTILIZER
-- category gets a spray type on every fertilizer slot, also when no name list names it.
--
-- THE BUG. HookManager:installSprayTypeEffectsHook injected a fixed list of names into
-- every sprayType.fillTypes that holds FERTILIZER or LIQUIDFERTILIZER. A fill type that
-- another mod (or fillTypes.xml) put in the category but that the list did not name got
-- a tank slot (the FillUnit hook is category based) and no spray type. Then
-- Sprayer:getActiveSprayType() (Sprayer.lua:614, name match, no catch-all) returned
-- nil, so nothing was applied and no effect showed.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/hooks/HookManager.lua

local saved = {
  g_fillTypeManager = g_fillTypeManager, g_currentMission = g_currentMission,
  Sprayer = Sprayer, FillTypeManager = FillTypeManager, Utils = Utils,
}

-- Engine Utils.appendedFunction (the prelude has none).
Utils = Utils or {}
if not Utils.appendedFunction then
  Utils.appendedFunction = function(old, new)
    return function(...) local r = old(...); new(...); return r end
  end
end

local IDX = { FERTILIZER = 1, LIQUIDFERTILIZER = 2, HERBICIDE = 3, UREA = 51, UAN32 = 52,
              MODSOLID = 70, MODLIQUID = 71, MANURE = 5, LIQUIDMANURE = 6, DIGESTATE = 7, LIME = 8,
              LATESOLID = 72 }
local NAME = {}
for n, i in pairs(IDX) do NAME[i] = n end

-- Model of the engine FillTypeManager category API (FillTypeManager.lua:329-420).
FillTypeManager = {}
FillTypeManager.addFillTypeToCategory = function(self, fillTypeIndex, categoryIndex)
  self.byCategory[self.categories[categoryIndex]][fillTypeIndex] = true
  return true
end
local fm = setmetatable({
  categories = { "FERTILIZER", "LIQUIDFERTILIZER" },
  byCategory = {
    FERTILIZER = { [IDX.FERTILIZER] = true, [IDX.UREA] = true, [IDX.MODSOLID] = true,
                   [IDX.MANURE] = true, [IDX.LIME] = true },
    LIQUIDFERTILIZER = { [IDX.LIQUIDFERTILIZER] = true, [IDX.UAN32] = true, [IDX.MODLIQUID] = true,
                         [IDX.LIQUIDMANURE] = true, [IDX.DIGESTATE] = true },
  },
}, { __index = FillTypeManager })
fm.getFillTypeIndexByName = function(_self, name) return IDX[string.upper(name)] end
fm.getFillTypeNamesByCategoryNamesList = function(self, list)
  local out = {}
  for _, c in ipairs(list) do
    for idx in pairs(self.byCategory[string.upper(c)] or {}) do out[#out + 1] = NAME[idx] end
  end
  table.sort(out)
  return out
end
g_fillTypeManager = fm

-- Engine Sprayer:getActiveSprayType / getIsSprayTypeActive (Sprayer.lua:614-636), same logic.
Sprayer = { onLoad = function() end }
local function activeSprayType(vehicle, fillTypeName)
  local current = IDX[fillTypeName]
  for _, st in ipairs(vehicle.spec_sprayer.sprayTypes) do
    local hit = false
    for _, n in ipairs(st.fillTypes) do
      if current == g_fillTypeManager:getFillTypeIndexByName(n) then hit = true end
    end
    if hit then return st end
  end
  return nil
end

local function sprayer()
  return { spec_sprayer = { sprayTypes = {
    { id = "herbicide", fillTypes = { "HERBICIDE" } },
    { id = "liquid",    fillTypes = { "LIQUIDFERTILIZER" } },
    { id = "solid",     fillTypes = { "FERTILIZER" } },
  } } }
end

local loaded = { sprayer(), sprayer() }
g_currentMission = { vehicleSystem = { vehicles = loaded } }

local hm = setmetatable({ hooks = {} }, { __index = HookManager })
T.eq("SC0: the spray type effects hook installs", hm:installSprayTypeEffectsHook(), true)
local function id(v, ft) local st = activeSprayType(v, ft); return st and st.id end

-- THE BUG: category members that no name list names, on a vehicle already loaded.
T.eq("SC1: a solid in the FERTILIZER category gets the solid slot (loaded vehicle)", id(loaded[1], "MODSOLID"), "solid")
T.eq("SC2: a liquid in the LIQUIDFERTILIZER category gets the liquid slot (loaded vehicle)", id(loaded[1], "MODLIQUID"), "liquid")

-- A vehicle that loads after the hook goes through Sprayer.onLoad.
local fresh = sprayer()
Sprayer.onLoad(fresh)
T.eq("SC3: a solid in the category gets the solid slot (new vehicle)", id(fresh, "MODSOLID"), "solid")
T.eq("SC4: a liquid in the category gets the liquid slot (new vehicle)", id(fresh, "MODLIQUID"), "liquid")

-- The name lists stay as the floor (UREA, UAN32 are listed and also in the category).
T.eq("SC5: a listed solid keeps its slot", id(fresh, "UREA"), "solid")
T.eq("SC6: a listed liquid keeps its slot", id(fresh, "UAN32"), "liquid")
IDX.POTASH = 60; NAME[60] = "POTASH"
T.eq("SC7: a listed name that is NOT in the category still gets its slot", id(fresh, "POTASH"), "solid")

-- Own slots and the manure and lime rules.
T.eq("SC8: HERBICIDE keeps its own slot", id(fresh, "HERBICIDE"), "herbicide")
T.eq("SC9: MANURE is never injected", id(fresh, "MANURE"), nil)
T.eq("SC10: LIQUIDMANURE is never injected", id(fresh, "LIQUIDMANURE"), nil)
T.eq("SC11: DIGESTATE is never injected", id(fresh, "DIGESTATE"), nil)
T.eq("SC12: LIME is never injected", id(fresh, "LIME"), nil)
T.eq("SC13: the herbicide slot is not given the category types", #fresh.spec_sprayer.sprayTypes[1].fillTypes, 1)

-- Twice is the same as once.
local n = #fresh.spec_sprayer.sprayTypes[3].fillTypes
Sprayer.onLoad(fresh)
T.eq("SC14: patching a vehicle twice adds nothing", #fresh.spec_sprayer.sprayTypes[3].fillTypes, n)

-- Late registration: a type added to the category after the hook ran reaches loaded vehicles.
T.eq("SC15: before registration the late type has no slot", id(loaded[2], "LATESOLID"), nil)
local addResult = fm:addFillTypeToCategory(IDX.LATESOLID, 1)
T.eq("SC16: a type added to FERTILIZER later gets the solid slot on a loaded vehicle", id(loaded[2], "LATESOLID"), "solid")
T.eq("SC24: the engine still gets the return value of addFillTypeToCategory (FillTypeManager.lua:158 reads it)", addResult, true)

-- No category API (older or stripped manager): the name floor still works, no error.
do
  g_fillTypeManager = setmetatable({ getFillTypeIndexByName = fm.getFillTypeIndexByName }, {})
  local v = sprayer()
  local ok, err = pcall(Sprayer.onLoad, v)
  T.ok("SC17: no category API does not raise (" .. tostring(err) .. ")", ok)
  g_fillTypeManager = fm
  T.eq("SC18: the name floor still applies without the category API", id(v, "UREA"), "solid")
end

-- A category lookup that raises must not break a vehicle load.
do
  g_fillTypeManager = setmetatable({ getFillTypeIndexByName = fm.getFillTypeIndexByName,
    getFillTypeNamesByCategoryNamesList = function() error("category lookup failed", 0) end }, {})
  local v = sprayer()
  local ok, err = pcall(Sprayer.onLoad, v)
  T.ok("SC19: a raising category lookup does not raise (" .. tostring(err) .. ")", ok)
  T.eq("SC20: the name floor still applies when the category lookup raises", id(v, "UREA"), "solid")
  g_fillTypeManager = fm
end

-- A category type the vehicle lists in a slot of its own keeps that slot only.
do
  local v = { spec_sprayer = { sprayTypes = {
    { id = "own",   fillTypes = { "MODLIQUID" } },
    { id = "liquid", fillTypes = { "LIQUIDFERTILIZER" } },
  } } }
  Sprayer.onLoad(v)
  T.eq("SC21: a category type with its own slot is not also put in the boom slot", id(v, "MODLIQUID"), "own")
  T.eq("SC22: and the boom slot does not list it", #v.spec_sprayer.sprayTypes[2].fillTypes > 0 and
    (function() for _, n in ipairs(v.spec_sprayer.sprayTypes[2].fillTypes) do if n == "MODLIQUID" then return true end end return false end)(), false)
end

do
  local v = { spec_sprayer = { sprayTypes = {
    { id = "solid", fillTypes = { "FERTILIZER" } },
    { id = "own",   fillTypes = { "MODSOLID" } },
  } } }
  Sprayer.onLoad(v)
  T.eq("SC23: a solid category type with its own slot keeps that slot", id(v, "MODSOLID"), "own")
end

g_fillTypeManager, g_currentMission = saved.g_fillTypeManager, saved.g_currentMission
Sprayer, FillTypeManager, Utils = saved.Sprayer, saved.FillTypeManager, saved.Utils
