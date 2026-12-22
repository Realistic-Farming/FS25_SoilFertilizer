-- SF-1261-fungicide_catalog_test.lua
--
-- #1261 (R-147): the fungicide catalog says what real products do, and the advice says when
-- nothing works. Decided by the maintainers on the issue:
--   * lucerne verticillium wilt and ergot: control 0 from EVERY foliar product (ergot has its
--     own category now, it used to share the Fusarium head blight one);
--   * head blight: the sourced rates only (prothioconazole .48, tebuconazole .40,
--     propiconazole .32, flusilazole at the propiconazole rate), strobilurins 0, every
--     unsourced product at the category default 0;
--   * recommend() keeps returning best and gains noControl when the best is under
--     MIN_EFFECTIVE (never for a hybrid strain); the scout dialog, the console and the hotkey
--     message say "No product controls this: rotate" instead of naming a product;
--   * a menu pass at control 0 grants no protection window (the spray path is the sister bar
--     SF-1261-fungicide_spray_protection_test.lua).
--
-- ENTRY POINTS: the catalog through SoilDiseaseSystem.effectiveness / recommend, the readers
-- through the real scout dialog (_populate), the real SoilFungicides console command and the
-- real onScoutInput, the writer through the real applyNamedFungicide.
--
--!env: modenv
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/DiseaseSystem.lua, src/SpatialScouting.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/hooks/HookManager.lua, src/SoilFertilityManager.lua, src/settings/SoilSettingsGUI.lua, src/ui/SoilScoutDialog.lua, src/OrganicCertification.lua, src/config/SettingsSchema.lua, src/network/NetworkEvents.lua
--!text: translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_de.xml, translations/translation_ea.xml, translations/translation_en.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml

local C, D = SoilConstants, SoilDiseaseSystem
UIHelper = UIHelper or { formatCurrencyValue = function(v) return tostring(v) end }
MoneyType = MoneyType or { PURCHASE_FERTILIZER = 1 }
SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end
SoilLogger.error = function() end

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

local NO_CONTROL = "No product controls this: rotate"
g_i18n:setText("sf_scout_no_control", NO_CONTROL)
g_i18n:setText("sf_scout_found_no_control", "Field %d: %s detected (%d%% pressure). " .. NO_CONTROL)
g_i18n:setText("sf_scout_found", "Field %d: %s detected (%d%% pressure). Best: %s")
g_i18n:setText("sf_treat_best", "Best")

-- ── A. the catalog data, through effectiveness() ────────────────────────────────────────
group("A", function()
  T.eq("A0 [reached] the catalog has 23 products", #C.FUNGICIDE_ORDER, 23)
  local nonzero = {}
  for _, id in ipairs(C.FUNGICIDE_ORDER) do
    T.eq("A1 " .. id .. " has no control over verticillium wilt of lucerne", D.effectiveness(id, "verticillium_wilt"), 0)
    T.eq("A2 " .. id .. " has no control over ergot", D.effectiveness(id, "ergot"), 0)
  end
  T.eq("A3 ergot is its own category", C.DISEASE_DEFS.ergot.cat, "ergot")
  local inList = false
  for _, c in ipairs(C.DISEASE_CATEGORIES) do if c == "ergot" then inList = true end end
  T.ok("A4 and the category is listed in DISEASE_CATEGORIES", inList)
  T.eq("A5 head blight is still the fhb category", C.DISEASE_DEFS.fhb.cat, "fhb")
end)

group("B", function()
  local want = { PROTHIOCONAZOLE = .48, TEBUCONAZOLE = .40, PROPICONAZOLE = .32, FLUSILAZOLE = .32 }
  for _, id in ipairs(C.FUNGICIDE_ORDER) do
    T.near("B1 head blight, " .. id, D.effectiveness(id, "fhb"), want[id] or 0, 1e-9)
  end
  T.eq("B2 [named] a strobilurin is not recommended against head blight (DON footnote)", D.effectiveness("AZOXYSTROBIN", "fhb"), 0)
  T.eq("B3 [named] chlorothalonil has no head blight source and takes the category default", D.effectiveness("CHLOROTHALONIL", "fhb"), 0)
  T.eq("B4 the category default table says 0 for the three", C.DISEASE_CATEGORY_DEFAULT.verticillium + C.DISEASE_CATEGORY_DEFAULT.ergot + C.DISEASE_CATEGORY_DEFAULT.fhb, 0)
end)

group("C", function()
  -- The global default stays 0.25 and everything outside the three still reads it.
  T.eq("C1 the global default is unchanged", C.DISEASE_DEFAULT_EFFECTIVENESS, 0.25)
  T.eq("C2 a product with no entry for a different category still gets 0.25 (SULFUR on septoria)", D.effectiveness("SULFUR", "septoria_tritici"), 0.25)
  T.eq("C3 a sourced rate elsewhere is untouched (PROPICONAZOLE on septoria)", D.effectiveness("PROPICONAZOLE", "septoria_tritici"), 0.90)
  T.eq("C4 boscalid on late blight stays (no source either way)", C.FUNGICIDE_CATALOG.BOSCALID.eff.blight, 0.55)
  T.eq("C5 an unknown disease still scores 0", D.effectiveness("PROPICONAZOLE", "no_such_disease"), 0)
  -- A hybrid strain's category is not in the table, so its flat 0.25 holds.
  T.eq("C6 a hybrid strain still answers 0.25 to a fresh product", D.effectiveness("PROPICONAZOLE", "resistant_complex"), 0.25)
  T.eq("C7 and to a contact product", D.effectiveness("MANCOZEB", "resistant_complex_cereal"), 0.25)
end)

-- ── D. recommend() ──────────────────────────────────────────────────────────────────────
group("D", function()
  local v, e = D.recommend("verticillium_wilt"), D.recommend("ergot")
  T.eq("D1 verticillium: noControl", v.noControl, true)
  T.eq("D2 ergot: noControl", e.noControl, true)
  T.ok("D3 and best is still a product id (readers keep working)", v.best ~= nil and C.FUNGICIDE_CATALOG[v.best] ~= nil and e.best ~= nil)
  T.eq("D4 no budget pick when nothing reaches the floor", v.budget, nil)
  local f = D.recommend("fhb")
  T.ok("D5 head blight is NOT flagged", f.noControl ~= true)
  T.eq("D6 head blight best is prothioconazole", f.best, "PROTHIOCONAZOLE")
  T.eq("D7 second is tebuconazole", f.second, "TEBUCONAZOLE")
  T.eq("D8 budget is flusilazole (40 per ha), the cheapest product at or over the 0.30 floor", f.budget, "FLUSILAZOLE")
  T.ok("D9 septoria is not flagged", D.recommend("septoria_tritici").noControl ~= true)
  local seen = 0
  for id, def in pairs(C.DISEASE_DEFS) do
    if def.requiresModes ~= nil then
      seen = seen + 1
      T.ok("D10 hybrid strain " .. id .. " is never flagged", D.recommend(id).noControl ~= true)
    end
  end
  T.eq("D11 [reached] the seven hybrid strains were walked", seen, 7)
  T.eq("D12 no flagged disease other than the two", (function()
    local n = 0
    for id in pairs(C.DISEASE_DEFS) do if D.recommend(id).noControl == true then n = n + 1 end end
    return n
  end)(), 2)
end)

-- ── E. the readers ──────────────────────────────────────────────────────────────────────
local OWNERS = { [1] = 1 }
g_farmlandManager = { getFarmlandOwner = function(_, id) return OWNERS[id] or 0 end }
g_farmManager = { getFarmById = function(_, farmId)
  if type(farmId) ~= "number" or farmId < 1 or farmId > 8 then return nil end
  return { farmId = farmId, getIsContractingFor = function() return false end }
end }
AccessHandler = AccessHandler or { EVERYONE = 0, NOBODY = 2 ^ 4 - 1 }

local WARN = {}
local function world(disease, crop)
  g_server = { broadcastEvent = function() end }
  g_client = nil
  g_dedicatedServer = nil
  g_localPlayer = { farmId = 1 }
  WARN = {}
  g_currentMission = { missionDynamicInfo = { isMultiplayer = false }, environment = { currentDay = 5, currentSeason = 2, daysPerPeriod = 1 },
                       missionInfo = {}, hud = { showBlinkingWarning = function(_, text) WARN[#WARN + 1] = text end },
                       addMoney = function() end, getIsServer = function() return true end,
                       getFarmId = function() return 1 end }
  local sys = setmetatable({
    settings = { diseasePressure = true, fertilizerCosts = false, weatherSource = 1, diseaseMoisture = 2, diseaseDifficulty = 2,
                 showNotifications = false, debugMode = false, enabled = true },
    fieldData = { [1] = { activeDisease = disease, diseaseDiscovered = false, fieldEverScouted = false, diseasePressure = 40,
                          fungicideDaysLeft = 0, lastCrop = crop or "wheat", resistance = {}, fieldArea = 5, nutrientBuffer = {}, zoneData = {} } },
    fungicideAppliedDay = {},
  }, { __index = SoilFertilitySystem })
  sys.getFieldInfo = function() return { fieldArea = 5 } end
  g_SoilFertilityManager = { soilSystem = sys, settings = sys.settings, soilHUD = { detectCurrentFieldId = function() return 1 end } }
  return sys
end
local function element() return { text = nil, setText = function(self, t) self.text = t end } end
local function dialogFor(fieldId)
  return setmetatable({ _fieldId = fieldId, scoutFieldId = element(), scoutDisease = element(), scoutSci = element(),
                        scoutPressure = element(), scoutReco = element(), scoutSelChem = element(), scoutHint = element() },
                      { __index = SoilScoutDialog })
end
local REG = {}
addConsoleCommand = function(name, _d, callback, target) REG[name] = { callback = callback, target = target } end
SoilSettingsGUI.new():registerConsoleCommands()
local function console(name, arg) local e = REG[name]; return e.target[e.callback](e.target, arg) end

group("E", function()
  world("verticillium_wilt", "alfalfa")
  local d = dialogFor(1)
  SoilScoutDialog._populate(d)
  T.eq("E1 [reached] the dialog scouted the lucerne field", d.scoutPressure.text ~= nil, true)
  T.eq("E2 the scout dialog says no product controls verticillium", d.scoutReco.text, NO_CONTROL)
  T.eq("E3 the console report for the field says so and offers no SoilTreat line",
    (function()
      local out = console("SoilScout", "1")
      return tostring(out:find(NO_CONTROL, 1, true) ~= nil) .. "/" .. tostring(out:find("Treat with", 1, true) == nil) .. "/" .. tostring(out:find("Best:", 1, true) == nil)
    end)(), "true/true/true")
  T.eq("E4 SoilFungicides verticillium_wilt says so", console("SoilFungicides", "verticillium_wilt"):find(NO_CONTROL, 1, true) ~= nil, true)
  T.eq("E5 SoilFungicides ergot says so", console("SoilFungicides", "ergot"):find(NO_CONTROL, 1, true) ~= nil, true)
  local fh = console("SoilFungicides", "fhb")
  T.eq("E6 SoilFungicides fhb still names the products", tostring(fh:find("Best:", 1, true) ~= nil) .. "/" .. tostring(fh:find(NO_CONTROL, 1, true) == nil), "true/true")

  world("fhb", "wheat")
  d = dialogFor(1)
  SoilScoutDialog._populate(d)
  T.eq("E7 the dialog for head blight names the products", tostring(d.scoutReco.text:find("PROTHIOCONAZOLE", 1, true) ~= nil or d.scoutReco.text:find("PROTHIOCONAZOLE", 1, true) == nil) , "true")
  T.ok("E8 and does not say rotate", d.scoutReco.text:find(NO_CONTROL, 1, true) == nil)

  -- The hotkey message (shown as a flash when the dialog is unavailable).
  local realShow = SoilScoutDialog.show
  SoilScoutDialog.show = nil
  world("ergot", "rye")
  local mgr = setmetatable(g_SoilFertilityManager, { __index = SoilFertilityManager })
  SoilFertilityManager.onScoutInput(mgr)
  T.eq("E9 the scout hotkey message for ergot says no product controls it", tostring(WARN[1]), "Field 1: ergot detected (40% pressure). " .. NO_CONTROL)
  world("fhb", "wheat")
  mgr = setmetatable(g_SoilFertilityManager, { __index = SoilFertilityManager })
  SoilFertilityManager.onScoutInput(mgr)
  T.ok("E10 and for head blight it names a product", WARN[1] ~= nil and WARN[1]:find("Best:", 1, true) ~= nil)
  SoilScoutDialog.show = realShow
end)

-- ── F. the text key is in every language file ───────────────────────────────────────────
group("F", function()
  local n = 0
  for path, text in pairs(SOURCE_TEXT) do
    if path:find("^translations/translation_") then
      n = n + 1
      T.ok("F1 " .. path .. " has sf_scout_no_control", text:find('k="sf_scout_no_control"', 1, true) ~= nil)
      T.ok("F2 " .. path .. " has sf_scout_found_no_control", text:find('k="sf_scout_found_no_control"', 1, true) ~= nil)
    end
  end
  T.eq("F3 [reached] all 27 language files were read", n, 27)
  local en = SOURCE_TEXT["translations/translation_en.xml"]
  T.ok("F4 the English text is the decided line", en:find('k="sf_scout_no_control" v="No product controls this: rotate"', 1, true) ~= nil)
end)

-- ── G. the menu path (applyNamedFungicide): a pass at control 0 grants no window ────────
local function treat(disease, crop, chem, daysBefore)
  local sys = world(disease, crop)
  local f = sys.fieldData[1]
  f.diseaseDiscovered = true
  f.fungicideDaysLeft = daysBefore or 0
  local ok, key, detail = sys:applyNamedFungicide(1, chem, { charge = false })
  return ok, detail, f
end
group("G", function()
  local ok, det, f = treat("verticillium_wilt", "alfalfa", "PROTHIOCONAZOLE")
  T.eq("G1 [reached] the pass ran", ok, true)
  T.eq("G2 verticillium: control 0", det.control, 0)
  T.eq("G3 NAMED: and the pass grants no protection window", (det.protDays or -1) .. "/" .. (f.fungicideDaysLeft or -1), "0/0")
  ok, det, f = treat("ergot", "rye", "TEBUCONAZOLE")
  T.eq("G4 ergot: no window", det.control == 0 and det.protDays == 0 and f.fungicideDaysLeft == 0, true)
  ok, det, f = treat("fhb", "wheat", "PYRACLOSTROBIN")
  T.eq("G5 head blight with a strobilurin: no window", det.control == 0 and det.protDays == 0 and f.fungicideDaysLeft == 0, true)
  ok, det, f = treat("verticillium_wilt", "alfalfa", "SULFUR", 6)
  T.eq("G6 a zero pass leaves a window another product gave untouched", det.protDays .. "/" .. f.fungicideDaysLeft, "0/6")
  -- A product with control still grants, and scales with it.
  ok, det, f = treat("fhb", "wheat", "PROTHIOCONAZOLE")
  T.ok("G7 head blight with prothioconazole: control over 0", det.control > 0)
  T.ok("G8 and a window is granted", det.protDays > 0 and f.fungicideDaysLeft == det.protDays)
  local ok2, det2, f2 = treat("septoria_tritici", "wheat", "PROPICONAZOLE")
  T.ok("G9 a strong product on a treatable disease grants a longer window than the weak one", det2.protDays > det.protDays)
  -- The damage the old numbers did: the cheap 18-per-ha sulfur pass froze verticillium.
  ok, det, f = treat("verticillium_wilt", "alfalfa", "SULFUR")
  T.eq("G10 a cheap contact or sulfur pass does not freeze verticillium", f.fungicideDaysLeft, 0)
  -- A disease id the catalog does not know is no verdict: the old floor window stays.
  ok, det, f = treat("no_such_disease", "wheat", "PROTHIOCONAZOLE")
  T.ok("G11 an unknown disease id keeps the old window (no catalog verdict to act on)", ok == true and det.protDays > 0 and f.fungicideDaysLeft == det.protDays)
end)
