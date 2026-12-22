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
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/SoilSensorManager.lua, src/specializations/SFSenseConfig.lua, src/network/NetworkEvents.lua, src/network/SoilSensorEvents.lua, src/SoilFertilityManager.lua
--!text: modDesc.xml

-- The whole bar runs inside ONE function. Lua 5.1 allows 200 locals per FUNCTION,
-- and the concatenated main chunk of this spec plus its loaded modules is already at
-- that ceiling, so a dozen harness locals at top level stop the file loading at all.
local function fixtureUpvalue(fn, expected)
    local index = 1
    while true do
        local name, value = debug.getupvalue(fn, index)
        if name == nil then error("Missing test fixture upvalue: " .. expected) end
        if name == expected then return value end
        index = index + 1
    end
end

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

local function driverIn(farm, cab)
    local driving = { currentVehicle = cab }
    return {
        farmId = farm,
        stateMachine = { currentState = driving, states = { driving = driving } },
        getIsInVehicle = function() return driving.currentVehicle ~= nil end,
        getCurrentVehicle = function() return driving.currentVehicle end,
    }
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
    local client = {
        serverConnection = AT_CLIENT_FROM_SERVER,
        getServerConnection = function(self) return self.serverConnection end,
    }
    if side == "host" then g_server, g_client = recorder, client
    elseif side == "client" then g_server, g_client = nil, client
    else g_server, g_client = recorder, nil end

    local byNet, ids = {}, {}
    for _, v in ipairs(vehicles or {}) do byNet[v._netId], ids[v] = v, v._netId end
    recorder.objects, recorder.objectIds = byNet, ids
    NetworkUtil = {
        getObject = function(netId) return byNet[netId] end,
        getObjectId = function(v) return v and v._netId end,
    }

    local sm = SoilSensorManager.new()
    g_SoilFertilityManager = setmetatable({ sensorManager = sm,
        settings = { enabled = false, smartSensorEnabled = true } }, { __index = SoilFertilityManager })
    g_currentMission = {
        connectionsToPlayer = {
            [AT_HOST_FROM_FARM1] = driverIn(1, vehicles[1]),
            [AT_HOST_FROM_FARM2] = driverIn(2, vehicles[1]),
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
    g_localPlayer = driverIn(1, v)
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
    T.eq("A7 three original modes and five distinct purchase modes have wire values",
        #SoilSensorManager.MODE_FIELD, 8)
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
    local other = vehicle(25, 205)
    local a, b = vehicle(26, 206), vehicle(27, 207)
    local entryA, entryB = { object = a }, { object = b }
    local cab = { id = 28, _netId = 208,
        spec_attacherJoints = { attachedImplements = { entryA, entryB } } }
    local selected = entryA
    cab.spec_attacherJoints.selectedImplement = entryA
    a.spec_attachable, b.spec_attachable = { attacherVehicle = cab }, { attacherVehicle = cab }
    cab.getSelectedImplement = function() return selected end
    a.getAttacherVehicle = function() return cab end
    b.getAttacherVehicle = function() return cab end
    local sm5 = world("host", { cab, other, a, b })
    sitIn(cab)
    local _, prior = g_SoilFertilityManager:getSmartSensorCabState(MODE.PEST)
    T.eq("C12 the first explicit selection is A", prior, a)
    selected = entryB
    cab.spec_attacherJoints.selectedImplement = entryB
    local _, now = g_SoilFertilityManager:getSmartSensorCabState(MODE.PEST)
    T.eq("C13 the next selection follows B even though A is first", now, b)
    T.eq("C14 a stale panel click cannot request A",
        g_SoilFertilityManager:setSmartSensorCabState(MODE.PEST, true, prior), false)
    deliver(SoilSensorToggleEvent.new(205, MODE.PEST, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    deliver(SoilSensorToggleEvent.new(206, MODE.PEST, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    deliver(SoilSensorToggleEvent.new(207, MODE.PEST, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    T.eq("C15 same farm second rig cannot be toggled from this cab", sm5:isPestEnabled(25), false)
    T.eq("C16 old selection cannot apply after a server-visible selection change", sm5:isPestEnabled(26), false)
    T.eq("C17 verified selection applies with the normal echo", sm5:isPestEnabled(27), true)
    T.eq("C18 only the selected implement was echoed", #W.broadcasts, 1)
    selected = nil
    T.eq("C19 no selection with two attachments is ambiguous",
        g_SoilFertilityManager:getSmartSensorCabState(MODE.PEST), nil)
    b.getAttacherVehicle = function() return other end
    T.eq("C20 detached implement is excluded even if its old record remains",
        SoilSensorManager.resolveCabVehicle(cab), a)
end)

-- Both server entry points must use the same rules. A purchased-equipment
-- lookup can invoke a provider before the command reaches the state write.
group("server cab admission", function()
    local bare, fitted = vehicle(141, 1401, { sections = false }), vehicle(142, 1402)
    local localState = world("dedi", { bare, fitted })
    sitIn(bare)
    T.eq("direct local ON refuses a sprayer without section control",
        SoilNetworkEvents_SendSensorToggle(bare, MODE.PEST, true), false)
    T.eq("direct local refusal stores no ON flag", localState:isPestEnabled(141), false)
    T.eq("direct local refusal raises no applied message", W.warnings, 0)
    localState:setSensor(141, MODE.PEST, true)
    T.eq("local OFF can retire a switch after section control is lost",
        SoilNetworkEvents_SendSensorToggle(bare, MODE.PEST, false), true)
    T.eq("retirement clears the existing flag", localState:isPestEnabled(141), false)

    local priorUtil, priorOwner, priorItem = ConfigurationUtil, g_vehicleConfigurationManager, VehicleConfigurationItem
    local priorAreas, priorProducts = WorkAreaType, g_fillTypeManager
    ConfigurationUtil = { getConfigurationsFromXML = function() end, getDefaultConfigIdFromItems = function() return 1 end }
    g_vehicleConfigurationManager = { addConfigurationType = function() end }
    VehicleConfigurationItem = { new = function() return {} end }
    WorkAreaType = { SPRAYER = 17 }
    g_fillTypeManager = { getFillTypeByIndex = function(_, index) return { index = index, name = "LIQUIDFERTILIZER" } end }
    local duringCapabilityCheck
    T.eq("the fixture uses the actual purchased equipment verifier", SFSenseConfig.install(function(mode)
        if duringCapabilityCheck ~= nil then duringCapabilityCheck() end
        return mode == MODE.SPRAY_SENSE
    end), true)
    fitted.spec_sprayer.supportedSprayTypes = { 10 }
    fitted.processSprayerArea = function() return 0, 0 end
    fitted.spec_workArea = { workAreas = { { index = 1, type = WorkAreaType.SPRAYER,
        functionName = "processSprayerArea", processingFunction = fitted.processSprayerArea } } }
    fitted.configurations = { sfSpraySense = 1 }
    sitIn(fitted)
    T.eq("local request cannot set a purchased switch on unfitted equipment",
        SoilNetworkEvents_SendSensorToggle(fitted, MODE.SPRAY_SENSE, true), false)
    T.eq("local refusal stores no purchased stand-down", localState:isSensorEnabled(142, MODE.SPRAY_SENSE), false)

    fitted.configurations.sfSpraySense = 2
    local remoteState = world("host", { fitted, bare })
    local driver = g_currentMission.connectionsToPlayer[AT_HOST_FROM_FARM1]
    local selected = fitted
    driver.getCurrentVehicle = function() return selected end
    duringCapabilityCheck = function() selected = bare end
    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    T.eq("a capability lookup that changes the server cab selection cannot switch the old rig",
        remoteState:isSensorEnabled(142, MODE.SPRAY_SENSE), false)
    T.eq("a refused stale selection produces no authoritative echo", #W.broadcasts, 0)

    selected = fitted
    W.broadcasts = {}
    duringCapabilityCheck = nil
    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    T.eq("stable eligible purchased stand-down applies on the selected rig",
        remoteState:isSensorEnabled(142, MODE.SPRAY_SENSE), true)
    T.eq("the stable request has one authoritative echo", #W.broadcasts, 1)

    remoteState:setSensor(142, MODE.SPRAY_SENSE, false)
    W.broadcasts = {}
    local resolve = NetworkUtil.getObject
    duringCapabilityCheck = function()
        NetworkUtil.getObject = function(netId)
            if netId == 1402 then return bare end
            return resolve(netId)
        end
    end
    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    T.eq("a network slot rebind during the equipment check cannot mutate the original vehicle",
        remoteState:isSensorEnabled(142, MODE.SPRAY_SENSE), false)
    T.eq("the rebound slot is not echoed", #W.broadcasts, 0)
    NetworkUtil.getObject = resolve
    duringCapabilityCheck = nil
    local realCanSwitch = SFSenseConfig.canSwitch
    SFSenseConfig.canSwitch = function() error("provider unavailable") end
    T.ok("a failed equipment lookup is refused at the event boundary", pcall(deliver,
        SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1))
    T.eq("a failed equipment lookup changes no flag", remoteState:isSensorEnabled(142, MODE.SPRAY_SENSE), false)

    SFSenseConfig.canSwitch = realCanSwitch
    local flagWrites, appliedNotices = 0, 0
    local write, notify = remoteState.setSensor, g_SoilFertilityManager.onSensorStateApplied
    remoteState.setSensor = function(self, ...)
        flagWrites = flagWrites + 1
        return write(self, ...)
    end
    g_SoilFertilityManager.onSensorStateApplied = function(self, ...)
        appliedNotices = appliedNotices + 1
        return notify(self, ...)
    end
    local function expectNoCommit(label)
        T.eq(label .. ": zero flag writes", flagWrites, 0)
        T.eq(label .. ": zero notifications", appliedNotices, 0)
        T.eq(label .. ": zero echoes", #W.broadcasts, 0)
        write(remoteState, 142, MODE.SPRAY_SENSE, false)
        flagWrites, appliedNotices, W.broadcasts = 0, 0, {}
    end
    local driving = driver.stateMachine.currentState
    driver.getCurrentVehicle = function() return driving.currentVehicle end
    local afterEquipment = false
    duringCapabilityCheck = function() afterEquipment = true end
    NetworkUtil.getObject = function(netId)
        if afterEquipment then driving.currentVehicle = bare end
        return resolve(netId)
    end
    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    expectNoCommit("final network lookup returning old rig after driver left")
    NetworkUtil.getObject = resolve
    afterEquipment, driving.currentVehicle = false, fitted
    driver.getCurrentVehicle = function()
        if afterEquipment then fitted.configurations.sfSpraySense = 1 end
        return driving.currentVehicle
    end
    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    expectNoCommit("post-equipment cab read after bought option removed")

    fitted.configurations.sfSpraySense = 2
    afterEquipment = false
    driver.getCurrentVehicle = function() return driving.currentVehicle end
    NetworkUtil.getObject = function(netId)
        local object = resolve(netId)
        if afterEquipment then g_server.objects[netId] = bare end
        return object
    end
    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    expectNoCommit("network lookup returning the former object while changing registration")
    g_server.objects[1402], NetworkUtil.getObject = fitted, resolve
    duringCapabilityCheck = nil

    local originalUserId, otherUserId = 1410, 1411
    driver.userId = originalUserId
    local seats = { {}, { userId = otherUserId } }
    fitted.spec_enterablePassenger = { passengerSeats = seats }
    local passengerReadsAfterLookup, lastLookup = 0, false
    fitted.getPassengerSeatIndexByPlayer = function(_, userId)
        if lastLookup then passengerReadsAfterLookup = passengerReadsAfterLookup + 1 end
        for index, seat in ipairs(seats) do
            if seat.userId == userId then return index end
        end
    end

    seats[1].userId = originalUserId
    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    expectNoCommit("requester already in a passenger seat")
    seats[1].userId = nil

    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    T.eq("stable driver in a cab with another passenger can toggle", flagWrites, 1)
    T.eq("stable driver request publishes one notification", appliedNotices, 1)
    T.eq("stable driver request publishes one echo", #W.broadcasts, 1)
    write(remoteState, 142, MODE.SPRAY_SENSE, false)
    flagWrites, appliedNotices, W.broadcasts = 0, 0, {}

    afterEquipment = false
    duringCapabilityCheck = function() afterEquipment = true end
    NetworkUtil.getObject = function(netId)
        if afterEquipment then
            seats[1].userId = originalUserId
            lastLookup = true
        end
        return resolve(netId)
    end
    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    expectNoCommit("last network lookup adds a passenger seat for the old driver")
    T.eq("the final passenger check does not call the passenger getter", passengerReadsAfterLookup, 0)

    seats[1].userId, afterEquipment, lastLookup = nil, false, false
    NetworkUtil.getObject = function(netId)
        if afterEquipment then driver.userId = 1412 end
        return resolve(netId)
    end
    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    expectNoCommit("last network lookup changes the requester's user ID")
    driver.userId, NetworkUtil.getObject = originalUserId, resolve

    local passengerSpec, seatGetter = fitted.spec_enterablePassenger, fitted.getPassengerSeatIndexByPlayer
    for _, case in ipairs({
        { "entire passenger spec removed", function() fitted.spec_enterablePassenger = nil end },
        { "passenger spec and capability both removed", function()
            fitted.spec_enterablePassenger, fitted.getPassengerSeatIndexByPlayer = nil, nil
        end },
        { "seat capability removed", function() fitted.getPassengerSeatIndexByPlayer = nil end },
        { "passenger spec replaced around the same seats", function()
            fitted.spec_enterablePassenger = { passengerSeats = seats }
        end },
        { "seat list removed", function() passengerSpec.passengerSeats = nil end },
        { "seat list has a malformed row", function() passengerSpec.passengerSeats = { false } end },
        { "seat list replaced", function() passengerSpec.passengerSeats = { {} } end },
    }) do
        afterEquipment = false
        NetworkUtil.getObject = function(netId)
            if afterEquipment then case[2]() end
            return resolve(netId)
        end
        deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
        expectNoCommit("last network lookup: " .. case[1])
        fitted.spec_enterablePassenger, fitted.getPassengerSeatIndexByPlayer = passengerSpec, seatGetter
        passengerSpec.passengerSeats = seats
    end

    NetworkUtil.getObject, duringCapabilityCheck = resolve, nil
    fitted.getPassengerSeatIndexByPlayer = function(cab, userId)
        local liveSeats = cab.spec_enterablePassenger.passengerSeats
        for index = 1, #liveSeats do
            if liveSeats[index].userId == userId then return index end
        end
    end
    for _, case in ipairs({
        { "passenger capability missing its initial spec", nil },
        { "initial spec missing a seat list", {} },
        { "initial seat list has a malformed row", { passengerSeats = { false } } },
    }) do
        fitted.spec_enterablePassenger = case[2]
        T.ok(case[1] .. ": event read returns without throwing", pcall(deliver,
            SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1))
        expectNoCommit(case[1])
    end

    fitted.getPassengerSeatIndexByPlayer, fitted.spec_enterablePassenger = nil, nil
    deliver(SoilSensorToggleEvent.new(1402, MODE.SPRAY_SENSE, true), SoilSensorToggleEvent, AT_HOST_FROM_FARM1)
    T.eq("stable driver in a passengerless cab writes once", flagWrites, 1)
    T.eq("stable driver in a passengerless cab notifies once", appliedNotices, 1)
    T.eq("stable driver in a passengerless cab echoes once", #W.broadcasts, 1)

    local direct = world("dedi", { fitted })
    sitIn(fitted)
    SFSenseConfig.canSwitch = realCanSwitch
    T.eq("eligible local purchased stand-down uses the same rules",
        SoilNetworkEvents_SendSensorToggle(fitted, MODE.SPRAY_SENSE, true), true)
    T.eq("the accepted local purchased flag is stored", direct:isSensorEnabled(142, MODE.SPRAY_SENSE), true)
    ConfigurationUtil, g_vehicleConfigurationManager, VehicleConfigurationItem = priorUtil, priorOwner, priorItem
    WorkAreaType, g_fillTypeManager = priorAreas, priorProducts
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

    deliver(SoilSensorToggleEvent.new(701, MODE.DISEASE, true), SoilSensorToggleEvent, AT_CLIENT_FROM_SERVER)
    local delayed = vehicle(71, 701)
    NetworkUtil.getObject = function(netId) if netId == 701 then return delayed end end
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    sitIn(delayed)
    T.eq("F10 expired state is unavailable after object resolves", SoilNetworkEvents_IsCabSensorStateReady(delayed), false)
    T.eq("F11 object-ready use requests a refresh once", #W.sent, 1)
    T.eq("F12 repeated reads do not flood refreshes", SoilNetworkEvents_IsCabSensorStateReady(delayed), false)
    T.eq("F13 repeated reads send no additional refresh", #W.sent, 1)
    T.eq("F13b partial echo does not open cab controls",
        g_SoilFertilityManager:getSmartSensorCabState(MODE.PEST), nil)
    T.eq("F13c partial late echo is preserved without claiming complete state", sm4:isDiseaseEnabled(71), true)
    local refresh = W.sent[1]
    local replies = {}
    local hostState = SoilSensorManager.new()
    g_SoilFertilityManager.sensorManager = hostState
    g_server = {}
    local sameFarmPlayer = g_currentMission.connectionsToPlayer[AT_HOST_FROM_FARM1]
    sameFarmPlayer.getCurrentVehicle = function() return nil end
    AT_HOST_FROM_FARM1.sendEvent = function(_, event) replies[#replies + 1] = event end
    deliver(refresh, SoilSensorVehicleSyncRequest, AT_HOST_FROM_FARM1)
    T.eq("F14 refresh from outside the cab gives no reply", #replies, 0)
    sameFarmPlayer.stateMachine.currentState.currentVehicle = delayed
    sameFarmPlayer.getCurrentVehicle = function() return delayed end
    hostState:setSensor(71, MODE.PEST, true)
    hostState:setSensor(71, MODE.DISEASE, true)
    hostState:setSensor(71, MODE.MANURE_SENSE, true)
    deliver(refresh, SoilSensorVehicleSyncRequest, AT_HOST_FROM_FARM1)
    T.eq("F15 actual current cab gets one single-implement snapshot", #replies, 1)
    g_server = nil
    g_SoilFertilityManager.sensorManager = sm4
    deliver(replies[1], SoilSensorSyncEvent, AT_CLIENT_FROM_SERVER)
    T.eq("F16 authoritative reply restores readiness", SoilNetworkEvents_IsCabSensorStateReady(delayed), true)
    T.eq("F17 refresh restores original PEST ON", sm4:isPestEnabled(71), true)
    T.eq("F18 previously deferred switch reads the current server value", sm4:isDiseaseEnabled(71), true)
    T.eq("F19 late join refresh carries the purchased mode too", sm4:isSensorEnabled(71, MODE.MANURE_SENSE), true)
end)

-- Authoritative messages must keep their receiving link through object lookup.
group("sensor receive scope", function()
    local rig = vehicle(151, 1501)
    local replacement = conn(true, 12)
    local function changeLinkDuringLookup(found)
        local client = g_client
        NetworkUtil.getObject = function()
            client.serverConnection = replacement
            return found
        end
    end
    local function snapshot(pest, disease, connection)
        return deliver(SoilSensorSyncEvent.new({ { netId = 1501, pest = pest, disease = disease } }),
            SoilSensorSyncEvent, connection)
    end
    local function toggle(connection)
        return deliver(SoilSensorToggleEvent.new(1501, MODE.PEST, true),
            SoilSensorToggleEvent, connection)
    end

    local snapshotState = world("client", { rig })
    local stableLookup = NetworkUtil.getObject
    changeLinkDuringLookup(rig)
    snapshot(true, false, AT_CLIENT_FROM_SERVER)
    T.eq("lookup changing the authenticated link cannot publish a complete old mask",
        snapshotState:isPestEnabled(151), false)
    T.eq("a superseded complete mask is not queued on the replacement link",
        SoilNetworkEvents_PendingSensorSyncCount(), 0)
    NetworkUtil.getObject = stableLookup
    snapshot(false, true, replacement)
    T.eq("the replacement link can still supply its own full mask", snapshotState:isDiseaseEnabled(151), true)

    local directState = world("client", { rig })
    sitIn(rig)
    changeLinkDuringLookup(rig)
    toggle(AT_CLIENT_FROM_SERVER)
    T.eq("resolved delta cannot outlive the link that sent it", directState:isPestEnabled(151), false)
    T.eq("refused old delta produces no cab feedback", W.warnings, 0)

    local pendingState = world("client", { rig })
    stableLookup = NetworkUtil.getObject
    changeLinkDuringLookup(nil)
    toggle(AT_CLIENT_FROM_SERVER)
    T.eq("unresolved delta cannot be relabeled as coming from the new server",
        SoilNetworkEvents_PendingSensorSyncCount(), 0)
    NetworkUtil.getObject = stableLookup
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    T.eq("a rejected delta cannot turn on a later resolved rig", pendingState:isPestEnabled(151), false)

    local retryState = world("client", { rig })
    stableLookup = NetworkUtil.getObject
    NetworkUtil.getObject = function() return nil end
    snapshot(true, false, AT_CLIENT_FROM_SERVER)
    T.eq("a valid unresolved mask still queues in its owning session",
        SoilNetworkEvents_PendingSensorSyncCount(), 1)
    changeLinkDuringLookup(rig)
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    T.eq("retry cannot apply a mask if vehicle resolution changes the link", retryState:isPestEnabled(151), false)
    T.eq("retry retires the obsolete queued mask", SoilNetworkEvents_PendingSensorSyncCount(), 0)
    NetworkUtil.getObject = stableLookup
    snapshot(false, true, replacement)
    T.eq("retry retirement leaves the replacement link usable", retryState:isDiseaseEnabled(151), true)

    local interleavedState = world("client", { rig })
    stableLookup = NetworkUtil.getObject
    NetworkUtil.getObject = function() return nil end
    snapshot(true, false, AT_CLIENT_FROM_SERVER)
    NetworkUtil.getObject = function()
        g_client.serverConnection = replacement
        NetworkUtil.getObject = function() return nil end
        deliver(SoilSensorToggleEvent.new(1501, MODE.DISEASE, true), SoilSensorToggleEvent, replacement)
        return rig
    end
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    T.eq("interrupted retry cannot consume the new link's pending delta",
        SoilNetworkEvents_PendingSensorSyncCount(), 1)
    T.eq("interrupted retry did not publish the initial mask", interleavedState:isPestEnabled(151), false)
    NetworkUtil.getObject = stableLookup
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    T.eq("the new link's pending delta applies after its vehicle resolves",
        interleavedState:isDiseaseEnabled(151), true)

    local previousManagerState = world("client", { rig })
    stableLookup = NetworkUtil.getObject
    local newManager = setmetatable({ sensorManager = SoilSensorManager.new() }, { __index = SoilFertilityManager })
    NetworkUtil.getObject = function(netId)
        g_SoilFertilityManager = newManager
        return stableLookup(netId)
    end
    snapshot(true, false, AT_CLIENT_FROM_SERVER)
    T.eq("a full mask cannot write into a manager displaced by object resolution",
        previousManagerState:isPestEnabled(151), false)
    T.eq("the old full mask is not installed into its replacement manager",
        newManager.sensorManager:isPestEnabled(151), false)
    NetworkUtil.getObject = stableLookup
    snapshot(false, true, AT_CLIENT_FROM_SERVER)
    T.eq("a subsequent full mask reaches the current manager", newManager.sensorManager:isDiseaseEnabled(151), true)
end)

-- Nested receipt order is known here: the newer message completes inside the
-- older message's object lookup, before the older lookup returns.
group("sensor pending slot ownership", function()
    local rig = vehicle(152, 1502)
    local otherLink = conn(true, 13)
    local function snapshot(pest, disease, connection)
        deliver(SoilSensorSyncEvent.new({ { netId = rig._netId, pest = pest, disease = disease } }),
            SoilSensorSyncEvent, connection)
    end
    local function retry()
        SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    end
    local function seedExpiredAndQueued()
        NetworkUtil.getObject = function() return nil end
        snapshot(true, false, AT_CLIENT_FROM_SERVER)
        for _ = 1, SoilSensorSyncEvent.RETRY_LIMIT do retry() end
        snapshot(true, false, AT_CLIENT_FROM_SERVER)
        local expired = fixtureUpvalue(SoilNetworkEvents_IsCabSensorStateReady, "sfExpiredSensorSync")
        T.ok("the fixture has a refresh obligation before the interrupted retry", expired[rig._netId] ~= nil)
        return expired, expired[rig._netId]
    end

    for _, case in ipairs({
        { name = "same link, successor already applied", connection = AT_CLIENT_FROM_SERVER, pending = false },
        { name = "same link, successor still pending", connection = AT_CLIENT_FROM_SERVER, pending = true },
        { name = "different link, successor still pending", connection = otherLink, pending = true },
    }) do
        local sm = world("client", { rig })
        local resolve = NetworkUtil.getObject
        local expired, originalExpiry = seedExpiredAndQueued()
        NetworkUtil.getObject = function(netId)
            g_client.serverConnection = case.connection
            NetworkUtil.getObject = case.pending and function() return nil end or resolve
            snapshot(false, true, case.connection)
            return resolve(netId)
        end
        retry()
        T.eq(case.name .. ": the displaced mask never publishes PEST", sm:isPestEnabled(rig.id), false)
        T.eq(case.name .. ": DISEASE reflects only completed work", sm:isDiseaseEnabled(rig.id), not case.pending)
        T.eq(case.name .. ": only unresolved successor state remains queued",
            SoilNetworkEvents_PendingSensorSyncCount(), case.pending and 1 or 0)
        T.eq(case.name .. ": only the committed successor clears the refresh obligation",
            expired[rig._netId], case.pending and originalExpiry or nil)

        NetworkUtil.getObject = resolve
        if case.pending then retry() end
        T.eq(case.name .. ": the newest mask survives resolution",
            tostring(sm:isPestEnabled(rig.id)) .. "/" .. tostring(sm:isDiseaseEnabled(rig.id)), "false/true")
        T.eq(case.name .. ": the successor completes synchronization", SoilNetworkEvents_PendingSensorSyncCount(), 0)
        T.eq(case.name .. ": the cab is ready after the complete mask", SoilNetworkEvents_IsCabSensorStateReady(rig), true)
    end

    local deltas = world("client", { rig })
    local resolve = NetworkUtil.getObject
    NetworkUtil.getObject = function() return nil end
    snapshot(true, true, AT_CLIENT_FROM_SERVER)
    NetworkUtil.getObject = function(netId)
        NetworkUtil.getObject = function() return nil end
        deliver(SoilSensorToggleEvent.new(rig._netId, MODE.PEST, false),
            SoilSensorToggleEvent, AT_CLIENT_FROM_SERVER)
        return resolve(netId)
    end
    retry()
    T.eq("a newer unresolved delta updates the same pending mask in place",
        tostring(deltas:isPestEnabled(rig.id)) .. "/" .. tostring(deltas:isDiseaseEnabled(rig.id)), "false/true")
    T.eq("the merged mask is consumed after the original lookup", SoilNetworkEvents_PendingSensorSyncCount(), 0)

    local immediateState = world("client", { rig })
    resolve = NetworkUtil.getObject
    NetworkUtil.getObject = function(netId)
        NetworkUtil.getObject = resolve
        snapshot(false, true, AT_CLIENT_FROM_SERVER)
        return resolve(netId)
    end
    snapshot(true, false, AT_CLIENT_FROM_SERVER)
    T.eq("a full mask with no prior pending entry cannot overwrite a nested newer mask",
        tostring(immediateState:isPestEnabled(rig.id)) .. "/" .. tostring(immediateState:isDiseaseEnabled(rig.id)), "false/true")
    T.eq("both resolved lookups leave no queued state", SoilNetworkEvents_PendingSensorSyncCount(), 0)
end)

group("sensor receipt order before lookup", function()
    local a, b, c = vehicle(155, 1505), vehicle(156, 1506), vehicle(157, 1507)
    local function row(rig, pest, disease)
        return { netId = rig._netId, pest = pest, disease = disease }
    end
    local function snapshot(entries)
        deliver(SoilSensorSyncEvent.new(entries), SoilSensorSyncEvent, AT_CLIENT_FROM_SERVER)
    end
    local function delta(rig, mode, value)
        deliver(SoilSensorToggleEvent.new(rig._netId, mode, value), SoilSensorToggleEvent, AT_CLIENT_FROM_SERVER)
    end
    local function flags(sm, rig)
        return tostring(sm:isPestEnabled(rig.id)) .. "/" .. tostring(sm:isDiseaseEnabled(rig.id))
    end
    local function appliedNotices(rig, afterNotice)
        local notices = {}
        local manager = g_SoilFertilityManager
        local original = manager.onSensorStateApplied
        manager.onSensorStateApplied = function(self, vehicle, mode, value)
            T.eq("applied notice belongs to the receiving rig", vehicle, rig)
            notices[#notices + 1] = SoilSensorManager.MODE_FIELD[mode] .. "/" .. tostring(value)
            original(self, vehicle, mode, value)
            if afterNotice ~= nil then afterNotice(mode) end
        end
        return notices
    end

    local batch = world("client", { a, b, c })
    local resolve = NetworkUtil.getObject
    NetworkUtil.getObject = function(netId)
        NetworkUtil.getObject = resolve
        snapshot({ row(b, false, true) })
        return resolve(netId)
    end
    snapshot({ row(a, true, false), row(b, true, false), row(c, true, true) })
    T.eq("older batch's first unaffected rig applies", flags(batch, a), "true/false")
    T.eq("older unvisited row cannot reclaim a rig served by a newer mask", flags(batch, b), "false/true")
    T.eq("older batch's later unaffected rig still applies", flags(batch, c), "true/true")
    T.eq("applied masks leave no pending rows", SoilNetworkEvents_PendingSensorSyncCount(), 0)

    local batchThenDelta = world("client", { a, b, c })
    resolve = NetworkUtil.getObject
    NetworkUtil.getObject = function(netId)
        NetworkUtil.getObject = resolve
        delta(b, MODE.DISEASE, true)
        return resolve(netId)
    end
    snapshot({ row(a, true, false), row(b, true, false), row(c, true, true) })
    T.eq("partial delta on an unvisited rig preserves the independent full-mask bit",
        flags(batchThenDelta, b), "true/true")
    T.eq("the partial delta on B leaves later rig C's receipt available", flags(batchThenDelta, c), "true/true")
    T.eq("resolved nested partial plus full mask consumes the rig's slot", SoilNetworkEvents_PendingSensorSyncCount(), 0)

    local deltaThenMask = world("client", { b })
    sitIn(b)
    resolve = NetworkUtil.getObject
    NetworkUtil.getObject = function(netId)
        NetworkUtil.getObject = resolve
        snapshot({ row(b, false, true) })
        return resolve(netId)
    end
    delta(b, MODE.PEST, true)
    T.eq("older immediate delta cannot undo a newer whole mask", flags(deltaThenMask, b), "false/true")
    T.eq("the obsolete immediate delta gives no cab feedback", W.warnings, 0)
    T.eq("the newer completed mask consumes the pending row", SoilNetworkEvents_PendingSensorSyncCount(), 0)

    local pendingMask = world("client", { b })
    sitIn(b)
    resolve = NetworkUtil.getObject
    NetworkUtil.getObject = function(netId)
        NetworkUtil.getObject = function() return nil end
        snapshot({ row(b, false, true) })
        return resolve(netId)
    end
    delta(b, MODE.PEST, true)
    T.eq("an old delta cannot publish while its newer full mask is still unresolved",
        flags(pendingMask, b), "false/false")
    T.eq("the newer unresolved mask keeps its slot", SoilNetworkEvents_PendingSensorSyncCount(), 1)
    T.eq("waiting for the newer full mask produces no old delta feedback", W.warnings, 0)
    NetworkUtil.getObject = resolve
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    T.eq("retry applies the newer full mask after its rig resolves", flags(pendingMask, b), "false/true")

    local twoDeltas = world("client", { b })
    sitIn(b)
    local notices = appliedNotices(b)
    resolve = NetworkUtil.getObject
    NetworkUtil.getObject = function() return nil end
    snapshot({ row(b, false, false) })
    for _ = 1, SoilSensorSyncEvent.RETRY_LIMIT do
        SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    end
    local expired = fixtureUpvalue(SoilNetworkEvents_IsCabSensorStateReady, "sfExpiredSensorSync")
    local obligation = expired[b._netId]
    T.ok("partial update fixture has a complete-mask refresh obligation", obligation ~= nil)
    NetworkUtil.getObject = function(netId)
        NetworkUtil.getObject = resolve
        delta(b, MODE.DISEASE, true)
        return resolve(netId)
    end
    delta(b, MODE.PEST, true)
    T.eq("two ordered partial deltas retain their independent fields", flags(twoDeltas, b), "true/true")
    table.sort(notices)
    T.eq("both winning immediate modes receive exactly one applied notice",
        table.concat(notices, ","), "disease/true,pest/true")
    T.eq("partial deltas leave the complete-mask refresh obligation intact", expired[b._netId], obligation)
    T.eq("resolved partial deltas leave no pending row", SoilNetworkEvents_PendingSensorSyncCount(), 0)
    local noticeCount = #notices
    snapshot({ row(b, false, true) })
    T.eq("current complete mask replaces partial fields and satisfies refresh", flags(twoDeltas, b), "false/true")
    T.eq("valid current whole mask clears the obligation", expired[b._netId], nil)
    T.eq("complete snapshot adds no applied notices", #notices, noticeCount)

    local superseded = world("client", { b })
    sitIn(b)
    notices = appliedNotices(b)
    resolve = NetworkUtil.getObject
    NetworkUtil.getObject = function(netId)
        NetworkUtil.getObject = resolve
        delta(b, MODE.PEST, false)
        return resolve(netId)
    end
    delta(b, MODE.PEST, true)
    T.eq("latest immediate same-mode delta wins", flags(superseded, b), "false/false")
    T.eq("only the winning same-mode value receives an applied notice", table.concat(notices, ","), "pest/false")
    T.eq("same-mode publication consumes its row", SoilNetworkEvents_PendingSensorSyncCount(), 0)

    local unresolved = world("client", { b })
    sitIn(b)
    notices = appliedNotices(b)
    resolve = NetworkUtil.getObject
    NetworkUtil.getObject = function() return nil end
    delta(b, MODE.PEST, true)
    T.eq("unresolved delta has no immediate applied notice", #notices, 0)
    T.eq("unresolved delta remains pending", SoilNetworkEvents_PendingSensorSyncCount(), 1)
    NetworkUtil.getObject = resolve
    delta(b, MODE.DISEASE, true)
    T.eq("later immediate delta also publishes the previously waiting value", flags(unresolved, b), "true/true")
    T.eq("previously waiting mode stays silent when published", table.concat(notices, ","), "disease/true")
    T.eq("publication consumes the merged pending row", SoilNetworkEvents_PendingSensorSyncCount(), 0)

    local sameMode = world("client", { b })
    sitIn(b)
    resolve = NetworkUtil.getObject
    NetworkUtil.getObject = function(netId)
        NetworkUtil.getObject = function() return nil end
        delta(b, MODE.PEST, false)
        return resolve(netId)
    end
    delta(b, MODE.PEST, true)
    T.eq("older lookup finishing after an unresolved newer delta applies the latest value", flags(sameMode, b), "false/false")
    T.eq("the superseded mode delta gives no cab feedback", W.warnings, 0)
    T.eq("the resolved rig has no remaining partial entry", SoilNetworkEvents_PendingSensorSyncCount(), 0)

    for _, case in ipairs({
        { "newer same-mode delta", function()
            delta(b, MODE.DISEASE, false)
        end, "pest/true,disease/false", "true/false", 0 },
        { "newer full mask", function()
            snapshot({ row(b, true, false) })
        end, "pest/true", "true/false", 0 },
        { "newer unresolved same-mode delta", function()
            NetworkUtil.getObject = function() return nil end
            delta(b, MODE.DISEASE, false)
        end, "pest/true", "true/true", 1 },
        { "newer independent mode", function()
            delta(b, MODE.NUTRIENT, true)
        end, "pest/true,nutrient/true,disease/true", "true/true", 0 },
        { "new receiving connection", function()
            g_client.serverConnection = {}
        end, "pest/true", "true/true", 0 },
    }) do
        local dispatch = world("client", { b })
        sitIn(b)
        notices = appliedNotices(b, function(mode)
            if mode == MODE.PEST then case[2]() end
        end)
        resolve = NetworkUtil.getObject
        NetworkUtil.getObject = function(netId)
            NetworkUtil.getObject = resolve
            delta(b, MODE.DISEASE, true)
            return resolve(netId)
        end
        delta(b, MODE.PEST, true)
        T.eq(case[1] .. " during feedback leaves only current notices", table.concat(notices, ","), case[3])
        T.eq(case[1] .. " during feedback preserves current flags", flags(dispatch, b), case[4])
        T.eq(case[1] .. " during feedback preserves queue ownership", SoilNetworkEvents_PendingSensorSyncCount(), case[5])
    end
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

    local v4 = vehicle(94, 904)
    local sm4 = world("client", {})
    deliver(SoilSensorSyncEvent.new({
        { netId = 904, pest = true, disease = true, slurrySense = true, manureSense = true },
    }), SoilSensorSyncEvent, AT_CLIENT_FROM_SERVER)
    NetworkUtil.getObject = function(n) if n == 904 then return v4 end end
    deliver(SoilSensorToggleEvent.new(904, MODE.PEST, false), SoilSensorToggleEvent, AT_CLIENT_FROM_SERVER)
    SoilNetworkEvents_UpdatePendingSensorSync(SoilSensorSyncEvent.RETRY_MS)
    T.eq("I9 object resolved before echo and old snapshot cannot restore ON", sm4:isPestEnabled(94), false)
    T.eq("I10 reconciled snapshot still supplies disease", sm4:isDiseaseEnabled(94), true)
    T.eq("I11 slurry stand-down survives the snapshot wire", sm4:isSensorEnabled(94, MODE.SLURRY_SENSE), true)
    T.eq("I12 manure stand-down survives the snapshot wire", sm4:isSensorEnabled(94, MODE.MANURE_SENSE), true)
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
