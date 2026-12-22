-- SF-1241-mask_delta_log_test.lua - the scouting mask delta log line (#1241)
--
-- SoilScoutingBridge.sendFarmDelta runs for every newly scouted cell while a
-- teammate of the same farm is connected. It printed SF22_MASK_DELTA_SENT at
-- info level each time, so the log filled while a player walked a field. The
-- line is now a debug line; the delta is still sent to every remote teammate.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/SpatialScouting.lua, src/integrations/SoilScoutingBridge.lua, src/network/NetworkEvents.lua, src/PlannedCrop.lua

FarmManager = FarmManager or { FARM_ID_SEND_NUM_BITS = 4, MAX_NUM_FARMS = 8 }

local S = SpatialScouting
local B = SoilScoutingBridge

local function capture(fn)
    local lines, real = {}, print
    print = function(...)
        local t = {}
        for k = 1, select("#", ...) do t[k] = tostring((select(k, ...))) end
        lines[#lines + 1] = table.concat(t, " ")
    end
    local ok, err = pcall(fn)
    print = real
    if not ok then error(err, 0) end
    return table.concat(lines, "\n")
end

local function newMask()
    local m = S.new()
    m:arm({ available = true, readValueAtWorld = function() return 40 end, writeValueAtWorld = function() end })
    return m
end

local function setup(debugOn)
    local sent = {}
    local function conn() return {
        isConnected = true, isReadyForEvents = true,
        getIsLocal = function() return false end,
        sendEvent = function(_self, ev) sent[#sent + 1] = ev end,
    } end
    local users = { { id = 11, connection = conn() }, { id = 12, connection = conn() } }
    g_server = {}
    g_currentMission = { userManager = { getUsers = function() return users end } }
    g_farmManager = { getFarmByUserId = function() return { farmId = 1 } end }
    g_SoilFertilityManager = { settings = { debugMode = debugOn } }
    local m = newMask()
    m:noteWalk(1, 5, "10", 100, 12, 0, 0)
    return m, sent
end

local function teardown()
    g_server = nil
    g_currentMission = nil
    g_farmManager = nil
    g_SoilFertilityManager = nil
end

local list = { { fieldId = 5, cellKey = "10" } }

do -- A: debug mode off: nothing printed, both teammates still get the delta
    local m, sent = setup(false)
    local out = capture(function() B.sendFarmDelta(m, 1, list) end)
    T.ok("A1: no SF22_MASK_DELTA_SENT line with debug mode off", not out:find("SF22_MASK_DELTA_SENT", 1, true))
    T.eq("A2: nothing at all is printed with debug mode off", out, "")
    T.eq("A3: both remote teammates still get one event", #sent, 2)
    T.eq("A4: the event is a delta for farm 1", sent[1] and sent[1].mode, B.MASK_MODE_DELTA)
    teardown()
end

do -- B: debug mode on: the line is printed with its numbers
    local m, sent = setup(true)
    local out = capture(function() B.sendFarmDelta(m, 1, list) end)
    T.ok("B1: the line prints with debug mode on", out:find("SF22_MASK_DELTA_SENT farm=1 entries=1 remotes=2", 1, true) ~= nil)
    T.ok("B2: it is marked as a debug line", out:find("DEBUG", 1, true) ~= nil)
    T.eq("B3: both remote teammates get the event", #sent, 2)
    teardown()
end

do -- C: many cells walked in a row print nothing with debug mode off
    local m = setup(false)
    local out = capture(function()
        for i = 1, 50 do B.sendFarmDelta(m, 1, list) end
    end)
    T.eq("C1: 50 deltas print nothing with debug mode off", out, "")
    teardown()
end

do -- D: the full-mask line (one per joining player) stays an info line
    local m, sent = setup(false)
    local conn = { sendEvent = function(_self, ev) sent[#sent + 1] = ev end }
    local out = capture(function() B.sendFarmFull(m, conn, 1) end)
    T.ok("D1: SF22_MASK_FULL_SENT still prints (once per join)", out:find("SF22_MASK_FULL_SENT", 1, true) ~= nil)
    teardown()
end

do -- E: a delta with no cells sends nothing and prints nothing, even with debug mode on
    local m, sent = setup(true)
    local out = capture(function() B.sendFarmDelta(m, 1, {}) end)
    T.eq("E1: no events for an empty change list", #sent, 0)
    T.eq("E2: no line for an empty change list", out, "")
    teardown()
end
