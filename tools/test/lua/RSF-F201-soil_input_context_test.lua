--!load: src/utils/SoilL10n.lua, tools/test/lua/f201_model_binding.lua, src/utils/SoilContextInput.lua, src/SoilFertilityManager.lua
-- RSF-F201, SoilFertilizer input through the REAL SoilContextInput +
-- SoilFertilityManager.installContextInput / registerPlayerContextInputEvents on
-- a minimal manager instance. Witnesses: a complete set opens no begin/end;
-- PLAYER and VEHICLE get distinct ids; the predecessor is called while this
-- participant's own injection is in flight; after a throw the close is attempted
-- and the flag released; retired targets stay inert; the old PLAYER purge and
-- rebuild are gone (PLAYER survives every cab pass). Model binding, not native.

local noop = function() end
SoilLogger = SoilLogger or {}
for _, k in ipairs({ "info", "warning", "error", "debug", "flushDebugLog" }) do SoilLogger[k] = SoilLogger[k] or noop end
GS_PRIO_HIGH = GS_PRIO_HIGH or 3

local ACTIONS = { "SF_TOGGLE_HUD", "SF_CYCLE_MAP_LAYER", "SF_OPEN_SETTINGS", "SF_HUD_DRAG", "SF_MINIMAP_ZOOM",
    "SF_SCOUT", "SF_TREATMENT", "SF_HANDFUL", "SF_RATE_UP", "SF_RATE_DOWN", "SF_TOGGLE_AUTO", "SF_VARIABLE_RATE" }
local b = F201Model.installEngine(ACTIONS)
MessageType = { INPUT_BINDINGS_CHANGED = "INPUT_BINDINGS_CHANGED" }
g_messageCenter = { subscribers = {} }
function g_messageCenter:subscribe(messageType, callback, target)
    local list = self.subscribers[messageType] or {}
    self.subscribers[messageType] = list
    list[#list + 1] = { callback = callback, target = target }
end
function g_messageCenter:unsubscribe(messageType, target)
    local list = self.subscribers[messageType] or {}
    for i = #list, 1, -1 do
        if list[i].target == target then table.remove(list, i) end
    end
end
function g_messageCenter:publish(messageType, ...)
    local list = self.subscribers[messageType] or {}
    local pending = {}
    for i, row in ipairs(list) do pending[i] = row end
    for _, row in ipairs(pending) do row.callback(row.target, ...) end
end
local nativeInputComponent = { player = { isOwner = true } }
g_messageCenter:subscribe(MessageType.INPUT_BINDINGS_CHANGED, function(component)
    -- PlayerInputComponent's native subscriber rebuilds its context on the
    -- same message before Soil's later recovery subscriber runs.
    PlayerInputComponent.registerActionEvents(component)
end, nativeInputComponent)
local nativeCalls, predecessorEnds, predecessorSawInFlight = 0, 0, 0
PlayerInputComponent.registerActionEvents = function() nativeCalls = nativeCalls + 1 end
local nativePlayer = PlayerInputComponent.registerActionEvents
local realEnd = b.endActionEventsModification
local record  -- set after install
b.endActionEventsModification = function(self, ...)
    predecessorEnds = predecessorEnds + 1
    if record ~= nil and record.inFlight then predecessorSawInFlight = predecessorSawInFlight + 1 end
    return realEnd(self, ...)
end
local nativeVehicle = b.endActionEventsModification

local mission = { getIsClient = function() return true end, getIsServer = function() return true end }
g_currentMission = mission
g_masterHUD = nil
local hits = {}
local sfm = setmetatable({ soilHUD = {}, settingsPanel = {}, soilMapOverlay = {}, mission = mission }, { __index = SoilFertilityManager })
for _, h in ipairs({ "onToggleHUDInput", "onCycleMapLayerInput", "onOpenSettingsInput", "onHUDDragInput", "onMinimapZoomInput",
    "onScoutInput", "onTreatmentInput", "onHandfulInput", "onSprayerRateUpInput", "onSprayerRateDownInput",
    "onToggleAutoInput", "onVariableRateInput" }) do
    sfm[h] = function() hits[h] = (hits[h] or 0) + 1 end
end
g_SoilFertilityManager = sfm
-- The rate keys register only while the player's vehicle is or tows a fertilizer applicator
-- (SoilFertilityManager.rateKeysPresent). This bar counts the full cab set, so the player sits in a sprayer.
-- The applicator rule itself has its own bar: SF-rate_keys_applicator_only_test.lua.
local sprayerVehicle = { id = 1, spec_sprayer = {} }
g_localPlayer = { isOwner = true, getIsInVehicle = function() return true end, getCurrentVehicle = function() return sprayerVehicle end }

-- GROUP A: install + activate
sfm:installContextInput(mission)
record = SoilContextInput.record(SoilFertilityManager, "_f201Input")
local wPlayer, wVehicle = PlayerInputComponent.registerActionEvents, InputBinding.endActionEventsModification
T.ok("F201 SF A1 PLAYER wrapper installed", wPlayer ~= nativePlayer)
T.ok("F201 SF A2 VEHICLE wrapper installed", wVehicle ~= nativeVehicle)
T.eq("F201 SF A3 owner bound on the class-table record", record.owner, sfm)
-- SINGLE SUBSCRIBER: the mod installs NONE of its own. a4c97d8a removed the listener this
-- module used to install and it is deliberately not revived, so installContextInput must
-- leave the native subscriber standing alone.
T.eq("F201 SF A3a the mod installs no binding-change subscriber of its own", #(g_messageCenter.subscribers[MessageType.INPUT_BINDINGS_CHANGED] or {}), 1)
-- SoilSettingsUI owns the mod's ONE subscriber and its callback calls the production handler.
-- This stands in for that callback, with the same accessor and the same binding argument the
-- real one passes, so this bar stays on the handler's behaviour. The REAL subscription is
-- driven through the real SoilSettingsUI frame in RSF-F201-stale_binding_recovery_test.lua,
-- which asserts production adds exactly one subscriber and no more.
local uiSubscriber = {}
g_messageCenter:subscribe(MessageType.INPUT_BINDINGS_CHANGED, function()
    SoilContextInput.onBindingsChanged(
        SoilContextInput.record(SoilFertilityManager, "_f201Input"), g_inputBinding)
end, uiSubscriber)
T.eq("F201 SF A3b the one UI subscriber sits beside the native one", #(g_messageCenter.subscribers[MessageType.INPUT_BINDINGS_CHANGED] or {}), 2)
sfm:installContextInput(mission)
T.eq("F201 SF A4 second install stacks nothing", PlayerInputComponent.registerActionEvents, wPlayer)

-- GROUP B: full PLAYER set (standalone: 8), full VEHICLE set (9), distinct ids
wPlayer({ player = { isOwner = true } })
T.eq("F201 SF B1 predecessor called", nativeCalls, 1)
T.eq("F201 SF B2 eight on-foot actions", b:totalIn("PLAYER"), 8)
local pid = sfm.toggleHUDEventId
T.ok("F201 SF B3 on-foot toggle handle", pid ~= nil)
T.eq("F201 SF B4 on-foot settings row hidden", b.events[sfm.settingsPanelEventId].displayIsVisible, false)
b:beginActionEventsModification("VEHICLE"); b:endActionEventsModification()
T.eq("F201 SF B5 nine cab actions", b:totalIn("VEHICLE"), 9)
T.ok("F201 SF B6 cab toggle handle differs from on-foot", sfm.vehicleHUDEventId ~= nil and sfm.vehicleHUDEventId ~= pid)
T.eq("F201 SF B7 cab rate row on the F1 strip", b.events[sfm.rateUpEventId].displayIsVisible, true)
T.eq("F201 SF B8 cab rate row high priority", b.events[sfm.rateUpEventId].priority, GS_PRIO_HIGH)
T.eq("F201 SF B9 cab zoom row hidden", b.events[sfm.vehicleMinimapZoomEventId].displayIsVisible, false)
T.ok("F201 SF B10 PLAYER survives the cab pass (no purge, no rebuild)", b.events[pid] ~= nil and sfm.toggleHUDEventId == pid)
T.ok("F201 SF B11 the predecessor ran while our own injection was in flight", predecessorSawInFlight >= 1)

-- GROUP C: complete set opens no bracket, either door
local begun, attempts, ends = b.begun, b.attempts, predecessorEnds
b:beginActionEventsModification("VEHICLE"); b:endActionEventsModification()
T.eq("F201 SF C1 complete cab set: only the engine bracket", b.begun, begun + 1)
T.eq("F201 SF C2 only the engine close reached the predecessor", predecessorEnds, ends + 1)
wPlayer({ player = { isOwner = true } })
sfm:registerPlayerContextInputEvents(b)
T.eq("F201 SF C3 complete on-foot set: no registration from either door", b.attempts, attempts)

-- GROUP D: lost id recovered from the live event, not re-registered
sfm.scoutEventId = nil
sfm:update(0)  -- admission reset (the rest of update is nil-guarded on this minimal instance)
sfm:registerPlayerContextInputEvents(b)
T.ok("F201 SF D1 scout id recovered", sfm.scoutEventId ~= nil)
T.eq("F201 SF D2 without a registration", b.attempts, attempts)

-- GROUP E: a registration throw: close attempted, flag released, error propagated
b:deleteContext("VEHICLE")
sfm:update(0)
b.throwOnRegister = true
local ok, err = pcall(function() b:beginActionEventsModification("VEHICLE"); b:endActionEventsModification() end)
b.throwOnRegister = false
T.ok("F201 SF E1 the throw propagates", not ok and tostring(err):find("synthetic") ~= nil)
T.eq("F201 SF E2 brackets balanced after the throw", b.begun, b.ended)
T.eq("F201 SF E3 in-flight released", record.inFlight, false)
sfm:update(0)
b:beginActionEventsModification("VEHICLE"); b:endActionEventsModification()
T.eq("F201 SF E4 next interval registers the cab set", b:totalIn("VEHICLE"), 9)

-- GROUP F: MasterHUD present retires the gated rows only
g_masterHUD = {}
sfm:update(0)
sfm:registerPlayerContextInputEvents(b)
T.eq("F201 SF F1 on-foot toggle and drag retired", b:totalIn("PLAYER"), 6)
T.eq("F201 SF F2 toggle handle cleared", sfm.toggleHUDEventId, nil)
T.ok("F201 SF F3 scout kept", b.events[sfm.scoutEventId] ~= nil)
g_masterHUD = nil

-- GROUP G: a temporary unavailable registration result is retried when the
-- engine publishes changed bindings. The model does not claim a native cause
-- for the refusal. This also clears an earlier same-frame refusal memo if
-- PlayerInputComponent's subscriber ran first.
local scoutId = sfm.scoutEventId
b:beginActionEventsModification("PLAYER")
b:removeActionEvent(scoutId)
b:endActionEventsModification()
sfm.scoutEventId = nil
local nativeRegister = b.registerActionEvent
local registrationAvailable = false
b.registerActionEvent = function(self, actionName, ...)
    if actionName == "SF_SCOUT" and not registrationAvailable then
        self.attempts = self.attempts + 1
        self.refused = self.refused + 1
        return false, nil
    end
    return nativeRegister(self, actionName, ...)
end
SoilContextInput.resetAdmission(record)
sfm:registerPlayerContextInputEvents(b)
T.eq("F201 SF G1 unavailable Scout registration stays absent", b:count("PLAYER", "SF_SCOUT"), 0)
T.eq("F201 SF G2 unavailable Scout registration leaves Treatment present", b:count("PLAYER", "SF_TREATMENT"), 1)
-- Model an input-binding change before the engine's INPUT_BINDINGS_CHANGED
-- notification. This fixture does not identify which action, if any, owned the chord.
registrationAvailable = true
g_messageCenter:publish(MessageType.INPUT_BINDINGS_CHANGED, {})
T.eq("F201 SF G3 changed bindings readmit the missing Scout event", b:count("PLAYER", "SF_SCOUT"), 1)
T.ok("F201 SF G4 readmitted Scout handle is current", sfm.scoutEventId ~= nil and b.events[sfm.scoutEventId] ~= nil)
T.eq("F201 SF G5 Treatment remains single after Scout recovery", b:count("PLAYER", "SF_TREATMENT"), 1)
local scoutEvent = b:first("PLAYER", "SF_SCOUT")
if scoutEvent ~= nil then scoutEvent.callback(scoutEvent.targetObject, scoutEvent.actionName, 1) end
T.eq("F201 SF G6 Scout callback reaches live manager", hits.onScoutInput, 1)
local treatmentEvent = b:first("PLAYER", "SF_TREATMENT")
treatmentEvent.callback(treatmentEvent.targetObject, treatmentEvent.actionName, 1)
T.eq("F201 SF G7 Treatment callback remains live", hits.onTreatmentInput, 1)

-- GROUP G2: also cover Soil's listener running before PlayerInputComponent's
-- native subscriber. Soil recovers Scout; the later native rebuild must not duplicate it.
local currentScout = b:first("PLAYER", "SF_SCOUT")
if currentScout ~= nil then
    b:beginActionEventsModification("PLAYER")
    b:removeActionEvent(currentScout.id)
    b:endActionEventsModification()
end
sfm.scoutEventId = nil
registrationAvailable = false
SoilContextInput.resetAdmission(record)
sfm:registerPlayerContextInputEvents(b)
T.eq("F201 SF G2a unavailable Scout remains absent before retry", b:count("PLAYER", "SF_SCOUT"), 0)
registrationAvailable = true
local listeners = g_messageCenter.subscribers[MessageType.INPUT_BINDINGS_CHANGED]
T.eq("F201 SF G2b the native and the one UI subscriber are present", #listeners, 2)
listeners[1], listeners[2] = listeners[2], listeners[1]
local reverseOrderAttempts = b.attempts
g_messageCenter:publish(MessageType.INPUT_BINDINGS_CHANGED, {})
T.eq("F201 SF G2c Soil-first delivery restores Scout", b:count("PLAYER", "SF_SCOUT"), 1)
T.ok("F201 SF G2d native rebuild does not duplicate Scout",
    b.attempts == reverseOrderAttempts + 1 and b:count("PLAYER", "SF_SCOUT") == 1)
T.eq("F201 SF G2e Treatment remains single after reverse-order recovery",
    b:count("PLAYER", "SF_TREATMENT"), 1)

-- GROUP H: keys reach the owner; retire makes targets inert and restores nothing
local ev = b:first("VEHICLE", "SF_RATE_UP")
ev.callback(ev.targetObject, ev.actionName, 1)
T.eq("F201 SF H1 cab key reaches the owner", hits.onSprayerRateUpInput, 1)
SoilContextInput.retire(record)
ev.callback(ev.targetObject, ev.actionName, 1)
T.eq("F201 SF H2 retired target forwards nothing", hits.onSprayerRateUpInput, 1)
-- retire() has no subscription of its own to release here, so the count is untouched. What
-- has to hold instead is H4: a publish after retire cannot bring Scout back, which the
-- handler's own canRegister guard enforces rather than an unsubscribe.
T.eq("F201 SF H3 retire releases no subscription, having installed none", #(g_messageCenter.subscribers[MessageType.INPUT_BINDINGS_CHANGED] or {}), 2)
local scoutCount = b:count("PLAYER", "SF_SCOUT")
g_messageCenter:publish(MessageType.INPUT_BINDINGS_CHANGED, {})
T.eq("F201 SF H4 retired listener cannot recreate Scout", b:count("PLAYER", "SF_SCOUT"), scoutCount)
T.eq("F201 SF H5 PLAYER wrapper not restored", PlayerInputComponent.registerActionEvents, wPlayer)
T.eq("F201 SF H6 VEHICLE wrapper not restored", InputBinding.endActionEventsModification, wVehicle)

-- GROUP I: the native #1302 collision trace showed a saved Controls change
-- without a live active-binding rebuild. This model covers Soil's real retry
-- path and the fresh-binding restart boundary; the native cause and outcome
-- are evidenced separately by the 2026-12-16 f85e3c62 PC trace.
local savedControlCenterConflict = true
local activeControlCenterConflict = true
local collisionBinding = F201Model.newBinding()
InputBinding, g_inputBinding = collisionBinding, collisionBinding
b = collisionBinding
local collisionNativeRegister = collisionBinding.registerActionEvent
collisionBinding.registerActionEvent = function(self, actionName, ...)
    if actionName == "SF_SCOUT" and activeControlCenterConflict then
        self.attempts = self.attempts + 1
        self.refused = self.refused + 1
        return false, nil
    end
    return collisionNativeRegister(self, actionName, ...)
end
mission = { getIsClient = function() return true end, getIsServer = function() return true end }
g_currentMission = mission
sfm.mission = mission
sfm:installContextInput(mission)
PlayerInputComponent.registerActionEvents(nativeInputComponent)
T.eq("F201 SF I1 competing active action refuses Scout", b:count("PLAYER", "SF_SCOUT"), 0)

-- Controls deletion updates the saved image, but the current native action
-- still owns the chord. INPUT_BINDINGS_CHANGED asks Soil to retry; it does not
-- itself rebuild that active native binding list.
savedControlCenterConflict = false
g_messageCenter:publish(MessageType.INPUT_BINDINGS_CHANGED, {})
T.eq("F201 SF I2 saved Control Center binding is cleared", savedControlCenterConflict, false)
T.eq("F201 SF I3 active Control Center owner remains until cold reload", activeControlCenterConflict, true)
T.eq("F201 SF I4 same-session retry stays refused under active conflict", b:count("PLAYER", "SF_SCOUT"), 0)

-- A new game process builds a fresh binding table from the saved Controls
-- image. Model that boundary by retiring the old listener and giving the same
-- production owner a new native binding/mission before normal registration.
SoilContextInput.retire(record)
activeControlCenterConflict = savedControlCenterConflict
local coldBinding = F201Model.newBinding()
InputBinding, g_inputBinding = coldBinding, coldBinding
b = coldBinding
mission = { getIsClient = function() return true end, getIsServer = function() return true end }
g_currentMission = mission
sfm.mission = mission
sfm:installContextInput(mission)
PlayerInputComponent.registerActionEvents(nativeInputComponent)
T.eq("F201 SF I5 cold binding rebuild restores one Scout event", b:count("PLAYER", "SF_SCOUT"), 1)
local coldScout = b:first("PLAYER", "SF_SCOUT")
if coldScout ~= nil then coldScout.callback(coldScout.targetObject, coldScout.actionName, 1) end
T.eq("F201 SF I6 cold-registered Scout reaches the live manager", hits.onScoutInput, 2)
