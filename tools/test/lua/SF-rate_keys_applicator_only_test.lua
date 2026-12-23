--!load: src/utils/SoilL10n.lua, tools/test/lua/f201_model_binding.lua, src/utils/SoilContextInput.lua, src/SoilSensorManager.lua, src/SoilFertilityManager.lua
-- SF-rate_keys_applicator_only_test.lua: the rate keys (rate up, rate down, auto rate,
-- variable rate) are in the key help only while the player's vehicle is or tows a
-- fertilizer applicator. The variable rate key shows only where its handler can act.
--
-- THE DEFECT. The cab set SF_VEHICLE_SPECS registered SF_RATE_UP, SF_RATE_DOWN, SF_TOGGLE_AUTO
-- and SF_VARIABLE_RATE with no presence test, made each text-visible at GS_PRIO_HIGH
-- (sfShowOnCabStrip), so a player in any vehicle (a combine, a plough tractor, a car) had four
-- Soil rate rows in the key help. The engine lists an action only while it is registered,
-- active, bound and text-visible (InputBinding:storeDisplayActionEvents, InputBinding.lua:638),
-- so a key that is not registered has no row.
--
-- ENTRY POINT. The real SoilContextInput and SoilFertilityManager.installContextInput on a
-- minimal manager, over the modelled InputBinding of the F201 bars (f201_model_binding.lua).
-- A VEHICLE context modification is begin + end, as Vehicle:registerActionEvents does
-- (Vehicle.lua:2052, :2073). An attach or detach starts one: AttacherJoints.lua:2177 calls
-- rootVehicle:requestActionEventUpdate, and Vehicle:update then calls registerActionEvents
-- (Vehicle.lua:1572-1573, :2040-2042). The player is the engine's shape: getIsInVehicle and
-- getCurrentVehicle (PlayerStateDriving.lua:84-88).
--
-- Groups:
--   N  no applicator (tractor alone, combine): no rate key, the rest of the cab set stays
--   S  a self-propelled sprayer: all four rate keys, on the strip at high priority
--   T  a tractor that tows a spreader, through the implement tree; the variable rate row
--      follows its own handler (a sprayer spec on the vehicle or one joint down)
--   A  attach and detach in the same seat: the keys come and go with the modification
--   P  on foot: the PLAYER set has no rate key (unchanged)
--   U  SoilFertilityManager.hasPlayerApplicator on foot, in a tractor, in a sprayer
--   R  an attach of an implement that needs no lowering (a trailed sprayer or spreader) while
--      the selection stays starts no VEHICLE rebuild in the engine (lowerable implements do,
--      through their lower action), so _updateRateKeyPresence
--      asks the root vehicle for one (requestActionEventUpdate) when the wanted keys differ
--      from the ones the last rebuild registered
--
-- Not covered: the engine's real InputBinding and the real key help draw in a running game.

local noop = function() end
SoilLogger = SoilLogger or {}
for _, k in ipairs({ "info", "warning", "error", "debug", "flushDebugLog" }) do SoilLogger[k] = SoilLogger[k] or noop end
GS_PRIO_HIGH = GS_PRIO_HIGH or 3

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

local ACTIONS = { "SF_TOGGLE_HUD", "SF_CYCLE_MAP_LAYER", "SF_OPEN_SETTINGS", "SF_HUD_DRAG", "SF_MINIMAP_ZOOM",
    "SF_SCOUT", "SF_TREATMENT", "SF_HANDFUL", "SF_RATE_UP", "SF_RATE_DOWN", "SF_TOGGLE_AUTO", "SF_VARIABLE_RATE",
    "SF_SENSOR_PEST", "SF_SENSOR_DISEASE", "SF_SENSOR_NUTRIENT" }
local RATE = { "SF_RATE_UP", "SF_RATE_DOWN", "SF_TOGGLE_AUTO", "SF_VARIABLE_RATE" }
local SENSORS = { "SF_SENSOR_PEST", "SF_SENSOR_DISEASE", "SF_SENSOR_NUTRIENT" }
local b = F201Model.installEngine(ACTIONS)

local mission = { getIsClient = function() return true end, getIsServer = function() return true end }
g_currentMission = mission
g_masterHUD = nil
local sfm = setmetatable({ soilHUD = {}, settingsPanel = {}, soilMapOverlay = {}, mission = mission },
                         { __index = SoilFertilityManager })
g_SoilFertilityManager = sfm

-- Vehicles. The engine keeps attached implements in spec_attacherJoints.attachedImplements,
-- each { object = vehicle } (AttacherJoints).
local tractor = { id = 10, spec_attacherJoints = { attachedImplements = {} } }
local combine = { id = 11, spec_combine = {}, spec_attacherJoints = { attachedImplements = {} } }
local selfSprayer = { id = 12, spec_sprayer = {} }
local spreader = { id = 13, spec_sprayer = {} }
-- The production resolver requires the implement's current direct-attacher witness.
spreader.getAttacherVehicle = function() return tractor end
local plough = { id = 14, spec_plow = {} }

local seat = nil
g_localPlayer = {
  isOwner = true,  -- the local owning player (SoilContextInput.hasLocalOwner)
  getIsInVehicle = function() return seat ~= nil end,
  getCurrentVehicle = function() return seat end,
}

local function enter(vehicle)
  -- Vehicle entry recreates the VEHICLE context (PlayerStateDriving:onStateEntered,
  -- setContext(Vehicle.INPUT_CONTEXT_NAME, true, ...)); then the vehicle registers.
  b:deleteContext("VEHICLE")
  seat = vehicle
  b:beginActionEventsModification("VEHICLE"); b:endActionEventsModification()
end
local function modify()
  b:beginActionEventsModification("VEHICLE"); b:endActionEventsModification()
end
local function rateCount()
  local n = 0
  for _, a in ipairs(RATE) do n = n + b:count("VEHICLE", a) end
  return n
end
local function sensorCount()
  local n = 0
  for _, a in ipairs(SENSORS) do n = n + b:count("VEHICLE", a) end
  return n
end

sfm:installContextInput(mission)

group("N", function()
  enter(tractor)
  T.eq("N1 [reached] tractor alone: the rest of the cab set registers (5)", b:totalIn("VEHICLE"), 5)
  T.eq("N2 tractor alone: no rate key", rateCount(), 0)
  T.eq("N2b tractor alone: no Smart Sensor key row", sensorCount(), 0)
  T.eq("N3 tractor alone: no rate-up handle", sfm.rateUpEventId, nil)
  enter(combine)
  T.eq("N4 combine: no rate key", rateCount(), 0)
  T.eq("N4b combine: no Smart Sensor key row", sensorCount(), 0)
  tractor.spec_attacherJoints.attachedImplements = { { object = plough } }
  enter(tractor)
  T.eq("N5 tractor with a plough: no rate key", rateCount(), 0)
  T.eq("N5b tractor with a plough: no Smart Sensor key row", sensorCount(), 0)
  tractor.spec_attacherJoints.attachedImplements = {}
end)

group("S", function()
  enter(selfSprayer)
  T.eq("S1 self-propelled sprayer: the full cab set including three sensor actions (12)", b:totalIn("VEHICLE"), 12)
  T.eq("S1b only a sprayer exposes the three Smart Sensor actions", sensorCount(), 3)
  for i, a in ipairs(RATE) do
    T.eq("S" .. (i + 1) .. " sprayer: " .. a .. " registered once", b:count("VEHICLE", a), 1)
  end
  local ev = b.events[sfm.rateUpEventId]
  T.ok("S6 sprayer: the rate-up row is on the strip", ev ~= nil and ev.displayIsVisible == true)
  T.eq("S7 sprayer: at high priority", ev and ev.priority, GS_PRIO_HIGH)
end)

group("T", function()
  tractor.spec_attacherJoints.attachedImplements = { { object = spreader } }
  enter(tractor)
  T.eq("T1 tractor towing a spreader: all four rate keys", rateCount(), 4)
  T.eq("T1b a supported sprayer exposes its sensor actions when towed", sensorCount(), 3)
  -- Two levels deep: tractor, then a plough-like carrier that tows the spreader.
  local carrier = { id = 15, spec_attacherJoints = { attachedImplements = { { object = spreader } } } }
  tractor.spec_attacherJoints.attachedImplements = { { object = carrier } }
  enter(tractor)
  T.eq("T2 spreader two joints down: rate up, rate down and auto rate", rateCount(), 3)
  T.eq("T2b a two-joint implement is outside the sensor handler's lookup and has no sensor rows", sensorCount(), 0)
  T.eq("T3 spreader two joints down: no variable rate row (its handler looks one joint down)", b:count("VEHICLE", "SF_VARIABLE_RATE"), 0)
  -- A manure spreader is an applicator with no sprayer spec: the variable rate handler cannot use it.
  local manure = { id = 16, spec_manureSpreader = {} }
  tractor.spec_attacherJoints.attachedImplements = { { object = manure } }
  enter(tractor)
  T.eq("T4 manure spreader: rate up, rate down and auto rate", rateCount(), 3)
  T.eq("T5 manure spreader: no variable rate row", b:count("VEHICLE", "SF_VARIABLE_RATE"), 0)
  tractor.spec_attacherJoints.attachedImplements = {}
end)

group("A", function()
  enter(tractor)
  T.eq("A1 seat in a tractor: no rate key", rateCount(), 0)
  tractor.spec_attacherJoints.attachedImplements = { { object = spreader } }
  modify()
  T.eq("A2 spreader attached: the four rate keys register", rateCount(), 4)
  T.ok("A3 attached: the rate-up handle is kept", sfm.rateUpEventId ~= nil)
  modify()
  T.eq("A4 a second modification with the spreader: no doubles", rateCount(), 4)
  tractor.spec_attacherJoints.attachedImplements = {}
  modify()
  T.eq("A5 spreader detached: the rate keys are removed", rateCount(), 0)
  T.eq("A6 detached: the rate-up handle is cleared", sfm.rateUpEventId, nil)
  T.eq("A7 detached: the rest of the cab set stays (5)", b:totalIn("VEHICLE"), 5)
  tractor.spec_attacherJoints.attachedImplements = { { object = spreader } }
  modify()
  T.eq("A8 attached again: the rate keys come back", rateCount(), 4)
  tractor.spec_attacherJoints.attachedImplements = {}
end)

group("P", function()
  seat = nil
  b:deleteContext("PLAYER")
  PlayerInputComponent.registerActionEvents({ player = { isOwner = true } })
  local n = 0
  for _, a in ipairs(RATE) do n = n + b:count("PLAYER", a) end
  T.ok("P1 [reached] on foot: the PLAYER set registers", b:totalIn("PLAYER") > 0)
  T.eq("P2 on foot: no rate key", n, 0)
end)

-- U: the predicate itself, the same answer SoilHUD:getCurrentSprayer gives for the rate panel.
group("U", function()
  seat = nil
  T.eq("U1 on foot: no applicator", SoilFertilityManager.hasPlayerApplicator(), false)
  g_localPlayer.getIsInVehicle, g_localPlayer.getCurrentVehicle = nil, nil
  local okNoApi, res = pcall(SoilFertilityManager.hasPlayerApplicator)
  T.ok("U2 a player object without the vehicle getters: no applicator, no error", okNoApi and res == false, tostring(res))
  g_localPlayer.getIsInVehicle = function() return seat ~= nil end
  g_localPlayer.getCurrentVehicle = function() return seat end
  seat = tractor
  T.eq("U3 tractor alone: no applicator", SoilFertilityManager.hasPlayerApplicator(), false)
  seat = selfSprayer
  T.eq("U4 self-propelled sprayer: an applicator", SoilFertilityManager.hasPlayerApplicator(), true)
  T.eq("U5 self-propelled sprayer: the variable rate handler has a vehicle", SoilFertilityManager.hasSensorVehicle(), true)
  seat = tractor
  T.eq("U6 tractor alone: no variable rate vehicle", SoilFertilityManager.hasSensorVehicle(), false)
  seat = nil
  T.eq("U7 on foot: no variable rate vehicle", SoilFertilityManager.hasSensorVehicle(), false)
end)

group("R", function()
  local requests = 0
  tractor.requestActionEventUpdate = function() requests = requests + 1 end
  sfm._rateKeyAsked, sfm._rateKeyTimer = nil, 0
  tractor.spec_attacherJoints.attachedImplements = {}
  enter(tractor)
  T.eq("R1 [reached] the rebuild recorded what it registered (no applicator)", sfm._rateKeysRegistered, false)
  sfm:_updateRateKeyPresence(600)
  T.eq("R2 nothing changed: no rebuild requested", requests, 0)
  tractor.spec_attacherJoints.attachedImplements = { { object = spreader } }
  sfm:_updateRateKeyPresence(200)
  T.eq("R3 before the half-second check: no rebuild yet", requests, 0)
  sfm:_updateRateKeyPresence(400)
  T.eq("R4 spreader attached with no engine rebuild: one rebuild requested", requests, 1)
  T.eq("R5 the keys are not there until the rebuild runs", rateCount(), 0)
  sfm:_updateRateKeyPresence(600)
  T.eq("R6 the rebuild still pending: no second request", requests, 1)
  modify()  -- the engine's rebuild on the next update (Vehicle:updateActionEvents)
  T.eq("R7 after the rebuild: the four rate keys", rateCount(), 4)
  sfm:_updateRateKeyPresence(600)
  T.eq("R8 registered and wanted agree: no further request", requests, 1)
  -- A detach rebuilds (AttacherJoints.lua:2177); a re-attach of a trailed spreader inside the
  -- same half second does not.
  tractor.spec_attacherJoints.attachedImplements = {}
  modify()
  tractor.spec_attacherJoints.attachedImplements = { { object = spreader } }
  sfm:_updateRateKeyPresence(600)
  T.eq("R9 detach with a rebuild, re-attach without one in one interval: a rebuild requested", requests, 2)
  modify()
  T.eq("R10 after that rebuild: the four rate keys", rateCount(), 4)
  seat = nil
  sfm:_updateRateKeyPresence(600)
  T.eq("R11 on foot: no request", requests, 2)
  -- The real update entry runs the check (the rest of update is nil-guarded on this instance).
  tractor.spec_attacherJoints.attachedImplements = {}
  enter(tractor)
  tractor.spec_attacherJoints.attachedImplements = { { object = spreader } }
  local okU, errU = pcall(sfm.update, sfm, 600)
  T.ok("R12 [reached] SoilFertilityManager:update runs on this instance", okU, tostring(errU))
  T.eq("R13 update runs the check: the attach asks for a rebuild", requests, 3)
  modify()
  -- Only the variable rate answer changes: a manure spreader swapped for a sprayer-spec spreader.
  local manure2 = { id = 17, spec_manureSpreader = {} }
  tractor.spec_attacherJoints.attachedImplements = { { object = manure2 } }
  modify()
  T.eq("R14 [reached] manure spreader registered: no variable rate", sfm._vrKeyRegistered, false)
  local before = requests
  tractor.spec_attacherJoints.attachedImplements = { { object = spreader } }
  sfm:_updateRateKeyPresence(600)
  T.eq("R15 only the variable rate answer changed: a rebuild requested", requests, before + 1)
  modify()
  -- A passenger: the vehicle is entered for input by its driver, not by this player.
  tractor.spec_attacherJoints.attachedImplements = {}
  tractor.getIsEnteredForInput = function() return false end
  local beforeP = requests
  sfm:_updateRateKeyPresence(600)
  T.eq("R16 a passenger asks for no rebuild of the driver's vehicle", requests, beforeP)
  tractor.getIsEnteredForInput = nil
  -- A modDesc without SF_VARIABLE_RATE: its test never runs, the other keys still follow.
  sfm._vrKeyRegistered = nil
  sfm._rateKeysRegistered = false
  sfm._rateKeyAsked = nil
  tractor.spec_attacherJoints.attachedImplements = { { object = spreader } }
  local beforeV = requests
  sfm:_updateRateKeyPresence(600)
  T.eq("R17 variable rate never registered: the rate keys still ask for a rebuild", requests, beforeV + 1)
  -- Steady state: a manure spreader, one rebuild, then several checks ask for nothing.
  local manure3 = { id = 18, spec_manureSpreader = {} }
  tractor.spec_attacherJoints.attachedImplements = { { object = manure3 } }
  modify()
  local beforeS = requests
  for _ = 1, 5 do sfm:_updateRateKeyPresence(600) end
  T.eq("R18 manure spreader after its rebuild, five checks: no request", requests, beforeS)
  T.eq("R19 manure spreader: rate up, rate down and auto rate, no variable rate", rateCount(), 3)
  tractor.spec_attacherJoints.attachedImplements = {}
  tractor.requestActionEventUpdate = nil
  seat = nil
end)
