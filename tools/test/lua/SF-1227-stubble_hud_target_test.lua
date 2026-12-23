-- SF-1227-stubble_hud_target_test.lua: on stubble the field info must show the target AUTO
-- builds to, not the harvested crop's row.
--   getFieldInfo read the crop at the field centre and only checked that a fruit was there,
--   so cut stubble still returned the harvested crop's cropTargets (potato K 80). AUTO reads
--   a cut or withered state as no crop and builds P and K to the default row (K 40). The
--   field info now asks the same function AUTO asks (TargetFootprint.isLivingCrop).
-- Driven through the real getFieldInfo. Modelled, not real: FieldState:update (the density
-- map read), the fruit type's getIsCut and getIsWithered (the state tests of FruitTypeDesc).
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua

SoilLogger.debug = function() end

local POTATO, WHEAT, GRASS = 11, 12, 13
local descs = {
  [POTATO] = { name = "POTATO", getIsCut = function(_, g) return g == 8 end,
               getIsWithered = function(_, g) return g == 9 end },
  [WHEAT]  = { name = "WHEAT",  getIsCut = function(_, g) return g == 8 end,
               getIsWithered = function(_, g) return g == 9 end },
  [GRASS]  = { name = "GRASS",  getIsCut = function(_, g) return g == 8 end,
               getIsWithered = function(_, g) return g == 9 end },
}
FruitType = FruitType or { UNKNOWN = 0 }
FruitType.UNKNOWN = 0
local GROUND = { fruit = 0, growth = 0 }
FieldState = {
  new = function() return setmetatable({ fruitTypeIndex = 0, growthState = 0 }, { __index = FieldState }) end,
  update = function(self, _x, _z) self.fruitTypeIndex, self.growthState = GROUND.fruit, GROUND.growth end,
}
g_fruitTypeManager = { getFruitTypeByIndex = function(_, i) return descs[i] end,
                       getFruitTypeByName = function(_, n) return { name = n } end }
g_fieldManager = { fields = { { farmland = { id = 1 }, posX = 10, posZ = 10 } } }

local function newSys(field)
  local s = setmetatable({ fieldData = { [1] = field }, settings = {} }, { __index = SoilFertilitySystem })
  -- the real crop-key resolver AUTO uses (it reads no instance state)
  s.targetApplication = { cropKeyForDesc = function(_, desc) return TargetApplication.cropKeyForDesc(nil, desc) end }
  s.getOrCreateField = function(self, id) return self.fieldData[id] end
  return s
end
local function info(field, fruit, growth)
  GROUND.fruit, GROUND.growth = fruit, growth
  return newSys(field):getFieldInfo(1)
end
local function newField(extra)
  local f = { lastHarvest = 0, fieldArea = 1.0, nitrogen = 50, phosphorus = 40, potassium = 45, pH = 6.5, organicMatter = 3 }
  for k, v in pairs(extra or {}) do f[k] = v end
  return f
end
local T_ALL = SoilConstants.CROP_NUTRIENT_TARGETS
local BUILD = SoilConstants.SF73_BARE_BUILD.targets

-- A. the shared decision (a missing function reads as a failed check, not a crash)
local living = TargetFootprint.isLivingCrop or function() return nil end
T.ok("A1 growing crop is living", living(descs[POTATO], 4) == true)
T.ok("A2 cut state is not living", living(descs[POTATO], 8) == false)
T.ok("A3 withered state is not living", living(descs[POTATO], 9) == false)
T.ok("A4 growth 0 is not living", living(descs[POTATO], 0) == false)

-- B. potato stubble: the build row, not the potato row
do
  local i = info(newField({ lastCrop = "POTATO" }), POTATO, 8)
  T.ok("B0 a table comes back", i ~= nil and i.cropTargets ~= nil)
  T.ok("B1 potato stubble shows the build window", i.cropTargets == BUILD)
  T.eq("B2 K opt is the build 40, not the potato row", i.cropTargets and i.cropTargets.K.opt, T_ALL.default.K.opt)
  T.ok("B3 the potato row differs from the build row (not vacuous)", T_ALL.potato ~= nil
       and T_ALL.potato.K.opt ~= BUILD.K.opt)
end
-- C. withered remains: the same
do
  local i = info(newField({ lastCrop = "WHEAT" }), WHEAT, 9)
  T.ok("C1 withered crop shows the build window", i.cropTargets == BUILD)
end
-- D. a growing crop keeps its own row
do
  local i = info(newField({ lastCrop = "POTATO" }), POTATO, 4)
  T.ok("D1 growing potato keeps the potato row", i.cropTargets == T_ALL.potato)
  local w = info(newField({}), WHEAT, 3)
  T.ok("D2 growing wheat keeps the wheat row", w.cropTargets == T_ALL.wheat)
end
-- E. no fruit at the centre: unchanged (sown crop, then last crop)
do
  T.ok("E1 just sown, no fruit yet: the sown crop row",
       info(newField({ sownCrop = "WHEAT" }), 0, 0).cropTargets == T_ALL.wheat)
  T.ok("E2 no fruit, last crop only: the last crop row (unchanged)",
       info(newField({ lastCrop = "POTATO" }), 0, 0).cropTargets == T_ALL.potato)
end
-- F. a fruit the game has no description for is not stubble: the row lookup is unchanged
do
  GROUND.fruit, GROUND.growth = 99, 8
  local i = newSys(newField({ lastCrop = "POTATO" })):getFieldInfo(1)
  T.ok("F1 unknown fruit index: not read as stubble", i.cropTargets ~= BUILD)
end
-- G. cut grass (a perennial): AUTO does not build there, so the row is unchanged
do
  local i = info(newField({}), GRASS, 8)
  T.ok("G1 cut grass is not read as buildable stubble", i.cropTargets ~= BUILD)
end
-- H. no target application (the system has none): the old row stays
do
  GROUND.fruit, GROUND.growth = POTATO, 8
  local sys = newSys(newField({ lastCrop = "POTATO" }))
  sys.targetApplication = nil
  T.ok("H1 without a target application the harvested row stays", sys:getFieldInfo(1).cropTargets == T_ALL.potato)
end
