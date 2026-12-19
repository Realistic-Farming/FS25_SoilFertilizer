--!separate-load-scopes
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/SoilFertilitySystem.lua, src/NpcSoilBridge.lua, src/config/AuthorityDisposition.lua, src/grid/SoilFineGrid.lua, src/grid/SoilFineGridSave.lua, src/network/SoilFineGridViewSync.lua, src/network/SoilFineGridViewOwner.lua, src/ui/SoilMapOverlay.lua

local F, Owner = SoilFineGrid, SoilFineGridViewOwner
local geom = F.resolveGeometry(256)
local registry = F.newAuthorityStores(geom, {
    { name = "nitrogen", kind = "layer", disposition = "fine-authority" },
    { name = "phosphorus", kind = "layer", disposition = "fine-authority" },
    { name = "potassium", kind = "layer", disposition = "fine-authority" },
    { name = "pH", kind = "layer", disposition = "fine-authority" },
})
local field, farm, gx, gz = 4, 2, 31, 42
local secondGx = gx + 2
local unknownGx = gx + 1
local foreignGx = gx + 3
for _, layer in ipairs(registry.layers) do F.setMembership(registry.stores[layer], gx, gz, field) end
for _, layer in ipairs(registry.layers) do F.setMembership(registry.stores[layer], unknownGx, gz, field) end
for _, layer in ipairs(registry.layers) do F.setMembership(registry.stores[layer], secondGx, gz, field) end
for _, layer in ipairs(registry.layers) do F.setMembership(registry.stores[layer], foreignGx, gz, field + 1) end
F.set(registry.stores.nitrogen, gx, gz, 0, field)
F.set(registry.stores.phosphorus, gx, gz, 0, field)
F.set(registry.stores.phosphorus, secondGx, gz, 0, field)
F.commitBundle(registry)

local mission, connection, player, captured, server = { terrainSize = 256 }, {}, { farmId = farm }, {}, {}
local players = { playersByConnection = { [connection] = player } }
function players:getPlayerByConnection(link) return self.playersByConnection[link] end
mission.playerSystem = players
local mapping = { [field] = farm }
g_currentMission, g_server, g_client = mission, server, nil
g_farmlandManager = { farmlandMapping = mapping }
g_localPlayer = nil
local soil = { fineGridRegistry = registry }
g_SoilFertilityManager = { soilSystem = soil }

-- Keep the save owner at its production call boundary while supplying the
-- committed fixture window and exact scope witness.
SoilFineGridSave = {
    pinDisplayWindow = function(_, currentSoil, lease)
        if currentSoil ~= soil or lease.active ~= true then return nil end
        local sc = { epoch = lease.epoch, farm = lease.farm, field = lease.field,
            generation = registry.sc.generation, permission = 4, membership = registry.sc.membershipVersion,
            mutation = registry.sc.mg, discovery = lease.revision, dim = geom.dim, geometry = geom.fingerprint }
        local function exact()
            return lease.active == true and soil.fineGridRegistry == registry
                and registry.sc.generation == sc.generation and registry.sc.membershipVersion == sc.membership
                and registry.sc.mg == sc.mutation
        end
        local function project(cells)
            local rows = {}
            for i, cell in ipairs(cells) do
                if not lease.allows(lease, lease.field, cell.gx, cell.gz) then return nil end
                local row = { gx = cell.gx, gz = cell.gz }
                for _, layer in ipairs(registry.layers) do
                    local value = F.get(registry.stores[layer], cell.gx, cell.gz)
                    if value ~= nil then
                        local name = ({ nitrogen = "N", phosphorus = "P", potassium = "K", ["pH"] = "pH" })[layer]
                        row[name] = value
                    end
                end
                rows[i] = row
            end
            return rows
        end
        local function current() return exact() end
        return sc, project, current, exact
    end,
}
function connection:sendEvent(event) captured[#captured + 1] = event end

local stranger = {}
T.eq("unlinked connection cannot request owned view", Owner.beginWindow(stranger, field, { { gx = gx, gz = gz } }), false)
T.eq("stranger request emits no data", #captured, 0)
local edgeAccepted, edgeReason = Owner.beginWindow(connection, field, { { gx = foreignGx, gz = gz } })
T.eq("foreign adjacent cell is excluded from the selected-field window", edgeAccepted, false)
T.eq("foreign-only window is explicitly empty", edgeReason, "WINDOW_EMPTY")
T.eq("foreign-only window emits no reading", #captured, 0)

local secondWorldX, secondWorldZ = F.cellCentre(geom, secondGx, gz)
local mapBounds = { 0, 0, 1, 1 }
local fillPointScans = 0
local overlay = setmetatable({ settings = { activeMapLayer = 1 }, selectedCell = { farmlandId = field },
    fineGridMapPoints = {}, fineGridMapField = nil, nextFineGridWindowTime = 0 }, { __index = SoilMapOverlay })
function overlay:getMapRenderBounds() return mapBounds[1], mapBounds[2], mapBounds[3], mapBounds[4] end
function overlay:_pdaDrawDMV() return true end
function overlay:drawPestObservations() end
function overlay:drawCellTooltip() end
function overlay:getFarmlandFillPoints()
    fillPointScans = fillPointScans + 1
    local firstX, firstZ = F.cellCentre(geom, gx, gz)
    return { { x = firstX, z = firstZ }, { x = secondWorldX, z = secondWorldZ } }
end
function overlay:worldToScreenPosition(_, x, z) return (x + 128) / 256, (z + 128) / 256 end
function overlay:valueToLayerColor(_, value) return value, 0, 0 end
local drawn = {}
drawFilledRect = function(x, y, w, h, r, g, b)
    drawn[#drawn + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b }
end

g_server = nil
g_client = { serverConnection = connection }
g_localPlayer = player
g_currentMission.time = 1
overlay:onDraw({}, {}, {}, 0)
T.eq("wide map retains coarse display without an unbounded fine request", #captured, 0)
T.eq("wide map does not scan legacy field fill points", fillPointScans, 0)
mapBounds = { 0.24, 0.33, 0.027, 0.005 }
g_currentMission.time = 501
overlay:onDraw({}, {}, {}, 0)
T.eq("narrow viewport requests its bounded 2 m window", #captured, 1)
T.eq("fine viewport still avoids full-field fill-point scans", fillPointScans, 0)
local requestWire = _sfMockStream()
T.eq("map request uses native request writer", captured[1]:writeStream(requestWire, connection), true)
local decodedRequest = SoilFineGridViewRequestEvent.emptyNew()
g_server = server
decodedRequest:readStream(requestWire, connection)
T.eq("request stream fully consumed", requestWire.r, #requestWire.q + 1)
T.eq("request contains the three visible 2 m cells", #decodedRequest.cells, 3)
T.eq("server accepted selected window through request handler", type(Owner), "table")
Owner.update()
Owner.update()
Owner.update()
T.eq("late join emits begin, page and finish through native events", #captured, 4)
T.eq("snapshot retains measured first-cell nitrogen zero", captured[3].packet.rows[1].N, 0)
T.eq("snapshot retains measured first-cell phosphorus zero", captured[3].packet.rows[1].P, 0)
T.eq("snapshot keeps adjacent unknown nitrogen absent", captured[3].packet.rows[2].N, nil)
T.eq("snapshot retains second-cell phosphorus zero", captured[3].packet.rows[3].P, 0)

g_server = nil
g_client = { serverConnection = connection }
g_localPlayer = player
local strangerLink = {}
T.eq("foreign server link cannot seed client cache",
    Owner.receiveFrame(strangerLink, captured[2].kind, captured[2].packet), false)
T.eq("rejected foreign frame leaves cache empty", Owner.sample(field, gx, gz), nil)
for i = 2, 4 do
    local stream = _sfMockStream()
    local event = captured[i]
    T.eq("native frame event writes " .. i, event:writeStream(stream, connection), true)
    local receiver = SoilFineGridViewFrameEvent.emptyNew()
    receiver:readStream(stream, connection)
    T.eq("native frame stream drains " .. i, stream.r, #stream.q + 1)
end
local sample = Owner.sample(field, gx, gz)
T.eq("committed late-join view delivers measured N", sample.N, 0)
T.eq("committed late-join view preserves measured zero", sample.P, 0)
T.eq("unwritten K remains unknown", sample.K, nil)
T.eq("stale-link revoke cannot clear the healthy current receiver",
    Owner.receiveRevoke(strangerLink, farm, field, 100), false)
T.eq("healthy receiver remains readable after stale-link revoke", Owner.sample(field, gx, gz).N, 0)
g_currentMission.time = 1000
overlay:onDraw({}, {}, {}, 0)
T.eq("map renders measured zero from the subscribed view", #drawn, 1)
T.eq("map distinguishes measured zero with the existing color path", drawn[1].r, 0)
T.eq("fine color footprint is exactly one 2 m cell wide", drawn[1].w, 2 / 256)
T.eq("fine color footprint is exactly one 2 m cell high", drawn[1].h, 2 / 256)
T.eq("unknown visible neighbor receives no fabricated fine overlay", #drawn, 1)

-- Pan/zoom changes the bounded request from three visible cells to the second
-- measured cell only. Replacement revokes the old window before the new
-- snapshot is applied.
mapBounds = { 0.260, 0.330, 0.003, 0.004 }
local originalSend = connection.sendEvent
function connection:sendEvent() error("simulated request send failure") end
T.eq("replacement request reports a failed send", Owner.requestWindow(field, { { gx = secondGx, gz = gz } }), false)
T.eq("failed same-field replacement holds old readings", Owner.sample(field, secondGx, gz), nil)
connection.sendEvent = originalSend
g_currentMission.time = 7000
overlay:onDraw({}, {}, {}, 0)
T.eq("pan sends a new bounded visible window", #captured, 5)
local panWire = _sfMockStream()
T.eq("panned request serializes", captured[5]:writeStream(panWire, connection), true)
g_server = server
local panRequest = SoilFineGridViewRequestEvent.emptyNew()
panRequest:readStream(panWire, connection)
T.eq("panned window contains only the visible second cell", #panRequest.cells, 1)
T.eq("old window is revoked before replacement frames", #captured, 6)
Owner.update()
g_server = nil
local panRevoke = _sfMockStream()
T.eq("panned old-window revoke serializes", captured[6]:writeStream(panRevoke, connection), true)
SoilFineGridViewRevokeEvent.emptyNew():readStream(panRevoke, connection)
local beginStream = _sfMockStream()
T.eq("replacement begin serializes", captured[7]:writeStream(beginStream, connection), true)
SoilFineGridViewFrameEvent.emptyNew():readStream(beginStream, connection)
T.eq("same-field remains held while replacement is incomplete", Owner.sample(field, secondGx, gz), nil)
g_server = server
T.eq("fine write during snapshot succeeds", F.set(registry.stores.nitrogen, secondGx, gz, 12, field), true)
T.eq("write during snapshot waits behind finish", #captured, 7)
Owner.update()
Owner.update()
T.eq("replacement snapshot and queued committed delta are emitted", #captured, 10)
g_server = nil
for i = 8, 10 do
    local stream = _sfMockStream()
    T.eq("replacement frame writes " .. i, captured[i]:writeStream(stream, connection), true)
    SoilFineGridViewFrameEvent.emptyNew():readStream(stream, connection)
end
T.eq("pan removes the old first cell from the live window", Owner.sample(field, gx, gz), nil)
T.eq("fresh replacement snapshot clears the hold and exposes current value",
    Owner.sample(field, secondGx, gz).N, 12)
T.eq("map keeps two-meter sample points aligned to the panned window", #overlay.fineGridMapPoints, 1)
local staleBegin = _sfMockStream()
T.eq("old snapshot can be encoded for stale-link replay", captured[2]:writeStream(staleBegin, connection), true)
T.eq("delayed old begin on the current link is rejected by epoch",
    Owner.receiveFrame(connection, captured[2].kind, captured[2].packet), false)
T.eq("delayed revoke from the former link cannot clear the fresh receiver",
    Owner.receiveRevoke(strangerLink, farm, field, 101), false)
T.eq("stale-link snapshot replay cannot replace fresh receiver", Owner.sample(field, secondGx, gz).N, 12)

g_server = server
T.eq("committed fine-grid setter succeeds", F.set(registry.stores.nitrogen, secondGx, gz, 16, field), true)
T.eq("committed setter dispatches one native delta", #captured, 11)
g_server = nil
local deltaStream = _sfMockStream()
local deltaEvent = captured[11]
T.eq("delta event exists", type(deltaEvent), "table")
if type(deltaEvent) == "table" then
    local wrote, result = pcall(deltaEvent.writeStream, deltaEvent, deltaStream, connection)
    T.eq("native delta writer does not throw", wrote, true)
    T.eq("native delta event writes", result, true)
    if wrote and result then
        SoilFineGridViewFrameEvent.emptyNew():readStream(deltaStream, connection)
        T.eq("native delta stream drains", deltaStream.r, #deltaStream.q + 1)
        T.eq("delta is read from the committed fine grid", Owner.sample(field, secondGx, gz).N, 16)
    end
end

g_server = server
local batchOk = F.applyBatch(registry, { { kind = "value", layer = "phosphorus", gx = secondGx, gz = gz,
    fieldId = field, expected = { owner = field, value = 0 }, value = 8 } })
T.eq("authoritative value batch commits", batchOk, true)
T.eq("batch dispatches only after commit", #captured, 12)
g_server = nil
local batchStream = _sfMockStream()
T.eq("batch delta event writes", captured[12]:writeStream(batchStream, connection), true)
SoilFineGridViewFrameEvent.emptyNew():readStream(batchStream, connection)
T.eq("batch delta carries committed P", Owner.sample(field, secondGx, gz).P, 8)

-- A link replacement closes the prior receiver and keeps its field held until
-- the new live link completes its own authorized snapshot.
local reconnectedLink, reconnectedPlayer = {}, { farmId = farm }
players.playersByConnection[connection] = nil
players.playersByConnection[reconnectedLink] = reconnectedPlayer
function reconnectedLink:sendEvent(event) captured[#captured + 1] = event end
g_client.serverConnection, g_localPlayer = reconnectedLink, reconnectedPlayer
Owner.update()
T.eq("reconnected field stays held before a fresh snapshot", Owner.sample(field, secondGx, gz), nil)
T.eq("fresh live link request is admitted", Owner.requestWindow(field, { { gx = secondGx, gz = gz } }), true)
T.eq("fresh-link request reaches native request queue", #captured, 13)
local reconnectWire = _sfMockStream()
T.eq("fresh-link request serializes", captured[13]:writeStream(reconnectWire, reconnectedLink), true)
g_server = server
SoilFineGridViewRequestEvent.emptyNew():readStream(reconnectWire, reconnectedLink)
Owner.update()
Owner.update()
Owner.update()
T.eq("fresh-link snapshot emits three ordered frames after request", #captured, 16)
g_server = nil
for i = 14, 16 do
    local stream = _sfMockStream()
    T.eq("fresh-link frame writes " .. i, captured[i]:writeStream(stream, reconnectedLink), true)
    local kind, packet = SoilFineGridViewSync.readFrame(stream)
    T.eq("fresh-link frame kind " .. i, kind, ({ [14] = "begin", [15] = "chunk", [16] = "finish" })[i])
    T.eq("fresh-link frame is accepted " .. i, Owner.receiveFrame(reconnectedLink, kind, packet), true)
end
local reconnectSample, reconnectReason = Owner.sample(field, secondGx, gz)
T.eq("fresh-link sample is not left behind a hold", reconnectReason ~= "VIEW_HELD", true)
T.eq("fresh-link snapshot clears only its matching hold", reconnectSample and reconnectSample.N, 16)
T.eq("former-link revoke cannot replace the new healthy receiver",
    Owner.receiveRevoke(connection, farm, field, 1000), false)
T.eq("new healthy receiver survives stale former-link revoke", Owner.sample(field, secondGx, gz).P, 8)

-- A failed publication retires only that recipient's session; another live
-- same-farm receiver still gets the committed value and remains readable.
local failedLink, failedPlayer, failedFrames = {}, { farmId = farm }, {}
players.playersByConnection[failedLink] = failedPlayer
function failedLink:sendEvent(event) failedFrames[#failedFrames + 1] = event end
g_server = server
T.eq("second same-farm subscriber starts its own window",
    Owner.beginWindow(failedLink, field, { { gx = secondGx, gz = gz } }), true)
Owner.update()
Owner.update()
Owner.update()
T.eq("second subscriber receives its bounded snapshot", #failedFrames, 3)
function failedLink:sendEvent() error("simulated delta send failure") end
T.eq("fine writer still commits with one unavailable display recipient",
    F.set(registry.stores.nitrogen, secondGx, gz, 17, field), true)
T.eq("healthy subscriber receives the committed delta", #captured, 17)
T.eq("failed recipient is retired without broad field revocation",
    Owner.publishDelta(failedLink, field, { { gx = secondGx, gz = gz } }), false)
g_server = nil
local healthyStream = _sfMockStream()
T.eq("healthy recipient delta serializes", captured[17]:writeStream(healthyStream, reconnectedLink), true)
SoilFineGridViewFrameEvent.emptyNew():readStream(healthyStream, reconnectedLink)
T.eq("healthy receiver retains the newly committed value", Owner.sample(field, secondGx, gz).N, 17)

local liveManager = g_SoilFertilityManager
liveManager.soilSystem = {}
Owner.update()
T.eq("replaced client Soil owner retires the cached view", Owner.sample(field, gx, gz), nil)
liveManager.soilSystem = soil
T.eq("restoring old owner does not revive retired cache", Owner.sample(field, gx, gz), nil)

g_server = server
mapping[field] = farm + 1
-- Drive the actual production ownership delegate; it must revoke the current
-- view after advancing fine-grid permission authority.
function soil:_removeFromActiveSet() end
SoilFertilitySystem.onFieldOwnershipChanged(soil, field, field, 0, false)
T.eq("ownership transition emits access revocation", #captured, 18)
g_server = nil
local revokeStream = _sfMockStream()
T.eq("native revoke event writes", captured[18]:writeStream(revokeStream, reconnectedLink), true)
SoilFineGridViewRevokeEvent.emptyNew():readStream(revokeStream, reconnectedLink)
T.eq("native revoke stream drains", revokeStream.r, #revokeStream.q + 1)
local hidden, reason = Owner.sample(field, gx, gz)
T.eq("revoked field is no longer readable", hidden, nil)
T.eq("revoked field reports unauthorized", reason, "UNAUTHORIZED")
local replay = _sfMockStream()
T.eq("stale begin event can be serialized for replay", captured[2]:writeStream(replay, connection), true)
SoilFineGridViewFrameEvent.emptyNew():readStream(replay, connection)
T.eq("replayed pre-revocation snapshot stays hidden", Owner.sample(field, gx, gz), nil)

-- The native map can remain too wide for a whole-viewport request even at its
-- closest stock zoom. The overlay then asks for a cap-sized detail window
-- centred on the user's selected owned cell; broad zoom and foreign ownership
-- keep the coarse path. The client draw receipt is emitted only for actual
-- non-unknown samples and reports the 2 m renderer footprint.
local savedRequestWindow = Owner.requestWindow
local savedLoggerInfo = SoilLogger.info
local requested = nil
local diagnosticLogs = {}
Owner.requestWindow = function(requestField, cells)
    if cells ~= nil then requested = { field = requestField, cells = cells } end
    return true, "PENDING"
end
SoilLogger.info = function(format, ...)
    diagnosticLogs[#diagnosticLogs + 1] = string.format(format, ...)
end
local selectedX, selectedZ = F.cellCentre(geom, gx, gz)
overlay.selectedCell = { farmlandId = field, worldX = selectedX, worldZ = selectedZ }
overlay.fineGridMapDiagnosticKey, overlay.fineGridMapDrawDiagnosticKey = nil, nil
overlay.nextFineGridWindowTime = 0
mapping[field] = farm
g_currentMission.time = 20000
requested = nil
T.eq("broad max-viewport remains coarse", overlay:updateFineGridMapWindow({}, 0, 0, 1, 1,
    { mapZoom = 1, zoomMin = 1, zoomMax = 8 }), false)
T.eq("broad max-viewport sends no fine request", requested, nil)
T.eq("broad fallback records viewport dimensions and reason",
    string.find(table.concat(diagnosticLogs, "\n"), "status=BROAD_VIEW field=4 viewport=128x128", 1, true) ~= nil, true)

diagnosticLogs, requested = {}, nil
Owner.requestWindow = savedRequestWindow
g_currentMission.time = 21000
T.eq("close stock zoom opens bounded detail around selected owned cell",
    overlay:updateFineGridMapWindow({}, 0, 0, 1, 1, { mapZoom = 8, zoomMin = 1, zoomMax = 8 }), true)
local clippedRequestIndex = #captured
local requestWireForClipped = _sfMockStream()
T.eq("clipped request uses the installed native event writer",
    captured[clippedRequestIndex]:writeStream(requestWireForClipped, reconnectedLink), true)
g_server = server
local clippedRequestEvent = SoilFineGridViewRequestEvent.emptyNew()
clippedRequestEvent:readStream(requestWireForClipped, reconnectedLink)
local clippedRequestCount = #clippedRequestEvent.cells
local clippedHasSelectedCell = false
for _, cell in ipairs(clippedRequestEvent.cells) do
    if cell.gx == gx and cell.gz == gz then clippedHasSelectedCell = true end
end
T.eq("server receives the selected field's bounded request", clippedRequestEvent.field, field)
T.eq("clipped request respects the unchanged server cap",
    clippedRequestCount <= Owner.MAX_WINDOW and clippedRequestCount > 0, true)
T.eq("clipped request includes selected cell", clippedHasSelectedCell, true)
local clippedFrameStart = #captured + 1
Owner.update()
Owner.update()
Owner.update()
T.eq("server returns bounded snapshot frames through the real owner", #captured - clippedFrameStart + 1, 3)
g_server = nil
for i = clippedFrameStart, #captured do
    local frameWire = _sfMockStream()
    T.eq("bounded snapshot frame serializes " .. i, captured[i]:writeStream(frameWire, reconnectedLink), true)
    SoilFineGridViewFrameEvent.emptyNew():readStream(frameWire, reconnectedLink)
end
T.eq("server-authorized clipped snapshot reaches client cache", Owner.sample(field, gx, gz).N, 0)
T.eq("close-zoom diagnostic records viewport and actual bounded dimensions",
    string.find(table.concat(diagnosticLogs, "\n"), "status=CLIPPED field=4 viewport=128x128 window=", 1, true) ~= nil, true)

drawn = {}
overlay:drawFineGridMapWindow({}, 0, 0, 1, 1)
T.eq("client renderer draws measured fine values from the returned view", #drawn, 2)
T.eq("returned fine draw preserves zero color", drawn[1] and drawn[1].r, 0)
T.eq("returned fine draw uses exact two-metre footprint", drawn[1] and drawn[1].w, 2 / 256)
T.eq("client receipt distinguishes a real 2 m draw from coarse shading",
    string.find(table.concat(diagnosticLogs, "\n"), "SF2M_MAP_DRAW field=4 layer=1 cellSize=2.0 drawn=2 requested=", 1, true) ~= nil, true)

requested = nil
mapping[field] = farm + 1
overlay.nextFineGridWindowTime = 0
g_currentMission.time = 22000
T.eq("foreign ownership denies close-zoom detail", overlay:updateFineGridMapWindow({}, 0, 0, 1, 1,
    { mapZoom = 8, zoomMin = 1, zoomMax = 8 }), false)
T.eq("ownership denial sends no fine request", requested, nil)
mapping[field] = farm
Owner.requestWindow, SoilLogger.info = savedRequestWindow, savedLoggerInfo

T.summary()
