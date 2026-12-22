-- SOIL-MAP-R7-layer_cycle_off_test.lua - the overlay layer key must be able to turn the
-- overlay OFF again.
--
-- R7, from the 2026-11-18 SOIL GUIDE 2.6.0.13 shoot (SHOT LOG row R7, clip S02-04):
-- "Minimap layer cycle (Right Shift + M) cycles Yield > Organic Status > N > P > K > pH > OM
-- and round again; never offers Off". Barry diagnosed and fixed it historically: "The cycle was
-- (active % LAYER_COUNT) + 1, which can only produce 1..LAYER_COUNT, so layer 0 - the off state
-- the module honours everywhere else - was unreachable from the key. Once a player pressed it
-- they could not turn the overlay off again. Now 0..LAYER_COUNT..0."
--
-- That fix is NOT present on this line of work, so these locks reproduce the regression.
-- Layer 0 is the off state: setLayer and both draw paths read activeMapLayer and treat 0 as off
-- (SoilMinimapLayer.lua:132 and :348), so a cycle that cannot produce 0 strands the player.
--
-- Four properties are locked:
--   1. From every reachable layer, repeated cycling returns to 0 (off is reachable).
--   2. The order is 0,1,...,LAYER_COUNT,0: every layer is visited once per lap, none skipped.
--   3. Off then on is a working lifecycle, not a one-way door: 0 -> 1 still advances.
--   4. Cycling, including through off, never disturbs the player's own minimap zoom
--      preference. That preference is module state, not per-save settings, so a cycle that
--      reset it would silently undo a deliberate choice.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/ui/SoilMapOverlay.lua

local COUNT = SoilMapOverlay.LAYER_COUNT

-- An instance that inherits the REAL methods, so cycleLayer dispatches to the real setLayer
-- exactly as it does in the game. Only requestRefresh is stubbed, because the real one needs
-- engine state; everything the locks below are about runs unmodified.
local function overlay(startLayer)
  local o = setmetatable({
    settings = { activeMapLayer = startLayer },
    selectedCell = "a tooltip that should be dismissed",
    refreshes = 0,
  }, { __index = SoilMapOverlay })
  o.requestRefresh = function(self) self.refreshes = self.refreshes + 1 end
  return o
end

local function cycle(o, times)
  for _ = 1, times do SoilMapOverlay.cycleLayer(o) end
  return o.settings.activeMapLayer
end

T.ok("LAYER_COUNT is a sane positive count", type(COUNT) == "number" and COUNT >= 1, tostring(COUNT))

-- 1. Off is reachable from every layer, within one full lap plus one step.
for start = 0, COUNT do
  local o = overlay(start)
  local reachedOff = false
  for _ = 1, COUNT + 1 do
    SoilMapOverlay.cycleLayer(o)
    if o.settings.activeMapLayer == 0 then reachedOff = true break end
  end
  T.ok("off is reachable by cycling from layer " .. start, reachedOff,
    "stuck at " .. tostring(o.settings.activeMapLayer) .. " after " .. (COUNT + 1) .. " presses")
end

-- 2. One lap from off visits every layer exactly once and comes back to off.
do
  local o = overlay(0)
  local seen, order = {}, {}
  for _ = 1, COUNT do
    SoilMapOverlay.cycleLayer(o)
    local idx = o.settings.activeMapLayer
    order[#order + 1] = idx
    T.ok("lap step " .. #order .. " is a real layer, not off", idx >= 1 and idx <= COUNT, tostring(idx))
    T.ok("lap step " .. #order .. " is not a repeat", seen[idx] == nil, "layer " .. tostring(idx) .. " twice in one lap")
    seen[idx] = true
  end
  T.eq("a full lap from off ends back at off", cycle(o, 1), 0)
  local expected = {}
  for i = 1, COUNT do expected[i] = i end
  T.eq("the lap order is ascending 1..LAYER_COUNT", table.concat(order, ","), table.concat(expected, ","))
end

-- 3. Off is not a one-way door: from off, the next press selects layer 1 again.
do
  local o = overlay(0)
  T.eq("off then on selects layer 1", cycle(o, 1), 1)
  T.eq("and keeps advancing", cycle(o, 1), 2)
end

-- 4. The player's minimap zoom preference survives a full lap through off.
do
  local levels = SoilMapOverlay.minimapZoomLevels
  T.ok("there are zoom levels to choose between", type(levels) == "table" and #levels >= 2, "levels")
  local chosen = levels[#levels]
  local restore = SoilMapOverlay.minimapZoomFactor
  SoilMapOverlay.minimapZoomFactor = chosen
  local o = overlay(0)
  cycle(o, COUNT + 1)
  T.eq("a full lap through off leaves the chosen minimap zoom alone", SoilMapOverlay.minimapZoomFactor, chosen)
  T.eq("and the lap really did return to off", o.settings.activeMapLayer, 0)
  SoilMapOverlay.minimapZoomFactor = restore
end

-- 5. setLayer honours 0, and a switch dismisses the tooltip and asks for a redraw.
do
  local o = overlay(3)
  SoilMapOverlay.setLayer(o, 0)
  T.eq("setLayer(0) is honoured", o.settings.activeMapLayer, 0)
  T.eq("switching layer dismisses the selected cell", o.selectedCell, nil)
  T.ok("switching layer asks for a redraw", o.refreshes >= 1, tostring(o.refreshes))
  local before = o.refreshes
  SoilMapOverlay.setLayer(o, 0)
  T.eq("setting the same layer again is a no-op", o.refreshes, before)
end

T.summary()
