--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/ui/SoilMapOverlay.lua, tools/test/lua/f201_model_binding.lua, src/utils/SoilContextInput.lua, src/SoilFertilityManager.lua
-- SOIL-MAP-R7-input_path_test.lua - the key the player actually presses must be able to turn
-- the overlay off.
--
-- The sibling test locks SoilMapOverlay:cycleLayer in isolation. This one drives the REAL
-- callback the key binding names, SoilFertilityManager:onCycleMapLayerInput, over a real
-- overlay instance, so the whole dispatch runs: handler -> cycleLayer -> setLayer. Testing
-- cycleLayer alone would pass even if the handler called something else or nothing at all.
--
-- Right Shift + M is SF_CYCLE_MAP_LAYER (modDesc.xml:96 and 121, default in main.lua:1424),
-- which SF_PLAYER_SPECS and SF_VEHICLE_SPECS both route to onCycleMapLayerInput
-- (SoilFertilityManager.lua:68 and :90).

local COUNT = SoilMapOverlay.LAYER_COUNT

local function realOverlay(startLayer)
  local o = setmetatable({
    settings = { activeMapLayer = startLayer },
    selectedCell = nil,
  }, { __index = SoilMapOverlay })
  o.requestRefresh = function() end
  return o
end

-- The manager fields this callback touches, and nothing else.
local function manager(overlay)
  return setmetatable({ soilMapOverlay = overlay }, { __index = SoilFertilityManager })
end

T.ok("the handler the binding names exists", type(SoilFertilityManager.onCycleMapLayerInput) == "function",
  type(SoilFertilityManager.onCycleMapLayerInput))

-- Pressing the key COUNT+1 times from off must come back to off, through the real handler.
do
  local ov = realOverlay(0)
  local mgr = manager(ov)
  local sawOff, visited = false, {}
  for press = 1, COUNT + 1 do
    mgr:onCycleMapLayerInput()
    local idx = ov.settings.activeMapLayer
    visited[#visited + 1] = idx
    if idx == 0 then sawOff = true end
  end
  T.ok("the key returns the overlay to off within one lap", sawOff,
    "presses gave " .. table.concat(visited, ","))
  T.eq("the lap through the real input ends at off", ov.settings.activeMapLayer, 0)
  T.eq("the real input visits every layer then off", table.concat(visited, ","),
    (function()
      local t = {}
      for i = 1, COUNT do t[i] = i end
      t[#t + 1] = 0
      return table.concat(t, ",")
    end)())
end

-- Off then on through the real input: the key is not a one-way door.
do
  local ov = realOverlay(0)
  local mgr = manager(ov)
  mgr:onCycleMapLayerInput()
  T.eq("first press selects layer 1", ov.settings.activeMapLayer, 1)
  for _ = 1, COUNT do mgr:onCycleMapLayerInput() end
  T.eq("a further lap returns to off", ov.settings.activeMapLayer, 0)
  mgr:onCycleMapLayerInput()
  T.eq("and the overlay can be switched on again after off", ov.settings.activeMapLayer, 1)
end

-- With no overlay the callback is inert rather than raising: the key is registered whenever the
-- manager exists, and a raise inside an input callback is a visible fault to the player.
do
  local mgr = manager(nil)
  local ok = pcall(function() mgr:onCycleMapLayerInput() end)
  T.ok("the callback is inert when there is no overlay", ok, "it raised")
end

-- The player's own minimap zoom preference is module state, so it must survive the key being
-- used, including through off.
do
  local levels = SoilMapOverlay.minimapZoomLevels
  local chosen = levels[#levels]
  local restore = SoilMapOverlay.minimapZoomFactor
  SoilMapOverlay.minimapZoomFactor = chosen
  local ov = realOverlay(0)
  local mgr = manager(ov)
  for _ = 1, COUNT + 1 do mgr:onCycleMapLayerInput() end
  T.eq("using the layer key leaves the minimap zoom preference alone", SoilMapOverlay.minimapZoomFactor, chosen)
  T.eq("and the overlay is off at the end of the lap", ov.settings.activeMapLayer, 0)
  SoilMapOverlay.minimapZoomFactor = restore
end

T.summary()
