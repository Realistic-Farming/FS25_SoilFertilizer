-- Cold re-enable: native Bale.register can run while Soil is disabled/unarmed.
-- SoilEnable must rebind only exact pending saved rows from registered world items.
--!load: src/utils/Logger.lua, src/maps/SoilValueMaps.lua, src/MaterialDown.lua, src/MaterialWetness.lua, src/YardLadder.lua

DensityValueCompareType = DensityValueCompareType or { BETWEEN = 1, EQUAL = 2 }
DensityCoordType = DensityCoordType or { POINT_POINT_POINT = 1 }
g_server = {}
g_currentMission = { environment = { currentMonotonicDay = 18 } }
Utils = { getUniqueId = function(_, _, prefix) return (prefix or "") .. "coldRebindEpoch" end }
g_fillTypeManager = { getFillTypeByIndex = function(_, index)
    return index == 1 and { name = "STRAW" } or nil
end }
local liveNodes = {}
function entityExists(node) return liveNodes[node] == true end
MaterialWetness.isSheltered = function() return false end

local function makeStore()
    local maps = {
        available = true,
        getLayerEntry = function() return {} end,
        setPolygonWhere = function() return true end,
        clearPolygonWhere = function() return true end,
        hasAnyInBand = function() return false end,
        readRawAtWorld = function() return 0 end,
        applyRawDeltaToLayer = function(_, _, delta) return delta end,
    }
    local md = MaterialDown.new()
    md.armed, md.valueMaps = true, maps
    return md, maps
end

local function bale(uid, node, level)
    return {
        nodeId = node,
        getUniqueId = function() return uid end,
        getFillType = function() return 1 end,
        getFillLevel = function() return level end,
        getCapacity = function() return 9000 end,
        getOwnerFarmId = function() return 1 end,
    }
end

local function newLadder(md, maps)
    local yl = YardLadder.new()
    local wet = { isArmed = function() return true end, readCondition = function()
        return { status = MaterialWetness.RESULT.OK, pct = 15 }
    end, waterDaysInLast = function(_, span) return 0, span end }
    local hay = { isArmed = function() return true end }
    assert(yl:arm(md, wet, hay))
    return yl
end

local md, maps = makeStore()
local matching = bale("itemcaaa5008e70d956ec91ff266dd42c5c7", 401, 9000)
local stored = bale("stored-bale", 402, 7000)
liveNodes[401], liveNodes[402] = true, true
local pending = {
    schema = YardLadder.ROW_SCHEMA, token = "yl_1",
    nativeBaleUniqueId = matching:getUniqueId(), carrierState = YardLadder.CARRIER.PENDING,
    observedLitres = 9000, farmId = 1, portions = {},
}
local storedRow = {
    schema = YardLadder.ROW_SCHEMA, token = "yl_2",
    nativeBaleUniqueId = stored:getUniqueId(), carrierState = YardLadder.CARRIER.STORED,
    observedLitres = 7000, farmId = 1, portions = {},
}
md:setObjectRecord("yl_1", pending)
md:setObjectRecord("yl_2", storedRow)

-- The real Bale.register observer sees the native object before YardLadder arms.
-- It is intentionally ignored; it must not create a second history row.
local cold = YardLadder.new()
cold:onBaleCreated(401, matching, "STRAW", 9000, 1, 9000)
assert(cold._byNode[401] == nil)
local untracked = bale("new-unmatched", 403, 3000)
liveNodes[403] = true
local itemSystem = {
    itemsToSave = {
        [matching] = { item = matching, className = "Bale" },
        [untracked] = { item = untracked, className = "Bale" },
    },
    itemByUniqueId = {
        [matching:getUniqueId()] = matching,
        [untracked:getUniqueId()] = untracked,
    },
}
g_currentMission.itemSystem = itemSystem

-- A modern cold load reconstructs the exact-uid index. onMissionStarted is the same
-- lifecycle edge called by SoilFertilityManager after its SoilEnable activation.
assert(cold:arm(md, { isArmed = function() return true end }, { isArmed = function() return true end }),
    "cold YardLadder did not arm")
md.loadState = MaterialDown.LOAD.MODERN
cold:onMissionStarted()
T.eq("native bale registered before arm is rebound to its saved uid row",
    tostring(cold._byNode[401]) .. "/" .. pending.carrierState .. "/" .. tostring(cold._live.yl_1 ~= nil
        and cold._live.yl_1.bale == matching),
    "yl_1/WORLD/true")
T.eq("reconciliation does not create a row for an unmatched live bale",
    tostring(md:getObjectRecord("yl_3")) .. "/" .. tostring(cold._byNode[403]), "nil/nil")
T.eq("stored bale absent from native registered items stays stored and unattached",
    storedRow.carrierState .. "/" .. tostring(cold._byNode[402]), "STORED/nil")

local attached = cold._live.yl_1
local repeated = type(cold.reconcileRegisteredBales) == "function" and cold:reconcileRegisteredBales() or -1
T.eq("repeat SoilEnable reconciliation is idempotent", repeated .. "/" ..
    tostring(cold._live.yl_1 == attached) .. "/" .. pending.carrierState, "0/true/WORLD")

T.summary()
