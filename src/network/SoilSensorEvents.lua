-- ========================================
-- Per-implement sensor switches and join synchronization
-- ========================================
--
-- Commands originate in a cab. The server owns the accepted state. The stream
-- carries network identity and the client resolves its own vehicle ID.
--- THE ONE resolution gate for sensor state, used by the snapshot AND the toggle.
--- Both the object and its id are required: SoilSensorManager:getSensors ASSIGNS
--- self.vehicleSensors[vehicleId], so a nil id is not a degraded read, it raises
--- "table index is nil". The two paths disagreeing about what "unresolved" means is
--- exactly how that crash became reachable.
---@param netId number|nil
---@return table|nil vehicle
local function sfResolveSensorVehicle(netId)
    if netId == nil then return nil end
    local vehicle = NetworkUtil.getObject(netId)
    if vehicle == nil or type(vehicle.id) ~= "number" or vehicle.isDeleted or vehicle.isDeleting then return nil end
    return vehicle
end

SoilSensorToggleEvent = SoilSensorToggleEvent or {}
SoilSensorToggleEvent_mt = Class(SoilSensorToggleEvent, Event)

InitEventClass(SoilSensorToggleEvent, "SoilSensorToggleEvent")

function SoilSensorToggleEvent.emptyNew()
    return Event.new(SoilSensorToggleEvent_mt)
end

--- @param vehicleNetId number  from NetworkUtil.getObjectId, never vehicle.id
--- @param mode number          SoilSensorManager.MODE value
--- @param value boolean        the requested state, not a toggle, so a lost event
---                             cannot leave two peers in opposite states
function SoilSensorToggleEvent.new(vehicleNetId, mode, value)
    local self = SoilSensorToggleEvent.emptyNew()
    self.vehicleNetId = vehicleNetId
    self.mode  = mode
    self.value = value
    return self
end

function SoilSensorToggleEvent:readStream(streamId, connection)
    self.vehicleNetId = streamReadInt32(streamId)
    self.mode  = streamReadUInt8(streamId)
    self.value = streamReadBool(streamId)
    self:run(connection)
end

function SoilSensorToggleEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.vehicleNetId or 0)
    streamWriteUInt8(streamId, self.mode or 0)
    streamWriteBool(streamId, self.value == true)
end

local function sfSensorScopeCurrent(scope)
    return scope ~= nil and g_server == nil and g_client == scope.client
        and rawget(scope.client, "serverConnection") == scope.connection
        and g_currentMission == scope.mission and g_SoilFertilityManager == scope.manager
        and (scope.manager and scope.manager.sensorManager) == scope.sensorManager
end

local function sfCaptureSensorScope(connection)
    local client, manager = g_client, g_SoilFertilityManager
    if g_server ~= nil or type(client) ~= "table" or connection == nil
        or rawget(client, "serverConnection") ~= connection then return nil end
    return { client = client, connection = connection, mission = g_currentMission,
        manager = manager, sensorManager = manager and manager.sensorManager }
end

local function sfMayChangeCabSensor(connection, vehicle, capturePassengerState)
    if not SoilNetworkEvents_ConnectionMayControlVehicle(connection, vehicle) then return false end
    local player
    local isLocal = connection == nil or (type(connection.getIsLocal) == "function" and connection:getIsLocal())
    if isLocal then
        player = g_localPlayer
    else
        local mission = g_currentMission
        if mission ~= nil and type(mission.getPlayerByConnection) == "function" then
            player = mission:getPlayerByConnection(connection)
        end
    end
    local userId = player and rawget(player, "userId")
    local selected, cab, passengerState = SoilSensorManager.resolvePlayerVehicle(player, capturePassengerState)
    return selected == vehicle, player, cab, isLocal, userId, passengerState
end

-- Both the server event and the direct local path mutate the same
-- authoritative state. Equipment providers can call out while classifying
-- a purchased mode, so verify the cab again after that lookup.
local function sfApplyCabSensor(sm, connection, vehicle, mode, value, netId)
    local server, mission, manager = g_server, g_currentMission, g_SoilFertilityManager
    local vehicleId = vehicle and vehicle.id
    if server == nil or mission == nil or manager == nil or manager.sensorManager ~= sm
        or type(vehicleId) ~= "number" or type(value) ~= "boolean" then return nil end
    local objects, objectIds = rawget(server, "objects"), rawget(server, "objectIds")
    local handler = rawget(mission, "accessHandler")
    local ownerFarm = rawget(vehicle, "ownerFarmId")
    local allowed, player, cab, isLocal, userId, passengerState = sfMayChangeCabSensor(connection, vehicle, true)
    if not allowed then return nil end
    local farm = player.farmId

    if SoilSensorManager.MODE_FIELD[mode] == nil then
        SoilLogger.warning("Rejected sensor toggle for unknown mode %s", tostring(mode))
        return nil
    end
    local equipmentCurrent, config, canSwitch
    if mode > SoilSensorManager.MODE.NUTRIENT then
        config = SFSenseConfig
        canSwitch = config and config.canSwitch
        if type(canSwitch) ~= "function" then return nil end
        local checked, fitted, stillFitted = pcall(canSwitch, vehicle, mode)
        if not checked or fitted ~= true or type(stillFitted) ~= "function" then return nil end
        local valid, currentPlayer, currentCab, localCab, currentUserId = sfMayChangeCabSensor(connection, vehicle)
        if not valid or currentPlayer ~= player or currentCab ~= cab or localCab ~= isLocal
            or currentUserId ~= userId then return nil end
        equipmentCurrent = stillFitted
    end
    if netId ~= nil and sfResolveSensorVehicle(netId) ~= vehicle then return nil end

    -- The getters above may invoke wrappers. Re-read only their backing
    -- state from here until the sensor write.
    local playerSystem = rawget(mission, "playerSystem")
    local players = playerSystem and rawget(playerSystem, "playersByConnection")
        or rawget(mission, "connectionsToPlayer")
    local currentPlayer
    if isLocal then currentPlayer = g_localPlayer
    elseif type(players) == "table" then currentPlayer = rawget(players, connection) end
    if g_server ~= server or g_currentMission ~= mission or g_SoilFertilityManager ~= manager
        or manager.sensorManager ~= sm or vehicle.id ~= vehicleId or vehicle.isDeleted or vehicle.isDeleting
        or rawget(mission, "accessHandler") ~= handler or rawget(vehicle, "ownerFarmId") ~= ownerFarm
        or currentPlayer ~= player or player.farmId ~= farm
        or not SoilSensorManager.isCurrentCabSelection(player, cab, vehicle, userId, passengerState) then return nil end
    if netId ~= nil and (type(objects) ~= "table" or type(objectIds) ~= "table"
        or rawget(server, "objects") ~= objects or rawget(server, "objectIds") ~= objectIds
        or rawget(objects, netId) ~= vehicle or rawget(objectIds, vehicle) ~= netId) then return nil end
    if equipmentCurrent ~= nil and (SFSenseConfig ~= config or config.canSwitch ~= canSwitch
        or not equipmentCurrent()) then return nil end
    if mode <= SoilSensorManager.MODE.NUTRIENT then
        local settings = manager.settings
        if settings ~= nil and settings.smartSensorEnabled == false then return nil end
        if value and not SoilSensorManager.canSwitchSections(vehicle) then return nil end
    end
    return sm:setSensor(vehicleId, mode, value)
end

local function sfNotifyCabSensor(vehicle, mode, value)
    local manager = g_SoilFertilityManager
    if manager ~= nil and type(manager.onSensorStateApplied) == "function" then
        manager:onSensorStateApplied(vehicle, mode, value)
    end
end

local sfReceiveSensorToggle

function SoilSensorToggleEvent:run(connection)
    local server, mission = g_server, g_currentMission
    local sm = g_SoilFertilityManager and g_SoilFertilityManager.sensorManager
    if sm == nil or type(self.value) ~= "boolean" then return end
    if server == nil then
        local scope = sfCaptureSensorScope(connection)
        if scope ~= nil then sfReceiveSensorToggle(sm, self.vehicleNetId, self.mode, self.value, scope) end
        return
    end

    local vehicle = sfResolveSensorVehicle(self.vehicleNetId)
    if vehicle == nil or g_server ~= server or g_currentMission ~= mission then return end
    local stored = sfApplyCabSensor(sm, connection, vehicle, self.mode, self.value, self.vehicleNetId)
    if stored == nil then return end

    -- Feedback follows the state change, including on the requesting client.
    sfNotifyCabSensor(vehicle, self.mode, stored)
    if sfResolveSensorVehicle(self.vehicleNetId) == vehicle
        and g_server == server and g_currentMission == mission then
        server:broadcastEvent(SoilSensorToggleEvent.new(self.vehicleNetId, self.mode, stored))
    end
end

-- ── Join sync: a late client must not start from an empty table ──────────
--
-- A client joining after a switch went ON missed the broadcast, so without this it
-- computes section suppression OFF while the server and the earlier peers compute ON.
-- Modelled on SoilNetworkEvents_SendScoutingMaskFull: server side, per connection, sent
-- during the join handshake.
SoilSensorSyncEvent = SoilSensorSyncEvent or {}
SoilSensorSyncEvent_mt = Class(SoilSensorSyncEvent, Event)

InitEventClass(SoilSensorSyncEvent, "SoilSensorSyncEvent")

function SoilSensorSyncEvent.emptyNew()
    return Event.new(SoilSensorSyncEvent_mt)
end

--- @param entries table  array of network IDs and the per-mode fields in MODE_FIELD
function SoilSensorSyncEvent.new(entries)
    local self = SoilSensorSyncEvent.emptyNew()
    self.entries = entries or {}
    return self
end

SoilSensorSyncEvent.SCHEMA = 2

function SoilSensorSyncEvent:readStream(streamId, connection)
    -- RECEIVER SIDE CHECK FIRST, as SoilSettingSyncEvent does at :258. This is a
    -- server-to-client broadcast of server-owned state: without this guard a CLIENT
    -- could send the same event class TO the server and set arbitrary flags there,
    -- bypassing the farm and vehicle authority that SoilSensorToggleEvent enforces.
    local scope = sfCaptureSensorScope(connection)
    if scope == nil then self.refused = "WRONG_SIDE" return end
    self.scope = scope
    if streamReadUInt8(streamId) ~= SoilSensorSyncEvent.SCHEMA then self.refused = "SCHEMA" return end
    local count = streamReadUInt8(streamId)
    self.entries = {}
    for _ = 1, count do
        local entry = { netId = streamReadInt32(streamId), complete = true, scope = scope }
        local mask = streamReadUInt8(streamId)
        for _, field in ipairs(SoilSensorManager.MODE_FIELD) do
            entry[field] = mask % 2 == 1
            mask = math.floor(mask / 2)
        end
        self.entries[#self.entries + 1] = entry
    end
    self:run(connection)
end

-- One place for the snapshot limits, so the writer, the sender and the tests agree.
-- 255 is the uint8 ceiling on the count byte, not a product choice.
SoilSensorSyncEvent.MAX_ENTRIES = 255

function SoilSensorSyncEvent:writeStream(streamId, connection)
    local n = #self.entries
    streamWriteUInt8(streamId, SoilSensorSyncEvent.SCHEMA)
    -- NO SILENT TRIM. The old code clamped to 255 and dropped switched-on vehicles past
    -- that without a word. The sender batches, so arriving here over the limit is a
    -- caller bug and is logged and sent as empty rather than sent as a half truth.
    if n > SoilSensorSyncEvent.MAX_ENTRIES then
        SoilLogger.warning("Sensor sync refused: %d entries exceeds the %d the count byte"
            .. " can carry; the sender must batch", n, SoilSensorSyncEvent.MAX_ENTRIES)
        streamWriteUInt8(streamId, 0)
        return
    end
    streamWriteUInt8(streamId, n)
    for i = 1, n do
        local e = self.entries[i]
        streamWriteInt32(streamId, e.netId or 0)
        local mask = 0
        for mode, field in ipairs(SoilSensorManager.MODE_FIELD) do
            if e[field] == true then mask = mask + 2 ^ (mode - 1) end
        end
        streamWriteUInt8(streamId, mask)
    end
end

-- PENDING SNAPSHOT ENTRIES, keyed by network id. A joining client can receive the
-- snapshot before the vehicles themselves have streamed in, and dropping those entries
-- would make the sync a no-op exactly when it matters. Held here and retried on a
-- bounded interval instead, because the alternative is assuming an engine callback order
-- that has not been proven on this machine.
local sfPendingSensorSync = {}
local sfExpiredSensorSync = {}
local sfSensorFeedback = {}
SoilSensorSyncEvent.RETRY_MS = 500      -- one resolve attempt per entry per half second
SoilSensorSyncEvent.RETRY_LIMIT = 24    -- then refresh in the cab once it can be addressed
local sfPendingSensorTimer = 0

--- Apply one owned pending entry. Resolution can deliver a newer mask for
--- the same rig, even on the same connection. A delta merged into this entry
--- in place remains part of the value we are about to publish.
local function sfApplySensorEntry(sm, e, vehicle)
    local netId = e.netId
    if sfPendingSensorSync[netId] ~= e or not sfSensorScopeCurrent(e.scope) then return false end
    vehicle = vehicle or sfResolveSensorVehicle(netId)
    if vehicle == nil or sfPendingSensorSync[netId] ~= e or not sfSensorScopeCurrent(e.scope) then return false end
    for mode, field in ipairs(SoilSensorManager.MODE_FIELD) do
        if e[field] ~= nil then sm:setSensor(vehicle.id, mode, e[field]) end
    end
    if e.complete and sfPendingSensorSync[netId] == e and sfSensorScopeCurrent(e.scope) then
        sfExpiredSensorSync[netId] = nil
    end
    return true
end

local function sfNotifyAppliedSensorModes(e, vehicle, feedback)
    for mode, field in ipairs(SoilSensorManager.MODE_FIELD) do
        local receipt = e.deltaReceipts[field]
        if receipt ~= nil and sfSensorFeedback[e.netId] == feedback
            and feedback[field] == receipt and sfSensorScopeCurrent(e.scope) then
            feedback[field] = nil
            sfNotifyCabSensor(vehicle, mode, e[field])
        end
    end
end

-- Stage the delta before object lookup so nested receipts can see it. Only
-- the latest in-flight lookup for each mode can earn immediate feedback.
sfReceiveSensorToggle = function(sm, netId, mode, value, scope)
    local field = SoilSensorManager.MODE_FIELD[mode]
    if netId == nil or not sfSensorScopeCurrent(scope) then return end
    if field == nil then
        SoilLogger.warning("Rejected sensor toggle for unknown mode %s", tostring(mode))
        return
    end
    local feedback = sfSensorFeedback[netId]
    if feedback ~= nil then
        if sfSensorScopeCurrent(feedback.scope) then
            feedback[field] = nil
        else
            sfSensorFeedback[netId] = nil
        end
    end
    local e = sfPendingSensorSync[netId]
    if e == nil or not sfSensorScopeCurrent(e.scope) then
        e = { netId = netId, tries = 0, scope = scope }
        sfPendingSensorSync[netId] = e
    end
    local receipt = {}
    e.deltaReceipts = e.deltaReceipts or {}
    e.deltaReceipts[field] = receipt
    e[field] = value
    -- Only a delta already waiting for its vehicle is carried into a later
    -- join mask. A mask arriving during this lookup supersedes this receipt.
    if e.fromToggle ~= nil then e.fromToggle[field] = nil end

    local vehicle = sfResolveSensorVehicle(netId)
    if sfPendingSensorSync[netId] ~= e then return end
    if not sfSensorScopeCurrent(scope) then
        sfPendingSensorSync[netId] = nil
        return
    end
    if vehicle == nil then
        if e.deltaReceipts[field] == receipt then
            e.deltaReceipts[field] = nil
            e.fromToggle = e.fromToggle or {}
            e.fromToggle[field] = true
        end
        return
    end

    if not sfApplySensorEntry(sm, e, vehicle) or sfPendingSensorSync[netId] ~= e then return end
    sfPendingSensorSync[netId] = nil
    -- Share this rig's outstanding notices with any nested publish. A newer
    -- delta can withdraw its own mode without withdrawing independent modes.
    feedback = sfSensorFeedback[netId]
    local ownsFeedback = feedback == nil
    if ownsFeedback then
        feedback = { scope = scope }
        sfSensorFeedback[netId] = feedback
    end
    for appliedField, appliedReceipt in pairs(e.deltaReceipts) do
        feedback[appliedField] = appliedReceipt
    end
    local ok, failure = pcall(sfNotifyAppliedSensorModes, e, vehicle, feedback)
    if ownsFeedback and sfSensorFeedback[netId] == feedback then sfSensorFeedback[netId] = nil end
    if not ok then error(failure, 0) end
end

--- Drained from SoilFertilityManager:update. Retries each held entry until its vehicle
--- resolves or the attempt limit is reached, and reports the final unresolved count
--- WITHOUT claiming the sync completed.
---@param dt number
function SoilNetworkEvents_UpdatePendingSensorSync(dt)
    if next(sfPendingSensorSync) == nil then return end
    local sm = g_SoilFertilityManager and g_SoilFertilityManager.sensorManager
    if sm == nil then return end

    sfPendingSensorTimer = sfPendingSensorTimer + (dt or 0)
    if sfPendingSensorTimer < SoilSensorSyncEvent.RETRY_MS then return end
    sfPendingSensorTimer = 0

    local resolved, expired = 0, 0
    for netId, e in pairs(sfPendingSensorSync) do
        local applied = sfApplySensorEntry(sm, e)
        if sfPendingSensorSync[netId] == e then
            if applied or not sfSensorScopeCurrent(e.scope) then
                sfPendingSensorSync[netId] = nil
                if applied then resolved = resolved + 1 end
            else
                e.tries = (e.tries or 0) + 1
                if e.tries >= SoilSensorSyncEvent.RETRY_LIMIT then
                    sfPendingSensorSync[netId] = nil
                    if sfExpiredSensorSync[netId] == nil then sfExpiredSensorSync[netId] = {} end
                    expired = expired + 1
                end
            end
        end
    end

    if resolved > 0 then
        SoilLogger.info("Sensor join sync: %d held vehicle(s) resolved on retry", resolved)
    end
    if expired > 0 then
        SoilLogger.warning("Sensor join sync INCOMPLETE: %d vehicle(s) never resolved"
            .. " within %d attempts; refresh required before cab use",
            expired, SoilSensorSyncEvent.RETRY_LIMIT)
    end
end

--- Test and shutdown seam: how many entries are still held.
---@return number
function SoilNetworkEvents_PendingSensorSyncCount()
    local n = 0
    for _ in pairs(sfPendingSensorSync) do n = n + 1 end
    return n
end

function SoilNetworkEvents_ClearPendingSensorSync()
    sfPendingSensorSync = {}
    sfExpiredSensorSync = {}
    sfSensorFeedback = {}
    sfPendingSensorTimer = 0
end

function SoilSensorSyncEvent:run(connection)
    local scope = self.scope
    if self.refused ~= nil or not sfSensorScopeCurrent(scope) or scope.connection ~= connection then return end
    local sm = scope.sensorManager
    if sm == nil then return end
    -- Stage every rig before resolving any of them. A nested update for
    -- a later rig can then supersede its slot without it being reclaimed.
    for _, e in ipairs(self.entries) do
        sfSensorFeedback[e.netId] = nil
        local current = sfPendingSensorSync[e.netId]
        if current ~= nil and sfSensorScopeCurrent(current.scope) and current.fromToggle ~= nil then
            e.fromToggle = {}
            for field in pairs(current.fromToggle) do
                e[field], e.fromToggle[field] = current[field], true
            end
        end
        e.tries = 0
        sfPendingSensorSync[e.netId] = e
    end

    local applied, held = 0, 0
    for _, e in ipairs(self.entries) do
        local didApply = sfApplySensorEntry(sm, e)
        if didApply then applied = applied + 1 end
        if sfPendingSensorSync[e.netId] == e then
            if didApply or not sfSensorScopeCurrent(scope) then
                sfPendingSensorSync[e.netId] = nil
            else
                held = held + 1
            end
        end
    end
    SoilLogger.info("Sensor join sync: applied %d vehicle(s), holding %d for retry",
        applied, held)
end

-- Refresh just the resolved cab rather than sending a new fleet snapshot.
-- A snapshot with every flag clear is still a complete affirmative answer.
SoilSensorVehicleSyncRequest = SoilSensorVehicleSyncRequest or {}
local SoilSensorVehicleSyncRequest_mt = Class(SoilSensorVehicleSyncRequest, Event)
InitEventClass(SoilSensorVehicleSyncRequest, "SoilSensorVehicleSyncRequest")

function SoilSensorVehicleSyncRequest.emptyNew()
    return Event.new(SoilSensorVehicleSyncRequest_mt)
end

function SoilSensorVehicleSyncRequest:readStream(streamId, connection)
    self.vehicleNetId = streamReadInt32(streamId)
    self:run(connection)
end

function SoilSensorVehicleSyncRequest:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.vehicleNetId)
end

local sfLastSensorRefresh = setmetatable({}, { __mode = "k" })
function SoilSensorVehicleSyncRequest:run(connection)
    if g_server == nil or connection == nil or type(connection.sendEvent) ~= "function" then return end
    local vehicle = sfResolveSensorVehicle(self.vehicleNetId)
    if vehicle == nil or not sfMayChangeCabSensor(connection, vehicle) then return end
    local sm = g_SoilFertilityManager and g_SoilFertilityManager.sensorManager
    if sm == nil then return end
    local mission, now = g_currentMission, g_currentMission and g_currentMission.time or 0
    local last = sfLastSensorRefresh[connection]
    if last and last.mission == mission and now - last.at < 1000 then return end
    sfLastSensorRefresh[connection] = { mission = mission, at = now }
    local entry = { netId = self.vehicleNetId }
    for mode, field in ipairs(SoilSensorManager.MODE_FIELD) do
        entry[field] = sm:isSensorEnabled(vehicle.id, mode)
    end
    connection:sendEvent(SoilSensorSyncEvent.new({ entry }))
end

function SoilNetworkEvents_IsCabSensorStateReady(vehicle)
    if g_server ~= nil or g_client == nil then return true end
    local netId = NetworkUtil.getObjectId(vehicle)
    if netId == nil then return false end
    if sfPendingSensorSync[netId] ~= nil then return false end
    local expired = sfExpiredSensorSync[netId]
    if expired == nil then return true end
    local connection = g_client:getServerConnection()
    if connection == nil then return false end
    if connection ~= expired.connection or g_currentMission ~= expired.mission then
        expired.connection, expired.mission, expired.requestedAt = connection, g_currentMission, nil
    end
    local now = g_currentMission and g_currentMission.time or 0
    if expired.requestedAt == nil or now - expired.requestedAt >= 3000 then
        expired.requestedAt = now
        local event = SoilSensorVehicleSyncRequest.emptyNew()
        event.vehicleNetId = netId
        connection:sendEvent(event)
    end
    return sfExpiredSensorSync[netId] == nil
end

--- Send every vehicle's current switch state to ONE joining connection. Server only.
--- Vehicles with no switch state departing from its default are omitted.
---@param connection table
function SoilNetworkEvents_SendSensorStatesFull(connection)
    if g_server == nil or connection == nil then return end
    local sm = g_SoilFertilityManager and g_SoilFertilityManager.sensorManager
    if sm == nil then return end
    local vehicleSystem = g_currentMission and g_currentMission.vehicleSystem
    if vehicleSystem == nil or vehicleSystem.vehicles == nil then return end

    local entries = {}
    for _, vehicle in pairs(vehicleSystem.vehicles) do
        if vehicle ~= nil and vehicle.id ~= nil then
            local entry = {}
            for mode, field in ipairs(SoilSensorManager.MODE_FIELD) do
                if sm:isSensorEnabled(vehicle.id, mode) then entry[field] = true end
            end
            if next(entry) ~= nil then
                entry.netId = NetworkUtil.getObjectId(vehicle)
                if entry.netId ~= nil then entries[#entries + 1] = entry end
            end
        end
    end

    -- BATCHED, because the count byte carries at most MAX_ENTRIES and silently dropping
    -- the rest is how a late joiner would end up half synced with no warning. The
    -- drip-send machinery above exists for a bigger payload; this one is small enough to
    -- send its batches immediately.
    local limit = SoilSensorSyncEvent.MAX_ENTRIES
    local total = #entries
    local sent = 0
    while sent < total do
        local batch = {}
        for i = sent + 1, math.min(sent + limit, total) do
            batch[#batch + 1] = entries[i]
        end
        connection:sendEvent(SoilSensorSyncEvent.new(batch))
        sent = sent + #batch
    end
    if total > limit then
        SoilLogger.info("Sensor join sync: %d vehicle(s) sent in %d batches",
            total, math.ceil(total / limit))
    end
end

--- Request a sensor switch state. Works in SP, on an MP client and on the host.
--- Sends the REQUESTED VALUE rather than a toggle, so a dropped or reordered event
--- cannot leave peers disagreeing.
---@param vehicle table  the vehicle object, not vehicle.id
---@param mode number    SoilSensorManager.MODE value
---@param value boolean
function SoilNetworkEvents_SendSensorToggle(vehicle, mode, value)
    if g_client then
        local vehicleNetId = NetworkUtil.getObjectId(vehicle)
        local connection = g_client:getServerConnection()
        if not vehicleNetId or connection == nil then return false end
        connection:sendEvent(
            SoilSensorToggleEvent.new(vehicleNetId, mode, value)
        )
    else
        local sm = g_SoilFertilityManager and g_SoilFertilityManager.sensorManager
        if sm == nil then return false end
        local stored = sfApplyCabSensor(sm, nil, vehicle, mode, value)
        if stored == nil then return false end
        sfNotifyCabSensor(vehicle, mode, stored)
    end
    return true
end
