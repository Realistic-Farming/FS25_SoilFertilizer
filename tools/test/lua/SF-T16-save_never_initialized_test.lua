-- SF-T16-save_never_initialized_test.lua: a save while the soil system never started must not
-- write soilData.xml or the value layers.
--
-- THE BUG (audit row T16). SoilFertilityManager.new builds the soil system, but only
-- activateSoilSystem (initialize + loadSoilData) fills it, and that is skipped when the mod is
-- off in the settings or Precision Farming forced it off. The career save hook still called
-- saveSoilData, which wrote the empty fieldData over the saved soilData.xml and wrote the value
-- layers. The guard is on "never initialized", NOT on settings.enabled: a mod switched off
-- during the session (SoilDisable) holds its loaded data and must still save it.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/hooks/HookManager.lua, src/SoilFertilityManager.lua

local saved = {
  createXMLFile = createXMLFile, setXMLString = setXMLString, saveXMLFile = saveXMLFile, delete = delete,
  fileExists = fileExists,
  CD15Save = CD15Save, FieldSentry_API = FieldSentry_API, GroundConditionSave = GroundConditionSave,
  SoilStateLedgerBridge = SoilStateLedgerBridge, SoilMaterialDownBridge = SoilMaterialDownBridge,
  missionInfo = g_currentMission.missionInfo, logInfo = SoilLogger.info,
}
local created, layerSaves, sysSaves
-- The native file probe is present in FS25. This fixture starts with no fine sidecars.
fileExists = function() return false end
createXMLFile = function(_n, path) created[#created + 1] = path return 5 end
setXMLString = function() end
saveXMLFile = function() return true end
delete = function() end
SoilLogger.info = function() end
CD15Save, FieldSentry_API, GroundConditionSave, SoilStateLedgerBridge, SoilMaterialDownBridge = nil, nil, nil, nil, nil
g_currentMission.missionInfo = { savegameDirectory = "/save" }

local function manager(opts)
  created, layerSaves, sysSaves = {}, 0, 0
  local settings = { enabled = opts.enabled ~= false }
  local sys = SoilFertilitySystem.new(settings)
  sys.isInitialized = opts.initialized
  sys.saveToXMLFile = function() sysSaves = sysSaves + 1 end
  sys.valueMaps = { saveToSavegame = function() layerSaves = layerSaves + 1 return true, {} end }
  return setmetatable({ soilSystem = sys, settings = settings, lastSeenVersion = "1" },
                      { __index = SoilFertilityManager })
end

-- A. mod off in the settings at load: activateSoilSystem never ran (isInitialized false).
do
  local m = manager({ enabled = false, initialized = false })
  local ok, err = pcall(m.saveSoilData, m)
  T.ok("A0: saveSoilData runs (" .. tostring(err) .. ")", ok)
  T.eq("A1: soilData.xml is not created", #created, 0)
  T.eq("A2: the system does not write itself", sysSaves, 0)
  T.eq("A3: the value layers are not saved", layerSaves, 0)
end

-- B. Precision Farming forced it off: settings.enabled false in memory, never initialized.
do
  local m = manager({ enabled = false, initialized = nil })
  pcall(m.saveSoilData, m)
  T.eq("B1: an unset flag counts as never initialized: nothing written", #created + sysSaves + layerSaves, 0)
end

-- C. control: a started system saves.
do
  local m = manager({ enabled = true, initialized = true })
  pcall(m.saveSoilData, m)
  T.eq("C1: soilData.xml is created", created[1], "/save/soilData.xml")
  T.eq("C2: the system writes itself", sysSaves, 1)
  T.eq("C3: the value layers are saved", layerSaves, 1)
end

-- D. switched off during the session (SoilDisable): data is loaded and must still be saved.
do
  local m = manager({ enabled = false, initialized = true })
  pcall(m.saveSoilData, m)
  T.eq("D1: a started system switched off in the session still writes soilData.xml", #created, 1)
  T.eq("D2: and its layers", layerSaves, 1)
end

-- E. a second save after a never-initialized one still behaves per state (no sticky flag).
do
  local m = manager({ enabled = false, initialized = false })
  pcall(m.saveSoilData, m)
  m.soilSystem.isInitialized = true
  pcall(m.saveSoilData, m)
  T.eq("E1: once the system starts, the next save writes", #created, 1)
end


-- F. the carry-forward: the save writes to a staging folder that replaces the save folder, so the
--    soil files of the real folder must be copied into the staging folder (and never over a file
--    already there).
do
  local sv = { gup = getUserProfileAppPath, Files = Files, copyFile = copyFile, fileExists = fileExists, mi = g_currentMission.missionInfo }
  local copies, present
  getUserProfileAppPath = function() return "/profile/" end
  Files = { new = function(dir)
    local list = {}
    for _, n in ipairs({ "soilData.xml", "sfMaterialDown.xml", "sfSpatialScouting.xml", "sfSoilMap_N.grle", "sfSoilMap_PH.grle", "soilDisease.xml", "farms.xml", "sfSoilMap_x.png", "sfSoilMap_Dir.grle" }) do
      list[#list + 1] = { filename = n, isDirectory = (n == "sfSoilMap_Dir.grle") }
    end
    return { files = list }
  end }
  copyFile = function(src, dst, overwrite) copies[#copies + 1] = { src, dst, overwrite } present[dst] = true return true end
  fileExists = function(path) return present[path] == true end
  g_currentMission.missionInfo = { savegameDirectory = "/profile/tempsavegame", savegameIndex = 20 }

  copies, present = {}, {}
  local m = manager({ enabled = false, initialized = false })
  pcall(m.saveSoilData, m)
  local byName = {}
  for _, c in ipairs(copies) do byName[c[2]] = c end
  T.eq("F1: soilData.xml is carried into the staging folder", byName["/profile/tempsavegame/soilData.xml"] ~= nil and byName["/profile/tempsavegame/soilData.xml"][1], "/profile/savegame20/soilData.xml")
  T.ok("F2: the value layers are carried", byName["/profile/tempsavegame/sfSoilMap_N.grle"] ~= nil and byName["/profile/tempsavegame/sfSoilMap_PH.grle"] ~= nil)
  T.ok("F3: soilDisease.xml is carried", byName["/profile/tempsavegame/soilDisease.xml"] ~= nil)
  T.ok("F4: files that are not the soil files, and folders, are not copied", byName["/profile/tempsavegame/farms.xml"] == nil and byName["/profile/tempsavegame/sfSoilMap_x.png"] == nil and byName["/profile/tempsavegame/sfSoilMap_Dir.grle"] == nil)
  T.eq("F5: six files copied", #copies, 6)
  T.ok("F6: a staged file of the same name is overwritten", byName["/profile/tempsavegame/soilData.xml"] ~= nil and byName["/profile/tempsavegame/soilData.xml"][3] == true)
  T.ok("F6b: the MaterialDown sidecar is carried", byName["/profile/tempsavegame/sfMaterialDown.xml"] ~= nil)
  T.eq("F7: nothing is created by the guard", #created, 0)

  copies, present = {}, { ["/profile/tempsavegame/soilData.xml"] = true }
  pcall(m.saveSoilData, m)
  T.eq("F8: a stale file already staged does not stop the copy", #copies, 6)

  -- a copy that says true but leaves no file at the target counts as failed
  copies, present = {}, {}
  copyFile = function(src, dst, overwrite) copies[#copies + 1] = { src, dst, overwrite } return true end
  local warnsA = 0
  local swa = SoilLogger.warning
  SoilLogger.warning = function() warnsA = warnsA + 1 end
  pcall(m.saveSoilData, m)
  SoilLogger.warning = swa
  T.ok("F8a: a copy that returns true but leaves no file warns for each file", warnsA == 6)
  -- a copy that fails is warned about and not counted
  copies, present = {}, {}
  local warns = 0
  local sw = SoilLogger.warning
  SoilLogger.warning = function() warns = warns + 1 end
  copyFile = function() return false end
  pcall(m.saveSoilData, m)
  T.ok("F8b: a failed copy warns once per file", warns == 6)
  -- a copy that returns false while a stale file stands at the target is still a failure
  warns = 0
  copies, present = {}, {}
  for _, n in ipairs({ "soilData.xml", "sfMaterialDown.xml", "sfSpatialScouting.xml", "sfSoilMap_N.grle", "sfSoilMap_PH.grle", "soilDisease.xml" }) do present["/profile/tempsavegame/" .. n] = true end
  SoilLogger.warning = function() warns = warns + 1 end
  pcall(m.saveSoilData, m)
  T.ok("F8d: copyFile false with a stale target file warns for each file", warns == 6)
  warns = 0
  copyFile = function(src, dst, overwrite) copies[#copies + 1] = { src, dst, overwrite } present[dst] = true return true end
  Files = { new = function() return { files = {} } end }
  warns = 0
  pcall(m.saveSoilData, m)
  T.ok("F8c: no soil file in the live folder warns", warns == 1)
  SoilLogger.warning = sw
  Files = { new = function(dir)
    local list = {}
    for _, n in ipairs({ "soilData.xml", "sfMaterialDown.xml", "sfSpatialScouting.xml", "sfSoilMap_N.grle", "sfSoilMap_PH.grle", "soilDisease.xml", "farms.xml", "sfSoilMap_x.png", "sfSoilMap_Dir.grle" }) do
      list[#list + 1] = { filename = n, isDirectory = (n == "sfSoilMap_Dir.grle") }
    end
    return { files = list }
  end }

  -- the live folder is the staging folder: nothing to carry
  copies, present = {}, {}
  g_currentMission.missionInfo = { savegameDirectory = "/profile/savegame20", savegameIndex = 20 }
  pcall(m.saveSoilData, m)
  T.eq("F9: the same folder is not copied onto itself", #copies, 0)

  -- no save index (a client or a console save): no copy, no error
  g_currentMission.missionInfo = { savegameDirectory = "/profile/tempsavegame" }
  copies = {}
  local okNoIdx = pcall(m.saveSoilData, m)
  T.ok("F10: no save index: no copy and no error", okNoIdx and #copies == 0)

  -- a started system never carries (it writes)
  g_currentMission.missionInfo = { savegameDirectory = "/profile/tempsavegame", savegameIndex = 20 }
  copies = {}
  local started = manager({ enabled = true, initialized = true })
  pcall(started.saveSoilData, started)
  T.eq("F11: a started system writes and does not carry", #copies, 0)

  getUserProfileAppPath, Files, copyFile, fileExists = sv.gup, sv.Files, sv.copyFile, sv.fileExists
  g_currentMission.missionInfo = sv.mi
end

fileExists = saved.fileExists

-- A staged save must inspect the committed slot, even when the staging folder
-- has no fine files. A missing or conflicting slot cannot authorize the write.
do
  local oldInfo, oldProfile, oldProbe = g_currentMission.missionInfo, getUserProfileAppPath, fileExists
  getUserProfileAppPath = function() return "/profile/" end
  g_currentMission.missionInfo = { savegameDirectory = "/profile/tempsavegame", savegameIndex = 20 }
  local m = manager({ enabled = true, initialized = true })
  fileExists = function() return false end
  local receipt = SoilFertilityManager.saveSoilData(m)
  T.eq("absent committed fine files allow the ordinary staged write", created[1], "/profile/tempsavegame/soilData.xml")
  m.soilLoadState = nil
  created, layerSaves, sysSaves = {}, 0, 0
  for _, name in ipairs({ "soilFineGrid.xml", "soilFineGridSeal.xml" }) do
    fileExists = function(path) return path == "/profile/savegame20/" .. name end
    local receipt = SoilFertilityManager.saveSoilData(m)
    T.eq("committed " .. name .. " holds the legacy save", receipt and receipt.reason, "LATCHED")
    m.soilLoadState = nil
    T.eq("no staging XML for " .. name, #created, 0)
  end
  fileExists = function() error("probe unavailable") end
  local receipt = SoilFertilityManager.saveSoilData(m)
  T.eq("uncertain committed probe holds", receipt and receipt.reason, "LATCHED")
  m.soilLoadState = nil
  g_currentMission.missionInfo.savegameIndex = nil
  receipt = SoilFertilityManager.saveSoilData(m)
  T.eq("staging without a slot holds", receipt and receipt.reason, "LATCHED")
  g_currentMission.missionInfo, getUserProfileAppPath, fileExists = oldInfo, oldProfile, oldProbe
end

createXMLFile, setXMLString, saveXMLFile, delete = saved.createXMLFile, saved.setXMLString, saved.saveXMLFile, saved.delete
CD15Save, FieldSentry_API, GroundConditionSave = saved.CD15Save, saved.FieldSentry_API, saved.GroundConditionSave
SoilStateLedgerBridge, SoilMaterialDownBridge = saved.SoilStateLedgerBridge, saved.SoilMaterialDownBridge
g_currentMission.missionInfo = saved.missionInfo
SoilLogger.info = saved.logInfo
