-- SF-reroll_all_broadcast_test.lua: SoilRerollFields sends the re-rolled fields to clients.
--
-- THE BUG (audit T19). The console command SoilRerollFields re-rolled every field and
-- saved, but never called SoilNetworkEvents_BroadcastFieldUpdate, so joined clients kept
-- the old N/P/K/pH/OM until they rejoined. SoilRerollUnownedFields already sent them.
--
-- THE RULE. The console door saves once and sends exactly the re-rolled fields, each with
-- its data. rerollAllFields returns the count and the ids.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/SoilFertilitySystem.lua, src/settings/SoilSettingsGUI.lua

local SFS = SoilFertilitySystem
SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end

local saved = { mgr = g_SoilFertilityManager, isServer = g_currentMission.getIsServer,
                bcast = SoilNetworkEvents_BroadcastFieldUpdate, ta = TargetApplication }
TargetApplication = nil

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

local function newSys(fieldData)
    local sys = setmetatable({ fieldData = fieldData }, { __index = SFS })
    sys._computeInitialSoil = function()
        return { nitrogen = 11, phosphorus = 12, potassium = 13, organicMatter = 1.5, pH = 5.5 }
    end
    sys._prePopulateZoneData = function() end
    sys.vmSeedField = function() end
    sys._phRerollField = function() end
    return sys
end

local function fields()
    local fd = {}
    for id = 1, 3 do
        fd[id] = { nitrogen = 50, phosphorus = 50, potassium = 50, organicMatter = 3, pH = 6.5, fertilizerApplied = 9 }
    end
    return fd
end

group("A", function()
    local sys = newSys(fields())
    local count, ids = sys:rerollAllFields()
    T.eq("A1 count", count, 3)
    table.sort(ids)
    T.eq("A2 ids returned", table.concat(ids, ","), "1,2,3")
    local fd = fields(); fd.meta = { x = 1 }; fd[4] = "str"
    local c2, i2 = newSys(fd):rerollAllFields()
    T.eq("A3 non-field entries are not counted or listed", c2 .. "/" .. #i2, "3/3")
    local c3, i3 = newSys({}):rerollAllFields()
    T.eq("A4 no fields", c3 .. "/" .. #i3, "0/0")
end)

group("B", function()
    local saves, sent = 0, {}
    g_currentMission.getIsServer = function() return true end
    SoilNetworkEvents_BroadcastFieldUpdate = function(id, field)
        sent[#sent + 1] = tostring(id) .. ((type(field) == "table" and field.nitrogen == 11) and "" or "!stale")
    end
    local fd = fields()
    fd.meta = { note = "not a field" }
    local sys = newSys(fd)
    g_SoilFertilityManager = { soilSystem = sys, saveSoilData = function() saves = saves + 1 end }
    local gui = setmetatable({}, { __index = SoilSettingsGUI })
    local msg = gui:consoleCommandRerollFields()
    table.sort(sent)
    T.eq("B1 saves once and sends every re-rolled field with its new data", saves .. "/" .. table.concat(sent, ","), "1/1,2,3")
    T.ok("B2 the message says 3 fields", msg:find("3 fields", 1, true) ~= nil)

    sent = {}
    g_currentMission.getIsServer = function() return false end
    gui:consoleCommandRerollFields()
    T.eq("B3 a client run sends and saves nothing", saves .. "/" .. #sent, "1/0")

    g_currentMission.getIsServer = function() return true end
    SoilNetworkEvents_BroadcastFieldUpdate = nil
    local ok = pcall(gui.consoleCommandRerollFields, gui)
    T.ok("B4 without the broadcast helper the command still runs", ok)

    SoilNetworkEvents_BroadcastFieldUpdate = function(id) sent[#sent + 1] = id end
    sent = {}
    g_SoilFertilityManager.soilSystem = newSys({})
    gui:consoleCommandRerollFields()
    T.eq("B5 no fields: nothing sent", #sent, 0)
end)

TargetApplication = saved.ta
g_SoilFertilityManager, g_currentMission.getIsServer, SoilNetworkEvents_BroadcastFieldUpdate = saved.mgr, saved.isServer, saved.bcast
