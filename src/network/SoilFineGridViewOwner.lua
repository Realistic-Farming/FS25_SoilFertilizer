-- Owns the native event and runtime leases around SoilFineGridViewSync.
-- The view remains dormant until an existing client display requests a window;
-- no gameplay writer or map widget is installed here.
SoilFineGridViewOwner = SoilFineGridViewOwner or {}
local Owner = SoilFineGridViewOwner
local View = SoilFineGridViewSync
local MAX_WINDOW = 2048
local serverSessions = setmetatable({}, { __mode = "k" })
local clientViews = {}
local clientEpochs = {}
local clientHolds = {}
local clientRequest
local nextServerEpoch = 0
Owner.MAX_WINDOW = MAX_WINDOW

local function integer(n, low, high)
    return type(n) == "number" and n == n and n % 1 == 0 and n >= low and n <= high
end

local function currentLink(players, connection, player, farm)
    if type(players) ~= "table" or type(players.getPlayerByConnection) ~= "function" then return false end
    local ok, found = pcall(players.getPlayerByConnection, players, connection)
    local links = rawget(players, "playersByConnection")
    return ok and found == player and type(links) == "table" and rawget(links, connection) == player
        and player.farmId == farm and connection.isConnected ~= false
end

local function send(connection, kind, packet)
    if type(connection) ~= "table" or type(connection.sendEvent) ~= "function" then return false end
    local ok, result = pcall(connection.sendEvent, connection, SoilFineGridViewFrameEvent.new(kind, packet))
    return ok and result ~= false
end

local function bucket(root, key)
    local row = root[key]
    if row == nil then row = {}; root[key] = row end
    return row
end

local function cellKey(gx, gz)
    return tostring(gx) .. ":" .. tostring(gz)
end

local function holdClientField(field, connection, mission, farm, epoch)
    local old = clientHolds[field]
    if old == nil or old.connection ~= connection or old.mission ~= mission or old.farm ~= farm
        or (epoch or 0) > (old.epoch or 0) then
        clientHolds[field] = { connection = connection, mission = mission, farm = farm, epoch = epoch or 0 }
    end
end

local function windowKey(field, cells)
    local parts = { tostring(field) }
    for i, cell in ipairs(cells) do
        parts[#parts + 1] = tostring(cell.gx)
        parts[#parts + 1] = tostring(cell.gz)
    end
    return table.concat(parts, ",")
end

local function serverContext(connection, field)
    local server, mission, manager = g_server, g_currentMission, g_SoilFertilityManager
    local soil = manager and manager.soilSystem
    local players = mission and mission.playerSystem
    if server == nil or mission == nil or type(connection) ~= "table" or connection.isConnected == false
        or type(manager) ~= "table" or type(soil) ~= "table" or type(players) ~= "table"
        or type(players.getPlayerByConnection) ~= "function"
        or type(field) ~= "number" or field % 1 ~= 0 or field <= 0 then return nil end
    local land, mapping = g_farmlandManager, g_farmlandManager and g_farmlandManager.farmlandMapping
    if type(land) ~= "table" or type(mapping) ~= "table" then return nil end
    local farm = rawget(mapping, field)
    if type(farm) ~= "number" or farm < 1 then return nil end
    local ok, player = pcall(players.getPlayerByConnection, players, connection)
    local links = rawget(players, "playersByConnection")
    if not ok or type(player) ~= "table" or player.farmId ~= farm or type(links) ~= "table"
        or rawget(links, connection) ~= player then return nil end
    return { server = server, mission = mission, manager = manager, soil = soil, players = players, connection = connection,
        links = links, player = player, land = land, mapping = mapping, farm = farm, field = field }
end

local function exactServer(c)
    return c ~= nil and g_server == c.server and g_currentMission == c.mission
        and g_SoilFertilityManager == c.manager and c.manager.soilSystem == c.soil
        and c.mission.playerSystem == c.players and rawget(c.players, "playersByConnection") == c.links
        and g_farmlandManager == c.land and c.land.farmlandMapping == c.mapping
        and rawget(c.mapping, c.field) == c.farm
        and currentLink(c.players, c.connection, c.player, c.farm)
end

local function nextEpoch()
    if nextServerEpoch >= 2147483647 then return nil end
    nextServerEpoch = nextServerEpoch + 1
    return nextServerEpoch
end

local function retireOne(connection, fields, field, row)
    row.lease.active = false
    fields[field] = nil
    local c, epoch = row.context, nextEpoch()
    if epoch ~= nil and g_server == c.server and g_currentMission == c.mission
        and c.mission.playerSystem == c.players and rawget(c.players, "playersByConnection") == c.links
        and currentLink(c.players, connection, c.player, c.farm) then
        local ok, result = pcall(connection.sendEvent, connection, SoilFineGridViewRevokeEvent.new(c.farm, field, epoch))
        if not ok or result == false then row.sendUnknown = true end
    end
end

local function retireExact(connection, field, row)
    local fields = serverSessions[connection]
    if fields ~= nil and fields[field] == row then retireOne(connection, fields, field, row) end
end

function Owner.beginWindow(connection, field, cells)
    local c = serverContext(connection, field)
    if c == nil or type(cells) ~= "table" then return false, "SCOPE_UNAVAILABLE" end
    local registry, grid, save = c.soil.fineGridRegistry, SoilFineGrid, SoilFineGridSave
    if type(registry) ~= "table" or type(grid) ~= "table" or type(save) ~= "table"
        or type(save.pinDisplayWindow) ~= "function" then return false, "STORE_UNAVAILABLE" end
    local count = 0
    for i, cell in pairs(cells) do
        if not integer(i, 1, MAX_WINDOW) or type(cell) ~= "table"
            or not grid.onGrid(registry.geom, cell.gx, cell.gz) then return false, "WINDOW_INVALID" end
        count = count + 1
    end
    if count == 0 or count > MAX_WINDOW then return false, "WINDOW_INVALID" end
    for i = 1, count do if cells[i] == nil then return false, "WINDOW_INVALID" end end

    -- Viewport cell centres can straddle the selected field edge. Keep only
    -- cells whose current shared membership names this field; absent and
    -- foreign cells remain unknown to the client instead of invalidating a
    -- whole visible window or exposing a neighbour.
    local memberCells, seenCells = {}, {}
    local membershipStore = registry.stores[registry.layers[1]]
    for i = 1, count do
        local cell = cells[i]
        local key = cellKey(cell.gx, cell.gz)
        if not seenCells[key] then
            seenCells[key] = true
            if grid.membershipOf(membershipStore, cell.gx, cell.gz) == field then
                memberCells[#memberCells + 1] = cell
            end
        end
    end

    local rowsForConnection = bucket(serverSessions, connection)
    -- One subscribed map window per connection keeps memory and per-frame
    -- delivery bounded. Replacing it retires the old view before the new one.
    for oldField, old in pairs(rowsForConnection) do retireOne(connection, rowsForConnection, oldField, old) end
    if #memberCells == 0 then return false, "WINDOW_EMPTY" end
    cells = memberCells
    local epoch = nextEpoch()
    if epoch == nil then return false, "EPOCH_EXHAUSTED" end
    local lease = { connection = connection, farm = c.farm, field = field, epoch = epoch,
        revision = epoch, active = true }
    local function exactLease()
        return exactServer(c) and c.soil.fineGridRegistry == registry and SoilFineGrid == grid
            and SoilFineGridSave == save and lease.active == true and lease.epoch == epoch
            and lease.revision == epoch
    end
    lease.allows = function(bound, targetField, gx, gz)
        return bound == lease and exactLease() and targetField == field
            and grid.membershipOf(registry.stores[registry.layers[1]], gx, gz) == field
    end
    if not exactLease() then lease.active = false; return false, "SCOPE_CHANGED" end
    local scope, project, current, exact = save.pinDisplayWindow(c.mission, c.soil, lease)
    if scope == nil or type(project) ~= "function" then lease.active = false; return false, "WINDOW_UNAVAILABLE" end
    local watermark = 0
    local transfer = epoch
    local delivery = View.prepareDelivery(c.mission, c.soil, lease, cells, transfer, watermark,
        function(link, kind, packet)
            if not exactLease() or link ~= connection then return false end
            return send(connection, kind, packet)
        end)
    if type(delivery) ~= "function" or not exactLease() or not current() or not exact() then
        lease.active = false
        return false, "WINDOW_UNAVAILABLE"
    end
    local cellSet = {}
    for _, cell in ipairs(cells) do cellSet[cellKey(cell.gx, cell.gz)] = true end
    rowsForConnection[field] = { context = c, lease = lease, registry = registry, scope = scope,
        transfer = transfer, sequence = watermark, delivery = delivery, ready = false,
        current = current, exact = exact, project = project, cellSet = cellSet, pendingCells = {} }
    return true, "PENDING"
end

function Owner.endWindow(connection, field)
    local c = serverContext(connection, field)
    if c == nil then return false end
    local fields = serverSessions[connection]
    local row = fields and fields[field]
    if row == nil or row.context.soil ~= c.soil then return false end
    retireOne(connection, fields, field, row)
    return true
end

function Owner.update()
    if g_server == nil then
        local connection = type(g_client) == "table" and rawget(g_client, "serverConnection")
        local player, land, manager = g_localPlayer, g_farmlandManager, g_SoilFertilityManager
        for field, row in pairs(clientViews) do
            if row.session.mission ~= g_currentMission or row.session.connection ~= connection
                or row.session.manager ~= manager
                or row.session.soil ~= (type(manager) == "table" and manager.soilSystem)
                or type(player) ~= "table" or player.farmId ~= row.session.farm
                or type(land) ~= "table" or type(land.farmlandMapping) ~= "table"
                or rawget(land.farmlandMapping, field) ~= row.session.farm then
                holdClientField(field, row.session.connection, row.session.mission, row.session.farm,
                    row.session.epoch)
                row.session.active = false
                row.view:close()
                clientViews[field] = nil
            end
        end
        return
    end
    local retire = {}
    for connection, fields in pairs(serverSessions) do
        for field, row in pairs(fields) do
            if not row.lease.active or not exactServer(row.context) or row.context.soil.fineGridRegistry ~= row.registry
                or not row.current() or not row.exact() then
                retire[#retire + 1] = { connection = connection, fields = fields, field = field, row = row }
            elseif not row.ready then
                local ok, state = row.delivery()
                if not ok then retire[#retire + 1] = { connection = connection, fields = fields, field = field, row = row }
                elseif state == "COMPLETE" then row.ready = true end
            end
            if row.ready and row.pendingCells ~= nil and next(row.pendingCells) ~= nil
                and row.lease.active and exactServer(row.context) and row.current() and row.exact()
                and row.context.soil.fineGridRegistry == row.registry then
                local changes, keys = {}, {}
                for key, cell in pairs(row.pendingCells) do
                    changes[#changes + 1] = { gx = cell.gx, gz = cell.gz }
                    keys[#keys + 1] = key
                    if #changes >= 64 then break end
                end
                if #changes > 0 then
                    local ok = Owner.publishDelta(connection, field, changes)
                    if ok then
                        for _, key in ipairs(keys) do row.pendingCells[key] = nil end
                    else
                        retireExact(connection, field, row)
                    end
                end
            end
        end
    end
    for _, item in ipairs(retire) do
        if item.fields[item.field] == item.row then
            retireOne(item.connection, item.fields, item.field, item.row)
        end
    end
end

function Owner.publishDelta(connection, field, changes)
    local fields = serverSessions[connection]
    local row = fields and fields[field]
    if row == nil or not row.ready or not row.lease.active or not exactServer(row.context)
        or row.context.soil.fineGridRegistry ~= row.registry or not row.current() or not row.exact()
        or type(changes) ~= "table" then return false, "VIEW_HELD" end
    local coords, count = {}, 0
    for i, change in pairs(changes) do
        if not integer(i, 1, 64) or type(change) ~= "table" then return false, "DELTA_INVALID" end
        if not integer(change.gx, 0, row.registry.geom.dim - 1)
            or not integer(change.gz, 0, row.registry.geom.dim - 1)
            or change.remove ~= nil and change.remove ~= true then return false, "DELTA_INVALID" end
        coords[i] = { gx = change.gx, gz = change.gz, remove = change.remove }
        count = count + 1
    end
    if count == 0 then return false, "DELTA_INVALID" end
    for i = 1, count do if coords[i] == nil then return false, "DELTA_INVALID" end end
    local nextSequence = row.sequence + 1
    if nextSequence > 2147483647 then retireExact(connection, field, row); return false, "SEQUENCE_EXHAUSTED" end
    for _, change in ipairs(coords) do
        if not row.lease.allows(row.lease, field, change.gx, change.gz) then
            return false, "DELTA_UNAUTHORIZED"
        end
    end
    local projected, rows = pcall(row.project, (function()
        local cells = {}
        for i, cell in ipairs(coords) do cells[i] = { gx = cell.gx, gz = cell.gz } end
        return cells
    end)())
    if not projected or type(rows) ~= "table" or #rows ~= count then
        retireExact(connection, field, row)
        return false, "DELTA_UNVERIFIED"
    end
    for i, source in ipairs(coords) do
        if rows[i].gx ~= source.gx or rows[i].gz ~= source.gz then
            retireExact(connection, field, row)
            return false, "DELTA_UNVERIFIED"
        end
        if source.remove == true then rows[i] = { gx = source.gx, gz = source.gz, remove = true } end
    end
    local packet = View.deltaFrame(row.scope, row.transfer, nextSequence, rows)
    if packet == nil or not row.current() or not row.exact() or not exactServer(row.context) then
        retireExact(connection, field, row)
        return false, "VIEW_HELD"
    end
    if not send(connection, "delta", packet) then
        retireExact(connection, field, row)
        return false, "DELTA_SEND_UNKNOWN"
    end
    row.sequence = nextSequence
    return true
end

-- Called only after a live store mutation has returned success, or after a
-- complete applyBatch publication. Membership edits invalidate the pinned
-- registry scope, so close every view on it; value edits produce ordered
-- deltas only for cells in each recipient's already-authorized window.
function Owner.onFineGridMutation(registry, operations)
    if g_server == nil or type(registry) ~= "table" or type(operations) ~= "table" then return false end
    local membershipChanged = false
    for _, operation in ipairs(operations) do
        if type(operation) == "table" and operation.kind == "membership" then
            membershipChanged = true
            break
        end
    end
    if membershipChanged then
        local retire = {}
        for connection, fields in pairs(serverSessions) do
            for field, row in pairs(fields) do
                if row.registry == registry then retire[#retire + 1] = { connection = connection, field = field, row = row } end
            end
        end
        for _, item in ipairs(retire) do
            local fields = serverSessions[item.connection]
            if fields and fields[item.field] == item.row then
                retireOne(item.connection, fields, item.field, item.row)
            end
        end
        return true
    end

    local recipients = {}
    for connection, fields in pairs(serverSessions) do
        for field, row in pairs(fields) do
            if row.registry == registry and row.ready and row.lease.active then
                local unique, coords, n = {}, {}, 0
                for _, operation in ipairs(operations) do
                    if type(operation) == "table" and operation.kind == "value"
                        and operation.fieldId == field and integer(operation.gx, 0, registry.geom.dim - 1)
                        and integer(operation.gz, 0, registry.geom.dim - 1)
                        and row.cellSet[cellKey(operation.gx, operation.gz)] then
                        local key = cellKey(operation.gx, operation.gz)
                        if not unique[key] then
                            n = n + 1
                            unique[key] = true
                            coords[n] = { gx = operation.gx, gz = operation.gz }
                        end
                    end
                end
                if n > 0 then recipients[#recipients + 1] = { connection = connection, field = field, row = row, coords = coords } end
            elseif row.registry == registry and row.lease.active then
                for _, operation in ipairs(operations) do
                    if type(operation) == "table" and operation.kind == "value"
                        and operation.fieldId == field and integer(operation.gx, 0, registry.geom.dim - 1)
                        and integer(operation.gz, 0, registry.geom.dim - 1)
                        and row.cellSet[cellKey(operation.gx, operation.gz)] then
                        local key = cellKey(operation.gx, operation.gz)
                        row.pendingCells[key] = { gx = operation.gx, gz = operation.gz }
                    end
                end
            end
        end
    end
    for _, recipient in ipairs(recipients) do
        local fields, row = serverSessions[recipient.connection], recipient.row
        if fields and fields[recipient.field] == row then
            for first = 1, #recipient.coords, 64 do
                local changes = {}
                for i = first, math.min(first + 63, #recipient.coords) do changes[#changes + 1] = recipient.coords[i] end
                local ok = Owner.publishDelta(recipient.connection, recipient.field, changes)
                if not ok then retireExact(recipient.connection, recipient.field, row); break end
            end
        end
    end
    return true
end

function Owner.revokeServerField(soil, field)
    for connection, fields in pairs(serverSessions) do
        local row = fields[field]
        if row ~= nil and row.context.soil == soil then
            retireOne(connection, fields, field, row)
        end
    end
end

local function validClientScope(connection, packet)
    local client, mission, player, manager = g_client, g_currentMission, g_localPlayer, g_SoilFertilityManager
    local land, mapping = g_farmlandManager, g_farmlandManager and g_farmlandManager.farmlandMapping
    return g_server == nil and type(client) == "table" and rawget(client, "serverConnection") == connection
        and type(connection) == "table" and connection.isConnected ~= false and type(player) == "table"
        and type(manager) == "table" and type(manager.soilSystem) == "table"
        and type(packet) == "table" and player.farmId == packet.farm
        and type(mapping) == "table" and rawget(mapping, packet.field) == packet.farm
        and mission ~= nil
end

function Owner.receiveFrame(connection, kind, packet)
    if not validClientScope(connection, packet) then return false, "CLIENT_SCOPE" end
    local field, epochs, views = packet.field, clientEpochs, clientViews
    local floor = epochs[field] or 0
    local receiver = views[field]
    if kind == "begin" then
        if packet.epoch <= floor then return false, "STALE_EPOCH" end
        if receiver ~= nil then
            holdClientField(field, receiver.session.connection, receiver.session.mission,
                receiver.session.farm, receiver.session.epoch)
            receiver.session.active = false
            receiver.view:close()
        end
        local session = { mission = g_currentMission, connection = connection, epoch = packet.epoch,
            manager = g_SoilFertilityManager, soil = g_SoilFertilityManager.soilSystem,
            farm = packet.farm, field = field,
            discovery = packet.discovery, active = true }
        local scope = { epoch = packet.epoch, farm = packet.farm, field = field,
            generation = packet.generation, permission = packet.permission, membership = packet.membership,
            discovery = packet.discovery, dim = packet.dim, geometry = packet.geometry }
        local bound = View.bindReceiver(scope, session)
        if bound == nil then return false, "CLIENT_BIND" end
        clientEpochs[field] = packet.epoch
        local key = clientRequest and clientRequest.connection == connection
            and clientRequest.field == field and clientRequest.mission == g_currentMission
            and clientRequest.key or nil
        clientViews[field] = { session = session, view = bound, transfer = packet.transfer, scope = scope,
            requestKey = key, complete = false }
        receiver = clientViews[field]
    end
    if receiver == nil or receiver.transfer ~= packet.transfer or receiver.session.connection ~= connection then
        return false, "NO_VIEW"
    end
    local ok, why = receiver.view:accept(kind, packet, connection)
    if ok and kind == "finish" then
        receiver.complete = true
        local hold = clientHolds[field]
        local request = clientRequest
        if hold ~= nil and receiver.requestKey ~= nil and request ~= nil
            and request.connection == connection and request.mission == g_currentMission
            and request.field == field and request.key == receiver.requestKey
            and packet.epoch > (hold.epoch or 0)
            and validClientScope(connection, packet) then
            clientHolds[field] = nil
        end
    end
    return ok, why
end

function Owner.receiveRevoke(connection, farm, field, epoch)
    if g_server ~= nil or type(g_client) ~= "table" or rawget(g_client, "serverConnection") ~= connection
        or not integer(farm, 1, 255) or not integer(field, 1, 2147483647)
        or not integer(epoch, 1, 2147483647) then return false end
    if epoch <= (clientEpochs[field] or 0) then return false end
    clientEpochs[field] = epoch
    holdClientField(field, connection, g_currentMission, farm, epoch)
    local row = clientViews[field]
    if row ~= nil then row.session.active = false; row.view:close(); clientViews[field] = nil end
    if clientRequest ~= nil and clientRequest.field == field then
        if clientRequest.replacing then clientRequest.replacing = false else clientRequest = nil end
    end
    return true
end

function Owner.sample(field, gx, gz)
    local client, connection, player = g_client, type(g_client) == "table" and rawget(g_client, "serverConnection"), g_localPlayer
    local land, manager = g_farmlandManager, g_SoilFertilityManager
    if type(client) ~= "table" or g_server ~= nil or type(player) ~= "table" or connection == nil
        or type(land) ~= "table" or type(land.farmlandMapping) ~= "table"
        or rawget(land.farmlandMapping, field) ~= player.farmId then return nil, "UNAUTHORIZED" end
    local row = clientViews[field]
    local hold = clientHolds[field]
    if hold ~= nil then
        if hold.connection == connection and hold.mission == g_currentMission and hold.farm == player.farmId then
            return nil, "VIEW_HELD"
        end
        -- A hold is never cleared merely because the local link or farm changed.
        -- A complete authorized snapshot on the current scope clears it below.
        return nil, "VIEW_HELD"
    end
    if row == nil or row.session.connection ~= connection or row.session.farm ~= player.farmId
        or row.session.manager ~= manager or type(manager) ~= "table"
        or row.session.soil ~= manager.soilSystem then return nil, "UNKNOWN" end
    return row.view:sample(gx, gz)
end

function Owner.clearClient()
    for field, row in pairs(clientViews) do row.session.active = false; row.view:close(); clientViews[field] = nil end
    clientRequest = nil
    clientHolds = {}
end

function Owner.requestWindow(field, cells)
    local client = g_client
    local connection = type(client) == "table" and rawget(client, "serverConnection")
    if connection == nil or type(connection.sendEvent) ~= "function" or not integer(field, 1, 2147483647) then return false end
    local key
    if cells ~= nil then
        if type(cells) ~= "table" or #cells < 1 or #cells > MAX_WINDOW then return false end
        key = windowKey(field, cells)
        local row = clientViews[field]
        if row ~= nil and row.session.connection == connection and row.requestKey == key and row.complete then
            return true, "CURRENT"
        end
        local now = g_currentMission and g_currentMission.time or 0
        if clientRequest ~= nil and clientRequest.connection == connection and clientRequest.mission == g_currentMission
            and clientRequest.field == field and clientRequest.key == key and now - clientRequest.at < 5000 then
            return true, "PENDING"
        end
    end
    if cells == nil then
        local row = clientViews[field]
        if row == nil and (clientRequest == nil or clientRequest.field ~= field) then return true end
    end
    local replacing = clientViews[field] ~= nil or clientRequest ~= nil and clientRequest.field == field
    local prior = clientViews[field]
    local existingHold = clientHolds[field]
    local request = { connection = connection, mission = g_currentMission, field = field, key = key,
        at = g_currentMission and g_currentMission.time or 0, replacing = replacing }
    clientRequest = request
    if replacing or existingHold ~= nil then
        -- A reconnect may satisfy an old unresolved hold only with a complete
        -- snapshot on the new live link. Rebind the hold to that request while
        -- keeping it closed to reads until the snapshot finishes.
        holdClientField(field, connection, g_currentMission,
            g_localPlayer and g_localPlayer.farmId,
            math.max(prior and prior.session.epoch or 0, existingHold and existingHold.epoch or 0,
                clientEpochs[field] or 0))
    end
    local ok, result = pcall(connection.sendEvent, connection, SoilFineGridViewRequestEvent.new(field, cells))
    if not ok or result == false then return false end
    if cells == nil then
        local row = clientViews[field]
        if row ~= nil then row.session.active = false; row.view:close(); clientViews[field] = nil end
        clientRequest = nil
    else
        -- The request was recorded before sendEvent because native dispatch can
        -- synchronously re-enter the receiver.
    end
    return true
end

-- Native request event: the client supplies only a bounded display window.
SoilFineGridViewRequestEvent = SoilFineGridViewRequestEvent or {}
SoilFineGridViewRequestEvent_mt = Class(SoilFineGridViewRequestEvent, Event)
InitEventClass(SoilFineGridViewRequestEvent, "SoilFineGridViewRequestEvent")
function SoilFineGridViewRequestEvent.emptyNew() return Event.new(SoilFineGridViewRequestEvent_mt) end
function SoilFineGridViewRequestEvent.new(field, cells)
    local e = SoilFineGridViewRequestEvent.emptyNew(); e.field, e.cells = field, cells; return e
end
function SoilFineGridViewRequestEvent:writeStream(id)
    if not integer(self.field, 1, 2147483647) then return false end
    if self.cells == nil then streamWriteInt32(id, self.field); streamWriteUInt16(id, 0); return true end
    if type(self.cells) ~= "table" or #self.cells < 1 or #self.cells > MAX_WINDOW then return false end
    for _, cell in ipairs(self.cells) do
        if type(cell) ~= "table" or not integer(cell.gx, 0, 8191) or not integer(cell.gz, 0, 8191) then return false end
    end
    streamWriteInt32(id, self.field); streamWriteUInt16(id, #self.cells)
    for _, cell in ipairs(self.cells) do
        streamWriteUInt16(id, cell.gx); streamWriteUInt16(id, cell.gz)
    end
    return true
end
function SoilFineGridViewRequestEvent:readStream(id, connection)
    self.field = streamReadInt32(id)
    local n = streamReadUInt16(id)
    local valid, cells = n <= MAX_WINDOW, {}
    for i = 1, n do
        local cell = { gx = streamReadUInt16(id), gz = streamReadUInt16(id) }
        if i <= MAX_WINDOW then cells[i] = cell end
    end
    self.cells = cells
    if valid then
        if n == 0 then Owner.endWindow(connection, self.field)
        else Owner.beginWindow(connection, self.field, cells) end
    end
end
function SoilFineGridViewRequestEvent:run(connection)
    if g_server ~= nil then
        if type(self.cells) == "table" and #self.cells > 0 then Owner.beginWindow(connection, self.field, self.cells)
        else Owner.endWindow(connection, self.field) end
    end
end

SoilFineGridViewFrameEvent = SoilFineGridViewFrameEvent or {}
SoilFineGridViewFrameEvent_mt = Class(SoilFineGridViewFrameEvent, Event)
InitEventClass(SoilFineGridViewFrameEvent, "SoilFineGridViewFrameEvent")
function SoilFineGridViewFrameEvent.emptyNew() return Event.new(SoilFineGridViewFrameEvent_mt) end
function SoilFineGridViewFrameEvent.new(kind, packet)
    local e = SoilFineGridViewFrameEvent.emptyNew(); e.kind, e.packet = kind, packet; return e
end
function SoilFineGridViewFrameEvent:writeStream(id)
    return View.writeFrame(id, self.kind, self.packet)
end
function SoilFineGridViewFrameEvent:readStream(id, connection)
    local kind, packet = View.readFrame(id)
    if kind ~= nil then Owner.receiveFrame(connection, kind, packet) end
end
function SoilFineGridViewFrameEvent:run(connection)
    if g_server == nil then Owner.receiveFrame(connection, self.kind, self.packet) end
end

SoilFineGridViewRevokeEvent = SoilFineGridViewRevokeEvent or {}
SoilFineGridViewRevokeEvent_mt = Class(SoilFineGridViewRevokeEvent, Event)
InitEventClass(SoilFineGridViewRevokeEvent, "SoilFineGridViewRevokeEvent")
function SoilFineGridViewRevokeEvent.emptyNew() return Event.new(SoilFineGridViewRevokeEvent_mt) end
function SoilFineGridViewRevokeEvent.new(farm, field, epoch)
    local e = SoilFineGridViewRevokeEvent.emptyNew(); e.farm, e.field, e.epoch = farm, field, epoch; return e
end
function SoilFineGridViewRevokeEvent:writeStream(id)
    streamWriteUInt8(id, self.farm); streamWriteInt32(id, self.field); streamWriteInt32(id, self.epoch); return true
end
function SoilFineGridViewRevokeEvent:readStream(id, connection)
    self.farm, self.field, self.epoch = streamReadUInt8(id), streamReadInt32(id), streamReadInt32(id)
    self:run(connection)
end
function SoilFineGridViewRevokeEvent:run(connection)
    if g_server == nil then Owner.receiveRevoke(connection, self.farm, self.field, self.epoch) end
end

function Owner.onOwnershipChanged(soil, field)
    if g_server ~= nil and type(soil) == "table" and integer(field, 1, 2147483647) then
        Owner.revokeServerField(soil, field)
    end
end
