--!load: tools/test/lua/f201_model_controls.lua, src/config/SettingsSchema.lua, src/utils/SoilContextInput.lua, src/settings/SoilSettingsUI.lua, src/SoilFertilityManager.lua
-- A key change can be committed before Soil's settings page has opened in a mission:
-- SettingsHub's own keybind dialog opens on foot and in a vehicle, and commits
-- without that page. On foot the player component hears the change and re-registers,
-- so Scout is retried. In a vehicle that component is not listening, the vehicle
-- registers the VEHICLE context only, and leaving re-registers nothing, so a Scout
-- key refused at load stayed dead on foot after its clash had been cleared.
-- Drives the real manager door, update and delete, the real SoilSettingsUI and the
-- real SoilContextInput over the modeled binding editor.

local C = F201Controls
local HUB, SCOUT, LIGHTS = "RF_OPEN_CONTROL_CENTER", "SF_SCOUT", "TOGGLE_LIGHTS_FPS"
local CHORD, FREE = "KEY_rshift KEY_k", "KEY_rshift KEY_a"

UIHelper = {
    createSectionHeader = function(layout, text)
        layout.header = { text = text, setText = function(self, t) self.text = t end }
        return layout.header
    end,
    createBinaryOption = function() return {} end,
}
SoilUtils = { isPlayerAdmin = function() return true end }
local hintChord = "O"
SoilLiveHint = { chord = function() return hintChord end }

--- Loads a mission up to gameplay. `keys`: action -> { saved chords, default chords }.
--- The other actions register before Soil's, as a refusal needs.
local function startMission(keys, noHub)
    local hubKeys, scoutKeys = keys[HUB] or { { FREE } }, keys[SCOUT] or { { CHORD } }
    local actions = {
        ENTER = { { "ONFOOT" }, { "KEY_e" } },
        [LIGHTS] = { { "ONFOOT" }, keys[LIGHTS] or { "KEY_f" } },
        [SCOUT] = { { "ONFOOT" }, scoutKeys[1], scoutKeys[2] or { CHORD } },
        SF_TREATMENT = { { "ONFOOT" }, { "KEY_rshift KEY_t" } },
    }
    if not noHub then actions[HUB] = { { "ONFOOT", "VEHICLE" }, hubKeys[1], hubKeys[2] or { FREE } } end
    local ib = C.install(actions)
    local s = { scouts = 0, hubs = 0, vehicle = C.newVehicle(), player = C.newPlayer() }
    g_localPlayer = s.player
    g_currentMission = { getIsClient = function() return true end, getIsServer = function() return true end }

    local function registerOther(contextName, actionName, fn)
        ib:beginActionEventsModification(contextName)
        ib:registerActionEvent(actionName, { contextName }, fn, false, true, false, true)
        ib:endActionEventsModification()
    end
    local function hub() s.hubs = s.hubs + 1 end

    s.settingsUI = SoilSettingsUI.new({ enabled = false })
    s.manager = setmetatable({ mission = g_currentMission, settingsUI = s.settingsUI,
        settings = { enabled = false, load = function() end }, soilSystem = { delete = function() end },
        soilHUD = { saveLayout = function() end, delete = function() end } }, { __index = SoilFertilityManager })
    s.manager.onScoutInput = function() s.scouts = s.scouts + 1 end
    s.manager.onTreatmentInput = function() end
    g_SoilFertilityManager = s.manager
    s.manager:installContextInput(g_currentMission)

    registerOther("PLAYER", LIGHTS, function() end)
    if not noHub then registerOther("PLAYER", HUB, hub) end
    s.player:load()
    s.player:show()
    s.manager:onMissionStarted()

    function s.run()
        s.manager:update(16)
        if s.player.vehicle ~= nil and s.vehicle.actionEventUpdateRequested then
            s.vehicle:registerActionEvents()
        end
    end
    function s.enter()
        s.player:enter(s.vehicle)
        if not noHub then registerOther("VEHICLE", HUB, hub) end
        s.run()
    end
    function s.leave() s.player:leave() s.run() end
    function s.openPage()
        s.frame = s.frame or { gameSettingsLayout = { invalidateLayout = function() end } }
        InGameMenuSettingsFrame.onFrameOpen(s.frame)
    end
    function s.change(fn) s.run() C.inDialog(function() fn() s.run() end) s.run() end
    function s.unload() FSBaseMission.delete() s.manager:delete() s.player:hide() end
    function s.count() return #C.events("PLAYER", SCOUT) end
    function s.rows() return (select(2, C.listener(s.settingsUI))) end
    function s.press() s.scouts, s.hubs = 0, 0 C.chord(CHORD) return s.scouts, s.hubs end

    -- Past the two-second post-load retry, so nothing but the change can recover it.
    s.manager:update(2500)
    s.run()
    T.eq("the post-load retry is spent", s.manager._pendingInputReassert, nil)
    return s
end

local function checkOneScout(label, s)
    T.eq(label .. ": one Scout event on foot", s.count(), 1)
    T.eq(label .. ": the event is active", s.count() == 1 and C.events("PLAYER", SCOUT)[1].isActive, true)
    T.eq(label .. ": the chord opens Scout once", (s.press()), 1)
end

-- == 1. THE CHANGE COMES BEFORE ANY SETTINGS PAGE ==
local CLASH = { [HUB] = { { CHORD } } }
local SUITE = { SCOUT, "SF_TREATMENT", HUB }
local ownKey = { [LIGHTS] = { "KEY_semicolon" }, [SCOUT] = { { "KEY_semicolon" } } }
local changes = {
    { "hub key replaced", CLASH, function() C.hubRebind(HUB, FREE) end },
    { "Scout's own key replaced", ownKey, function() C.hubRebind(SCOUT, CHORD) end },
    { "Reset Keys", CLASH, function() C.hubReset(SUITE) end },
    -- Not shipped by the suite today: an on-foot action with no default key. A reset
    -- deletes its key, refills nothing and leaves its active list stale.
    { "Reset Keys with no default", { [HUB] = { { CHORD }, {} } }, function() C.hubReset(SUITE) end },
}
for _, row in ipairs(changes) do
    for _, inVehicle in ipairs({ false, true }) do
        local label = row[1] .. (inVehicle and ", in a vehicle then out" or ", on foot")
        local s = startMission(row[2])
        T.eq(label .. ": refused at load", s.count(), 0)
        if inVehicle then s.enter() end
        s.change(row[3])
        if inVehicle then s.leave() end
        checkOneScout(label, s)
        s.unload()
    end
end

-- == 2. A CLASH THAT IS STILL THERE STAYS REFUSED ==
for _, inVehicle in ipairs({ false, true }) do
    local label = "clash on a second key" .. (inVehicle and ", in a vehicle then out" or ", on foot")
    local s = startMission({ [HUB] = { { FREE, CHORD } } })
    if inVehicle then s.enter() end
    -- The hub can only replace the first key, so the clashing second one remains.
    s.change(function() C.hubRebind(HUB, "KEY_rshift KEY_b") end)
    if inVehicle then s.leave() end
    T.eq(label .. ": still refused", s.count(), 0)
    local scouts, hubs = s.press()
    T.eq(label .. ": the chord never opens Scout", scouts, 0)
    T.eq(label .. ": the hub keeps its key", hubs, 1)
    local before = g_inputBinding.attempts[SCOUT]
    for _ = 1, 50 do s.run() end
    T.eq(label .. ": no polling, fifty updates add no attempt", g_inputBinding.attempts[SCOUT], before)
    s.unload()
end

-- == 3. THE CONTROLS PAGE, BOTH LISTENER ORDERS ==
for _, soilFirst in ipairs({ false, true }) do
    local label = soilFirst and "Controls, Soil hears it first" or "Controls, the player hears it first"
    local s = startMission({ [HUB] = { { FREE, CHORD } } })
    s.openPage()
    -- Leaving a vehicle subscribes the player again, at the end of the list.
    if soilFirst then s.enter() s.leave() end
    local soil, player = C.listener(s.settingsUI), C.listener(s.player.inputComponent)
    T.eq(label .. ": the order is the one named", soil < player, soilFirst)
    s.change(function() C.controlsClear(HUB, 2) end)
    checkOneScout(label, s)
    s.unload()
end

-- == 4. ONE SUBSCRIBER, ONE EVENT, ONE DISPATCH, FOR THE WHOLE MISSION ==
do
    local first = startMission(CLASH)
    T.eq("Soil listens before its page has opened", first.rows(), 1)
    first.enter()
    first.change(function() C.hubRebind(HUB, FREE) end)
    first.leave()
    first.openPage()
    T.eq("opening the page replaces the subscriber, it does not add one", first.rows(), 1)
    first.openPage()
    T.eq("opening it again changes nothing", first.rows(), 1)
    hintChord = "P"
    first.change(function() C.hubRebind(HUB, "KEY_rshift KEY_b") end)
    T.ok("the page header follows the change",
        first.frame.gameSettingsLayout.header.text:find("(P for full settings)", 1, true) ~= nil)
    for _ = 1, 3 do first.enter() first.leave() end
    first.change(function() C.hubRebind(HUB, FREE) end)
    checkOneScout("after the page, re-entry and more changes", first)
    T.eq("still one subscriber", first.rows(), 1)

    first.unload()
    T.eq("unload removes it", first.rows(), 0)
    g_inputBinding:commitBindingChanges()
    T.eq("an unloaded mission's Scout key does nothing", (first.press()), 0)

    -- The message centre outlives the mission; the next one starts clean on it.
    local second = startMission(CLASH)
    T.eq("second mission: Soil listens once", second.rows(), 1)
    T.eq("second mission: the first one's listener is gone", first.rows(), 0)
    second.enter()
    second.change(function() C.hubRebind(HUB, FREE) end)
    second.leave()
    checkOneScout("second mission", second)
    T.eq("second mission: the first one's Scout stays silent", first.scouts, 0)
    second.unload()
end

-- == 5. WITHOUT SETTINGSHUB, AND WITHOUT A SETTINGS UI ==
do
    local s = startMission({ [LIGHTS] = { "KEY_f", CHORD } }, true)
    T.eq("standalone: refused at load", s.count(), 0)
    s.openPage()
    s.change(function() C.controlsClear(LIGHTS, 2) end)
    checkOneScout("standalone", s)
    s.enter()
    s.leave()
    checkOneScout("standalone after a vehicle", s)
    s.unload()

    s = startMission({}, true)
    checkOneScout("standalone with no clash", s)
    -- A dedicated server builds no settings UI.
    s.manager.settingsUI = nil
    local ok, err = pcall(s.manager.onMissionStarted, s.manager)
    T.ok("a manager without a settings UI still starts (" .. tostring(err) .. ")", ok)
    s.unload()
end

T.summary()
