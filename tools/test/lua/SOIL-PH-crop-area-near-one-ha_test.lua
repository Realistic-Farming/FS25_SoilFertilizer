-- _resolveCropAreaHa must tell the engine Field constructor's 1 ha placeholder
-- apart from a real field that happens to measure about 1 ha. Field.new starts at
-- 1 ha; Field:load replaces it from the polygon before FieldManager binds the field
-- to a farmland and publishes it in farmlandIdFieldMapping. A bound field with a
-- loaded polygon is therefore authoritative even at 1.0 ha; an unbound or malformed
-- object in the 0.95 to 1.05 band is still the placeholder and stays unknown.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua

local previousFieldManager = g_fieldManager
local sys = setmetatable({}, { __index = SoilFertilitySystem })

local function resolve(field)
  g_fieldManager = { farmlandIdFieldMapping = { [13] = field } }
  return sys:_resolveCropAreaHa(13)
end
local function bound(areaHa)
  return { areaHa = areaHa, rootNode = 100, polygonPoints = { 101, 102, 103, 104 }, farmland = { id = 13 } }
end

g_fieldManager = nil
T.eq("no field manager: unknown", sys:_resolveCropAreaHa(13), nil)
g_fieldManager = {}
T.eq("no farmland mapping table: unknown", sys:_resolveCropAreaHa(13), nil)
g_fieldManager = { farmlandIdFieldMapping = {} }
T.eq("farmland with no crop field: unknown", sys:_resolveCropAreaHa(13), nil)

-- Away from 1 ha the placeholder question does not arise, bound or not.
T.near("a 1.7636 ha field resolves without any binding", resolve({ areaHa = 1.7636 }), 1.7636, 1e-12)
T.near("a 0.40 ha field resolves without any binding", resolve({ areaHa = 0.40 }), 0.40, 1e-12)
T.near("a 0.94 ha field is outside the placeholder band", resolve({ areaHa = 0.94 }), 0.94, 1e-12)
T.near("a 1.06 ha field is outside the placeholder band", resolve({ areaHa = 1.06 }), 1.06, 1e-12)

-- Inside the band a loaded, bound polygon is the real area, including exactly 1 ha.
T.near("bound 1.04 ha polygon resolves", resolve(bound(1.04)), 1.04, 1e-12)
T.near("bound 0.96 ha polygon resolves", resolve(bound(0.96)), 0.96, 1e-12)
T.near("bound exactly 1.0 ha polygon resolves", resolve(bound(1.0)), 1.0, 1e-12)

-- Inside the band anything short of a loaded, bound polygon is still the placeholder.
T.eq("unbound 1.0 ha constructor default stays unknown", resolve({ areaHa = 1.0 }), nil)
T.eq("unbound 1.04 ha object stays unknown", resolve({ areaHa = 1.04 }), nil)
local noRoot = bound(1.0); noRoot.rootNode = nil
T.eq("1.0 ha without a root node stays unknown", resolve(noRoot), nil)
local noFarmland = bound(1.0); noFarmland.farmland = nil
T.eq("1.0 ha without a farmland binding stays unknown", resolve(noFarmland), nil)
local twoPoints = bound(1.0); twoPoints.polygonPoints = { 101, 102 }
T.eq("1.0 ha with a two-point polygon stays unknown", resolve(twoPoints), nil)
local noPoints = bound(1.0); noPoints.polygonPoints = nil
T.eq("1.0 ha with no polygon stays unknown", resolve(noPoints), nil)

-- Values that are not a usable area never resolve.
T.eq("zero area stays unknown", resolve(bound(0)), nil)
T.eq("negative area stays unknown", resolve(bound(-2)), nil)
T.eq("non-numeric area stays unknown", resolve(bound("1.5")), nil)
T.eq("missing area stays unknown", resolve(bound(nil)), nil)
T.eq("infinite area stays unknown", resolve(bound(math.huge)), nil)

g_fieldManager = previousFieldManager
