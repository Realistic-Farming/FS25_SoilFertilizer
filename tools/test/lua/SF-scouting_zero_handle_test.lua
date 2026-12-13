-- SF-scouting_zero_handle_test.lua: the walked-mask own-file fallback must treat an
-- XML handle of 0 as a failed file, like the other four soilData sites (#1187).
--
-- THE BUG. loadXMLFile and createXMLFile return 0 when they cannot load or create a
-- file (LUADOC engine/XML). In Lua 0 is true, so `if xmlFile == nil then return end`
-- lets 0 through. SoilScoutingBridge.loadFallback and .saveFallback then used handle 0:
-- the save wrote to it and saved and deleted it, the load read from it and deleted it.
-- Both ran inside a pcall, so the cost was engine calls on a dead handle and a vague
-- "fallback ... failed" line, not a crash.
--
-- The bench gives numbers a method table (debug.setmetatable) that RECORDS the call, so a
-- method call on handle 0 is seen and not a Lua error. Global setXMLInt, saveXMLFile and
-- delete are recorded the same way. A good handle is a table with the same methods.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/SpatialScouting.lua, src/integrations/SoilScoutingBridge.lua

local B = SoilScoutingBridge
local PATH = "/save/" .. B.XML_FILE

local saved = {
  g_server = g_server, loadXMLFile = loadXMLFile, createXMLFile = createXMLFile, fileExists = fileExists,
  setXMLInt = setXMLInt, saveXMLFile = saveXMLFile, delete = delete,
  warning = SoilLogger.warning, info = SoilLogger.info, missionInfo = g_currentMission.missionInfo,
  ledgerActive = B.ledgerActive,
}

local calls, warnings
local nextHandle, exists
local function reset(handle, opts)
  opts = opts or {}
  nextHandle = handle
  exists = opts.exists ~= false
  calls = { methods = {}, setInt = {}, saves = {}, deletes = {}, creates = 0, loads = 0 }
  warnings = {}
  B.ledgerActive = opts.ledgerActive or false
  if opts.client then g_server = nil else g_server = {} end
end

-- A number handle has methods that record, so a call on 0 is counted.
debug.setmetatable(0, { __index = function(_, name)
  return function(self, ...) calls.methods[#calls.methods + 1] = { name = name, handle = self } end
end })

local function goodHandle()
  local h = { isGood = true, children = {} }
  h.getInt = function(_, key) if key == "spatialScouting#ageLimitDays" then return 7 end return nil end
  h.getChild = function() return nil end
  h.getChildren = function() return function() return nil end end
  h.createChild = function() return { createChild = function() return { setInt = function() end, setString = function() end, setFloat = function() end } end,
                                       setInt = function() end, setString = function() end, setFloat = function() end } end
  return h
end

g_currentMission.missionInfo = { savegameDirectory = "/save" }
fileExists = function(p) return exists and p == PATH end
loadXMLFile = function(_n, p) calls.loads = calls.loads + 1; if p == PATH then return nextHandle end end
createXMLFile = function(_n, p) calls.creates = calls.creates + 1; if p == PATH then return nextHandle end end
setXMLInt = function(h) calls.setInt[#calls.setInt + 1] = h end
saveXMLFile = function(h) calls.saves[#calls.saves + 1] = h; return true end
delete = function(h) calls.deletes[#calls.deletes + 1] = h end
-- The bridge reads and writes through the global forms (#1256). A good handle answers
-- them through its own methods.
getXMLInt = function(h, key) if type(h) == "table" and h.getInt then return h:getInt(key) end end
getXMLFloat = function() return nil end
getXMLString = function() return nil end
hasXMLProperty = function() return false end
setXMLString = function() end
setXMLFloat = function() end
SoilLogger.warning = function(fmt, ...) warnings[#warnings + 1] = string.format(fmt, ...) end
SoilLogger.info = function() end

local function mask()
  local m = SpatialScouting.new()
  m:arm({ available = true, readValueAtWorld = function() return 40 end, writeValueAtWorld = function() end })
  m:noteWalk(1, 5, "1", 100, 40, 5, 5)
  return m
end
local function anyWarn(sub) for _, w in ipairs(warnings) do if w:find(sub, 1, true) then return true end end return false end
local function onZero(list) local n = 0 for _, h in ipairs(list) do if h == 0 then n = n + 1 end end return n end

-- ── L: loadFallback ──────────────────────────────────────────────────────────
do
  reset(0)
  local m = SpatialScouting.new()
  local desers = 0
  local orig = m.deserialize
  m.deserialize = function(...) desers = desers + 1 return orig(...) end
  B.loadFallback(m)
  T.eq("L1 handle 0: no method call on the dead handle", #calls.methods, 0)
  T.eq("L2 handle 0: delete is not called on it", onZero(calls.deletes), 0)
  T.eq("L3 handle 0: the mask is not asked to deserialize", desers, 0)
  T.ok("L4 handle 0: the warning says the file could not be read", anyWarn("could not be read"))
  T.ok("L5 handle 0: it is not the vague 'failed' line", not anyWarn("failed"))
  T.eq("L6 handle 0: the mask stays empty", next(m.masks), nil)

  reset(nil)
  B.loadFallback(m)
  T.eq("L7 handle nil: no method call", #calls.methods, 0)
  T.eq("L8 handle nil: no delete", #calls.deletes, 0)
  T.ok("L8b handle nil: reported as unreadable, like 0", anyWarn("could not be read"))

  reset(goodHandle())
  local m2 = SpatialScouting.new()
  B.loadFallback(m2)
  T.eq("L9 a good handle is read to the end and deleted once", #calls.deletes, 1)
  T.eq("L10 a good handle gives no warning", #warnings, 0)
  T.eq("L11 a good handle: the age limit comes through", m2.ageLimitDays, 7)

  reset(0, { client = true })
  B.loadFallback(SpatialScouting.new())
  T.eq("L12 a client never opens the file", calls.loads, 0)
  reset(0, { ledgerActive = true })
  B.loadFallback(SpatialScouting.new())
  T.eq("L13 with the ledger active the file is not opened", calls.loads, 0)
  reset(0, { exists = false })
  B.loadFallback(SpatialScouting.new())
  T.eq("L14 a missing file is not opened and says nothing", calls.loads + #warnings, 0)
  reset(0)
  B.loadFallback(nil)
  T.eq("L15 no mask: nothing is opened", calls.loads, 0)
end

-- ── S: saveFallback ──────────────────────────────────────────────────────────
do
  reset(0)
  B.saveFallback(mask())
  T.eq("S1 handle 0: no setXMLInt on it", onZero(calls.setInt), 0)
  T.eq("S2 handle 0: no saveXMLFile on it", onZero(calls.saves), 0)
  T.eq("S3 handle 0: no delete on it", onZero(calls.deletes), 0)
  T.eq("S4 handle 0: no method call on it", #calls.methods, 0)
  T.ok("S5 handle 0: the warning says the file could not be created", anyWarn("could not create"))
  T.ok("S6 handle 0: it is not the vague 'failed' line", not anyWarn("failed"))

  reset(nil)
  B.saveFallback(mask())
  T.eq("S7 handle nil: nothing written", #calls.setInt + #calls.saves + #calls.deletes, 0)
  T.ok("S7b handle nil: reported as not created, like 0", anyWarn("could not create"))

  reset(goodHandle())
  B.saveFallback(mask())
  T.eq("S8 a good handle is saved once", #calls.saves, 1)
  T.eq("S9 a good handle is deleted once", #calls.deletes, 1)
  T.eq("S10 a good handle gives no warning", #warnings, 0)

  reset(0, { client = true })
  B.saveFallback(mask())
  T.eq("S11 a client never creates the file", calls.creates, 0)
  reset(0, { ledgerActive = true })
  B.saveFallback(mask())
  T.eq("S12 with the ledger active the file is not created", calls.creates, 0)
  reset(0)
  B.saveFallback(nil)
  T.eq("S13 no mask: nothing is created", calls.creates, 0)
end

debug.setmetatable(0, nil)
g_server, loadXMLFile, createXMLFile, fileExists = saved.g_server, saved.loadXMLFile, saved.createXMLFile, saved.fileExists
setXMLInt, saveXMLFile, delete = saved.setXMLInt, saved.saveXMLFile, saved.delete
SoilLogger.warning, SoilLogger.info = saved.warning, saved.info
g_currentMission.missionInfo = saved.missionInfo
B.ledgerActive = saved.ledgerActive
