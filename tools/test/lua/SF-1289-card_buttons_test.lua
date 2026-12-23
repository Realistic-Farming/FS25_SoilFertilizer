-- SF-1289-card_buttons_test.lua - Field Detail and Rotation Planner open from buttons on the
-- Soil page's cards (issue #1289, decided 2026-12-15 as R-151, option 2): not the shared footer,
-- not a key, and the dialogs are not retired.
--
-- ENTRY POINT: the real RfPdaSoilPanel.rebuildFieldData over a real SoilFertilitySystem, then the
-- real refreshTreatmentPlan (what the page runs on select), then the real onClick methods the XML
-- names (RfPdaMenuPage:onClickSoilFieldDetail / onClickSoilRotationPlanner) with stub dialogs
-- published the way Soil publishes them (g_currentMission handles). The page fixture records
-- what it painted. The XML and the page source are read as text for the wiring rows.
--
-- What this bar does NOT prove: the buttons on screen (size, clip, a click through the engine);
-- that is the TESTING row.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/FieldSentry.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/ui/RfPdaSoilPanel.lua
--!text: src/ui/RfPdaMenuPage.lua, src/ui/RfPdaSoilPanel.lua, xml/gui/RfPdaMenuPage.xml, translations/translation_en.xml

local FIELD = 33

local function newSoil()
  local sys = setmetatable({
    fieldData = {}, settings = { enabled = true, nutrientCycles = true },
    _dailyBatchDay = 1, _dailyBatchSeason = 1, _phMapRevision = 1,
    valueMaps = { available = false, readValueAtWorld = function() return nil end, getGrainMetres = function() return 2.0 end },
  }, { __index = SoilFertilitySystem })
  sys.fieldData[FIELD] = { pH = 6.5, nitrogen = 40, phosphorus = 35, potassium = 45, organicMatter = 3.0,
                           fieldArea = 2.0, lastHarvest = 0, nutrientBuffer = {} }
  g_SoilFertilityManager = { soilSystem = sys, settings = {} }
  g_farmlandManager = nil
  return sys
end

local function widget(name)
  local w = { name = name, text = nil, visible = nil }
  function w:setText(t) self.text = t end
  function w:setTextColor() end
  function w:setVisible(v) self.visible = v end
  return w
end

--- A door page built from Soil's copy of the page XML: both card buttons present.
local function newPage(withButtons)
  local page = { _rfTr = function(k, _fb) return "L:" .. tostring(k) end, fieldData = {}, selectedFieldId = nil,
                 treatSelectedLabel = widget("treatSelectedLabel") }
  if withButtons ~= false then
    page.soilFieldDetailBtn = widget("soilFieldDetailBtn")
    page.soilRotationPlannerBtn = widget("soilRotationPlannerBtn")
  end
  return page
end

local SHOWN
local function publishDialogs()
  SHOWN = {}
  g_currentMission = g_currentMission or {}
  g_currentMission.rfSoilFieldDetailDialog = { show = function(id) SHOWN[#SHOWN + 1] = "detail:" .. tostring(id) end }
  g_currentMission.rfRotationPlannerDialog = { show = function(id) SHOWN[#SHOWN + 1] = "planner:" .. tostring(id) end }
end

local function select(page, fieldId)
  RfPdaSoilPanel.rebuildFieldData(page)
  page.selectedFieldId = fieldId
  RfPdaSoilPanel.refreshTreatmentPlan(page)
end

-- A. a field is selected: both buttons are shown with their labels, and a click opens the dialog on that field
do
  newSoil(); publishDialogs()
  local page = newPage()
  select(page, FIELD)
  T.eq("A1 Field Detail button shown", page.soilFieldDetailBtn.visible, true)
  T.eq("A2 Field Detail label through the page tr", page.soilFieldDetailBtn.text, "L:sf_pda_btn_field_detail")
  T.eq("A3 Rotation Planner button shown", page.soilRotationPlannerBtn.visible, true)
  T.eq("A4 Rotation Planner label through the page tr", page.soilRotationPlannerBtn.text, "L:sf_pda_btn_rotation_planner")
  T.ok("A5 the page method for the Field Detail button exists", type(RfPdaMenuPage.onClickSoilFieldDetail) == "function")
  T.ok("A6 the page method for the Rotation Planner button exists", type(RfPdaMenuPage.onClickSoilRotationPlanner) == "function")
  RfPdaMenuPage.onClickSoilFieldDetail(page)
  RfPdaMenuPage.onClickSoilRotationPlanner(page)
  T.eq("A7 Field Detail opened on the selected field", SHOWN[1], "detail:" .. FIELD)
  T.eq("A8 Rotation Planner opened on the selected field", SHOWN[2], "planner:" .. FIELD)
  T.eq("A9 nothing else opened", #SHOWN, 2)
end

-- B. no field selected: both hide, a click opens nothing
do
  newSoil(); publishDialogs()
  local page = newPage()
  select(page, nil)
  T.eq("B1 Field Detail hidden with no field", page.soilFieldDetailBtn.visible, false)
  T.eq("B2 Rotation Planner hidden with no field", page.soilRotationPlannerBtn.visible, false)
  RfPdaMenuPage.onClickSoilFieldDetail(page)
  RfPdaMenuPage.onClickSoilRotationPlanner(page)
  T.eq("B3 a click with no field opens nothing", #SHOWN, 0)
  select(page, FIELD)
  select(page, nil)
  T.eq("B4 selecting then clearing hides again", page.soilFieldDetailBtn.visible, false)
end

-- C. a door built from another mod's copy has no button ids: paint and the rest of the plan still run
do
  newSoil(); publishDialogs()
  local page = newPage(false)
  select(page, FIELD)
  T.ok("C1 the plan still painted (selected line)", (page.treatSelectedLabel.text or ""):find("rf_pda_treatment_selected", 1, true) ~= nil)
  T.ok("C2 no error logged for the missing ids", page._cardButtonsErrLogged == nil)
end

-- D. a dialog that is not published: a click does nothing and does not throw
do
  newSoil(); publishDialogs()
  g_currentMission.rfSoilFieldDetailDialog = nil
  g_currentMission.rfRotationPlannerDialog = nil
  local page = newPage()
  select(page, FIELD)
  local ok1 = pcall(RfPdaMenuPage.onClickSoilFieldDetail, page)
  local ok2 = pcall(RfPdaMenuPage.onClickSoilRotationPlanner, page)
  T.ok("D1 no dialog: neither click throws", ok1 and ok2)
end

-- E. the wiring: XML ids and onClick names, the footer unchanged, no key bound, dialogs not retired
do
  local xml = (SOURCE_TEXT and SOURCE_TEXT["xml/gui/RfPdaMenuPage.xml"]) or ""
  local page = (SOURCE_TEXT and SOURCE_TEXT["src/ui/RfPdaMenuPage.lua"]) or ""
  T.ok("E1 XML has the Field Detail button wired to its method",
       xml:find('id="soilFieldDetailBtn"', 1, true) ~= nil and xml:find('onClick="onClickSoilFieldDetail"', 1, true) ~= nil)
  T.ok("E2 XML has the Rotation Planner button wired to its method",
       xml:find('id="soilRotationPlannerBtn"', 1, true) ~= nil and xml:find('onClick="onClickSoilRotationPlanner"', 1, true) ~= nil)
  T.ok("E3 the Soil footer is still Back and Help only",
       page:find("self.menuButtonInfo = { self.btnBack, self.btnHelp }", 1, true) ~= nil)
  T.ok("E4 the page binds both button ids",
       page:find('getDescendantById("soilFieldDetailBtn")', 1, true) ~= nil
       and page:find('getDescendantById("soilRotationPlannerBtn")', 1, true) ~= nil)
  local en = (SOURCE_TEXT and SOURCE_TEXT["translations/translation_en.xml"]) or ""
  T.ok("E5 the two labels exist in English",
       en:find('k="sf_pda_btn_field_detail"', 1, true) ~= nil and en:find('k="sf_pda_btn_rotation_planner"', 1, true) ~= nil)
end

g_SoilFertilityManager = nil
g_currentMission = nil
