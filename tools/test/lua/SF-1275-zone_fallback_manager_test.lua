-- SF-1275-zone_fallback_manager_test.lua - #1275 (R-149): a field whose packed zone cells cannot be
-- read from the ledger block gets its cells from the soilData.xml safety copy, not from field
-- averages. Drives the manager's own _restoreZoneCellsFromXML through the system's real
-- applySoilStateTable, with the engine's file and XML calls modelled by in-memory tables.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/SoilFertilityManager.lua

local function newSys()
  return setmetatable({
    fieldData = {}, lastUpdateDay = 0,
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
  }, { __index = SoilFertilitySystem })
end

local function newMgr(sys)
  return setmetatable({ soilSystem = sys }, { __index = SoilFertilityManager })
end

-- The safety copy: field 1 and field 2 each have two zone cells with values that differ from the
-- ledger block's field averages. field 3 is not in the file.
local function xmlHandle()
  local h = {}
  local function field(i, id, cells)
    h["soilData.field(" .. i .. ")#id"] = id
    for j, c in ipairs(cells) do
      local zk = "soilData.field(" .. i .. ").zone(" .. (j - 1) .. ")"
      h[zk .. "#key"] = c.key
      h[zk .. "#N"] = c.N; h[zk .. "#P"] = 20; h[zk .. "#K"] = 21; h[zk .. "#pH"] = 6.7; h[zk .. "#OM"] = 2.1
      h[zk .. "#WP"] = 0; h[zk .. "#PP"] = 0; h[zk .. "#DP"] = 0; h[zk .. "#CP"] = 14
    end
  end
  field(0, 1, { { key = "c1", N = 61 }, { key = "c2", N = 62 } })
  field(1, 2, { { key = "d1", N = 71 }, { key = "d2", N = 72 } })
  return h
end

local good = "g1,1,2,3,6,4,0,0,0,5;g2,1,2,3,6,4,0,0,0,5;"
local function block()
  return { lastUpdateDay = 5, fields = {
    [1] = { fieldArea = 1.0, zonePacked = "c1,61,", zonePackedCount = 2, zonePackedFormat = 1 },  -- broken
    [2] = { fieldArea = 1.0, zonePacked = good, zonePackedCount = 2, zonePackedFormat = 1 },       -- fine
    [3] = { fieldArea = 1.0, zonePacked = "x", zonePackedCount = 1, zonePackedFormat = 1 },        -- broken, not in the file
  } }
end

local function withFiles(handle, present, run)
  local oldFile, oldLoad, oldDelete, oldMission = fileExists, loadXMLFile, delete, g_currentMission
  local opened, deleted = 0, 0
  -- #1319 reconciliation: loadSoilData now refuses the legacy-only lifecycle unless the
  -- two fine-grid files are absent (legacyFineFilesAbsent), so a blanket true would claim
  -- this save HAS them. Answer per name: the safety copy as the case sets it, the fine
  -- files absent, which is the legacy-only save this file is about.
  fileExists = function(name)
    if type(name) == "string" and name:find("soilFineGrid", 1, true) then return false end
    return present
  end
  loadXMLFile = function() opened = opened + 1; return handle end
  delete = function() deleted = deleted + 1 end
  g_currentMission = { missionInfo = { savegameDirectory = "C:/saves/slot1" } }
  local ok, err = pcall(run)
  fileExists, loadXMLFile, delete, g_currentMission = oldFile, oldLoad, oldDelete, oldMission
  if not ok then error(err, 0) end
  return opened, deleted
end

-- A broken field gets its cells from the safety copy; a good field keeps the ledger's cells.
do
  local sys = newSys()
  sys:applySoilStateTable(block())
  local mgr = newMgr(sys)
  local opened, deleted = withFiles(xmlHandle(), true, function() mgr:_restoreZoneCellsFromXML() end)
  local z1 = sys.fieldData[1].zoneData
  T.ok("1275 fallback: the broken field's cells come from soilData.xml", z1["c1"] ~= nil and z1["c1"].N == 61 and z1["c2"].N == 62)
  T.eq("1275 fallback: the XML values are read in full (compaction)", z1["c1"].compaction, 14)
  local z2 = sys.fieldData[2].zoneData
  T.ok("1275 fallback: the good field keeps the ledger's cells", z2["g1"] ~= nil and z2["d1"] == nil)
  T.ok("1275 fallback: a broken field absent from the file keeps no cells", next(sys.fieldData[3].zoneData) == nil)
  T.eq("1275 fallback: the file is opened once", opened, 1)
  T.eq("1275 fallback: the file is closed once", deleted, 1)
  T.ok("1275 fallback: the marks are cleared after the restore", sys._zoneXmlFallback == nil)
end

-- No broken field: soilData.xml is not opened for this at all.
do
  local sys = newSys()
  sys:applySoilStateTable({ lastUpdateDay = 5, fields = { [2] = { fieldArea = 1.0, zonePacked = good, zonePackedCount = 2, zonePackedFormat = 1 } } })
  local mgr = newMgr(sys)
  local opened = withFiles(xmlHandle(), true, function() mgr:_restoreZoneCellsFromXML() end)
  T.eq("1275 fallback: a clean load never opens soilData.xml for this", opened, 0)
end

-- A missing safety copy does not throw; the broken field keeps empty cells for the load-time fill.
do
  local sys = newSys()
  sys:applySoilStateTable(block())
  local mgr = newMgr(sys)
  local ok, err = pcall(function()
    withFiles(xmlHandle(), false, function() mgr:_restoreZoneCellsFromXML() end)
  end)
  T.ok("1275 fallback: a missing soilData.xml does not throw (" .. tostring(err) .. ")", ok)
  T.ok("1275 fallback: with no file the broken field keeps empty cells", next(sys.fieldData[1].zoneData) == nil)
end

-- An unreadable file handle (loadXMLFile returns 0) does not throw.
do
  local sys = newSys()
  sys:applySoilStateTable(block())
  local mgr = newMgr(sys)
  local ok, err = pcall(function()
    withFiles(0, true, function() mgr:_restoreZoneCellsFromXML() end)
  end)
  T.ok("1275 fallback: an unreadable soilData.xml does not throw (" .. tostring(err) .. ")", ok)
  T.ok("1275 fallback: with an unreadable file the broken field keeps empty cells", next(sys.fieldData[1].zoneData) == nil)
end

-- The ledger load path itself: loadSoilData applies the block, then restores the marked field.
do
  local sys = newSys()
  local mgr = newMgr(sys)
  local oldBridge = SoilStateLedgerBridge
  SoilStateLedgerBridge = {
    hasLedgerState = function() return true end,
    applyState = function(m, marked) m.soilSystem:applySoilStateTable(block()) end,
  }
  local ok, err = pcall(function()
    withFiles(xmlHandle(), true, function() mgr:loadSoilData() end)
  end)
  SoilStateLedgerBridge = oldBridge
  T.ok("1275 fallback: loadSoilData on the ledger path does not throw (" .. tostring(err) .. ")", ok)
  T.ok("1275 fallback: loadSoilData restores the broken field from soilData.xml", ok and sys.fieldData[1].zoneData["c1"] ~= nil and sys.fieldData[1].zoneData["c1"].N == 61)
  T.ok("1275 fallback: loadSoilData keeps the good field as the ledger had it", ok and sys.fieldData[2].zoneData["g1"] ~= nil)
end
