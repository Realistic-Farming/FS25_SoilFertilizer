-- SF-corrupt_soildata_handle_test.lua: a corrupt soilData.xml must not be
-- read as a loaded file.
--
-- THE BUG. loadXMLFile returns 0 when it cannot load a file (LUADOC
-- engine/XML/loadXMLFile.md: "xmlId (0 if failed to load)"). In Lua, 0 is true, so a
-- guard written as `if xmlFile then` or `if not xmlFile then` lets handle 0 through.
-- loadSoilData then took the "loaded" branch: it passed handle 0 to every
-- loadFromXMLFile, reset lastSeenVersion to "", told CD15 that it read a header,
-- logged "Soil data loaded" and called delete(0). The UNREADABLE branch below it
-- never ran. createXMLFile also returns 0 when it cannot create a file, and
-- saveSoilData's `if xmlFile then` wrote to that handle and logged "Soil data saved".
--
-- THE SITES in src/SoilFertilityManager.lua:
--   A. loadSoilData                  (was `if xmlFile then`). Also: a corrupt file goes
--      to no other loader (FieldSentry, growth credit, growth block, zone yield), and a
--      MISSING file is still a new save (the NONE header), not UNREADABLE.
--   B. _readSoilXMLSchemaMarker      (was `if not xmlFile then`)
--   C. persistLastSeenVersion        (already `xmlFile == nil or xmlFile == 0`; pinned)
--   F. saveSoilData                  (was `if xmlFile then` after createXMLFile)
--
-- What a corrupt file then does to CD-15 is pinned in CD15-1b-save_participant_spec_test.lua
-- (group QC), which drives the real CD15Save.
--
-- Group D runs loadSoilData with the REAL SoilFertilitySystem:loadFromXMLFile. Before
-- the fix, handle 0 got through both guards and the loader reset fieldData to {}: a
-- corrupt file wiped every field in memory, and the next save wrote that. Each guard
-- now stops it alone, so D fails only when both guards are broken.
-- Group E calls the real loader directly: it must reject handle 0 and nil by itself,
-- so that no caller can pass a bad handle through to the reset.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/hooks/HookManager.lua, src/SoilFertilityManager.lua

local saved = {
  fileExists = fileExists, loadXMLFile = loadXMLFile, delete = delete,
  getXMLInt = getXMLInt, getXMLString = getXMLString, setXMLString = setXMLString,
  getXMLFloat = getXMLFloat, getXMLBool = getXMLBool, hasXMLProperty = hasXMLProperty,
  saveXMLFile = saveXMLFile, createXMLFile = createXMLFile, CD15Save = CD15Save, FieldSentry_API = FieldSentry_API,
  SoilStateLedgerBridge = SoilStateLedgerBridge, GroundConditionSave = GroundConditionSave,
  logError = SoilLogger.error, logInfo = SoilLogger.info, missionInfo = g_currentMission.missionInfo,
}

local SAVE_DIR = "/save"
local PATH = SAVE_DIR .. "/soilData.xml"

-- The disk: one file at PATH (if `exists`), and loadXMLFile returns whatever `nextHandle`
-- is. createXMLFile returns whatever `createHandle` is.
-- A call with a nil handle is recorded as NIL: appending nil to a list adds nothing.
local NIL = "<nil handle>"
local function rec(h) if h == nil then return NIL end return h end
local nextHandle, createHandle, exists
local calls
local function reset(handle, opts)
  opts = opts or {}
  nextHandle = handle
  createHandle = opts.create
  exists = opts.exists ~= false
  calls = { reads = {}, writes = {}, deletes = {}, saves = {}, sysLoads = {}, sysSaves = {},
            extLoads = {}, extSaves = {}, cdXml = {}, cdHeader = {}, errors = 0, infos = {} }
end

fileExists  = function(path) return exists and path == PATH end
loadXMLFile = function(_name, path) if path == PATH then return nextHandle end return nil end
createXMLFile = function(_name, path, _root) if path == PATH then return createHandle end return nil end
delete      = function(h) calls.deletes[#calls.deletes + 1] = rec(h) end
getXMLInt   = function(h, key)
  calls.reads[#calls.reads + 1] = rec(h)
  if type(h) == "table" then return h[key] end
  return nil
end
getXMLString = function(h, key)
  calls.reads[#calls.reads + 1] = rec(h)
  if type(h) == "table" then return h[key] end
  return nil
end
setXMLString = function(h, key, v)
  calls.writes[#calls.writes + 1] = rec(h)
  if type(h) == "table" then h[key] = v end
end
-- The loader also reads floats and booleans: count those reads too.
getXMLFloat = function(h, key)
  calls.reads[#calls.reads + 1] = rec(h)
  if type(h) == "table" then return h[key] end
  return nil
end
getXMLBool = function(h, key)
  calls.reads[#calls.reads + 1] = rec(h)
  if type(h) == "table" then return h[key] end
  return nil
end
hasXMLProperty = function(h, key)
  calls.reads[#calls.reads + 1] = rec(h)
  return type(h) == "table" and h[key] ~= nil
end
saveXMLFile = function(h) calls.saves[#calls.saves + 1] = rec(h) return true end
SoilLogger.error = function(...) calls.errors = calls.errors + 1 end
SoilLogger.info = function(fmt, ...) calls.infos[#calls.infos + 1] = tostring(fmt) end

CD15Save = {
  noteLoadedXML = function(h) calls.cdXml[#calls.cdXml + 1] = rec(h) end,
  noteLoadedHeader = function(header, backend)
    calls.cdHeader[#calls.cdHeader + 1] = { header = header, backend = backend }
  end,
}
-- The other loaders and savers that read or write the same soilData.xml handle.
local function extSpy(name)
  return {
    loadFromXMLFile = function(a, b) local h = (type(a) == "table" and a.isSpy) and b or a
      calls.extLoads[#calls.extLoads + 1] = { name = name, h = rec(h) } end,
    saveToXMLFile = function(a, b) local h = (type(a) == "table" and a.isSpy) and b or a
      calls.extSaves[#calls.extSaves + 1] = { name = name, h = rec(h) } end,
    isSpy = true,
  }
end
FieldSentry_API = extSpy("fieldSentry")
SoilStateLedgerBridge = nil
GroundConditionSave = nil
g_currentMission.missionInfo = { savegameDirectory = SAVE_DIR }

local function count(list, value)
  local n = 0
  for _, v in ipairs(list) do if v == value then n = n + 1 end end
  return n
end

local function newManager()
  local sys = { fieldData = { [1] = { N = 77 } }, isInitialized = true }
  sys.loadFromXMLFile = function(_self, h, _key) calls.sysLoads[#calls.sysLoads + 1] = rec(h) end
  sys.saveToXMLFile = function(_self, h, _key) calls.sysSaves[#calls.sysSaves + 1] = rec(h) end
  return setmetatable({ soilSystem = sys, lastSeenVersion = "9.9.9", growthCredit = extSpy("growthCredit"),
                        growthBlock = extSpy("growthBlock"), zoneYield = extSpy("zoneYield") },
                      { __index = SoilFertilityManager })
end

-- =====================================================================
-- A. loadSoilData with a corrupt file (handle 0)
-- =====================================================================
do
  reset(0)
  local mgr = newManager()
  local ok, err = pcall(SoilFertilityManager.loadSoilData, mgr)
  T.ok("A0: loadSoilData runs on a corrupt file (" .. tostring(err) .. ")", ok)
  T.eq("A1: soilSystem:loadFromXMLFile is not called with handle 0", count(calls.sysLoads, 0), 0)
  T.eq("A2: delete is not called on handle 0", count(calls.deletes, 0), 0)
  T.eq("A3: no XML read is made on handle 0", count(calls.reads, 0), 0)
  T.eq("A4: lastSeenVersion is kept, not reset to an empty string", mgr.lastSeenVersion, "9.9.9")
  T.eq("A5: CD15 does not get handle 0 as a loaded header", #calls.cdXml, 0)
  local h = calls.cdHeader[1]
  T.eq("A6: CD15 gets the file as UNREADABLE", h and h.header and h.header.status, "UNREADABLE")
  T.eq("A7: CD15 gets the XML backend", h and h.backend, "XML")
  T.ok("A8: the failure is logged as an error", calls.errors >= 1)
  T.eq("A9: the field data in memory is not touched", mgr.soilSystem.fieldData[1].N, 77)
  T.eq("A19: FieldSentry, growth credit, growth block and zone yield do not load from a corrupt file",
       #calls.extLoads, 0)
  local said = false
  for _, m in ipairs(calls.infos) do if m:find("Soil data loaded", 1, true) then said = true end end
  T.eq("A20: a corrupt file does not log \"Soil data loaded\"", said, false)
end

-- A nil handle (the old meaning of "failed") takes the same branch.
do
  reset(nil)
  local mgr = newManager()
  local ok = pcall(SoilFertilityManager.loadSoilData, mgr)
  T.ok("A10: loadSoilData runs with a nil handle", ok)
  T.eq("A11: a nil handle loads nothing", #calls.sysLoads, 0)
  T.eq("A12: a nil handle is UNREADABLE to CD15",
       calls.cdHeader[1] and calls.cdHeader[1].header and calls.cdHeader[1].header.status, "UNREADABLE")
  T.eq("A21: a nil handle goes to no other loader", #calls.extLoads, 0)
end

-- Control: a good file still loads exactly as before.
do
  local good = { ["soilData#lastSeenVersion"] = "1.2.3" }
  reset(good)
  local mgr = newManager()
  local ok, err = pcall(SoilFertilityManager.loadSoilData, mgr)
  T.ok("A13: loadSoilData runs on a good file (" .. tostring(err) .. ")", ok)
  T.eq("A14: a good handle goes to soilSystem:loadFromXMLFile", calls.sysLoads[1], good)
  T.eq("A15: a good handle reads lastSeenVersion", mgr.lastSeenVersion, "1.2.3")
  T.eq("A16: a good handle goes to CD15 as a loaded header", calls.cdXml[1], good)
  T.eq("A17: a good handle is deleted once", count(calls.deletes, good), 1)
  T.eq("A18: a good file logs no error", calls.errors, 0)
  local good4 = 0
  for _, e in ipairs(calls.extLoads) do if e.h == good then good4 = good4 + 1 end end
  T.eq("A22: a good handle goes to FieldSentry, growth credit, growth block and zone yield", good4, 4)
end

-- A missing file is a new save: no header (NONE), not UNREADABLE, and no error.
do
  reset(nil, { exists = false })
  local mgr = newManager()
  local ok, err = pcall(SoilFertilityManager.loadSoilData, mgr)
  T.ok("A23: loadSoilData runs with no soilData.xml (" .. tostring(err) .. ")", ok)
  local h = calls.cdHeader[1]
  T.eq("A24: CD15 gets no header from the NONE backend",
       tostring(h and h.header) .. "/" .. tostring(h and h.backend), "nil/NONE")
  T.eq("A25: a missing file logs no error", calls.errors, 0)
  T.eq("A26: a missing file loads nothing", #calls.sysLoads + #calls.extLoads + #calls.reads, 0)
end

-- =====================================================================
-- B. _readSoilXMLSchemaMarker with a corrupt file (handle 0)
-- =====================================================================
do
  reset(0)
  local mgr = setmetatable({}, { __index = SoilFertilityManager })
  local ok, marked = pcall(SoilFertilityManager._readSoilXMLSchemaMarker, mgr)
  T.ok("B0: the marker read runs on a corrupt file", ok)
  T.eq("B1: a corrupt file counts as unmarked", marked, false)
  T.eq("B2: no XML read is made on handle 0", count(calls.reads, 0), 0)
  T.eq("B3: delete is not called on handle 0", count(calls.deletes, 0), 0)
end
do
  reset({ ["soilData#sf79PHSchema"] = 1 })
  local mgr = setmetatable({}, { __index = SoilFertilityManager })
  T.eq("B4: a good marked file still reads as marked", mgr:_readSoilXMLSchemaMarker(), true)
  T.eq("B5: and its handle is deleted once", #calls.deletes, 1)
end
-- A nil handle (the old meaning of "failed") is also unmarked, with no read and no delete.
do
  reset(nil)
  local mgr = setmetatable({}, { __index = SoilFertilityManager })
  local ok, marked = pcall(SoilFertilityManager._readSoilXMLSchemaMarker, mgr)
  T.ok("B6: the marker read runs with a nil handle", ok)
  T.eq("B7: a nil handle counts as unmarked", marked, false)
  T.eq("B8: no XML read is made with a nil handle", #calls.reads, 0)
  T.eq("B9: delete is not called with a nil handle", #calls.deletes, 0)
end

-- =====================================================================
-- C. persistLastSeenVersion with a corrupt file (handle 0)
-- =====================================================================
do
  reset(0)
  local mgr = setmetatable({ lastSeenVersion = "9.9.9" }, { __index = SoilFertilityManager })
  local ok, written = pcall(SoilFertilityManager.persistLastSeenVersion, mgr)
  T.ok("C0: persistLastSeenVersion runs on a corrupt file", ok)
  T.eq("C1: nothing is written to a corrupt file", written, false)
  T.eq("C2: no XML write is made on handle 0", count(calls.writes, 0), 0)
  T.eq("C3: saveXMLFile is not called on handle 0", count(calls.saves, 0), 0)
  T.eq("C4: delete is not called on handle 0", count(calls.deletes, 0), 0)
end
do
  local good = {}
  reset(good)
  local mgr = setmetatable({ lastSeenVersion = "9.9.9" }, { __index = SoilFertilityManager })
  T.eq("C5: a good file is written", mgr:persistLastSeenVersion(), true)
  T.eq("C6: with the version", good["soilData#lastSeenVersion"], "9.9.9")
end
do
  reset(nil)
  local mgr = setmetatable({ lastSeenVersion = "9.9.9" }, { __index = SoilFertilityManager })
  local ok, written = pcall(SoilFertilityManager.persistLastSeenVersion, mgr)
  T.ok("C7: persistLastSeenVersion runs with a nil handle", ok)
  T.eq("C8: nothing is written with a nil handle", written, false)
  T.eq("C9: no XML write, save or delete is made with a nil handle",
       #calls.writes + #calls.saves + #calls.deletes, 0)
end

-- =====================================================================
-- D. loadSoilData with the REAL soil system: a corrupt file must not wipe fieldData
-- =====================================================================
do
  reset(0)
  local sys = setmetatable({
    fieldData = { [1] = { fieldArea = 2.0, nitrogen = 77 } }, lastUpdateDay = 0,
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
  }, { __index = SoilFertilitySystem })
  local mgr = setmetatable({ soilSystem = sys, lastSeenVersion = "9.9.9" }, { __index = SoilFertilityManager })
  local ok, err = pcall(SoilFertilityManager.loadSoilData, mgr)
  T.ok("D0: loadSoilData runs with the real system (" .. tostring(err) .. ")", ok)
  T.ok("D1: a corrupt file does not wipe the field data in memory", sys.fieldData[1] ~= nil)
  T.eq("D2: the field keeps its values", sys.fieldData[1] and sys.fieldData[1].nitrogen, 77)
end

-- =====================================================================
-- E. The REAL SoilFertilitySystem:loadFromXMLFile rejects a bad handle by itself
-- =====================================================================
for _, bad in ipairs({ { "handle 0", 0 }, { "a nil handle", nil } }) do
  reset(nil)
  local sys = setmetatable({
    fieldData = { [1] = { fieldArea = 2.0, nitrogen = 77 } }, lastUpdateDay = 0,
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
  }, { __index = SoilFertilitySystem })
  local ok, err = pcall(SoilFertilitySystem.loadFromXMLFile, sys, bad[2], "soilData")
  T.ok("E0: the loader runs with " .. bad[1] .. " (" .. tostring(err) .. ")", ok)
  T.eq("E1: the loader keeps the field data with " .. bad[1],
       sys.fieldData[1] and sys.fieldData[1].nitrogen, 77)
  T.eq("E2: the loader makes no XML read with " .. bad[1], #calls.reads, 0)
end

-- =====================================================================
-- F. saveSoilData when createXMLFile cannot create the file (handle 0 or nil)
-- =====================================================================
local function savedLine()
  for _, m in ipairs(calls.infos) do if m:find("Soil data saved", 1, true) then return true end end
  return false
end
for _, bad in ipairs({ { "handle 0", 0 }, { "a nil handle", nil } }) do
  reset(nil, { create = bad[2] })
  local mgr = newManager()
  local ok, err = pcall(SoilFertilityManager.saveSoilData, mgr, g_currentMission.missionInfo)
  local tag = bad[1]
  local h = rec(bad[2])
  T.ok("F0: saveSoilData runs with " .. tag .. " (" .. tostring(err) .. ")", ok)
  T.eq("F1: the soil system writes nothing to " .. tag, count(calls.sysSaves, h), 0)
  T.eq("F2: no other saver writes to " .. tag, #calls.extSaves, 0)
  T.eq("F3: no XML write, save or delete is made on " .. tag,
       count(calls.writes, h) + count(calls.saves, h) + count(calls.deletes, h), 0)
  T.ok("F4: the failure is logged as an error with " .. tag, calls.errors >= 1)
  T.eq("F5: \"Soil data saved\" is not logged with " .. tag, savedLine(), false)
end
do
  local good = {}
  reset(nil, { create = good })
  local mgr = newManager()
  local ok, err = pcall(SoilFertilityManager.saveSoilData, mgr, g_currentMission.missionInfo)
  T.ok("F6: saveSoilData runs with a good handle (" .. tostring(err) .. ")", ok)
  T.eq("F7: a good handle goes to the soil system", calls.sysSaves[1], good)
  T.eq("F8: a good handle is saved and deleted once", count(calls.saves, good) .. "/" .. count(calls.deletes, good), "1/1")
  T.eq("F9: a good save logs \"Soil data saved\" and no error", tostring(savedLine()) .. "/" .. calls.errors, "true/0")
end

fileExists, loadXMLFile, delete = saved.fileExists, saved.loadXMLFile, saved.delete
getXMLInt, getXMLString, setXMLString = saved.getXMLInt, saved.getXMLString, saved.setXMLString
getXMLFloat, getXMLBool, hasXMLProperty = saved.getXMLFloat, saved.getXMLBool, saved.hasXMLProperty
saveXMLFile, CD15Save, FieldSentry_API = saved.saveXMLFile, saved.CD15Save, saved.FieldSentry_API
createXMLFile = saved.createXMLFile
SoilLogger.info = saved.logInfo
SoilStateLedgerBridge, GroundConditionSave = saved.SoilStateLedgerBridge, saved.GroundConditionSave
SoilLogger.error = saved.logError
g_currentMission.missionInfo = saved.missionInfo
