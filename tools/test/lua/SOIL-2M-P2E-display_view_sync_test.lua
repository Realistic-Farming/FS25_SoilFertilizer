--!load: src/network/SoilFineGridViewSync.lua

local V = SoilFineGridViewSync
local scope = { epoch = 4, farm = 2, field = 7, generation = 3, permission = 12, membership = 9, discovery = 2,
    geometry = "riverbend-fixture", dim = 1024 }
local function packet(transfer, values)
    local result = { schema = V.SCHEMA, transfer = transfer }
    for k, value in pairs(scope) do result[k] = value end
    for k, value in pairs(values or {}) do result[k] = value end
    return result
end
local function snapshot(view, transfer, seq, rows)
    T.eq("begin one complete snapshot", view:begin(packet(transfer, { watermark = seq, total = #rows, chunks = 1 })), true)
    T.eq("accept its full chunk", view:chunk(packet(transfer, { index = 1, rows = rows })), true)
    T.eq("seal its display view", view:finish(packet(transfer)), true)
end
local function refuseDisplay(view, label, expected)
    local cell, state = view:sample(5, 8)
    T.eq(label, cell, nil)
    T.eq(label .. " status", state, expected)
end

local view = V.new(scope)
local initial = { { gx = 5, gz = 8, N = 0 }, { gx = 6, gz = 8, N = 90 } }
T.eq("accept the right farm and generation snapshot",
    view:begin(packet(8, { watermark = 100, total = V.ROWS_PER_CHUNK + 1, chunks = 2 })), true)
local initialPage = { initial[1] }
for x = 1, V.ROWS_PER_CHUNK - 1 do initialPage[x + 1] = { gx = x, gz = 9 } end
T.eq("accept a full first page of a partial snapshot",
    view:chunk(packet(8, { index = 1, rows = initialPage })), true)
refuseDisplay(view, "partial snapshot cannot expose its staged row", "SNAPSHOT")
initial[1].N = 99
T.eq("delta behind the second chunk is buffered",
    view:delta(packet(8, { sequence = 101, rows = { { gx = 6, gz = 8, N = 73, K = 12 } } })), true)
T.eq("late-arriving snapshot row keeps its valid order",
    view:chunk(packet(8, { index = 2, rows = { initial[2] } })), true)
refuseDisplay(view, "complete chunks still require completion", "SNAPSHOT")
T.eq("completion publishes once with the buffered patch", view:finish(packet(8)), true)
local zero, current, watermark = view:sample(5, 8)
T.eq("measured zero survives input table mutation", zero.N, 0)
T.eq("unavailable nutrient stays unknown", zero.P, nil)
T.eq("finished sample is current", current, "CURRENT")
T.eq("published watermark includes the buffered delta", watermark, 101)
T.eq("an untreated neighboring cell does not inherit another value", view:sample(6, 8).N, 73)
T.eq("the changed nutrient is present", view:sample(6, 8).K, 12)
zero.N = 80
T.eq("caller cannot use returned data to edit the view", view:sample(5, 8).N, 0)
local duplicate, duplicateWhy = view:delta(packet(8, { sequence = 101, rows = { { gx = 5, gz = 8, N = 23 } } }))
T.eq("same-sequence replay is discarded", duplicate, false)
T.eq("replay decision is distinct from resync", duplicateWhy, "STALE")
T.eq("replay cannot mutate the view", view:sample(5, 8).N, 0)
T.eq("explicit deletion is accepted in sequence",
    view:delta(packet(8, { sequence = 102, rows = { { gx = 5, gz = 8, remove = true } } })), true)
refuseDisplay(view, "deleted cell cannot retain a measurement", "UNKNOWN")
T.eq("foreign farm cannot open another snapshot",
    view:begin(packet(9, { farm = 3, watermark = 102, total = 0, chunks = 0 })), false)
T.eq("prior permission cannot change the current view",
    view:delta(packet(8, { permission = 11, sequence = 103, rows = { { gx = 6, gz = 8, N = 1 } } })), false)
T.eq("foreign permission leaves the authorized row intact", view:sample(6, 8).N, 73)
T.eq("wrong committed generation is rejected",
    view:delta(packet(8, { generation = 2, sequence = 103, rows = { { gx = 6, gz = 8, N = 1 } } })), false)
T.eq("missing sequence requires a resync",
    view:delta(packet(8, { sequence = 104, rows = { { gx = 6, gz = 8, N = 14 } } })), false)
local staleCell, staleState = view:sample(6, 8)
T.eq("gap invalidates formerly current rows", staleCell, nil)
T.eq("gap has a visible resync state", staleState, "RESYNC_REQUIRED")
T.eq("an older watermark cannot restore a gapped display",
    view:begin(packet(9, { watermark = 103, total = 1, chunks = 1 })), false)
snapshot(view, 9, 104, { { gx = 5, gz = 8, N = 14, pH = 6.5 } })
T.eq("fresh snapshot restores the expected cell", view:sample(5, 8).N, 14)
T.eq("older transfer cannot republish after resync", view:finish(packet(8)), false)

for _, case in ipairs({
    { "sparse chunk", { [2] = { gx = 5, gz = 8, N = 1 } } },
    { "duplicate cell", { { gx = 5, gz = 8, N = 1 }, { gx = 5, gz = 8, P = 2 } } },
    { "hidden disease", { { gx = 5, gz = 8, N = 1, diseasePressure = 9 } } },
    { "material token", { { gx = 5, gz = 8, source = "mixer-a" } } },
    { "NaN value", { { gx = 5, gz = 8, N = 0 / 0 } } },
    { "wrong grid position", { { gx = 1024, gz = 8, N = 9 } } },
    { "out-of-domain nutrient", { { gx = 5, gz = 8, pH = 9 } } },
    { "snapshot deletion", { { gx = 5, gz = 8, remove = true } } },
}) do
    local malformed = V.new(scope)
    T.eq(case[1] .. " fixture begins", malformed:begin(packet(1, { watermark = 0, total = 1, chunks = 1 })), true)
    T.eq(case[1] .. " refuses the entire chunk", malformed:chunk(packet(1, { index = 1, rows = case[2] })), false)
    refuseDisplay(malformed, case[1] .. " cannot become visible", "RESYNC_REQUIRED")
end

local missing = V.new(scope)
T.eq("declare two chunks", missing:begin(packet(1, { watermark = 0, total = V.ROWS_PER_CHUNK + 1, chunks = 2 })), true)
T.eq("finish before all chunks is refused", missing:finish(packet(1)), false)
refuseDisplay(missing, "absent chunks cannot become visible", "RESYNC_REQUIRED")
T.eq("start a new transfer after incomplete snapshot",
    missing:begin(packet(2, { watermark = 0, total = V.ROWS_PER_CHUNK + 1, chunks = 2 })), true)
T.eq("second chunk cannot skip the first",
    missing:chunk(packet(2, { index = 2, rows = { { gx = 5, gz = 8 } } })), false)
refuseDisplay(missing, "out-of-order chunk forces resync", "RESYNC_REQUIRED")
T.eq("oversize manifest is refused",
    missing:begin(packet(3, { watermark = 0, total = V.ROWS_PER_CHUNK * V.MAX_CHUNKS, chunks = V.MAX_CHUNKS + 1 })), false)

local slow = V.new(scope)
T.eq("start snapshot with no matching cells", slow:begin(packet(1, { watermark = 0, total = 0, chunks = 0 })), true)
for i = 1, V.MAX_BUFFERED_DELTAS do
    T.eq("accept bounded pending delta", slow:delta(packet(1, { sequence = i, rows = { { gx = 5, gz = 8, N = i } } })), true)
end
T.eq("overflow stops snapshot and asks for resync",
    slow:delta(packet(1, { sequence = V.MAX_BUFFERED_DELTAS + 1, rows = { { gx = 5, gz = 8, N = 0 } } })), false)
refuseDisplay(slow, "overflow displays no partial state", "RESYNC_REQUIRED")

local full = V.new(scope)
T.eq("open maximum sized view", full:begin(packet(1, { watermark = 0, total = V.ROWS_PER_CHUNK * V.MAX_CHUNKS, chunks = V.MAX_CHUNKS })), true)
for i = 1, V.MAX_CHUNKS do
    local rows = {}
    for x = 1, V.ROWS_PER_CHUNK do rows[x] = { gx = x - 1, gz = i - 1 } end
    T.eq("maximum-sized view still accepts each chunk", full:chunk(packet(1, { index = i, rows = rows })), true)
end
T.eq("complete bounded maximum view", full:finish(packet(1)), true)
T.eq("delta may replace one cell at maximum capacity",
    full:delta(packet(1, { sequence = 1, rows = {
        { gx = 0, gz = 0, remove = true }, { gx = 65, gz = 0, N = 0 },
    } })), true)
T.eq("new measured cell fits within the bound", full:sample(65, 0).N, 0)
T.eq("live view never accepts a cell beyond its budget",
    full:delta(packet(1, { sequence = 2, rows = { { gx = 66, gz = 0, N = 0 } } })), false)
refuseDisplay(full, "live overflow retires the view", "RESYNC_REQUIRED")

view:close()
refuseDisplay(view, "disconnect and farm-switch owner discard", "CLOSED")
T.eq("closed receiver cannot accept a snapshot even with old valid credentials",
    view:begin(packet(10, { watermark = 104, total = 0, chunks = 0 })), false)
local reconnect = {}
for k, value in pairs(scope) do reconnect[k] = value end
reconnect.epoch = 5
local rejoined = V.new(reconnect)
T.eq("new connection does not accept the previous connection epoch",
    rejoined:begin(packet(10, { watermark = 104, total = 0, chunks = 0 })), false)
T.eq("new connection can request a fresh view",
    rejoined:begin(packet(1, { epoch = 5, watermark = 104, total = 0, chunks = 0 })), true)
T.eq("fresh empty snapshot has a successful terminal frame",
    rejoined:finish(packet(1, { epoch = 5 })), true)
refuseDisplay(rejoined, "empty authorized display remains unknown", "UNKNOWN")

local outgoing = {}
for i = V.ROWS_PER_CHUNK + 1, 1, -1 do outgoing[#outgoing + 1] = { gx = i, gz = 8, N = i } end
local header, chunks, closing = V.snapshotFrames(scope, 15, 240, outgoing)
T.eq("a prepared view splits over a bounded chunk edge", header.chunks, 2)
T.eq("manifest binds exactly 65 authorized rows", header.total, V.ROWS_PER_CHUNK + 1)
do
    local shortPage = V.new(scope)
    T.eq("open 65-row manifest for short-page test", shortPage:begin(header), true)
    local short = packet(15, { index = 1, rows = {} })
    for i = 1, V.ROWS_PER_CHUNK - 1 do short.rows[i] = chunks[1].rows[i] end
    T.eq("a nonfinal page with only 63 rows is invalid", shortPage:chunk(short), false)
    T.eq("the later page cannot cure omitted rows", shortPage:chunk(chunks[2]), false)
    T.eq("an incomplete view never publishes at finish", shortPage:finish(closing), false)
    refuseDisplay(shortPage, "a short intermediate page invalidates the window", "RESYNC_REQUIRED")

    local shortTail = V.new(scope)
    local more = {}
    for i, row in ipairs(outgoing) do more[i] = row end
    more[#more + 1] = { gx = V.ROWS_PER_CHUNK + 2, gz = 8, N = 0 }
    local tailHeader, tailChunks, tailFinish = V.snapshotFrames(scope, 16, 240, more)
    T.eq("open 66-row manifest for short-tail test", shortTail:begin(tailHeader), true)
    T.eq("the complete intermediate page is valid", shortTail:chunk(tailChunks[1]), true)
    tailChunks[2].rows[2] = nil
    T.eq("a nonempty short final page is invalid", shortTail:chunk(tailChunks[2]), false)
    T.eq("a short final page prevents publication", shortTail:finish(tailFinish), false)
    refuseDisplay(shortTail, "a short tail invalidates the window", "RESYNC_REQUIRED")

    local inconsistent = V.new(scope)
    T.eq("manifest cannot advertise a chunk for zero rows", inconsistent:begin(
        packet(1, { watermark = 0, total = 0, chunks = 1 })), false)
end
T.eq("first chunk has exactly the row bound", #chunks[1].rows, V.ROWS_PER_CHUNK)
T.eq("the last row is in a separate chunk", #chunks[2].rows, 1)
T.eq("the captured membership revision travels with every frame", closing.membership, scope.membership)
outgoing[1].N = 0
local roundTrip = V.new(scope)
T.eq("parser accepts the prepared view header", roundTrip:begin(header), true)
T.eq("parser accepts its first chunk", roundTrip:chunk(chunks[1]), true)
T.eq("parser accepts its final chunk", roundTrip:chunk(chunks[2]), true)
T.eq("parser seals the prepared view", roundTrip:finish(closing), true)
T.eq("packets are independent of the original row tables", roundTrip:sample(V.ROWS_PER_CHUNK + 1, 8).N,
    V.ROWS_PER_CHUNK + 1)
local crossMember = V.deltaFrame(scope, 15, 241, { { gx = 5, gz = 8, P = 17 } })
crossMember.membership = scope.membership + 1
T.eq("a different membership cannot patch the displayed window", roundTrip:delta(crossMember), false)
local patch = V.deltaFrame(scope, 15, 241, { { gx = 5, gz = 8, P = 17 } })
T.eq("packaged authorized patch advances the live view", roundTrip:delta(patch), true)
T.eq("display reads the packaged patch", roundTrip:sample(5, 8).P, 17)
T.eq("display copy keeps missing channels unknown", roundTrip:sample(5, 8).N, nil)
T.eq("packet preparation refuses undisclosed layer names",
    V.snapshotFrames(scope, 15, 240, { { gx = 5, gz = 8, disease = 1 } }), nil)
T.eq("delta preparation rejects two competing values for one cell",
    V.deltaFrame(scope, 15, 242, { { gx = 5, gz = 8, N = 11 }, { gx = 5, gz = 8, N = 12 } }), nil)

do
    local function write(stream, value) stream[#stream + 1] = value end
    local function read(stream) local value = stream[stream.index]; stream.index = stream.index + 1; return value end
    streamWriteUInt8, streamWriteUInt16, streamWriteInt32, streamWriteString = write, write, write, write
    streamReadUInt8, streamReadUInt16, streamReadInt32, streamReadString = read, read, read, read
    local function roundTripFrame(kind, message, destination)
        local stream = { index = 1 }
        T.eq("write the " .. kind .. " frame", V.writeFrame(stream, kind, message), true)
        local decodedKind, decoded = V.readFrame(stream)
        T.eq("wire kind is preserved", decodedKind, kind)
        T.eq("consume exactly one complete view envelope", stream.index, #stream + 1)
        T.eq("deliver the decoded " .. kind .. " frame", destination[decodedKind](destination, decoded), true)
    end
    local measured = 0.543210987654321
    local init, pages, complete = V.snapshotFrames(scope, 4, 11, { { gx = 5, gz = 8, N = measured, P = 0 } })
    local wireView = V.new(scope)
    roundTripFrame("begin", init, wireView)
    roundTripFrame("chunk", pages[1], wireView)
    roundTripFrame("finish", complete, wireView)
    T.eq("encoded view preserves double precision", wireView:sample(5, 8).N, measured)
    T.eq("encoded measured zero is distinct from unknown", wireView:sample(5, 8).P, 0)
    T.eq("encoded absent nutrient remains unknown", wireView:sample(5, 8).K, nil)
    roundTripFrame("delta", V.deltaFrame(scope, 4, 12, { { gx = 5, gz = 8, remove = true } }), wireView)
    refuseDisplay(wireView, "encoded deletion retires the cell", "UNKNOWN")

    local malformed = { index = 1 }
    T.eq("hidden value is refused before touching the stream",
        V.writeFrame(malformed, "chunk", packet(4, { index = 1, rows = { { gx = 5, gz = 8, disease = 23 } } })), false)
    T.eq("refused author writes no partial frame", #malformed, 0)
    local concatenated = { index = 1 }
    T.eq("write the envelope that will be refused", V.writeFrame(concatenated, "chunk", pages[1]), true)
    concatenated[1] = 255
    local secondFrame = #concatenated + 1
    T.eq("write an independent following frame", V.writeFrame(concatenated, "begin", init), true)
    T.eq("unrecognized schema does not produce a decoded frame", V.readFrame(concatenated), nil)
    T.eq("schema refusal consumes its own envelope", concatenated.index, secondFrame)
    local nextKind, nextFrame = V.readFrame(concatenated)
    T.eq("the following frame remains readable", nextKind, "begin")
    T.eq("the next frame still contains the expected transfer", nextFrame.transfer, 4)

    g_currentMission = {}
    local link, stranger = {}, {}
    local session = { mission = g_currentMission, connection = link, epoch = scope.epoch,
        farm = scope.farm, field = scope.field, discovery = scope.discovery, active = true }
    local display = V.bindReceiver(scope, session)
    local function deliver(kind, frame, sender)
        local stream = { index = 1 }
        T.eq("serialize the authenticated display test frame", V.writeFrame(stream, kind, frame), true)
        local ok, why = display:receive(stream, sender)
        T.eq("bound receiver consumes exactly one frame", stream.index, #stream + 1)
        return ok, why
    end
    T.eq("another connection cannot open the display", deliver("begin", init, stranger), false)
    refuseDisplay(display, "foreign frame leaves display unavailable", "UNAVAILABLE")
    T.eq("bound connection can open the display", deliver("begin", init, link), true)
    T.eq("bound connection stages its full page", deliver("chunk", pages[1], link), true)
    refuseDisplay(display, "bound readout reports incomplete snapshot", "SNAPSHOT")
    T.eq("bound connection can publish", deliver("finish", complete, link), true)
    T.eq("bound readout can show its current measured value", display:sample(5, 8).N, measured)
    session.discovery = session.discovery + 1
    refuseDisplay(display, "discovery change clears the cached sample immediately", "CLOSED")
    local narrower = packet(1, { discovery = session.discovery })
    display = V.bindReceiver(narrower, session)
    T.eq("old serialized begin cannot open a new discovery scope on the same link", deliver("begin", init, link), false)
    T.eq("old serialized chunk cannot enter a new discovery scope", deliver("chunk", pages[1], link), false)
    T.eq("old serialized finish cannot make revoked cells current", deliver("finish", complete, link), false)
    refuseDisplay(display, "replayed wider scope leaves the new view unavailable", "UNAVAILABLE")
    local nextBegin, nextPages, nextEnd = V.snapshotFrames(narrower, 5, 12, { { gx = 6, gz = 8, K = 12 } })
    T.eq("the new authorized discovery can begin", deliver("begin", nextBegin, link), true)
    T.eq("the new authorized discovery can stage its rows", deliver("chunk", nextPages[1], link), true)
    T.eq("the new authorized discovery can publish", deliver("finish", nextEnd, link), true)
    T.eq("the replacement scope shows its allowed measurement", display:sample(6, 8).K, 12)
    refuseDisplay(display, "the replacement scope has no formerly visible data", "UNKNOWN")
    session.farm = scope.farm + 1
    refuseDisplay(display, "farm switch closes the displayed measurement", "CLOSED")
    session.farm = scope.farm
    T.eq("restoring the farm does not reopen the retired connection view", deliver("begin", init, link), false)
    session.discovery = scope.discovery
    display = V.bindReceiver(scope, session)
    T.eq("new subscription can open after the farm returns", deliver("begin", init, link), true)
    session.connection = stranger
    T.eq("replacement link cannot complete the old display", deliver("chunk", pages[1], stranger), false)
    refuseDisplay(display, "connection replacement leaves no readable view", "CLOSED")
end
