-- SF-1319-elected-zone-fallback_test.lua - the #1319 reconciliation of #1275.
--
-- #1275 restores a field whose packed zone cells could not be read from the ledger block out
-- of the soilData.xml safety copy, and marks only those fields. Its own call site sits on the
-- legacy-only lifecycle, in the tail loadSoilData shares. The #1319 draft adds a SECOND
-- production path, the elected save-boundary one, which applies ledger state of its own and
-- had no such restore. This file covers that second path.
--
-- WHAT IS REAL HERE: SoilFertilityManager.loadSoilData, its elected loader, the guards
-- sameLegacyLoadScope and the receipt check, SoilFertilityManager:_restoreZoneCellsFromXML
-- and SoilFertilitySystem:applySoilStateTable with its packed-zone reader.
--
-- WHAT IS MODELLED: the engine's file and XML calls as in-memory tables, exactly as
-- SF-1275-zone_fallback_manager_test.lua models them, plus the two handles the elected path
-- asks for, SoilFineGridSave.beginLegacyLoad and the SoilStateLedgerBridge block. Nothing
-- about the repair or the guards is stubbed.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/SoilFertilityManager.lua

local GOOD = "g1,1,2,3,6,4,0,0,0,5;g2,1,2,3,6,4,0,0,0,5;"

local function newSys()
    return setmetatable({
        fieldData = {}, lastUpdateDay = 0,
        herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
    }, { __index = SoilFertilitySystem })
end

local function newMgr(sys)
    return setmetatable({ soilSystem = sys }, { __index = SoilFertilityManager })
end

-- field 1's packed cells are truncated, so applySoilStateTable marks it; field 2 is intact.
local function block()
    return { lastUpdateDay = 5, fields = {
        [1] = { fieldArea = 1.0, zonePacked = "c1,61,", zonePackedCount = 2, zonePackedFormat = 1 },
        [2] = { fieldArea = 1.0, zonePacked = GOOD, zonePackedCount = 2, zonePackedFormat = 1 },
    } }
end

-- The safety copy carries cells for field 1 that differ from any field average.
local function xmlHandle()
    local h = {}
    h["soilData.field(0)#id"] = 1
    local zk = "soilData.field(0).zone(0)"
    h[zk .. "#key"] = "c1"
    h[zk .. "#N"] = 61; h[zk .. "#P"] = 20; h[zk .. "#K"] = 21; h[zk .. "#pH"] = 6.7
    h[zk .. "#OM"] = 2.1; h[zk .. "#WP"] = 0; h[zk .. "#PP"] = 0; h[zk .. "#DP"] = 0
    h[zk .. "#CP"] = 14
    return h
end

-- One elected ledger load. `receipt` decides whether the receipt the bridge hands back is
-- current; `breakScope` makes the bridge swap itself out mid-apply, which is the rejected
-- ownership control, since every guard on this path is anchored on the ledger identity.
local function electedLoad(opts)
    local sys, opened = newSys(), 0
    local marksAtApply
    local mgr = newMgr(sys)
    local oldFile, oldLoad, oldDelete = fileExists, loadXMLFile, delete
    local oldMission, oldServer = g_currentMission, g_server
    local oldSave, oldBridge = SoilFineGridSave, SoilStateLedgerBridge
    local oldManager = g_SoilFertilityManager

    fileExists = function(name)
        -- the two fine files are present on this career, which is what sends the load down
        -- the elected path instead of the legacy-only lifecycle
        return true
    end
    -- count only the repair's own open: the schema marker and the treatment safety copy
    -- read the same file earlier on this path under their own handle names.
    loadXMLFile = function(handleName)
        if handleName == "soilDataZoneFallback" then opened = opened + 1 end
        return xmlHandle()
    end
    delete = function() end
    local info = { savegameIndex = 1, savegameDirectory = "C:/saves/slot1" }
    g_currentMission = { missionInfo = info }
    g_server = {}
    g_SoilFertilityManager = mgr

    local published = {}
    SoilFineGridSave = {
        beginLegacyLoad = function()
            return function(winner, soilBlock, roster)
                published[#published + 1] = winner
            end, function() return true end
        end,
    }
    local bridge
    bridge = {
        active = true, delivered = true, pendingState = block(),
        hasLedgerState = function() return true end,
        applyState = function(m, marked)
            m.soilSystem:applySoilStateTable(block(), marked)
            marksAtApply = m.soilSystem._zoneXmlFallback
            if opts.breakScope then SoilStateLedgerBridge = { active = true, delivered = true } end
            return true, block(), nil, function() return opts.receipt ~= false end
        end,
    }
    SoilStateLedgerBridge = bridge

    local ok, err = pcall(function() mgr:loadSoilData() end)

    fileExists, loadXMLFile, delete = oldFile, oldLoad, oldDelete
    g_currentMission, g_server = oldMission, oldServer
    SoilFineGridSave, SoilStateLedgerBridge = oldSave, oldBridge
    g_SoilFertilityManager = oldManager
    return { ok = ok, err = err, sys = sys, mgr = mgr, opened = opened, published = published,
             marks = marksAtApply }
end

-- A. A CURRENT RECEIPT: the marked field is repaired from the safety copy, the healthy field
-- keeps the cells the ledger gave it, and the load publishes its witness.
do
    local r = electedLoad({ receipt = true })
    T.ok("1319 elected: the load does not throw (" .. tostring(r.err) .. ")", r.ok)
    T.ok("1319 elected: applySoilStateTable marked the broken field (" ..
        tostring(r.marks ~= nil and r.marks[1]) .. ")", r.marks ~= nil and r.marks[1] ~= nil)
    T.ok("1319 elected: the broken field is repaired from the safety copy",
        r.ok and r.sys.fieldData[1] ~= nil and r.sys.fieldData[1].zoneData ~= nil
        and r.sys.fieldData[1].zoneData["c1"] ~= nil)
    T.eq("1319 elected: and it carries the safety copy's value, not a field average",
        r.ok and r.sys.fieldData[1] and r.sys.fieldData[1].zoneData
        and r.sys.fieldData[1].zoneData["c1"] and r.sys.fieldData[1].zoneData["c1"].compaction, 14)
    T.ok("1319 elected: the healthy field keeps the ledger's own cells",
        r.ok and r.sys.fieldData[2] ~= nil and r.sys.fieldData[2].zoneData ~= nil
        and r.sys.fieldData[2].zoneData["g1"] ~= nil)
    T.eq("1319 elected: the safety copy is opened once for the repair", r.opened, 1)
    T.eq("1319 elected: the witness is published for the ledger winner", r.published[1], "LEDGER")
    T.eq("1319 elected: exactly one witness", #r.published, 1)
    T.eq("1319 elected: the load reports VALID", r.mgr.soilLoadState, "VALID")
end

-- B. A STALE OR WRONG RECEIPT: nothing may publish. The repair itself is harmless, but the
-- fine-grid witness must not appear on a receipt that is not current.
do
    local r = electedLoad({ receipt = false })
    T.ok("1319 stale receipt: the load does not throw (" .. tostring(r.err) .. ")", r.ok)
    T.eq("1319 stale receipt: no witness is published", #r.published, 0)
    T.eq("1319 stale receipt: the load reports UNAVAILABLE", r.mgr.soilLoadState, "UNAVAILABLE")
end

-- C. REJECTED OWNERSHIP: the ledger identity changes while the block is being applied, so the
-- load no longer owns this career. The repair must decline rather than reopen the safety copy
-- for a career it has lost, and nothing may publish.
do
    local r = electedLoad({ receipt = true, breakScope = true })
    T.ok("1319 rejected ownership: the load does not throw (" .. tostring(r.err) .. ")", r.ok)
    T.eq("1319 rejected ownership: the safety copy is not reopened for the repair", r.opened, 0)
    T.eq("1319 rejected ownership: no witness is published", #r.published, 0)
    T.eq("1319 rejected ownership: the load reports UNAVAILABLE", r.mgr.soilLoadState, "UNAVAILABLE")
end

T.summary()
