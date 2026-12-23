-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Network Events
-- =========================================================
-- Multiplayer event classes for settings sync, full-state
-- handshake, per-field soil updates, and sprayer rate changes.
-- Flow: client requests → server validates/applies → broadcasts.
-- =========================================================
-- Author: TisonK
-- =========================================================

-- ========================================
-- SETTING CHANGE EVENT (Client -> Server)
-- ========================================
SoilSettingChangeEvent = SoilSettingChangeEvent or {}
SoilSettingChangeEvent_mt = Class(SoilSettingChangeEvent, Event)

InitEventClass(SoilSettingChangeEvent, "SoilSettingChangeEvent")

function SoilSettingChangeEvent.emptyNew()
    return Event.new(SoilSettingChangeEvent_mt)
end

function SoilSettingChangeEvent.new(settingName, settingValue)
    local self = SoilSettingChangeEvent.emptyNew()
    self.settingName = settingName
    self.settingValue = settingValue
    return self
end

function SoilSettingChangeEvent:readStream(streamId, connection)
    self.settingName = streamReadString(streamId)
    local valueType = streamReadUInt8(streamId)

    if valueType == SoilConstants.NETWORK.VALUE_TYPE.BOOLEAN then
        self.settingValue = streamReadBool(streamId)
    elseif valueType == SoilConstants.NETWORK.VALUE_TYPE.NUMBER then
        self.settingValue = streamReadInt32(streamId)
    elseif valueType == SoilConstants.NETWORK.VALUE_TYPE.STRING then
        self.settingValue = streamReadString(streamId)
    end

    self:run(connection)
end

function SoilSettingChangeEvent:writeStream(streamId, connection)
    streamWriteString(streamId, self.settingName)

    if type(self.settingValue) == "boolean" then
        streamWriteUInt8(streamId, SoilConstants.NETWORK.VALUE_TYPE.BOOLEAN)
        streamWriteBool(streamId, self.settingValue)
    elseif type(self.settingValue) == "number" then
        streamWriteUInt8(streamId, SoilConstants.NETWORK.VALUE_TYPE.NUMBER)
        streamWriteInt32(streamId, self.settingValue)
    else
        streamWriteUInt8(streamId, SoilConstants.NETWORK.VALUE_TYPE.STRING)
        streamWriteString(streamId, tostring(self.settingValue))
    end
end

function SoilSettingChangeEvent:run(connection)
    -- SERVER ONLY: Validate and apply setting change
    if g_server == nil then return end

    -- Reject unknown settings and local-only settings - never apply to server state
    local def = SettingsSchema and SettingsSchema.byId and SettingsSchema.byId[self.settingName]
    if not def then
        SoilLogger.warning("Server: Rejected unknown setting '%s' from network event", tostring(self.settingName))
        return
    end
    if def.localOnly then return end

    -- Validate player is admin (master user)
    if not connection:getIsServer() then
        local user = g_currentMission.userManager and g_currentMission.userManager:getUserByConnection(connection)
        if not user or not user:getIsMasterUser() then
            SoilLogger.warning("Player %s (non-admin) tried to change settings - denied",
                user and user:getNickname() or "Unknown")
            return
        end
    end

    -- Validate the value against the schema before applying - without this an
    -- out-of-range number from a buggy/modified client (e.g. difficulty=99)
    -- would be stored in server state and broadcast to everyone.
    self.settingValue = SettingsSchema.validate(self.settingName, self.settingValue)
    if self.settingValue == nil then return end

    -- Apply setting on server
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local settings = g_SoilFertilityManager.settings
        local oldValue = settings[self.settingName]

        -- Update the setting (an admin's deliberate change: ends a session force)
        if type(settings.noteExplicitChange) == "function" then settings:noteExplicitChange(self.settingName) end
        settings[self.settingName] = self.settingValue
        settings:save()

        SoilLogger.info("Server: Setting '%s' changed from %s to %s",
            self.settingName, tostring(oldValue), tostring(self.settingValue))

        -- Re-initialize system if enabled state changed
        if self.settingName == "enabled" and g_SoilFertilityManager.soilSystem then
            if self.settingValue then
                -- Only re-initialize if the system is not already running
                if not g_SoilFertilityManager.soilSystem.isInitialized then
                    g_SoilFertilityManager.soilSystem:initialize()
                end
            end
        end

        -- Broadcast to ALL clients including the original sender.
        -- On dedicated servers the admin is a client - excluding them (old behaviour)
        -- meant their own panel never reflected the confirmed value (issue #208).
        if g_server then
            g_server:broadcastEvent(
                SoilSettingSyncEvent.new(self.settingName, self.settingValue)
            )
        end
    end
end

-- ========================================
-- AUTHORIZATION (MAINTENANCE rows 85, 110, 111)
-- ========================================
-- WHICH SIDE IS THIS, AND WHO SENT IT. Three engine facts every check below rests
-- on, read from the decompiled scripts:
--   * A listen host is BOTH g_server and g_client (gui/MPLoadingScreen.lua:436-437),
--     so a "g_client == nil" test cannot tell a host from a pure client. A client's
--     event reaches the host's readStream with that client's connection
--     (network/Server.lua:436) and readStream calls run, so a guard on g_client alone
--     let a modified client apply forged settings and field data to the host, which
--     then saved and rebroadcast them. The side test is the SERVER'S presence.
--   * A pure client reads with its server connection, created with isServer = true
--     (network/Client.lua:152); the host's connections to its clients are created
--     with isServer = false (network/Server.lua:454); Connection:getIsServer is that
--     flag (network/Connection.lua:146-148). The local loopback runs on stream 0
--     with the reversed flag (Connection.lua:47, :71-74; getIsLocal :149-151).
--   * The sender's farm is the server's own player record for the connection
--     (FSBaseMission:getFarmId, FSBaseMission.lua:1067: nil for a connection with no
--     player, the local player's farm for a nil connection), never a wire value and
--     never a farm-1 fallback.

--- True when a server-to-client event may apply here: this side is not a server, and
--- the event came in on this client's server connection. A nil connection is the
--- engine's local delivery (Connection.lua:71-74), which never carries these events.
local function sfAppliesOnClient(connection)
    if g_server ~= nil then return false end
    if connection ~= nil and type(connection.getIsServer) == "function" and not connection:getIsServer() then
        return false
    end
    return true
end

--- The farm acting through connection, from the server's player record; nil when the
--- engine cannot name one (no mission, no method, no player record). Fails closed.
function SoilNetworkEvents_ActingFarmId(connection)
    local mission = g_currentMission
    if mission == nil or type(mission.getFarmId) ~= "function" then return nil end
    local ok, farmId = pcall(mission.getFarmId, mission, connection)
    if not ok or type(farmId) ~= "number" then return nil end
    return farmId
end

--- On the server: may the sender on connection act on vehicle? The host's own local
--- delivery (the loopback, Connection.lua:47) is its own hand and stands as before; a
--- remote client must be a player whose farm the ENGINE'S OWN access rule admits to
--- the vehicle: AccessHandler:canFarmAccess (farms/AccessHandler.lua:19-34): the
--- owner's farm, a vehicle owned by EVERYONE, or a farm contracting for the owner
--- (canFarmAccessOtherId :35-49 through Farm:getIsContractingFor, farms/Farm.lua:476),
--- as the engine's AnimalMoveEvent tests its own objects (:78). Owner equality alone
--- refused contractors (the review blocker on #1006). Anything the engine cannot vouch
--- for is refused.
function SoilNetworkEvents_ConnectionMayControlVehicle(connection, vehicle)
    if connection == nil then return true end
    if type(connection.getIsLocal) == "function" and connection:getIsLocal() then return true end
    local farmId = SoilNetworkEvents_ActingFarmId(connection)
    if farmId == nil or farmId <= 0 then return false end
    local handler = g_currentMission and g_currentMission.accessHandler
    if handler == nil or type(handler.canFarmAccess) ~= "function" then return false end
    local ok, allowed = pcall(handler.canFarmAccess, handler, farmId, vehicle)
    return ok and allowed == true
end

--- [SF-73] On the server: may the sender on connection switch this vehicle's AUTO,
--- which is target automatic, a money and tank mode?
--- Beyond the access rule above (Implementation v1.1 section 6): the vehicle exists
--- and is not being deleted (Vehicle.lua:1096, :1133), the connection resolves to a
--- user (UserManager:getUserByConnection, users/UserManager.lua:74), the sender's
--- farm is a real farm and not the spectator farm (FarmManager.SPECTATOR_FARM_ID = 0,
--- farms/FarmManager.lua:5), and it is the farm ACTIVELY operating the vehicle
--- combination (the root's getActiveFarm: Enterable's controller farm while someone
--- drives, else the owner, Enterable.lua:1150-1157, Vehicle.lua:1905). A contractor
--- driving the owner's machine is its active farm; another farm's player is not.
--- The host's own hand (nil or local connection) stands as before.
function SoilNetworkEvents_ConnectionMayToggleTarget(connection, vehicle)
    if vehicle == nil or vehicle.isDeleted == true or vehicle.isDeleting == true then return false end
    if connection == nil then return true end
    if type(connection.getIsLocal) == "function" and connection:getIsLocal() then return true end
    local mission = g_currentMission
    local users = mission and mission.userManager
    if users == nil or type(users.getUserByConnection) ~= "function" then return false end
    local okU, user = pcall(users.getUserByConnection, users, connection)
    if not okU or user == nil then return false end
    local farmId = SoilNetworkEvents_ActingFarmId(connection)
    if farmId == nil or farmId <= 0 then return false end
    local root = vehicle.rootVehicle or vehicle
    if type(root.getActiveFarm) ~= "function" then return false end
    local okA, activeFarm = pcall(root.getActiveFarm, root)
    return okA and activeFarm == farmId
end

-- ========================================
-- READ BOUNDS (MAINTENANCE row 112)
-- ========================================
-- The server reads every registered event a client sends (network/Server.lua:436)
-- BEFORE any guard in run, so a forged count in a readStream loop is a hang vector on
-- every host, dedicated servers included. Two rules. A server-to-client event's
-- readStream returns at once on the wrong side (the side test above), reading
-- nothing. Every count is held to its WRITER'S own bound: a count above it, or a short
-- stream (nil), is a forged stream and the event refuses: it reads no further, marks
-- itself (self.refused) and never runs. Reading short costs nobody but the sender: the
-- server's event branch handles one message per packet with no loop (Server.lua
-- :413-448), and a sender puts each event on its own stream (netSendStream right after
-- writeStream, Connection.lua:99), so the unread rest is that one packet's and no
-- other. The engine's own bit check (Server.lua:438-446) runs only when the SENDER wrote
-- the debug flag (read at :427; written as g_networkDebug with the size word only when
-- set, Connection.lua:85-90): a forged stream writes false, so a refused event leaves
-- no error line.
local SF_MAX_SYNC_FIELDS     = 4096   -- the legacy inline header; the join sends its fields in batches today (32 each). Farmland ids on shipped maps run in the low hundreds.
local SF_MAX_BUFFER_TYPES    = 2 ^ ((FillTypeManager and FillTypeManager.SEND_NUM_BITS) or 8)   -- a nutrient buffer is keyed by fill type index (fillTypes/FillTypeManager.lua:6, 8 bits)
local SF_ZONE_SYNC_MAX       = 500    -- the batch writer's own cap, hoisted from its local so the readers hold the same number
local SF_SYNC_ROWS_PER_EVENT = 16     -- rows per value-map chunk, the dispatcher's bound (hoisted from below the reader)

--- A count a writer could have written: a number from 0 to its bound.
local function sfCountWithinBound(count, bound)
    return type(count) == "number" and count >= 0 and count <= bound
end

-- ========================================
-- SETTING SYNC EVENT (Server -> Clients)
-- ========================================
SoilSettingSyncEvent = SoilSettingSyncEvent or {}
SoilSettingSyncEvent_mt = Class(SoilSettingSyncEvent, Event)

InitEventClass(SoilSettingSyncEvent, "SoilSettingSyncEvent")

function SoilSettingSyncEvent.emptyNew()
    return Event.new(SoilSettingSyncEvent_mt)
end

function SoilSettingSyncEvent.new(settingName, settingValue)
    local self = SoilSettingSyncEvent.emptyNew()
    self.settingName = settingName
    self.settingValue = settingValue
    return self
end

function SoilSettingSyncEvent:readStream(streamId, connection)
    if not sfAppliesOnClient(connection) then self.refused = "WRONG_SIDE" return end
    self.settingName = streamReadString(streamId)
    local valueType = streamReadUInt8(streamId)

    if valueType == SoilConstants.NETWORK.VALUE_TYPE.BOOLEAN then
        self.settingValue = streamReadBool(streamId)
    elseif valueType == SoilConstants.NETWORK.VALUE_TYPE.NUMBER then
        self.settingValue = streamReadInt32(streamId)
    else
        self.settingValue = streamReadString(streamId)
    end

    self:run(connection)
end

function SoilSettingSyncEvent:writeStream(streamId, connection)
    streamWriteString(streamId, self.settingName)

    if type(self.settingValue) == "boolean" then
        streamWriteUInt8(streamId, SoilConstants.NETWORK.VALUE_TYPE.BOOLEAN)
        streamWriteBool(streamId, self.settingValue)
    elseif type(self.settingValue) == "number" then
        streamWriteUInt8(streamId, SoilConstants.NETWORK.VALUE_TYPE.NUMBER)
        streamWriteInt32(streamId, self.settingValue)
    else
        streamWriteUInt8(streamId, SoilConstants.NETWORK.VALUE_TYPE.STRING)
        streamWriteString(streamId, tostring(self.settingValue))
    end
end

function SoilSettingSyncEvent:run(connection)
    -- CLIENT ONLY: receive a setting from the server. The side test is the server's
    -- absence plus the server connection (MAINTENANCE row 85, the note at the top of
    -- the file): a g_client test passed on a listen host too, and this write has no
    -- schema check, so a forged name could even shadow the settings' own methods.
    if not sfAppliesOnClient(connection) then return end

    -- Local-only settings are never synced from server; keep each player's own value
    local def = SettingsSchema and SettingsSchema.byId and SettingsSchema.byId[self.settingName]
    if def and def.localOnly then return end

    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local oldValue = g_SoilFertilityManager.settings[self.settingName]
        g_SoilFertilityManager.settings[self.settingName] = self.settingValue

        SoilLogger.info("Client: Setting '%s' synced from %s to %s",
            self.settingName, tostring(oldValue), tostring(self.settingValue))

        -- A synced difficulty change must force the soften toggles on the client too, so
        -- it matches the server (which enforced in save() but only broadcasts the changed
        -- setting). Deterministic, so no extra sync traffic is needed. Cheap on any sync.
        if self.settingName == "difficulty"
            and g_SoilFertilityManager.settings.enforceBypassLock then
            g_SoilFertilityManager.settings:enforceBypassLock()
        end

        -- Refresh UI if open
        if g_SoilFertilityManager.settingsUI then
            g_SoilFertilityManager.settingsUI:refreshUI()
        end
    end
end

-- ========================================
-- FULL SYNC REQUEST (Client -> Server)
-- ========================================
SoilRequestFullSyncEvent = SoilRequestFullSyncEvent or {}
SoilRequestFullSyncEvent_mt = Class(SoilRequestFullSyncEvent, Event)

InitEventClass(SoilRequestFullSyncEvent, "SoilRequestFullSyncEvent")

function SoilRequestFullSyncEvent.emptyNew()
    return Event.new(SoilRequestFullSyncEvent_mt)
end

function SoilRequestFullSyncEvent.new()
    return SoilRequestFullSyncEvent.emptyNew()
end

function SoilRequestFullSyncEvent:readStream(streamId, connection)
    self:run(connection)
end

function SoilRequestFullSyncEvent:writeStream(streamId, connection)
    -- No data needed
end

function SoilRequestFullSyncEvent:run(connection)
    -- SERVER ONLY: Send settings immediately, then stream field data in small
    -- batches so the main thread is never blocked for large maps (issue #212).
    if g_server == nil or not connection then return end
    if not g_SoilFertilityManager or not g_SoilFertilityManager.settings then return end

    local soilSystem = g_SoilFertilityManager.soilSystem
    local fieldData  = soilSystem and soilSystem.fieldData or {}

    -- Count fields
    local fieldCount = 0
    for _ in pairs(fieldData) do fieldCount = fieldCount + 1 end

    if soilSystem and soilSystem.fieldsScanPending then
        SoilLogger.warning("Server: Sync requested but field scan still pending (%d fields ready) - client will retry", fieldCount)
    else
        SoilLogger.info("Server: Sending full sync to client (%d fields)", fieldCount)
    end

    -- Step 1: send settings + empty fields immediately so the client
    -- unblocks and stops the retry timer right away.
    connection:sendEvent(SoilFullSyncEvent.new(g_SoilFertilityManager.settings, {}))

    -- [SF-22] Piggyback the requesting farm's PRIVATE walked-mask FULL onto the
    -- join handshake, so a joining client gets its own farm's mask right away and
    -- never another farm's bytes. Sits before the field-count early return so an
    -- empty-map join still delivers the mask. No-op for a non-ordinary farm.
    SoilNetworkEvents_SendScoutingMaskFull(connection)

    -- 2058 slice 2: and the server-owned Smart Sensor switch states, so a late joiner
    -- does not compute section suppression from an empty table while every earlier peer
    -- computes it from a switch that is on.
    if type(SoilNetworkEvents_SendSensorStatesFull) == "function" then
        SoilNetworkEvents_SendSensorStatesFull(connection)
    end

    -- Step 2: nothing to batch - we're done.
    if fieldCount == 0 then return end

    -- Step 3: build a sorted id list for deterministic batching.
    local fieldIds = {}
    for id in pairs(fieldData) do fieldIds[#fieldIds + 1] = id end
    table.sort(fieldIds)

    local batchSize    = SoilConstants.NETWORK.FULL_SYNC_BATCH_SIZE
    local batchDelay   = SoilConstants.NETWORK.FULL_SYNC_BATCH_DELAY
    local totalBatches = math.ceil(#fieldIds / batchSize)

    -- Step 4: Choose sync strategy based on server type.
    --
    -- Dedicated servers (g_dedicatedServer ~= nil) use a different connection
    -- lifecycle: the connection object captured in a closure is NOT guaranteed
    -- to remain valid across update ticks, causing the deferred batchDispatcher
    -- to crash with "attempt to call missing method" errors (issue #228).
    --
    -- Fix: on dedicated servers send all batches synchronously in a tight loop
    -- right now, while the connection is guaranteed alive. The main-thread-block
    -- concern that motivated batching (issue #212) is less of a problem on dedi
    -- servers which run headless without a render frame budget to protect.
    --
    -- On listen servers (local host / singleplayer) the original addUpdateable
    -- approach is kept so the UI stays responsive during large syncs.

    local isDedicatedServer = (g_dedicatedServer ~= nil)
    -- MAINTENANCE row 120: with no addUpdateable (unreachable today: BaseMission:addUpdateable
    -- always exists, BaseMission.lua:534) the same synchronous batches go out. The old
    -- fallback sent every field as ONE batch, which the reader refuses above
    -- FULL_SYNC_BATCH_SIZE (row 112), so a map over 32 fields synced nothing. One writer, one
    -- reader, one number.
    local canDrip = g_currentMission ~= nil and g_currentMission.addUpdateable ~= nil

    if isDedicatedServer or not canDrip then
        -- Dedicated server path (and the no-addUpdateable case): send all batches immediately in a loop.
        SoilLogger.info("Server: %s - sending %d fields in synchronous batches",
            isDedicatedServer and "Dedicated server detected" or "addUpdateable unavailable", fieldCount)
        for batchIndex = 1, totalBatches do
            local startIdx = (batchIndex - 1) * batchSize + 1
            local endIdx   = math.min(batchIndex * batchSize, #fieldIds)
            local batch    = {}
            for i = startIdx, endIdx do
                local id = fieldIds[i]
                batch[id] = fieldData[id]
            end
            local isLast = (batchIndex == totalBatches)
            connection:sendEvent(SoilFieldBatchSyncEvent.new(batch, isLast))
            SoilLogger.debug("Server: Field batch %d/%d sent (%d fields)", batchIndex, totalBatches, endIdx - startIdx + 1)
        end
    else
        -- Listen server / local host path: drip-feed batches via addUpdateable
        -- so the render thread is not blocked for large maps (issue #212).
        local batchDispatcher = {
            batchIndex   = 1,
            timer        = 0,
            batchSize    = batchSize,
            batchDelay   = batchDelay,
            totalBatches = totalBatches,
            fieldIds     = fieldIds,
            fieldData    = fieldData,
            connection   = connection,

            update = function(self, dt)
                -- Guard: connection may have dropped or all batches sent
                if not self.connection or self.batchIndex > self.totalBatches then
                    g_currentMission:removeUpdateable(self)
                    return
                end

                -- Throttle: wait batchDelay ms between sends
                self.timer = self.timer + dt
                if self.timer < self.batchDelay then return end
                self.timer = 0

                local startIdx = (self.batchIndex - 1) * self.batchSize + 1
                local endIdx   = math.min(self.batchIndex * self.batchSize, #self.fieldIds)
                local batch    = {}
                for i = startIdx, endIdx do
                    local id = self.fieldIds[i]
                    batch[id] = self.fieldData[id]
                end

                local isLast = (self.batchIndex == self.totalBatches)
                self.connection:sendEvent(SoilFieldBatchSyncEvent.new(batch, isLast))

                SoilLogger.debug("Server: Field batch %d/%d sent (%d fields)",
                    self.batchIndex, self.totalBatches, endIdx - startIdx + 1)

                self.batchIndex = self.batchIndex + 1

                if isLast then
                    g_currentMission:removeUpdateable(self)
                end
            end
        }
        g_currentMission:addUpdateable(batchDispatcher)
        SoilLogger.info("Server: Batch dispatcher registered (%d batches of %d fields)", totalBatches, batchSize)
    end

    -- REFINED: stream the per-pixel value maps after the field data
    -- (own dispatcher, interleaves safely with the field batch dispatcher).
    if SoilNetworkEvents_SendValueMaps then
        SoilNetworkEvents_SendValueMaps(connection)
    end
end

-- ========================================
-- FULL SYNC RESPONSE (Server -> Client)
-- ========================================
SoilFullSyncEvent = SoilFullSyncEvent or {}
SoilFullSyncEvent_mt = Class(SoilFullSyncEvent, Event)

InitEventClass(SoilFullSyncEvent, "SoilFullSyncEvent")

function SoilFullSyncEvent.emptyNew()
    return Event.new(SoilFullSyncEvent_mt)
end

function SoilFullSyncEvent.new(settings, fieldData)
    local self = SoilFullSyncEvent.emptyNew()
    self.settings = settings
    self.fieldData = fieldData or {}
    return self
end

-- #1210: the disease carry summary on every field delivery, after the existing values
-- (the pest carry values follow it): the largest effective inoculum record (points), its
-- pathogen id ("" when not scouted) and its class ("R", "S" or "").
function SoilNetworkEvents_WriteDiseaseCarry(streamId, field)
    streamWriteFloat32(streamId, field.diseaseCarry or 0)
    streamWriteString(streamId, field.diseaseCarryId or "")
    streamWriteString(streamId, field.diseaseCarryClass or "")
end

function SoilNetworkEvents_ReadDiseaseCarry(streamId)
    local amount = streamReadFloat32(streamId)
    local id = streamReadString(streamId)
    local cls = streamReadString(streamId)
    return amount, id, cls
end

--- Put a received summary on a client field, clamped; an unknown id reads as unscouted.
function SoilNetworkEvents_ApplyDiseaseCarry(field, amount, id, cls)
    if type(amount) ~= "number" or amount ~= amount then amount = 0 end
    field.diseaseCarry = math.max(0, math.min(100, amount))
    local defs = SoilConstants and SoilConstants.DISEASE_DEFS
    field.diseaseCarryId = (type(id) == "string" and defs ~= nil and defs[id] ~= nil) and id or ""
    field.diseaseCarryClass = (cls == "R" or cls == "S") and cls or ""
end

function SoilFullSyncEvent:readStream(streamId, connection)
    if not sfAppliesOnClient(connection) then self.refused = "WRONG_SIDE" return end
    self.settings = {}

    -- Read all non-local settings in schema order (matches writeStream iteration)
    for _, def in ipairs(SettingsSchema.definitions) do
        if not def.localOnly then
            if def.type == "boolean" then
                self.settings[def.id] = streamReadBool(streamId)
            elseif def.type == "number" then
                self.settings[def.id] = streamReadInt32(streamId)
            end
        end
    end

    -- Read field data
    self.fieldData = {}
    local fieldCount = streamReadInt32(streamId)
    local corruptionDetected = false
    if not sfCountWithinBound(fieldCount, SF_MAX_SYNC_FIELDS) then self.refused = "FIELD_COUNT" return end

    for i = 1, fieldCount do
        local fieldId = streamReadInt32(streamId)
        local fieldArea = streamReadFloat32(streamId)
        local nitrogen = streamReadFloat32(streamId)
        local phosphorus = streamReadFloat32(streamId)
        local potassium = streamReadFloat32(streamId)
        local organicMatter = streamReadFloat32(streamId)
        local pH = streamReadFloat32(streamId)
        -- [SF-79] pH travels as a REPORT. pHReportValid says whether the sender had
        -- a current positional report for this field; a false flag never overwrites
        -- local/zone/display pH as authoritative soil.
        local pHReportValid = streamReadBool(streamId)
        local lastCrop = streamReadString(streamId)
        local lastCrop2 = streamReadString(streamId)
        local lastCrop3 = streamReadString(streamId)
        local rotationBonusDaysLeft = streamReadInt32(streamId)
        local legumeCreditHa = streamReadFloat32(streamId)
        local lastHarvest = streamReadInt32(streamId)
        local fertilizerApplied = streamReadFloat32(streamId)
        local weedPressure = streamReadFloat32(streamId)
        local herbDays = streamReadInt32(streamId)
        local pestPressure = streamReadFloat32(streamId)
        local pestDays = streamReadInt32(streamId)
        local diseasePressure = streamReadFloat32(streamId)
        local diseaseDays = streamReadInt32(streamId)
        local dryDays = streamReadInt32(streamId)
        local burnDays = streamReadInt32(streamId)
        local coverageFrac = streamReadFloat32(streamId)
        local compaction = streamReadFloat32(streamId)
        -- RSF-F905: amendment burn pair (value + owner-written known flag).
        local amendBurnPen   = streamReadFloat32(streamId)
        local amendBurnKnown = streamReadBool(streamId)

        -- Read nutrient buffer (V1.7)
        local buffer = {}
        local bufferCount = streamReadInt32(streamId)
        if not sfCountWithinBound(bufferCount, SF_MAX_BUFFER_TYPES) then self.refused = "BUFFER_COUNT" return end
        for j = 1, bufferCount do
            local ftIdx = streamReadInt32(streamId)
            local amount = streamReadFloat32(streamId)
            buffer[ftIdx] = amount
        end

        -- Named active disease (appended last by writeStream)
        local activeDisease = streamReadString(streamId)
        if activeDisease == "" then activeDisease = nil end
        local diseaseDiscovered = streamReadBool(streamId)

        -- Organic certification (consume unconditionally to keep stream aligned)
        local orgState  = streamReadInt32(streamId)
        local orgStart  = streamReadInt32(streamId)
        local orgCert   = streamReadInt32(streamId)
        local orgBreach = streamReadInt32(streamId)
        -- CD-11 bands (consume unconditionally to keep the stream aligned)
        local resBands  = ResistanceBands.readStream(streamId)
        local everScouted = streamReadBool(streamId)   -- CD-11 durable scout bit, right after the bands
        -- #1210: the disease carry summary (after the existing values; pest carry follows).
        local dcAmount, dcId, dcClass = SoilNetworkEvents_ReadDiseaseCarry(streamId)

        -- Validate and sanitize field data
        local function validateNumber(value, min, max, default, name)
            if type(value) ~= "number" or value ~= value then  -- Check for NaN
                SoilLogger.warning("Corrupt MP data: Field %d %s is invalid (NaN) - using default %s", fieldId, name, tostring(default))
                corruptionDetected = true
                return default
            end
            if value < min or value > max then
                SoilLogger.warning("Corrupt MP data: Field %d %s out of range (%s) - clamping to %s-%s", fieldId, name, tostring(value), tostring(min), tostring(max))
                corruptionDetected = true
                return math.max(min, math.min(max, value))
            end
            return value
        end

        -- Sanitize all numeric values
        nitrogen = validateNumber(nitrogen, SoilConstants.NUTRIENT_LIMITS.MIN, SoilConstants.NUTRIENT_LIMITS.MAX, 50, "nitrogen")
        phosphorus = validateNumber(phosphorus, SoilConstants.NUTRIENT_LIMITS.MIN, SoilConstants.NUTRIENT_LIMITS.MAX, 40, "phosphorus")
        potassium = validateNumber(potassium, SoilConstants.NUTRIENT_LIMITS.MIN, SoilConstants.NUTRIENT_LIMITS.MAX, 45, "potassium")
        organicMatter = validateNumber(organicMatter, SoilConstants.NUTRIENT_LIMITS.MIN, SoilConstants.NUTRIENT_LIMITS.ORGANIC_MATTER_MAX, 3.5, "organicMatter")
        pH = validateNumber(pH, SoilConstants.NUTRIENT_LIMITS.PH_MIN, SoilConstants.NUTRIENT_LIMITS.PH_MAX, SoilConstants.FIELD_DEFAULTS.pH, "pH")
        lastHarvest = validateNumber(lastHarvest, 0, 999999, 0, "lastHarvest")
        fertilizerApplied = validateNumber(fertilizerApplied, 0, 1000, 0, "fertilizerApplied")

        -- Validate fieldId
        if type(fieldId) ~= "number" or fieldId < 0 then
            SoilLogger.warning("Corrupt MP data: Invalid fieldId (%s) - skipping field", tostring(fieldId))
            corruptionDetected = true
        else
            self.fieldData[fieldId] = {
                fieldArea = math.max(0.01, fieldArea or 1.0),
                nitrogen = nitrogen,
                phosphorus = phosphorus,
                potassium = potassium,
                organicMatter = organicMatter,
                pH = pH,
                pHReportValid = pHReportValid == true,
                lastCrop = lastCrop,
                lastCrop2 = lastCrop2,
                lastCrop3 = lastCrop3,
                rotationBonusDaysLeft = rotationBonusDaysLeft,
                legumeCreditHa = math.max(0, legumeCreditHa or 0),
                lastHarvest = lastHarvest,
                fertilizerApplied = fertilizerApplied,
                weedPressure = weedPressure,
                herbicideDaysLeft = herbDays,
                pestPressure = pestPressure,
                insecticideDaysLeft = pestDays,
                diseasePressure = diseasePressure,
                fungicideDaysLeft = diseaseDays,
                activeDisease = activeDisease,
                activeDiseaseSeverity = (activeDisease and SoilDiseaseSystem) and SoilDiseaseSystem.yieldSeverity(activeDisease) or 1.0,
                diseaseDiscovered = diseaseDiscovered or false,
                fieldEverScouted = everScouted == true,
                dryDayCount = dryDays,
                burnDaysLeft = burnDays,
                coverageFraction = math.max(0, math.min(1, coverageFrac or 0)),
                compaction = math.max(0, math.min(100, compaction or 0)),
                amendBurnPenalty = math.max(0, math.min(1, amendBurnPen or 0)),
                amendBurnKnown = amendBurnKnown == true,
                nutrientBuffer = buffer,
                initialized = true
            }
            -- Clear empty strings
            if self.fieldData[fieldId].lastCrop == "" then
                self.fieldData[fieldId].lastCrop = nil
            end
            if self.fieldData[fieldId].lastCrop2 == "" then
                self.fieldData[fieldId].lastCrop2 = nil
            end
            if self.fieldData[fieldId].lastCrop3 == "" then
                self.fieldData[fieldId].lastCrop3 = nil
            end
            OrganicCertification.applyFieldOrganic(self.fieldData[fieldId], orgState, orgStart, orgCert, orgBreach)
            ResistanceBands.applyFieldBands(self.fieldData[fieldId], resBands)
            SoilNetworkEvents_ApplyDiseaseCarry(self.fieldData[fieldId], dcAmount, dcId, dcClass)
        end
    end

    -- Notify user if corruption was detected: on the receiving CLIENT only (row 85).
    -- A forged stream that reaches a listen host must not blink the host's HUD.
    if corruptionDetected and sfAppliesOnClient(connection) and g_currentMission and g_currentMission.hud then
        g_currentMission.hud:showBlinkingWarning(g_i18n:getText("sf_notify_sync_error"), 6000)
    end

    self:run(connection)
end

function SoilFullSyncEvent:writeStream(streamId, connection)
    -- Write all non-local settings in schema order (matches readStream iteration)
    for _, def in ipairs(SettingsSchema.definitions) do
        if not def.localOnly then
            if def.type == "boolean" then
                streamWriteBool(streamId, self.settings[def.id] == true)
            elseif def.type == "number" then
                streamWriteInt32(streamId, self.settings[def.id] or def.default)
            end
        end
    end

    -- Write field data
    local fieldCount = 0
    for _ in pairs(self.fieldData) do
        fieldCount = fieldCount + 1
    end
    streamWriteInt32(streamId, fieldCount)

    for fieldId, field in pairs(self.fieldData) do
        streamWriteInt32(streamId, fieldId)
        streamWriteFloat32(streamId, field.fieldArea or 1.0)
        streamWriteFloat32(streamId, field.nitrogen or SoilConstants.FIELD_DEFAULTS.nitrogen)
        streamWriteFloat32(streamId, field.phosphorus or SoilConstants.FIELD_DEFAULTS.phosphorus)
        streamWriteFloat32(streamId, field.potassium or SoilConstants.FIELD_DEFAULTS.potassium)
        streamWriteFloat32(streamId, field.organicMatter or SoilConstants.FIELD_DEFAULTS.organicMatter)
        streamWriteFloat32(streamId, field.pH or SoilConstants.FIELD_DEFAULTS.pH)
        -- [SF-79] report validity beside the pH report (false = not current local soil).
        streamWriteBool(streamId, field.pHReportValid ~= false)
        streamWriteString(streamId, field.lastCrop or "")
        streamWriteString(streamId, field.lastCrop2 or "")
        streamWriteString(streamId, field.lastCrop3 or "")
        streamWriteInt32(streamId, field.rotationBonusDaysLeft or 0)
        streamWriteFloat32(streamId, field.legumeCreditHa or 0)
        streamWriteInt32(streamId, field.lastHarvest or 0)
        streamWriteFloat32(streamId, field.fertilizerApplied or 0)
        streamWriteFloat32(streamId, field.weedPressure or 0)
        streamWriteInt32(streamId, field.herbicideDaysLeft or 0)
        streamWriteFloat32(streamId, field.pestPressure or 0)
        streamWriteInt32(streamId, field.insecticideDaysLeft or 0)
        streamWriteFloat32(streamId, field.diseasePressure or 0)
        streamWriteInt32(streamId, field.fungicideDaysLeft or 0)
        streamWriteInt32(streamId, field.dryDayCount or 0)
        streamWriteInt32(streamId, field.burnDaysLeft or 0)
        streamWriteFloat32(streamId, field.coverageFraction or 0)
        streamWriteFloat32(streamId, field.compaction or 0)
        -- RSF-F905: amendment burn pair. Only the owner writes this stream, so the
        -- flag is always true and the value is authoritative, including zero.
        streamWriteFloat32(streamId, field.amendBurnPenalty or 0)
        streamWriteBool(streamId, true)

        -- Write nutrient buffer (V1.7)
        local buffer = field.nutrientBuffer or {}
        local bCount = 0
        for _ in pairs(buffer) do bCount = bCount + 1 end
        streamWriteInt32(streamId, bCount)
        for ftIdx, amount in pairs(buffer) do
            streamWriteInt32(streamId, ftIdx)
            streamWriteFloat32(streamId, amount)
        end

        -- Named active disease (appended last to keep older alignment intact)
        streamWriteString(streamId, field.activeDisease or "")
        streamWriteBool(streamId, field.diseaseDiscovered or false)

        -- Organic certification (state enum + startDay + certifiedDay + breaches)
        local orgState, orgStart, orgCert, orgBreach = OrganicCertification.encodeFieldOrganic(field)
        streamWriteInt32(streamId, orgState)
        streamWriteInt32(streamId, orgStart)
        streamWriteInt32(streamId, orgCert)
        streamWriteInt32(streamId, orgBreach)

        -- CD-11: per-mode resistance bands (server-computed; never a raw score).
        ResistanceBands.writeStream(streamId, field)
        -- CD-11: the durable scout bit rides after the bands on every field delivery.
        streamWriteBool(streamId, field.fieldEverScouted == true)
        -- #1210: the disease carry summary (after the existing values; pest carry follows).
        SoilNetworkEvents_WriteDiseaseCarry(streamId, field)
    end
end

function SoilFullSyncEvent:run(connection)
    -- CLIENT ONLY: Receive settings from server.
    -- Field data is no longer bundled here; it arrives via SoilFieldBatchSyncEvent
    -- packets sent immediately after this one (issue #212 chunked-sync fix).
    -- The side test is the server's absence plus the server connection (row 85): a
    -- g_client test passed on a listen host, where this event replaces every setting
    -- and, on the legacy path, the whole fieldData table the host then saves.
    if not sfAppliesOnClient(connection) or not g_SoilFertilityManager then return end

    SoilLogger.info("Client: Received full sync header from server (settings + %d legacy fields)", self:getFieldCount())

    -- Apply all non-local settings from schema (auto-covers any new settings)
    local settings = g_SoilFertilityManager.settings
    for _, def in ipairs(SettingsSchema.definitions) do
        if not def.localOnly then
            settings[def.id] = self.settings[def.id]
        end
    end

    -- Legacy path: if the server sent field data inline (old server version),
    -- apply it directly so we stay backwards-compatible.
    local legacyCount = self:getFieldCount()
    if legacyCount > 0 and g_SoilFertilityManager.soilSystem then
        g_SoilFertilityManager.soilSystem.fieldData = self.fieldData
        SoilLogger.info("Client: Applied %d legacy inline fields", legacyCount)
    end

    -- Mark sync as received (stops retry timer).
    -- Field batches are additive; the retry guard is satisfied by the header.
    SoilNetworkEvents_OnFullSyncReceived()

    -- Refresh UI if open
    if g_SoilFertilityManager.settingsUI then
        g_SoilFertilityManager.settingsUI:refreshUI()
    end

    local diffNames = { "Simple", "Realistic", "Hardcore" }
    local diffName  = diffNames[settings.difficulty] or "Unknown"
    SoilLogger.info("Client: Settings synced - Enabled: %s, Difficulty: %s",
        tostring(settings.enabled), diffName)
end

function SoilFullSyncEvent:getFieldCount()
    local count = 0
    for _ in pairs(self.fieldData) do
        count = count + 1
    end
    return count
end

-- The per-pass coverage and the just-sown crop ride the end of every per-field payload
-- of the batch and the single-field events. Both events REPLACE the client's field table
-- wholesale, and the client's field info reads these values (the HUD Pass line, the
-- sprayer panel, the crop name before the crop shows), so a value that does not travel
-- reads 0 or nil on the client. tilledSinceHarvest and noTillActive are read only by the
-- server's daily soil step, so they stay off the wire.
local function sfWriteSessionTail(streamId, field)
    streamWriteFloat32(streamId, field.sessionCoverageFraction or 0)
    streamWriteString(streamId, field.sessionLastProduct or "")
    streamWriteBool(streamId, field._geometricCoverageOwner == true)
    streamWriteString(streamId, field.sownCrop or "")
    -- #1197: the planned crop and the farm that made it. Every peer reads the plan from here;
    -- the reader refuses it unless that farm still owns the farmland (PlannedCrop.read).
    PlannedCrop.writeStream(streamId, field)
end

local function sfReadSessionTail(streamId)
    local frac    = streamReadFloat32(streamId)
    local product = streamReadString(streamId)
    local owner   = streamReadBool(streamId)
    local sown    = streamReadString(streamId)
    local plannedCrop, plannedBy = PlannedCrop.readStream(streamId)
    if frac ~= frac then frac = 0 end   -- NaN falls to 0, not into the HUD
    return {
        plannedCrop             = plannedCrop,
        plannedByFarmId         = plannedBy,
        sessionCoverageFraction = math.max(0, math.min(1, frac)),
        sessionLastProduct      = product ~= "" and product or nil,
        _geometricCoverageOwner = owner == true or nil,
        sownCrop                = sown ~= "" and sown or nil,
    }
end

-- ========================================
-- FIELD BATCH SYNC EVENT (Server -> Client)
-- ========================================
-- Part of the chunked full-sync flow introduced in issue #212.
-- The server sends one of these per batch of fields after the initial
-- SoilFullSyncEvent (which carries settings + signals sync start).
-- isLast=true on the final batch so the client can finalise.
SoilFieldBatchSyncEvent = SoilFieldBatchSyncEvent or {}
SoilFieldBatchSyncEvent_mt = Class(SoilFieldBatchSyncEvent, Event)

InitEventClass(SoilFieldBatchSyncEvent, "SoilFieldBatchSyncEvent")

function SoilFieldBatchSyncEvent.emptyNew()
    return Event.new(SoilFieldBatchSyncEvent_mt)
end

function SoilFieldBatchSyncEvent.new(batchFields, isLast)
    local self = SoilFieldBatchSyncEvent.emptyNew()
    self.batchFields = batchFields or {}
    self.isLast      = isLast or false
    return self
end

function SoilFieldBatchSyncEvent:writeStream(streamId, connection)
    -- Count fields in this batch
    local count = 0
    for _ in pairs(self.batchFields) do count = count + 1 end

    streamWriteInt32(streamId, count)
    streamWriteBool(streamId, self.isLast)

    for fieldId, field in pairs(self.batchFields) do
        streamWriteInt32(streamId,   fieldId)
        streamWriteFloat32(streamId, field.fieldArea          or 1.0)
        streamWriteFloat32(streamId, field.nitrogen           or SoilConstants.FIELD_DEFAULTS.nitrogen)
        streamWriteFloat32(streamId, field.phosphorus         or SoilConstants.FIELD_DEFAULTS.phosphorus)
        streamWriteFloat32(streamId, field.potassium          or SoilConstants.FIELD_DEFAULTS.potassium)
        streamWriteFloat32(streamId, field.organicMatter      or SoilConstants.FIELD_DEFAULTS.organicMatter)
        streamWriteFloat32(streamId, field.pH                 or SoilConstants.FIELD_DEFAULTS.pH)
        -- [SF-79] report validity beside the pH report.
        streamWriteBool(streamId, field.pHReportValid ~= false)
        streamWriteString(streamId,  field.lastCrop           or "")
        streamWriteString(streamId,  field.lastCrop2          or "")
        streamWriteString(streamId,  field.lastCrop3          or "")
        streamWriteInt32(streamId,   field.rotationBonusDaysLeft or 0)
        streamWriteFloat32(streamId, field.legumeCreditHa     or 0)
        streamWriteInt32(streamId,   field.lastHarvest        or 0)
        streamWriteFloat32(streamId, field.fertilizerApplied  or 0)
        streamWriteFloat32(streamId, field.weedPressure       or 0)
        streamWriteInt32(streamId,   field.herbicideDaysLeft  or 0)
        streamWriteFloat32(streamId, field.pestPressure       or 0)
        streamWriteInt32(streamId,   field.insecticideDaysLeft or 0)
        streamWriteFloat32(streamId, field.diseasePressure    or 0)
        streamWriteInt32(streamId,   field.fungicideDaysLeft  or 0)
        streamWriteInt32(streamId,   field.dryDayCount        or 0)
        streamWriteInt32(streamId,   field.burnDaysLeft       or 0)
        streamWriteFloat32(streamId, field.coverageFraction   or 0)
        streamWriteFloat32(streamId, field.compaction         or 0)
        -- RSF-F905: amendment burn pair (owner-written, always known).
        streamWriteFloat32(streamId, field.amendBurnPenalty   or 0)
        streamWriteBool(streamId, true)

        -- Nutrient buffer (V1.7)
        local buffer = field.nutrientBuffer or {}
        local bCount = 0
        for _ in pairs(buffer) do bCount = bCount + 1 end
        streamWriteInt32(streamId, bCount)
        for ftIdx, amount in pairs(buffer) do
            streamWriteInt32(streamId,   ftIdx)
            streamWriteFloat32(streamId, amount)
        end

        -- Zone cell data: per-cell soil state for the PDA cell-report overlay.
        -- Capped at 500 cells per field to prevent packet overflow on large fields.
        local zd = field.zoneData or {}

        -- Pass 1: count without building an intermediate table
        local zdCount = 0
        for _ in pairs(zd) do
            zdCount = zdCount + 1
            if zdCount >= SF_ZONE_SYNC_MAX then break end
        end
        streamWriteInt32(streamId, zdCount)

        -- Pass 2: serialize directly into the stream
        local sent = 0
        for cellKey, cell in pairs(zd) do
            if sent >= SF_ZONE_SYNC_MAX then break end
            sent = sent + 1
            streamWriteInt32(streamId,   tonumber(cellKey) or 0)
            streamWriteFloat32(streamId, cell.N  or 0)
            streamWriteFloat32(streamId, cell.P  or 0)
            streamWriteFloat32(streamId, cell.K  or 0)
            streamWriteFloat32(streamId, cell.pH or 6.0)
            streamWriteFloat32(streamId, cell.OM or 0)
            streamWriteFloat32(streamId, cell.weedPressure    or 0)
            streamWriteFloat32(streamId, cell.pestPressure    or 0)
            streamWriteFloat32(streamId, cell.diseasePressure or 0)
            streamWriteFloat32(streamId, cell.compaction      or 0)
        end

        -- Named active disease (appended last to keep zone alignment intact)
        streamWriteString(streamId, field.activeDisease or "")
        streamWriteBool(streamId, field.diseaseDiscovered or false)

        -- Organic certification (state enum + startDay + certifiedDay + breaches)
        local orgState, orgStart, orgCert, orgBreach = OrganicCertification.encodeFieldOrganic(field)
        streamWriteInt32(streamId, orgState)
        streamWriteInt32(streamId, orgStart)
        streamWriteInt32(streamId, orgCert)
        streamWriteInt32(streamId, orgBreach)

        -- CD-11: per-mode resistance bands (server-computed; never a raw score).
        ResistanceBands.writeStream(streamId, field)
        -- CD-11: the durable scout bit rides after the bands on every field delivery.
        streamWriteBool(streamId, field.fieldEverScouted == true)
        -- #1210: the disease carry summary (after the existing values; pest carry follows).
        SoilNetworkEvents_WriteDiseaseCarry(streamId, field)
        sfWriteSessionTail(streamId, field)
    end
end

function SoilFieldBatchSyncEvent:readStream(streamId, connection)
    if not sfAppliesOnClient(connection) then self.refused = "WRONG_SIDE" return end
    local count  = streamReadInt32(streamId)
    self.isLast  = streamReadBool(streamId)
    self.batchFields = {}
    if not sfCountWithinBound(count, SoilConstants.NETWORK.FULL_SYNC_BATCH_SIZE) then self.refused = "FIELD_COUNT" return end

    for _ = 1, count do
        local fieldId        = streamReadInt32(streamId)
        local fieldArea      = streamReadFloat32(streamId)
        local nitrogen       = streamReadFloat32(streamId)
        local phosphorus     = streamReadFloat32(streamId)
        local potassium      = streamReadFloat32(streamId)
        local organicMatter  = streamReadFloat32(streamId)
        local pH             = streamReadFloat32(streamId)
        -- [SF-79] pH report validity (see SoilFullSyncEvent).
        local pHReportValid  = streamReadBool(streamId)
        local lastCrop       = streamReadString(streamId)
        local lastCrop2      = streamReadString(streamId)
        local lastCrop3      = streamReadString(streamId)
        local rotBonus       = streamReadInt32(streamId)
        local legumeHa       = streamReadFloat32(streamId)
        local lastHarvest    = streamReadInt32(streamId)
        local fertApplied    = streamReadFloat32(streamId)
        local weedP          = streamReadFloat32(streamId)
        local herbDays       = streamReadInt32(streamId)
        local pestP          = streamReadFloat32(streamId)
        local pestDays       = streamReadInt32(streamId)
        local diseaseP       = streamReadFloat32(streamId)
        local diseaseDays    = streamReadInt32(streamId)
        local dryDays        = streamReadInt32(streamId)
        local burnDays       = streamReadInt32(streamId)
        local coverageFrac   = streamReadFloat32(streamId)
        local compaction     = streamReadFloat32(streamId)
        -- RSF-F905: amendment burn pair.
        local amendBurnPen   = streamReadFloat32(streamId)
        local amendBurnKnown = streamReadBool(streamId)

        local buffer = {}
        local bCount = streamReadInt32(streamId)
        if not sfCountWithinBound(bCount, SF_MAX_BUFFER_TYPES) then self.refused = "BUFFER_COUNT" return end
        for _ = 1, bCount do
            local ftIdx  = streamReadInt32(streamId)
            local amount = streamReadFloat32(streamId)
            buffer[ftIdx] = amount
        end

        -- Zone cell data (added v2.1.6)
        local zd = {}
        local zdCount = streamReadInt32(streamId)
        if not sfCountWithinBound(zdCount, SF_ZONE_SYNC_MAX) then self.refused = "ZONE_COUNT" return end
        for _ = 1, zdCount do
            local keyInt = streamReadInt32(streamId)
            local zN  = streamReadFloat32(streamId)
            local zP  = streamReadFloat32(streamId)
            local zK  = streamReadFloat32(streamId)
            local zpH = streamReadFloat32(streamId)
            local zOM = streamReadFloat32(streamId)
            zd[tostring(keyInt)] = {
                N               = math.max(0, math.min(100, zN)),
                P               = math.max(0, math.min(100, zP)),
                K               = math.max(0, math.min(100, zK)),
                pH              = math.max(5.0, math.min(8.5, zpH)),
                OM              = math.max(0, math.min(10, zOM)),
                weedPressure    = math.max(0, math.min(100, streamReadFloat32(streamId))),
                pestPressure    = math.max(0, math.min(100, streamReadFloat32(streamId))),
                diseasePressure = math.max(0, math.min(100, streamReadFloat32(streamId))),
                compaction      = math.max(0, math.min(100, streamReadFloat32(streamId))),
            }
        end

        -- Named active disease (consume unconditionally to keep stream aligned)
        local activeDisease = streamReadString(streamId)
        if activeDisease == "" then activeDisease = nil end
        local diseaseDiscovered = streamReadBool(streamId)

        -- Organic certification (consume unconditionally to keep stream aligned)
        local orgState  = streamReadInt32(streamId)
        local orgStart  = streamReadInt32(streamId)
        local orgCert   = streamReadInt32(streamId)
        local orgBreach = streamReadInt32(streamId)
        -- CD-11 bands (consume unconditionally to keep the stream aligned)
        local resBands  = ResistanceBands.readStream(streamId)
        local everScouted = streamReadBool(streamId)   -- CD-11 durable scout bit, right after the bands
        -- #1210: the disease carry summary (after the existing values; pest carry follows).
        local dcAmount, dcId, dcClass = SoilNetworkEvents_ReadDiseaseCarry(streamId)
        local sessionTail = sfReadSessionTail(streamId)

        if type(fieldId) == "number" and fieldId >= 0 then
            self.batchFields[fieldId] = {
                fieldArea             = math.max(0.01, fieldArea or 1.0),
                nitrogen              = math.max(SoilConstants.NUTRIENT_LIMITS.MIN, math.min(SoilConstants.NUTRIENT_LIMITS.MAX, nitrogen)),
                phosphorus            = math.max(SoilConstants.NUTRIENT_LIMITS.MIN, math.min(SoilConstants.NUTRIENT_LIMITS.MAX, phosphorus)),
                potassium             = math.max(SoilConstants.NUTRIENT_LIMITS.MIN, math.min(SoilConstants.NUTRIENT_LIMITS.MAX, potassium)),
                organicMatter         = math.max(SoilConstants.NUTRIENT_LIMITS.MIN, math.min(SoilConstants.NUTRIENT_LIMITS.ORGANIC_MATTER_MAX, organicMatter)),
                pH                    = math.max(SoilConstants.NUTRIENT_LIMITS.PH_MIN, math.min(SoilConstants.NUTRIENT_LIMITS.PH_MAX, pH)),
                pHReportValid         = pHReportValid == true,
                lastCrop              = lastCrop ~= "" and lastCrop or nil,
                lastCrop2             = lastCrop2 ~= "" and lastCrop2 or nil,
                lastCrop3             = lastCrop3 ~= "" and lastCrop3 or nil,
                rotationBonusDaysLeft = math.max(0, rotBonus),
                legumeCreditHa        = math.max(0, legumeHa or 0),
                lastHarvest           = math.max(0, lastHarvest),
                fertilizerApplied     = math.max(0, fertApplied),
                weedPressure          = math.max(0, math.min(100, weedP)),
                herbicideDaysLeft     = math.max(0, herbDays),
                pestPressure          = math.max(0, math.min(100, pestP)),
                insecticideDaysLeft   = math.max(0, pestDays),
                diseasePressure       = math.max(0, math.min(100, diseaseP)),
                fungicideDaysLeft     = math.max(0, diseaseDays),
                activeDisease         = activeDisease,
                activeDiseaseSeverity = (activeDisease and SoilDiseaseSystem) and SoilDiseaseSystem.yieldSeverity(activeDisease) or 1.0,
                diseaseDiscovered     = diseaseDiscovered or false,
                fieldEverScouted      = everScouted == true,
                dryDayCount           = math.max(0, dryDays),
                burnDaysLeft          = math.max(0, burnDays),
                nutrientBuffer        = buffer,
                coverageFraction      = math.max(0, math.min(1, coverageFrac or 0)),
                coveredCells          = {},
                coveredCellCount      = 0,
                compaction            = math.max(0, math.min(100, compaction or 0)),
                amendBurnPenalty      = math.max(0, math.min(1, amendBurnPen or 0)),
                amendBurnKnown        = amendBurnKnown == true,
                zoneData              = zd,
                initialized           = true,
            }
            OrganicCertification.applyFieldOrganic(self.batchFields[fieldId], orgState, orgStart, orgCert, orgBreach)
            ResistanceBands.applyFieldBands(self.batchFields[fieldId], resBands)
            SoilNetworkEvents_ApplyDiseaseCarry(self.batchFields[fieldId], dcAmount, dcId, dcClass)
            for k, v in pairs(sessionTail) do self.batchFields[fieldId][k] = v end
        end
    end

    self:run(connection)
end

function SoilFieldBatchSyncEvent:run(connection)
    -- CLIENT ONLY: merge this batch into the local field table. The side test is the
    -- server's absence plus the server connection (row 85), not g_client.
    if not sfAppliesOnClient(connection) then return end
    if not g_SoilFertilityManager or not g_SoilFertilityManager.soilSystem then return end

    local soilSystem = g_SoilFertilityManager.soilSystem
    for fieldId, field in pairs(self.batchFields) do
        soilSystem.fieldData[fieldId] = field
    end

    SoilLogger.info("Client: Received field batch (%d fields, last=%s)", self:getBatchCount(), tostring(self.isLast))

    if self.isLast then
        -- Count total now that all batches are in
        local total = 0
        for _ in pairs(soilSystem.fieldData) do total = total + 1 end
        SoilLogger.info("Client: Full field sync complete (%d total fields)", total)

        -- Rebuild activeFieldIds from current farmland ownership state.
        -- scanFields() may have run before the server's ownership data arrived on
        -- the client, leaving activeFieldIds empty and the overlay blank. Now that
        -- fieldData is fully populated we re-check ownership and fill the set.
        -- [SF-27] B4a: NPC-managed ground is client-visible through the designation
        -- surface (NPCFavor syncs its handle), so the widened gate paints it on join.
        if g_farmlandManager then
            for farmlandId in pairs(soilSystem.fieldData) do
                local owner = g_farmlandManager:getFarmlandOwner(farmlandId)
                local isNpc = NpcSoilBridge and NpcSoilBridge:isNPCManaged(farmlandId) == true
                if (owner and owner > 0) or isNpc then
                    soilSystem:_addToActiveSet(farmlandId)
                end
            end
            SoilLogger.info("Client: activeFieldIds rebuilt (%d active fields)", (function()
                local n = 0; for _ in pairs(soilSystem.activeFieldIds) do n = n + 1 end; return n
            end)())
        end

        -- Force overlay to resample now that activeFieldIds is correct
        if g_SoilFertilityManager.soilMapOverlay then
            g_SoilFertilityManager.soilMapOverlay:requestRefresh()
        end

        -- Seed GRLE layers from the just-received fieldData so the DMV minimap
        -- heatmap is correct on join. On pure dedi-server clients the startup seed
        -- in SoilFertilityManager ran before fieldData arrived, so the GRLE was
        -- blank. Skipped on listen-server hosts where the sprayer hook owns GRLE.
        if g_server == nil then
            local layerSys = soilSystem.layerSystem
            if layerSys and layerSys.available then
                for fieldId, field in pairs(soilSystem.fieldData) do
                    local fsField = SoilUtils.getFieldByFarmlandId(fieldId)
                    layerSys:writeFieldToLayers(fieldId, field, fsField)
                end
                local sfm = g_SoilFertilityManager
                if sfm and sfm.soilMinimapLayer then sfm.soilMinimapLayer:markDirty() end
                SoilLogger.info("Client: GRLE layers seeded from batch sync (%d fields)", total)
            end
        end

        -- Refresh any open UI panels
        if g_SoilFertilityManager.settingsUI then
            g_SoilFertilityManager.settingsUI:refreshUI()
        end
    end
end

function SoilFieldBatchSyncEvent:getBatchCount()
    local n = 0
    for _ in pairs(self.batchFields) do n = n + 1 end
    return n
end

-- ========================================
-- FIELD UPDATE DISPATCH (choke point)
-- ========================================
-- Single entry point for every ongoing per-field soil delta broadcast. When
-- FS25_NetworkSync is installed the delta is folded into its 1Hz whole-field-map
-- batch (one registered module) via markDirty; when it is absent this is the
-- original direct SoilFieldUpdateEvent broadcast. Server-guarded either way, so
-- the sim sites can call it unconditionally inside their multiplayer guards.
function SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
    if SoilNetworkSyncBridge ~= nil and SoilNetworkSyncBridge.active then
        SoilNetworkSyncBridge.markFieldDirty()
        return
    end
    if g_server ~= nil and SoilFieldUpdateEvent ~= nil and field ~= nil then
        g_server:broadcastEvent(SoilFieldUpdateEvent.new(fieldId, field))
    end
end

-- ========================================
-- FIELD UPDATE EVENT (Server -> Clients)
-- ========================================
-- Sent when soil data changes (harvest, fertilizer) for a single field
SoilFieldUpdateEvent = SoilFieldUpdateEvent or {}
SoilFieldUpdateEvent_mt = Class(SoilFieldUpdateEvent, Event)

InitEventClass(SoilFieldUpdateEvent, "SoilFieldUpdateEvent")

function SoilFieldUpdateEvent.emptyNew()
    return Event.new(SoilFieldUpdateEvent_mt)
end

function SoilFieldUpdateEvent.new(fieldId, fieldData)
    local self = SoilFieldUpdateEvent.emptyNew()
    self.fieldId = fieldId
    self.field = fieldData
    return self
end

function SoilFieldUpdateEvent:readStream(streamId, connection)
    if not sfAppliesOnClient(connection) then self.refused = "WRONG_SIDE" return end
    self.fieldId = streamReadInt32(streamId)

    -- Read values with clamping to valid ranges (NPCFavor pattern)
    local fieldArea = streamReadFloat32(streamId)
    local nitrogen = streamReadFloat32(streamId)
    local phosphorus = streamReadFloat32(streamId)
    local potassium = streamReadFloat32(streamId)
    local organicMatter = streamReadFloat32(streamId)
    local pH = streamReadFloat32(streamId)
    -- [SF-79] pH travels as a REPORT (see SoilFullSyncEvent).
    local pHReportValid = streamReadBool(streamId)
    local lastCrop = streamReadString(streamId)
    local lastCrop2 = streamReadString(streamId)
    local lastCrop3 = streamReadString(streamId)
    local rotationBonusDaysLeft = streamReadInt32(streamId)
    local legumeCreditHa = streamReadFloat32(streamId)
    local lastHarvest = streamReadInt32(streamId)
    local fertilizerApplied = streamReadFloat32(streamId)
    local weedPressure = streamReadFloat32(streamId)
    local herbDays = streamReadInt32(streamId)
    local pestPressure = streamReadFloat32(streamId)
    local pestDays = streamReadInt32(streamId)
    local diseasePressure = streamReadFloat32(streamId)
    local diseaseDays = streamReadInt32(streamId)
    local dryDays = streamReadInt32(streamId)
    local burnDays = streamReadInt32(streamId)
    local coverageFrac = streamReadFloat32(streamId)
    local compaction = streamReadFloat32(streamId)
    -- RSF-F905: amendment burn pair.
    local amendBurnPen   = streamReadFloat32(streamId)
    local amendBurnKnown = streamReadBool(streamId)

    -- Read nutrient buffer (V1.7)
    local buffer = {}
    local bCount = streamReadInt32(streamId)
    if not sfCountWithinBound(bCount, SF_MAX_BUFFER_TYPES) then self.refused = "BUFFER_COUNT" return end
    for i = 1, bCount do
        local ftIdx = streamReadInt32(streamId)
        local amount = streamReadFloat32(streamId)
        buffer[ftIdx] = amount
    end

    -- Zone cell data (added v2.1.6)
    local zd = {}
    local zdCount = streamReadInt32(streamId)
    if not sfCountWithinBound(zdCount, SF_ZONE_SYNC_MAX) then self.refused = "ZONE_COUNT" return end
    for _ = 1, zdCount do
        local keyInt = streamReadInt32(streamId)
        local zN  = streamReadFloat32(streamId)
        local zP  = streamReadFloat32(streamId)
        local zK  = streamReadFloat32(streamId)
        local zpH = streamReadFloat32(streamId)
        local zOM = streamReadFloat32(streamId)
        zd[tostring(keyInt)] = {
            N               = math.max(0, math.min(100, zN)),
            P               = math.max(0, math.min(100, zP)),
            K               = math.max(0, math.min(100, zK)),
            pH              = math.max(5.0, math.min(8.5, zpH)),
            OM              = math.max(0, math.min(10, zOM)),
            weedPressure    = math.max(0, math.min(100, streamReadFloat32(streamId))),
            pestPressure    = math.max(0, math.min(100, streamReadFloat32(streamId))),
            diseasePressure = math.max(0, math.min(100, streamReadFloat32(streamId))),
            compaction      = math.max(0, math.min(100, streamReadFloat32(streamId))),
        }
    end

    -- Named active disease (appended last by writeStream)
    local activeDisease = streamReadString(streamId)
    if activeDisease == "" then activeDisease = nil end
    local diseaseDiscovered = streamReadBool(streamId)

    -- Organic certification (matches writeStream order: after the disease pair)
    local orgState  = streamReadInt32(streamId)
    local orgStart  = streamReadInt32(streamId)
    local orgCert   = streamReadInt32(streamId)
    local orgBreach = streamReadInt32(streamId)
    local resBands  = ResistanceBands.readStream(streamId)
    local everScouted = streamReadBool(streamId)   -- CD-11 durable scout bit, right after the bands
    -- #1210: the disease carry summary (after the existing values; pest carry follows).
    local dcAmount, dcId, dcClass = SoilNetworkEvents_ReadDiseaseCarry(streamId)
    local sessionTail = sfReadSessionTail(streamId)

    -- Clamp all values to valid ranges
    self.field = {
        fieldArea = math.max(0.01, fieldArea or 1.0),
        nitrogen = math.max(SoilConstants.NUTRIENT_LIMITS.MIN,
                           math.min(SoilConstants.NUTRIENT_LIMITS.MAX, nitrogen)),
        phosphorus = math.max(SoilConstants.NUTRIENT_LIMITS.MIN,
                             math.min(SoilConstants.NUTRIENT_LIMITS.MAX, phosphorus)),
        potassium = math.max(SoilConstants.NUTRIENT_LIMITS.MIN,
                            math.min(SoilConstants.NUTRIENT_LIMITS.MAX, potassium)),
        organicMatter = math.max(SoilConstants.NUTRIENT_LIMITS.MIN,
                                math.min(SoilConstants.NUTRIENT_LIMITS.ORGANIC_MATTER_MAX, organicMatter)),
        pH = math.max(SoilConstants.NUTRIENT_LIMITS.PH_MIN,
                     math.min(SoilConstants.NUTRIENT_LIMITS.PH_MAX, pH)),
        pHReportValid = pHReportValid == true,
        lastCrop = lastCrop,
        lastCrop2 = lastCrop2,
        lastCrop3 = lastCrop3,
        rotationBonusDaysLeft = math.max(0, rotationBonusDaysLeft),
        legumeCreditHa = math.max(0, legumeCreditHa or 0),
        lastHarvest = math.max(0, lastHarvest),
        fertilizerApplied = math.max(0, fertilizerApplied),
        weedPressure = math.max(0, math.min(100, weedPressure)),
        herbicideDaysLeft = math.max(0, herbDays),
        pestPressure = math.max(0, math.min(100, pestPressure)),
        insecticideDaysLeft = math.max(0, pestDays),
        diseasePressure = math.max(0, math.min(100, diseasePressure)),
        fungicideDaysLeft = math.max(0, diseaseDays),
        activeDisease = activeDisease,
        activeDiseaseSeverity = (activeDisease and SoilDiseaseSystem) and SoilDiseaseSystem.yieldSeverity(activeDisease) or 1.0,
        diseaseDiscovered = diseaseDiscovered or false,
        fieldEverScouted = everScouted == true,
        dryDayCount = math.max(0, dryDays),
        burnDaysLeft = math.max(0, burnDays),
        nutrientBuffer   = buffer,
        coverageFraction = math.max(0, math.min(1, coverageFrac or 0)),
        coveredCells     = {},
        coveredCellCount = 0,
        compaction       = math.max(0, math.min(100, compaction or 0)),
        amendBurnPenalty = math.max(0, math.min(1, amendBurnPen or 0)),
        amendBurnKnown   = amendBurnKnown == true,
        zoneData         = zd,
        initialized      = true
    }

    -- Clear empty strings
    if self.field.lastCrop == "" then
        self.field.lastCrop = nil
    end
    if self.field.lastCrop2 == "" then
        self.field.lastCrop2 = nil
    end
    if self.field.lastCrop3 == "" then
        self.field.lastCrop3 = nil
    end

    -- Attach the synced organic state so run()'s field replace carries it.
    OrganicCertification.applyFieldOrganic(self.field, orgState, orgStart, orgCert, orgBreach)
    ResistanceBands.applyFieldBands(self.field, resBands)
    SoilNetworkEvents_ApplyDiseaseCarry(self.field, dcAmount, dcId, dcClass)
    for k, v in pairs(sessionTail) do self.field[k] = v end

    self:run(connection)
end

function SoilFieldUpdateEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.fieldId)
    streamWriteFloat32(streamId, self.field.fieldArea or 1.0)
    streamWriteFloat32(streamId, self.field.nitrogen or SoilConstants.FIELD_DEFAULTS.nitrogen)
    streamWriteFloat32(streamId, self.field.phosphorus or SoilConstants.FIELD_DEFAULTS.phosphorus)
    streamWriteFloat32(streamId, self.field.potassium or SoilConstants.FIELD_DEFAULTS.potassium)
    streamWriteFloat32(streamId, self.field.organicMatter or SoilConstants.FIELD_DEFAULTS.organicMatter)
    streamWriteFloat32(streamId, self.field.pH or SoilConstants.FIELD_DEFAULTS.pH)
    -- [SF-79] report validity beside the pH report (false = not current local soil).
    streamWriteBool(streamId, self.field.pHReportValid ~= false)
    streamWriteString(streamId, self.field.lastCrop or "")
    streamWriteString(streamId, self.field.lastCrop2 or "")
    streamWriteString(streamId, self.field.lastCrop3 or "")
    streamWriteInt32(streamId, self.field.rotationBonusDaysLeft or 0)
    streamWriteFloat32(streamId, self.field.legumeCreditHa or 0)
    streamWriteInt32(streamId, self.field.lastHarvest or 0)
    streamWriteFloat32(streamId, self.field.fertilizerApplied or 0)
    streamWriteFloat32(streamId, self.field.weedPressure or 0)
    streamWriteInt32(streamId, self.field.herbicideDaysLeft or 0)
    streamWriteFloat32(streamId, self.field.pestPressure or 0)
    streamWriteInt32(streamId, self.field.insecticideDaysLeft or 0)
    streamWriteFloat32(streamId, self.field.diseasePressure or 0)
    streamWriteInt32(streamId, self.field.fungicideDaysLeft or 0)
    streamWriteInt32(streamId, self.field.dryDayCount or 0)
    streamWriteInt32(streamId, self.field.burnDaysLeft or 0)
    streamWriteFloat32(streamId, self.field.coverageFraction or 0)
    streamWriteFloat32(streamId, self.field.compaction or 0)
    -- RSF-F905: amendment burn pair (owner-written, always known).
    streamWriteFloat32(streamId, self.field.amendBurnPenalty or 0)
    streamWriteBool(streamId, true)

    -- Write nutrient buffer (V1.7)
    local buffer = self.field.nutrientBuffer or {}
    local bCount = 0
    for _ in pairs(buffer) do bCount = bCount + 1 end
    streamWriteInt32(streamId, bCount)
    for ftIdx, amount in pairs(buffer) do
        streamWriteInt32(streamId, ftIdx)
        streamWriteFloat32(streamId, amount)
    end

    -- Zone cell data: send 0 cells in per-update broadcasts.
    -- All zone cells are already synced to the field aggregate after each apply, so
    -- sending them here is redundant - and on large fields with wide-boom spreaders
    -- the cell count can reach thousands, overflowing the FS25 packet size limit and
    -- crashing the dedicated server. Clients fall back to getLayerColor() (aggregate)
    -- for any cells not in their local zoneData, so the overlay is still correct.
    streamWriteInt32(streamId, 0)

    -- Named active disease (appended last)
    streamWriteString(streamId, self.field.activeDisease or "")
    streamWriteBool(streamId, self.field.diseaseDiscovered or false)

    -- Organic certification (state enum + startDay + certifiedDay + breaches).
    -- Sent on every field update so the routine broadcast carries the field's
    -- organic standing instead of wiping it on the client's replace.
    local orgState, orgStart, orgCert, orgBreach = OrganicCertification.encodeFieldOrganic(self.field)
    streamWriteInt32(streamId, orgState)
    streamWriteInt32(streamId, orgStart)
    streamWriteInt32(streamId, orgCert)
    streamWriteInt32(streamId, orgBreach)

    -- CD-11: per-mode resistance BANDS, for the same reason organic rides along above --
    -- run() replaces the client's field table wholesale, so a value that does not travel
    -- is a value that gets wiped. Server-computed; a raw score never goes on the wire.
    ResistanceBands.writeStream(streamId, self.field)
    -- CD-11: the durable scout bit rides after the bands (same order as the full/batch sync).
    streamWriteBool(streamId, self.field.fieldEverScouted == true)
    -- #1210: the disease carry summary (same order as the full/batch sync).
    SoilNetworkEvents_WriteDiseaseCarry(streamId, self.field)
    sfWriteSessionTail(streamId, self.field)
end

function SoilFieldUpdateEvent:run(connection)
    -- CLIENT ONLY: apply server-authoritative field data. The side test is the
    -- server's absence plus the server connection (row 85), not g_client.
    if not sfAppliesOnClient(connection) then return end

    if g_SoilFertilityManager and g_SoilFertilityManager.soilSystem then
        local soilSys = g_SoilFertilityManager.soilSystem
        local newField = self.field

        -- Preserve the client's local zoneData and sync all existing cells to the
        -- new aggregate values. The broadcast no longer ships zone cells (packet
        -- overflow risk on wide-boom spreaders), so we reconstruct per-cell display
        -- from the field aggregate - same as what applyFertilizer does server-side.
        local existing = soilSys.fieldData[self.fieldId]
        if existing and existing.zoneData then
            newField.zoneData = existing.zoneData
            for _, cell in pairs(newField.zoneData) do
                cell.N  = newField.nitrogen
                cell.P  = newField.phosphorus
                cell.K  = newField.potassium
                cell.pH = newField.pH
                cell.OM = newField.organicMatter
                cell.weedPressure    = newField.weedPressure    or cell.weedPressure
                cell.pestPressure    = newField.pestPressure    or cell.pestPressure
                cell.diseasePressure = newField.diseasePressure or cell.diseasePressure
                cell.compaction      = newField.compaction      or cell.compaction
            end
        end

        soilSys.fieldData[self.fieldId] = newField

        -- On pure dedi-server clients the sprayer hook never runs locally, so the
        -- GRLE layers (which power the DMV minimap heatmap) are never written.
        -- Write the updated field now so the minimap stays in sync with the HUD.
        -- Skipped on listen-server hosts (g_server ~= nil) where the hook writes
        -- per-pixel data directly and writeFieldToLayers would smear the average.
        if g_server == nil then
            local layerSys = soilSys.layerSystem
            if layerSys and layerSys.available then
                local fsField = SoilUtils.getFieldByFarmlandId(self.fieldId)
                layerSys:writeFieldToLayers(self.fieldId, newField, fsField)
                local sfm = g_SoilFertilityManager
                if sfm and sfm.soilMinimapLayer then sfm.soilMinimapLayer:markDirty() end
            end
        end

        -- Refresh overlay so the map tile updates on the client without waiting for the timer
        local overlay = g_SoilFertilityManager.soilMapOverlay
        if overlay then overlay:requestRefresh() end

        if g_SoilFertilityManager.settings.debugMode then
            SoilLogger.debug("Client: Field %d synced from server (N=%.1f, P=%.1f, K=%.1f)",
                self.fieldId, newField.nitrogen, newField.phosphorus, newField.potassium)
        end
    end
end

-- ========================================
-- TREAT FIELD EVENT (Client -> Server)
-- ========================================
-- A client asks the server to apply a named fungicide to a field via the spray
-- menu. The server is authoritative: it validates the chemical, applies the
-- effectiveness/pressure/protection math, charges the requesting farm, and
-- broadcasts the resulting field state via SoilFieldUpdateEvent.
SoilTreatFieldEvent = SoilTreatFieldEvent or {}
SoilTreatFieldEvent_mt = Class(SoilTreatFieldEvent, Event)

InitEventClass(SoilTreatFieldEvent, "SoilTreatFieldEvent")

function SoilTreatFieldEvent.emptyNew()
    return Event.new(SoilTreatFieldEvent_mt)
end

function SoilTreatFieldEvent.new(fieldId, chemId)
    local self = SoilTreatFieldEvent.emptyNew()
    self.fieldId = fieldId
    self.chemId  = chemId
    return self
end

function SoilTreatFieldEvent:readStream(streamId, connection)
    self.fieldId = streamReadInt32(streamId)
    self.chemId  = streamReadString(streamId)
    self:run(connection)
end

function SoilTreatFieldEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.fieldId or 0)
    streamWriteString(streamId, self.chemId or "")
end

function SoilTreatFieldEvent:run(connection)
    -- SERVER ONLY: authoritative application.
    if g_server == nil then return end
    if not g_SoilFertilityManager or not g_SoilFertilityManager.soilSystem then return end
    if not SoilConstants.FUNGICIDE_CATALOG[self.chemId] then
        SoilLogger.warning("Server: Rejected unknown fungicide '%s' from treat request", tostring(self.chemId))
        return
    end
    if SoilConstants.PHYSICAL_FUNGICIDES and SoilConstants.PHYSICAL_FUNGICIDES[self.chemId] then
        SoilLogger.warning("Server: Rejected physical fungicide '%s' from menu treat request (spray the tank instead)", tostring(self.chemId))
        return
    end

    -- THE ACTING FARM IS THE SENDER'S OWN (MAINTENANCE row 116): the server's player
    -- record for this connection (FSBaseMission:getFarmId), never the wire and never
    -- the host's farm. A sender with no record is refused here, silently; the writer
    -- tests that farm's standing on the field and charges that farm alone.
    local farmId = SoilNetworkEvents_ActingFarmId(connection)
    if farmId == nil or farmId <= 0 then return end

    g_SoilFertilityManager.soilSystem:applyNamedFungicide(self.fieldId, self.chemId, {
        charge = true,
        farmId = farmId,
    })
end

-- ==========================================================================
-- SoilOrganicOptEvent (client -> server): a client asks the server to opt a field
-- into or out of the organic transition. Organic state is server-authoritative
-- (single-writer): the server validates and calls optIn/optOut, and those methods
-- self-broadcast the resulting field state to every peer. Mirrors SoilTreatFieldEvent.
-- ==========================================================================
SoilOrganicOptEvent = SoilOrganicOptEvent or {}
SoilOrganicOptEvent_mt = Class(SoilOrganicOptEvent, Event)

InitEventClass(SoilOrganicOptEvent, "SoilOrganicOptEvent")

function SoilOrganicOptEvent.emptyNew()
    return Event.new(SoilOrganicOptEvent_mt)
end

function SoilOrganicOptEvent.new(fieldId, doOptIn)
    local self = SoilOrganicOptEvent.emptyNew()
    self.fieldId = fieldId
    self.doOptIn = doOptIn and true or false
    return self
end

function SoilOrganicOptEvent:readStream(streamId, connection)
    self.fieldId = streamReadInt32(streamId)
    self.doOptIn = streamReadBool(streamId)
    self:run(connection)
end

function SoilOrganicOptEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.fieldId or 0)
    streamWriteBool(streamId, self.doOptIn)
end

function SoilOrganicOptEvent:run(connection)
    -- SERVER ONLY: authoritative opt in/out. optIn/optOut self-broadcast the
    -- resulting field state, so every client converges without extra work here.
    if g_server == nil then return end
    if not g_SoilFertilityManager or not g_SoilFertilityManager.organic then return end
    -- THE ACTING FARM IS THE SENDER'S OWN (MAINTENANCE row 110): the server's player
    -- record for this connection, never the wire. The writer refuses a farm that does
    -- not own the field's farmland, so a client cannot opt another farm's field in or
    -- out; a sender with no player record (nil) is refused there too, silently.
    local organic = g_SoilFertilityManager.organic
    local actingFarmId = SoilNetworkEvents_ActingFarmId(connection)
    if self.doOptIn then
        organic:optIn(self.fieldId, actingFarmId)
    else
        organic:optOut(self.fieldId, actingFarmId)
    end
end

-- ==========================================================================
-- SoilPlannedCropSetEvent (client -> server): a client asks the server to set or remove the
-- planned crop of one or more farmlands (one Soil list row, #1197). The server decides: the
-- acting farm is the sender's own (the server's player record for the connection, never the
-- wire) and must own each farmland; a farmland it does not own is refused and the rest are
-- set. The server broadcasts each changed field, so every peer converges.
-- ==========================================================================
SoilPlannedCropSetEvent = SoilPlannedCropSetEvent or {}
SoilPlannedCropSetEvent_mt = Class(SoilPlannedCropSetEvent, Event)

InitEventClass(SoilPlannedCropSetEvent, "SoilPlannedCropSetEvent")

function SoilPlannedCropSetEvent.emptyNew()
    return Event.new(SoilPlannedCropSetEvent_mt)
end

function SoilPlannedCropSetEvent.new(farmlandIds, cropKey)
    local self = SoilPlannedCropSetEvent.emptyNew()
    self.farmlandIds = farmlandIds or {}
    self.cropKey = cropKey or ""
    return self
end

function SoilPlannedCropSetEvent:readStream(streamId, connection)
    local count = streamReadUInt8(streamId)
    if not sfCountWithinBound(count, PlannedCrop.MAX_ROW) then self.refused = "COUNT" return end
    self.farmlandIds = {}
    for i = 1, count do
        local id = streamReadInt32(streamId)
        if id == nil then self.refused = "SHORT" return end
        self.farmlandIds[i] = id
    end
    local crop = streamReadString(streamId)
    if type(crop) ~= "string" or #crop > PlannedCrop.MAX_NAME then self.refused = "NAME" return end
    self.cropKey = crop
    self:run(connection)
end

function SoilPlannedCropSetEvent:writeStream(streamId, connection)
    local ids = self.farmlandIds or {}
    local count = math.min(#ids, PlannedCrop.MAX_ROW)
    streamWriteUInt8(streamId, count)
    for i = 1, count do streamWriteInt32(streamId, ids[i]) end
    streamWriteString(streamId, self.cropKey or "")
end

function SoilPlannedCropSetEvent:run(connection)
    -- SERVER ONLY. The acting farm is the sender's own; nil (no player record) is refused.
    if self.refused ~= nil or g_server == nil then return end
    local sfm = g_SoilFertilityManager
    if sfm == nil or sfm.soilSystem == nil or sfm.settings == nil or sfm.settings.enabled ~= true then return end
    local farmId = SoilNetworkEvents_ActingFarmId(connection)
    PlannedCrop.apply(sfm.soilSystem, self.farmlandIds, self.cropKey, farmId)
end

-- ==========================================================================
-- SoilScoutFieldEvent (client -> server): a client scouted a field. The server
-- marks the disease discovered (authoritative, farm-wide) and re-broadcasts the
-- field so every client's discovery gate opens. Discovery is monotonic, so no
-- validation beyond a known field is needed.
-- ==========================================================================
SoilScoutFieldEvent = SoilScoutFieldEvent or {}
SoilScoutFieldEvent_mt = Class(SoilScoutFieldEvent, Event)

InitEventClass(SoilScoutFieldEvent, "SoilScoutFieldEvent")

function SoilScoutFieldEvent.emptyNew()
    return Event.new(SoilScoutFieldEvent_mt)
end

function SoilScoutFieldEvent.new(fieldId)
    local self = SoilScoutFieldEvent.emptyNew()
    self.fieldId = fieldId
    return self
end

function SoilScoutFieldEvent:readStream(streamId, connection)
    self.fieldId = streamReadInt32(streamId)
    self:run(connection)
end

function SoilScoutFieldEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.fieldId or 0)
end

--- [RSF-F231] The farm behind a connection, from the SERVER'S OWN PLAYER RECORD:
--- PlayerSystem:getPlayerByConnection (PlayerSystem.lua:233-235, the table the
--- system fills at :270 when a player joins) and Player.farmId (Player.lua:103).
--- Never a farm id off the wire, never User.farmId. nil when the connection has no
--- player. With no connection at all (an event run on the host itself) the local
--- player's farm, the same resolution the kneel makes (SpatialScouting:revealCellAt).
---@param connection table|nil
---@return number|nil farmId
function SoilNetworkEvents_FarmIdOfConnection(connection)
    local player = nil
    if connection ~= nil then
        local ps = g_currentMission and g_currentMission.playerSystem
        if ps ~= nil and type(ps.getPlayerByConnection) == "function" then
            player = ps:getPlayerByConnection(connection)
        end
    else
        player = g_localPlayer
    end
    if type(player) ~= "table" then return nil end
    return player.farmId
end

function SoilScoutFieldEvent:run(connection)
    -- SERVER ONLY: authoritative reveal (scoutField broadcasts the field update).
    if g_server == nil then return end
    if not g_SoilFertilityManager or not g_SoilFertilityManager.soilSystem then return end
    -- [RSF-F231] The sender is in hand: its farm comes from the server's player
    -- record for this connection, and the writer applies the standing test (owner
    -- or contracting, both ordinary). A sender with no player record is refused.
    -- A refusal is silent to the sender: nothing written, nothing broadcast.
    local actingFarmId = SoilNetworkEvents_FarmIdOfConnection(connection)
    if actingFarmId == nil then return end
    g_SoilFertilityManager.soilSystem:scoutField(self.fieldId, actingFarmId)
end

-- ==========================================================================
-- SoilKneelEvent (client -> server): a client knelt at a spot (the shipped
-- Shift+K scout action with a resolved position). SF-37 THE KNEEL. The client
-- key press is a REQUEST, never a reported cell (LAW 4): the event carries only
-- the spot x,z; the server resolves the farm from the requesting player's
-- record via the connection, samples the disease truth server-side, and writes
-- ONE cell onto the walked mask (the exact same LAW 3 entry shape a walk fills
-- passively). Nothing else changes: no field scout fee, no diseaseDiscovered
-- write, no other state.
-- ==========================================================================
SoilKneelEvent = SoilKneelEvent or {}
SoilKneelEvent_mt = Class(SoilKneelEvent, Event)

InitEventClass(SoilKneelEvent, "SoilKneelEvent")

function SoilKneelEvent.emptyNew()
    return Event.new(SoilKneelEvent_mt)
end

function SoilKneelEvent.new(x, z)
    local self = SoilKneelEvent.emptyNew()
    self.x = x
    self.z = z
    return self
end

function SoilKneelEvent:readStream(streamId, connection)
    self.x = streamReadFloat32(streamId)
    self.z = streamReadFloat32(streamId)
    self:run(connection)
end

function SoilKneelEvent:writeStream(streamId, _connection)
    streamWriteFloat32(streamId, self.x or 0)
    streamWriteFloat32(streamId, self.z or 0)
end

function SoilKneelEvent:run(connection)
    -- SERVER ONLY: the kneel write is server-authoritative.
    if g_server == nil then return end
    local scouting = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
        and g_SoilFertilityManager.soilSystem.spatialScouting
    if scouting == nil or not scouting:isArmed() then return end
    local day = g_currentMission and g_currentMission.environment
        and g_currentMission.environment.currentDay
    if day == nil then return end
    scouting:revealCellAt(connection, self.x, self.z, day)
end

-- ========================================
-- HELPER FUNCTIONS
-- ========================================

-- Check if current player is admin
function SoilNetworkEvents_IsPlayerAdmin()
    return SoilUtils.isPlayerAdmin()
end

-- Send setting change request
function SoilNetworkEvents_RequestSettingChange(settingName, value)
    -- Local-only settings are applied on this client only - never sent to server
    local def = SettingsSchema and SettingsSchema.byId and SettingsSchema.byId[settingName]
    if def and def.localOnly then
        if g_SoilFertilityManager and g_SoilFertilityManager.settings then
            g_SoilFertilityManager.settings[settingName] = value
            g_SoilFertilityManager.settings:save()
        end
        return
    end

    if g_client then
        -- Client: send request to server
        g_client:getServerConnection():sendEvent(
            SoilSettingChangeEvent.new(settingName, value)
        )
        SoilLogger.info("Client: Requesting setting change '%s' = %s", settingName, tostring(value))
    else
        -- Server/Singleplayer: apply directly
        if g_SoilFertilityManager and g_SoilFertilityManager.settings then
            local settings = g_SoilFertilityManager.settings
            if type(settings.noteExplicitChange) == "function" then settings:noteExplicitChange(settingName) end
            settings[settingName] = value
            settings:save()

            SoilLogger.info("Server: Setting '%s' changed to %s", settingName, tostring(value))

            -- Broadcast if multiplayer server
            if g_server then
                g_server:broadcastEvent(
                    SoilSettingSyncEvent.new(settingName, value)
                )
            end
        end
    end
end

-- Request full sync from server with retry logic using AsyncRetryHandler
local fullSyncRetryHandler = nil

function SoilNetworkEvents_InitializeRetryHandler()
    if fullSyncRetryHandler then return end

    fullSyncRetryHandler = AsyncRetryHandler.new({
        name = "FullSync",
        maxAttempts = SoilConstants.NETWORK.FULL_SYNC_MAX_ATTEMPTS,
        delays = {
            SoilConstants.NETWORK.FULL_SYNC_RETRY_INTERVAL,
            SoilConstants.NETWORK.FULL_SYNC_RETRY_INTERVAL,
            SoilConstants.NETWORK.FULL_SYNC_RETRY_INTERVAL
        },

        -- BUILD 17:59: the legal-send gate. Keep InitEventClass; the class eventId is
        -- assigned by EventIds.assignEventObjectId when the client processes EVENT_IDS,
        -- which the extract shows happens in FSBaseMission:onConnectionFinishedLoading,
        -- AFTER the client has finished loading the map. So loadedMission arms this handler
        -- but the first legal send comes later, and everything before that must cost
        -- nothing.
        --
        -- The class field is the honest test: Event.new does not copy eventId onto the
        -- instance, so an instance check would read the class through __index anyway and a
        -- cached "has id" would be a lie. Checked at send time, never cached.
        --
        -- Connection state is a belt only. A dedicated client sets isReadyForEvents true the
        -- moment it connects, long before any id exists, so it was never the missing piece;
        -- it is here because a disconnect clears it.
        canAttempt = function()
            if g_client == nil or g_server ~= nil then return false end
            if type(SoilRequestFullSyncEvent.eventId) ~= "number" then return false end
            local conn = g_client.getServerConnection ~= nil and g_client:getServerConnection() or nil
            if conn == nil then return false end
            if conn.isConnected == false then return false end
            if conn.isReadyForEvents == false then return false end
            return true
        end,

        onAttempt = function()
            -- canAttempt has already proven the id, the connection and the side. This runs
            -- only for a send the engine will actually put on the wire, so the attempt
            -- number in the log below is a real attempt rather than a dropped packet.
            if not g_client or g_server then return end
            g_client:getServerConnection():sendEvent(SoilRequestFullSyncEvent.new())
            SoilLogger.info("Client: Requesting full sync (attempt %d/%d)",
                fullSyncRetryHandler:getAttempts(), fullSyncRetryHandler.maxAttempts)
        end,

        onSuccess = function()
            SoilLogger.info("Client: Full sync completed successfully")
        end,

        onFailure = function()
            SoilLogger.warning("Client: Full sync failed after max attempts")
        end
    })
end

function SoilNetworkEvents_RequestFullSync()
    if not g_client or g_server then return end

    SoilNetworkEvents_InitializeRetryHandler()
    fullSyncRetryHandler:reset()  -- re-arm in case handler completed a previous cycle (e.g. level reload)
    fullSyncRetryHandler:start()
end

-- Called from update loop to handle retry
function SoilNetworkEvents_UpdateSyncRetry(dt)
    if fullSyncRetryHandler then
        fullSyncRetryHandler:update(dt)
    end
end

-- Mark sync as received (called from SoilFullSyncEvent:run)
function SoilNetworkEvents_OnFullSyncReceived()
    if fullSyncRetryHandler then
        fullSyncRetryHandler:markSuccess()
    end
end

-- ========================================
-- SPRAYER RATE EVENT (Client -> Server -> All clients)
-- ========================================
-- Sent when the local player changes the application rate on a sprayer.
-- Server applies the change and rebroadcasts so all clients stay in sync.
SoilSprayerRateEvent = SoilSprayerRateEvent or {}
SoilSprayerRateEvent_mt = Class(SoilSprayerRateEvent, Event)

InitEventClass(SoilSprayerRateEvent, "SoilSprayerRateEvent")

function SoilSprayerRateEvent.emptyNew()
    return Event.new(SoilSprayerRateEvent_mt)
end

-- vehicleNetId is the FS25 network object ID (from NetworkUtil.getObjectId).
-- Using the network ID on the wire avoids the streamWriteInt32(nil) crash that
-- occurs when a local i3d node handle is passed to NetworkUtil.getObjectId.
function SoilSprayerRateEvent.new(vehicleNetId, rateIndex)
    local self = SoilSprayerRateEvent.emptyNew()
    self.vehicleNetId = vehicleNetId
    self.rateIndex    = rateIndex
    return self
end

function SoilSprayerRateEvent:readStream(streamId, connection)
    self.vehicleNetId = streamReadInt32(streamId)
    self.rateIndex    = streamReadUInt8(streamId)
    self:run(connection)
end

function SoilSprayerRateEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.vehicleNetId or 0)
    streamWriteUInt8(streamId, self.rateIndex or 1)
end

function SoilSprayerRateEvent:run(connection)
    local rm = g_SoilFertilityManager and g_SoilFertilityManager.sprayerRateManager
    if rm == nil then return end

    local vehicle = NetworkUtil.getObject(self.vehicleNetId)
    if not vehicle then return end

    -- ON THE SERVER A CLIENT CHANGES ONLY ITS OWN FARM'S VEHICLE (MAINTENANCE row 111):
    -- the sender's farm, from the server's player record, must own the vehicle. The
    -- host's own local delivery stands; a pure client applying the server's
    -- rebroadcast (a server connection, g_server nil) is unchanged.
    if g_server ~= nil and not SoilNetworkEvents_ConnectionMayControlVehicle(connection, vehicle) then return end

    local steps = SoilConstants.SPRAYER_RATE.STEPS
    if self.rateIndex < 1 or self.rateIndex > #steps then return end

    rm:setIndex(vehicle.id, self.rateIndex)

    if g_server ~= nil then
        g_server:broadcastEvent(
            SoilSprayerRateEvent.new(self.vehicleNetId, self.rateIndex),
            nil,
            connection
        )
    end
end

-- ========================================
-- SMART SENSOR SWITCHES (2058 slice 2)
-- ========================================
--
-- The three switches are per-vehicle state the SERVER owns. The suppression decision
-- itself is computed on every peer inside Sprayer.onStartWorkAreaProcessing, so the only
-- way every peer can reach the same decision is for every peer to hold the same switch
-- state. Hence replication rather than an authority check at the read.
--
-- Structure copied from SoilSprayerRateEvent above, including the network object id on
-- the wire and the own-farm rule, because both were learned there and neither is
-- obvious: vehicle.id is local, and without the farm check a client could switch another
-- farm's nozzles off.
--- THE ONE resolution gate for sensor state, used by the snapshot AND the toggle.
--- Both the object and its id are required: SoilSensorManager:getSensors ASSIGNS
--- self.vehicleSensors[vehicleId], so a nil id is not a degraded read, it raises
--- "table index is nil". The two paths disagreeing about what "unresolved" means is
--- exactly how that crash became reachable.
---@param netId number|nil
---@return table|nil vehicle
SoilSensorToggleEvent = SoilSensorToggleEvent or {}
SoilSensorToggleEvent.resolveVehicle = function(netId)
    if netId == nil then return nil end
    local vehicle = NetworkUtil.getObject(netId)
    if vehicle == nil or vehicle.id == nil then return nil end
    return vehicle
end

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

SoilSensorToggleEvent.fromServer = function(connection)
    return g_server == nil and connection ~= nil and g_client ~= nil
        and type(g_client.getServerConnection) == "function"
        and g_client:getServerConnection() == connection
end

function SoilSensorToggleEvent:run(connection)
    local sm = g_SoilFertilityManager and g_SoilFertilityManager.sensorManager
    if sm == nil then return end
    if g_server == nil and not SoilSensorToggleEvent.fromServer(connection) then return end
    if type(self.value) ~= "boolean" then return end

    -- The SAME gate the snapshot uses, object and id both: resolveVehicle below.
    local vehicle = SoilSensorToggleEvent.resolveVehicle(self.vehicleNetId)
    if vehicle == nil then
        -- The vehicle has not streamed in here yet, or its id is not ready. Holding the
        -- value SUPERSEDES any
        -- snapshot entry for it, so a stale ON cannot be applied later after the server
        -- has broadcast OFF, and the toggle itself is not lost. Clients only: a server
        -- that cannot resolve its own vehicle has nothing to hold.
        if g_server == nil then
            SoilNetworkEvents_HoldPendingSensorToggle(self.vehicleNetId, self.mode, self.value)
        end
        return
    end

    -- A client changes only its own farm's vehicle, as the rate event does. The host's
    -- local delivery and a client applying the server's rebroadcast are unaffected.
    if g_server ~= nil then
        local settings = g_SoilFertilityManager and g_SoilFertilityManager.settings
        if settings ~= nil and settings.smartSensorEnabled == false then return end
        if not SoilNetworkEvents_ConnectionMayControlVehicle(connection, vehicle) then return end
        if self.value and not SoilSensorManager.canSwitchSections(vehicle) then return end
    end

    -- setSensor refuses a mode outside the three, so a malformed event applies nothing.
    local stored = sm:setSensor(vehicle.id, self.mode, self.value)
    if stored == nil then
        SoilLogger.warning("Rejected sensor toggle for unknown mode %s", tostring(self.mode))
        return
    end

    -- Feedback is raised HERE, where the state actually changed on this peer, so a
    -- client is never told ON for a change the server refused.
    local fm = g_SoilFertilityManager
    if fm ~= nil and type(fm.onSensorStateApplied) == "function" then
        fm:onSensorStateApplied(vehicle, self.mode, stored)
    end

    if g_server ~= nil then
        -- EVERY client, INCLUDING the one that asked. Server:broadcastEvent's third
        -- argument is ignoreConnection and its loop at Server.lua:487 skips exactly
        -- that connection, so passing the sender here would leave the requesting client
        -- as the only peer never told its change was accepted, still OFF in its own
        -- manager and deciding differently from everyone else. SoilSprayerRateEvent can
        -- exclude its origin because its caller applies locally first; this path
        -- deliberately does not, which is what stops a client showing ON for a change
        -- the server refused, so the echo must carry the state back.
        --
        -- No loop: a client running this has g_server nil and never rebroadcasts.
        g_server:broadcastEvent(
            SoilSensorToggleEvent.new(self.vehicleNetId, self.mode, stored)
        )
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

--- @param entries table  array of { netId = number, pest = bool, disease = bool,
---                       nutrient = bool }, netId from NetworkUtil.getObjectId
function SoilSensorSyncEvent.new(entries)
    local self = SoilSensorSyncEvent.emptyNew()
    self.entries = entries or {}
    return self
end

function SoilSensorSyncEvent:readStream(streamId, connection)
    -- RECEIVER SIDE CHECK FIRST, as SoilSettingSyncEvent does at :258. This is a
    -- server-to-client broadcast of server-owned state: without this guard a CLIENT
    -- could send the same event class TO the server and set arbitrary flags there,
    -- bypassing the farm and vehicle authority that SoilSensorToggleEvent enforces.
    if not SoilSensorToggleEvent.fromServer(connection) then self.refused = "WRONG_SIDE" return end
    local count = streamReadUInt8(streamId)
    self.entries = {}
    for _ = 1, count do
        local netId    = streamReadInt32(streamId)
        local pest     = streamReadBool(streamId)
        local disease  = streamReadBool(streamId)
        local nutrient = streamReadBool(streamId)
        self.entries[#self.entries + 1] = {
            netId = netId, pest = pest, disease = disease, nutrient = nutrient,
        }
    end
    self:run(connection)
end

-- One place for the snapshot limits, so the writer, the sender and the tests agree.
-- 255 is the uint8 ceiling on the count byte, not a product choice.
SoilSensorSyncEvent.MAX_ENTRIES = 255

function SoilSensorSyncEvent:writeStream(streamId, connection)
    local n = #self.entries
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
        streamWriteBool(streamId, e.pest == true)
        streamWriteBool(streamId, e.disease == true)
        streamWriteBool(streamId, e.nutrient == true)
    end
end

-- PENDING SNAPSHOT ENTRIES, keyed by network id. A joining client can receive the
-- snapshot before the vehicles themselves have streamed in, and dropping those entries
-- would make the sync a no-op exactly when it matters. Held here and retried on a
-- bounded interval instead, because the alternative is assuming an engine callback order
-- that has not been proven on this machine.
SoilSensorSyncEvent.pending = {}
SoilSensorSyncEvent.RETRY_MS = 500      -- one resolve attempt per entry per half second
SoilSensorSyncEvent.RETRY_LIMIT = 24    -- so twelve seconds, then give up and SAY so
SoilSensorSyncEvent.pendingTimer = 0

--- Apply one snapshot entry, or hold it for retry. Returns true when it applied.
SoilSensorSyncEvent.applyEntry = function(sm, e)
    local vehicle = SoilSensorToggleEvent.resolveVehicle(e.netId)
    if vehicle == nil then return false end
    sm:setSensor(vehicle.id, SoilSensorManager.MODE.PEST,     e.pest)
    sm:setSensor(vehicle.id, SoilSensorManager.MODE.DISEASE,  e.disease)
    sm:setSensor(vehicle.id, SoilSensorManager.MODE.NUTRIENT, e.nutrient)
    return true
end

--- A toggle that arrives for a vehicle this peer cannot resolve yet must not be lost,
--- and must SUPERSEDE whatever the snapshot said: otherwise an old ON reappears when the
--- snapshot is finally applied, after the server has broadcast OFF.
---@param netId number
---@param mode number
---@param value boolean
function SoilNetworkEvents_HoldPendingSensorToggle(netId, mode, value)
    local field = SoilSensorManager.MODE_FIELD[mode]
    if netId == nil or field == nil then return end
    local e = SoilSensorSyncEvent.pending[netId]
    if e == nil then
        e = { netId = netId, pest = false, disease = false, nutrient = false, tries = 0 }
        SoilSensorSyncEvent.pending[netId] = e
    end
    e[field] = (value == true)
    -- Record that THIS MODE came from a toggle. A toggle is an explicit authoritative
    -- statement; the join snapshot is a bulk picture taken at handshake time. If the
    -- snapshot lands afterwards it must not undo the toggle, and before this the whole
    -- entry was replaced wholesale, so a stale ON could beat a newer OFF.
    e.fromToggle = e.fromToggle or {}
    e.fromToggle[field] = true
end

--- Drained from SoilFertilityManager:update. Retries each held entry until its vehicle
--- resolves or the attempt limit is reached, and reports the final unresolved count
--- WITHOUT claiming the sync completed.
---@param dt number
function SoilNetworkEvents_UpdatePendingSensorSync(dt)
    if next(SoilSensorSyncEvent.pending) == nil then return end
    local sm = g_SoilFertilityManager and g_SoilFertilityManager.sensorManager
    if sm == nil then return end

    SoilSensorSyncEvent.pendingTimer = SoilSensorSyncEvent.pendingTimer + (dt or 0)
    if SoilSensorSyncEvent.pendingTimer < SoilSensorSyncEvent.RETRY_MS then return end
    SoilSensorSyncEvent.pendingTimer = 0

    local resolved, expired = 0, 0
    for netId, e in pairs(SoilSensorSyncEvent.pending) do
        if SoilSensorSyncEvent.applyEntry(sm, e) then
            SoilSensorSyncEvent.pending[netId] = nil
            resolved = resolved + 1
        else
            e.tries = (e.tries or 0) + 1
            if e.tries >= SoilSensorSyncEvent.RETRY_LIMIT then
                SoilSensorSyncEvent.pending[netId] = nil
                expired = expired + 1
            end
        end
    end

    if resolved > 0 then
        SoilLogger.info("Sensor join sync: %d held vehicle(s) resolved on retry", resolved)
    end
    if expired > 0 then
        -- Deliberately not phrased as a completed sync.
        SoilLogger.warning("Sensor join sync INCOMPLETE: %d vehicle(s) never resolved"
            .. " within %d attempts; their switches stay at this peer's default",
            expired, SoilSensorSyncEvent.RETRY_LIMIT)
    end
end

--- Test and shutdown seam: how many entries are still held.
---@return number
function SoilNetworkEvents_PendingSensorSyncCount()
    local n = 0
    for _ in pairs(SoilSensorSyncEvent.pending) do n = n + 1 end
    return n
end

function SoilNetworkEvents_ClearPendingSensorSync()
    SoilSensorSyncEvent.pending = {}
    SoilSensorSyncEvent.pendingTimer = 0
end

function SoilSensorSyncEvent:run(connection)
    if self.refused ~= nil or not SoilSensorToggleEvent.fromServer(connection) then return end
    local sm = g_SoilFertilityManager and g_SoilFertilityManager.sensorManager
    if sm == nil then return end
    local applied, held = 0, 0
    for _, e in ipairs(self.entries) do
        if SoilSensorSyncEvent.applyEntry(sm, e) then
            applied = applied + 1
        else
            -- HELD, not skipped: the vehicle may simply not have streamed in yet.
            -- MERGED PER MODE, never assigned wholesale: a toggle for this vehicle may
            -- already be held, and it is the newer authoritative word on the modes it
            -- names. Assigning the snapshot over it let a stale ON beat a newer OFF.
            local cur = SoilSensorSyncEvent.pending[e.netId]
            if cur == nil then
                e.tries = 0
                SoilSensorSyncEvent.pending[e.netId] = e
            else
                cur.tries = 0
                for _, field in pairs(SoilSensorManager.MODE_FIELD) do
                    if not (cur.fromToggle ~= nil and cur.fromToggle[field]) then
                        cur[field] = (e[field] == true)
                    end
                end
            end
            held = held + 1
        end
    end
    SoilLogger.info("Sensor join sync: applied %d vehicle(s), holding %d for retry",
        applied, held)
end

--- Send every vehicle's current switch state to ONE joining connection. Server only.
--- Vehicles with all three switches off are omitted, because a joining client already
--- defaults to off and the empty case is the common one.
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
            local pest     = sm:isSensorEnabled(vehicle.id, SoilSensorManager.MODE.PEST)
            local disease  = sm:isSensorEnabled(vehicle.id, SoilSensorManager.MODE.DISEASE)
            local nutrient = sm:isSensorEnabled(vehicle.id, SoilSensorManager.MODE.NUTRIENT)
            if pest or disease or nutrient then
                local netId = NetworkUtil.getObjectId(vehicle)
                if netId then
                    entries[#entries + 1] = {
                        netId = netId, pest = pest, disease = disease, nutrient = nutrient,
                    }
                end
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
        local settings = g_SoilFertilityManager and g_SoilFertilityManager.settings
        if settings ~= nil and settings.smartSensorEnabled == false then return false end
        local sm = g_SoilFertilityManager and g_SoilFertilityManager.sensorManager
        if sm == nil then return false end
        local stored = sm:setSensor(vehicle.id, mode, value)
        if stored == nil then return false end
        local fm = g_SoilFertilityManager
        if fm ~= nil and type(fm.onSensorStateApplied) == "function" then
            fm:onSensorStateApplied(vehicle, mode, stored)
        end
    end
    return true
end

--- Send a sprayer rate change. Works in SP, MP client, and MP server.
---@param vehicle table  The vehicle object (not vehicle.id)
---@param rateIndex number 1-based index into SPRAYER_RATE.STEPS
function SoilNetworkEvents_SendSprayerRate(vehicle, rateIndex)
    if g_client then
        local vehicleNetId = NetworkUtil.getObjectId(vehicle)
        if not vehicleNetId then return end
        g_client:getServerConnection():sendEvent(
            SoilSprayerRateEvent.new(vehicleNetId, rateIndex)
        )
    else
        local rm = g_SoilFertilityManager and g_SoilFertilityManager.sprayerRateManager
        if rm then
            rm:setIndex(vehicle.id, rateIndex)
        end
    end
end

-- ========================================
-- SPRAYER AUTO-MODE EVENT (Client <-> Server)
-- ========================================
SoilSprayerAutoModeEvent = SoilSprayerAutoModeEvent or {}
SoilSprayerAutoModeEvent_mt = Class(SoilSprayerAutoModeEvent, Event)

InitEventClass(SoilSprayerAutoModeEvent, "SoilSprayerAutoModeEvent")

function SoilSprayerAutoModeEvent.emptyNew()
    return Event.new(SoilSprayerAutoModeEvent_mt)
end

function SoilSprayerAutoModeEvent.new(vehicleNetId, enabled)
    local self = SoilSprayerAutoModeEvent.emptyNew()
    self.vehicleNetId = vehicleNetId
    self.enabled      = enabled
    return self
end

function SoilSprayerAutoModeEvent:readStream(streamId, connection)
    self.vehicleNetId = streamReadInt32(streamId)
    self.enabled      = streamReadBool(streamId)
    self:run(connection)
end

function SoilSprayerAutoModeEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.vehicleNetId or 0)
    streamWriteBool(streamId, self.enabled == true)
end

function SoilSprayerAutoModeEvent:run(connection)
    local rm = g_SoilFertilityManager and g_SoilFertilityManager.sprayerRateManager
    if rm == nil then return end

    local vehicle = NetworkUtil.getObject(self.vehicleNetId)
    if not vehicle then return end

    -- The same ownership test as the rate event (row 111).
    if g_server ~= nil and not SoilNetworkEvents_ConnectionMayControlVehicle(connection, vehicle) then return end
    -- [SF-73] AUTO is target automatic: a resolved user of a
    -- real farm that is actively operating the vehicle, never a spectator.
    if g_server ~= nil and not SoilNetworkEvents_ConnectionMayToggleTarget(connection, vehicle) then return end

    rm:setAutoMode(vehicle.id, self.enabled)

    if g_server then
        g_server:broadcastEvent(
            SoilSprayerAutoModeEvent.new(self.vehicleNetId, self.enabled),
            nil, connection
        )
    end
end

-- ========================================
-- [SF-73] APPLICATION TARGET RESULT EVENT (Server -> Clients)
-- ========================================
-- The server's confirmed footprint result for one vehicle (Implementation v1.1
-- section 6), schema 1, in this field order: schema, vehicle net id, epoch,
-- sequence, active, scope, the product / crop / field identifiers, carrier grain
-- and knowledge, the N then P then K records, the binding nutrient, the dose state
-- and reason list, and the planned / physical / agronomic / continuation litres.
-- Every optional number carries a presence flag, never an invented zero. A change
-- of field order is a new schema. Server to client only: a client never publishes.
SoilApplicationTargetResultEvent = SoilApplicationTargetResultEvent or {}
SoilApplicationTargetResultEvent_mt = Class(SoilApplicationTargetResultEvent, Event)

InitEventClass(SoilApplicationTargetResultEvent, "SoilApplicationTargetResultEvent")

SoilApplicationTargetResultEvent.SCHEMA = 2   -- 2: plannedCropKey appended (#1197)
local SF73_MAX_REASONS = 32   -- the writer's own cap: the 15 reason codes (REASON_ORDER) plus the shortfall states

function SoilApplicationTargetResultEvent.emptyNew()
    return Event.new(SoilApplicationTargetResultEvent_mt)
end

function SoilApplicationTargetResultEvent.new(vehicleNetId, result)
    local self = SoilApplicationTargetResultEvent.emptyNew()
    self.vehicleNetId = vehicleNetId
    self.result = result
    return self
end

local function sf73Finite(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end
local function sf73WriteOptFloat(streamId, v)
    local present = sf73Finite(v)
    streamWriteBool(streamId, present)
    if present then streamWriteFloat32(streamId, v) end
end
local function sf73ReadOptFloat(streamId)
    if streamReadBool(streamId) then return streamReadFloat32(streamId) end
    return nil
end
local function sf73WriteOptInt(streamId, v)
    local present = sf73Finite(v)
    streamWriteBool(streamId, present)
    if present then streamWriteInt32(streamId, v) end
end
local function sf73ReadOptInt(streamId)
    if streamReadBool(streamId) then return streamReadInt32(streamId) end
    return nil
end
local function sf73WriteOptString(streamId, v)
    local present = type(v) == "string"
    streamWriteBool(streamId, present)
    if present then streamWriteString(streamId, v) end
end
local function sf73ReadOptString(streamId)
    if streamReadBool(streamId) then return streamReadString(streamId) end
    return nil
end
local SF73_NUTRIENTS = { "N", "P", "K" }

function SoilApplicationTargetResultEvent:writeStream(streamId, connection)
    local r = self.result or {}
    streamWriteInt32(streamId, SoilApplicationTargetResultEvent.SCHEMA)
    streamWriteInt32(streamId, self.vehicleNetId or 0)
    streamWriteString(streamId, tostring(r.epoch or ""))
    streamWriteString(streamId, tostring(r.sequence or "0"))
    streamWriteBool(streamId, r.active ~= false)
    streamWriteString(streamId, tostring(r.scope or "FOOTPRINT"))
    sf73WriteOptInt(streamId, r.productFillType)
    sf73WriteOptString(streamId, r.productName)
    sf73WriteOptInt(streamId, r.cropFruitIndex)
    sf73WriteOptString(streamId, r.cropKey)
    sf73WriteOptInt(streamId, r.fieldId)
    sf73WriteOptFloat(streamId, r.grainMetres)
    streamWriteString(streamId, tostring(r.knowledgeState or "UNAVAILABLE"))
    local nutrients = r.nutrients or {}
    for _, n in ipairs(SF73_NUTRIENTS) do
        local x = nutrients[n] or {}
        sf73WriteOptFloat(streamId, x.reading)
        sf73WriteOptFloat(streamId, x.after)
        sf73WriteOptFloat(streamId, x.lower)
        sf73WriteOptFloat(streamId, x.upper)
        streamWriteString(streamId, tostring(x.relationship or "UNDETERMINED"))
        sf73WriteOptFloat(streamId, x.approachingDistance)
        sf73WriteOptFloat(streamId, x.approachingWidth)
        streamWriteString(streamId, tostring(x.knowledgeState or "UNAVAILABLE"))
        sf73WriteOptFloat(streamId, x.requestedDelta)
        sf73WriteOptFloat(streamId, x.usefulDelta)
    end
    sf73WriteOptString(streamId, r.binding)
    streamWriteString(streamId, tostring(r.doseState or "UNDETERMINED"))
    local reasons = r.reasons or {}
    local count = math.min(#reasons, SF73_MAX_REASONS)
    streamWriteUInt8(streamId, count)
    for i = 1, count do streamWriteString(streamId, tostring(reasons[i])) end
    sf73WriteOptFloat(streamId, r.plannedLitres)
    sf73WriteOptFloat(streamId, r.physicalLitres)
    sf73WriteOptFloat(streamId, r.agronomicLitres)
    sf73WriteOptFloat(streamId, r.continuationLitres)
    sf73WriteOptString(streamId, r.plannedCropKey)
end

function SoilApplicationTargetResultEvent:readStream(streamId, connection)
    if not sfAppliesOnClient(connection) then self.refused = "WRONG_SIDE" return end
    local schema = streamReadInt32(streamId)
    if schema ~= SoilApplicationTargetResultEvent.SCHEMA then self.refused = "SCHEMA" return end
    local r = { schema = schema, nutrients = {}, reasons = {} }
    self.vehicleNetId = streamReadInt32(streamId)
    r.epoch = streamReadString(streamId)
    r.sequence = streamReadString(streamId)
    r.active = streamReadBool(streamId)
    r.scope = streamReadString(streamId)
    r.productFillType = sf73ReadOptInt(streamId)
    r.productName = sf73ReadOptString(streamId)
    r.cropFruitIndex = sf73ReadOptInt(streamId)
    r.cropKey = sf73ReadOptString(streamId)
    r.fieldId = sf73ReadOptInt(streamId)
    r.grainMetres = sf73ReadOptFloat(streamId)
    r.knowledgeState = streamReadString(streamId)
    for _, n in ipairs(SF73_NUTRIENTS) do
        local x = {}
        x.reading = sf73ReadOptFloat(streamId)
        x.after = sf73ReadOptFloat(streamId)
        x.lower = sf73ReadOptFloat(streamId)
        x.upper = sf73ReadOptFloat(streamId)
        x.relationship = streamReadString(streamId)
        x.approachingDistance = sf73ReadOptFloat(streamId)
        x.approachingWidth = sf73ReadOptFloat(streamId)
        x.knowledgeState = streamReadString(streamId)
        x.requestedDelta = sf73ReadOptFloat(streamId)
        x.usefulDelta = sf73ReadOptFloat(streamId)
        r.nutrients[n] = x
    end
    r.binding = sf73ReadOptString(streamId)
    r.doseState = streamReadString(streamId)
    local count = streamReadUInt8(streamId)
    if not sfCountWithinBound(count, SF73_MAX_REASONS) then self.refused = "COUNT" return end
    for i = 1, count do r.reasons[i] = streamReadString(streamId) end
    r.plannedLitres = sf73ReadOptFloat(streamId)
    r.physicalLitres = sf73ReadOptFloat(streamId)
    r.agronomicLitres = sf73ReadOptFloat(streamId)
    r.continuationLitres = sf73ReadOptFloat(streamId)
    r.plannedCropKey = sf73ReadOptString(streamId)
    self.result = r
    self:run(connection)
end

function SoilApplicationTargetResultEvent:run(connection)
    if self.refused ~= nil or not sfAppliesOnClient(connection) then return end
    -- resolve the CURRENT object; a deleted or unknown one is dropped, never held
    local vehicle = NetworkUtil.getObject(self.vehicleNetId)
    if vehicle == nil or vehicle.isDeleted == true then return end
    local ss = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    local ta = ss and ss.targetApplication
    if ta == nil then return end
    ta:receive(vehicle, self.result)
end

---@param vehicle table  The vehicle object (not vehicle.id)
---@param enabled boolean
function SoilNetworkEvents_SendSprayerAutoMode(vehicle, enabled)
    if g_client then
        local vehicleNetId = NetworkUtil.getObjectId(vehicle)
        if not vehicleNetId then return end
        g_client:getServerConnection():sendEvent(
            SoilSprayerAutoModeEvent.new(vehicleNetId, enabled)
        )
    else
        local rm = g_SoilFertilityManager and g_SoilFertilityManager.sprayerRateManager
        if rm then
            rm:setAutoMode(vehicle.id, enabled)
        end
    end
end

-- ========================================
-- FIELDSENTRY MANUAL-BLACKLIST TOGGLE (#651)
-- ========================================
-- Server-authoritative. A pure client sends a request; the server validates (admin),
-- applies it on FieldSentry, then broadcasts so every client mirrors the state for the
-- map-tab status readout. The server/host applies directly via the Send wrapper below.
SoilFieldSentryEvent = SoilFieldSentryEvent or {}
SoilFieldSentryEvent_mt = Class(SoilFieldSentryEvent, Event)

InitEventClass(SoilFieldSentryEvent, "SoilFieldSentryEvent")

function SoilFieldSentryEvent.emptyNew()
    return Event.new(SoilFieldSentryEvent_mt)
end

function SoilFieldSentryEvent.new(fieldId, manual)
    local self = SoilFieldSentryEvent.emptyNew()
    self.fieldId = fieldId
    self.manual = manual
    return self
end

function SoilFieldSentryEvent:readStream(streamId, connection)
    self.fieldId = streamReadInt32(streamId)
    self.manual = streamReadBool(streamId)
    self:run(connection)
end

function SoilFieldSentryEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.fieldId)
    streamWriteBool(streamId, self.manual)
end

function SoilFieldSentryEvent:run(connection)
    if g_server ~= nil then
        -- We are the server. A request from a client connection must be admin.
        if not connection:getIsServer() then
            local user = g_currentMission.userManager and
                         g_currentMission.userManager:getUserByConnection(connection)
            if not user or not user:getIsMasterUser() then
                SoilLogger.warning("FieldSentry: non-admin field toggle denied")
                return
            end
        end
        if FieldSentry_API then FieldSentry_API.setFieldManual(self.fieldId, self.manual) end
        -- Relay to all clients except the original sender (they already applied / asked).
        if g_server then
            g_server:broadcastEvent(SoilFieldSentryEvent.new(self.fieldId, self.manual), nil, connection)
        end
    else
        -- Client receiving the server's authoritative state: mirror it for the UI.
        if FieldSentry_API then FieldSentry_API.setFieldManual(self.fieldId, self.manual) end
    end
end

--- Set a field's manual blacklist with multiplayer sync.
--- Pure client: asks the server. Server/host: applies and broadcasts to clients.
---@param fieldId number
---@param manual boolean
function SoilNetworkEvents_SendFieldSentryToggle(fieldId, manual)
    if g_client and not g_server then
        g_client:getServerConnection():sendEvent(SoilFieldSentryEvent.new(fieldId, manual))
    else
        if FieldSentry_API then FieldSentry_API.setFieldManual(fieldId, manual) end
        if g_server then
            g_server:broadcastEvent(SoilFieldSentryEvent.new(fieldId, manual))
        end
    end
end

-- ========================================
-- FIELDSENTRY MEADOW TOGGLE (#651 Phase 3)
-- ========================================
-- Server-authoritative, mirrors the manual-blacklist toggle. A meadow field still
-- simulates (on grassland rules), so this only carries the persistent player intent.
SoilFieldMeadowEvent = SoilFieldMeadowEvent or {}
SoilFieldMeadowEvent_mt = Class(SoilFieldMeadowEvent, Event)

InitEventClass(SoilFieldMeadowEvent, "SoilFieldMeadowEvent")

function SoilFieldMeadowEvent.emptyNew()
    return Event.new(SoilFieldMeadowEvent_mt)
end

function SoilFieldMeadowEvent.new(fieldId, meadow)
    local self = SoilFieldMeadowEvent.emptyNew()
    self.fieldId = fieldId
    self.meadow = meadow
    return self
end

function SoilFieldMeadowEvent:readStream(streamId, connection)
    self.fieldId = streamReadInt32(streamId)
    self.meadow = streamReadBool(streamId)
    self:run(connection)
end

function SoilFieldMeadowEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.fieldId)
    streamWriteBool(streamId, self.meadow)
end

function SoilFieldMeadowEvent:run(connection)
    if g_server ~= nil then
        if not connection:getIsServer() then
            local user = g_currentMission.userManager and
                         g_currentMission.userManager:getUserByConnection(connection)
            if not user or not user:getIsMasterUser() then
                SoilLogger.warning("FieldSentry: non-admin meadow toggle denied")
                return
            end
        end
        if FieldSentry_API then FieldSentry_API.setFieldMeadow(self.fieldId, self.meadow) end
        if g_server then
            g_server:broadcastEvent(SoilFieldMeadowEvent.new(self.fieldId, self.meadow), nil, connection)
        end
    else
        if FieldSentry_API then FieldSentry_API.setFieldMeadow(self.fieldId, self.meadow) end
    end
end

--- Set a field's meadow flag with multiplayer sync.
--- Pure client: asks the server. Server/host: applies and broadcasts to clients.
---@param fieldId number
---@param meadow boolean
function SoilNetworkEvents_SendFieldMeadowToggle(fieldId, meadow)
    if g_client and not g_server then
        g_client:getServerConnection():sendEvent(SoilFieldMeadowEvent.new(fieldId, meadow))
    else
        if FieldSentry_API then FieldSentry_API.setFieldMeadow(fieldId, meadow) end
        if g_server then
            g_server:broadcastEvent(SoilFieldMeadowEvent.new(fieldId, meadow))
        end
    end
end

-- ========================================
-- FIELDSENTRY CONTRACT-MASK STATUS SYNC (#654, FR5)
-- ========================================
-- Server -> clients only. The contract mask is evaluated server-side (refreshContract);
-- this mirrors the resulting reason enum to clients for the map-tab readout. Carries a
-- per-field sequence so clients drop stale / out-of-order packets (FieldSentry FIFO guard).
SoilFieldSentryStatusEvent = SoilFieldSentryStatusEvent or {}
SoilFieldSentryStatusEvent_mt = Class(SoilFieldSentryStatusEvent, Event)

InitEventClass(SoilFieldSentryStatusEvent, "SoilFieldSentryStatusEvent")

function SoilFieldSentryStatusEvent.emptyNew()
    return Event.new(SoilFieldSentryStatusEvent_mt)
end

function SoilFieldSentryStatusEvent.new(fieldId, reason, seq)
    local self = SoilFieldSentryStatusEvent.emptyNew()
    self.fieldId = fieldId
    self.reason  = reason
    self.seq     = seq
    return self
end

function SoilFieldSentryStatusEvent:readStream(streamId, connection)
    if not sfAppliesOnClient(connection) then self.refused = "WRONG_SIDE" return end
    self.fieldId = streamReadInt32(streamId)
    self.reason  = streamReadUIntN(streamId, 3)   -- BLACKLIST enum 0..6 fits in 3 bits
    self.seq     = streamReadInt32(streamId)
    self:run(connection)
end

function SoilFieldSentryStatusEvent:writeStream(streamId, connection)
    streamWriteInt32(streamId, self.fieldId)
    streamWriteUIntN(streamId, self.reason or 0, 3)
    streamWriteInt32(streamId, self.seq or 0)
end

function SoilFieldSentryStatusEvent:run(connection)
    -- Clients only: apply the server's authoritative mask with the FIFO seq guard.
    if g_server == nil and FieldSentry_API and FieldSentry_API.applyMaskSync then
        FieldSentry_API.applyMaskSync(self.fieldId, self.reason, self.seq)
    end
end

-- Inject the broadcaster so FieldSentry can push mask changes without referencing the
-- network API itself. Server-only; nil-safe if FieldSentry is somehow absent.
if FieldSentry_Core then
    FieldSentry_Core.maskBroadcaster = function(fieldId, reason, seq)
        if g_server then
            g_server:broadcastEvent(SoilFieldSentryStatusEvent.new(fieldId, reason, seq))
        end
    end
end

-- ========================================
-- REFINED: PER-PIXEL VALUE MAP SYNC (Server -> Client)
-- ========================================
-- Streams the SoilValueMaps layers to joining clients as RLE-compressed rows
-- of the coarse sync grid (top 4 bits per pixel, max 512x512 - see
-- SoilValueMaps.SYNC_GRID). Sent after the field batch sync completes.
-- A trailing checksum event lets clients detect drift and request a resend.

local function sfGetValueMaps()
    local soilSys = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    local vm = soilSys and soilSys.valueMaps
    if vm and vm.available then return vm end
    return nil
end

-- BUILD 11:15: these four live here, ABOVE the chunk event, because a Lua local is
-- only in scope from its own line onward. They used to be declared after
-- SoilValueMapChunkEvent:run, so that function's four uses of them compiled as
-- globals and the first one indexed nil on every chunk of a repair stream. The
-- checksum event below sits after the old declarations and saw the real tables,
-- which is why a drift warning printed and then the flood started. One set of
-- tables, visible to both, is the whole fix.
-- Per-layer client resync attempt counts for this session. Caps the storm when
-- a layer still cannot converge after clear+reapply (e.g. transient race).
local sfValueMapResyncAttempts = {}
-- Per-layer "a resync for this layer is currently in flight" flag. Set when a
-- request is actually sent, cleared when that layer's chunk stream completes.
-- Guards the attempt counter so it charges per COMPLETED round trip, never per
-- checksum event received (#803).
local sfValueMapResyncInFlight = {}
-- Distinct layers received in the current value-map send (a send is a full sync
-- or a single-layer resync reply). Counted so "sync complete (N layers)" reports
-- the layers actually streamed, not every syncable layer in LAYER_DEFS (#803).
local sfValueMapSyncRoundLayers = {}
local SF_VALUE_MAP_RESYNC_MAX = 2
-- [#995] Per-layer "a FULL stream of this layer has landed here" (client). A PATCH
-- for a layer whose FULL has not landed (a client mid-join) is ignored: applied
-- over an empty map it would paint rows the next checksum then judges as drift.
local sfValueMapFullLanded = {}

-- [SF-79] Multi-part chunk assembler. Keyed by "<layerIdx>:<transferId>"; holds
-- parts until the transfer is complete, then the caller applies them in order.
-- A single-part chunk (the legacy shape) never enters here.
local sfChunkAssembler = {}

SoilValueMapChunkEvent = SoilValueMapChunkEvent or {}
SoilValueMapChunkEvent_mt = Class(SoilValueMapChunkEvent, Event)

InitEventClass(SoilValueMapChunkEvent, "SoilValueMapChunkEvent")

function SoilValueMapChunkEvent.emptyNew()
    return Event.new(SoilValueMapChunkEvent_mt)
end

--- layerIdx: 1-based index into SoilValueMaps.LAYER_DEFS
--- gyStart:  first sync-grid row carried by this chunk (0-based)
--- rows:     array of row arrays (4-bit states, 1-based Lua arrays)
--- isLast:   true on the final chunk of the final layer
--- meta:     optional SF-79 transport header. Defaults reproduce the legacy
---           single-part FULL send (mode FULL, revision 0, one part).
function SoilValueMapChunkEvent.new(layerIdx, gyStart, rows, isLast, meta)
    local self = SoilValueMapChunkEvent.emptyNew()
    self.layerIdx = layerIdx
    self.gyStart  = gyStart
    self.rows     = rows or {}
    self.isLast   = isLast or false
    meta = meta or {}
    self.mode             = meta.mode or "FULL"
    self.revision         = meta.revision or 0
    self.baseRevision     = meta.baseRevision or 0
    self.transferId       = meta.transferId or 0
    self.partIndex        = meta.partIndex or 0
    self.partCount        = meta.partCount or 1
    self.sourceResolution = meta.sourceResolution or 0
    self.transportStride  = meta.transportStride or 1
    return self
end

function SoilValueMapChunkEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.layerIdx)
    streamWriteUInt16(streamId, self.gyStart)
    streamWriteUInt8(streamId, #self.rows)
    streamWriteBool(streamId, self.isLast)
    -- [SF-79] transport header: FULL/PATCH mode, revision ordering and part identity.
    streamWriteBool(streamId, self.mode == "PATCH")   -- mode: 1 bit
    streamWriteInt32(streamId, self.revision or 0)
    streamWriteInt32(streamId, self.baseRevision or 0)
    streamWriteInt32(streamId, self.transferId or 0)
    streamWriteUInt16(streamId, self.partIndex or 0)
    streamWriteUInt16(streamId, self.partCount or 1)
    streamWriteUInt16(streamId, self.sourceResolution or 0)
    streamWriteUInt16(streamId, self.transportStride or 1)
    for _, row in ipairs(self.rows) do
        streamWriteUInt16(streamId, #row)
        -- RLE: (state, runLength) pairs - soil rows are mostly long runs
        local i, n = 1, #row
        local runs = {}
        while i <= n do
            local state = row[i]
            local len = 1
            while i + len <= n and row[i + len] == state do len = len + 1 end
            runs[#runs + 1] = { state = state, len = len }
            i = i + len
        end
        streamWriteUInt16(streamId, #runs)
        for _, run in ipairs(runs) do
            streamWriteUIntN(streamId, run.state, 4)
            streamWriteUInt16(streamId, run.len)
        end
    end
end

function SoilValueMapChunkEvent:readStream(streamId, connection)
    if not sfAppliesOnClient(connection) then self.refused = "WRONG_SIDE" return end
    self.layerIdx = streamReadUInt8(streamId)
    self.gyStart  = streamReadUInt16(streamId)
    local rowCount = streamReadUInt8(streamId)
    self.isLast   = streamReadBool(streamId)
    -- [SF-79] transport header (matches writeStream order).
    local isPatch        = streamReadBool(streamId)
    self.mode            = isPatch and "PATCH" or "FULL"
    self.revision        = streamReadInt32(streamId)
    self.baseRevision    = streamReadInt32(streamId)
    self.transferId      = streamReadInt32(streamId)
    self.partIndex       = streamReadUInt16(streamId)
    self.partCount       = streamReadUInt16(streamId)
    self.sourceResolution = streamReadUInt16(streamId)
    self.transportStride  = streamReadUInt16(streamId)
    self.rows = {}
    if not sfCountWithinBound(rowCount, SF_SYNC_ROWS_PER_EVENT) then self.refused = "ROW_COUNT" return end
    local grid = SoilValueMaps and SoilValueMaps.SYNC_GRID
    if grid == nil then self.refused = "NO_GRID" return end
    for r = 1, rowCount do
        local rowLen  = streamReadUInt16(streamId)
        local numRuns = streamReadUInt16(streamId)
        -- A row is at most the synced grid wide, and has at most one run per pixel.
        if not sfCountWithinBound(rowLen, grid) or not sfCountWithinBound(numRuns, rowLen) then self.refused = "ROW_SHAPE" return end
        local row = {}
        local idx = 1
        for _ = 1, numRuns do
            local state = streamReadUIntN(streamId, 4)
            local len   = streamReadUInt16(streamId)
            -- A run never runs past the row's end; the writer's runs sum to the row.
            if not sfCountWithinBound(len, rowLen - idx + 1) then self.refused = "RUN_LENGTH" return end
            for _ = 1, len do
                if idx <= rowLen then
                    row[idx] = state
                    idx = idx + 1
                end
            end
        end
        self.rows[r] = row
    end
    self:run(connection)
end

function SoilValueMapChunkEvent:run(connection)
    -- CLIENT ONLY
    if g_server ~= nil then return end
    local vm = sfGetValueMaps()
    if not vm then return end
    local def = SoilValueMaps.LAYER_DEFS[self.layerIdx]
    if not def then return end
    -- [SF-43 ask 4] Defence in depth at the one call site that can destroy a layer.
    -- The server never streams a serverOnly layer, but clearLayer immediately below
    -- is a whole-map UNFILTERED executeSet(0), so a stray or malformed chunk must
    -- not be able to reach it. Refuse rather than trust the sender.
    if def.serverOnly == true then return end
    -- [#995] A patch is only meaningful over a layer this client holds whole.
    if self.mode == "PATCH" and not sfValueMapFullLanded[self.layerIdx] then return end

    -- [SF-79] Transport header validation. A malformed part is dropped, never applied.
    if type(self.partCount) ~= "number" or self.partCount < 1 or self.partCount > 4096 then return end
    if type(self.partIndex) ~= "number" or self.partIndex < 0 or self.partIndex >= self.partCount then return end
    if self.sourceResolution and self.sourceResolution ~= 0 and vm.resolution and vm.resolution ~= 0
        and self.sourceResolution ~= vm.resolution then
        return
    end

    -- Assemble multi-part transfers; a single-part chunk applies directly.
    local parts
    if self.partCount > 1 then
        local akey = self.layerIdx .. ":" .. tostring(self.transferId)
        local asm = sfChunkAssembler[akey]
        if asm == nil then
            asm = { mode = self.mode, revision = self.revision, baseRevision = self.baseRevision,
                    partCount = self.partCount, parts = {}, count = 0 }
            sfChunkAssembler[akey] = asm
        elseif asm.partCount ~= self.partCount or asm.mode ~= self.mode or asm.revision ~= self.revision then
            sfChunkAssembler[akey] = nil
            return
        end
        if asm.parts[self.partIndex] == nil then
            asm.parts[self.partIndex] = self
            asm.count = asm.count + 1
        end
        if asm.count < asm.partCount then return end
        sfChunkAssembler[akey] = nil
        parts = {}
        for i = 0, asm.partCount - 1 do parts[#parts + 1] = asm.parts[i] end
    else
        parts = { self }
    end

    -- FULL clears at row zero so residual local paint cannot survive a server
    -- stream; a PATCH (including row zero) NEVER clears.
    if self.mode ~= "PATCH" and self.gyStart == 0 and vm.clearLayer then
        vm:clearLayer(def.key)
    end

    for _, part in ipairs(parts) do
        for i, row in ipairs(part.rows) do
            vm:applySyncRow(def.key, part.gyStart + (i - 1), row)
        end
    end

    -- [#995] A FULL chunk that carries the layer's last row completes its FULL
    -- stream here; patches for the layer are admissible from now on.
    if self.mode ~= "PATCH" then
        local numRows = vm.getSyncRowCount and vm:getSyncRowCount() or 0
        for _, part in ipairs(parts) do
            if part.gyStart + #part.rows >= numRows then sfValueMapFullLanded[self.layerIdx] = true end
        end
    end

    -- Track this layer as streamed this round (deduped: a layer streams many
    -- chunks, and the round starts fresh on each send's final chunk).
    sfValueMapSyncRoundLayers[self.layerIdx] = true

    if self.isLast then
        -- #803: this layer's repair round trip has landed, so a future checksum
        -- evaluation is a fresh comparison against the applied state, not a
        -- re-charge of an in-flight repair. A PATCH round is not a repair: it
        -- leaves a pending repair's flag alone.
        if self.mode ~= "PATCH" then sfValueMapResyncInFlight[self.layerIdx] = nil end
        local syncedLayers = 0
        for layerIdx in pairs(sfValueMapSyncRoundLayers) do
            local d = SoilValueMaps.LAYER_DEFS[layerIdx]
            if d and d.serverOnly ~= true then syncedLayers = syncedLayers + 1 end
        end
        SoilLogger.info("Client: value map %s complete (%d layers)", self.mode == "PATCH" and "patch" or "sync", syncedLayers)
        sfValueMapSyncRoundLayers = {}
        local minimapLayer = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
        if minimapLayer then minimapLayer:markDirty() end
        local mapOverlay = g_SoilFertilityManager and g_SoilFertilityManager.soilMapOverlay
        if mapOverlay then mapOverlay:requestRefresh() end
    end
end

-- ── Checksum verification ─────────────────────────────────
--
-- [#995] THE COST THAT DRIP-FEEDING DID NOT TOUCH. A layer's checksum was a full
-- walk of the sync grid, getBitVectorMapPoint once per grid point: 512 x 512 =
-- 262,144 engine calls per layer, 3.1 million for twelve layers, in ONE tick. It ran
-- on the server at every 5-minute broadcast and again after every single-layer
-- reply, and on every client for every checksum event it received. And because
-- nothing carried a write to the clients between broadcasts, after five minutes
-- most layers were past the 2% tolerance and were re-sent whole, 32 chunks each.
--
-- Now SoilValueMaps keeps per-row totals and marks the rows each write touched (its
-- sync bookkeeping). A checksum is the cached totals, refreshed for stale rows only,
-- at most SF_SYNC_ROWS_PER_TICK rows per tick on either side. On the 5-minute timer
-- the server runs a ROUND: it takes the dirty rows, refreshes them, broadcasts them
-- as PATCH chunks (drip-fed; a PATCH never clears, see the chunk apply above), then
-- broadcasts the checksums. A client that still drifts requests the layer exactly as
-- before: the cap, the in-flight guard and the 2% tolerance are the unchanged
-- fallback. A single-layer reply's trailing checksum carries that layer only, from
-- the cache the reply itself refreshed, so no reply walks anything. The join sync is
-- unchanged in shape: FULL layers, then the checksums of every synced layer, the
-- cache seeded by the rows the send read.

-- Rows refreshed (one engine read per grid column each) in any one tick, on either
-- side. 64 rows of a 512-wide grid are 32,768 reads: under 1/95 of the old tick.
local SF_SYNC_ROWS_PER_TICK  = 64
local SF_SYNC_CHUNK_DELAY    = 40   -- ms between chunk events (52311815's drip-feed)
-- Every SF_SYNC_AUDIT_EVERY rounds the server refreshes EVERY row rather than the
-- stale ones, so a write that reached a layer without marking its rows (this file's
-- enumeration found none, and the cache would hide one forever) is caught within
-- half an hour rather than never.
local SF_SYNC_AUDIT_EVERY = 6

--- The synced layers' checksums from the row cache, or one layer's when
--- onlyLayerIdx is given. Pure: the caller has refreshed what it wants current, and
--- a checksum that describes exactly the rows a client was sent is the point.
local function sfChecksumsFromCache(vm, onlyLayerIdx)
    local checksums = {}
    for layerIdx, def in ipairs(SoilValueMaps.LAYER_DEFS) do
        if def.serverOnly ~= true and (onlyLayerIdx == nil or layerIdx == onlyLayerIdx) then
            local sum, nonZero = vm:getSyncChecksum(def.key)
            checksums[#checksums + 1] = { layerIdx = layerIdx, sum = sum or 0, nonZero = nonZero or 0 }
        end
    end
    return checksums
end

SoilValueMapChecksumEvent = SoilValueMapChecksumEvent or {}
SoilValueMapChecksumEvent_mt = Class(SoilValueMapChecksumEvent, Event)

InitEventClass(SoilValueMapChecksumEvent, "SoilValueMapChecksumEvent")

function SoilValueMapChecksumEvent.emptyNew()
    return Event.new(SoilValueMapChecksumEvent_mt)
end

--- checksums: DENSE array of { layerIdx = n, sum = n, nonZero = n }.
---
--- [SF-43 ask 4] Each entry CARRIES its layerIdx. This used to be a positional
--- array whose position was read back as the LAYER_DEFS index, which meant skipping
--- any layer would silently shift every checksum after it onto the wrong layer -
--- the client would then "detect drift" on a layer that was fine and resync it
--- forever. Carrying the index is the same shape the row-streaming work list below
--- already uses, and it is what makes the sync opt-out safe to add at all.
function SoilValueMapChecksumEvent.new(checksums)
    local self = SoilValueMapChecksumEvent.emptyNew()
    self.checksums = checksums or {}
    return self
end

function SoilValueMapChecksumEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, #self.checksums)
    for _, cs in ipairs(self.checksums) do
        streamWriteUInt8(streamId, cs.layerIdx or 0)
        streamWriteInt32(streamId, cs.sum)
        streamWriteInt32(streamId, cs.nonZero)
    end
end

function SoilValueMapChecksumEvent:readStream(streamId, connection)
    if not sfAppliesOnClient(connection) then self.refused = "WRONG_SIDE" return end
    local count = streamReadUInt8(streamId)
    self.checksums = {}
    for i = 1, count do
        self.checksums[i] = {
            layerIdx = streamReadUInt8(streamId),
            sum      = streamReadInt32(streamId),
            nonZero  = streamReadInt32(streamId),
        }
    end
    self:run(connection)
end

--- Judge one layer against the server's checksum (client): the unchanged rule.
--- The local checksum is the row cache, current because the evaluator refreshed
--- the layer's stale rows before calling.
local function sfJudgeLayer(vm, layerIdx, def, cs)
    local localSum = vm:getSyncChecksum(def.key) or 0
    local sumDrift = math.abs(localSum - cs.sum)
    local tolerance = math.max(64, cs.nonZero * 0.02)   -- 2% of painted cells
    if sumDrift > tolerance then
        -- A request for this layer is already on the wire and its chunk
        -- stream has not been applied yet. The drift we are reading is
        -- the pre-repair state; the fresh checksum the server sends
        -- after finishing THIS layer's own reply is the one that judges
        -- the round trip. Charging now would double-count against the
        -- trailing checksums of other layers repaired in the same pass
        -- (#803). Wait for our own stream to land.
        if sfValueMapResyncInFlight[layerIdx] then
            -- still awaiting the in-flight repair; skip re-charging
        else
            local attempts = sfValueMapResyncAttempts[layerIdx] or 0
            if attempts >= SF_VALUE_MAP_RESYNC_MAX then
                if attempts == SF_VALUE_MAP_RESYNC_MAX then
                    SoilLogger.warning(
                        "Client: value map '%s' still drifted after %d resyncs (local sum=%d server=%d) - stopping requests this session",
                        def.key, SF_VALUE_MAP_RESYNC_MAX, localSum, cs.sum)
                    sfValueMapResyncAttempts[layerIdx] = attempts + 1  -- only log once
                end
            elseif g_client then
                -- Charge the attempt ONLY on the branch that actually sends a
                -- request, so a checksum that evaluates a layer but sends
                -- nothing cannot burn the cap (#803, an addition).
                sfValueMapResyncAttempts[layerIdx] = attempts + 1
                sfValueMapResyncInFlight[layerIdx] = true
                SoilLogger.warning("Client: value map '%s' drifted (local sum=%d server=%d) - requesting resync (%d/%d)",
                    def.key, localSum, cs.sum, attempts + 1, SF_VALUE_MAP_RESYNC_MAX)
                g_client:getServerConnection():sendEvent(SoilRequestValueMapEvent.new(layerIdx))
            end
        end
    else
        sfValueMapResyncAttempts[layerIdx] = 0
        sfValueMapResyncInFlight[layerIdx] = nil
    end
end

-- The client's evaluator: the checksums being judged and the entry it is on. It
-- refreshes stale rows at most SF_SYNC_ROWS_PER_TICK per tick and judges a layer
-- once its cache is current, so a join's twelve freshly applied layers are read back
-- over a few dozen ticks rather than three million reads in one.
local sfClientEvaluator = nil

--- One step of the evaluation under a row budget. Returns true when every entry
--- has been judged.
local function sfEvaluateStep(vm, budget)
    local ev = sfClientEvaluator
    while ev.cursor <= #ev.entries do
        local cs = ev.entries[ev.cursor]
        -- [SF-43 ask 4] Index comes from the entry, never from its position.
        local layerIdx = cs.layerIdx
        local def = layerIdx and SoilValueMaps.LAYER_DEFS[layerIdx]
        -- A serverOnly layer was never allocated here, so it has nothing to compare
        -- and must never be resynced. Defensive: the server does not send one.
        if def and def.serverOnly == true then def = nil end
        if def == nil then
            ev.cursor = ev.cursor + 1
        else
            local stale = vm:getSyncStaleRows(def.key)
            local i = 1
            while i <= #stale and budget > 0 do
                vm:refreshSyncRow(def.key, stale[i])
                i = i + 1
                budget = budget - 1
            end
            if i <= #stale then return false end   -- the budget is spent; next tick
            sfJudgeLayer(vm, layerIdx, def, cs)
            ev.cursor = ev.cursor + 1
        end
    end
    return true
end

function SoilValueMapChecksumEvent:run(connection)
    -- CLIENT ONLY: compare against the local maps; request a resync when a
    -- layer has drifted (tolerance covers coarse-grid quantisation noise).
    if g_server ~= nil then return end
    local vm = sfGetValueMaps()
    if not vm then return end

    -- A newer checksum supersedes one still being evaluated.
    if sfClientEvaluator ~= nil then
        sfClientEvaluator.entries, sfClientEvaluator.cursor = self.checksums, 1
        return
    end
    sfClientEvaluator = { entries = self.checksums, cursor = 1 }
    if g_currentMission == nil or g_currentMission.addUpdateable == nil then
        sfEvaluateStep(vm, math.huge)
        sfClientEvaluator = nil
        return
    end
    local evaluator = {
        update = function(dsp, dt)
            local vmNow = sfGetValueMaps()
            if vmNow == nil or sfEvaluateStep(vmNow, SF_SYNC_ROWS_PER_TICK) then
                sfClientEvaluator = nil
                g_currentMission:removeUpdateable(dsp)
            end
        end,
    }
    g_currentMission:addUpdateable(evaluator)
end

-- ── Layer resync request (Client -> Server) ───────────────

SoilRequestValueMapEvent = SoilRequestValueMapEvent or {}
SoilRequestValueMapEvent_mt = Class(SoilRequestValueMapEvent, Event)

InitEventClass(SoilRequestValueMapEvent, "SoilRequestValueMapEvent")

function SoilRequestValueMapEvent.emptyNew()
    return Event.new(SoilRequestValueMapEvent_mt)
end

--- layerIdx: 1-based LAYER_DEFS index, or 0 = all layers
function SoilRequestValueMapEvent.new(layerIdx)
    local self = SoilRequestValueMapEvent.emptyNew()
    self.layerIdx = layerIdx or 0
    return self
end

function SoilRequestValueMapEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.layerIdx)
end

function SoilRequestValueMapEvent:readStream(streamId, connection)
    self.layerIdx = streamReadUInt8(streamId)
    self:run(connection)
end

function SoilRequestValueMapEvent:run(connection)
    if g_server == nil or not connection then return end
    SoilNetworkEvents_SendValueMaps(connection, self.layerIdx > 0 and self.layerIdx or nil)
end

-- ── Server-side dispatch ──────────────────────────────────

--- Stream the value map layers FULL to one client connection (the join sync, or a
--- single-layer repair when onlyLayerIdx is given). Drip-fed via addUpdateable
--- (BaseMission.lua:534, so on a dedicated server too); synchronous only where
--- addUpdateable is absent. Each chunk's rows are read through refreshSyncRow, so
--- the send seeds the row cache with exactly what it sent, and the trailing
--- checksum comes from that cache: no walk after the send.
function SoilNetworkEvents_SendValueMaps(connection, onlyLayerIdx)
    if g_server == nil or not connection then return end
    local vm = sfGetValueMaps()
    if not vm then return end

    local numRows = vm:getSyncRowCount()
    if numRows <= 0 then return end

    -- Build the (layerIdx, gyStart) work list
    local work = {}
    for layerIdx, def in ipairs(SoilValueMaps.LAYER_DEFS) do
        -- [SF-43 ask 4] A serverOnly layer is never streamed, not even on an
        -- explicit single-layer resync request: the client has no such layer.
        if def.serverOnly ~= true and (onlyLayerIdx == nil or layerIdx == onlyLayerIdx) then
            local gy = 0
            while gy < numRows do
                work[#work + 1] = { layerIdx = layerIdx, key = def.key, gyStart = gy }
                gy = gy + SF_SYNC_ROWS_PER_EVENT
            end
        end
    end
    if #work == 0 then return end

    local function buildChunk(item, isLast)
        local rows = {}
        local gyEnd = math.min(item.gyStart + SF_SYNC_ROWS_PER_EVENT - 1, numRows - 1)
        for gy = item.gyStart, gyEnd do
            rows[#rows + 1] = vm:refreshSyncRow(item.key, gy) or {}
        end
        return SoilValueMapChunkEvent.new(item.layerIdx, item.gyStart, rows, isLast)
    end

    -- [SF-43 ask 4] serverOnly layers are skipped entirely rather than sent as a
    -- sentinel; the trailing checksum names the layers it carries by index. A
    -- single-layer repair is judged by its own layer's checksum alone.
    local function trailingChecksum()
        return SoilValueMapChecksumEvent.new(sfChecksumsFromCache(vm, onlyLayerIdx))
    end

    if g_currentMission == nil or g_currentMission.addUpdateable == nil then
        for i, item in ipairs(work) do
            connection:sendEvent(buildChunk(item, i == #work))
        end
        connection:sendEvent(trailingChecksum())
        SoilLogger.info("Server: value maps sent synchronously (%d chunks)", #work)
    else
        local dispatcher = {
            index      = 1,
            timer      = 0,
            delay      = SF_SYNC_CHUNK_DELAY,
            work       = work,
            connection = connection,
            update = function(dsp, dt)
                if not dsp.connection or dsp.index > #dsp.work then
                    g_currentMission:removeUpdateable(dsp)
                    return
                end
                if dsp.connection.isConnected == false then
                    g_currentMission:removeUpdateable(dsp)
                    return
                end
                dsp.timer = dsp.timer + dt
                if dsp.timer < dsp.delay then return end
                dsp.timer = 0

                local isLast = (dsp.index == #dsp.work)
                dsp.connection:sendEvent(buildChunk(dsp.work[dsp.index], isLast))
                dsp.index = dsp.index + 1

                if isLast then
                    dsp.connection:sendEvent(trailingChecksum())
                    g_currentMission:removeUpdateable(dsp)
                end
            end,
        }
        g_currentMission:addUpdateable(dispatcher)
        SoilLogger.info("Server: value map dispatcher registered (%d chunks)", #work)
    end
end

-- ── The server's sync round (timer) ───────────────────────

-- One round per timer firing: REFRESH (per tick up to SF_SYNC_ROWS_PER_TICK rows of
-- the layer at the cursor: its stale rows for the checksum and its dirty rows for
-- the patch, taken at round start), SEND (the PATCH chunks to every client at
-- SF_SYNC_CHUNK_DELAY ms, the last one flagged), CHECKSUM (every synced layer, from
-- the cache). A round still running when the timer fires again is left to finish;
-- that firing is skipped, the next one starts a fresh round.
local sfSyncRound = nil
local sfSyncRoundCount = 0

--- Group a layer's dirty rows into PATCH chunks of consecutive rows.
local function sfRoundBuildChunks(round, layerIdx, rowsByGy, dirtyRows)
    local i, n = 1, #dirtyRows
    while i <= n do
        local gyStart = dirtyRows[i]
        local rows = { rowsByGy[gyStart] }
        local j = i
        while j + 1 <= n and dirtyRows[j + 1] == dirtyRows[j] + 1 and #rows < SF_SYNC_ROWS_PER_EVENT do
            j = j + 1
            rows[#rows + 1] = rowsByGy[dirtyRows[j]]
        end
        round.chunks[#round.chunks + 1] = SoilValueMapChunkEvent.new(layerIdx, gyStart, rows, false, { mode = "PATCH" })
        i = j + 1
    end
end

--- One tick of a round. Returns true when the round is complete.
local function sfRoundStep(round, vm, dt)
    if round.phase == "refresh" then
        local budget = SF_SYNC_ROWS_PER_TICK
        while budget > 0 and round.cursor <= #round.layers do
            local layer = round.layers[round.cursor]
            if layer.todo == nil then
                local set, taken = {}, {}
                if round.audit then
                    for gy = 0, vm:getSyncRowCount() - 1 do set[gy] = true end
                else
                    for _, gy in ipairs(vm:getSyncStaleRows(layer.key)) do set[gy] = true end
                end
                for _, gy in ipairs(layer.dirty) do set[gy] = true; taken[gy] = true end
                local list = {}
                for gy in pairs(set) do list[#list + 1] = gy end
                table.sort(list)
                layer.todo, layer.next, layer.rows, layer.taken = list, 1, {}, taken
            end
            -- The list is refreshed over several ticks, so each row is judged at its own
            -- refresh, not when the list is built: a row dirty in the LIVE set and not in
            -- the taken one was written after the take (before or after the build), this
            -- round patches nothing for it, so it is not refreshed either (the cache would
            -- checksum a value no client has, and the client would drift into a FULL
            -- resend). It stays stale and dirty for the next round, which patches and
            -- refreshes it together. A taken row written again is refreshed and patched
            -- at its newest value.
            while budget > 0 and layer.next <= #layer.todo do
                local gy = layer.todo[layer.next]
                layer.next = layer.next + 1
                if layer.taken[gy] or not vm:isSyncRowDirty(layer.key, gy) then
                    layer.rows[gy] = vm:refreshSyncRow(layer.key, gy) or {}
                    budget = budget - 1
                end
            end
            if layer.next > #layer.todo then
                sfRoundBuildChunks(round, layer.layerIdx, layer.rows, layer.dirty)
                layer.rows = nil
                round.cursor = round.cursor + 1
            end
        end
        if round.cursor > #round.layers then
            round.phase = "send"
            round.timer = SF_SYNC_CHUNK_DELAY   -- the first chunk goes out on the next step
        end
        return false
    end
    if round.phase == "send" then
        if round.index > #round.chunks then
            round.phase = "checksum"
        else
            round.timer = round.timer + dt
            if round.timer < SF_SYNC_CHUNK_DELAY then return false end
            round.timer = 0
            local chunk = round.chunks[round.index]
            chunk.isLast = (round.index == #round.chunks)
            g_server:broadcastEvent(chunk)
            round.index = round.index + 1
            return false
        end
    end
    g_server:broadcastEvent(SoilValueMapChecksumEvent.new(sfChecksumsFromCache(vm)))
    SoilLogger.info("Server: value map round %d: %d patch chunk(s), checksums from the row cache%s",
        round.number, #round.chunks, round.audit and " (audit round, every row refreshed)" or "")
    return true
end

--- The 5-minute timer's entry (SoilFertilityManager:update): start a sync round.
function SoilNetworkEvents_BroadcastValueMapChecksums()
    if g_server == nil then return end
    local vm = sfGetValueMaps()
    if not vm then return end
    if sfSyncRound ~= nil then return end
    sfSyncRoundCount = sfSyncRoundCount + 1
    local round = { number = sfSyncRoundCount, audit = (sfSyncRoundCount % SF_SYNC_AUDIT_EVERY == 0),
                    phase = "refresh", layers = {}, cursor = 1, chunks = {}, index = 1, timer = 0 }
    -- The dirty sets are taken now: a write that lands during the round goes to the next.
    for layerIdx, def in ipairs(SoilValueMaps.LAYER_DEFS) do
        if def.serverOnly ~= true then
            round.layers[#round.layers + 1] = { layerIdx = layerIdx, key = def.key, dirty = vm:takeSyncDirtyRows(def.key) }
        end
    end
    sfSyncRound = round
    if g_currentMission == nil or g_currentMission.addUpdateable == nil then
        while not sfRoundStep(round, vm, SF_SYNC_CHUNK_DELAY) do end
        sfSyncRound = nil
        return
    end
    round.update = function(dsp, dt)
        local vmNow = sfGetValueMaps()
        if vmNow == nil or g_server == nil or sfRoundStep(dsp, vmNow, dt) then
            sfSyncRound = nil
            g_currentMission:removeUpdateable(dsp)
        end
    end
    g_currentMission:addUpdateable(round)
end

-- ==========================================================================
-- [SF-22] SoilScoutingMaskSyncEvent (server -> client): farm-private delivery of
-- the walked mask. Mode FULL (0) replaces one farm's slice atomically across a
-- contiguous chunk sequence; mode DELTA (1) adds a handful of freshly walked
-- cells (always chunk 1 of 1). The server sends a farm's bytes ONLY to that
-- farm's own clients, so another farm never receives an entry.
--
-- CLIENT-APPLY ONLY: the run() guard is `g_server ~= nil` (NOT the weaker
-- `not g_client` used by SoilFullSyncEvent). A listen host has g_client, and
-- Connection:sendEvent runs a local-stream event in-process; applying a display
-- payload on the host would clobber its own authoritative mask.
-- ==========================================================================
SoilScoutingMaskSyncEvent = SoilScoutingMaskSyncEvent or {}
SoilScoutingMaskSyncEvent_mt = Class(SoilScoutingMaskSyncEvent, Event)

InitEventClass(SoilScoutingMaskSyncEvent, "SoilScoutingMaskSyncEvent")

SoilScoutingMaskSyncEvent.SCHEMA      = 1
SoilScoutingMaskSyncEvent.MODE_FULL   = 0
SoilScoutingMaskSyncEvent.MODE_DELTA  = 1
SoilScoutingMaskSyncEvent.MAX_ENTRIES = 32

function SoilScoutingMaskSyncEvent.emptyNew()
    return Event.new(SoilScoutingMaskSyncEvent_mt)
end

local function sfNewMaskSync(mode, farmId, chunkIndex, chunkCount, entries)
    local self = SoilScoutingMaskSyncEvent.emptyNew()
    self.mode       = mode
    self.farmId     = farmId
    self.chunkIndex = chunkIndex or 1
    self.chunkCount = chunkCount or 1
    self.entries    = entries or {}
    return self
end

--- One FULL chunk (chunkIndex of chunkCount) of farmId's mask.
function SoilScoutingMaskSyncEvent.newFull(farmId, chunkIndex, chunkCount, entries)
    return sfNewMaskSync(SoilScoutingMaskSyncEvent.MODE_FULL, farmId, chunkIndex, chunkCount, entries)
end

--- One independently applicable DELTA (always chunk 1 of 1) of farmId's mask.
function SoilScoutingMaskSyncEvent.newDelta(farmId, entries)
    return sfNewMaskSync(SoilScoutingMaskSyncEvent.MODE_DELTA, farmId, 1, 1, entries)
end

function SoilScoutingMaskSyncEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, SoilScoutingMaskSyncEvent.SCHEMA)
    streamWriteUInt8(streamId, self.mode or 0)
    streamWriteUIntN(streamId, self.farmId or 0, FarmManager.FARM_ID_SEND_NUM_BITS)
    streamWriteUInt16(streamId, self.chunkIndex or 1)
    streamWriteUInt16(streamId, self.chunkCount or 1)
    local n = math.min(#self.entries, SoilScoutingMaskSyncEvent.MAX_ENTRIES)
    streamWriteUInt16(streamId, n)
    for i = 1, n do
        local e = self.entries[i]
        streamWriteInt32(streamId, e.fieldId or 0)
        streamWriteString(streamId, e.cellKey or "")
        streamWriteInt32(streamId, e.day or 0)
        streamWriteFloat32(streamId, e.truth or 0)
        streamWriteFloat32(streamId, e.x or 0)
        streamWriteFloat32(streamId, e.z or 0)
        streamWriteInt32(streamId, e.gen or 0)
    end
end

function SoilScoutingMaskSyncEvent:readStream(streamId, connection)
    if not sfAppliesOnClient(connection) then self.refused = "WRONG_SIDE" return end
    self.schema     = streamReadUInt8(streamId)
    self.mode       = streamReadUInt8(streamId)
    self.farmId     = streamReadUIntN(streamId, FarmManager.FARM_ID_SEND_NUM_BITS)
    self.chunkIndex = streamReadUInt16(streamId)
    self.chunkCount = streamReadUInt16(streamId)
    local n = streamReadUInt16(streamId)
    self.entries = {}
    if not sfCountWithinBound(n, SoilScoutingMaskSyncEvent.MAX_ENTRIES) then self.refused = "ENTRY_COUNT" return end
    for i = 1, n do
        local e = {}
        e.fieldId = streamReadInt32(streamId)
        e.cellKey = streamReadString(streamId)
        e.day     = streamReadInt32(streamId)
        e.truth   = streamReadFloat32(streamId)
        e.x       = streamReadFloat32(streamId)
        e.z       = streamReadFloat32(streamId)
        e.gen     = streamReadInt32(streamId)
        self.entries[i] = e
    end
    self:run(connection)
end

function SoilScoutingMaskSyncEvent:run(connection)
    -- CLIENT-APPLY ONLY. The listen host is g_server ~= nil and must never
    -- overwrite its own authoritative mask with a display payload.
    if g_server ~= nil then return end
    local scouting = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
        and g_SoilFertilityManager.soilSystem.spatialScouting
    if scouting == nil or SoilScoutingBridge == nil or SoilScoutingBridge.applyMaskEvent == nil then return end
    local localFarmId = g_localPlayer and g_localPlayer.farmId
    SoilScoutingBridge.applyMaskEvent(scouting, localFarmId, {
        schema     = self.schema,
        mode       = self.mode,
        farmId     = self.farmId,
        chunkIndex = self.chunkIndex,
        chunkCount = self.chunkCount,
        entries    = self.entries,
    })
end

-- ==========================================================================
-- [SF-22] SoilScoutingMaskRequestEvent (client -> server): "send me a fresh FULL
-- of my current farm's mask". No payload, no selector: the server resolves the
-- requesting connection's user and ordinary farm and replies with one contiguous
-- FULL. Spectator / guided-tour / invalid / unresolved receives no mask. Sent on
-- a farm switch; the join case piggybacks on SoilRequestFullSyncEvent:run.
-- ==========================================================================
SoilScoutingMaskRequestEvent = SoilScoutingMaskRequestEvent or {}
SoilScoutingMaskRequestEvent_mt = Class(SoilScoutingMaskRequestEvent, Event)

InitEventClass(SoilScoutingMaskRequestEvent, "SoilScoutingMaskRequestEvent")

function SoilScoutingMaskRequestEvent.emptyNew()
    return Event.new(SoilScoutingMaskRequestEvent_mt)
end

function SoilScoutingMaskRequestEvent.new()
    return SoilScoutingMaskRequestEvent.emptyNew()
end

function SoilScoutingMaskRequestEvent:readStream(streamId, connection)
    self:run(connection)
end

function SoilScoutingMaskRequestEvent:writeStream(streamId, connection)
    -- no payload: the server resolves the farm from the connection, never the wire
end

function SoilScoutingMaskRequestEvent:run(connection)
    -- SERVER ONLY: resolve the requester's ordinary farm and reply with a FULL.
    if g_server == nil or connection == nil then return end
    SoilNetworkEvents_SendScoutingMaskFull(connection)
end

--- Server helper: resolve a connection's ordinary farm and send its walked-mask
--- FULL. No-op for a non-ordinary or unresolved farm. Shared by the join
--- piggyback (SoilRequestFullSyncEvent:run) and the farm-switch request event.
---@param connection table
function SoilNetworkEvents_SendScoutingMaskFull(connection)
    if g_server == nil or connection == nil then return end
    local scouting = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
        and g_SoilFertilityManager.soilSystem.spatialScouting
    if scouting == nil or SoilScoutingBridge == nil or SoilScoutingBridge.sendFarmFull == nil then return end

    local userManager = g_currentMission and g_currentMission.userManager
    local user = userManager and userManager:getUserByConnection(connection)
    if user == nil then return end

    local farmId = nil
    if g_farmManager and type(g_farmManager.getFarmByUserId) == "function" then
        local farm = g_farmManager:getFarmByUserId(user:getId())
        farmId = farm and farm.farmId
    end
    if farmId == nil then farmId = user.farmId end

    if not (SpatialScouting and SpatialScouting.isOrdinaryFarmId
            and SpatialScouting.isOrdinaryFarmId(farmId)) then
        return
    end
    SoilScoutingBridge.sendFarmFull(scouting, connection, farmId)
end

SoilLogger.info("Network events system loaded")
