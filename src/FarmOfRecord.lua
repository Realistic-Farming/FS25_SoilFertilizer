-- FarmOfRecord.lua: which farm is responsible for this land? One read-only answer.
--
-- Suite theme 3 (a). Every mod used to answer this its own way (the local farm id, farm 1,
-- "owner == 0"), and the ways disagree on land nobody owns: a farm working a contract
-- (mission) on unowned land is the responsible farm for that work, and no mod could say so.
--
-- CANONICAL FILE (decision R-142 on FS25_SoilFertilizer #1246, 2026-12-15). This file and
-- its bar (tools/test/lua/FarmOfRecord_spec_test.lua) live in FS25_SoilFertilizer. Another
-- mod that needs the answer carries a byte-identical copy of this file and a check that the
-- copy is byte-identical; a change is made here first and then copied. The file reads
-- nothing of Soil Fertilizer, so a copy works in any mod (each mod has its own Lua
-- environment, so copies do not clash).
--
-- CONTRACT
--   FarmOfRecord.forFarmland(farmlandId)  -> farmId|nil, reason, mission|nil
--   FarmOfRecord.forPosition(x, z)        -> same, plus the farmland id as a 4th value
--   FarmOfRecord.forField(field)          -> same, from field.farmland.id
--
--   reason "owned"    farmId is the landowner (1..FarmManager.MAX_FARM_ID, 8 in FS25).
--   reason "contract" unowned land; farmId is the OPERATOR: the farm that started a field
--                     contract on it, while the contract is PREPARING or RUNNING (the only
--                     time the engine lets that farm work the field). The landowner is the
--                     NPC; a caller that bills, penalises or credits "the owner" must
--                     accept only "owned".
--   reason "finished" unowned land whose contract is FINISHED and not yet dismissed;
--                     farmId and mission are the operator's. The engine keeps the mission
--                     listed until the player dismisses it and the land can be bought
--                     meanwhile. The farm no longer works the field; a caller decides.
--   reason "offered"  unowned land with a contract nobody started; farmId is nil.
--   reason "none"     unowned land, no contract; farmId is nil.
--   reason "notFarmland" id 0, the not-buyable id, or an id the map does not know; farmId nil.
--   reason "unknown"  the question could not be answered (no farmland manager, a getter
--                     that raised, a non-number id, an owner id that is not a farm).
--                     farmId is nil. A caller that would charge, change or destroy must
--                     treat "unknown" as "do not act".
--
-- INPUT IS A FARMLAND ID. A field's id IS its farmland id (Field:getId returns
-- self.farmland:getId()); the index in g_fieldManager.fields is NOT. forPosition is a
-- parcel-level answer: a yard or woodland strip of the parcel gets the contract farm too.
--
-- MULTIPLAYER: pure read, no state, nothing sent. The server and a client may both call
-- it (farmland owners and started missions are synced). The local player's farm id is
-- never read and farm 1 is never a default. Anything that moves money, soil or land
-- ownership asks on the server.
--
-- NOT COVERED: farm-to-farm contractor access is not a mission; the landowner is returned.
-- The helper does not read contractor access (accessHandler:canFarmAccessOtherId); a caller
-- that needs it asks it itself, and decides itself whether to bill or credit a contractor.
-- A parcel NPC Favor has flipped to farm 1 reads as owned by farm 1: NPC Favor must not ask
-- about a parcel it flipped (the flip is dropped in its rewrite).
FarmOfRecord = FarmOfRecord or {}
local FOR = FarmOfRecord

FOR.OWNED, FOR.CONTRACT, FOR.FINISHED, FOR.OFFERED, FOR.NONE, FOR.NOT_FARMLAND, FOR.UNKNOWN =
    "owned", "contract", "finished", "offered", "none", "notFarmland", "unknown"

-- Engine farm ids: 0 spectator, 1..FarmManager.MAX_FARM_ID (8) farms, 14 guided tour,
-- 15 invalid (FarmManager.lua:3-8).
local function isFarmId(v)
    local max = (FarmManager ~= nil and type(FarmManager.MAX_FARM_ID) == "number") and FarmManager.MAX_FARM_ID or 8
    return type(v) == "number" and v >= 1 and v <= max and v == math.floor(v)
end

-- true, false, or nil when the mission cannot answer (no such method, or it raised).
local function call(mission, name)
    if type(mission[name]) ~= "function" then return nil end
    local ok, r = pcall(mission[name], mission)
    if not ok or type(r) ~= "boolean" then return nil end
    return r
end

-- The field mission on this parcel that matters most: working beats finished beats offered
-- (the list order is not defined). A dismissed mission is ignored.
local function findMission(farmlandId)
    local mm = g_missionManager
    if mm == nil then return nil end
    local list = mm.missions
    if type(mm.getMissions) == "function" then
        local ok, r = pcall(mm.getMissions, mm)
        if ok then list = r end
    end
    if type(list) ~= "table" then return nil end
    local working, finished, offered, unreadable
    for _, mission in ipairs(list) do
        local field = type(mission) == "table" and mission.field or nil
        local parcel = type(field) == "table" and type(field.farmland) == "table" and field.farmland.id or nil
        if parcel == farmlandId then
            if isFarmId(mission.farmId) then
                local inProgress, isFinished = call(mission, "getIsInProgress"), call(mission, "getIsFinished")
                if inProgress == true then working = working or mission
                elseif isFinished == true then finished = finished or mission
                elseif inProgress == nil or isFinished == nil then unreadable = true end
            elseif mission.farmId == nil then
                offered = offered or mission
            end
        end
    end
    return working, finished, offered, unreadable
end

function FOR.forFarmland(farmlandId)
    local fm = g_farmlandManager
    if fm == nil or type(fm.getFarmlandOwner) ~= "function" then return nil, FOR.UNKNOWN, nil end
    if type(farmlandId) ~= "number" or farmlandId ~= farmlandId or farmlandId ~= math.floor(farmlandId) then
        return nil, FOR.UNKNOWN, nil
    end
    if farmlandId <= 0 then return nil, FOR.NOT_FARMLAND, nil end
    local notBuyable = FarmlandManager ~= nil and FarmlandManager.NOT_BUYABLE_FARM_ID or nil
    if notBuyable ~= nil and farmlandId == notBuyable then return nil, FOR.NOT_FARMLAND, nil end
    -- An id the map does not know also reads as owner 0; it is not open land.
    if type(fm.getFarmlandById) == "function" then
        local okF, farmland = pcall(fm.getFarmlandById, fm, farmlandId)
        if okF and farmland == nil then return nil, FOR.NOT_FARMLAND, nil end
    end

    local ok, owner = pcall(fm.getFarmlandOwner, fm, farmlandId)
    if not ok or type(owner) ~= "number" then return nil, FOR.UNKNOWN, nil end
    if isFarmId(owner) then return owner, FOR.OWNED, nil end
    if owner ~= 0 then return nil, FOR.UNKNOWN, nil end

    local working, finished, offered, unreadable = findMission(farmlandId)
    if working ~= nil then return working.farmId, FOR.CONTRACT, working end
    if finished ~= nil then return finished.farmId, FOR.FINISHED, finished end
    -- A started mission on this parcel whose state cannot be read: do not call it open land.
    if unreadable then return nil, FOR.UNKNOWN, nil end
    if offered ~= nil then return nil, FOR.OFFERED, offered end
    return nil, FOR.NONE, nil
end

function FOR.forPosition(x, z)
    local fm = g_farmlandManager
    if fm == nil or type(fm.getFarmlandIdAtWorldPosition) ~= "function"
       or type(x) ~= "number" or type(z) ~= "number" or x ~= x or z ~= z then
        return nil, FOR.UNKNOWN, nil, nil
    end
    local ok, id = pcall(fm.getFarmlandIdAtWorldPosition, fm, x, z)
    if not ok or type(id) ~= "number" then return nil, FOR.UNKNOWN, nil, nil end
    local farmId, reason, mission = FOR.forFarmland(id)
    return farmId, reason, mission, id
end

function FOR.forField(field)
    local id = type(field) == "table" and type(field.farmland) == "table" and field.farmland.id or nil
    if id == nil then return nil, FOR.UNKNOWN, nil end
    return FOR.forFarmland(id)
end
