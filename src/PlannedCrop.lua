-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Planned crop (#1197, part 1: P and K)
-- =========================================================
-- One planned crop for a farmland: the crop the player will sow next. While no crop
-- stands, AUTO's pre-plant build (#1182, #1185) and every screen judge P and K against
-- that crop's row of CROP_NUTRIENT_TARGETS instead of the default row. N is not part of
-- this change (part 2).
--
-- DECIDED (maintainers, #1197: R-78 on 2026-12-03 and R-152 on 2026-12-15):
--   * the selector sits in the Rotation Planner and in the field detail dialog that the
--     Esc Soil page opens; one planned crop for each farmland
--   * the start list is the Rotation Planner's eight crops (ROTATION_CANDIDATE_POOL).
--     Clover and alfalfa are perennial forage and have no plannable row, so six remain
--   * the plan clears at sowing (SoilFertilitySystem:onSowing)
--   * a member of the owner farm sets it; the SERVER checks the sender's own farm
--   * one selection on a Soil list row that holds several farmlands sets each of the
--     farmlands of that row that the sender's farm owns; the plan is stored for each
--     farmland (field.plannedCrop, field.plannedByFarmId)
--
-- The server is the only writer. A client sends SoilPlannedCropSetEvent. The plan goes
-- to every peer on the field's wire (the session tail), into the savegame XML and into
-- the StateLedger state. getFieldPlan (the only reader) returns no plan unless the farm
-- that made it still owns the farmland, so a sale in any peer's view ends the plan at
-- once; the server also removes the dead plan (ownership change, sweep).
-- =========================================================

PlannedCrop = PlannedCrop or {}
local PC = PlannedCrop

--- The most farmlands one request may carry (one Soil list row). A count above it is a
--- forged stream (read bounds, MAINTENANCE row 112).
PC.MAX_ROW = 32
PC.MAX_NAME = 32

--- The table key of a fruit name (pea reads peas), or nil: no row, perennial forage, default.
---@param name string|nil
---@return string|nil
function PC.keyForName(name)
    if type(name) ~= "string" or name == "" then return nil end
    if TargetNutrientCore == nil or SoilConstants == nil then return nil end
    return TargetNutrientCore.resolveCropKey(name, SoilConstants.CROP_NUTRIENT_TARGETS,
        SoilConstants.PERENNIAL_FORAGE_NAMES, SoilConstants.SF73_CROP_ALIASES)
end

--- The start list: the Rotation Planner's pool (legumes first, as the planner shows it) with
--- the names that resolve to a target row. Static: the same on every peer.
---@return string[] keys
function PC.startList()
    local pool = SoilConstants and SoilConstants.ROTATION_CANDIDATE_POOL
    local out, seen = {}, {}
    if type(pool) ~= "table" then return out end
    for _, group in ipairs({ pool.LEGUME or {}, pool.NEUTRAL or {} }) do
        for _, name in ipairs(group) do
            local key = PC.keyForName(name)
            if key ~= nil and not seen[key] then
                seen[key] = true
                out[#out + 1] = key
            end
        end
    end
    return out
end

--- Is key on the start list.
function PC.isOnStartList(key)
    if type(key) ~= "string" then return false end
    for _, k in ipairs(PC.startList()) do
        if k == key then return true end
    end
    return false
end

--- Does this map load a fruit type that reads as key. Without a fruit manager that can list
--- its types the answer is yes (nothing to judge by).
function PC.onMap(key)
    local fm = g_fruitTypeManager
    if fm == nil or type(fm.getFruitTypes) ~= "function" then return true end
    local ok, types = pcall(fm.getFruitTypes, fm)
    if not ok or type(types) ~= "table" then return true end
    for _, desc in pairs(types) do
        if type(desc) == "table" and PC.keyForName(desc.name) == key then return true end
    end
    return false
end

--- The crops a player may choose on this map, in start list order.
---@return string[] keys
function PC.options()
    local out = {}
    for _, key in ipairs(PC.startList()) do
        if PC.onMap(key) then out[#out + 1] = key end
    end
    return out
end

--- May the server store key: on the start list and on this map.
function PC.isSettable(key)
    return PC.isOnStartList(key) and PC.onMap(key)
end

--- The farm that owns a farmland now: a farm id above 0, or nil (no owner, unknown land).
---@param farmlandId number
---@return number|nil
function PC.ownerOf(farmlandId)
    local fm = g_farmlandManager
    if fm == nil or type(fm.getFarmlandOwner) ~= "function" or type(farmlandId) ~= "number" then return nil end
    local ok, owner = pcall(fm.getFarmlandOwner, fm, farmlandId)
    if ok and type(owner) == "number" and owner > 0 then return owner end
    return nil
end

--- THE ONE READER. The plan in force on a field record: its crop key, or nil. A plan counts
--- only while the farm that made it owns the farmland, so land that was sold, taken over,
--- or has no owner (a contract field) has no plan on any peer, and the crop is still on the
--- start list. Never mutates.
---@param field table|nil  the field record
---@param farmlandId number
---@return string|nil key, number|nil farmId
function PC.read(field, farmlandId)
    if type(field) ~= "table" then return nil end
    local key, by = field.plannedCrop, field.plannedByFarmId
    if type(key) ~= "string" or key == "" or type(by) ~= "number" or by <= 0 then return nil end
    if PC.ownerOf(farmlandId) ~= by then return nil end
    if not PC.isOnStartList(key) then return nil end
    return key, by
end

local function multiplayer()
    local mdi = g_currentMission and g_currentMission.missionDynamicInfo
    return mdi ~= nil and mdi.isMultiplayer == true
end

--- Send a changed field to every client (the same door organic state uses).
local function broadcast(farmlandId, field)
    if g_server == nil or not multiplayer() then return end
    if type(SoilNetworkEvents_BroadcastFieldUpdate) == "function" then
        SoilNetworkEvents_BroadcastFieldUpdate(farmlandId, field)
    end
end

--- Remove the plan of a field record and tell the clients. True when one was stored.
local function clearField(farmlandId, field, why)
    if type(field) ~= "table" or field.plannedCrop == nil then return false end
    field.plannedCrop, field.plannedByFarmId = nil, nil
    if SoilLogger ~= nil then
        SoilLogger.debug("[PlannedCrop] plan of farmland %s removed (%s)", tostring(farmlandId), tostring(why))
    end
    broadcast(farmlandId, field)
    return true
end

--- SERVER. Set or clear the plan of ONE farmland for the acting farm. An empty or nil crop
--- clears. The acting farm must own the farmland now (a member of the owner farm acts through
--- the farm of its own player record). Returns ok, reason.
---@param soil table
---@param farmlandId number
---@param key string|nil
---@param actingFarmId number|nil
---@return boolean ok, string|nil reason
function PC.setOne(soil, farmlandId, key, actingFarmId)
    if g_server == nil and g_client ~= nil then return false, "NOT_SERVER" end
    if type(soil) ~= "table" or type(farmlandId) ~= "number" or farmlandId <= 0 then return false, "NO_FIELD" end
    if type(actingFarmId) ~= "number" or actingFarmId <= 0 then return false, "NO_FARM" end
    if PC.ownerOf(farmlandId) ~= actingFarmId then return false, "NOT_OWNER" end
    local clear = (key == nil or key == "")
    if not clear and not PC.isSettable(key) then return false, "BAD_CROP" end
    -- Only a farmland the sim already tracks: a request never creates a record for ground that is
    -- not a field (pasture, decoration, a slept field).
    local field = soil.fieldData and soil.fieldData[farmlandId]
    if type(field) ~= "table" then return false, "NO_FIELD" end
    if clear then
        clearField(farmlandId, field, "player")
        return true
    end
    if field.plannedCrop == key and field.plannedByFarmId == actingFarmId then return true end
    field.plannedCrop, field.plannedByFarmId = key, actingFarmId
    broadcast(farmlandId, field)
    return true
end

--- SERVER. One selection for a list of farmlands (one Soil list row). Each farmland is
--- checked on its own; one that the farm does not own is refused and the rest are set.
---@return number set, number refused
function PC.apply(soil, farmlandIds, key, actingFarmId)
    local set, refused, seen = 0, 0, {}
    if type(farmlandIds) ~= "table" then return 0, 0 end
    for i = 1, math.min(#farmlandIds, PC.MAX_ROW) do
        local id = farmlandIds[i]
        if type(id) == "number" and not seen[id] then
            seen[id] = true
            if PC.setOne(soil, id, key, actingFarmId) then set = set + 1 else refused = refused + 1 end
        end
    end
    return set, refused
end

--- THE DOOR for a menu on this machine. A pure client sends the request, the server decides
--- and broadcasts; the server, a listen host or single player applies for the farm of the
--- local player. Returns true when the request was made (not when it was granted).
---@param soil table
---@param farmlandIds number[]
---@param key string|nil  a crop key, or nil or "" to remove the plan
---@return boolean sent
function PC.request(soil, farmlandIds, key)
    if type(farmlandIds) ~= "table" or #farmlandIds == 0 then return false end
    if g_server == nil and g_client ~= nil then
        if SoilPlannedCropSetEvent == nil then return false end
        local conn = g_client:getServerConnection()
        if conn == nil then return false end
        conn:sendEvent(SoilPlannedCropSetEvent.new(farmlandIds, key))
        return true
    end
    local farmId = OrganicCertification ~= nil and OrganicCertification.localActingFarmId() or nil
    PC.apply(soil, farmlandIds, key, farmId)
    return true
end

--- SERVER. A sowing pass reached a farmland: the plan has served. A crop with a target row
--- ends it, the planned crop or another one (the player sowed something else, so the plan
--- no longer says what comes next). A crop with no row (a catch crop, grass) changes nothing.
---@param farmlandId number
---@param field table
---@param seedsFruitType number|nil  fruit type index of the seed
---@return boolean cleared
function PC.onSowing(farmlandId, field, seedsFruitType)
    if g_server == nil or type(field) ~= "table" or field.plannedCrop == nil then return false end
    if seedsFruitType == nil or g_fruitTypeManager == nil then return false end
    local desc = g_fruitTypeManager:getFruitTypeByIndex(seedsFruitType)
    if desc == nil or PC.keyForName(desc.name) == nil then return false end
    return clearField(farmlandId, field, "sown " .. tostring(desc.name))
end

--- SERVER. The owner of a farmland changed (a sale, a purchase, a transfer): a plan made by
--- another farm ends. Runs before the early return at farm id 0.
---@return boolean cleared
function PC.onOwnerChanged(farmlandId, field, newFarmId)
    if g_server == nil or type(field) ~= "table" or field.plannedCrop == nil then return false end
    if newFarmId ~= nil and newFarmId > 0 and field.plannedByFarmId == newFarmId then return false end
    return clearField(farmlandId, field, "owner changed")
end

--- SERVER. Remove every plan that no longer reads: another owner (a sale while the mod was
--- off), a crop the map no longer has. Runs at the first update after the mission starts,
--- when the farmland owners are set (Mission00.load reads them before the first update).
---@return number removed
function PC.sweep(soil)
    if g_server == nil or type(soil) ~= "table" or type(soil.fieldData) ~= "table" then return 0 end
    local dead = {}
    for farmlandId, field in pairs(soil.fieldData) do
        if type(field) == "table" and field.plannedCrop ~= nil then
            local key = PC.read(field, farmlandId)
            if key == nil or not PC.onMap(key) then dead[#dead + 1] = farmlandId end
        end
    end
    for _, farmlandId in ipairs(dead) do clearField(farmlandId, soil.fieldData[farmlandId], "sweep") end
    return #dead
end

--- A stored plan read back from a save or the ledger: a string key on the start list and a
--- farm id above 0, else no plan. Owner and map are judged by the sweep, not here.
---@return string|nil key, number|nil farmId
function PC.sanitize(key, farmId)
    if type(key) ~= "string" or key == "" or #key > PC.MAX_NAME then return nil, nil end
    if type(farmId) ~= "number" or farmId ~= farmId or farmId <= 0 or farmId ~= math.floor(farmId) then return nil, nil end
    if not PC.isOnStartList(key) then return nil, nil end
    return key, farmId
end

--- Put a sanitised plan on a field record (nil clears both).
function PC.applyToField(field, key, farmId)
    if type(field) ~= "table" then return end
    local k, f = PC.sanitize(key, farmId)
    field.plannedCrop, field.plannedByFarmId = k, f
end

--- Wire: one string and one int, at the same place in every payload that carries them.
function PC.writeStream(streamId, field)
    streamWriteString(streamId, field.plannedCrop or "")
    streamWriteInt32(streamId, field.plannedByFarmId or 0)
end

---@return string|nil key, number|nil farmId
function PC.readStream(streamId)
    local key = streamReadString(streamId)
    local farmId = streamReadInt32(streamId)
    return PC.sanitize(key, farmId)
end

-- ── what a menu shows (pure reads, no writes) ─────────────────────────────

--- The next choice when the player presses the selector: none, then each crop of the list, then
--- none again. A current crop that is not in the list starts again from none.
---@param current string|nil
---@param options string[]
---@return string|nil next  nil = "none"
function PC.nextChoice(current, options)
    if type(options) ~= "table" or #options == 0 then return nil end
    if current == nil or current == "" then return options[1] end
    for i, key in ipairs(options) do
        if key == current then return options[i + 1] end   -- past the last: nil = none
    end
    return options[1]
end

--- What a selector shows for the farmlands of one Soil list row, for the farm acting here.
--- `owned` are the members that farm owns (the ones a selection sets); the plan shown is theirs:
--- one crop, "none", or mixed when they differ. Farmlands of the row that the farm does not own are
--- left out and are never set. With nothing owned the selector is hidden (`canSet` false).
---@param soil table
---@param memberIds number[]
---@param farmId number|nil  the farm acting on this machine
---@return table { canSet, owned, crop, mixed }
function PC.rowState(soil, memberIds, farmId)
    local out = { canSet = false, owned = {}, crop = nil, mixed = false }
    if type(memberIds) ~= "table" or type(farmId) ~= "number" or farmId <= 0 then return out end
    local first, have = nil, false
    for _, id in ipairs(memberIds) do
        if PC.ownerOf(id) == farmId then
            out.owned[#out.owned + 1] = id
            local key = PC.read(soil and soil.fieldData and soil.fieldData[id], id)
            if not have then first, have = key, true
            elseif key ~= first then out.mixed = true end
        end
    end
    out.canSet = #out.owned > 0
    out.crop = (not out.mixed) and first or nil
    return out
end

--- The farmlands of the Soil list row that holds fieldId (itself alone when the grouping is not
--- available or its outline walk has not finished).
---@return number[] ids
function PC.members(soil, fieldId)
    if type(soil) ~= "table" or type(soil.fieldData) ~= "table" then return { fieldId } end
    if RfPdaSoilMerge ~= nil and type(RfPdaSoilMerge.buildGroups) == "function" then
        local all = {}
        for id in pairs(soil.fieldData) do
            if type(id) == "number" and id > 0 then all[#all + 1] = id end
        end
        table.sort(all)
        local ok, groups = pcall(RfPdaSoilMerge.buildGroups, all)
        if ok and type(groups) == "table" then
            for _, g in ipairs(groups) do
                for _, id in ipairs(g.memberIds or {}) do
                    if id == fieldId then return g.memberIds end
                end
            end
        end
    end
    return { fieldId }
end

local function trText(tr, key, fallback)
    if type(tr) == "function" then return tr(key, fallback) end
    return fallback
end

--- The words of the selector for a row state: the crop (display name), "none" or "mixed".
function PC.choiceText(state, tr)
    if state.mixed then return trText(tr, "sf_planned_crop_mixed", "mixed") end
    if state.crop == nil then return trText(tr, "sf_planned_crop_none", "none") end
    local name = SoilUtils ~= nil and SoilUtils.getCropDisplayName and SoilUtils.getCropDisplayName(state.crop) or state.crop
    return name
end

--- The one-line description under a selector: the plan, and the farmlands one selection sets.
function PC.describe(state, tr)
    if not state.canSet then return "" end
    local line = string.format(trText(tr, "sf_planned_crop_line", "Planned crop: %s"), PC.choiceText(state, tr))
    if #state.owned > 1 then
        line = line .. " " .. string.format(trText(tr, "sf_planned_crop_sets", "(sets farmlands %s)"),
            table.concat(state.owned, ", "))
    end
    return line
end

--- A press on the selector for fieldId: the next crop for each farmland of its row that this farm
--- owns. Returns the new choice (nil = none) or false when nothing could be requested.
function PC.press(soil, fieldId, farmId)
    local state = PC.rowState(soil, PC.members(soil, fieldId), farmId)
    if not state.canSet then return false end
    local nextKey = PC.nextChoice(state.crop, PC.options())
    PC.request(soil, state.owned, nextKey)
    return true, nextKey
end
