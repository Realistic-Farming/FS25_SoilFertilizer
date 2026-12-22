-- SF-hud_init_on_enable_test.lua: SoilEnable mid-session initializes the HUD and panels.
--
-- THE BUG. onMissionLoaded runs the HUD and panel init pass only while
-- settings.enabled is true. A save that loaded with the mod OFF therefore never ran it.
-- SoilEnable (SoilSettingsGUI:consoleCommandSoilEnable) then calls activateSoilSystem,
-- which started the sim, the minimap layer and the field data but never the HUD and
-- panels, so the Soil Monitor stayed uninitialized (its draw returns early) until a reload.
--
-- THE RULE. activateSoilSystem runs the same init pass (SoilFertilityManager:initGuiParts),
-- once per manager: the normal start (onMissionLoaded, then activateSoilSystem) and a
-- repeated SoilEnable do not initialize a part twice or log a failure twice.
--
-- The entry is the real console command, through the real change event and settings.
-- Fake parts count their initialize calls; the sim core is a stub (not under test).
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/settings/SettingsManager.lua, src/settings/Settings.lua, src/SoilFertilityManager.lua, src/utils/SoilUtils.lua, src/network/NetworkEvents.lua, src/settings/SoilSettingsGUI.lua, src/PlannedCrop.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end
local ERRS = {}
SoilLogger.error = function(fmt, ...) ERRS[#ERRS + 1] = string.format(fmt, ...) end

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- the engine's XML file API, in memory
local DISK = {}
local saved = { XMLFile = XMLFile, fileExists = fileExists, g_server = g_server, g_client = g_client,
                missionInfo = g_currentMission.missionInfo, profile = getUserProfileAppPath,
                createFolder = createFolder, SoilVersionDialog = SoilVersionDialog,
                g_gameSettings = g_gameSettings, gsm = g_SoilFertilityManager }
local function xmlHandle(path, existing)
    local data = existing or {}
    local function get(_, k, d) local v = data[k]; if v == nil then return d end return v end
    local function set(_, k, v) data[k] = v end
    return { getBool = get, getInt = get, getFloat = get, setBool = set, setInt = set, setFloat = set,
             save = function() DISK[path] = data end, delete = function() end }
end
XMLFile = {
    create = function(_, path) return xmlHandle(path, {}) end,
    load = function(_, path)
        if DISK[path] == nil then return nil end
        local copy = {}
        for k, v in pairs(DISK[path]) do copy[k] = v end
        return xmlHandle(path, copy)
    end,
}
fileExists = function(path) return DISK[path] ~= nil end
getUserProfileAppPath = function() return "/profile/" end
createFolder = function() end
g_currentMission.missionInfo = { savegameDirectory = "/saves/savegame1" }
local LOOPBACK = { getIsServer = function() return true end }
g_server = { broadcastEvent = function() end }
g_client = { getServerConnection = function()
    return { sendEvent = function(_, ev) ev:run(LOOPBACK) end }
end }
SoilVersionDialog, g_gameSettings = nil, nil

-- A part that counts initialize calls and can be told to raise.
local function part(raises)
    local p = { inits = 0 }
    function p:initialize()
        self.inits = self.inits + 1
        if raises then error("boom") end
        self.initialized = true
    end
    function p:delete() self.deleted = true end
    return p
end

local NAMES = SoilFertilityManager.GUI_INIT_ORDER

-- A manager as the game builds it, off or on, with fake parts. The sim core is a stub.
local function newManager(enabled, bad)
    DISK = {}
    local settings = Settings.new(SettingsManager.new())
    settings:load()
    settings.enabled = enabled
    local mgr = setmetatable({
        settings = settings, disableGUI = true,
        soilSystem = {
            initialize = function(s) s.isInitialized = true end,
            prePopulateAllZoneData = function() end,
        },
    }, { __index = SoilFertilityManager })
    for _, k in ipairs(NAMES) do mgr[k] = part(bad == k) end
    mgr.loadSoilData = function() end
    mgr.seedGRLEFromFieldData = function() end
    mgr._groundMissionStarted = function() end
    g_SoilFertilityManager = mgr
    return mgr
end

local function counts(mgr)
    local t = {}
    for _, k in ipairs(NAMES) do t[#t + 1] = tostring(mgr[k] and mgr[k].inits) end
    return table.concat(t, ",")
end
local function allInitialized(mgr)
    for _, k in ipairs(NAMES) do
        if not (mgr[k] and mgr[k].initialized) then return false end
    end
    return true
end
local function gui() return setmetatable({}, { __index = SoilSettingsGUI }) end

-- E1: the reported case. Loaded with the mod off, then SoilEnable.
group("E1", function()
    local mgr = newManager(false)
    mgr:onMissionLoaded()
    T.eq("E1a a mod that loads off initializes no part", counts(mgr), "0,0,0,0,0,0,0,0")
    local msg = gui():consoleCommandSoilEnable()
    T.eq("E1b the command answers", msg, "Soil & Fertilizer Mod enabled")
    T.eq("E1c the setting is on", mgr.settings.enabled, true)
    T.eq("E1d every part initialized exactly once", counts(mgr), "1,1,1,1,1,1,1,1")
    T.ok("E1e the Soil Monitor is initialized", mgr.soilHUD.initialized == true)
    T.eq("E1f the sim core started too", mgr.soilSystem.isInitialized, true)
end)

-- E2: a second SoilEnable changes nothing.
group("E2", function()
    local mgr = newManager(false)
    gui():consoleCommandSoilEnable()
    gui():consoleCommandSoilEnable()
    T.eq("E2a double enable initializes each part once", counts(mgr), "1,1,1,1,1,1,1,1")
    gui():consoleCommandSoilDisable()
    gui():consoleCommandSoilEnable()
    T.eq("E2b disable then enable again does not initialize again", counts(mgr), "1,1,1,1,1,1,1,1")
    T.ok("E2c still initialized", allInitialized(mgr))
end)

-- E3: the normal start (loaded on) is not initialized a second time by activateSoilSystem.
group("E3", function()
    local mgr = newManager(true)
    mgr:onMissionLoaded()
    T.eq("E3pre onMissionLoaded alone initializes every part", counts(mgr), "1,1,1,1,1,1,1,1")
    mgr:activateSoilSystem()
    T.eq("E3a loaded on: one init per part", counts(mgr), "1,1,1,1,1,1,1,1")
    gui():consoleCommandSoilEnable()
    T.eq("E3b a SoilEnable on a running mod adds none", counts(mgr), "1,1,1,1,1,1,1,1")
end)

-- E4: a failing part. The sim still starts, the others still initialize, the failure is
-- logged once, and a menu part is kept while a non-menu part is retired.
group("E4", function()
    ERRS = {}
    local mgr = newManager(false, "tuningPanel")
    local msg = gui():consoleCommandSoilEnable()
    T.eq("E4a the command still reports enabled", msg, "Soil & Fertilizer Mod enabled")
    T.eq("E4b the sim started", mgr.soilSystem.isInitialized, true)
    T.ok("E4c the other parts initialized", mgr.soilHUD.initialized and mgr.harvesterPanel.initialized)
    T.ok("E4d the failing menu panel is kept for a retry on open", mgr.tuningPanel ~= nil)
    gui():consoleCommandSoilEnable()
    local n = 0
    for _, e in ipairs(ERRS) do if e:find("tuningPanel", 1, true) then n = n + 1 end end
    T.eq("E4e the failure is logged once, not on every enable", n, 1)

    ERRS = {}
    local mgr2 = newManager(false, "harvesterPanel")
    gui():consoleCommandSoilEnable()
    T.eq("E4f a failed non-menu panel is retired", mgr2.harvesterPanel, nil)
    T.ok("E4g and the Soil Monitor is up", mgr2.soilHUD.initialized == true)
end)

-- E5: no HUD at all (dedicated server or a client whose module failed): nothing to init.
group("E5", function()
    local mgr = newManager(false)
    for _, k in ipairs(NAMES) do mgr[k] = nil end
    local msg = gui():consoleCommandSoilEnable()
    T.eq("E5a enable with no HUD or panels works", msg, "Soil & Fertilizer Mod enabled")
    T.eq("E5b the sim started", mgr.soilSystem.isInitialized, true)
end)

-- E6: the monitor failed at load (kept, uninitialized); a later SoilEnable on a mod that
-- loaded ON does not retry it every time.
group("E6", function()
    ERRS = {}
    local mgr = newManager(true, "soilHUD")
    mgr:onMissionLoaded()
    mgr:activateSoilSystem()
    gui():consoleCommandSoilEnable()
    T.eq("E6a a failed monitor was tried once", mgr.soilHUD.inits, 1)
    T.ok("E6b and kept", mgr.soilHUD ~= nil)
end)

g_server, g_client = saved.g_server, saved.g_client
XMLFile, fileExists, getUserProfileAppPath, createFolder = saved.XMLFile, saved.fileExists, saved.profile, saved.createFolder
g_currentMission.missionInfo = saved.missionInfo
SoilVersionDialog, g_gameSettings, g_SoilFertilityManager = saved.SoilVersionDialog, saved.g_gameSettings, saved.gsm
