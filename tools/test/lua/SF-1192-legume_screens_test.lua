local function runLegumeScreenFixture()
-- Each game source() runs in its own chunk. Keep the HUD outside the
-- concatenated fixture chunk to respect Lua's 200-local limit.
for _, path in ipairs({"src/ui/SoilPalette.lua", "src/ui/SoilHUDStyleRenderer.lua", "src/ui/SoilHUD.lua"}) do
    assert(load(SOURCE_TEXT[path], "@" .. path))()
end
-- SF-1192-legume_screens_test.lua
--
-- #1192 part b, the drawn screens: while soybean or pea stands (getFieldInfo's
-- nitrogenExempt), no Soil screen calls N a problem or asks for N, and the N bar still
-- shows the soil reading. Every screen reads the flag from getFieldInfo; none keeps a
-- crop list (AC 8).
--
-- Each group feeds a REAL getFieldInfo result (SF-1192-legume_world.lua: the field
-- centre read through a new FieldState) into the screen's own function and records
-- what it draws or sets. The render calls (renderText, setTextColor, drawRect) are
-- recorded, not drawn; layout and fonts are not checked here.
--
-- Groups:
--   H  HUD: the N row word and colour, the target-rate weight, the Needs list and grade
--   P  the sprayer info panel's N bar: neutral colour, no finish flag
--   O  the map tooltip: N gap row, urgency "Limiting"
--   D  the Esc PDA plan band and row; the old PDA treatment list; the field detail dialog
--   G  the guide line; no crop list in the changed screens (AC 8)
--   X  the same screens with the flag forced true on wheat and false on soybean (AC 12)
--   W  the N word is short enough for the HUD: English "Fixed", the 26 placeholders
--      "[EN] Fixed", eh the hash of the English text, and no screen falls back to the
--      old long text (the HUD cut "Fixed by crop" to "Fixed by c..." at 1920x1200,
--      in game 2026-12-03). The width itself is measured in game, with the game's font.
--!load: tools/test/lua/SF-1192-legume_world.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/NExempt.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SprayerRateManager.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, src/ui/SoilSprayerInfoPanel.lua, src/ui/SoilMapOverlay.lua, src/ui/RfPdaSoilPanel.lua, src/ui/SoilPDAScreen.lua, src/ui/SoilFieldDetailDialog.lua, src/ui/SoilGuideDialog.lua
--!text: src/ui/SoilHUD.lua, src/ui/SoilSprayerInfoPanel.lua, src/ui/SoilMapOverlay.lua, src/ui/RfPdaSoilPanel.lua, src/ui/RfPdaSoilMerge.lua, src/ui/SoilPDAScreen.lua, src/ui/SoilFieldDetailDialog.lua, src/ui/SoilTreatmentDialog.lua, src/ui/SoilTreatmentRates.lua, translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_de.xml, translations/translation_ea.xml, translations/translation_en.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml, src/ui/SoilPalette.lua, src/ui/SoilHUDStyleRenderer.lua

SoilLogger.info = function() end
SoilLogger.warning = function() end
SoilLogger.debug = function() end

local group = SF1192.group
local widget = SF1192.widget
local FID = 21

-- A locale where every key exists and reads as its own name, so a row shows WHICH key
-- the screen reached for (the engine's hasText/getText contract, I18N.lua :175-194).
g_i18n = {
  hasText = function(_s, key) return key ~= nil end,
  getText = function(_s, key) return key end,
}

local function world(fruit, state, n, p, k)
  SF1192.setGround({ { x0 = 0, x1 = 100, z0 = 0, z1 = 100, fruit = fruit, state = state } })
  SF1192.setFields({ { id = FID, x = 50, z = 50 } })
  g_fieldManager.farmlandIdFieldMapping = { [FID] = g_fieldManager.fields[1] }
  local f = SF1192.field(n, p, k)
  local sys = SF1192.newSys({ [FID] = f })
  sys.vmAvailable = function() return false end
  sys.valueMaps = { available = false }
  sys.targetApplication = TargetApplication.new(sys)
  g_SoilFertilityManager = { soilSystem = sys, settings = { enabled = true, replenishmentRate = 3 } }
  g_currentMission.soilFertilityManager = g_SoilFertilityManager
  return sys
end

-- Recorders for the render calls.
local drawn, colors = {}, {}
renderText = function(_x, _y, _sz, t) drawn[#drawn + 1] = tostring(t) end
setTextColor = function(r, g, b, a) colors[#colors + 1] = { r, g, b, a } end
setTextBold = function() end
setTextAlignment = function() end
setTextVerticalAlignment = function() end
setTextWrapWidth = function() end
getTextWidth = function(_sz, t) return 0.001 * #tostring(t) end
getTextHeight = function() return 0.02 end
getNormalizedScreenValues = function(a, b) return a, b end
drawFilledRect = function() end
setOverlayColor = function() end
renderOverlay = function() end
RenderText = RenderText or { ALIGN_LEFT = 0, ALIGN_RIGHT = 1, ALIGN_CENTER = 2, VERTICAL_ALIGN_MIDDLE = 1 }
local function reset() drawn, colors = {}, {} end
local function any(sub)
  for _, s in ipairs(drawn) do if s:find(sub, 1, true) then return true end end
  return false
end
local function sameColor(a, b) return a and b and a[1] == b[1] and a[2] == b[2] and a[3] == b[3] end

-- =====================================================================
-- H. The HUD
-- =====================================================================
local function hudRow(info)
  local hud = SoilHUD.new(g_SoilFertilityManager.soilSystem, g_SoilFertilityManager.settings)
  SoilHUD.getBaseGameRenderer = function() return nil end
  reset()
  local rects = {}
  hud.drawRect = function(_s, _x, _y, _w, _h, c) rects[#rects + 1] = c end
  local ok, err = pcall(hud.drawNutrientRow, hud, "N", "N", info.nitrogen, 0.1, 0.5, 0.3, 1, 1, info, nil, nil, 1.0, nil)
  return ok, err, rects
end

local function hudChecks(tag, info, wantQuiet)
  local ok, err, rects = hudRow(info)
  T.ok(tag .. " [reached] the N row drew: " .. tostring(err), ok)
  T.eq(tag .. " N row word", any("sf_n_fixed_by_crop"), wantQuiet)
  local neutral = false
  for _, c in ipairs(rects) do if sameColor(c, SoilHUD.C_LABEL) then neutral = true end end
  T.eq(tag .. " N bar drawn in the neutral colour", neutral, wantQuiet)
  -- The orange minimum tick (STATUS_THRESHOLDS poor) is drawn only on a row that is judged.
  local minTick = false
  for _, c in ipairs(rects) do
    if c and c[1] == 0.90 and c[2] == 0.35 and c[3] == 0.20 then minTick = true end
  end
  T.eq(tag .. " N row minimum tick", minTick, not wantQuiet)
  local hud = SoilHUD.new(g_SoilFertilityManager.soilSystem, g_SoilFertilityManager.settings)
  hud.cachedFieldInfo = info
  local idx = hud:_calcCropTargetRateIdx({ name = "UREA" })
  T.eq(tag .. " UREA target rate: none when N is not a need", idx == nil, wantQuiet)
  local lines = hud:buildFieldInfoLines(info)
  local needsN = false
  for _, l in ipairs(lines) do
    local v = tostring(l[2] or l.value or "")
    if v:find("N!", 1, true) then needsN = true end
  end
  T.eq(tag .. " Needs list has no N!", needsN, not wantQuiet)
  T.eq(tag .. " Target line for UREA (N only): none when N is not a need", hud:_autoTargetText({ name = "UREA" }) == nil, wantQuiet)
  T.eq(tag .. " N row: no target suffix", any("/"), not wantQuiet)
  local tt = tostring(hud:_autoTargetText({ name = "DAP" }))
  T.eq(tag .. " Target line (DAP) names N", tt:find("%dN ") ~= nil, not wantQuiet)
  T.ok(tag .. " Target line (DAP) still names P", tt:find("%dP ") ~= nil)
  local label = hud:overallStatus(info)
  T.eq(tag .. " header grade (N is the only short nutrient)", label ~= nil and tostring(label):find("Poor", 1, true) == nil, wantQuiet)
end

group("H", function()
  local sys = world(SF1192.SOYBEAN, 4, 5, 60, 60)
  hudChecks("H exempt soybean N 5:", sys:getFieldInfo(FID), true)
  sys = world(SF1192.SOYBEAN, 1, 5, 60, 60)
  hudChecks("H soybean state 1 N 5:", sys:getFieldInfo(FID), false)
  -- A product with P keeps its P weight on an exempt field.
  sys = world(SF1192.SOYBEAN, 4, 5, 10, 60)
  local hud = SoilHUD.new(sys, g_SoilFertilityManager.settings)
  hud.cachedFieldInfo = sys:getFieldInfo(FID)
  T.ok("H DAP on exempt soybean with P 10 still gets a target rate", hud:_calcCropTargetRateIdx({ name = "DAP" }) ~= nil)
end)

-- =====================================================================
-- P. The sprayer info panel
-- =====================================================================
local function panelDraw(info)
  local panel = SoilSprayerInfoPanel.new({}, { enabled = true })
  panel.initialized = true
  panel._cachedSprayer = {}
  panel.getSprayerFillType = function() return { name = "UREA" } end
  panel._detectTimer = 1000
  panel._fieldInfo = info
  g_currentMission.isRunning = true
  g_currentMission.hud = nil
  panel:update(16)
  panel._fieldInfo = info
  local rects = {}
  panel.fillOverlay = 1
  panel.drawRect = function(_s, _x, _y, _w, _h, c) rects[#rects + 1] = c end
  reset()
  local ok, err = pcall(function() panel:draw() end)
  return ok, err, rects
end

group("P", function()
  for _, case in ipairs({ { 4, true }, { 1, false } }) do
    local sys = world(SF1192.SOYBEAN, case[1], 5, 60, 60)
    local ok, err, rects = panelDraw(sys:getFieldInfo(FID))
    local tag = "P soybean state " .. case[1] .. ":"
    T.ok(tag .. " [reached] the panel drew: " .. tostring(err), ok)
    local flag, poor = false, false
    for _, c in ipairs(rects) do
      if sameColor(c, SoilSprayerInfoPanel.C_FLAG) then flag = true end
      if sameColor(c, SoilSprayerInfoPanel.C_POOR) then poor = true end
    end
    T.eq(tag .. " N finish flag drawn", flag, not case[2])
    T.eq(tag .. " N bar in the poor colour", poor, not case[2])
  end
end)

-- =====================================================================
-- O. The map tooltip
-- =====================================================================
local function tooltip(info, layer)
  local ov = setmetatable({
    settings = { activeMapLayer = layer },
    soilSystem = { getFieldInfo = function() return info end,
                   getFieldUrgency = function() return g_SoilFertilityManager.soilSystem:getFieldUrgency(FID) end },
  }, { __index = SoilMapOverlay })
  ov.screenToWorldPosition = function() return 50.5, 50.5 end
  ov.worldToScreenPosition = function() return 0.5, 0.5 end
  ov.statusColors = function() return { 1, 0, 0 }, { 1, 1, 0 }, { 0, 1, 0 } end
  ov.getSidebarBounds = function() return 0, 0, 0, 0 end
  ov._readCellGrowth = function() return { state = "off" } end
  ov._isCellScouted = function() return true end
  g_farmlandManager = { getFarmlandAtWorldPosition = function() return { id = FID } end }
  ov:onMapClick({}, 0.5, 0.5)
  reset()
  local ok, err = pcall(function() ov:drawCellTooltip({}, 0, 0, 1, 1) end)
  return ok, err
end

group("O", function()
  for _, case in ipairs({ { 4, true }, { 1, false } }) do
    local sys = world(SF1192.SOYBEAN, case[1], 5, 60, 60)
    local info = sys:getFieldInfo(FID)
    local tag = "O soybean state " .. case[1] .. ":"
    local ok, err = tooltip(info, 1)
    T.ok(tag .. " [reached] N layer tooltip drew: " .. tostring(err), ok)
    T.eq(tag .. " N gap row says fixed by crop", any("sf_n_fixed_by_crop"), case[2])
    T.eq(tag .. " N gap row asks for N", any("sf_map_gap_needed"), not case[2])
    T.eq(tag .. " N target row shown", any("sf_map_target"), not case[2])
    ok, err = tooltip(info, 6)
    T.ok(tag .. " [reached] urgency tooltip drew: " .. tostring(err), ok)
    -- "Limiting" names N only when N is a need (P and K are at 60 here).
    T.eq(tag .. " urgency: N limiting", any("sf_map_layer_n"), not case[2])
  end
end)

-- =====================================================================
-- D. PDA screens and the field detail dialog
-- =====================================================================
local function planBand(info)
  local page = {
    _rfTr = function(k, fb) return k end,
    selectedFieldId = FID,
    fieldData = { { fieldId = FID, info = info, urgency = 10 } },
    treatTargetN = widget("treatTargetN"), treatTargetP = widget("treatTargetP"),
    treatTargetK = widget("treatTargetK"), treatTargetPH = widget("treatTargetPH"),
    treatTargetsHeading = widget("treatTargetsHeading"),
  }
  pcall(RfPdaSoilPanel.refreshTreatmentPlan, page)
  return page.treatTargetN.text
end

local function treatList(info)
  local cell = { w = {} }
  function cell:getDescendantByName(n) self.w[n] = self.w[n] or widget(n); return self.w[n] end
  local fake = { treatmentData = { { fieldId = FID, info = info, urgency = 40 } } }
  SoilPDAScreen._populateTreatmentCell(fake, 1, cell)
  return cell.w.treatRowNeeds and cell.w.treatRowNeeds.text
end

local function detail(info)
  local fake = setmetatable({ _fieldId = FID }, { __index = function(t, k)
    if type(k) == "string" and k:sub(1, 6) == "detail" then
      local w = widget(k); rawset(t, k, w); return w
    end
    return SoilFieldDetailDialog[k]
  end })
  local ok, err = pcall(SoilFieldDetailDialog._populateData, fake)
  return ok, err, fake
end

group("D", function()
  for _, case in ipairs({ { 4, true }, { 1, false } }) do
    local sys = world(SF1192.SOYBEAN, case[1], 5, 60, 60)
    local info = sys:getFieldInfo(FID)
    local tag = "D soybean state " .. case[1] .. ":"
    local band = planBand(info)
    T.ok(tag .. " [reached] the plan band was set (" .. tostring(band) .. ")", band ~= nil)
    T.eq(tag .. " plan band says N not needed", band == "sf_pda_target_n_not_needed", case[2])
    local needs = tostring(treatList(info))
    T.eq(tag .. " old PDA treatment list names Nitrogen", needs:find("sf_pda_need_n", 1, true) ~= nil, not case[2])
    local ok, err, d = detail(info)
    T.ok(tag .. " [reached] field detail populated: " .. tostring(err), ok)
    T.eq(tag .. " field detail N status word", d.detailNStatus.text == "sf_n_fixed_by_crop", case[2])
    -- The Esc PDA row: the N cell's status colour follows the status word.
    local cell = { w = {} }
    function cell:getDescendantByName(n) self.w[n] = self.w[n] or widget(n); return self.w[n] end
    local page = { _rfTr = function(k) return k end, fieldData = { { fieldId = FID, info = info, urgency = sys:getFieldUrgency(FID) } } }
    local okRow, errRow = pcall(RfPdaSoilPanel.populateFieldRow, page, 1, cell)
    T.ok(tag .. " [reached] Esc PDA row: " .. tostring(errRow), okRow)
    local fert = cell.w.rfFieldFert or cell.w.fieldFert
    local anyFert = false
    for _, w in pairs(cell.w) do if w.text == "rf_pda_fert_in_need" then anyFert = true end end
    T.eq(tag .. " Esc PDA row: no IN NEED", anyFert, not case[2])
  end
end)

-- =====================================================================
-- G. The guide line, and no crop list in the screens (AC 8)
-- =====================================================================
group("G", function()
  local found, afterN = false, false
  for _, page in pairs(SoilGuideDialog.PAGE_CONTENT or {}) do
    for i, e in ipairs(page) do
      if type(e) == "table" and e.k == "sf_guide_p3_23b" then
        found = true
        afterN = type(page[i - 1]) == "table" and page[i - 1].k == "sf_guide_p3_23"
      end
    end
  end
  local text = SOURCE_TEXT or {}
  T.ok("G1 the guide carries the soybean and pea line", found)
  T.ok("G1b right under the apply-nitrogen line", afterN)
  for path, src in pairs(text) do
   if path:sub(1, 4) == "src/" and path ~= "src/ui/SoilPalette.lua" and path ~= "src/ui/SoilHUDStyleRenderer.lua" then   -- screens, excluding shared drawing primitives
    local code = {}
    for line in src:gmatch("[^\n]*") do
      local c = line:gsub("%-%-.*$", "")
      code[#code + 1] = c
    end
    local body = table.concat(code, "\n")
    T.ok("G2 " .. path .. " keeps no crop list (no NExempt, N_EXEMPT_CROPS, LEGUMES, isStanding)",
         not body:find("NExempt", 1, true) and not body:find("N_EXEMPT_CROPS", 1, true)
         and not body:find("LEGUMES", 1, true) and not body:find("isStanding", 1, true))
    T.ok("G2 " .. path .. " names no soybean or pea in code",
         not body:lower():find('"soybean"', 1, true) and not body:lower():find('"pea"', 1, true)
         and not body:lower():find('"peas"', 1, true))
    T.ok("G3 " .. path .. " reads the published flag", body:find("nitrogenExempt", 1, true) ~= nil)
   end
  end
end)

-- =====================================================================
-- X. Forced flag: every screen above follows it alone
-- =====================================================================
group("X", function()
  local sys = world(SF1192.WHEAT, 4, 5, 60, 60)
  sys._nitrogenExemptFor = function() return true end
  local info = sys:getFieldInfo(FID)
  hudChecks("X1 forced true on wheat:", info, true)
  T.eq("X1 forced true on wheat: plan band", planBand(info), "sf_pda_target_n_not_needed")
  T.ok("X1 forced true on wheat: no Nitrogen need", not tostring(treatList(info)):find("sf_pda_need_n", 1, true))
  local _, _, d = detail(info)
  T.eq("X1 forced true on wheat: detail word", d.detailNStatus.text, "sf_n_fixed_by_crop")
  tooltip(info, 1)
  T.eq("X1 forced true on wheat: tooltip", any("sf_n_fixed_by_crop"), true)

  local soy = world(SF1192.SOYBEAN, 4, 5, 60, 60)
  soy._nitrogenExemptFor = function() return false end
  local i2 = soy:getFieldInfo(FID)
  hudChecks("X2 forced false on soybean:", i2, false)
  T.ok("X2 forced false on soybean: plan band shows the N range", planBand(i2) ~= "sf_pda_target_n_not_needed")
  T.ok("X2 forced false on soybean: Nitrogen need", tostring(treatList(i2)):find("sf_pda_need_n", 1, true) ~= nil)
  local _, _, d2 = detail(i2)
  T.ok("X2 forced false on soybean: detail word is a status", d2.detailNStatus.text ~= "sf_n_fixed_by_crop")
  tooltip(i2, 1)
  T.eq("X2 forced false on soybean: tooltip asks for N", any("sf_map_gap_needed"), true)
end)

-- =====================================================================
-- W. The N word fits the HUD
-- =====================================================================
group("W", function()
  local LANGS = { "br", "cs", "ct", "cz", "da", "de", "ea", "en", "es", "fc", "fi", "fr", "hu", "id", "it", "jp", "kr", "nl", "no", "pl", "pt", "ro", "ru", "sv", "tr", "uk", "vi" }
  local WANT_EH = "4457d440"   -- md5("Fixed"), first 8 hex digits, as every eh in the files
  local n = 0
  for _, l in ipairs(LANGS) do
    local text = SOURCE_TEXT["translations/translation_" .. l .. ".xml"] or ""
    local hits = {}
    for v, h in text:gmatch('<e k="sf_n_fixed_by_crop" v="([^"]*)" eh="([^"]*)"') do hits[#hits + 1] = { v = v, eh = h } end
    T.eq("W1 " .. l .. ": the key is in the file once", #hits, 1)
    local e = hits[1] or {}
    local want = (l == "en") and "Fixed" or "[EN] Fixed"
    T.eq("W2 " .. l .. ": the N word is '" .. want .. "'", e.v, want)
    T.eq("W3 " .. l .. ": eh is the hash of the English text", e.eh, WANT_EH)
    n = n + 1
  end
  T.eq("W0 [reached] 27 language files read", n, 27)
  for _, f in ipairs({ "src/ui/SoilHUD.lua", "src/ui/SoilMapOverlay.lua", "src/ui/SoilFieldDetailDialog.lua" }) do
    local src = SOURCE_TEXT[f] or ""
    T.ok("W4 " .. f .. " [reached] reads the key", src:find('"sf_n_fixed_by_crop"', 1, true) ~= nil)
    T.ok("W5 " .. f .. " has no 'Fixed by crop' fallback left", src:find("Fixed by crop", 1, true) == nil)
    T.ok("W6 " .. f .. " falls back to the short word", src:find('"sf_n_fixed_by_crop", "Fixed")', 1, true) ~= nil)
  end
end)

end
runLegumeScreenFixture()
