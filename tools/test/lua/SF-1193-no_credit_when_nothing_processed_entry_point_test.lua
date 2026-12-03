-- SF-1193-no_credit_when_nothing_processed_entry_point_test.lua: issue #1193, with AUTO off on land the game
-- refuses to spray, Soil still drains the tank and credits the soil.
--
-- THE DEFECT. The game's WorkArea:onUpdateTick sets a work area inactive when its implement is raised or off,
-- when its spray type is not the active one, and when the land under it needs an owned farmland that the
-- sprayer's farm does not have (land no farm owns, released land, another farm's land). The processing
-- function never runs there, and the engine still raises onEndWorkAreaProcessing(dt, hasProcessed) with
-- hasProcessed false. Soil's area hook did not read the argument. It credited the soil on every tick it saw
-- product used (it must not gate on isActive: #764), and since #1154 the litres it credited were taken out of
-- the tank by drainCreditedLitres. So on land the game refused to spray, the player paid for fertilizer the
-- ground never got. The reporter measured 6 to 10 L out of the tank and 20 of 25 Soil value cells raised in a
-- 7 second pass, with the engine changing 0 of 25 ground cells; the same save without Soil took 0.00 L.
--
-- THE FIX. The hook returns when hasProcessed is false, before any credit, coverage or drain. It tests
-- `== false` and not `~= true`: a caller that raises the event with no third argument is not a refusal. It is
-- not a gate on wap.isActive: on an already fertilised field the processing function runs and changes no
-- pixel, so hasProcessed is true while isActive is false, and that tick is still credited (#764).
--
-- ENTRY-POINT BAR. Every pass runs through Sprayer.onEndWorkAreaProcessing as the engine calls it: the
-- engine's own end-of-work-area drain (modelled, first in the chain: it drains wap.usage from wap.sprayVehicle
-- only when wap.isActive), then the real installSprayerAreaHook into the real SoilFertilitySystem on the
-- row-166 world, then the real installDrainTokenHook as the outermost wrapper, in production's order (the
-- same fixture as the #1154 bar). The tank is real, and the credit is measured at the soil's own entry
-- (onFertilizerApplied and onHerbicideAppliedDirect), so "credited" is never derived from the code under test.
-- A tick the game processed runs the work area's processing function and raises the event with true; a tick
-- the game did not process skips the processing function and raises it with false (world:tick's third
-- argument).
--
--   A  NAMED: a tick the game processed no work area credits nothing and drains nothing
--   B  the same tick, processed (an active tick, and a tick of an already fertilised field, #764): credited
--      and drained, so row A is not a harness that never credits
--   C  an event raised with no third argument is still credited
--   D  the reporter's shape: a pass over land the sprayer cannot use, then onto its own field
--   E  a crop-protection product (the direct route)
--   F  a VWW rig (the credit is per section)
--   G  the skip writes one debug line per three seconds, not one per frame
--
-- Modelled, not real: the engine's own onEndWorkAreaProcessing (the 1.24.0.0 and 1.25.1.0 bodies are the
-- same), WorkArea:onUpdateTick's access test, the vehicle and its tank, the map. Not covered: multiplayer,
-- solid products, the AI helper in buy mode, contracts, a game.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, tools/test/lua/MAINT-166-protection_sprayer_world.lua

local group = PSW.group
local function near(a, b) return math.abs(a - b) < 1e-9 end

-- One sprayer world with a real tank, the engine's native drain first in the chain and the drain-token
-- hook installed last, as installAll does. opts.product, opts.vww.
local function newWorld(opts)
  opts = opts or {}
  local w = PSW.new({ product = opts.product or "LIQUIDFERTILIZER", areaHa = 1.0, noVww = opts.vww ~= true })
  local v = w.vehicle
  w.calls = {}                              -- every addFillUnitFillLevel the vehicle received
  w.start = w.units[1].fillLevel
  v.addFillUnitFillLevel = function(_, farmId, fuIdx, delta, fillType, _toolType, unloadInfo)
    w.calls[#w.calls + 1] = { farmId = farmId, fuIdx = fuIdx, delta = delta, fillType = fillType, unloadInfo = unloadInfo }
    local unit = w.units[fuIdx]
    if unit ~= nil then unit.fillLevel = unit.fillLevel + delta end
    return delta
  end
  v.spec_sprayer.unloadInfoIndex = 3
  v.getFillVolumeUnloadInfo = function(_, idx) return { index = idx } end
  v.getActiveSprayType = function() return nil end

  -- The credit, measured at the soil's own entry points.
  w.credited = 0
  local sys = w.sys
  local realFert, realHerb = sys.onFertilizerApplied, sys.onHerbicideAppliedDirect
  sys.onFertilizerApplied = function(self, fId, ftIdx, litres, ...)
    local r = realFert(self, fId, ftIdx, litres, ...)
    if r == true then w.credited = w.credited + litres end
    return r
  end
  sys.onHerbicideAppliedDirect = function(self, fId, eff, litres, ...)
    w.credited = w.credited + litres
    if realHerb ~= nil then return realHerb(self, fId, eff, litres, ...) end
  end

  -- The engine's own Sprayer:onEndWorkAreaProcessing, first in the chain (Sprayer.lua: the same body in
  -- 1.24.0.0 and 1.25.1.0): it drains the spray vehicle ONLY when wap.isActive is true.
  local chain = Sprayer.onEndWorkAreaProcessing
  Sprayer.onEndWorkAreaProcessing = function(self, dt, ...)
    local wap = self.spec_sprayer.workAreaParameters
    if self.isServer and wap.isActive then
      local sprayVehicle = wap.sprayVehicle
      if sprayVehicle ~= nil then
        local unloadInfo = self:getFillVolumeUnloadInfo(self.spec_sprayer.unloadInfoIndex)
        sprayVehicle:addFillUnitFillLevel(self:getOwnerFarmId(), wap.sprayVehicleFillUnitIndex, -wap.usage,
          wap.sprayFillType, ToolType.UNDEFINED, unloadInfo)
      end
    end
    return chain(self, dt, ...)
  end
  -- Production installs the drain token last, so it is the outermost wrapper.
  w.hookMgr:installDrainTokenHook()

  function w:drop() return self.start - self.units[1].fillLevel end
  function w:setActive(active) self.vehicle.spec_sprayer.workAreaParameters.isActive = active end
  return w
end

group("A a tick the game processed no work area", function()
  local w = newWorld()
  w:setActive(false)                          -- nothing was processed, so the engine never set isActive
  w:tick(10, w:cells(1, 1), false)
  T.eq("A1 NAMED [entry point]: the soil is credited nothing", w.credited, 0)
  T.eq("A2 and the tank is not touched: no drain call, no litre gone", w:drop() .. "/" .. #w.calls, "0/0")
  T.eq("A3 and no mark is left for the next tick", w.vehicle._sfCreditedLitersThisTick, nil)
end)

group("B the same tick, processed", function()
  local w = newWorld()
  w:setActive(true)
  w:tick(10, w:cells(1, 1), true)
  T.ok("B0 [reached] an active processed tick credits 10 L", near(w.credited, 10))
  T.eq("B1 and the game drains those 10 L once", w:drop() .. "/" .. #w.calls, "10/1")

  local w2 = newWorld()
  w2:setActive(false)                         -- an already fertilised field: processed, no pixel changed (#764)
  w2:tick(10, w2:cells(1, 1), true)
  T.ok("B2 [reached] a processed tick the game counts as not active (#764) still credits 10 L", near(w2.credited, 10))
  T.eq("B3 NAMED: and the tank gives up exactly those 10 L (#1154), so the gate is not a gate on isActive", w2:drop(), 10)
end)

group("C an event raised with no third argument", function()
  local w = newWorld()
  w:setActive(false)
  w:tick(10, w:cells(1, 1), "absent")
  T.ok("C1 [reached] it is not a refusal: the soil is credited 10 L", near(w.credited, 10))
  T.eq("C2 and the tank gives up those 10 L", w:drop(), 10)
end)

group("D the reporter's shape", function()
  local w = newWorld()
  for i = 1, 10 do                            -- ten ticks over land the sprayer cannot use
    w:setActive(false)
    w:tick(1, w:cells(i, i), false)
  end
  T.eq("D1 NAMED: ten ticks on land the game refuses credit nothing and the tank gives up nothing",
    w.credited .. "/" .. w:drop() .. "/" .. #w.calls, "0/0/0")
  for i = 11, 20 do                           -- then ten ticks on the sprayer's own field
    w:setActive(true)
    w:tick(1, w:cells(i, i), true)
  end
  T.ok("D2 [reached] ten ticks on its own field credit 10 L", near(w.credited, 10))
  T.eq("D3 and the tank gives up those 10 L through the game's own drain, ten calls", w:drop() .. "/" .. #w.calls, "10/10")
end)

group("E a crop-protection product", function()
  local w = newWorld({ product = "HERBICIDE" })
  w:setActive(false)
  w:tick(10, w:cells(1, 1), false)
  T.eq("E1 NAMED: a tick the game processed nothing applies no herbicide and drains nothing", w.credited .. "/" .. w:drop(), "0/0")
  local w2 = newWorld({ product = "HERBICIDE" })
  w2:setActive(false)
  w2:tick(10, w2:cells(1, 1), true)
  T.ok("E2 [reached] the same tick, processed, applies the herbicide and drains it", w2.credited > 0 and near(w2:drop(), w2.credited))
end)

group("F a VWW rig", function()
  local w = newWorld({ vww = true })
  w:setActive(false)
  w:tick(10, w:cells(1, 1), false)
  T.eq("F1 NAMED: no section is credited and the tank is not touched", w.credited .. "/" .. w:drop(), "0/0")
  local w2 = newWorld({ vww = true })
  w2:setActive(false)
  w2:tick(10, w2:cells(1, 1), true)
  T.ok("F2 [reached] processed, the sections are credited and the tank gives up what they credited",
    w2.credited > 0 and near(w2:drop(), w2.credited))
end)

group("G the skip is logged once per three seconds", function()
  local lines = {}
  local realDebug = SoilLogger.debug
  SoilLogger.debug = function(msg, ...)
    local ok, s = pcall(string.format, tostring(msg), ...)
    s = ok and s or tostring(msg)
    if s:find("SKIP [not processed]", 1, true) then lines[#lines + 1] = s end
  end
  local mission = g_currentMission
  local realTime = mission.time
  local w = newWorld()
  w:setActive(false)
  mission.time = 1000
  w:tick(1, w:cells(1, 1), false)
  T.eq("G1 [reached] the first tick the game processed nothing writes one line", #lines, 1)
  for i = 1, 28 do                            -- a frame is about 100 ms here: 2.8 s of ticks
    mission.time = 1000 + i * 100
    w:tick(1, w:cells(1, 1), false)
  end
  T.eq("G2 NAMED: the next 28 ticks inside three seconds write none", #lines, 1)
  mission.time = 4100
  w:tick(1, w:cells(1, 1), false)
  T.eq("G3 and the first tick after three seconds writes one more", #lines, 2)
  T.ok("G4 the line says no nutrients, no coverage and no drain follow", lines[1] ~= nil and lines[1]:find("no nutrients, no coverage, no drain", 1, true) ~= nil)
  mission.time = realTime
  SoilLogger.debug = realDebug
end)

PSW.restore()
