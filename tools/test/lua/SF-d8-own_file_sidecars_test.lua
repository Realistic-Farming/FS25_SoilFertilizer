-- SF-d8-own_file_sidecars_test.lua: without StateLedger the spatial scouting mask, the
-- compost batches and the Water Record are saved in the savegame folder and read back.
--
-- THE BUG (audit D8). Three sidecars persist only through StateLedger:
--   * the walked mask: SoilScoutingBridge.saveFallback existed and had no caller;
--   * the compost batches: CompostManager.SAVE_FILE was declared and never used;
--   * the Water Record: "session-only" without the ledger.
-- So a save and reload without StateLedger lost every walked cell, every batch in the
-- compost heap and every frozen water verdict.
--
-- The bench has a fake disk behind the engine's handle XML API (numbers as handles are
-- modelled by tables here; the production code uses only the global form). Group S drives
-- the REAL SoilFertilityManager:saveSoilData, the one call the career save makes.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/SpatialScouting.lua, src/integrations/MaterialDownCodec.lua, src/CompostManager.lua, src/MaterialWetness.lua, src/integrations/SoilScoutingBridge.lua, src/integrations/SoilMaterialDownBridge.lua, src/SoilFertilityManager.lua

local saved = {
  g_server = g_server, createXMLFile = createXMLFile, loadXMLFile = loadXMLFile, fileExists = fileExists,
  saveXMLFile = saveXMLFile, delete = delete, setXMLString = setXMLString, setXMLInt = setXMLInt,
  setXMLFloat = setXMLFloat, getXMLString = getXMLString, getXMLInt = getXMLInt, getXMLFloat = getXMLFloat,
  hasXMLProperty = hasXMLProperty, missionInfo = g_currentMission and g_currentMission.missionInfo,
  mission = g_currentMission, warning = SoilLogger.warning, info = SoilLogger.info, error = SoilLogger.error,
  scoutLedger = SoilScoutingBridge.ledgerActive, waterLedger = SoilMaterialDownBridge.waterLedgerActive,
  compostLedger = CompostManager.ledgerActive,
}

local function P(f, ...) if type(f) ~= "function" then return nil end return f(...) end
local DIR = "/save"
local WATER_FILE = SoilMaterialDownBridge.WATER_XML_FILE or "sfMaterialWaterBook.xml"
local disk, nextId, warnings
local function reset()
  disk, nextId, warnings = {}, 0, {}
  g_server = {}
  SoilScoutingBridge.ledgerActive = false
  SoilMaterialDownBridge.waterLedgerActive = false
  CompostManager.ledgerActive = false
  g_currentMission = { missionInfo = { savegameDirectory = DIR }, _isServer = true }
  function g_currentMission:getIsServer() return self._isServer end
end

local function newHandle(path, props) return { path = path, props = props or {} } end
local dead = 0   -- calls made on a dead handle (0), counted by the recording stubs
local createReturns
createXMLFile = function(_n, path) if createReturns ~= nil then return createReturns end return newHandle(path) end
local loadReturns
loadXMLFile = function(_n, path) if loadReturns ~= nil then return loadReturns end if disk[path] == nil then return 0 end
  local p = {} for k, v in pairs(disk[path]) do p[k] = v end return newHandle(path, p) end
fileExists = function(path) return disk[path] ~= nil end
saveXMLFile = function(h) if type(h) ~= "table" then dead = dead + 1 return false end local p = {} for k, v in pairs(h.props) do p[k] = v end disk[h.path] = p return true end
delete = function() end
setXMLString = function(h, k, v) if type(h) ~= "table" then dead = dead + 1 return end h.props[k] = tostring(v) end
setXMLInt = setXMLString
setXMLFloat = setXMLString
getXMLString = function(h, k) if type(h) ~= "table" then dead = dead + 1 return nil end return h.props[k] end
getXMLInt = function(h, k) return tonumber(h.props[k]) end
getXMLFloat = getXMLInt
hasXMLProperty = function(h, key)
  if type(h) ~= "table" then dead = dead + 1 return false end
  if h.props[key] ~= nil then return true end
  for k in pairs(h.props) do
    if k:sub(1, #key + 1) == key .. "#" or k:sub(1, #key + 1) == key .. "." then return true end
  end
  return false
end
SoilLogger.warning = function(fmt, ...) warnings[#warnings + 1] = string.format(fmt, ...) end
SoilLogger.info = function() end
SoilLogger.error = function() end

local function newCompost()
  local m = CompostManager.new()
  return m
end
local function newMask()
  local m = SpatialScouting.new()
  m:arm({ available = true, readValueAtWorld = function() return 40 end, writeValueAtWorld = function() end })
  return m
end
local function newWater()
  local w = MaterialWetness.new()
  return w
end

-- ── C: compost batches ───────────────────────────────────────────────────────
do
  reset()
  local m = newCompost()
  m._markDirty = function() end
  m:startBatch(2, { MANURE = 1000, BIOSOLIDS = 100 })
  m:startBatch(1, { SILAGE = 200 })
  m:tickDay(3)
  T.ok("C1 saveFallback reports a save", P(m.saveFallback, m) == true)
  T.ok("C2 the file is in the savegame folder under SAVE_FILE", disk[DIR .. "/" .. CompostManager.SAVE_FILE] ~= nil)

  local m2 = newCompost()
  T.ok("C3 loadFallback reports a load", P(m2.loadFallback, m2) == true)
  local a, b = m2.batches[1], m2.batches[2]
  T.ok("C4 both batches are back", a ~= nil and b ~= nil)
  T.eq("C5 batch 1 days left", a and a.daysRemaining, 11)
  T.eq("C6 batch 1 farm", a and a.farmId, 2)
  T.eq("C7 batch 1 feedstock litres", a and a.feedstocks.MANURE, 1000)
  T.eq("C8 batch 1 not organic safe (biosolids)", a and a.organicSafe, false)
  T.eq("C9 batch 2 output", b and b.outputLitres, 60)
  T.eq("C10 the id counter carries on", m2.nextBatchId, 3)

  -- a ready batch keeps ready
  m:tickDay(20)
  P(m.saveFallback, m)
  local m3 = newCompost()
  P(m3.loadFallback, m3)
  T.eq("C11 a ready batch stays ready", m3.batches[1] and m3.batches[1].ready, true)

  -- the ledger owns the state: no file, no read
  reset()
  CompostManager.ledgerActive = true
  local m4 = newCompost(); m4._markDirty = function() end
  m4:startBatch(1, { MANURE = 10 })
  T.ok("C12 with the ledger active nothing is written", P(m4.saveFallback, m4) == false and next(disk) == nil)
  CompostManager.ledgerActive = false
  P(m4.saveFallback, m4)
  CompostManager.ledgerActive = true
  local m5 = newCompost()
  T.ok("C13 with the ledger active nothing is read", P(m5.loadFallback, m5) == false and next(m5.batches) == nil)
  CompostManager.ledgerActive = false

  -- a client never writes or reads
  g_currentMission._isServer = false
  T.ok("C14 a client does not write", P(m4.saveFallback, m4) == false)
  T.ok("C15 a client does not read", P(CompostManager.loadFallback, newCompost()) == false)
  g_currentMission._isServer = true

  -- no file: a new save, quiet
  reset()
  local m6 = newCompost()
  T.ok("C16 no file loads nothing", P(m6.loadFallback, m6) == false)
  T.eq("C17 a missing file is not a warning", #warnings, 0)

  -- an unreadable file warns and keeps the manager empty
  reset()
  disk[DIR .. "/" .. CompostManager.SAVE_FILE] = { ["compost.entries.entry(0)#kt"] = "q" }
  local m7 = newCompost()
  T.ok("C18 a bad file loads nothing", P(m7.loadFallback, m7) == false and next(m7.batches) == nil)
  T.eq("C19 a bad file warns once", #warnings, 1)

  -- empty heap round trips
  reset()
  local m8 = newCompost()
  T.ok("C20 an empty heap saves", P(m8.saveFallback, m8) == true)
  T.ok("C21 an empty heap loads", P(CompostManager.loadFallback, newCompost()) == true)

  -- no savegame directory
  reset()
  g_currentMission.missionInfo = {}
  T.ok("C22 no savegame folder: no write", P(m8.saveFallback, m8) == false)
end

-- ── H: the engine returns a handle of 0 when it cannot create or read a file ──
do
  reset()
  local m = newCompost(); m._markDirty = function() end
  m:startBatch(1, { MANURE = 10 })
  createReturns = 0
  T.ok("H1 a create that returns 0 is a failed save", P(m.saveFallback, m) == false)
  T.eq("H2 and it says so", #warnings, 1)
  T.eq("H2b and nothing is written to handle 0", dead, 0)
  createReturns = nil
  P(m.saveFallback, m)
  T.eq("H3 a saved file carries a schema", disk[DIR .. "/" .. CompostManager.SAVE_FILE] and disk[DIR .. "/" .. CompostManager.SAVE_FILE]["compost#schema"], "1")
  warnings = {}
  loadReturns = 0
  local m2 = newCompost()
  T.ok("H4 a load that returns 0 reads nothing", P(m2.loadFallback, m2) == false and next(m2.batches) == nil)
  T.eq("H5 and it warns", #warnings, 1)
  T.eq("H5b and nothing is read from handle 0", dead, 0)
  loadReturns = nil
end

-- ── W: the Water Record ──────────────────────────────────────────────────────
do
  reset()
  local w = newWater()
  w.appliedThroughDay = 41
  w.waterRecord = { [40] = { water = true, source = "rain", derived = false }, [41] = { water = false, source = "none", derived = true } }
  w.recordDays = { 40, 41 }
  T.ok("W1 saveWaterFallback reports a save", P(SoilMaterialDownBridge.saveWaterFallback, w) == true)
  T.ok("W2 the file is in the savegame folder", disk[DIR .. "/" .. WATER_FILE] ~= nil)
  local w2 = newWater()
  T.ok("W3 loadWaterFallback reports a load", P(SoilMaterialDownBridge.loadWaterFallback, w2) == true)
  T.eq("W4 the watermark", w2.appliedThroughDay, 41)
  T.eq("W5 a rain verdict", w2.waterRecord[40] and w2.waterRecord[40].water, true)
  T.eq("W6 its source", w2.waterRecord[40] and w2.waterRecord[40].source, "rain")
  T.eq("W7 a derived verdict", w2.waterRecord[41] and w2.waterRecord[41].derived, true)
  T.eq("W8 the day ring", #w2.recordDays, 2)

  SoilMaterialDownBridge.waterLedgerActive = true
  disk = {}
  T.ok("W9 with the ledger active nothing is written", P(SoilMaterialDownBridge.saveWaterFallback, w) == false and next(disk) == nil)
  SoilMaterialDownBridge.waterLedgerActive = false
  P(SoilMaterialDownBridge.saveWaterFallback, w)
  SoilMaterialDownBridge.waterLedgerActive = true
  T.ok("W10 with the ledger active nothing is read", P(SoilMaterialDownBridge.loadWaterFallback, newWater()) == false)
  SoilMaterialDownBridge.waterLedgerActive = false
  g_server = nil
  T.ok("W11 a client does not write", P(SoilMaterialDownBridge.saveWaterFallback, w) == false)
  T.ok("W12 a client does not read", P(SoilMaterialDownBridge.loadWaterFallback, newWater()) == false)
  g_server = {}
  reset()
  T.ok("W13 no file loads nothing and says nothing", P(SoilMaterialDownBridge.loadWaterFallback, newWater()) == false and #warnings == 0)
  -- merge never replace: a verdict already in memory is kept
  reset()
  P(SoilMaterialDownBridge.saveWaterFallback, w)
  local w3 = newWater()
  w3.waterRecord[40] = { water = false, source = "mem", derived = false }
  w3.recordDays = { 40 }
  P(SoilMaterialDownBridge.loadWaterFallback, w3)
  T.eq("W14 a frozen verdict is not overwritten by the file", w3.waterRecord[40].source, "mem")
  -- empty record
  reset()
  T.ok("W15 an empty record saves", P(SoilMaterialDownBridge.saveWaterFallback, newWater()) == true)
  T.ok("W16 an empty record loads", P(SoilMaterialDownBridge.loadWaterFallback, newWater()) == true)
end

-- ── S: the career save writes all three ──────────────────────────────────────
do
  reset()
  local mask = newMask()
  mask:noteWalk(1, 5, "1", 100, 40, 5, 5)
  local water = newWater()
  water.waterRecord = { [7] = { water = true, source = "rain", derived = false } }
  water.recordDays = { 7 }
  water.appliedThroughDay = 7
  g_CompostManager = newCompost(); g_CompostManager._markDirty = function() end
  g_CompostManager:startBatch(1, { MANURE = 100 })
  local sys = { isInitialized = true, fieldData = {}, spatialScouting = mask, materialWetness = water }
  sys.saveToXMLFile = function() end
  local mgr = setmetatable({ soilSystem = sys }, { __index = SoilFertilityManager })
  local ok, err = pcall(SoilFertilityManager.saveSoilData, mgr, g_currentMission.missionInfo)
  T.ok("S0 saveSoilData runs (" .. tostring(err) .. ")", ok)
  T.ok("S1 the scouting file is written by the career save", disk[DIR .. "/" .. SoilScoutingBridge.XML_FILE] ~= nil)
  T.ok("S2 the water book file is written by the career save", disk[DIR .. "/" .. WATER_FILE] ~= nil)
  T.ok("S3 the compost file is written by the career save", disk[DIR .. "/" .. CompostManager.SAVE_FILE] ~= nil)

  local mask2 = newMask()
  SoilScoutingBridge.loadFallback(mask2)
  T.eq("S4 the walked cell comes back", mask2.masks[1] and mask2.masks[1][5] and mask2.masks[1][5]["1"] and mask2.masks[1][5]["1"].day, 100)

  -- with every ledger active the career save writes none of the three
  disk = {}
  SoilScoutingBridge.ledgerActive = true
  SoilMaterialDownBridge.waterLedgerActive = true
  CompostManager.ledgerActive = true
  pcall(SoilFertilityManager.saveSoilData, mgr, g_currentMission.missionInfo)
  T.eq("S5 with the ledger active no sidecar file is written", disk[DIR .. "/" .. SoilScoutingBridge.XML_FILE] == nil
    and disk[DIR .. "/" .. WATER_FILE] == nil and disk[DIR .. "/" .. CompostManager.SAVE_FILE] == nil, true)

  -- a system without a scouting mask, wetness or compost manager still saves
  SoilScoutingBridge.ledgerActive = false
  SoilMaterialDownBridge.waterLedgerActive = false
  CompostManager.ledgerActive = false
  g_CompostManager = nil
  local bare = setmetatable({ soilSystem = { fieldData = {}, saveToXMLFile = function() end } }, { __index = SoilFertilityManager })
  T.ok("S6 a save without the three subsystems does not throw", pcall(SoilFertilityManager.saveSoilData, bare, g_currentMission.missionInfo))
end

g_server, createXMLFile, loadXMLFile, fileExists = saved.g_server, saved.createXMLFile, saved.loadXMLFile, saved.fileExists
saveXMLFile, delete, setXMLString, setXMLInt, setXMLFloat = saved.saveXMLFile, saved.delete, saved.setXMLString, saved.setXMLInt, saved.setXMLFloat
getXMLString, getXMLInt, getXMLFloat, hasXMLProperty = saved.getXMLString, saved.getXMLInt, saved.getXMLFloat, saved.hasXMLProperty
g_currentMission = saved.mission
SoilLogger.warning, SoilLogger.info, SoilLogger.error = saved.warning, saved.info, saved.error
SoilScoutingBridge.ledgerActive, SoilMaterialDownBridge.waterLedgerActive, CompostManager.ledgerActive = saved.scoutLedger, saved.waterLedger, saved.compostLedger
g_CompostManager = nil
