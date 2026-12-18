-- RSF-F196-unit_rule_fallback_observable_test.lua: the unit rule's degradation paths
-- are observable, never silent (#976 cold review).
--
-- Every fallback in the unit rule converts by 1, and converting by 1 is the defect
-- #976 repaired. Production is safe by load order (HookManager before
-- SoilFertilitySystem and SoilHUD), but a future bar written without HookManager
-- that asserted a dry conversion through the wrapper would pass at factor 1 and
-- prove nothing. So each fallback records that it was taken, and this bar proves
-- three things: with HookManager present the counters never move; with it absent
-- they move exactly when the unconverted value is used; and (since #1063 retired
-- site 3, the litre coverage, which used to resolve a name, and #1063 part 3 retired
-- site 2, the fully-treated comparison, for the notice) the coverage resolves
-- no name at all, so its unresolved-name counter never moves.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, src/ui/SoilHUDStyleRenderer.lua, src/ui/SoilHUD.lua, src/ui/SoilPalette.lua

local BR  = SoilConstants.SPRAYER_RATE.BASE_RATES
local PF  = SoilConstants.FERTILIZER_PROFILES
local RR  = SoilConstants.DIFFICULTY.REPLENISHMENT_MULTIPLIERS[3]
local TUN = SoilConstants.TUNING.RATE_MULT[3]
local THR = SoilConstants.SPRAYER_RATE.FERTILIZER_COVERAGE_THRESHOLD or 0.90

local UREA = { name = "UREA", index = 50, massPerLiter = 0.00077 }
local savedFtm = g_fillTypeManager
g_fillTypeManager = { getFillTypeByIndex = function(_, i) if i == 50 then return UREA end end,
                      getFillTypeByName  = function(_, n) if n == "UREA" then return UREA end end }

local function newSys()
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.settings  = { enabled = true, replenishmentRate = 3, showNotifications = false }
  s.fieldData = { [1] = { fieldArea = 4.0, _farmlandAreaConfirmed = true, sessionCoverageCells = { seeded = true },
                          nitrogen = 50, phosphorus = 50, potassium = 50, organicMatter = 3.0, pH = 6.5 } }
  return s
end
g_currentMission.time = 5000

-- ── the counters start untouched ──
T.eq("OBS 1: no system fallback has been recorded before anything ran", SoilFertilitySystem.unitRuleFallbacks, nil)
T.eq("OBS 2: no HUD fallback either", SoilHUD.unitRuleFallbacks, nil)
T.eq("OBS 3: no unresolved name either", SoilFertilitySystem.unitRuleUnresolvedNames, nil)

-- ── with HookManager present: a dry conversion, and the counters stay untouched ──
do
  local s = newSys(); local f = s.fieldData[1]
  local n0 = f.nitrogen
  s:applyFertilizer(1, 50, 40, nil)
  T.near("OBS 4: UREA converts by its density with HookManager present", f.nitrogen - n0, PF.UREA.N * (40 * 0.77 / 1000) / 4.0 * RR * TUN, 1e-9)
  T.eq("OBS 5: and the fallback counter did not move", SoilFertilitySystem.unitRuleFallbacks, nil)
  s:trackSprayerCoverage(1, 100, "UREA", true, 180)
  T.eq("OBS 6: the litre coverage (site 3, retired by #1063) reaches no conversion and resolves no name", SoilFertilitySystem.unitRuleUnresolvedNames, nil)
end

-- ── with HookManager ABSENT: the value is unconverted AND the counter says so ──
do
  local savedHM = HookManager
  HookManager = nil
  local s = newSys(); local f = s.fieldData[1]
  local n0 = f.nitrogen
  local ok, err = pcall(s.applyFertilizer, s, 1, 50, 40, nil)
  HookManager = savedHM
  T.ok("OBS 7: applyFertilizer still runs without HookManager (" .. tostring(err) .. ")", ok)
  T.near("OBS 8: but converts by 1, the shape a silent fallback would hide", f.nitrogen - n0, PF.UREA.N * (40 / 1000) / 4.0 * RR * TUN, 1e-9)
  -- One applyFertilizer call reaches the wrapper ONCE: the nutrient factor. The
  -- fully-treated comparison was the second site until #1063 part 3 (W3) retired it
  -- for the notice, which now reads pass coverage and converts nothing.
  T.eq("OBS 9: and the fallback is RECORDED, once per site reached (the factor; the notice converts nothing since #1063 part 3)", SoilFertilitySystem.unitRuleFallbacks, 1)
end

-- ── the litre coverage resolves no name since #1063 (site 3 retired) ──
-- Its divisor is the litres per hectare the pass applied, so nothing is converted and
-- no name is looked up: an unknown name or a missing manager changes nothing.
do
  local s = newSys(); local f = s.fieldData[1]
  local saved = g_fillTypeManager
  g_fillTypeManager = nil
  s:trackSprayerCoverage(1, 100, "UREA", true, 180)
  g_fillTypeManager = saved
  T.eq("OBS 10: no manager: nothing to resolve, nothing counted as unresolved", SoilFertilitySystem.unitRuleUnresolvedNames, nil)
  T.eq("OBS 11: and NOT as a system fallback (HookManager was present; the count is still the one from OBS 9)", SoilFertilitySystem.unitRuleFallbacks, 1)
  s:trackSprayerCoverage(1, 100, "NOT_A_FILL_TYPE", true, 180)
  T.eq("OBS 12: a name the manager does not know: still nothing counted", SoilFertilitySystem.unitRuleUnresolvedNames, nil)
  T.near("OBS 12b: and both ticks counted their area from the litres alone", f.coveredAreaHa, 200 / 180, 1e-12)
end

-- ── the HUD guard ──
-- #1063 W4: the ghost's 1.0x rate is the map's own spray type for the product, registered as
-- production registers a dry product: its kg/ha over its density, over 36000.
local function sprayTypesLikeProduction()
  return { getSprayTypeByFillTypeIndex = function(_, i)
    if i == 50 then return { litersPerSecond = (BR.UREA.value / (UREA.massPerLiter * 1000)) / 36000 } end
  end }
end
local function drawRow()
  local sg = { renderText = renderText, setTextAlignment = setTextAlignment, setTextColor = setTextColor, RenderText = RenderText,
               getTextWidth = getTextWidth, setTextBold = setTextBold, sfm = g_SoilFertilityManager, hud = g_currentMission.masterHUD,
               stm = g_sprayTypeManager }
  renderText = function() end; setTextAlignment = function() end; setTextColor = function() end
  setTextBold = function() end; getTextWidth = function() return 0.01 end
  RenderText = RenderText or { ALIGN_LEFT = 1, ALIGN_RIGHT = 2, ALIGN_CENTER = 3 }
  g_SoilFertilityManager = { settings = { replenishmentRate = 3 } }
  g_sprayTypeManager = sprayTypesLikeProduction()
  local bars = {}
  local renderer = SoilHUDStyleRenderer.new()
  renderer.renderProgressBar = function(_r, x, y, w, h, fill, col, total) bars[#bars + 1] = { fill = fill, total = total }; return true end
  g_currentMission.masterHUD = { renderer = renderer }
  local hud = setmetatable({ scale = 1, fillOverlay = nil }, { __index = SoilHUD })
  local info = { nutrientBuffer = { [50] = 200 }, fieldArea = 2.0 }
  local ok, err = pcall(hud.drawNutrientRow, hud, "N", "N", { value = 50, status = "Fair" }, 0.1, 0.5, 0.3, 1, 1, info, PF.UREA, UREA, 1.0, nil)
  renderText, setTextAlignment, setTextColor, RenderText = sg.renderText, sg.setTextAlignment, sg.setTextColor, sg.RenderText
  getTextWidth, setTextBold, g_SoilFertilityManager, g_currentMission.masterHUD = sg.getTextWidth, sg.setTextBold, sg.sfm, sg.hud
  g_sprayTypeManager = sg.stm
  return ok, err, bars
end
local function ghostOf(bars) return bars[1].total - bars[1].fill end
do
  local ok, err, bars = drawRow()
  T.ok("OBS 13: the HUD row drew with HookManager present (" .. tostring(err) .. ")", ok)
  local remaining = math.max(0, 2.0 * BR.UREA.value * THR - 200 * 0.77)
  T.near("OBS 14: converted ghost", ghostOf(bars), math.min(0.5, PF.UREA.N * (remaining / 1000) / 2.0 * RR / 100), 1e-9)
  T.eq("OBS 15: and the HUD fallback counter did not move", SoilHUD.unitRuleFallbacks, nil)
end
do
  -- A HookManager that gives the row a rate but cannot convert litres to mass (never so in
  -- production, where both are defined together): the HUD's own guard still records it.
  local savedHM = HookManager
  HookManager = { getMapBaseRate = function() return { value = BR.UREA.value, unit = "dry" } end }
  local ok, err, bars = drawRow()
  HookManager = savedHM
  T.ok("OBS 16: the HUD row drew without the litres-to-mass conversion (" .. tostring(err) .. ")", ok)
  local remaining = math.max(0, 2.0 * BR.UREA.value * THR - 200)
  T.near("OBS 17: unconverted ghost", ghostOf(bars), math.min(0.5, PF.UREA.N * (remaining / 1000) / 2.0 * RR / 100), 1e-9)
  T.eq("OBS 18: and the HUD fallback is RECORDED, once", SoilHUD.unitRuleFallbacks, 1)
end
do
  -- #1063 W4: with no HookManager there is no rate to project from, so the row draws with
  -- no ghost, and the missing rate source is recorded rather than replaced by BASE_RATES.
  local savedHM = HookManager
  HookManager = nil
  local ok, err, bars = drawRow()
  HookManager = savedHM
  T.ok("OBS 19: the HUD row still drew with no HookManager (" .. tostring(err) .. ")", ok)
  T.eq("OBS 20: and shows no ghost, there being no rate to project from", ghostOf(bars), 0)
  T.eq("OBS 21: and the missing rate source is RECORDED, once", SoilHUD.mapRateFallbacks, 1)
end

g_fillTypeManager = savedFtm
