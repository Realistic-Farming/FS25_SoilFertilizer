-- SF-scouting_fallback_xml_handle_test.lua - the standalone scouting save/load fallback
-- (SoilScoutingBridge.saveFallback / loadFallback) talks to the XML file the way the engine allows.
--
-- WHY: createXMLFile / loadXMLFile return a NUMERIC handle (0 on failure). The engine wraps
-- one in an object only through XMLFile.load / XMLFile.create / XMLFile.wrap
-- (dataS/scripts/xml/XMLFile.lua), and XMLFile has no getChild / createChild / getChildren.
-- The fallback called handle:getInt, handle:getChild, handle:createChild on the bare number:
-- a Lua error, swallowed by the pcall and logged as "fallback save/load failed", so without
-- StateLedger the walked mask was never saved and never restored.
--
-- This bench's fake engine hands out NUMBER handles, as the engine does, so an object-form
-- call on one fails here exactly as it fails in the game.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/SpatialScouting.lua, src/integrations/SoilScoutingBridge.lua

local S = SpatialScouting
local B = SoilScoutingBridge

-- ── The fake engine: number handles over an in-memory disk ──
local DISK, OPEN, NEXT = {}, {}, 0
local DELETED = 0
local function newHandle(path, data) NEXT = NEXT + 1; OPEN[NEXT] = { path = path, data = data or {} }; return NEXT end
function createXMLFile(_n, path, _root) return newHandle(path) end
function loadXMLFile(_n, path)
    if DISK[path] == nil then return 0 end
    local d = {}
    for k, v in pairs(DISK[path]) do d[k] = v end
    return newHandle(path, d)
end
function saveXMLFile(h) local c = {}; for k, v in pairs(OPEN[h].data) do c[k] = v end; DISK[OPEN[h].path] = c; return true end
function delete(h) if OPEN[h] ~= nil then OPEN[h] = nil; DELETED = DELETED + 1 end end
function fileExists(path) return DISK[path] ~= nil end
local function put(h, k, v) OPEN[h].data[k] = v end
local function get(h, k) return OPEN[h].data[k] end
function setXMLInt(h, k, v) put(h, k, v) end
function setXMLFloat(h, k, v) put(h, k, v) end
function setXMLString(h, k, v) put(h, k, v) end
function getXMLInt(h, k) local v = get(h, k); return v ~= nil and math.floor(tonumber(v)) or nil end
function getXMLFloat(h, k) local v = get(h, k); return v ~= nil and tonumber(v) or nil end
function getXMLString(h, k) local v = get(h, k); return v ~= nil and tostring(v) or nil end
function hasXMLProperty(h, p)
    for k in pairs(OPEN[h].data) do
        if k == p or k:sub(1, #p + 1) == p .. "#" or k:sub(1, #p + 1) == p .. "." then return true end
    end
    return false
end

g_server = {}
g_currentMission = { missionInfo = { savegameDirectory = "/save" } }
local PATH = "/save/" .. B.XML_FILE

local function reset() DISK, OPEN, DELETED = {}, {}, 0; B.ledgerActive = false end
local function newMask() return S.new() end
local function fill(m)
    m.masks = {
        [1] = { [5] = { ["3:4"] = { day = 12, truth = 41.5, x = 100.25, z = -20.5, gen = 0 },
                         ["3:5"] = { day = 13, truth = 38, x = 101, z = -21, gen = 0 } },
                [6] = { ["0:0"] = { day = 2, truth = 55, x = 1, z = 2, gen = 0 } } },
        [2] = { [9] = { ["7:7"] = { day = 20, truth = 60.75, x = 5, z = 6, gen = 0 } } },
    }
end

local WARNED = 0
local realWarn = SoilLogger.warning
-- counts only the failure lines; a "could not create/read" line on handle 0 is not one
SoilLogger.warning = function(fmt, ...) if tostring(fmt):find("failed", 1, true) then WARNED = WARNED + 1 end end

-- 1. save then load round-trips every row, per farm and field
do
    reset()
    local a = newMask(); fill(a); a.ageLimitDays = 9
    local okS, errS = pcall(B.saveFallback, a)
    T.ok("1a saveFallback does not raise", okS, errS)
    T.eq("1a2 a good save logs no failure", WARNED, 0)
    T.ok("1b the file reached the disk", DISK[PATH] ~= nil)
    local b = newMask()
    B.loadFallback(b)
    T.eq("1c 3 cells for farm 1", (function() local n = 0; for _, f in pairs(b.masks[1] or {}) do for _ in pairs(f) do n = n + 1 end end; return n end)(), 3)
    local e = b.masks[1] and b.masks[1][5] and b.masks[1][5]["3:4"]
    T.ok("1d cell present", e ~= nil)
    if e then
        T.eq("1e day", e.day, 12); T.near("1f truth", e.truth, 41.5); T.near("1g x", e.x, 100.25); T.near("1h z", e.z, -20.5)
    end
    T.near("1i farm 2 cell", b.masks[2] and b.masks[2][9] and b.masks[2][9]["7:7"] and b.masks[2][9]["7:7"].truth or -1, 60.75)
    T.eq("1j age limit restored", b.ageLimitDays, 9)
    T.eq("1k every opened handle was deleted", next(OPEN), nil)
end

-- 2. an empty mask round-trips to an empty mask
do
    reset()
    local a = newMask()
    B.saveFallback(a)
    T.ok("2a empty save wrote the file", DISK[PATH] ~= nil)
    local b = newMask()
    local ok, err = pcall(B.loadFallback, b)
    T.ok("2b empty load does not raise", ok, err)
    T.eq("2c no farms", next(b.masks), nil)
end

-- 3. malformed rows are skipped (SF-22), later rows still load
do
    reset()
    DISK[PATH] = {
        ["spatialScouting#schema"] = 1,
        ["spatialScouting.masks.cell(0)#fieldId"] = 5, ["spatialScouting.masks.cell(0)#key"] = "1:1",   -- no farm id
        ["spatialScouting.masks.cell(1)#farmId"] = 0,  ["spatialScouting.masks.cell(1)#fieldId"] = 5, ["spatialScouting.masks.cell(1)#key"] = "1:2", -- spectator
        ["spatialScouting.masks.cell(2)#farmId"] = 1,  ["spatialScouting.masks.cell(2)#fieldId"] = 5, ["spatialScouting.masks.cell(2)#key"] = "",    -- empty key
        ["spatialScouting.masks.cell(3)#farmId"] = 3,  ["spatialScouting.masks.cell(3)#fieldId"] = 8, ["spatialScouting.masks.cell(3)#key"] = "2:2",
        ["spatialScouting.masks.cell(3)#day"] = 4, ["spatialScouting.masks.cell(3)#truth"] = 30,
    }
    local b = newMask()
    B.loadFallback(b)
    T.eq("3a nothing under farm 1", b.masks[1], nil)
    T.eq("3b nothing under farm 0", b.masks[0], nil)
    T.ok("3c the good row after the bad ones loaded", b.masks[3] and b.masks[3][8] and b.masks[3][8]["2:2"] ~= nil)
end

-- 4. guards: ledger active, no file, failed load (0), failed create (0)
do
    reset()
    local a = newMask(); fill(a)
    B.ledgerActive = true
    B.saveFallback(a)
    T.eq("4a ledger active: no file written", DISK[PATH], nil)
    B.ledgerActive = false
    local b = newMask()
    local ok = pcall(B.loadFallback, b)
    T.ok("4b no file: load is a quiet no-op", ok)
    DISK[PATH] = { x = 1 }
    local real = loadXMLFile
    loadXMLFile = function() return 0 end
    ok = pcall(B.loadFallback, b)
    T.ok("4c loadXMLFile 0: no raise", ok)
    T.eq("4d loadXMLFile 0: nothing merged", next(b.masks), nil)
    T.eq("4d2 loadXMLFile 0: handled quietly, no 'failed' warning", WARNED, 0)
    loadXMLFile = real
    local realC = createXMLFile
    createXMLFile = function() return 0 end
    DISK = {}
    ok = pcall(B.saveFallback, a)
    T.ok("4e createXMLFile 0: no raise", ok)
    T.eq("4f createXMLFile 0: nothing written", DISK[PATH], nil)
    T.eq("4f2 createXMLFile 0: handled quietly, no 'failed' warning", WARNED, 0)
    createXMLFile = realC
end

-- 5. client (no g_server) neither saves nor loads
do
    reset()
    local a = newMask(); fill(a)
    local srv = g_server
    g_server = nil
    B.saveFallback(a)
    T.eq("5a client: no save", DISK[PATH], nil)
    g_server = srv
    B.saveFallback(a)
    g_server = nil
    local b = newMask()
    B.loadFallback(b)
    T.eq("5b client: no load", next(b.masks), nil)
    g_server = srv
end

-- 6. a re-walk in the running session beats the saved sample (merge, never replace)
do
    reset()
    local a = newMask(); fill(a); B.saveFallback(a)
    local b = newMask()
    b.masks = { [1] = { [5] = { ["3:4"] = { day = 99, truth = 7, x = 0, z = 0, gen = 0 } } } }
    B.loadFallback(b)
    T.eq("6a live cell kept", b.masks[1][5]["3:4"].truth, 7)
    T.ok("6b saved sibling merged in", b.masks[1][5]["3:5"] ~= nil)
end
