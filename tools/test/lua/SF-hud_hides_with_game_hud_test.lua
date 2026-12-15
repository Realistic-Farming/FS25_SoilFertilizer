-- SF-hud_hides_with_game_hud_test.lua: the Soil Monitor, its rate panel, the work trails and
-- the fallback minimap dots hide when the player hides the game HUD.
--
-- THE DEFECT. FSBaseMission:draw draws the base HUD (minimap, game info, notifications) only
-- while hud:getIsVisible() is true (FSBaseMission.lua:1782), and HUD:getIsVisible returns
-- hud.isVisible (HUD.lua:383). The four cab panels already stand down on it
-- (SoilVariableRatePanel, SoilSmartSensorPanel, SoilSprayerInfoPanel, SoilHarvesterPanel:
-- "Vanilla HUD-hide does"). SoilHUD:draw had no such test, so with the HUD hidden the Soil
-- Monitor and the rate panel it draws (drawSprayerRatePanel) stayed on screen.
-- SoilMapOverlay:onDrawMinimap had none either. Its centroid dots are the fallback for when
-- the per-pixel heatmap (SoilMinimapLayer, drawn by the engine minimap) is not in use; in
-- that case the dots were drawn where the hidden minimap had been. With MasterHUD's hide-all on, SoilMasterHUDBridge.drawCabTools
-- calls drawSprayerRatePanel directly, so the rate strip needs the same test there.
--
-- ENTRY POINT. The real SoilHUD:draw on an object with SoilHUD's methods, and the real
-- SoilMapOverlay:onDrawMinimap. The HUD is the engine's shape: getIsVisible returns isVisible.
-- The seams that record a draw are SoilHUD's own drawPanel and drawSprayerRatePanel, and the
-- overlay's own updateMinimapCentroids (its first step after the guards).
--
-- Groups:
--   H  the monitor and the rate panel: drawn with the HUD shown, not drawn with it hidden
--   E  edit mode still draws with the HUD hidden (the player is placing the panel)
--   W  the work trails (showWorkTrail on) are not drawn with the HUD hidden
--   M  the minimap layer dots (the fallback when the per-pixel heatmap is not in use):
--      drawn with the HUD shown, not drawn with it hidden
--   C  with MasterHUD's hide-all on, SoilMasterHUDBridge.drawCabTools draws the rate strip
--      alone; it follows the game HUD too (shown: drawn; hidden: not drawn; edit mode: drawn)
--
-- Not covered: the engine's real HUD object in a running game.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/utils/SoilUtils.lua, src/ui/SoilHUD.lua, src/ui/SoilMapOverlay.lua, src/integrations/SoilMasterHUDBridge.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end
SoilLogger.error = function() end

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

local SAVED = { mission = g_currentMission, gui = g_gui, client = g_client, sfm = g_SoilFertilityManager,
                IngameMap = IngameMap }

-- The engine's HUD: HUD:setIsVisible stores isVisible, HUD:getIsVisible returns it (HUD.lua:371-385).
local function engineHud(visible)
  return {
    isVisible = visible,
    getIsVisible = function(self) return self.isVisible end,
    setIsVisible = function(self, v) self.isVisible = v end,
  }
end

g_gui = { getIsGuiVisible = function() return false end, getIsDialogVisible = function() return false end }
IngameMap = IngameMap or { STATE_LARGE_MAP = 4 }

local function newMonitor(editMode)
  local h = setmetatable({
    initialized = true, visible = true, editMode = editMode == true,
    settings = { enabled = true, showHUD = true, showWorkTrail = false },
    panelDrawn = 0, rateDrawn = 0,
  }, { __index = SoilHUD })
  h.drawPanel = function(self) self.panelDrawn = self.panelDrawn + 1 end
  h.drawSprayerRatePanel = function(self) self.rateDrawn = self.rateDrawn + 1 end
  return h
end

group("H", function()
  g_currentMission = { hud = engineHud(true) }
  local m = newMonitor(false)
  m:draw()
  T.eq("H1 [reached] HUD shown: the monitor draws", m.panelDrawn, 1)
  T.eq("H2 HUD shown: the rate panel draws", m.rateDrawn, 1)

  g_currentMission.hud:setIsVisible(false)
  m:draw()
  T.eq("H3 HUD hidden: the monitor does not draw", m.panelDrawn, 1)
  T.eq("H4 HUD hidden: the rate panel does not draw", m.rateDrawn, 1)

  g_currentMission.hud:setIsVisible(true)
  m:draw()
  T.eq("H5 HUD shown again: the monitor draws again", m.panelDrawn, 2)
  T.eq("H6 HUD shown again: the rate panel draws again", m.rateDrawn, 2)

  -- A mission with no hud table (early load): the monitor is not blocked by the new test.
  g_currentMission = {}
  local n = newMonitor(false)
  n:draw()
  T.eq("H7 no hud table: the monitor still draws", n.panelDrawn, 1)
end)

group("W", function()
  g_currentMission = { hud = engineHud(true) }
  local m = newMonitor(false)
  m.settings.showWorkTrail = true
  local trails = 0
  m.drawSprayTrail = function() trails = trails + 1 end
  m.drawHarvestTrail = function() trails = trails + 1 end
  m.drawTillageTrail = function() trails = trails + 1 end
  m:draw()
  T.eq("W1 [reached] HUD shown, trails on: the three trails draw", trails, 3)
  g_currentMission.hud:setIsVisible(false)
  m:draw()
  T.eq("W2 HUD hidden, trails on: no trail draws", trails, 3)
end)

group("E", function()
  g_currentMission = { hud = engineHud(false) }
  local m = newMonitor(true)
  m:draw()
  T.eq("E1 edit mode with the HUD hidden: the monitor draws", m.panelDrawn, 1)
  T.eq("E2 edit mode with the HUD hidden: the rate panel draws", m.rateDrawn, 1)
end)

group("M", function()
  g_client = {}
  g_SoilFertilityManager = {}
  local ov = setmetatable({ settings = { activeMapLayer = 1 }, minimapCentroids = {}, built = 0 },
                          { __index = SoilMapOverlay })
  ov.updateMinimapCentroids = function(self) self.built = self.built + 1 end
  local map = { state = 2, isFullscreen = false }

  g_currentMission = { hud = engineHud(true) }
  ov:onDrawMinimap(map)
  T.eq("M1 [reached] HUD shown: the minimap dots are built", ov.built, 1)

  g_currentMission.hud:setIsVisible(false)
  ov:onDrawMinimap(map)
  T.eq("M2 HUD hidden: no minimap dots", ov.built, 1)

  g_currentMission.hud:setIsVisible(true)
  ov:onDrawMinimap(map)
  T.eq("M3 HUD shown again: the dots are built again", ov.built, 2)
end)

group("C", function()
  local m = newMonitor(false)
  local saved = { hud = SoilMasterHUDBridge._hud, full = SoilMasterHUDBridge.isFullscreen }
  SoilMasterHUDBridge._hud = { hudsHidden = true }
  SoilMasterHUDBridge.isFullscreen = function() return false end
  g_SoilFertilityManager = { soilHUD = m }

  g_currentMission = { hud = engineHud(true) }
  SoilMasterHUDBridge.drawCabTools()
  T.eq("C1 [reached] hide-all on, game HUD shown: the rate strip draws", m.rateDrawn, 1)
  T.eq("C2 hide-all on: the monitor stays hidden", m.panelDrawn, 0)

  g_currentMission.hud:setIsVisible(false)
  SoilMasterHUDBridge.drawCabTools()
  T.eq("C3 hide-all on, game HUD hidden: the rate strip does not draw", m.rateDrawn, 1)

  m.editMode = true
  SoilMasterHUDBridge.drawCabTools()
  T.eq("C4 edit mode with the game HUD hidden: the rate strip draws", m.rateDrawn, 2)

  SoilMasterHUDBridge._hud = saved.hud
  SoilMasterHUDBridge.isFullscreen = saved.full
end)

g_currentMission = SAVED.mission
g_gui = SAVED.gui
g_client = SAVED.client
g_SoilFertilityManager = SAVED.sfm
IngameMap = SAVED.IngameMap
