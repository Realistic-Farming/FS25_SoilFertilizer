-- SF-2058-sensor_controls_spec_test.lua - 2058 slice 2: the three Smart Sensors become
-- operable, truthful and server-owned.
--
-- THE GAP. SoilSensorManager implemented togglePest/Disease/Nutrient and HookManager gated
-- the section shutoff on exactly those three flags, but SF_VEHICLE_SPECS declared nine
-- actions with no sensor among them and modDesc declared twelve with none either, so the
-- advertised switches had no player action at all. The panel meanwhile showed See and Spray's
-- purchased pest/disease/WEED flags, a different triple from a different system than the one
-- deciding whether a nozzle shuts.
--
-- WHAT THIS BAR COVERS, and every one of these was a defect found in review before commit:
--   A  the manager's mode contract, including a mode outside the three storing NOTHING
--   B  the keypress REQUESTS a value and does not mutate local state, and says so when the
--      implement has no sections for a sensor to switch
--   C  the server applies, enforces the own-farm rule, and echoes to EVERY client INCLUDING
--      the origin. Excluding the origin left the one peer that asked as the only peer never
--      told, deciding differently from everyone else
--   D  a client applies the echo and never rebroadcasts
--   E  an unresolved vehicle HOLDS the value instead of losing it, by one gate that requires
--      the object AND its id, because getSensors ASSIGNS by that id and a nil key raises
--   F  the join snapshot: batched rather than silently trimmed at 255, refused outright when
--      a client sends it to a server, and retried for a bounded interval
--   G  the held table is cleared at mission unload, or a reused network id could switch a
--      sensor on in a session that must start with every switch off
--   H  the optional bindings are declared without taking existing default chords
--
-- WHAT THIS BAR CANNOT PROVE: that a real cab binding fires, that two real peers suppress the
-- same sections, that the retry outlasts real vehicle streaming, or anything about the 2 m
-- local decision, which is the grid slice. Those are Tina's cells.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/SoilSensorManager.lua, src/network/NetworkEvents.lua, src/SoilFertilityManager.lua
--!text: modDesc.xml

-- The whole bar runs inside ONE function. Lua 5.1 allows 200 locals per FUNCTION,
-- and the concatenated main chunk of this spec plus its loaded modules is already at
-- that ceiling, so a dozen harness locals at top level stop the file loading at all.
local function sfRunBar()

local MODE = SoilSensorManager.MODE
local INFO, WARN = {}, {}
SoilLogger.info = function(fmt, ...) INFO[#INFO + 1] = string.format(fmt, ...) end
SoilLogger.debug = function() end
SoilLogger.warning = function(fmt, ...) WARN[#WARN + 1] = string.format(fmt, ...) end

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- ── connections, as MAINT-85 models them from the engine ────────────────────
local function conn(isServer, streamId)
    return {
        isServer = isServer, streamId = streamId,
        getIsServer = function(self) return self.isServer end,
        getIsClient = function(self) return not self.isServer end,
        getIsLocal = function(self) return self.streamId == 0 end,
    }
end
local AT_HOST_FROM_FARM1 = conn(false, 7)
local AT_HOST_FROM_FARM2 = conn(false, 8)
local AT_CLIENT_FROM_SERVER = conn(true, 1)

--- The engine's delivery: write on the sender, read (which runs) on the receiver.
local function deliver(event, class, connection)
    local s = _sfMockStream()
    event:writeStream(s, connection)
    local dst = class.emptyNew()
    dst:readStream(s, connection)
    return dst
end

-- ── the world ───────────────────────────────────────────────────────────────
local W = {}

--- A sprayer. `sections` false gives an implement with no variable work width, which is
--- the shape HookManager's Gate 3 refuses, so no sensor can ever switch its nozzles.
local function vehicle(id, netId, opts)
    opts = opts or {}
    local v = { id = id, _netId = netId }
    if opts.sections ~= false then
        v.spec_variableWorkWidth = { sections = { {}, {} } }
    end
    v.spec_sprayer = {}
    if opts.noId then v.id = nil end
    return v
end

--- side: "host" is both server and client, "client" is a pure client, "dedi" is server only.
local function world(side, vehicles)
    W.broadcasts, W.sent, W.warnings = {}, {}, 0
    local recorder = {
        broadcastEvent = function(_, ev, sendLocal, ignore)
            W.broadcasts[#W.broadcasts + 1] = { ev = ev, sendLocal = sendLocal, ignore = ignore }
        end,
    }
    AT_CLIENT_FROM_SERVER.sendEvent = function(_, ev) W.sent[#W.sent + 1] = ev end
    local client = { getServerConnection = function() return AT_CLIENT_FROM_SERVER end }
    if side == "host" then g_server, g_client = recorder, client
    elseif side == "client" then g_server, g_client = nil, client
    else g_server, g_client = recorder, nil end

    local byNet = {}
    for _, v in ipairs(vehicles or {}) do byNet[v._netId] = v end
    NetworkUtil = {
        getObject = function(netId) return byNet[netId] end,
        getObjectId = function(v) return v and v._netId end,
    }

    local sm = SoilSensorManager.new()
    g_SoilFertilityManager = setmetatable({ sensorManager = sm,
        settings = { enabled = false, smartSensorEnabled = true } }, { __index = SoilFertilityManager })
    g_currentMission = {
        connectionsToPlayer = {
            [AT_HOST_FROM_FARM1] = { farmId = 1 },
            [AT_HOST_FROM_FARM2] = { farmId = 2 },
        },
        hud = { showBlinkingWarning = function() W.warnings = W.warnings + 1 end },
        getPlayerByConnection = function(self, c) return self.connectionsToPlayer[c] end,
        getFarmId = function(self, c) local p = self.connectionsToPlayer[c]; return p and p.farmId end,
        -- Farm 1 owns every vehicle in these rows unless the row says otherwise.
        accessHandler = { canFarmAccess = function(_, farmId) return farmId == 1 end },
        vehicleSystem = { vehicles = vehicles or {} },
    }
    if SoilNetworkEvents_ClearPendingSensorSync then SoilNetworkEvents_ClearPendingSensorSync() end
    return sm
end

--- Put the local player in a vehicle, which is what getSensorVehicle resolves.
local function sitIn(v)
    g_localPlayer = {
        farmId = 1,
        getIsInVehicle = function() return v ~= nil end,
        getCurrentVehicle = function() return v end,
    }
end

-- ══════════════════════════════════════════════════════════
-- A. the manager's mode contract
-- ══════════════════════════════════════════════════════════
group("A", function()
    local sm = world("host", {})
    T.eq("A1 every switch starts OFF", sm:isSensorEnabled(1, MODE.PEST), false)
    T.eq("A2 setSensor stores and reports what it stored", sm:setSensor(1, MODE.PEST, true), true)
    T.eq("A3 and the read agrees", sm:isSensorEnabled(1, MODE.PEST), true)
    T.eq("A4 the three modes are independent",
        tostring(sm:isSensorEnabled(1, MODE.DISEASE)) .. "/" .. tostring(sm:isSensorEnabled(1, MODE.NUTRIENT)),
        "false/false")
    T.eq("A5 NAMED: a mode outside the three stores NOTHING and says so with nil",
        sm:setSensor(1, 99, true), nil)
    T.eq("A6 and reading an unknown mode is false, never an error",
        sm:isSensorEnabled(1, 99), false)
    T.eq("A7 the mode field map covers exactly three", #SoilSensorManager.MODE_FIELD, 3)
end)

-- ══════════════════════════════════════════════════════════
-- B. the keypress requests, it does not mutate
-- ══════════════════════════════════════════════════════════
group("B", function()
    local v = vehicle(11, 101)
    local sm = world("client", { v })
    sitIn(v)
    g_SoilFertilityManager:onSensorPestInput()
    T.eq("B1 [reached] the keypress sent exactly one event", #W.sent, 1)
    T.eq("B2 NAMED: and did NOT change local state, so a client cannot show ON for a change"
         .. " the server has not accepted", sm:isSensorEnabled(11, MODE.PEST), false)
    T.eq("B3 the event carries the REQUESTED VALUE, not a toggle", W.sent[1].value, true)
    T.eq("B4 for the right mode", W.sent[1].mode, MODE.PEST)
    T.eq("B5 and the vehicle's NETWORK id, never its local id", W.sent[1].vehicleNetId, 101)

    -- The request is the negation of the CURRENT state, so two presses ask for ON then OFF.
    sm:setSensor(11, MODE.PEST, true)
    W.sent = {}
    g_SoilFertilityManager:onSensorPestInput()
    T.eq("B6 with the switch on, the next press asks for OFF", W.sent[1].value, false)

    -- ELIGIBILITY: no variable work width means no sensor can ever switch a nozzle.
    local bare = vehicle(12, 102, { sections = false })
    local sm2 = world("client", { bare })
    sitIn(bare)
    g_SoilFertilityManager:onSensorDiseaseInput()
    T.eq("B7 NAMED: an implement with no sections sends NOTHING", #W.sent, 0)
    T.ok("B8 NAMED: and the player is told, rather than pressing a key that does nothing"
         .. " for ever", W.warnings > 0)
    T.eq("B9 and no state changed", sm2:isSensorEnabled(12, MODE.DISEASE), false)

    local present = vehicle(13, 103)
    local sm3 = world("client", { present, v })
    local fm = g_SoilFertilityManager
    sitIn(present)
    local active, selected = fm:getSmartSensorCabState(MODE.DISEASE)
    T.eq("B10 the panel reads acknowledged OFF", active, false)
    T.eq("B11 the panel captures the selected implement", selected, present)
    T.eq("B12 explicit OFF while already OFF sends nothing",
        fm:setSmartSensorCabState(MODE.DISEASE, false, selected), false)
    T.eq("B13 explicit ON requests a change", fm:setSmartSensorCabState(MODE.DISEASE, true, selected), true)
    T.eq("B14 the panel still shows OFF before echo", sm3:isDiseaseEnabled(present.id), false)
    sitIn(v)
    T.eq("B15 a stale click must not switch a different implement",
        fm:setSmartSensorCabState(MODE.DISEASE, true, selected), false)
    T.eq("B16 only one explicit request was sent", #W.sent, 1)
end)

-- A disabled master option must not arm a switch that appears active when re-enabled.
group("B-master-disabled", function()
    local v = vehicle(14, 104)
    local sm = world("client", { v })
    g_SoilFertilityManager.settings.smartSensorEnabled = false
    sitIn(v)
    W.sent = {}
    local beforeWarnings = W.warnings
    g_SoilFertilityManager:onSensorPestInput()
    T.eq("B17 a key request is refused while the master sensor setting is off", #W.sent, 0)
    T.eq("B18 refusal leaves the local switch off", sm:isPestEnabled(v.id), false)
    T.ok("B19 the player gets the disabled-setting feedback", W.warnings > beforeWarnings)
    T.eq("B20 settings-panel state requests are refused too",
        g_SoilFertilityManager:setSmartSensorCabState(MODE.PEST, true, v), false)
    T.eq("B21 and do not enqueue another event", #W.sent, 0)
end)

-- ══════════════════════════════════════════════════════════
-- C. the server: authority, and the echo that reaches the origin
-- ══════════════════════════════════════════════════════════
group("C", function()
    local v = vehicle(21, 201)
    local sm = world("host", { v })
    sitIn(nil)
    deliver(SoilSensorToggleEvent.new(201, MODE.DISEASE, true), SoilSensorToggleEvent,
        AT_HOST_FROM_FARM1)
    T.eq("C1 the server applied the farm owner's request", sm:isSensorEnabled(21, MODE.DISEASE), true)
    T.eq("C2 [reached] and rebroadcast once", #W.broadcasts, 1)
    T.eq("C3 NAMED: with NO ignored connection, so the client that asked is told too."
         .. " Excluding it left the asking peer the only one still OFF",
        W.broadcasts[1].ignore, nil)
    T.eq("C4 and the echo carries the stored value", W.broadcasts[1].ev.value, true)

    -- Another farm may not switch this farm's nozzles.
    local sm2 = world("host", { vehicle(22, 202) })
    deliver(SoilSensorToggleEvent.new(202, MODE.PEST, true), SoilSensorToggleEvent,
        AT_HOST_FROM_FARM2)
    T.eq("C5 NAMED: a different farm's request is refused", sm2:isSensorEnabled(22, MODE.PEST), false)
    T.eq("C6 and nothing is broadcast for it", #W.broadcasts, 0)

    -- A malformed mode applies nothing and is logged.
    local sm3 = world("host", { vehicle(23, 203) })
    WARN = {}
    deliver(SoilSensorToggleEvent.new(203, 99, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    T.eq("C7 an unknown mode applies nothing", sm3:isSensorEnabled(23, MODE.PEST), false)
    T.ok("C8 and is warned about", #WARN > 0)
    T.eq("C9 and is not echoed", #W.broadcasts, 0)

    local unsupported = vehicle(24, 204, { sections = false })
    local sm4 = world("host", { unsupported })
    deliver(SoilSensorToggleEvent.new(204, MODE.PEST, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    T.eq("C10 bypassing the cab must not arm unsupported equipment", sm4:isPestEnabled(24), false)
    T.eq("C11 refusal must not echo fictional ON", #W.broadcasts, 0)

    local disabled = vehicle(25, 205)
    local sm5 = world("host", { disabled })
    g_SoilFertilityManager.settings.smartSensorEnabled = false
    deliver(SoilSensorToggleEvent.new(205, MODE.PEST, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    T.eq("C12 server refuses a remote toggle while Smart Sensors are disabled",
        sm5:isPestEnabled(disabled.id), false)
    T.eq("C13 disabled toggle is not echoed", #W.broadcasts, 0)
end)

-- ══════════════════════════════════════════════════════════
-- D. the client applies and does not rebroadcast
-- ══════════════════════════════════════════════════════════
group("D", function()
    local v = vehicle(31, 301)
    local sm = world("client", { v })
    sitIn(v)
    deliver(SoilSensorToggleEvent.new(301, MODE.NUTRIENT, true), SoilSensorToggleEvent,
        AT_CLIENT_FROM_SERVER)
    T.eq("D1 the client applied the server's echo", sm:isSensorEnabled(31, MODE.NUTRIENT), true)
    T.eq("D2 NAMED: and did not rebroadcast, so there is no echo loop", #W.broadcasts, 0)
    T.ok("D3 the player in that vehicle is told on the APPLY, not on the request",
        W.warnings > 0)
    local fake = conn(true, 4)
    deliver(SoilSensorToggleEvent.new(301, MODE.NUTRIENT, false), SoilSensorToggleEvent, fake)
    deliver(SoilSensorToggleEvent.new(399, MODE.PEST, true), SoilSensorToggleEvent, fake)
    T.eq("D4 a different connection with server-shaped flags cannot change the UI",
        sm:isNutrientEnabled(31), true)
    T.eq("D5 a foreign toggle cannot enter pending delivery", SoilNetworkEvents_PendingSensorSyncCount(), 0)
    local badSync = deliver(SoilSensorSyncEvent.new({
        { netId = 301, pest = true, disease = true, nutrient = false },
    }), SoilSensorSyncEvent, fake)
    T.eq("D6 foreign snapshot is refused before apply", badSync.refused, "WRONG_SIDE")
    T.eq("D7 only the server connection may change resolved snapshot state", sm:isPestEnabled(31), false)
end)

-- ══════════════════════════════════════════════════════════
-- E. an unresolved vehicle holds the value
-- ══════════════════════════════════════════════════════════
group("E", function()
    -- Nothing registered for net id 401 at all.
    local sm = world("client", {})
    deliver(SoilSensorToggleEvent.new(401, MODE.PEST, true), SoilSensorToggleEvent,
        AT_CLIENT_FROM_SERVER)
    T.eq("E1 NAMED: a toggle for a vehicle that has not streamed in is HELD, not lost",
        SoilNetworkEvents_PendingSensorSyncCount(), 1)

    -- The crash case: the object exists but its id is not ready. getSensors ASSIGNS by that
    -- id, so a nil key raises "table index is nil" rather than degrading.
    local half = vehicle(41, 402, { noId = true })
    local sm2 = world("client", { half })
    local ok = pcall(function()
        deliver(SoilSensorToggleEvent.new(402, MODE.PEST, true), SoilSensorToggleEvent,
            AT_CLIENT_FROM_SERVER)
    end)
    T.ok("E2 NAMED: an object WITHOUT an id does not raise", ok)
    T.eq("E3 and is held like any other unresolved vehicle",
        SoilNetworkEvents_PendingSensorSyncCount(), 1)

    -- SUPERSEDE: a later authoritative value replaces the held one, so an old ON cannot
    -- reappear once the vehicle finally resolves.
    deliver(SoilSensorToggleEvent.new(402, MODE.PEST, false), SoilSensorToggleEvent,
        AT_CLIENT_FROM_SERVER)
    T.eq("E4 still one held entry, updated rather than duplicated",
        SoilNetworkEvents_PendingSensorSyncCount(), 1)
    half.id = 41
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    T.eq("E5 NAMED: when it resolves, the LATEST value applies, not the stale ON",
        sm2:isSensorEnabled(41, MODE.PEST), false)
    T.eq("E6 and the entry is released", SoilNetworkEvents_PendingSensorSyncCount(), 0)
end)

-- ══════════════════════════════════════════════════════════
-- F. the join snapshot
-- ══════════════════════════════════════════════════════════
group("F", function()
    local a, b, c = vehicle(51, 501), vehicle(52, 502), vehicle(53, 503)
    local sm = world("host", { a, b, c })
    sm:setSensor(51, MODE.PEST, true)
    sm:setSensor(53, MODE.NUTRIENT, true)
    W.sentToConn = {}
    local target = { sendEvent = function(_, ev) W.sentToConn[#W.sentToConn + 1] = ev end }
    SoilNetworkEvents_SendSensorStatesFull(target)
    T.eq("F1 one snapshot event is sent", #W.sentToConn, 1)
    T.eq("F2 NAMED: only vehicles with a switch ON are carried, since OFF is the default",
        #W.sentToConn[1].entries, 2)

    -- Over the count byte's ceiling: batched, and nothing dropped.
    local many = {}
    for i = 1, 260 do many[#many + 1] = vehicle(1000 + i, 2000 + i) end
    local sm2 = world("host", many)
    for i = 1, 260 do sm2:setSensor(1000 + i, MODE.PEST, true) end
    W.sentToConn = {}
    SoilNetworkEvents_SendSensorStatesFull(target)
    -- Counted AFTER a round trip, not off the event object. Counting #ev.entries on the
    -- object in hand measures the sender's INTENT: the writer's refusal happens during
    -- writeStream, so a build that sent one over-long batch still showed 260 here while
    -- nothing crossed the wire. The mutation gate caught that, and this is the fix.
    -- Decoded on the CLIENT side, which is the real direction: the server sends these
    -- and a client receives them. Delivering to a host would be refused by the
    -- receiver-side guard, correctly, and F5 below is the row for that.
    local carried = 0
    local savedServer = g_server
    g_server = nil
    for _, ev in ipairs(W.sentToConn) do
        local got = deliver(ev, SoilSensorSyncEvent, AT_CLIENT_FROM_SERVER)
        carried = carried + #(got.entries or {})
    end
    g_server = savedServer
    T.eq("F3 NAMED: 260 switched-on vehicles are sent in TWO batches", #W.sentToConn, 2)
    T.eq("F4 NAMED: and all 260 SURVIVE THE WIRE, where the old clamp dropped five"
        .. " silently", carried, 260)

    -- The negative row: a CLIENT must not be able to push state to a SERVER.
    local sm3 = world("host", { vehicle(61, 601) })
    local ev = SoilSensorSyncEvent.new({
        { netId = 601, pest = true, disease = true, nutrient = true },
    })
    local got = deliver(ev, SoilSensorSyncEvent, AT_HOST_FROM_FARM1)
    T.eq("F5 NAMED: a client-origin snapshot is REFUSED on the server, so it cannot go round"
         .. " the farm authority the toggle enforces", got.refused, "WRONG_SIDE")
    T.eq("F6 and nothing was applied", sm3:isSensorEnabled(61, MODE.PEST), false)

    -- Held entries, then retry, then give up with an honest log.
    local sm4 = world("client", {})
    deliver(SoilSensorSyncEvent.new({ { netId = 701, pest = true, disease = false, nutrient = false } }),
        SoilSensorSyncEvent, AT_CLIENT_FROM_SERVER)
    T.eq("F7 an entry whose vehicle is absent is held for retry",
        SoilNetworkEvents_PendingSensorSyncCount(), 1)
    INFO, WARN = {}, {}
    for _ = 1, SoilSensorSyncEvent.RETRY_LIMIT do
        SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    end
    T.eq("F8 the retry gives up after its documented limit",
        SoilNetworkEvents_PendingSensorSyncCount(), 0)
    local saidIncomplete = false
    for _, w in ipairs(WARN) do
        if string.find(w, "INCOMPLETE", 1, true) then saidIncomplete = true end
    end
    T.ok("F9 NAMED: and says INCOMPLETE rather than reporting a completed sync", saidIncomplete)
end)

-- ══════════════════════════════════════════════════════════
-- I. BOTH messages pending for the SAME unresolved vehicle
-- ══════════════════════════════════════════════════════════
--
-- The snapshot and a toggle can both be in flight for one vehicle that has not
-- streamed in: the client's connection exists before its full sync completes, so a
-- toggle broadcast during the handshake reaches it either side of the snapshot. The
-- held entry used to be ASSIGNED wholesale by the snapshot, so in one of those two
-- orders a stale ON beat a newer OFF.
group("I", function()
    -- ORDER 1: snapshot first, then the newer toggle.
    local v = vehicle(91, 901)
    local sm = world("client", {})
    deliver(SoilSensorSyncEvent.new({
        { netId = 901, pest = true, disease = true, nutrient = false },
    }), SoilSensorSyncEvent, AT_CLIENT_FROM_SERVER)
    deliver(SoilSensorToggleEvent.new(901, MODE.PEST, false), SoilSensorToggleEvent,
        AT_CLIENT_FROM_SERVER)
    T.eq("I1 one held entry for the vehicle, not two",
        SoilNetworkEvents_PendingSensorSyncCount(), 1)
    NetworkUtil.getObject = function(n) if n == 901 then return v end end
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    T.eq("I2 NAMED: the newer toggle wins for its own mode", sm:isSensorEnabled(91, MODE.PEST), false)
    T.eq("I3 NAMED: and the snapshot still supplies the mode the toggle never named",
        sm:isSensorEnabled(91, MODE.DISEASE), true)

    -- ORDER 2: the toggle arrives FIRST, then the older snapshot. This is the order
    -- the wholesale assignment got wrong.
    local v2 = vehicle(92, 902)
    local sm2 = world("client", {})
    deliver(SoilSensorToggleEvent.new(902, MODE.PEST, false), SoilSensorToggleEvent,
        AT_CLIENT_FROM_SERVER)
    deliver(SoilSensorSyncEvent.new({
        { netId = 902, pest = true, disease = true, nutrient = false },
    }), SoilSensorSyncEvent, AT_CLIENT_FROM_SERVER)
    T.eq("I4 still one held entry", SoilNetworkEvents_PendingSensorSyncCount(), 1)
    NetworkUtil.getObject = function(n) if n == 902 then return v2 end end
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    T.eq("I5 NAMED: the toggle STILL wins, where the snapshot used to overwrite it"
         .. " and bring a stale ON back", sm2:isSensorEnabled(92, MODE.PEST), false)
    T.eq("I6 and the untouched mode still comes from the snapshot",
        sm2:isSensorEnabled(92, MODE.DISEASE), true)
    T.eq("I7 and a mode neither message turned on stays off",
        sm2:isSensorEnabled(92, MODE.NUTRIENT), false)

    -- TWO DIFFERENT MODES toggled while unresolved: both must survive the snapshot.
    local v3 = vehicle(93, 903)
    local sm3 = world("client", {})
    deliver(SoilSensorToggleEvent.new(903, MODE.PEST, true), SoilSensorToggleEvent,
        AT_CLIENT_FROM_SERVER)
    deliver(SoilSensorToggleEvent.new(903, MODE.NUTRIENT, true), SoilSensorToggleEvent,
        AT_CLIENT_FROM_SERVER)
    deliver(SoilSensorSyncEvent.new({
        { netId = 903, pest = false, disease = false, nutrient = false },
    }), SoilSensorSyncEvent, AT_CLIENT_FROM_SERVER)
    NetworkUtil.getObject = function(n) if n == 903 then return v3 end end
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    T.eq("I8 NAMED: two separately toggled modes both survive an all-off snapshot",
        tostring(sm3:isSensorEnabled(93, MODE.PEST)) .. "/"
        .. tostring(sm3:isSensorEnabled(93, MODE.NUTRIENT)), "true/true")
end)

-- Exercise the shipped handshake caller and the shipped manager update consumer rather
-- than only calling the sender and pending retry helpers directly.
group("J-real-join-and-update-wiring", function()
    local v = vehicle(94, 904)
    local serverSM = world("host", { v })
    serverSM:setSensor(v.id, MODE.DISEASE, true)
    local priorMaskFull = SoilNetworkEvents_SendScoutingMaskFull
    SoilNetworkEvents_SendScoutingMaskFull = function() end
    local sent = {}
    local join = { sendEvent = function(_, event) sent[#sent + 1] = event end }
    SoilRequestFullSyncEvent.new():run(join)
    SoilNetworkEvents_SendScoutingMaskFull = priorMaskFull
    local snapshot
    for _, event in ipairs(sent) do
        if event.entries ~= nil then snapshot = event end
    end
    T.ok("J1 actual full-sync request dispatches a sensor snapshot to the joining connection",
        snapshot ~= nil)

    local clientSM = world("client", {})
    deliver(snapshot, SoilSensorSyncEvent, AT_CLIENT_FROM_SERVER)
    T.eq("J2 actual receiver holds a late-join entry until its vehicle streams",
        SoilNetworkEvents_PendingSensorSyncCount(), 1)
    NetworkUtil.getObject = function(netId) if netId == 904 then return v end end
    local manager = g_SoilFertilityManager
    manager.settings.enabled = false
    manager._updateRateKeyPresence = function() end
    manager._updateDeferredInit = function() end
    local oldContext = SoilContextInput
    SoilContextInput = {
        record = function() return {} end,
        resetAdmission = function() end,
    }
    manager:update(SoilSensorSyncEvent.RETRY_MS)
    SoilContextInput = oldContext
    T.eq("J3 real SoilFertilityManager:update drains the held late-join row",
        clientSM:isDiseaseEnabled(v.id), true)
    T.eq("J4 manager update retires the resolved row", SoilNetworkEvents_PendingSensorSyncCount(), 0)
end)

-- ══════════════════════════════════════════════════════════
-- G. the held table does not outlive the mission
-- ══════════════════════════════════════════════════════════
group("G", function()
    local sm = world("client", {})
    deliver(SoilSensorToggleEvent.new(801, MODE.PEST, true), SoilSensorToggleEvent,
        AT_CLIENT_FROM_SERVER)
    T.eq("G1 [reached] an entry is held", SoilNetworkEvents_PendingSensorSyncCount(), 1)
    -- SoilContextInput is an UNRELATED dependency of delete, retired further down the
    -- same function than the clear this row is about. Stubbing it lets the row reach the
    -- real delete; the pending clear itself is NOT stubbed, which is the whole point.
    local savedCtx = SoilContextInput
    SoilContextInput = SoilContextInput or {
        record = function() return {} end,
        retire = function() end,
        resetAdmission = function() end,
    }
    g_SoilFertilityManager:delete()
    SoilContextInput = savedCtx
    T.eq("G2 NAMED: mission unload clears it, so a REUSED network id in the next session"
         .. " cannot switch a sensor on in a session that must start OFF",
        SoilNetworkEvents_PendingSensorSyncCount(), 0)
end)

-- ══════════════════════════════════════════════════════════
-- H. the bindings can be assigned without shipping contested defaults
-- ══════════════════════════════════════════════════════════
do
    local md = SOURCE_TEXT["modDesc.xml"]
    T.ok("H1 [reached] modDesc was loaded", type(md) == "string" and #md > 500)
    for _, name in ipairs({ "SF_SENSOR_PEST", "SF_SENSOR_DISEASE", "SF_SENSOR_NUTRIENT" }) do
        T.ok("H2 " .. name .. " is declared as an action",
            md:find('<action name="' .. name .. '"', 1, true) ~= nil)
        local blk = md:match('<actionBinding action="' .. name .. '">(.-)</actionBinding>')
        T.eq("H3 " .. name .. " leaves existing keyboard and gamepad chords alone", blk, nil)
    end
end
end

sfRunBar()
