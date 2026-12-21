-- SF-1277_soilenable_noop_test.lua: SoilEnable on an already running mod must not reload the save.
--
-- THE BUG (#1277). consoleCommandSoilEnable always ran activateSoilSystem. That calls
-- loadSoilData -> SoilFertilitySystem:loadFromXMLFile, which starts with `self.fieldData = {}`
-- and re-reads the last save. Typed while the mod was already on, it threw away every soil
-- change since the last save (harvest depletion, fertilizer, lime) in SP and on a host.
--
-- THE RULE. SoilEnable on an enabled, initialised mod is a no-op that answers with a clear
-- message and reloads nothing. Disabled, or enabled but never initialised, still activates.
--
-- The door is the real console handler (SoilSettingsGUI:consoleCommandSoilEnable), the real
-- setting-change event, and the real SoilFertilityManager:activateSoilSystem / loadSoilData.
-- The soil system is a stub whose loadFromXMLFile mirrors SoilFertilitySystem.lua:9649 (the table
-- is replaced by the file's fields); the save file is in memory. Not covered here: the rest of the
-- real system's load (see the in-game run).
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/settings/SettingsManager.lua, src/settings/Settings.lua, src/SoilFertilityManager.lua, src/utils/SoilUtils.lua, src/network/NetworkEvents.lua, src/settings/SoilSettingsGUI.lua, src/PlannedCrop.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end
SoilLogger.error = function() end

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

local DISK = {}
local function xmlHandle(path, existing)
    local data = existing or {}
    local function get(_, k, d) local v = data[k]; if v == nil then return d end return v end
    local function set(_, k, v) data[k] = v end
    return { getBool = get, getInt = get, getFloat = get, setBool = set, setInt = set, setFloat = set,
             save = function() DISK[path] = data end, delete = function() end }
end
XMLFile = {
    create = function(_, path) return xmlHandle(path, {}) end,
    load = function(_, path) if DISK[path] == nil then return nil end return xmlHandle(path, DISK[path]) end,
}
getUserProfileAppPath = function() return "/profile/" end
createFolder = function() end
SoilVersionDialog, g_gameSettings, SoilStateLedgerBridge, CD15Save, FieldSentry_API = nil, nil, nil, nil, nil

-- The save on disk: field 7 at N=80 (the state at the last save).
local SAVE = "/saves/savegame1/soilData.xml"
local SAVED_FILE = { ["soilData.field(0)#id"] = 7, ["soilData.field(0)#nitrogen"] = 80 }
fileExists = function(path) return path == SAVE or DISK[path] ~= nil end
loadXMLFile = function(_, path) if path == SAVE then return SAVED_FILE end return 0 end
delete = function() end
g_currentMission.missionInfo = { savegameDirectory = "/saves/savegame1" }

local function newManager(isServer)
    DISK = {}
    local settings = Settings.new(SettingsManager.new())
    settings:load()
    settings.enabled = true                       -- the mod is ALREADY running
    local reads = 0
    local soilSystem = {
        isInitialized = true,
        fieldData = { [7] = { nitrogen = 20 } },  -- live state: harvested down to N=20
        initialize = function(s) s.isInitialized = true end,  -- the real one sets it (SoilFertilitySystem.lua:395)
        prePopulateAllZoneData = function() end,
        -- Mirrors SoilFertilitySystem:loadFromXMLFile's reset (SoilFertilitySystem.lua:9649):
        -- the live table is replaced by the file's fields.
        loadFromXMLFile = function(s, xml, key)
            reads = reads + 1
            s.fieldData = {}
            local id = getXMLInt(xml, key .. ".field(0)#id")
            if id then s.fieldData[id] = { nitrogen = getXMLFloat(xml, key .. ".field(0)#nitrogen") } end
        end,
    }
    local mgr = setmetatable({ settings = settings, disableGUI = true, soilSystem = soilSystem },
        { __index = SoilFertilityManager })
    mgr._soilActivated = true                     -- onMissionStarted ran activateSoilSystem
    mgr.seedGRLEFromFieldData = function() end
    mgr._groundMissionStarted = function() end
    mgr.initGuiParts = function() end
    g_SoilFertilityManager = mgr
    return mgr, function() return reads end
end
local function gui() return setmetatable({}, { __index = SoilSettingsGUI }) end

local function noRaise(name, fn)
    local ok, err = pcall(fn)
    T.ok(name .. " does not raise" .. (ok and "" or ": " .. tostring(err)), ok)
end

local function host()
    local LOOPBACK = { getIsServer = function() return true end }
    local sent = { n = 0 }
    g_server = { broadcastEvent = function() end }
    g_client = { getServerConnection = function()
        return { sendEvent = function(_, ev) sent.n = sent.n + 1; ev:run(LOOPBACK) end } end }
    return sent
end

group("enabled and initialised: SoilEnable keeps the live soil", function()
    local sent = host()
    local mgr, reads = newManager(true)
    T.eq("A1 before: live N on field 7 is 20", mgr.soilSystem.fieldData[7].nitrogen, 20)
    local msg
    noRaise("A2 SoilEnable", function() msg = gui():consoleCommandSoilEnable() end)
    T.eq("A3 live N stays 20", mgr.soilSystem.fieldData[7].nitrogen, 20)
    T.eq("A4 the save file was not read", reads(), 0)
    T.ok("A5 the answer says it is already enabled", type(msg) == "string" and msg:find("already enabled", 1, true) ~= nil)
    T.eq("A6 no setting change was sent", sent.n, 0)
    T.eq("A7 the mod is still on", mgr.settings.enabled, true)
    gui():consoleCommandSoilEnable()
    T.eq("A8 a second call keeps N at 20", mgr.soilSystem.fieldData[7].nitrogen, 20)
    T.eq("A9 a second call reads nothing", reads(), 0)
end)

group("disabled: SoilEnable still switches on and loads the save", function()
    host()
    local mgr, reads = newManager(true)
    mgr.settings.enabled = false
    mgr.soilSystem.isInitialized = false
    local msg = gui():consoleCommandSoilEnable()
    T.eq("B1 the mod is on", mgr.settings.enabled, true)
    T.eq("B2 the save was loaded once", reads(), 1)
    T.eq("B3 the answer is the enable message", msg, "Soil & Fertilizer Mod enabled")
    gui():consoleCommandSoilEnable()
    T.eq("B4 the next call reloads nothing", reads(), 1)
end)

group("disabled but system still initialised (SoilDisable then SoilEnable)", function()
    host()
    local mgr, reads = newManager(true)
    mgr.settings.enabled = false
    local msg = gui():consoleCommandSoilEnable()
    T.eq("C1 the mod is on", mgr.settings.enabled, true)
    T.eq("C2 the save was not re-read", reads(), 0)
    T.eq("C3 live N stays 20", mgr.soilSystem.fieldData[7].nitrogen, 20)
    T.eq("C4 the answer is the enable message", msg, "Soil & Fertilizer Mod enabled")
end)

group("enabled but not initialised: activation still runs", function()
    host()
    local mgr, reads = newManager(true)
    mgr.soilSystem.isInitialized = false
    gui():consoleCommandSoilEnable()
    T.eq("D1 the save was loaded once", reads(), 1)
    local mgr2, reads2 = newManager(true)
    mgr2.soilSystem.isInitialized = nil
    gui():consoleCommandSoilEnable()
    T.eq("D2 a nil isInitialized counts as not running", reads2(), 1)
end)

group("initialised by a bare initialize() but never activated", function()
    host()
    local mgr, reads = newManager(true)
    mgr._soilActivated = nil
    gui():consoleCommandSoilEnable()
    T.eq("H1 the full activation ran (the save was loaded)", reads(), 1)
    T.eq("H2 the manager now counts as activated", mgr._soilActivated, true)
    gui():consoleCommandSoilEnable()
    T.eq("H3 the next call reloads nothing", reads(), 1)
end)

group("enabled, no soil system", function()
    host()
    local mgr, reads = newManager(true)
    mgr.soilSystem = nil
    local msg
    noRaise("E1 SoilEnable", function() msg = gui():consoleCommandSoilEnable() end)
    T.eq("E2 the answer is the enable message", msg, "Soil & Fertilizer Mod enabled")
    T.eq("E3 the mod is on", mgr.settings.enabled, true)
end)

group("nil manager", function()
    g_SoilFertilityManager = nil
    T.eq("F1 answers not initialized", gui():consoleCommandSoilEnable(), "Error: Soil Mod not initialized")
end)

group("pure client, enabled and initialised", function()
    g_server = nil
    local sent = 0
    g_client = { getServerConnection = function() return { sendEvent = function() sent = sent + 1 end } end }
    local mgr, reads = newManager(false)
    gui():consoleCommandSoilEnable()
    T.eq("G1 nothing was sent to the server", sent, 0)
    T.eq("G2 the client reloaded nothing", reads(), 0)
    T.eq("G3 the client's live N stays 20", mgr.soilSystem.fieldData[7].nitrogen, 20)
end)
