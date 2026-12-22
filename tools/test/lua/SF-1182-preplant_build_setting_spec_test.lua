-- SF-1182-preplant_build_setting_spec_test.lua: the pre-plant P/K build is a player setting,
-- on by default, and only a mineral P/K product builds (#1182, the owner's decisions on #1185).
--
-- THE SETTING (preplantBuild). One SettingsSchema entry drives the save, the load, the full
-- sync and the change and sync events; the panel row also needs its CATEGORIES entry in
-- SoilSettingsPanel.lua, and its SETTING_DESCS entry for the description line. How each
-- door is checked here:
--   * the save and the load: the real Settings and SettingsManager over the engine's XML
--     file API in memory (XMLFile.create/load, fileExists), a NEW Settings for each load;
--   * the network: the real SoilFullSyncEvent, SoilSettingSyncEvent and SoilSettingChangeEvent
--     write and read through the prelude's typed stream, and the change event's run on the
--     server's loopback connection;
--   * the panel and the strings: the shipped SoilSettingsPanel source and the 27 shipped
--     translation files, read as text.
-- THE PRODUCT RULE (TargetApplication.isBuildProduct) over the SHIPPED profile table: the
-- exact set of products that build is pinned by name, so a new or changed profile shows here.
--
-- Not proven here: the build itself in the target pipeline (SF-73-W1a group PB drives it
-- through the real hooks), and the in-game settings page (a visual check).
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/maps/SoilValueMaps.lua, src/OrganicCertification.lua, src/ResistanceBands.lua, src/config/SettingsSchema.lua, src/settings/SettingsManager.lua, src/settings/Settings.lua, src/utils/SoilUtils.lua, src/network/NetworkEvents.lua, src/target/TargetNutrientCore.lua, src/target/TargetApplication.lua, src/PlannedCrop.lua
--!text: src/ui/SoilSettingsPanel.lua, translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_de.xml, translations/translation_ea.xml, translations/translation_en.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml

SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end
SoilLogger.error = function() end

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

local ID = "preplantBuild"

-- ── S. the schema entry ─────────────────────────────────────────────────────
group("S", function()
  local def = SettingsSchema.byId and SettingsSchema.byId[ID]
  if def == nil then
    for _, d in ipairs(SettingsSchema.definitions) do if d.id == ID then def = d end end
  end
  T.ok("S1 [reached] the schema defines preplantBuild", def ~= nil)
  T.eq("S2 a boolean", def and def.type, "boolean")
  T.eq("S3 NAMED: on by default (the owner's decision 1)", SettingsSchema.getDefault(ID), true)
  T.eq("S4 its uiId is sf_preplant_build", def and def.uiId, "sf_preplant_build")
  T.eq("S5 NAMED: server-shared, so it is saved and sent to clients (not localOnly)", def and def.localOnly == true, false)
  T.eq("S6 not a Simple-only bypass tool", def and def.simpleOnly == true, false)
  T.eq("S7 it validates a boolean", SettingsSchema.validate(ID, false), false)
end)

-- ── D. the save and the load, through the real SettingsManager ───────────────
local DISK = {}
local function xmlHandle(path, existing)
  local data = existing or {}
  return {
    getBool = function(_, k, d) local v = data[k]; if v == nil then return d end return v end,
    getInt = function(_, k, d) local v = data[k]; if v == nil then return d end return v end,
    getFloat = function(_, k, d) local v = data[k]; if v == nil then return d end return v end,
    getString = function(_, k, d) local v = data[k]; if v == nil then return d end return v end,
    setBool = function(_, k, v) data[k] = v end,
    setInt = function(_, k, v) data[k] = v end,
    setFloat = function(_, k, v) data[k] = v end,
    setString = function(_, k, v) data[k] = v end,
    save = function() DISK[path] = data end,
    delete = function() end,
  }
end
local saved = { XMLFile = XMLFile, fileExists = fileExists, createFolder = createFolder,
                profile = getUserProfileAppPath, missionInfo = g_currentMission.missionInfo,
                g_server = g_server, g_client = g_client, sfm = g_SoilFertilityManager }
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
local PATH = "/saves/savegame1/" .. SettingsManager.MOD_NAME .. ".xml"
local KEY = SettingsManager.XMLTAG .. "." .. ID
local function loadGame()
  local s = Settings.new(SettingsManager.new())
  s:load()
  return s
end

group("D", function()
  DISK = {}
  local s0 = loadGame()
  T.eq("D1 [reached] a new save with no file: the setting is on", s0[ID], true)
  s0[ID] = false
  s0:save()
  T.eq("D2 NAMED: the save writes it to the settings file", DISK[PATH] and DISK[PATH][KEY], false)
  local s1 = loadGame()
  T.eq("D3 NAMED: the next load reads it back off", s1[ID], false)
  s1[ID] = true
  s1:save()
  T.eq("D4 and back on after a second save and load", loadGame()[ID], true)
  -- a settings file from before the setting: every other key, not this one
  DISK[PATH][KEY] = nil
  T.eq("D5 NAMED: a file from before the setting loads it on (the default)", loadGame()[ID], true)
end)

-- ── N. the network ──────────────────────────────────────────────────────────
local CONN = { getIsServer = function() return true end }
local function rt(src, class)
  local s = _sfMockStream()
  src:writeStream(s, CONN)
  local wrote = #s.q
  local dst = class.emptyNew()
  dst:readStream(s, CONN)
  return dst, s.typeErrors + s.underflows + s.widthErrors + s.rangeErrors, s.r == wrote + 1
end

group("N", function()
  g_server, g_client = nil, nil
  local settings = {}
  for _, def in ipairs(SettingsSchema.definitions) do
    if def.type == "boolean" then settings[def.id] = true
    elseif def.type == "number" then settings[def.id] = def.default or 1 end
  end
  settings[ID] = false
  local d, faults, drained = rt(SoilFullSyncEvent.new(settings, {}), SoilFullSyncEvent)
  T.eq("N1 [reached] the full sync reads back with no fault, fully drained", tostring(faults) .. "/" .. tostring(drained), "0/true")
  T.eq("N2 NAMED: a joining client gets the host's off", d.settings and d.settings[ID], false)
  d, faults, drained = rt(SoilSettingSyncEvent.new(ID, false), SoilSettingSyncEvent)
  T.eq("N3 the setting sync event carries it (" .. faults .. " faults)", tostring(d.settingName) .. "/" .. tostring(d.settingValue), ID .. "/false")
  d, faults, drained = rt(SoilSettingChangeEvent.new(ID, false), SoilSettingChangeEvent)
  T.eq("N4 the change request carries it (" .. faults .. " faults)", tostring(d.settingName) .. "/" .. tostring(d.settingValue), ID .. "/false")
end)

group("N5", function()
  -- the change request's run on the server (SP or a listen host: the loopback connection)
  DISK = {}
  local s = loadGame()
  local broadcasts = {}
  g_server = { broadcastEvent = function(_, ev) broadcasts[#broadcasts + 1] = ev end }
  g_client = nil
  g_SoilFertilityManager = { settings = s }
  SoilSettingChangeEvent.new(ID, false):run(CONN)
  T.eq("N5 NAMED: the server applies a change request", s[ID], false)
  local sent = nil
  for _, ev in ipairs(broadcasts) do if ev.settingName == ID then sent = ev.settingValue end end
  T.eq("N6 and tells the clients", sent, false)
end)

-- ── G. the gate ─────────────────────────────────────────────────────────────
group("G", function()
  local on = TargetApplication.preplantBuildOn
  g_SoilFertilityManager = nil
  T.eq("G1 no manager: off", on(), false)
  g_SoilFertilityManager = { settings = nil }
  T.eq("G2 no settings: off", on(), false)
  g_SoilFertilityManager = { settings = {} }
  T.eq("G3 a settings table without the key (an older save): on", on(), true)
  g_SoilFertilityManager = { settings = { [ID] = true } }
  T.eq("G4 on: on", on(), true)
  g_SoilFertilityManager = { settings = { [ID] = false } }
  T.eq("G5 NAMED: the player's off: off", on(), false)
  local E = TargetApplication.bareBuildEligible
  local v = { farmlandId = 7, reasons = { "BARE_GROUND" } }
  T.eq("G6 NAMED: setting off: liquid DAP on bare ground is not a build",
       E(v, SoilConstants.FERTILIZER_PROFILES.LIQUID_DAP), false)
  g_SoilFertilityManager = { settings = { [ID] = true } }
  T.eq("G7 setting on: it is", E(v, SoilConstants.FERTILIZER_PROFILES.LIQUID_DAP), true)
end)

-- ── R. the product rule over the shipped profiles (the owner's decision 3) ──
group("R", function()
  local B = TargetApplication.isBuildProduct
  local builds = {}
  for name, profile in pairs(SoilConstants.FERTILIZER_PROFILES) do
    if B(profile) then builds[#builds + 1] = name end
  end
  table.sort(builds)
  T.eq("R1 NAMED: exactly the mineral P/K products build", table.concat(builds, ","),
       "DAP,LIQUID_DAP,LIQUID_MAP,LIQUID_POTASH,MAP,POTASH,STARTER")
  local P = SoilConstants.FERTILIZER_PROFILES
  for _, n in ipairs({ "MANURE", "LIQUIDMANURE", "DIGESTATE", "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE" }) do
    T.eq("R2 organic pauses: " .. n, B(P[n]), false)
  end
  for _, n in ipairs({ "POLIFOSKA", "FERTILIZER", "LIQUIDFERTILIZER" }) do
    T.eq("R3 mixed NPK pauses: " .. n, B(P[n]), false)
  end
  for _, n in ipairs({ "UREA", "UAN32", "ANHYDROUS", "LIME", "GYPSUM" }) do
    T.eq("R4 no P or K: " .. n, B(P[n]), false)
  end
  T.eq("R5 a K-only product builds", B({ N = 0, P = 0, K = 2 }), true)
  T.eq("R6 an N+K product builds (not all three)", B({ N = 1, P = 0, K = 2 }), true)
  T.eq("R7 OM = 0 is still mineral", B({ N = 0, P = 3, K = 0, OM = 0 }), true)
  T.eq("R8 a NaN OM is not proven mineral", B({ N = 0, P = 3, K = 0, OM = 0/0 }), false)
  T.eq("R9 a NaN P is no P", B({ N = 0, P = 0/0, K = 0 }), false)
  T.eq("R10 no profile", B(nil), false)
end)

-- ── P. the panel and the strings ─────────────────────────────────────────────
group("P", function()
  local panel = SOURCE_TEXT["src/ui/SoilSettingsPanel.lua"] or ""
  T.ok("P1 NAMED: the Core section lists it after Auto Rate Control",
       panel:find('"cropRotation", "autoRateControl", "preplantBuild" }', 1, true) ~= nil)
  T.ok("P2 its description key is mapped", panel:find('preplantBuild     = "sf_desc_preplantBuild"', 1, true) ~= nil)
  local LANGS = { "br", "cs", "ct", "cz", "da", "de", "ea", "en", "es", "fc", "fi", "fr", "hu", "id", "it", "jp",
                  "kr", "nl", "no", "pl", "pt", "ro", "ru", "sv", "tr", "uk", "vi" }
  local KEYS = { "sf_preplant_build_short", "sf_preplant_build_long", "sf_desc_preplantBuild" }
  local function entries(l)
    local text = SOURCE_TEXT["translations/translation_" .. l .. ".xml"] or ""
    local m = {}
    for k, v, h in text:gmatch('<e k="([^"]+)" v="([^"]*)" eh="([^"]*)"') do m[k] = { v = v, eh = h, n = (m[k] and m[k].n or 0) + 1 } end
    return m
  end
  local en = entries("en")
  local missing, stale, dup, english = {}, {}, {}, {}
  for _, l in ipairs(LANGS) do
    local m = entries(l)
    for _, k in ipairs(KEYS) do
      local e = m[k]
      if e == nil then missing[#missing + 1] = l .. ":" .. k
      else
        if en[k] == nil or e.eh ~= en[k].eh then stale[#stale + 1] = l .. ":" .. k end
        if e.n ~= 1 then dup[#dup + 1] = l .. ":" .. k end
        if l ~= "en" and en[k] ~= nil and e.v == en[k].v then english[#english + 1] = l .. ":" .. k end
      end
    end
  end
  T.eq("P3 NAMED: all three keys in all 27 files", table.concat(missing, " "), "")
  T.eq("P4 each translation is of the current English (eh)", table.concat(stale, " "), "")
  T.eq("P5 each key once per file", table.concat(dup, " "), "")
  T.eq("P6 no file carries the English text untranslated", table.concat(english, " "), "")
end)

XMLFile, fileExists, createFolder, getUserProfileAppPath = saved.XMLFile, saved.fileExists, saved.createFolder, saved.profile
g_currentMission.missionInfo, g_server, g_client, g_SoilFertilityManager = saved.missionInfo, saved.g_server, saved.g_client, saved.sfm
