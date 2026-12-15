-- Receive a bounded display window after an authenticated server subscription.
-- This module owns no server store, connection or gameplay authority.
SoilFineGridViewSync = {}
local View = SoilFineGridViewSync
local SCHEMA = 4
local ROWS_PER_CHUNK, MAX_CHUNKS, MAX_BUFFERED_DELTAS = 64, 32, 16
View.SCHEMA, View.ROWS_PER_CHUNK = SCHEMA, ROWS_PER_CHUNK
View.MAX_CHUNKS, View.MAX_BUFFERED_DELTAS = MAX_CHUNKS, MAX_BUFFERED_DELTAS
local MAX_ROWS = ROWS_PER_CHUNK * MAX_CHUNKS
local MAX_SEQUENCE = 2147483647

local ranges = { N = { 0, 100 }, P = { 0, 100 }, K = { 0, 100 }, pH = { 5, 7.5 } }
local function integer(value, lower, upper)
    return type(value) == "number" and value >= lower and value <= upper and value % 1 == 0
end

local function readRows(rows, dim, allowRemoval, limit)
    if type(rows) ~= "table" then return nil end
    local count, changes = 0, {}
    for i, row in pairs(rows) do
        if not integer(i, 1, limit) or type(row) ~= "table"
            or not integer(row.gx, 0, dim - 1) or not integer(row.gz, 0, dim - 1) then return nil end
        local key = row.gz * dim + row.gx
        if changes[key] ~= nil then return nil end
        local cell = {}
        for name, value in pairs(row) do
            if name ~= "gx" and name ~= "gz" and name ~= "remove" then
                local range = ranges[name]
                if range == nil or type(value) ~= "number" or not (value >= range[1] and value <= range[2]) then
                    return nil
                end
                cell[name] = value
            end
        end
        if row.remove ~= nil then
            if not allowRemoval or row.remove ~= true or next(cell) ~= nil then return nil end
            changes[key] = false
        else
            changes[key] = cell
        end
        count = count + 1
    end
    for i = 1, count do
        if rows[i] == nil then return nil end
    end
    return changes, count
end

local function applyRows(target, changes, rejectExisting)
    local count = target.count
    for key, cell in pairs(changes) do
        local existing = target.rows[key]
        if rejectExisting and existing ~= nil then return false end
        if cell == false then
            if existing ~= nil then count = count - 1 end
        elseif existing == nil then
            count = count + 1
        end
    end
    if count > MAX_ROWS then return false end
    for key, cell in pairs(changes) do target.rows[key] = cell or nil end
    target.count = count
    return true
end

local function validScope(scope)
    return type(scope) == "table" and integer(scope.epoch, 1, MAX_SEQUENCE)
        and integer(scope.farm, 1, 255) and integer(scope.field, 1, MAX_SEQUENCE)
        and integer(scope.generation, 1, MAX_SEQUENCE) and integer(scope.permission, 0, MAX_SEQUENCE)
        and integer(scope.membership, 0, MAX_SEQUENCE)
        and integer(scope.discovery, 1, MAX_SEQUENCE)
        and integer(scope.dim, 1, 8192) and type(scope.geometry) == "string"
        and #scope.geometry >= 1 and #scope.geometry <= 128
end

local function frame(scope, transfer)
    return { schema = SCHEMA, transfer = transfer, epoch = scope.epoch, farm = scope.farm,
        field = scope.field, generation = scope.generation, permission = scope.permission,
        membership = scope.membership, discovery = scope.discovery, dim = scope.dim, geometry = scope.geometry }
end

local function orderedRows(changes, dim)
    local keys, rows = {}, {}
    for key in pairs(changes) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local row = changes[key]
        if row == false then row = { remove = true } end
        row.gx, row.gz = key % dim, math.floor(key / dim)
        rows[#rows + 1] = row
    end
    return rows
end

-- The server subscription owner supplies only its already authorized rows
-- and captures the watermark together with the projection. These helpers do
-- not inspect a registry or send anything to a connection.
function View.snapshotFrames(scope, transfer, watermark, rows)
    if not validScope(scope) or not integer(transfer, 1, MAX_SEQUENCE)
        or not integer(watermark, 0, MAX_SEQUENCE) then return nil end
    local changes, count = readRows(rows, scope.dim, false, MAX_ROWS)
    if changes == nil then return nil end
    local header = frame(scope, transfer)
    header.watermark, header.total = watermark, count
    header.chunks = math.ceil(count / ROWS_PER_CHUNK)
    local sorted, chunks = orderedRows(changes, scope.dim), {}
    for start = 1, count, ROWS_PER_CHUNK do
        local chunk = frame(scope, transfer)
        chunk.index, chunk.rows = #chunks + 1, {}
        for i = start, math.min(start + ROWS_PER_CHUNK - 1, count) do
            chunk.rows[#chunk.rows + 1] = sorted[i]
        end
        chunks[#chunks + 1] = chunk
    end
    return header, chunks, frame(scope, transfer)
end

function View.deltaFrame(scope, transfer, sequence, rows)
    if not validScope(scope) or not integer(transfer, 1, MAX_SEQUENCE)
        or not integer(sequence, 1, MAX_SEQUENCE) then return nil end
    local changes, count = readRows(rows, scope.dim, true, ROWS_PER_CHUNK)
    if changes == nil or count == 0 then return nil end
    local delta = frame(scope, transfer)
    delta.sequence, delta.rows = sequence, orderedRows(changes, scope.dim)
    return delta
end

local frameNames = { "begin", "chunk", "finish", "delta" }
local frameIds = { begin = 1, chunk = 2, finish = 3, delta = 4 }
local channels = { "N", "P", "K", "pH" }

local function frameBody(kind, first, second, rows, dim)
    if kind == "begin" then
        if integer(first, 0, MAX_SEQUENCE) and integer(second, 0, MAX_ROWS) and next(rows) == nil then
            return { watermark = first, total = second, chunks = math.ceil(second / ROWS_PER_CHUNK) }
        end
    elseif kind == "finish" then
        if first == 0 and second == 0 and next(rows) == nil then return {} end
    elseif kind == "chunk" or kind == "delta" then
        local delta = kind == "delta"
        if second ~= 0 or not integer(first, 1, delta and MAX_SEQUENCE or MAX_CHUNKS) then return nil end
        local changes, count = readRows(rows, dim, delta, ROWS_PER_CHUNK)
        if changes == nil or count == 0 then return nil end
        return { rows = orderedRows(changes, dim), [delta and "sequence" or "index"] = first }
    end
end

-- Frame codec only. The eventual network entry must verify the real server
-- connection and subscription before dispatching a decoded frame.
function View.writeFrame(streamId, kind, packet)
    local id = frameIds[kind]
    if id == nil or not validScope(packet) or packet.schema ~= SCHEMA
        or not integer(packet.transfer, 1, MAX_SEQUENCE) then return false end
    local first, second = 0, 0
    if kind == "begin" then
        first, second = packet.watermark, packet.total
        if not integer(second, 0, MAX_ROWS) or packet.chunks ~= math.ceil(second / ROWS_PER_CHUNK) then
            return false
        end
    elseif kind == "chunk" then
        first = packet.index
    elseif kind == "delta" then
        first = packet.sequence
    end
    local rows = packet.rows or {}
    if type(rows) ~= "table" then return false end
    local body = frameBody(kind, first, second, rows, packet.dim)
    if body == nil then return false end
    rows = body.rows or {}
    streamWriteUInt8(streamId, SCHEMA)
    streamWriteUInt8(streamId, id)
    streamWriteInt32(streamId, packet.transfer)
    streamWriteInt32(streamId, packet.epoch)
    streamWriteUInt8(streamId, packet.farm)
    streamWriteInt32(streamId, packet.field)
    streamWriteInt32(streamId, packet.generation)
    streamWriteInt32(streamId, packet.permission)
    streamWriteInt32(streamId, packet.membership)
    streamWriteUInt16(streamId, packet.dim)
    -- Keep the envelope shape when older schemas are consumed and refused.
    streamWriteString(streamId, string.format("%d:%s", packet.discovery, packet.geometry))
    streamWriteInt32(streamId, first)
    streamWriteInt32(streamId, second)
    streamWriteUInt8(streamId, #rows)
    for _, row in ipairs(rows) do
        streamWriteUInt16(streamId, row.gx)
        streamWriteUInt16(streamId, row.gz)
        local mask = row.remove and 16 or 0
        for i, name in ipairs(channels) do
            if row[name] ~= nil then mask = mask + 2 ^ (i - 1) end
        end
        streamWriteUInt8(streamId, mask)
        for _, name in ipairs(channels) do
            if row[name] ~= nil then streamWriteString(streamId, string.format("%.17g", row[name])) end
        end
    end
    return true
end

-- Every kind uses the fixed envelope and counted row records. Read that
-- structure in full even on semantic refusal so the stream stays aligned.
function View.readFrame(streamId)
    local schema = streamReadUInt8(streamId)
    local kind = frameNames[streamReadUInt8(streamId)]
    local transfer = streamReadInt32(streamId)
    local scope = {
        epoch = streamReadInt32(streamId),
        farm = streamReadUInt8(streamId),
        field = streamReadInt32(streamId),
        generation = streamReadInt32(streamId),
        permission = streamReadInt32(streamId),
        membership = streamReadInt32(streamId),
        dim = streamReadUInt16(streamId),
    }
    local geometry = streamReadString(streamId)
    if type(geometry) == "string" and #geometry <= 139 then
        local revision, fingerprint = string.match(geometry, "^(%d+):(.+)$")
        scope.discovery, scope.geometry = tonumber(revision), fingerprint
    end
    local first, second = streamReadInt32(streamId), streamReadInt32(streamId)
    local count = streamReadUInt8(streamId)
    local valid, rows = count <= ROWS_PER_CHUNK, {}
    for i = 1, count do
        local row = { gx = streamReadUInt16(streamId), gz = streamReadUInt16(streamId) }
        local mask = streamReadUInt8(streamId)
        if mask >= 32 then valid = false end
        if mask % 32 >= 16 then row.remove = true end
        for _, name in ipairs(channels) do
            if mask % 2 == 1 then
                local encoded = streamReadString(streamId)
                if type(encoded) ~= "string" or #encoded > 24 then
                    valid = false
                else
                    row[name] = tonumber(encoded)
                    if row[name] == nil then valid = false end
                end
            end
            mask = math.floor(mask / 2)
        end
        if i <= ROWS_PER_CHUNK then rows[i] = row end
    end
    if not valid or schema ~= SCHEMA or not integer(transfer, 1, MAX_SEQUENCE)
        or not validScope(scope) then return nil end
    local body = frameBody(kind, first, second, rows, scope.dim)
    if body == nil then return nil end
    local decoded = frame(scope, transfer)
    for k, value in pairs(body) do decoded[k] = value end
    return kind, decoded
end

-- One receiver is bound to one authorized field window and committed generation.
-- Its owner disposes it on link, farm, geometry, membership or permission change.
function View.new(scope)
    if not validScope(scope) then return nil end
    local epoch, farm, field = scope.epoch, scope.farm, scope.field
    local generation, permission, membership = scope.generation, scope.permission, scope.membership
    local discovery = scope.discovery
    local dim, geometry = scope.dim, scope.geometry
    local pending, live
    local state, transfer, sequence = "UNAVAILABLE", 0, 0
    local receiver = {}

    local function scoped(packet)
        return state ~= "CLOSED" and type(packet) == "table" and packet.schema == SCHEMA
            and packet.epoch == epoch and packet.farm == farm and packet.field == field
            and packet.generation == generation and packet.permission == permission
            and packet.discovery == discovery
            and packet.membership == membership and packet.dim == dim and packet.geometry == geometry
    end

    local function resync()
        pending, live, state = nil, nil, "RESYNC_REQUIRED"
        return false, state
    end

    function receiver:begin(packet)
        if not scoped(packet) then return false, "SCOPE" end
        if not integer(packet.transfer, 1, MAX_SEQUENCE) or packet.transfer <= transfer
            or not integer(packet.watermark, sequence, MAX_SEQUENCE)
            or not integer(packet.total, 0, MAX_ROWS)
            or packet.chunks ~= math.ceil(packet.total / ROWS_PER_CHUNK) then return false, "MANIFEST" end
        transfer, sequence = packet.transfer, packet.watermark
        pending = { rows = {}, count = 0, total = packet.total, chunks = packet.chunks,
            nextChunk = 1, buffered = {} }
        live, state = nil, "SNAPSHOT"
        return true
    end

    function receiver:chunk(packet)
        if not scoped(packet) or packet.transfer ~= transfer then return false, "SCOPE" end
        if pending == nil then return false, "NO_SNAPSHOT" end
        if packet.index ~= pending.nextChunk or pending.nextChunk > pending.chunks then return resync() end
        local changes, count = readRows(packet.rows, dim, false, ROWS_PER_CHUNK)
        local expected = math.min(ROWS_PER_CHUNK, pending.total - pending.count)
        if changes == nil or count ~= expected or not applyRows(pending, changes, true) then return resync() end
        pending.nextChunk = pending.nextChunk + 1
        return true
    end

    function receiver:finish(packet)
        if not scoped(packet) or packet.transfer ~= transfer then return false, "SCOPE" end
        if pending == nil then return false, "NO_SNAPSHOT" end
        if pending.nextChunk ~= pending.chunks + 1 or pending.count ~= pending.total then return resync() end
        for _, changes in ipairs(pending.buffered) do
            if not applyRows(pending, changes, false) then return resync() end
        end
        live = { rows = pending.rows, count = pending.count }
        pending, state = nil, "CURRENT"
        return true
    end

    function receiver:delta(packet)
        if not scoped(packet) or packet.transfer ~= transfer then return false, "SCOPE" end
        if pending == nil and live == nil then return false, state end
        if not integer(packet.sequence, 1, MAX_SEQUENCE) then return resync() end
        if packet.sequence <= sequence then return false, "STALE" end
        local expected = sequence + 1
        sequence = packet.sequence
        if sequence ~= expected then return resync() end
        local changes, count = readRows(packet.rows, dim, true, ROWS_PER_CHUNK)
        if changes == nil or count == 0 then return resync() end
        if pending ~= nil then
            if #pending.buffered >= MAX_BUFFERED_DELTAS then return resync() end
            pending.buffered[#pending.buffered + 1] = changes
        elseif not applyRows(live, changes, false) then
            return resync()
        end
        return true
    end

    function receiver:sample(gx, gz)
        if state ~= "CURRENT" then return nil, state end
        if not integer(gx, 0, dim - 1) or not integer(gz, 0, dim - 1) then return nil, "OUTSIDE" end
        local cell = live.rows[gz * dim + gx]
        if cell == nil then return nil, "UNKNOWN" end
        return { N = cell.N, P = cell.P, K = cell.K, pH = cell.pH }, state, sequence
    end

    function receiver:close()
        pending, live, state = nil, nil, "CLOSED"
    end

    return receiver
end

-- The owner binds the locally authenticated link before frame delivery. The
-- stream contains display data only and cannot establish a link or a scope.
function View.bindReceiver(scope, session)
    local mission = g_currentMission
    if not validScope(scope) or type(session) ~= "table" or mission == nil
        or session.mission ~= mission or session.active ~= true or session.connection == nil
        or session.epoch ~= scope.epoch or session.farm ~= scope.farm or session.field ~= scope.field
        or session.discovery ~= scope.discovery then return nil end
    local connection, epoch, farm, field = session.connection, scope.epoch, scope.farm, scope.field
    local discovery = scope.discovery
    local receiver, retired = View.new(scope), false
    local function current()
        if not retired and (g_currentMission ~= mission or session.mission ~= mission or session.active ~= true
            or session.connection ~= connection or session.epoch ~= epoch or session.farm ~= farm
            or session.field ~= field or session.discovery ~= discovery) then
            retired = true
            receiver:close()
        end
        return not retired
    end
    local bound = {}
    function bound:accept(kind, packet, sender)
        if not current() or sender ~= connection then return false, "LINK_UNAVAILABLE" end
        if type(kind) ~= "string" or type(receiver[kind]) ~= "function" then return false, "FRAME_INVALID" end
        return receiver[kind](receiver, packet)
    end
    function bound:receive(streamId, sender)
        -- When dispatched by the owner, always read the whole envelope.
        local kind, packet = View.readFrame(streamId)
        if kind == nil then return false, "FRAME_INVALID" end
        return bound:accept(kind, packet, sender)
    end
    function bound:sample(gx, gz)
        if not current() then return nil, "CLOSED" end
        return receiver:sample(gx, gz)
    end
    function bound:close()
        retired = true
        receiver:close()
    end
    return bound
end

-- Prepare a paced, single-recipient delivery after the server grants a
-- discovery lease. The transport owner supplies its addressed frame sender.
function View.prepareDelivery(mission, soil, lease, cells, transfer, watermark, publish)
    local server, save = g_server, SoilFineGridSave
    local players = mission and mission.playerSystem
    if server == nil or mission ~= g_currentMission or type(save) ~= "table" or type(save.pinDisplayWindow) ~= "function"
        or type(players) ~= "table" or type(players.getPlayerByConnection) ~= "function"
        or type(lease) ~= "table" or type(publish) ~= "function" then return nil end
    local connection, farm = lease.connection, lease.farm
    if type(connection) ~= "table" or connection.isConnected == false then return nil end
    local lookup, pin = players.getPlayerByConnection, save.pinDisplayWindow
    local links = rawget(players, "playersByConnection")
    if type(links) ~= "table" then return nil end
    local ok, player = pcall(lookup, players, connection)
    if not ok or type(player) ~= "table" or player.farmId ~= farm then return nil end
    local function recipient()
        return g_server == server and g_currentMission == mission and SoilFineGridSave == save
            and save.pinDisplayWindow == pin
            and mission.playerSystem == players and players.getPlayerByConnection == lookup
            and rawget(players, "playersByConnection") == links and rawget(links, connection) == player
            and lease.connection == connection and lease.farm == farm
            and connection.isConnected ~= false and player.farmId == farm
    end
    if not recipient() then return nil end
    local issued, scope, project, current, exact = pcall(pin, mission, soil, lease)
    if not issued or scope == nil then return nil end
    local projected, rows = pcall(project, cells)
    if not projected or rows == nil or not recipient() or not exact() then return nil end
    local first, chunks, last = View.snapshotFrames(scope, transfer, watermark, rows)
    if first == nil then return nil end

    local cursor, busy, finished = 0, false, false
    return function()
        if finished or busy then return false, "DELIVERY_CLOSED" end
        busy = true
        local checked, sent, final = pcall(function()
            if not current() then return false end
            local checkedPlayer = lookup(players, connection)
            if checkedPlayer ~= player or not recipient() or not exact() then return false end
            local kind, packet
            if cursor == 0 then
                kind, packet = "begin", first
            elseif cursor <= #chunks then
                kind, packet = "chunk", chunks[cursor]
            else
                kind, packet = "finish", last
            end
            if publish(connection, kind, packet) ~= true then return false end
            return true, kind == "finish"
        end)
        busy = false
        if not checked or not sent then
            finished = true
            return false, "DELIVERY_UNVERIFIED"
        end
        cursor, finished = cursor + 1, final
        return true, finished and "COMPLETE" or "PENDING"
    end
end
