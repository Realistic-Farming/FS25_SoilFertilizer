-- 2026-08-22 (Wizard): with MasterHUD installed this mod's own HUD hide/move keys must not
-- merely be inert, they must not REGISTER at all - that is what removes their rows from the
-- F1 legend and the Controls list. Probed on TaxMod first: skipping registration does remove
-- the row, so the pattern is used suite-wide. Only HUD hide/move actions are gated; every
-- other action this mod registers is untouched.
local function __rfMhOwnsHudKeys()
    return ((g_currentMission ~= nil and g_currentMission.masterHUD) or g_masterHUD) ~= nil
end

-- =========================================================
-- FS25 Realistic Soil & Fertilizer (FarmlandManager version)
-- =========================================================
-- Author: TisonK
-- =========================================================
-- COPYRIGHT NOTICE: All rights reserved.
-- =========================================================
---@class SoilFertilityManager
SoilFertilityManager = SoilFertilityManager or {}
local SoilFertilityManager_mt = Class(SoilFertilityManager)

-- =========================================================
-- RSF-F201: context-qualified input registration
-- =========================================================
-- WHY. The engine keys an action event by action name, target object and
-- trigger shape only (InputEvent:makeId), so registering the same action with
-- the same `self` target in PLAYER and VEHICLE produced ONE identifier and one
-- global slot. Vehicle entry recreates the VEHICLE context and that wipe took the
-- PLAYER handle with it: the key still fired but the mod's handle went dark
-- (no F1 row, no setter). The old workaround purged both PLAYER and VEHICLE ids
-- on every cab close and rebuilt PLAYER inside the vehicle hook; it is removed.
--
-- HOW. Each context registers through its own private forwarding target.
-- Membership is asked of the wrap's own context by walking the native lists and
-- matching action, owned target, callback and trigger shape; a complete set means
-- no begin/end at all. Missing InputActions (older modDesc) are deliberately
-- absent, not failures. The wrapper record lives on this class table and the
-- captured predecessors are never restored per mission.

-- BUILD 21:38: put an event on the in-cab F1 strip. The engine lists an action
-- only when it is active, has a binding, and has its text visible. modDesc supplies
-- the bindings; this supplies the last two. GS_PRIO_HIGH is not decoration: the
-- strip's normal tier is a handful of slots and the cab set is cut without it.
local function sfShowOnCabStrip(binding, id)
    if binding == nil or id == nil then
        return
    end
    if type(binding.setActionEventTextVisibility) == "function" then
        binding:setActionEventTextVisibility(id, true)
    end
    if GS_PRIO_HIGH ~= nil and type(binding.setActionEventTextPriority) == "function" then
        binding:setActionEventTextPriority(id, GS_PRIO_HIGH)
    end
end
local function sfHideRow(binding, id) binding:setActionEventTextVisibility(id, false) end
local function sfOwnsHudKeys() return not __rfMhOwnsHudKeys() end
local function sfHasOverlay(owner) return owner.soilMapOverlay ~= nil end
local function sfHasSettingsPanel(owner) return owner.settingsPanel ~= nil end
local function sfHasHudAndOwnsKeys(owner) return owner.soilHUD ~= nil and not __rfMhOwnsHudKeys() end
-- The rate keys act on a fertilizer applicator, so they register only while the player's
-- vehicle is or tows one. Rate up, rate down and auto rate use the rate panel's test; the
-- variable rate key uses the lookup of its own handler (a sprayer on the vehicle or one joint
-- down), so its row shows only where pressing it does something. The engine lists an action
-- in the key help only while it is registered, active, bound and text-visible
-- (InputBinding:storeDisplayActionEvents, InputBinding.lua:638), so an unregistered key has
-- no row. This set is checked again at each end of a VEHICLE context modification. Entry and
-- detach always start one; an attach starts one only through a selection change or a lower
-- action, so _updateRateKeyPresence asks for one when the answer changes.
-- A class field, not a file local: the offline test bench joins this file with others into
-- one chunk, and that chunk is at Lua's limit of 200 locals.
-- Each keeps on the manager the answer the last rebuild registered, for _updateRateKeyPresence.
function SoilFertilityManager.rateKeysPresent(owner)
    local yes = SoilFertilityManager.hasPlayerApplicator()
    if type(owner) == "table" then
        owner._rateKeysRegistered = yes
        owner._rateKeyAsked = nil  -- a rebuild ran: an earlier request is answered
    end
    return yes
end
function SoilFertilityManager.variableRateKeyPresent(owner)
    local yes = SoilFertilityManager.hasSensorVehicle()
    if type(owner) == "table" then
        owner._vrKeyRegistered = yes
        owner._rateKeyAsked = nil  -- a rebuild ran: an earlier request is answered
    end
    return yes
end

local function sfSpec(action, handler, idField, present, after)
    return { action = action, handler = handler, idField = idField, present = present, after = after,
             up = false, down = true, always = false, startActive = true }
end

-- On-foot set. The gated HUD hide/move rows do not register while MasterHUD owns them.
local SF_PLAYER_SPECS = {
    sfSpec("SF_TOGGLE_HUD",      "onToggleHUDInput",     "toggleHUDEventId",     sfOwnsHudKeys,       nil),
    sfSpec("SF_CYCLE_MAP_LAYER", "onCycleMapLayerInput", "cycleMapLayerEventId", sfHasOverlay,        sfHideRow),
    sfSpec("SF_OPEN_SETTINGS",   "onOpenSettingsInput",  "settingsPanelEventId", sfHasSettingsPanel,  sfHideRow),
    sfSpec("SF_HUD_DRAG",        "onHUDDragInput",       "hudDragEventId",       sfHasHudAndOwnsKeys, sfHideRow),
    sfSpec("SF_MINIMAP_ZOOM",    "onMinimapZoomInput",   "minimapZoomEventId",   sfHasOverlay,        sfHideRow),
    sfSpec("SF_SCOUT",           "onScoutInput",         "scoutEventId",         nil,                 sfHideRow),
    sfSpec("SF_TREATMENT",       "onTreatmentInput",     "treatmentEventId",     nil,                 sfHideRow),
    sfSpec("SF_HANDFUL",         "onHandfulInput",       "handfulEventId",       nil,                 sfHideRow),
}

-- Cab set. Same actions as before F201; the rate keys register only with an applicator.
local SF_VEHICLE_SPECS = {
    sfSpec("SF_TOGGLE_HUD",      "onToggleHUDInput",       "vehicleHUDEventId",           sfOwnsHudKeys,       sfShowOnCabStrip),
    sfSpec("SF_RATE_UP",         "onSprayerRateUpInput",   "rateUpEventId",               SoilFertilityManager.rateKeysPresent, sfShowOnCabStrip),
    sfSpec("SF_RATE_DOWN",       "onSprayerRateDownInput", "rateDownEventId",             SoilFertilityManager.rateKeysPresent, sfShowOnCabStrip),
    sfSpec("SF_TOGGLE_AUTO",     "onToggleAutoInput",      "toggleAutoEventId",           SoilFertilityManager.rateKeysPresent, sfShowOnCabStrip),
    sfSpec("SF_VARIABLE_RATE",   "onVariableRateInput",    "variableRateEventId",         SoilFertilityManager.variableRateKeyPresent, sfShowOnCabStrip),
    sfSpec("SF_OPEN_SETTINGS",   "onOpenSettingsInput",    "vehicleSettingsPanelEventId", sfHasSettingsPanel,  sfShowOnCabStrip),
    sfSpec("SF_HUD_DRAG",        "onHUDDragInput",         "vehicleHudDragEventId",       sfHasHudAndOwnsKeys, sfShowOnCabStrip),
    sfSpec("SF_MINIMAP_ZOOM",    "onMinimapZoomInput",     "vehicleMinimapZoomEventId",   sfHasOverlay,        sfHideRow),
    sfSpec("SF_CYCLE_MAP_LAYER", "onCycleMapLayerInput",   "vehicleCycleMapLayerEventId", sfHasOverlay,        sfShowOnCabStrip),
}

--- Installs the PLAYER and VEHICLE wrappers once per loaded script environment
--- and binds this manager as the input owner of `mission` with fresh per-context
--- forwarding targets. A second manager in the same session (mission reload)
--- only rebinds; the wrappers and their captured predecessors stay put.
function SoilFertilityManager:installContextInput(mission)
    -- Install once per loaded script environment; the helper latches on its
    -- captured predecessors, so a second manager only rebinds below.
    local record = SoilContextInput.record(SoilFertilityManager, "_f201Input")
    if record.playerOriginal == nil and SoilContextInput.installPlayerWrapper(record, SF_PLAYER_SPECS) then
        SoilLogger.info("PlayerInputComponent hook installed (PLAYER context, F201)")
    end
    if record.vehicleOriginal == nil and SoilContextInput.installVehicleWrapper(record, SF_VEHICLE_SPECS) then
        SoilLogger.info("InputBinding.endActionEventsModification hooked for VEHICLE context keys (F201)")
    end
    if PlayerInputComponent == nil or Vehicle == nil then return end
    SoilContextInput.activate(record, self, mission or self.mission or g_currentMission, {
        [PlayerInputComponent.INPUT_CONTEXT_NAME] = SF_PLAYER_SPECS,
        [Vehicle.INPUT_CONTEXT_NAME]              = SF_VEHICLE_SPECS,
    })
end



--- Create new SoilFertilityManager instance
---@param mission table The mission object
---@param modDirectory string Path to mod directory
---@param modName string Name of the mod
---@param disableGUI boolean Whether to disable GUI elements
---@return SoilFertilityManager
function SoilFertilityManager.new(mission, modDirectory, modName, disableGUI)
    local self = setmetatable({}, SoilFertilityManager_mt)

    self.mission = mission
    self.modDirectory = modDirectory
    self.modName = modName
    self.disableGUI = disableGUI or false
    self.lastSeenVersion = ""

    -- PF detector (holds detection state; initialize() runs in the deferred init phase)
    self.pfBridge = PrecisionFarmingBridge and PrecisionFarmingBridge:new() or nil
    self.hasPrecisionFarming = false

    -- Settings
    if not Settings then
        SoilLogger.error("CRITICAL: Settings not loaded - check source order in main.lua")
        return nil
    end
    if not SettingsManager then
        SoilLogger.error("CRITICAL: SettingsManager not loaded - check source order in main.lua")
        return nil
    end
    self.settingsManager = SettingsManager.new()
    self.settings = Settings.new(self.settingsManager)

    -- Soil system
    if not SoilFertilitySystem then
        SoilLogger.error("CRITICAL: SoilFertilitySystem not loaded - mod cannot initialize")
        if g_gui then
            InfoDialog.show("Soil & Fertilizer Mod failed to load.\n\nCritical module 'SoilFertilitySystem' is missing.\n\nPlease reinstall the mod or check for conflicts with other mods.", nil, nil)
        end
        return nil
    end
    self.soilSystem = SoilFertilitySystem.new(self.settings)

    -- SF-18 establishment failure (the keystone): driven by the sowing chain
    -- and the daily pass; consumes SCS positional moisture (absent = inert).
    self.establishment = EstablishmentFailure and EstablishmentFailure.new(self) or nil

    -- SF-52 v1 the viability mask: reads the soil's own data per period and
    -- publishes getCellGrowthInfo / getFieldGrowthSummary, the contract SF-53,
    -- SF-54 and SCS-020 all bind to. No engine write in v1 (that is v2, held).
    self.viability = ViabilityMask and ViabilityMask.new(self) or nil
    -- The published surface for the getters lives on this manager, not on the
    -- `viability` field: see getCellGrowthInfo / getFieldGrowthSummary below.

    -- SF-53 GROWTH CREDIT: the reward half of the SF-2M pair. A daily
    -- bookkeeper counts days of excellence; the period hand advances credit
    -- cells one step at the drained FINISHED_GROWTH_PERIOD delivery, bucketed
    -- on the engine's own fruit plane. Inert while the mask is
    -- disabled.
    self.growthCredit = GrowthCredit and GrowthCredit.new(self) or nil
    -- [SF-53 One Ground] The single family growth dispatch. The manager owns the
    -- one START/FINISHED message pair and routes to each conformed member, so a
    -- member never subscribes independently (brief 3.6 / 9). All three members
    -- (GrowthCredit, GrowthBlock, ZoneYield) route here.
    self._growthDispatchSubscribed = false

    -- SF-78 GROWTH BLOCK: the hold half of the SF-2M pair. Capture at
    -- START_GROWTH_PERIOD, restore at the drained FINISHED delivery through
    -- the family write machine; blocked cells fall behind the field. Inert
    -- while the mask is disabled.
    self.growthBlock = GrowthBlock and GrowthBlock.new(self) or nil

    -- SF-14 ZONE YIELD: the payout half of the SF-2M family. Per-cell
    -- yieldEfficiency capture at growth time (riding the family's shared
    -- read) and the area-weighted harvest read that supersedes the SF-16
    -- scalar freeze on the spatial path. Inert while the mask
    -- is disabled.
    self.zoneYield = ZoneYield and ZoneYield.new(self) or nil

    -- SF-77 TOPOGRAPHY CACHE: the load-time terrain grid (height, slope, sink,
    -- distance-to-water). Built once at activation, invalidated on terrain
    -- edits, consumed by SF-76 (field genesis) and SCS-042 (runoff). Neutral
    -- until a consumer wires in.
    self.topography = TopographyCache and TopographyCache.new(self) or nil

    -- Organic certification: per-field state layer over the soil substrate.
    self.organic = OrganicCertification and OrganicCertification.new(self.soilSystem) or nil

    -- Sprayer rate manager (always active - not GUI-dependent)
    self.sprayerRateManager = SprayerRateManager.new()
    self._autoRateTimer = 0  -- throttle timer for auto-rate updates

    -- Smart Sensor manager (always active - tracks per-vehicle sensor states)
    self.sensorManager = SoilSensorManager and SoilSensorManager.new() or nil

    -- GUI initialization (client only)
    -- Hooks are installed at file-load time in SoilSettingsUI.lua (runs once).
    -- We just create the instance here; the hooks reference g_SoilFertilityManager.settingsUI.
    local shouldInitGUI = not self.disableGUI and mission:getIsClient() and g_gui and not g_safeMode
    if shouldInitGUI then
        SoilLogger.info("Initializing GUI elements...")
        self.settingsUI = SoilSettingsUI.new(self.settings)
    else
        SoilLogger.info("GUI initialization skipped (Server/Console mode)")
        self.settingsUI = nil
    end

    -- Console commands
    self.settingsGUI = SoilSettingsGUI.new()
    self.settingsGUI:registerConsoleCommands()
    if self.organic then
        self.organic:registerConsoleCommands()
    end

    -- HUD (client only)
    if shouldInitGUI then
        if not SoilHUD then
            SoilLogger.error("CRITICAL: SoilHUD not loaded - HUD will be disabled")
            if g_gui then
                InfoDialog.show("Soil & Fertilizer Mod: HUD module failed to load.\n\nThe mod will run without the HUD display.\n\nCore features remain active.")
            end
            self.soilHUD = nil
        else
            self.soilHUD = SoilHUD.new(self.soilSystem, self.settings)
            SoilLogger.info("Soil HUD created")
        end

        -- Field Detail dialog (opened from PDA Screen fields list)
        if SoilFieldDetailDialog and g_gui then
            SoilFieldDetailDialog.register(modDirectory)
            SoilLogger.info("Soil Field Detail dialog registered")
        end

        -- Rotation Planner dialog (Wizard UI brief #739; PDA EXTRA_2)
        if RotationPlannerDialog and g_gui then
            RotationPlannerDialog.register(modDirectory)
            SoilLogger.info("Rotation Planner dialog registered")
        end

        -- Treatment Detail dialog (hotkey / underfoot; PDA Treatment tab uses inline pane)
        if SoilTreatmentDialog and g_gui then
            SoilTreatmentDialog.register(modDirectory)
            SoilLogger.info("Soil Treatment dialog registered")
        end

        -- Field Scout dialog (opened from the SF_SCOUT hotkey)
        if SoilScoutDialog and g_gui then
            SoilScoutDialog.register(modDirectory)
            SoilLogger.info("Soil Scout dialog registered")
        end

        -- [SF-39] The Handful panel (opened from the SF_HANDFUL hotkey, kneeling only)
        if SoilHandfulDialog and g_gui then
            SoilHandfulDialog.register(modDirectory)
            SoilLogger.info("Soil Handful panel registered")
        end

        -- Version/changelog dialog (shown once per version on load)
        if SoilVersionDialog and g_gui then
            SoilVersionDialog.register(modDirectory)
            SoilLogger.info("Soil Version dialog registered")
        end

        -- PDA help dialog (legacy - kept for backward compat)
        if SoilHelpDialog and g_gui then
            SoilHelpDialog.register(modDirectory)
            SoilLogger.info("Soil Help dialog registered")
        end

        -- Multi-page field guide (opened from PDA Help button)
        if SoilGuideDialog and g_gui then
            SoilGuideDialog.register(modDirectory)
            SoilLogger.info("Soil Guide dialog registered")
        end

        -- Overlay help dialog (4th sidebar button on soil map)
        if SoilOverlayHelpDialog and g_gui then
            SoilOverlayHelpDialog.register(modDirectory)
            SoilLogger.info("Soil Overlay Help dialog registered")
        end

        -- Map overlay (client only)
        if SoilMapOverlay then
            self.soilMapOverlay = SoilMapOverlay.new(self.soilSystem, self.settings)
            self.soilMapOverlay:initialize()
            SoilLogger.info("Soil Map Overlay created")
        end

        -- DMV minimap heatmap layer (client only)
        if SoilMinimapLayer then
            self.soilMinimapLayer = SoilMinimapLayer.new(self.soilSystem, self.settings)
            SoilLogger.info("Soil Minimap Layer created (init deferred to onMissionStarted)")
        end


        -- Settings panel (opened by the SF_OPEN_SETTINGS action)
        if SoilSettingsPanel then
            self.settingsPanel = SoilSettingsPanel.new(self.settings)
            SoilLogger.info("Settings panel created")
        end

        -- Constants Tuning Editor (opened from admin settings page)
        if SoilTuningPanel then
            self.tuningPanel = SoilTuningPanel.new(self.settings)
            SoilLogger.info("Tuning panel created")
        end

        -- Crop Tuning Editor (per-crop N/P/K, issue #717) + its data layer
        if SoilCropTuning then
            self.cropTuning = SoilCropTuning.new(self.settings)
        end
        if SoilCropTuningPanel then
            self.cropTuningPanel = SoilCropTuningPanel.new(self.settings, self.cropTuning)
            SoilLogger.info("Crop tuning panel created")
        end

        -- Variable Rate panel (System 3)
        if SoilVariableRatePanel then
            self.variableRatePanel = SoilVariableRatePanel.new(self.soilSystem, self.settings)
            SoilLogger.info("Variable Rate panel created")
        end
        -- Smart Sensor panel (See & Spray status)
        if SoilSmartSensorPanel then
            self.smartSensorPanel = SoilSmartSensorPanel.new(self.soilSystem, self.settings)
            SoilLogger.info("Smart Sensor panel created")
        end
        -- Sprayer Info panel (gap view)
        if SoilSprayerInfoPanel then
            self.sprayerInfoPanel = SoilSprayerInfoPanel.new(self.soilSystem, self.settings)
            SoilLogger.info("Sprayer Info panel created")
        end
        -- Harvester panel (grain tank + yield info)
        if SoilHarvesterPanel then
            self.harvesterPanel = SoilHarvesterPanel.new(self.soilSystem, self.settings)
            SoilLogger.info("Harvester panel created")
        end

        -- RSF-F201: PLAYER wrap of PlayerInputComponent.registerActionEvents and
        -- VEHICLE hook on InputBinding.endActionEventsModification, both installed
        -- once per loaded script environment with the record on the class table.
        -- Each context registers through its own private forwarding target, so the
        -- old shared-target aliasing (and the PLAYER purge + PLAYER rebuild that
        -- used to live inside the vehicle hook) is gone. See installContextInput.
        if self.soilHUD then
            self:installContextInput(mission)
        end
    else
        self.soilHUD = nil
    end

    -- Load settings
    self.settings:load()

    -- NOTE: Soil data is loaded in deferredSoilSystemInit() AFTER initialize(),
    -- so savegameDirectory is guaranteed to be set (it's nil at constructor time on new careers).

    -- Informational detection for known mod categories
    if g_modIsLoaded then
        for modName, _ in pairs(g_modIsLoaded) do
            local lowerName = string.lower(tostring(modName))
            if lowerName:find("realisticharvesting") or lowerName:find("realistic_harvesting") then
                SoilLogger.info("RealisticHarvesting detected - harvest hooks appended safely; soil updates fire if FruitUtil still present")
            elseif lowerName:find("croprotation") or lowerName:find("crop_rotation") then
                SoilLogger.info("CropRotation detected - no conflict; separate crop tracking data")
            elseif lowerName:find("bettercontracts") then
                SoilLogger.info("BetterContracts detected - profile-based UI creation ensures no settings page corruption")
            elseif lowerName:find("mudsystem") or lowerName:find("mud_system") or lowerName:find("mudphysic") then
                SoilLogger.info("MudSystem/terrain mod detected - no conflict with soil nutrients")
            end
        end
    end

    return self
end

--- The HUD and panels onMissionLoaded initializes, in order. Each is a field on the manager.
SoilFertilityManager.GUI_INIT_ORDER = {
    "soilHUD", "settingsPanel", "tuningPanel", "cropTuningPanel",
    "variableRatePanel", "smartSensorPanel", "sprayerInfoPanel", "harvesterPanel",
}

--- The menu panels: each one's open() retries initialize, and its draw and update return
--- early until it is visible, so a failed one is kept and can recover when next opened.
SoilFertilityManager.GUI_RETRY_ON_OPEN = { settingsPanel = true, tuningPanel = true, cropTuningPanel = true }

--- Called after mission is loaded (loadMission00Finished).
--- Initializes HUD and settings panel - fields not yet guaranteed populated at this point.
---
--- Each part is initialized on its own, and one that raises never stops the rest. The soil
--- simulation is NOT touched. This used to set settings.enabled = false and save it, so a
--- single HUD error (often a conflict with another mod) turned the whole mod off in that
--- savegame for good, with nothing on screen to say why.
---
--- A failed PANEL is retired for the session (deleted, its field cleared: every caller
--- already checks for nil, the same state as a client whose module failed to load).
--- Except the menu panels (settings, tuning, crop tuning, GUI_RETRY_ON_OPEN): their
--- open() retries initialize and their draw/update wait for `isVisible`, so they are kept
--- and a one-off failure can recover the next time the player opens them.
--- A failed soilHUD is KEPT: besides the Soil Monitor it is the field-detection and
--- sprayer-cache service auto-rate, scout and handful read, and the anchor of the on-foot
--- keys, and none of that needs initialize. It just stays uninitialized, so draw,
--- onMouseEvent and enterEditMode do nothing: only the monitor itself is off.
function SoilFertilityManager:onMissionLoaded()
    if not self.settings.enabled then return end
    self:initGuiParts()
end

--- The init pass over the HUD and the panels (the body of onMissionLoaded), run ONCE per
--- manager. onMissionLoaded skips it while the mod is off, so a save that loaded with the
--- mod disabled never ran it, and SoilEnable mid-session left the Soil Monitor and the
--- panels uninitialized. activateSoilSystem calls it too. The second and later
--- calls return at once, so the normal start (onMissionLoaded, then activateSoilSystem) and
--- a repeated SoilEnable do not initialize or log a failure twice.
function SoilFertilityManager:initGuiParts()
    if self._guiPartsInitialized then return end
    self._guiPartsInitialized = true

    for _, key in ipairs(SoilFertilityManager.GUI_INIT_ORDER) do
        local part = self[key]
        if part ~= nil and type(part.initialize) == "function" then
            local ok, err = pcall(part.initialize, part)
            if not ok and key == "soilHUD" then
                SoilLogger.error("Error during HUD init - the Soil Monitor failed to initialize and is hidden for this session (the soil simulation, auto-rate, scout and handful keep running): %s",
                    tostring(err))
            elseif not ok and SoilFertilityManager.GUI_RETRY_ON_OPEN[key] then
                SoilLogger.error("Error during HUD init - %s failed to initialize; it will retry when opened. The soil simulation keeps running: %s",
                    key, tostring(err))
            elseif not ok then
                SoilLogger.error("Error during HUD init - %s failed to initialize and is off for this session (the soil simulation keeps running): %s",
                    key, tostring(err))
                self:_retireGuiPart(key)
            end
        end
    end
end

--- The per-frame HUD step of update() (client side only: soilHUD exists there).
--- A monitor whose initialize raised is kept only as the field-detection service (see
--- onMissionLoaded). If its update raises too, that service is broken: say so once and
--- stop, instead of a warning on every frame. An initialized monitor's error is logged
--- each time, as before.
---@param dt number
function SoilFertilityManager:_updateHud(dt)
    local hud = self.soilHUD
    if hud == nil or self._hudServiceStopped then return end
    local success, err = pcall(hud.update, hud, dt)
    if not success and not hud.initialized then
        SoilLogger.error("HUD update error on a monitor that failed to initialize - its field detection is off for this session: %s", tostring(err))
        self._hudServiceStopped = true
    elseif not success then
        SoilLogger.warning("HUD update error: %s", tostring(err))
    end
end

--- Switch one HUD/panel off for the rest of the session after its initialize raised.
--- Its delete runs guarded (a half-built part may fail there too), then the field is
--- cleared so nothing draws, updates or routes input to it.
---@param key string field name from GUI_INIT_ORDER
function SoilFertilityManager:_retireGuiPart(key)
    local part = self[key]
    if part == nil then return end
    if type(part.delete) == "function" then
        local ok, err = pcall(part.delete, part)
        if not ok then
            SoilLogger.warning("%s cleanup after a failed initialize also failed: %s", key, tostring(err))
        end
    end
    self[key] = nil
end

--- Bring the live soil system fully online: sim core, minimap heatmap, per-crop tuning,
--- saved field data, and derived zone/GRLE state. onMissionStarted calls this once fields
--- are populated; consoleCommandSoilEnable calls it too so re-enabling mid-session restores
--- the monitor AND the minimap layer AND field data - not just the sim core. That gap is why
--- a save that loaded with the mod disabled stayed half-dead after SoilEnable (minimap layer
--- and field data never re-initialized). Each subsystem rebuilds its own state, so a repeat
--- call is safe. Guarded so a subsystem error can't propagate to its caller.
-- A legacy-only writer must not overwrite a fine-grid career when its module is missing.
function SoilFertilityManager.legacyFineFilesAbsent(saving)
    local info = g_currentMission and g_currentMission.missionInfo
    local path = info and info.savegameDirectory
    if type(path) ~= "string" or path == "" or type(fileExists) ~= "function" then return false end
    local normalized = path:gsub("\\", "/"):gsub("/+$", "")
    if saving and normalized:lower():match("/tempsavegame$") then
        local slot = info.savegameIndex
        if type(slot) ~= "number" or slot < 0 or slot % 1 ~= 0
            or type(getUserProfileAppPath) ~= "function" then return false end
        local ok, profile = pcall(getUserProfileAppPath)
        if not ok or type(profile) ~= "string" or profile == "" then return false end
        local root = profile:gsub("\\", "/"):gsub("/+$", "")
        if normalized:lower() ~= (root .. "/tempsavegame"):lower() then return false end
        -- Same committed-slot path used by _carryForwardSoilFiles. The engine
        -- temporarily points savegameDirectory at tempsavegame during this save.
        path = root .. "/savegame" .. tostring(slot)
    end
    for _, name in ipairs({ "soilFineGrid.xml", "soilFineGridSeal.xml" }) do
        local ok, exists = pcall(fileExists, path .. "/" .. name)
        if not ok or exists ~= false then return false end
    end
    return true
end

function SoilFertilityManager:activateSoilSystem()
    if SoilFineGridSave == nil and self.soilLoadState == nil and self.soilSystem
        and self.soilSystem._fieldScanState == nil and self._soilActivated == true
        and self.soilSystem.isInitialized == true then return end
    -- Legacy-only builds retain their original lifecycle when no fine owner is installed.
    if SoilFineGridSave == nil and type(self.soilSystem) == "table" and self.soilSystem.fineGridRegistry == nil
        and self.soilLoadState == nil and self.soilSystem._fieldScanState == nil then
        do
    if not self.soilSystem then return end

    local ok, err = pcall(function()
        self.soilSystem:initialize()

        -- [RSF-F208] Publish the ground-condition admission surface on the manager
        -- handle, which is the handle the contract and Iris' D2 answer name:
        -- g_currentMission.soilFertilityManager.groundCondition. The table exists
        -- ONLY when the admission interface armed, so a consumer that finds no
        -- groundCondition here is seeing the truth. The capability getter below is
        -- the thing they must actually test; this property alone is explicitly NOT
        -- proof that the interface is present.
        local admission = self.soilSystem.groundConditionAdmission
        self.groundCondition = admission ~= nil and admission.groundCondition or nil

        -- SF-18 establishment failure: initialize + register the daily kill with
        -- Time Guard (simulation flow) when present; SF's own day pass is the
        -- fallback cadence. Server-only by the density write's nature.
        if self.establishment then
            self.establishment:initialize()
            if g_server ~= nil then
                self.establishment:registerDailyAccrual()
            end
        end

        -- SF-52 v1 viability mask: same shape, priority 96 so its pass runs
        -- after the moisture store has settled and after establishment has
        -- counted the dead. Server-authoritative: the pass reads server truth
        -- and the published getters are answered from it.
        if self.viability then
            self.viability:initialize()
            if g_server ~= nil then
                self.viability:registerDailyAccrual()
            end
        end

        -- SF-53 GROWTH CREDIT: initialize + register both clocks (the daily
        -- bookkeeper with Time Guard, the period bell with the message center).
        -- Server-only by the fruit-plane write's nature; the module's own live
        -- gate keeps it inert while the mask is disabled.
        if self.growthCredit then
            self.growthCredit:initialize()
            if g_server ~= nil then
                self.growthCredit:registerDailyAccrual()
            end
        end

        -- [SF-53 / SF-78 / SF-14 One Ground] The single family growth dispatch:
        -- the manager owns the one START/FINISHED message pair and routes to its
        -- conformed members (GrowthCredit, then GrowthBlock, then ZoneYield).
        -- No member subscribes independently any more, so none is double-delivered.
        if g_server ~= nil then
            self:registerGrowthFamilyDispatch()
        end

        -- SF-78 GROWTH BLOCK: initialize only. It owns no independent growth
        -- subscription (brief 3.3/3.11); START/FINISHED arrive through the family
        -- dispatch above. register() is a no-op kept for the uniform member API.
        -- Server-only by the fruit-plane write's nature; the module's own live
        -- gate keeps it inert while the mask is disabled.
        if self.growthBlock then
            self.growthBlock:initialize()
            if g_server ~= nil then
                self.growthBlock:register()
            end
        end

        -- SF-14 ZONE YIELD: initialize only. It owns no independent growth
        -- subscription (brief 3.3/3.10); START/FINISHED arrive through the family
        -- dispatch above. register() is a no-op kept for the uniform member API.
        -- Server-only by the value-map write's nature; the module's own live gate
        -- keeps it inert while the mask is disabled. The
        -- capture job pump advances from the manager update path.
        if self.zoneYield then
            self.zoneYield:initialize()
            if g_server ~= nil then
                self.zoneYield:register()
            end
        end

        -- SF-77 TOPOGRAPHY CACHE: build once at activation (server-only by the
        -- distance-to-water's nature; clients receive the table through
        -- NetworkSync), then install the terrain-edit listener. Neutral until a
        -- consumer wires in.
        if self.topography then
            self.topography:initialize()
            if g_server ~= nil then
                if self.topography:build() then
                    if SoilTopographyBridge then SoilTopographyBridge.applyPending(self.topography) end
                    self.topography:installTerrainListener()
                end
            end
        end

        -- DMV minimap heatmap - must init AFTER soilSystem so layerSystem is ready
        if self.soilMinimapLayer then
            self.soilMinimapLayer:initialize()
        end

        -- Apply the player-editable per-crop N/P/K overrides (#717) before loading field
        -- data, so the sim sees tuned rates from the first tick.
        if self.cropTuning then
            self.cropTuning:load()
        end

        self:loadSoilData()

        self.soilSystem:prePopulateAllZoneData()
        self:seedGRLEFromFieldData()

        -- REFINED: seed / migrate the per-pixel value maps once fieldData is final.
        -- No-op when the maps were restored from the savegame files.
        if self.soilSystem.seedValueMaps then
            self.soilSystem:seedValueMaps()
        end
    end)

    if not ok then
        SoilLogger.error("activateSoilSystem failed: %s", tostring(err))
    else
        -- SoilEnable reads this: a system that a bare initialize() started (the setting-change
        -- event does that) is initialised but not activated, and still needs the full pass.
        self._soilActivated = true
    end

    -- A save that loaded with the mod off skipped onMissionLoaded's HUD init.
    -- Idempotent, and it never raises (each part is guarded inside).
    self:initGuiParts()

    -- [MAINTENANCE row 195] The ground family's mission start runs HERE, after the arm
    -- chain in initialize() and after loadSoilData: both owners' starts are inert while
    -- unarmed (YardLadder:onMissionStarted, GroundConditionCoordinator:onMissionStarted),
    -- so run from onMissionStarted before this call they decided nothing, and every
    -- ground cell read RESTORING until the first bale event or in-game day boundary. Both
    -- callers have started the mission by now: onMissionStarted, and the settings panel
    -- enabling the mod mid-session. Outside the pcall so a later subsystem's error cannot
    -- leave the hold standing; both starts are idempotent, so a repeat call is harmless.
    self:_groundMissionStarted()
    return ok

        end
        return
    end
    if self._soilLoadClosed or not self.soilSystem then return end

    local soil = self.soilSystem
    local ok, err = pcall(function()
        -- Open the carrier layers first. Field creation and display wait for
        -- the actual scalar load, which can still discover existing data.
        soil.genesisActive = false
        soil._fieldScanState, soil._newFieldScan = "WAITING_FOR_LOAD", nil
        soil:initialize()

        -- [RSF-F208] Publish the ground-condition admission surface on the manager
        -- handle, which is the handle the contract and Iris' D2 answer name:
        -- g_currentMission.soilFertilityManager.groundCondition. The table exists
        -- ONLY when the admission interface armed, so a consumer that finds no
        -- groundCondition here is seeing the truth. The capability getter below is
        -- the thing they must actually test; this property alone is explicitly NOT
        -- proof that the interface is present.
        local admission = self.soilSystem.groundConditionAdmission
        self.groundCondition = admission ~= nil and admission.groundCondition or nil

        -- SF-18 establishment failure: initialize + register the daily kill with
        -- Time Guard (simulation flow) when present; SF's own day pass is the
        -- fallback cadence. Server-only by the density write's nature.
        if self.establishment then
            self.establishment:initialize()
            if g_server ~= nil then
                self.establishment:registerDailyAccrual()
            end
        end

        -- SF-52 v1 viability mask: same shape, priority 96 so its pass runs
        -- after the moisture store has settled and after establishment has
        -- counted the dead. Server-authoritative: the pass reads server truth
        -- and the published getters are answered from it.
        if self.viability then
            self.viability:initialize()
            if g_server ~= nil then
                self.viability:registerDailyAccrual()
            end
        end

        -- SF-53 GROWTH CREDIT: initialize + register both clocks (the daily
        -- bookkeeper with Time Guard, the period bell with the message center).
        -- Server-only by the fruit-plane write's nature; the module's own live
        -- gate keeps it inert while the mask is disabled.
        if self.growthCredit then
            self.growthCredit:initialize()
            if g_server ~= nil then
                self.growthCredit:registerDailyAccrual()
            end
        end

        -- [SF-53 / SF-78 / SF-14 One Ground] The single family growth dispatch:
        -- the manager owns the one START/FINISHED message pair and routes to its
        -- conformed members (GrowthCredit, then GrowthBlock, then ZoneYield).
        -- No member subscribes independently any more, so none is double-delivered.
        if g_server ~= nil then
            self:registerGrowthFamilyDispatch()
        end

        -- SF-78 GROWTH BLOCK: initialize only. It owns no independent growth
        -- subscription (brief 3.3/3.11); START/FINISHED arrive through the family
        -- dispatch above. register() is a no-op kept for the uniform member API.
        -- Server-only by the fruit-plane write's nature; the module's own live
        -- gate keeps it inert while the mask is disabled.
        if self.growthBlock then
            self.growthBlock:initialize()
            if g_server ~= nil then
                self.growthBlock:register()
            end
        end

        -- SF-14 ZONE YIELD: initialize only. It owns no independent growth
        -- subscription (brief 3.3/3.10); START/FINISHED arrive through the family
        -- dispatch above. register() is a no-op kept for the uniform member API.
        -- Server-only by the value-map write's nature; the module's own live gate
        -- keeps it inert while the mask is disabled. The
        -- capture job pump advances from the manager update path.
        if self.zoneYield then
            self.zoneYield:initialize()
            if g_server ~= nil then
                self.zoneYield:register()
            end
        end

        -- SF-77 TOPOGRAPHY CACHE: build once at activation (server-only by the
        -- distance-to-water's nature; clients receive the table through
        -- NetworkSync), then install the terrain-edit listener. Neutral until a
        -- consumer wires in.
        if self.topography then
            self.topography:initialize()
            if g_server ~= nil then
                if self.topography:build() then
                    -- Pending-state restoration is an optional bridge capability.
                    -- Older bridge versions still support direct deserialize/apply.
                    if SoilTopographyBridge and type(SoilTopographyBridge.applyPending) == "function" then
                        SoilTopographyBridge.applyPending(self.topography)
                    end
                    self.topography:installTerrainListener()
                end
            end
        end

        -- DMV minimap heatmap - must init AFTER soilSystem so layerSystem is ready
        if self.soilMinimapLayer then
            self.soilMinimapLayer:initialize()
        end

        -- Apply the player-editable per-crop N/P/K overrides (#717) before loading field
        -- data, so the sim sees tuned rates from the first tick.
        if self.cropTuning then
            self.cropTuning:load()
        end

        local _, newFieldScan = self:loadSoilData()
        if self.soilSystem ~= soil or g_server ~= nil and SoilFertilityManager.isSoilWriteLatched(self) then
            -- Leave the restored layers and unresolved scalar original alone.
            -- A later activation after a verified load can run the normal seed.
            return
        end

        local loadWitness = SoilFertilityManager.getSoilLoadWitness(self)
        soil._newFieldScan = newFieldScan
        soil._fieldScanState = newFieldScan ~= nil and "NEW_FIELDS"
            or self.soilLoadState == "VALID" and "RESTORE" or nil
        local firstScanCompleted
        if type(soil.scanFields) == "function" then
            local scanned
            scanned, firstScanCompleted = soil:scanFields()
            if not scanned and soil._fieldScanState == "RESTORE" then
                soil:broadcastAllFieldData()
            end
        end
        if self.soilSystem ~= soil or SoilFertilityManager.getSoilLoadWitness(self) ~= loadWitness
            or g_server ~= nil and SoilFertilityManager.isSoilWriteLatched(self) then return end
        soil:prePopulateAllZoneData()
        -- The verified first scan already seeded empty terrain layers and
        -- retained preseeded pixels. A field-wide mirror would flatten them.
        if not firstScanCompleted then self:seedGRLEFromFieldData() end

        -- REFINED: seed / migrate the per-pixel value maps once fieldData is final.
        -- No-op when the maps were restored from the savegame files.
        if self.soilSystem.seedValueMaps then
            self.soilSystem:seedValueMaps()
        end
    end)

    if not ok then
        SoilLogger.error("activateSoilSystem failed: %s", tostring(err))
    else
        -- SoilEnable reads this: a system that a bare initialize() started (the setting-change
        -- event does that) is initialised but not activated, and still needs the full pass.
        self._soilActivated = true
    end

    -- A save that loaded with the mod off skipped onMissionLoaded's HUD init.
    -- Idempotent, and it never raises (each part is guarded inside).
    self:initGuiParts()

    -- [MAINTENANCE row 195] The ground family's mission start runs HERE, after the arm
    -- chain in initialize() and after loadSoilData: both owners' starts are inert while
    -- unarmed (YardLadder:onMissionStarted, GroundConditionCoordinator:onMissionStarted),
    -- so run from onMissionStarted before this call they decided nothing, and every
    -- ground cell read RESTORING until the first bale event or in-game day boundary. Both
    -- callers have started the mission by now: onMissionStarted, and the settings panel
    -- enabling the mod mid-session. Outside the pcall so a later subsystem's error cannot
    -- leave the hold standing; both starts are idempotent, so a repeat call is harmless.
    self:_groundMissionStarted()
    return ok
end

--- Called when mission actually starts (Mission00.onStartMission).
--- At this point the loading screen is gone, the player is in the world, and
--- g_fieldManager.fields is fully populated - safe to initialize the soil system.
function SoilFertilityManager:onMissionStarted()
    if not self.soilSystem then return end

    -- Reload settings: savegameDirectory is guaranteed set by onStartMission time.
    -- The load() call in new() fires during Mission00.load before savegameDirectory
    -- is available on fresh saves, so it falls back to defaults.
    self.settings:load()

    -- Auto-detect game colorblind mode (issue #539): if the player has enabled
    -- colorblind mode in game settings, mirror that into SF's colorblind setting.
    -- Only activate - never force-disable if the user has explicitly turned it on.
    if not self.settings.colorblindMode and g_gameSettings then
        local ok, gameColorblind = pcall(function()
            return g_gameSettings:getValue("useColorblindMode")
        end)
        if ok and gameColorblind then
            self.settings.colorblindMode = true
            SoilLogger.info("Colorblind mode auto-enabled from game settings")
        end
    end

    -- [SF-73] Register the target boundary AI message on EVERY peer, here, after the
    -- mission's AIMessageManager:loadMapData and before any job can stop: the engine
    -- sends the message's class index (AIJobStopEvent), so the registration must
    -- happen in the same place on each peer whether or not the soil sim initializes.
    if self.soilSystem.targetApplication ~= nil then
        local okAI, errAI = pcall(function() self.soilSystem.targetApplication:registerAIMessage() end)
        if not okAI then SoilLogger.warning("[SF-73] AI message registration failed: %s", tostring(errAI)) end
    end

    SoilLogger.info("Mission started - checking for Precision Farming compatibility...")

    local ok, err = pcall(function()
        -- Incompatibility check: if Precision Farming is present, disable our mod immediately.
        if self.pfBridge then
            self.hasPrecisionFarming = self.pfBridge:initialize()
            if self.hasPrecisionFarming then
                SoilLogger.warning("Precision Farming is active for this savegame. Soil & Fertilizer is not compatible with it and will disable itself.")
                -- Off for this session only: the player's own on/off choice stays in the
                -- settings file, so a later load without PF starts the mod again by itself.
                self.settings:forceOffForSession("precisionFarming")
                self._disabledByPF = true  -- track that WE disabled it, not the player

                -- Queue incompatibility dialog with a delay to ensure GUI is stable
                if not self.disableGUI then
                    SoilLogger.info("Incompatibility dialog queued (3.5s delay)")
                    self._pendingIncompatDialog = true
                    self._pendingIncompatDelay  = 3500
                end
                return
            end
            -- PF is absent. Nothing to undo: forceOffForSession never wrote the forced
            -- `false` to disk, so `enabled` as loaded is the player's own choice. (The old
            -- re-enable branch here read _disabledByPF, which is always nil on a fresh
            -- manager, so it never ran.)
        end

        if not self.settings.enabled then
            SoilLogger.info("Mod disabled in settings - skipping soil system init (type SoilEnable in the console to turn it back on)")
            return
        end

        SoilLogger.info("Initializing soil system (fields guaranteed populated)...")
        self:activateSoilSystem()

        -- Version "What's new" dialog - queued AFTER activateSoilSystem (which runs
        -- loadSoilData) so the comparison uses the SAVED lastSeenVersion. It used to be
        -- queued before the load, which always compared
        -- against the "" default, so the dialog reappeared on every load and the
        -- "Don't show again" button never stuck (#665).
        if SoilVersionDialog then
            local modInfo = g_modManager and g_modManager:getModByName(self.modName)
            local version = (modInfo and modInfo.version) or "?"
            SoilLogger.info("Version check: save=%s mod=%s", tostring(self.lastSeenVersion), tostring(version))
            if self.lastSeenVersion ~= version then
                SoilLogger.info("New version detected - dialog queued (3s delay)")
                self._pendingVersionDialog      = version
                self._pendingVersionDialogDelay = 3000
            end
        end
    end)

    if not ok then
        SoilLogger.error("onMissionStarted init failed: %s", tostring(err))
    end

    -- #677: schedule a one-shot re-assert of PLAYER-context input events ~2s after
    -- load. A load-order race can leave on-foot hotkeys (notably the settings panel,
    -- SF_OPEN_SETTINGS) unregistered in the active context until the player remaps the
    -- key or cycles a vehicle - which matches the intermittent "shows in Controls but
    -- won't fire until I remap" report. Re-asserting after the mission has fully loaded
    -- (saved bindings applied) registers any event the first pass missed. Idempotent.
    if self.soilHUD then
        -- RSF-F201 detail 6: one immediate PLAYER reconciliation from this existing
        -- post-load door (no-op when the set is complete or the context is absent),
        -- then the unchanged two-second net for the load-order race.
        self:registerPlayerContextInputEvents(g_inputBinding)
        self._pendingInputReassert      = true
        self._pendingInputReassertDelay = 2000
    end
end

--- #677 / RSF-F201: complete PLAYER-context reconciliation. Membership is asked of
--- the native PLAYER context (never inferred from a stored id); only missing owned
--- events are registered and only obsolete owned events are removed, in one batch.
--- Safe to call repeatedly: a complete set costs no transaction. Driven by the
--- deferred post-load safety net (see onMissionStarted + update) and by the
--- installed PLAYER wrapper. Never touches the VEHICLE context.
function SoilFertilityManager:registerPlayerContextInputEvents(binding)
    binding = binding or g_inputBinding
    if not binding then return end
    if not self.soilHUD then return end
    if not (InputAction and PlayerInputComponent) then return end
    if not SoilContextInput.hasLocalOwner(nil) then return end
    local contexts = binding.contexts
    if type(contexts) ~= "table" or contexts[PlayerInputComponent.INPUT_CONTEXT_NAME] == nil then return end

    local record = SoilContextInput.record(SoilFertilityManager, "_f201Input")
    local added = SoilContextInput.reconcile(record, binding, PlayerInputComponent.INPUT_CONTEXT_NAME, SF_PLAYER_SPECS)
    if added > 0 then
        SoilLogger.info("#677 input re-assert: registered %d previously-missing PLAYER event(s)", added)
    else
        SoilLogger.debug("#677 input re-assert: no PLAYER events added")
    end
end

-- NOTE: registerInputActions() removed.
-- J key is now registered inside the PlayerInputComponent.registerActionEvents hook
-- installed in SoilFertilityManager.new(). This fires at the exact moment the player's
-- input subsystem is ready, eliminating the race condition on dedicated-server clients.

-- Input callback for HUD toggle (J)
function SoilFertilityManager:onToggleHUDInput()
    -- 2026-08-22 (Wizard): MasterHUD takeover. When MasterHUD is installed it owns the
    -- suite-wide hide/move binds, so this mod's own per-mod key is deliberately inert:
    -- one surface, one way to reach it. Standalone (no MasterHUD) this runs normally.
    -- Canonical presence check, the same expression the suite's MasterHUD bridges use.
    if ((g_currentMission ~= nil and g_currentMission.masterHUD) or g_masterHUD) ~= nil then
        return
    end
    if not (self.settings and self.settings.enabled) then return end
    if self.soilHUD then
        self.soilHUD:toggleVisibility()
    end
end

-- Input callback for the SF_OPEN_SETTINGS action (the Settings Panel; Right Shift + S by default)
function SoilFertilityManager:onOpenSettingsInput()
    if not (self.settings and self.settings.enabled) then return end
    if self.settingsPanel then
        self.settingsPanel:toggle()
    end
end

-- Input callback for HUD drag toggle (SF_HUD_DRAG, default Shift+H)
function SoilFertilityManager:onHUDDragInput()
    -- 2026-08-22 (Wizard): MasterHUD takeover. When MasterHUD is installed it owns the
    -- suite-wide hide/move binds, so this mod's own per-mod key is deliberately inert:
    -- one surface, one way to reach it. Standalone (no MasterHUD) this runs normally.
    -- Canonical presence check, the same expression the suite's MasterHUD bridges use.
    if ((g_currentMission ~= nil and g_currentMission.masterHUD) or g_masterHUD) ~= nil then
        return
    end
    if not self.soilHUD then return end
    -- An uninitialized monitor (initialize raised at load) never enters edit mode, so the
    -- toggle below would only ever ENTER the sub-panels' edit mode and could not leave it.
    if not self.soilHUD.initialized then return end
    if not self.soilHUD.visible then return end
    if not (self.settings and self.settings.showHUD and self.settings.enabled) then return end
    if self.soilHUD.editMode then
        self.soilHUD:exitEditMode()
        if self.sprayerInfoPanel then self.sprayerInfoPanel:exitEditMode() end
        if self.harvesterPanel   then self.harvesterPanel:exitEditMode()   end
    else
        self.soilHUD:enterEditMode()
        if self.sprayerInfoPanel then self.sprayerInfoPanel:enterEditMode() end
        if self.harvesterPanel   then self.harvesterPanel:enterEditMode()   end
    end
end

-- Input callbacks for sprayer rate up/down ([ / ] keys in VEHICLE context)
-- Note: `self` here is the sprayer vehicle (the action event target), not SoilFertilityManager.
-- Player-context rate callbacks (registered in PlayerInputComponent hook).
-- `self` here is g_SoilFertilityManager.  Current vehicle is fetched via g_localPlayer.
local function getPlayerVehicle()
    if not g_localPlayer then return nil end
    if type(g_localPlayer.getIsInVehicle) ~= "function" then return nil end
    if not g_localPlayer:getIsInVehicle() then return nil end
    return g_localPlayer:getCurrentVehicle()
end

-- Returns the fertilizer applicator relevant for rate adjustment.
-- Checks the directly driven vehicle first; if that is not an applicator (e.g. a
-- tractor towing a spreader), scans the attacher-joint implement tree.
-- Mirrors the same logic in SoilHUD:getCurrentSprayer so both the HUD panel
-- and the key callbacks always agree on which vehicle the rate belongs to.
-- Shared helper: recursively scan the attacher-joint tree for a fertilizer applicator implement.
-- Used by both getApplicatorVehicle and the else-branch below.
local function scanImpls(root)
    if not root then return nil end
    local ok, spec = pcall(function() return root.spec_attacherJoints end)
    if not ok or not spec then return nil end
    local ok2, impls = pcall(function() return spec.attachedImplements end)
    if not ok2 or not impls then return nil end
    for _, impl in pairs(impls) do
        local obj = impl.object
        if obj then
            if SoilFertilityManager.isFertilizerApplicator(obj) then
                return obj
            end
            local found = scanImpls(obj)
            if found then return found end
        end
    end
    return nil
end

--- True while the local player's vehicle is, or tows, a fertilizer applicator: the same
--- test SoilHUD:getCurrentSprayer makes before it shows the rate panel (the driven vehicle,
--- then its attacher-joint tree), so the rate keys and the rate panel come and go together.
---@return boolean
function SoilFertilityManager.hasPlayerApplicator()
    local v = getPlayerVehicle()
    if v == nil then return false end
    if SoilFertilityManager.isFertilizerApplicator(v) then return true end
    return scanImpls(v) ~= nil
end

-- Returns the vehicle that owns the sprayer rate for the current player.
-- For rate adjustment, we always return the root vehicle (tractor) so the rate
-- is stored on the vehicle the player is sitting in. This ensures the rate
-- lookup in sprayer hooks (which run on individual sprayer implements and use
-- rootVehicle.id) always finds the stored rate, even for separate tanker + boom
-- setups where the tanker and boom are different vehicles with spec_sprayer.
-- For self-propelled sprayers the root vehicle IS the sprayer, so no change.
-- Uses scanImpls as a shared recursive helper (hoisted above).
local function getApplicatorVehicle()
    local v = getPlayerVehicle()
    if not v then return nil end

    -- Always return the root vehicle so rate storage and lookup are on the same ID.
    local root = v.rootVehicle
    if root and root ~= v then
        return root
    end

    -- Self-propelled: return self
    return v
end

function SoilFertilityManager:onSprayerRateUpInput()
    local vehicle = getApplicatorVehicle()
    if not vehicle then return end
    local rm = self.sprayerRateManager
    if rm then
        -- P/K/lime products may climb into the >2.0x build steps
        -- (the HUD's per-frame cached fill type is the product of the sprayer the HUD shows)
        local hudFt = self.soilHUD and self.soilHUD._cachedFillType
        local buildOk = (hudFt ~= nil and SoilConstants.allowsBuildRate(hudFt.name)) or false
        local newIdx = rm:cycleUp(vehicle.id, buildOk)
        SoilLogger.debug("Rate UP input: vehicle %d, new index %d (multiplier %.2f)",
            vehicle.id, newIdx, rm:getMultiplier(vehicle.id))
        if SoilNetworkEvents_SendSprayerRate then
            SoilNetworkEvents_SendSprayerRate(vehicle, newIdx)
        end
    end
end

function SoilFertilityManager:onSprayerRateDownInput()
    local vehicle = getApplicatorVehicle()
    if not vehicle then return end
    local rm = self.sprayerRateManager
    if rm then
        local newIdx = rm:cycleDown(vehicle.id)
        SoilLogger.debug("Rate DOWN input: vehicle %d, new index %d (multiplier %.2f)",
            vehicle.id, newIdx, rm:getMultiplier(vehicle.id))
        if SoilNetworkEvents_SendSprayerRate then
            SoilNetworkEvents_SendSprayerRate(vehicle, newIdx)
        end
    end
end

function SoilFertilityManager:onToggleAutoInput()
    local vehicle = getApplicatorVehicle()
    if not vehicle then return end
    if not self.settings.autoRateControl then return end
    local rm = self.sprayerRateManager
    if rm then
        local newState = rm:toggleAutoMode(vehicle.id)
        if SoilNetworkEvents_SendSprayerAutoMode then
            SoilNetworkEvents_SendSprayerAutoMode(vehicle, newState)
        end
    end
end

function SoilFertilityManager:onCycleMapLayerInput()
    if self.soilMapOverlay then
        self.soilMapOverlay:cycleLayer()
    end
end

function SoilFertilityManager:onMinimapZoomInput()
    if self.soilMapOverlay then
        self.soilMapOverlay:cycleMinimapZoom()
    end
end

--- [SF-39] THE HANDFUL PANEL. Input callback for SF_HANDFUL (default Right Shift+Comma, modDesc.xml).
--- Kneel, read, show. The order is load bearing: the reveal must complete before
--- the assemble so diseaseKnown reflects the just-knelt cell and never a stale
--- pre-reveal read (SF-38 rule 5).
---
--- Every refusal SPEAKS. A silent no-op teaches the player the key is broken;
--- a blinking warning teaches them the rule.
function SoilFertilityManager:onHandfulInput()
    if not (self.settings and self.settings.enabled) then return end
    if not (self.soilSystem and self.soilHUD) then return end

    local function warn(text)
        if g_currentMission and g_currentMission.hud and g_currentMission.hud.showBlinkingWarning then
            g_currentMission.hud:showBlinkingWarning(text, 3000)
        end
    end

    -- Gate 1: you have to actually be kneeling. PlayerStateCrouch flips this flag
    -- on entry/exit (player/PlayerMover.lua setIsCrouching); crouch is a HOLD in
    -- FS25, not a toggle, so the player holds crouch and presses the key. A hand
    -- tool whose canCrouch is false blocks the crouch state outright - that is
    -- the engine's rule and we do not work around it.
    local player = g_localPlayer
    local kneeling = player ~= nil and player.mover ~= nil and player.mover.isCrouching == true
    if not kneeling then
        warn(g_i18n:getText("sf_handful_need_kneel"))
        return
    end

    -- Gate 2: a field and a resolved spot underfoot.
    local fieldId, x, z = nil, nil, nil
    if self.soilHUD.detectCurrentFieldId then
        local ok, cur, cx, cz = pcall(function() return self.soilHUD:detectCurrentFieldId() end)
        if ok then fieldId = cur; x, z = cx, cz end
    end
    if fieldId and fieldId <= 0 then fieldId = nil end
    if not fieldId or x == nil or z == nil then
        warn(g_i18n:getText("sf_scout_no_field"))
        return
    end

    local day = g_currentMission and g_currentMission.environment
        and g_currentMission.environment.currentDay

    -- THE KNEEL, first. Server-authoritative: direct on the host, a request on a
    -- client. Identical to the SF_SCOUT path, which is the shipped kneel.
    local scouting = self.soilSystem.spatialScouting
    if g_server ~= nil then
        if scouting and scouting:isArmed() and day then
            scouting:revealCellAt(nil, x, z, day)
        end
    elseif g_client ~= nil and SoilKneelEvent then
        pcall(function()
            g_client:getServerConnection():sendEvent(SoilKneelEvent.new(x, z))
        end)
    end

    -- THE READ, after. Pure assembly, zero writes. materialFillType is left nil
    -- when we cannot name what lies at the spot; the verdict then returns its
    -- honest refusal rather than a guess.
    if HandfulRead == nil or type(HandfulRead.assemble) ~= "function" then return end
    local payload = HandfulRead.assemble({
        fieldId = fieldId,
        x = x,
        z = z,
        farmId = player.farmId,
        currentDay = day,
    })
    if payload == nil then
        warn(g_i18n:getText("sf_handful_no_read"))
        return
    end

    -- THE PANEL.
    if SoilHandfulDialog and SoilHandfulDialog.show then
        SoilHandfulDialog.show(payload)
    end
end

--- Input callback for Field Scout (SF_SCOUT, default Shift+K).
--- Scouts the field underfoot and shows the named disease + recommended chemical.
function SoilFertilityManager:onScoutInput()
    if not (self.settings and self.settings.enabled) then return end
    if not (self.soilSystem and self.soilHUD) then return end

    -- Detect the field underfoot. detectCurrentFieldId() actively probes the player's
    -- world position (works even with the HUD hidden); cachedFieldId is the last frame's
    -- value as a fallback. (getCurrentFieldId never existed - that was the no-op bug.)
    -- [SF-37] It ALSO returns the spot x,z, which used to be discarded. Carry it
    -- through ADDITIVELY: the field-level scout path below is byte-identical for a
    -- caller with no spot, and the kneel (a per-cell reveal onto the walked mask)
    -- fires only when a spot is resolved.
    local fieldId, x, z = nil, nil, nil
    if self.soilHUD.detectCurrentFieldId then
        local ok, cur, cx, cz = pcall(function() return self.soilHUD:detectCurrentFieldId() end)
        if ok then fieldId = cur; x, z = cx, cz end
    end
    if (not fieldId or fieldId <= 0) and self.soilHUD.cachedFieldId then
        fieldId = self.soilHUD.cachedFieldId
    end
    if fieldId and fieldId <= 0 then fieldId = nil end
    if not fieldId then
        if g_currentMission and g_currentMission.hud and g_currentMission.hud.showBlinkingWarning then
            g_currentMission.hud:showBlinkingWarning(g_i18n:getText("sf_scout_no_field"), 3000)
        end
        return
    end

    -- [SF-37] THE KNEEL. When the player is on foot with a resolved spot, the
    -- exact spot enters knowledge: ONE cell written onto the walked mask, server
    -- authoritative. The client key press is a REQUEST (SoilKneelEvent carries
    -- only x,z); on the host/SP the write is direct. The field-level scout fee
    -- below still runs for every caller (the kneel is additive, not a
    -- replacement) - it is what buys the whole field's pattern and the name.
    if x ~= nil and z ~= nil and g_server ~= nil then
        if self.soilSystem.spatialScouting and self.soilSystem.spatialScouting:isArmed() then
            local day = g_currentMission and g_currentMission.environment
                and g_currentMission.environment.currentDay
            if day then
                self.soilSystem.spatialScouting:revealCellAt(nil, x, z, day)
            end
        end
    elseif x ~= nil and z ~= nil and g_client ~= nil and SoilKneelEvent then
        local ok = pcall(function()
            g_client:getServerConnection():sendEvent(SoilKneelEvent.new(x, z))
        end)
        if not ok then
            SoilLogger.warning("[Kneel] failed to send SoilKneelEvent: %s", tostring(ok))
        end
    end

    -- The Scout hotkey is a deliberate scout: reveal the field's disease so the flash
    -- message and the Scout dialog it opens both show the identified infection.
    -- [RSF-F231] For the local player's own farm; a farm with no standing on this
    -- land is told so and nothing is revealed, flashed or opened.
    local rep, refused = self.soilSystem:scoutField(fieldId, SoilFertilitySystem.localScoutFarmId())
    if refused ~= nil then
        if g_currentMission and g_currentMission.hud and g_currentMission.hud.showBlinkingWarning then
            g_currentMission.hud:showBlinkingWarning(g_i18n:getText("sf_scout_no_standing"), 3000)
        end
        return
    end
    if not rep or rep.enabled == false then return end

    local function disName(id)
        if not id then return g_i18n:getText("sf_scout_clean") end
        local key = "sf_dis_" .. id
        if g_i18n:hasText(key) then return g_i18n:getText(key) end
        return (id:gsub("_", " "))
    end
    local function chemName(id)
        if not id then return "?" end
        local key = "sf_chem_" .. id
        if g_i18n:hasText(key) then return g_i18n:getText(key) end
        return (id:gsub("_", " "))
    end

    local msg
    if rep.diseaseId and rep.recommend and rep.recommend.noControl then
        -- #1261: no product controls this disease; say so instead of naming one.
        msg = string.format(g_i18n:getText("sf_scout_found_no_control"),
            fieldId, disName(rep.diseaseId), math.floor(rep.pressure + 0.5))
    elseif rep.diseaseId and rep.recommend then
        msg = string.format(g_i18n:getText("sf_scout_found"),
            fieldId, disName(rep.diseaseId), math.floor(rep.pressure + 0.5), chemName(rep.recommend.best))
    elseif rep.pressure and rep.pressure >= (SoilConstants.DISEASE_PRESSURE.LOW or 20) then
        msg = string.format(g_i18n:getText("sf_scout_pressure"), fieldId, math.floor(rep.pressure + 0.5))
    else
        msg = string.format(g_i18n:getText("sf_scout_healthy"), fieldId)
    end

    -- Open the dedicated Scout panel for this field (disease readout + fungicide
    -- selector + Apply). Falls back to a quick flash if the dialog is unavailable.
    if SoilScoutDialog and SoilScoutDialog.show then
        SoilScoutDialog.show(fieldId)
    elseif g_currentMission and g_currentMission.hud and g_currentMission.hud.showBlinkingWarning then
        g_currentMission.hud:showBlinkingWarning(msg, 5000)
    end
    SoilLogger.info("[Scout] %s", msg)
end

--- Input callback for the Treatment prescription panel (SF_TREATMENT, default Shift+T).
--- Opens the soil/fertilizer treatment advice dialog for the field underfoot.
function SoilFertilityManager:onTreatmentInput()
    if not (self.settings and self.settings.enabled) then return end
    if not (self.soilSystem and self.soilHUD) then return end

    local fieldId = nil
    if self.soilHUD.detectCurrentFieldId then
        local ok, cur = pcall(function() return self.soilHUD:detectCurrentFieldId() end)
        if ok then fieldId = cur end
    end
    if (not fieldId or fieldId <= 0) and self.soilHUD.cachedFieldId then
        fieldId = self.soilHUD.cachedFieldId
    end
    if not fieldId or fieldId <= 0 then
        if g_currentMission and g_currentMission.hud and g_currentMission.hud.showBlinkingWarning then
            g_currentMission.hud:showBlinkingWarning(g_i18n:getText("sf_scout_no_field"), 3000)
        end
        return
    end

    if SoilTreatmentDialog and SoilTreatmentDialog.show then
        SoilTreatmentDialog.show(fieldId)
    end
end

-- ── Smart Sensor toggle callbacks ────────────────────────

local function getSensorVehicle()
    local player = g_localPlayer
    if not player or type(player.getIsInVehicle) ~= "function" then return nil end
    if not player:getIsInVehicle() then return nil end
    local v = player:getCurrentVehicle()
    if not v then return nil end
    if v.spec_sprayer then return v end
    local impl = v.spec_attacherJoints and v.spec_attacherJoints.attachedImplements
    if impl then
        for _, att in ipairs(impl) do
            if att.object and att.object.spec_sprayer then return att.object end
        end
    end
    return nil
end

--- The rate keys are decided at each rebuild of the VEHICLE context. The engine rebuilds on
--- entry, on a detach (AttacherJoints.lua:2177) and on a selection change (Vehicle:selectVehicle).
--- An attach rebuilds when the selection changes, or when the implement registers a lower
--- action (Attachable:postAttach, Attachable.lua:1248-1253, VehicleActionController:addAction,
--- VehicleActionController.lua:72). An implement that needs no lowering (a trailed sprayer or
--- spreader) attached while the selection stays starts no rebuild (setSelectedVehicle requests
--- nothing then, Vehicle.lua:2237-2284).
--- Twice a second the applicator answers are compared with the answers the last rebuild
--- registered (kept by rateKeysPresent and variableRateKeyPresent); on a difference the root
--- vehicle is asked for a rebuild (Vehicle:requestActionEventUpdate, the call a detach makes),
--- once for each wanted set, so the keys follow on the next frame.
function SoilFertilityManager:_updateRateKeyPresence(dt)
    self._rateKeyTimer = (self._rateKeyTimer or 0) + (dt or 0)
    if self._rateKeyTimer < 500 then return end
    self._rateKeyTimer = 0
    local v = getPlayerVehicle()
    if v == nil then
        self._rateKeyAsked = nil
        return
    end
    -- A passenger does not drive: the vehicle's input belongs to its driver
    -- (Enterable:getIsEnteredForInput is isEntered and isControlled).
    if type(v.getIsEnteredForInput) == "function" and not v:getIsEnteredForInput() then return end
    -- Compare only the sets whose presence test a rebuild ran (an action missing from the
    -- modDesc is skipped by reconcile, so its test never runs and its answer stays nil).
    local regA, regS = self._rateKeysRegistered, self._vrKeyRegistered
    if regA == nil and regS == nil then return end
    local a = SoilFertilityManager.hasPlayerApplicator()
    local sv = SoilFertilityManager.hasSensorVehicle()
    if (regA == nil or a == regA) and (regS == nil or sv == regS) then
        self._rateKeyAsked = nil
        return
    end
    local want = (a and "A" or "-") .. (sv and "S" or "-")
    if self._rateKeyAsked == want then return end
    self._rateKeyAsked = want
    local root = v.rootVehicle or v
    if type(root.requestActionEventUpdate) == "function" then
        root:requestActionEventUpdate()
    end
end

--- True while onVariableRateInput has a vehicle to act on (getSensorVehicle above).
---@return boolean
function SoilFertilityManager.hasSensorVehicle()
    return getSensorVehicle() ~= nil
end

local function showSensorMsg(name, on)
    local stateKey = on and "sf_sensor_state_on" or "sf_sensor_state_off"
    local txt = name .. ": " .. SoilL10n.tr(stateKey, on and "ON" or "OFF")
    if g_currentMission and g_currentMission.hud and g_currentMission.hud.showBlinkingWarning then
        g_currentMission.hud:showBlinkingWarning(txt, 2000)
    end
end

-- ── System 3: Variable Rate input callback ─────────────────

function SoilFertilityManager:onVariableRateInput()
    local vehicle = getSensorVehicle()
    if not vehicle or not self.sensorManager then return end
    local newState = self.sensorManager:toggleVariableRate(vehicle.id)
    showSensorMsg(SoilL10n.tr("sf_var_rate_label", "Variable Rate"), newState)
    SoilLogger.debug("[VariableRate] %s for vehicle %d", newState and "ON" or "OFF", vehicle.id)
end


--- Helper function to determine if a vehicle is a fertilizer applicator (sprayer, spreader, planter)
--- This includes vehicles with spec_sprayer or vehicles with fill units whose SUPPORTED fill types
--- include any type belonging to the mod's SPREADER or SPRAYER categories.
---
--- FIX (Issue #1 / Issue #2):
---   Previously this checked fillUnit.fillTypeIndex (the *currently loaded* fill type) and
---   workArea:getIsActive() (only true while physically working a field). Both are always wrong
---   at vehicle-enter time:
---     - fillTypeIndex is 0/FT_UNKNOWN when the spreader is empty → category check fails → no rate UI
---     - getIsActive() is always false at enter time → entire spreader branch was dead code
---   The fix iterates fillUnit.supportedFillTypes (the static set of types the fill unit can hold,
---   registered at mission load time) and removes the isWorkAreaActive gate entirely.
---   This correctly identifies spreaders as fertilizer applicators regardless of their current
---   fill level, which also resolves the fill-acceptance detection used downstream.
---@param vehicle table The vehicle object to check
---@return boolean True if the vehicle is a fertilizer applicator, false otherwise.
function SoilFertilityManager.isFertilizerApplicator(vehicle)
    if not vehicle then
        return false
    end

    -- Only cache positive results. Caching false during mission load (before
    -- specializations initialize) permanently marks implements as non-applicators
    -- for the entire session. Re-evaluate until we get a confirmed true.
    if vehicle._sfIsApplicator == true then
        return true
    end

    local isApplicator = false

    -- Fast path: check for dedicated applicator specializations.
    -- All of these are set at vehicle load time and are always reliable even when empty.
    --   spec_sprayer              → liquid sprayers (Patriot 50, anhydrous applicators, etc.)
    --   spec_manureSpreader       → solid/liquid manure spreaders, lime spreaders
    --   spec_slurryTanker         → slurry / liquid manure tankers
    --   spec_limeSpreader         → dedicated lime spreader spec (some mods)
    --   spec_fertilizingCultivator  → cultivators that also apply fertilizer/herbicide
    --   spec_fertilizingSowingMachine → seeders that apply starter fertilizer in-furrow
    --   spec_manureBarrel         → backpack/small barrel sprayers
    if vehicle.spec_sprayer
    or vehicle.spec_manureSpreader
    or vehicle.spec_slurryTanker
    or vehicle.spec_limeSpreader
    or vehicle.spec_fertilizingCultivator
    or vehicle.spec_fertilizingSowingMachine
    or vehicle.spec_manureBarrel then
        isApplicator = true
    else
        -- Slow path: applicators whose specialization we don't directly recognize.
        -- Checks whether any supported fill type is one our system tracks in FERTILIZER_PROFILES.
        --
        -- IMPORTANT guard: also require spec_workArea.
        -- All implements that ACTIVELY apply material to the ground have spec_workArea
        -- (sprayers, spreaders, cultivators, seeders). Transport wagons, grain trailers,
        -- overload belts, and auger wagons do NOT have spec_workArea even when they
        -- support fill types like LIME or POTASH (e.g., via category mods like
        -- FS25_0_THDefaultTypes adding LIME to the BULK fill type category).
        -- This guard eliminates false positives from transport equipment.
        if vehicle.spec_workArea and vehicle.spec_fillUnit and g_fillTypeManager then
            local fillUnits = vehicle.spec_fillUnit.fillUnits
            if fillUnits then
                for _, fillUnit in ipairs(fillUnits) do
                    if fillUnit.supportedFillTypes then
                        for fillTypeIndex, supported in pairs(fillUnit.supportedFillTypes) do
                            if supported then
                                local ft = g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
                                if ft and ft.name and SoilConstants.FERTILIZER_PROFILES[ft.name] then
                                    isApplicator = true
                                    break
                                end
                            end
                        end
                    end
                    if isApplicator then break end
                end
            end
        end
    end

    vehicle._sfIsApplicator = isApplicator
    return isApplicator
end

SoilFertilityManager.LOAD_STATE = {
    NONE = "NONE", PENDING_RETRY = "PENDING_RETRY", VALID = "VALID",
    INVALID_CONFIRMED = "INVALID_CONFIRMED", UNAVAILABLE = "UNAVAILABLE",
}

--- True while the saved soilData.xml is unresolved (unreadable now, being retried, confirmed
--- invalid, or out of retries): nothing may overwrite it. self.soilLoadState is written by the
--- loader. Only an unset, NONE or VALID state may write; every other value, including one this
--- build does not know, refuses, because an unrecognised state is not permission to overwrite.
---@return boolean
function SoilFertilityManager:isSoilWriteLatched()
    if self._soilLoadClosed then return true end
    local state, states = self.soilLoadState, SoilFertilityManager.LOAD_STATE
    local soil = self.soilSystem
    if type(soil) == "table" and type(soil._cutterDisplacedEvidence) == "table"
        and next(soil._cutterDisplacedEvidence) ~= nil then return true end
    if type(soil) == "table" and type(soil.fieldData) == "table" then
        for _, field in pairs(soil.fieldData) do
            if type(field) == "table" and type(field._cutterDeferredCuts) == "table" then
                for _, cut in ipairs(field._cutterDeferredCuts) do
                    if type(cut) ~= "table" or cut.authority == "MALFORMED" then return true end
                end
            end
        end
    end
    local scan = type(soil) == "table" and soil._fieldScanState
    return scan == "NEW_FIELDS" or scan == "HELD"
        or state ~= nil and state ~= states.NONE and state ~= states.VALID
end

-- The standalone scalar snapshot (SF #1187). A career whose fine checkpoint must ride soilData.xml
-- saves the two as one image: this writer stamps soilData.snapshot with an sg2 label over the "s2"
-- projection, then the fine-grid owner appends its checkpoint carrying that label. STAGED means the
-- fine-grid owner reopened the written staging file and verified the label and both halves.
-- UNVERIFIED means a claimed attempt did not reach that. The promoted file is authenticated by the
-- owner's own FINAL window, not by this writer.
SoilFertilityManager.SNAPSHOT_STATE = { NONE = "NONE", STAGED = "STAGED", UNVERIFIED = "UNVERIFIED" }

-- Table fields, not file locals: the offline harness joins sources into one chunk with a 200 local limit.
SoilFertilityManager.SNAPSHOT_KEYS = { stamp = "soilData.snapshot", native = "soilData.nativeSave", projection = "s2" }

function SoilFertilityManager._releaseWrapper(wrapper)
    if type(wrapper) == "table" and type(wrapper.delete) == "function" then pcall(wrapper.delete, wrapper) end
end

--- The fine-grid owner could not classify the career. Only state the owners publish is read, never a
--- caller flag. Nothing was ever loaded: the original is preserved, nothing is written. A loaded
--- legacy or new career under StockGuard's boundary, which the fine-grid owner cannot lease, keeps
--- the released scalar only write. Everything else stays refused.
---@return table|nil plan
---@return string|nil reason
---@return string|nil detail
function SoilFertilityManager:_unclassifiedRoute(need, detail)
    if self.soilLoadState == nil then return nil, "SCALAR_NOT_LOADED", tostring(detail) end
    if SoilFertilityManager._joinedLegacyOnly(self, need, detail) then return { combined = false, route = "JOINED_LEGACY" } end
    return nil, "REQUIREMENT_UNKNOWN", tostring(detail)
end

--- The released JOINED legacy only career, proven by four independent facts: the classifier's exact
--- positive original legacy only answer (a nil class, never a write lease), a live JOINED boundary, a positive loader classification (a verified
--- legacy document or a new career) and no fine-grid registry or session. It never reads
--- StockGuard's state, never claims a lease, and a StateLedger career is not this route.
---@return boolean joined
function SoilFertilityManager:_joinedLegacyOnly(need, detail)
    if need ~= nil or detail ~= "BUNDLE_JOINED_ORIGINAL_LEGACY_ONLY" then return false end
    local native = SoilNativeSave
    local boundary = native ~= nil and native.current or nil
    if type(boundary) ~= "table" or boundary.mode ~= "JOINED" or boundary.closed then return false end
    local state, winner = self.soilLoadState, self.soilLoadWinner
    if state ~= "VALID" and state ~= "NONE" then return false end
    if winner ~= "XML" and winner ~= "NEW" then return false end
    local soil = self.soilSystem
    if type(soil) ~= "table" or soil.fineGridRegistry ~= nil then return false end
    if SoilFineGridSave == nil or type(SoilFineGridSave.status) ~= "function" then return false end
    local ran, status, reason = pcall(SoilFineGridSave.status, soil)
    return ran and status == "UNAVAILABLE" and reason == "BUNDLE_SESSION_UNAVAILABLE"
end

--- Which scalar path a save takes. The fine-grid owner classifies the career: REQUIRED means its
--- checkpoint must ride this document, NONE means a scalar only save, a verified idle owner's exact
--- OUT_OF_BOUNDARY defers the save, anything else is unknown and the save is refused. With no
--- fine-grid owner loaded, an unloaded manager inside our native boundary refuses as not loaded.
--- A career with evidence of fine-grid ownership also refuses. Older scalar-only saves still use
--- the plain route.
---@return table|nil plan  { combined = boolean }
---@return string|nil reason
---@return string|nil detail
function SoilFertilityManager:planSnapshotWrite()
    local fine = SoilFineGridSave
    if fine == nil then
        local native = SoilNativeSave
        local boundary = native ~= nil and native.current or nil
        if self.soilLoadState == nil and type(boundary) == "table" and boundary.mode == "OWN" then
            return nil, "SCALAR_NOT_LOADED", "FINE_GRID_OWNER_UNAVAILABLE"
        end
        local soil = self.soilSystem
        local participants = type(boundary) == "table" and rawget(boundary, "mission") == g_currentMission
            and rawget(boundary, "participants")
        if (type(soil) == "table" and (rawget(soil, "fineGridRegistry") ~= nil or rawget(soil, "_fineDailyNpkOwned") == true))
            or (type(participants) == "table" and rawget(participants, "soilFineGrid") ~= nil) then
            return nil, "REQUIREMENT_UNKNOWN", "FINE_GRID_OWNER_UNAVAILABLE"
        end
        return { combined = false }
    end
    if type(fine.standaloneRequirement) ~= "function" or type(fine.prepareOwnedStandaloneFineSnapshot) ~= "function"
        or type(fine.verifyOwnedStandaloneFineStage) ~= "function" or type(fine.readStandaloneScalarContent) ~= "function" then
        return nil, "SNAPSHOT_SEAM_INCOMPLETE"
    end
    local called, need, detail = pcall(fine.standaloneRequirement, g_currentMission, self.soilSystem)
    if not called then return nil, "REQUIREMENT_UNKNOWN", tostring(need) end
    if need == "NONE" then return { combined = false } end
    if need == nil and detail == "OUT_OF_BOUNDARY" then return nil, "OUT_OF_BOUNDARY" end
    if need ~= "REQUIRED" then return SoilFertilityManager._unclassifiedRoute(self, need, detail) end
    if SoilScalarSnapshot == nil or XMLFile == nil or type(XMLFile.wrap) ~= "function"
        or GroundConditionSave == nil or GroundConditionSave.current == nil then
        return nil, "SNAPSHOT_PATH_UNAVAILABLE"
    end
    -- Only a career save attempt carries the snapshot: any other save of such a career is deferred.
    if GroundConditionSave.current.pending == nil then return nil, "OUT_OF_BOUNDARY" end
    return { combined = true }
end

--- Reserve the fine-grid owner's one-use append for a paired save. Called once, right after the
--- requirement is established and before anything that can fail is prepared, so a claim taken here
--- and never fulfilled makes the owner withhold its companion files. The closure is kept by the caller
--- and never asked for again. A refusal (nil and a reason) took no claim and leaves the snapshot state
--- alone. A raise or a malformed answer may have taken one, so the snapshot is held unverified.
---@return function|nil append
---@return string|nil detail
function SoilFertilityManager:_reserveFineAppend()
    local states = SoilFertilityManager.SNAPSHOT_STATE
    local mission = g_currentMission
    local ran, append, why = pcall(SoilFineGridSave.prepareOwnedStandaloneFineSnapshot, mission, self.soilSystem, mission.missionInfo)
    if ran and append == nil then return nil, tostring(why) end
    if self.scalarSnapshot == nil then self.scalarSnapshot = { state = states.NONE } end
    self.scalarSnapshot.state = states.UNVERIFIED
    if not ran then return nil, tostring(append) end
    if type(append) ~= "function" then return nil, tostring(why) end
    return append
end

--- Stamp this save's snapshot label into the document being written, then hand the same document
--- to the append reserved for this save. Runs after every other encoder has written. The wrapper
--- over the writer's raw handle is released on every path; the raw handle stays the caller's.
---@param append function  the closure _reserveFineAppend returned for this save
---@return table|nil stamp  { label, generation, attemptId }
---@return string|nil reason  SNAPSHOT_STAMP_FAILED before the fine append is run, FINE_APPEND_FAILED from then on
---@return string|nil detail
function SoilFertilityManager:_stampSnapshot(xmlFile, append)
    local states = SoilFertilityManager.SNAPSHOT_STATE
    local keys = SoilFertilityManager.SNAPSHOT_KEYS
    local wrapper, appending, canPersist
    local ran, label, generation, attemptId, why = pcall(function()
        if type(append) ~= "function" then return nil, nil, nil, "FINE_APPEND_UNRESERVED" end
        local fine, ground = SoilFineGridSave, GroundConditionSave and GroundConditionSave.current
        local pending = ground and ground.pending
        local attempt = pending and pending.attemptId
        if type(attempt) ~= "number" or attempt < 1 or attempt % 1 ~= 0
            or getXMLInt(xmlFile, keys.native .. "#schema") ~= 2 or getXMLInt(xmlFile, keys.native .. "#attemptId") ~= attempt then
            return nil, nil, nil, "ATTEMPT_UNVERIFIED"
        end
        local made, wrap = pcall(XMLFile.wrap, xmlFile)
        if not made or type(wrap) ~= "table" then return nil, nil, nil, "WRAPPER_UNAVAILABLE" end
        wrapper = wrap
        local function project()
            local projection, _, _, version = fine.readStandaloneScalarContent(wrapper, keys.projection)
            if type(projection) == "string" and version == keys.projection then return projection end
        end
        local projection = project()
        if projection == nil then return nil, nil, nil, "PROJECTION_UNAVAILABLE" end
        local snap = self.scalarSnapshot
        local number, numberWhy = SoilScalarSnapshot.nextGeneration(self.snapshotLoadedGeneration, snap and snap.issued)
        if number == nil then return nil, nil, nil, numberWhy end
        if snap == nil then
            snap = { state = states.NONE }
            self.scalarSnapshot = snap
        end
        -- A number issued is spent even when this save fails below, so it is never issued twice.
        snap.issued = number
        local text, textWhy = SoilScalarSnapshot.labelFor(SoilScalarSnapshot.WINNER_STANDALONE, number, attempt, projection)
        if text == nil then return nil, nil, nil, textWhy end
        setXMLInt(xmlFile, keys.stamp .. "#generation", number)
        setXMLInt(xmlFile, keys.stamp .. "#attemptId", attempt)
        setXMLString(xmlFile, keys.stamp .. "#label", text)
        if getXMLInt(xmlFile, keys.stamp .. "#generation") ~= number or getXMLInt(xmlFile, keys.stamp .. "#attemptId") ~= attempt
            or getXMLString(xmlFile, keys.stamp .. "#label") ~= text then
            return nil, nil, nil, "STAMP_READBACK_MISMATCH"
        end
        if project() ~= projection then return nil, nil, nil, "PROJECTION_DRIFT" end
        appending = true
        local appended, appendedWhy, current = append(wrapper, text)
        if appended ~= true then return nil, nil, nil, tostring(appendedWhy) end
        canPersist = current
        if project() ~= projection then return nil, nil, nil, "PROJECTION_DRIFT" end
        return text, number, attempt
    end)
    SoilFertilityManager._releaseWrapper(wrapper)
    if ran and label ~= nil then
        local checked, current = pcall(canPersist)
        if not checked or current ~= true then return nil, "FINE_APPEND_FAILED", "CHECKPOINT_STANDALONE_UNAVAILABLE" end
        return { label = label, generation = generation, attemptId = attemptId }
    end
    return nil, appending and "FINE_APPEND_FAILED" or "SNAPSHOT_STAMP_FAILED", tostring(ran and why or label)
end

--- After saveXMLFile: the fine-grid owner reopens the written staging file itself and verifies the
--- label, the raw attempt and generation, the scalar content and its fine checkpoint, once per attempt.
--- The callbacks it is given are the pure label parser and matcher; it keeps them for its FINAL window.
---@return boolean verified
---@return string|nil reason
function SoilFertilityManager:_verifyStage(stamp)
    local authority = { parseLabel = SoilScalarSnapshot.parseLabel, matchesContent = SoilScalarSnapshot.matchesContent }
    local ran, verified = pcall(SoilFineGridSave.verifyOwnedStandaloneFineStage, g_currentMission, self.soilSystem,
        stamp.label, authority)
    if not ran then return false, "STAGE_VERIFY_RAISED" end
    if verified ~= true then return false, "STAGE_UNVERIFIED" end
    return true
end

--- False while this writer's last claimed snapshot is unverified, or the saved soil data is
--- unresolved. The fine-grid owner consults it before it mutates fine state on its own.
---@return boolean
function SoilFertilityManager:snapshotAllowsDaily()
    if SoilFertilityManager.isSoilWriteLatched(self) then return false end
    local snap = self.scalarSnapshot
    return snap == nil or snap.state ~= SoilFertilityManager.SNAPSHOT_STATE.UNVERIFIED
end

-- W1: the answers a pre-load stage attempt may give. Table fields, not file locals (the harness chunk limit).
SoilFertilityManager.QUARANTINE_STAGE = {
    VERIFIED = "QUARANTINE_STAGE_VERIFIED",
    RAISED = "QUARANTINE_STAGE_RAISED",
    UNVERIFIED = "QUARANTINE_STAGE_UNVERIFIED",
    REFUSALS = {
        QUARANTINE_SCOPE_UNAVAILABLE = true,
        QUARANTINE_ORIGINAL_UNVERIFIED = true,
        QUARANTINE_IO_UNAVAILABLE = true,
        QUARANTINE_STAGE_UNVERIFIED = true,
    },
}

--- A save made before the scalar load ran may ask the CD15 owner to stage a quarantine only copy of
--- a readable legacy original. The owner alone decides that and writes the file; this writes no soil
--- data, claims no save and elects nothing. The answer is a separate stage reason carried beside the
--- refused receipt, nil when the owner offers no such stage. A raise is contained, and only the
--- owner's own pair (true, VERIFIED) counts as verified; any other shape is unverified.
---@param missionInfo table|nil  the career mission info being saved
---@return string|nil stage
function SoilFertilityManager._stageUnloadedQuarantine(self, missionInfo)
    local owner = CD15Save
    if type(owner) ~= "table" or type(owner.stageUnloadedLegacyQuarantine) ~= "function" then return nil end
    local career = missionInfo or (g_currentMission and g_currentMission.missionInfo)
    local ran, staged, why = pcall(owner.stageUnloadedLegacyQuarantine, self, career)
    local answers = SoilFertilityManager.QUARANTINE_STAGE
    if not ran then return answers.RAISED end
    if staged == true and why == answers.VERIFIED then return answers.VERIFIED end
    if staged == false and type(why) == "string" and answers.REFUSALS[why] == true then return why end
    return answers.UNVERIFIED
end

--- [T16] Copy the soil files of the real save folder into the staging folder of a save, for a
--- session in which the soil system never started. Only the soil files are
--- copied (over a staged file of the same name), except the names in skip, which another owner
--- staged for this save and which stay as staged. Returns the number of files copied.
---@param stagingDir string  the folder this save is written to (missionInfo.savegameDirectory)
---@param skip table|nil  file names to leave alone, as a set
---@return number copied
function SoilFertilityManager:_carryForwardSoilFiles(stagingDir, skip)
    local mi = g_currentMission and g_currentMission.missionInfo
    if mi == nil or mi.savegameIndex == nil or getUserProfileAppPath == nil
       or Files == nil or Files.new == nil or copyFile == nil then
        SoilLogger.warning("saveSoilData: the saved soil files cannot be carried forward (no save index or file functions)")
        return 0
    end
    local liveDir = getUserProfileAppPath() .. "savegame" .. tostring(mi.savegameIndex)
    if liveDir == stagingDir then return 0 end
    local okList, files = pcall(Files.new, liveDir)
    if not okList or type(files) ~= "table" or type(files.files) ~= "table" then return 0 end
    local copied, failed, matched = 0, 0, 0
    for _, f in ipairs(files.files) do
        local name = f.filename
        if type(name) == "string" and not f.isDirectory
           and (name == "soilData.xml" or name == "soilDisease.xml" or name == "sfMaterialDown.xml"
                or name == "sfSpatialScouting.xml" or name:match("^sfSoilMap_.*%.grle$")) then
            matched = matched + 1
            -- Overwrite: this session never loaded soil data, so nothing staged under these
            -- names can be newer than the saved file.
            local target = stagingDir .. "/" .. name
            local okCopy, res = pcall(copyFile, liveDir .. "/" .. name, target, true)
            if okCopy and res ~= false and (fileExists == nil or fileExists(target)) then
                copied = copied + 1
            else
                failed = failed + 1
                SoilLogger.warning("saveSoilData: could not carry %s forward from %s", name, liveDir)
            end
        end
    end
    if matched == 0 then
        SoilLogger.warning("saveSoilData: no soil files found in %s to carry forward", liveDir)
    end
    SoilLogger.info("saveSoilData: %d soil file(s) carried forward from %s", copied, liveDir)
    return copied
end

--- Save soil data to XML file
--- Only runs on server in multiplayer, always in singleplayer
--- WHICH SAVE GENERATION OWNS A TREATMENT OPERATION.
---
--- An operation is owned by one career slot and one generation within it, and both must be
--- resolved from the savegame rather than from the record, because what a record claims is not
--- evidence of where it belongs (a malformed one may claim nothing at all).
---
---   careerId   the savegame slot, which is what makes two careers two careers. Slot 7 is
---              "savegame7". A record found in slot 7 that says it belongs to slot 3 is HELD.
---   generation increments when a DIFFERENT career takes over a slot that already held treatment
---              data. It does NOT increment per save: if it did, every ordinary reload would be
---              a generation mismatch and every record would be HELD. It is persisted at
---              soilData#treatmentGeneration and read straight back, so an ordinary save and
---              load keeps the same generation and the same ownership.
---
--- A MISSING GENERATION IS UNKNOWN, AND UNKNOWN IS RETURNED AS nil.
--- WORK-20261210-CHARLIE-ELECTED-GENERATION-RULING (Brian): "a missing generation at cold load is
--- unknown. A default 1 can coincide with an unrelated or older career using the same slot." This
--- used to default to 1, which is an assertion about ownership wearing a fallback's clothes: slot
--- 7 can be reused by a later career, and a defaulted 1 would make that career's history look
--- like it belonged to this one. So the only accepted sources are the ones the ruling allows:
---   1. the value this career's own save wrote, read straight back out of the savegame; or
---   2. the generation already established THIS SESSION for THIS SAME career instance.
--- Otherwise nil. What the incoming treatment block claims about itself is never a source.
---
--- Generation 1 is an INITIALIZATION, used only for a positively identified older career with no
--- treatment history at all. That decision is made at the save site, where "no history" is known,
--- not here.
---
---@param xmlFile table|nil  the savegame XML being read or written, for the stored generation
---@return string|nil careerId, number|nil generation  careerId is nil when the slot cannot be
---        established, which is reported rather than replaced with a made-up identity;
---        generation is nil when it is genuinely unknown
function SoilFertilityManager:resolveTreatmentScope(xmlFile)
    local mi = g_currentMission and g_currentMission.missionInfo
    local slot = mi and mi.savegameIndex
    if type(slot) ~= "number" or slot ~= math.floor(slot) or slot < 0 then
        -- No slot means no ownership can be established. Saying so is the whole point: an
        -- invented career id would make every record look like it belonged here.
        return nil, nil
    end
    local careerId = "savegame" .. string.format("%d", slot)
    local function valid(g)
        return type(g) == "number" and g == math.floor(g) and g >= 1
    end
    -- source 1: what this career's own save committed
    local generation = nil
    if xmlFile ~= nil then
        generation = getXMLInt(xmlFile, "soilData#treatmentGeneration")
    end
    if valid(generation) then return careerId, generation end
    -- source 2: what this session already established for THIS SAME career instance. Bound to the
    -- career, so a different slot cannot borrow it.
    if self.treatmentCareerId == careerId and valid(self.treatmentGeneration) then
        return careerId, self.treatmentGeneration
    end
    return careerId, nil
end

--- The generation to WRITE for this save. Separate from resolving one, because initializing a
--- career that has never had treatment data is a different decision from claiming to know the
--- generation of a career that has some.
---
--- Generation 1 is used only where the record is positively absent: no live store, nothing
--- quarantined, and nothing in the document. That is the "positively identified older career with
--- no treatment history" the ruling allows to initialize. Where there IS history and the
--- generation is unknown, nothing is stamped: writing 1 there would hand an unreadable record an
--- ownership it has not earned.
---
--- A LIVE STORE'S OWN generation counts as established, and the distinction matters. A store this
--- manager holds was either created by this career or adopted after decode had already matched it
--- against a known generation. Either way it is the save owner's own value, which is the first
--- source the ruling allows, and NOT a claim by an incoming block. Without this, a career writing
--- its first treatment record could never stamp a generation, so it could never read one back,
--- and its own history came home HELD with GENERATION_UNKNOWN forever.
---
--- A QUARANTINED payload's generation is never used here. That one IS an incoming claim, and the
--- ruling is explicit that what a block declares about itself establishes no authority.
---@return number|nil generation
function SoilFertilityManager:treatmentGenerationToWrite(hasRecord)
    local function valid(g)
        return type(g) == "number" and g == math.floor(g) and g >= 1
    end
    if valid(self.treatmentGeneration) then return self.treatmentGeneration end
    local store = self.treatmentOps
    if type(store) == "table" and valid(store.ownerGeneration) then return store.ownerGeneration end
    if hasRecord then return nil end
    return 1
end

-- A treatment subtree outside the known lossless shape keeps the original protected
-- for this manager's lifetime. A raw projection cannot prove it can replace that file.
-- Live chemical attempts use manager-owned tokens so replacing a hook owner
-- cannot make an in-progress application look saveable.
local activeChemicalSaveTokens=setmetatable({}, {__mode="k"})
function SoilFertilityManager._beginChemicalSaveFence(manager, claim)
    if type(manager)~="table" or type(claim)~="table" then return nil end
    local tokens=activeChemicalSaveTokens[manager]
    if tokens==nil then tokens={};activeChemicalSaveTokens[manager]=tokens end
    local token={}
    tokens[token]=claim
    return token
end
function SoilFertilityManager._endChemicalSaveFence(manager, token, claim)
    local tokens=activeChemicalSaveTokens[manager]
    if type(tokens)~="table" or tokens[token]~=claim then return false end
    tokens[token]=nil
    if next(tokens)==nil then activeChemicalSaveTokens[manager]=nil end
    return true
end

local protectedTreatmentOriginals=setmetatable({}, {__mode='k'})
local treatmentOriginalSources=setmetatable({}, {__mode='k'})

local function rememberTreatmentSource(manager,mission,info,path)
    if type(mission)=='table' and type(info)=='table' and type(path)=='string'
        and g_currentMission==mission and mission.missionInfo==info then
        treatmentOriginalSources[manager]={mission=mission,info=info,path=path,slot=info.savegameIndex}
    end
end

local function treatmentOriginalStillKnown(manager)
    local source=treatmentOriginalSources[manager]
    if source==nil then return true end
    local mission,info=source.mission,source.info
    local operation,read,open,close=SoilTreatmentOperation,fileExists,loadXMLFile,delete
    local known=type(operation)=='table' and operation.knownXML
    local soil=manager.soilSystem
    local function current()
        return treatmentOriginalSources[manager]==source and g_currentMission==mission
            and mission.missionInfo==info and info.savegameIndex==source.slot
            and g_SoilFertilityManager==manager and manager.soilSystem==soil
            and SoilTreatmentOperation==operation and operation.knownXML==known
            and fileExists==read and loadXMLFile==open and delete==close
    end
    if type(operation)~='table' or type(known)~='function' or type(read)~='function'
        or type(open)~='function' or type(close)~='function' or not current() then return false end
    local path=source.path..'/soilData.xml'
    local checked,present=pcall(read,path)
    if not checked or present~=true or not current() then return false end
    local opened,xml=pcall(open,'soilTreatmentOriginalCheck',path)
    if not opened or type(xml)~='number' or xml<=0 then return false end
    if not current() then pcall(close,xml);return false end
    local inspected,shapeKnown=pcall(known,xml,'soilData.treatmentOps')
    local closed,result=pcall(close,xml)
    return inspected and shapeKnown==true and closed and result~=false and current()
end

--- Saves to {savegame}/soilData.xml
---@param missionInfo table|nil  the career mission info being saved (its xmlFile takes
---       the MaterialDown marker, RSF-F215); defaults to the current mission's
---@return table receipt  { ok = true } only when soilData.xml was written and saveXMLFile
---       returned true; otherwise { ok = false, reason = <code> }. A refusal because nothing was
---       loaded (SCALAR_NOT_LOADED) may add quarantineStage, the CD15 owner's separate stage answer
---       (never a scalar save: ok stays false and no soil data is written). A system that never
---       started this session (T16) writes nothing and answers NOT_INITIALIZED, or SCALAR_NOT_LOADED
---       when nothing was loaded; either may add carried, the number of saved soil files copied
---       forward into the staging folder.
function SoilFertilityManager:saveSoilData(missionInfo)
    -- Legacy-only builds retain their original lifecycle when no fine owner is installed.
    if SoilFineGridSave == nil and type(self.soilSystem) == "table" and self.soilSystem.fineGridRegistry == nil
        and self.soilLoadState == nil and self.soilSystem._fieldScanState == nil then
        do
    if not SoilFertilityManager.legacyFineFilesAbsent(true) then
        self.soilLoadState = "UNAVAILABLE"
        return { ok = false, reason = "LATCHED" }
    end
    if not self.soilSystem then
        SoilLogger.error("saveSoilData: soilSystem is nil")
        return
    end
    if not g_currentMission or not g_currentMission.missionInfo then
        SoilLogger.error("saveSoilData: missionInfo is nil")
        return
    end

    local savegamePath = g_currentMission.missionInfo.savegameDirectory
    if not savegamePath then
        SoilLogger.error("saveSoilData: savegameDirectory is nil")
        return
    end

    -- [T16] A system that never initialized this session (the mod is off in the settings,
    -- or Precision Farming forced it off) never ran loadSoilData, so its fieldData is empty.
    -- Writing it would put an empty soilData.xml and empty value layers over the saved
    -- history. But the save is written to a staging folder and then replaces the save
    -- folder, so a file not written there is gone. Carry the saved files forward instead.
    if self.soilSystem.isInitialized ~= true then
        SoilLogger.info("saveSoilData: the soil system did not start this session, so the saved soil files are carried forward")
        self:_carryForwardSoilFiles(savegamePath)
        -- MaterialDown can already have an authenticated pending generation in the elected
        -- StateLedger even though this Soil session never initialized. Preserve its matching
        -- career marker before the native save replaces careerSavegame.xml; saveStore itself
        -- refuses incomplete, foreign or mismatched pending envelopes.
        if SoilMaterialDownBridge and self.soilSystem.materialDown then
            SoilMaterialDownBridge.saveFallback(self.soilSystem.materialDown, missionInfo)
        end
        return
    end

    -- Count fields with data
    local fieldCount = 0
    if self.soilSystem.fieldData then
        for _ in pairs(self.soilSystem.fieldData) do fieldCount = fieldCount + 1 end
    end

    -- A daily field pass updates both the scalar row and its map layers.
    -- Settle the admitted save before the first layer is persisted.
    if self.soilSystem._pendingDailyUpdate or self.soilSystem._dailyDeferred ~= nil then
        self.soilSystem:_flushDailyBacklog()
    end

    -- [MAINTENANCE row 137] The value maps first: the ground index's stamp goes into
    -- soilData.xml only after the membership, age and wetness layers all saved.
    local savedByKey = nil
    if self.soilSystem.valueMaps then
        -- [MAINTENANCE row 107] A membership index that took a refused write is
        -- reconciled from the truth before the layer files are written, so a save never
        -- persists a partial index. A ready index returns at once.
        local gcc = self.soilSystem.groundConditionCoordinator
        if gcc ~= nil and type(gcc.reconcileMembership) == "function" then
            pcall(gcc.reconcileMembership, gcc)
        end
        local _, byKey = self.soilSystem.valueMaps:saveToSavegame(savegamePath)
        savedByKey = byKey
    end
    local indexStamp = nil
    if SoilMaterialDownBridge ~= nil and type(savedByKey) == "table" and MaterialDown ~= nil and MaterialWetness ~= nil
       and savedByKey.groundMembership and savedByKey[MaterialDown.LAYER_KEY] and savedByKey[MaterialWetness.LAYER_KEY] then
        indexStamp = SoilMaterialDownBridge.saveGenerationFor(self.soilSystem.materialDown)
    end

    local xmlPath = savegamePath .. "/soilData.xml"
    local xmlFile = createXMLFile("soilData", xmlPath, "soilData")

    -- createXMLFile returns 0 when it cannot create the file, and 0 is true in Lua.
    if xmlFile ~= nil and xmlFile ~= 0 then
        self.soilSystem:saveToXMLFile(xmlFile, "soilData")
        -- FieldSentry (#651): persist the player's manual blacklist alongside soil data.
        if FieldSentry_API then FieldSentry_API.saveToXMLFile(xmlFile, "soilData.fieldSentry") end
        -- [SF-53 One Ground] Growth-credit small metadata rides the same soilData
        -- block; the dense cell truth is the two GRLE files SoilValueMaps writes.
        if self.growthCredit and type(self.growthCredit.saveToXMLFile) == 'function' then
            self.growthCredit:saveToXMLFile(xmlFile, "soilData.growthCredit")
        end
        -- [SF-78 One Ground] Growth-block hold metadata rides the same soilData
        -- block; the dense capture truth is the two GRLE files SoilValueMaps writes.
        if self.growthBlock and type(self.growthBlock.saveToXMLFile) == 'function' then
            self.growthBlock:saveToXMLFile(xmlFile, "soilData.growthBlock")
        end
        -- [SF-14 One Ground] Zone-yield receipt/fallback metadata rides the same
        -- soilData block; the dense capture truth is the yieldEfficiency GRLE file.
        if self.zoneYield and type(self.zoneYield.saveToXMLFile) == 'function' then
            self.zoneYield:saveToXMLFile(xmlFile, "soilData.zoneYield")
        end
        setXMLString(xmlFile, "soilData#lastSeenVersion", self.lastSeenVersion or "")
        if indexStamp ~= nil then
            setXMLString(xmlFile, SoilMaterialDownBridge.INDEX_STAMP_KEY, string.format("%.17g", indexStamp))
        end
        -- [GCC 6] The native save stamp, and this save's attempt when a boundary began one:
        -- the condition layers pair with the height image only through it.
        if GroundConditionSave ~= nil and GroundConditionSave.current ~= nil then
            local layersSaved = type(savedByKey) == "table" and MaterialDown ~= nil and MaterialWetness ~= nil
                and savedByKey.groundMembership == true and savedByKey[MaterialDown.LAYER_KEY] == true and savedByKey[MaterialWetness.LAYER_KEY] == true
            GroundConditionSave.current:stampSoilData(xmlFile, layersSaved)
        end
        -- [CD-15 1b] The local disease header (extensions.cd15Disease), the same one the
        -- StateLedger bridge carries; the cell tree itself is only in soilDisease.xml.
        if CD15Save ~= nil and CD15Save.current ~= nil then
            local okCd, errCd = pcall(CD15Save.current.writeHeaderXML, CD15Save.current, xmlFile)
            if not okCd then SoilLogger.warning("[CD15] header write failed: %s", tostring(errCd)) end
        end
        saveXMLFile(xmlFile)
        delete(xmlFile)
        SoilLogger.info("Soil data saved to %s (%d fields)", xmlPath, fieldCount)
    else
        SoilLogger.error("Failed to create XML file for save: %s", xmlPath)
    end

    -- [SF-43] MATERIAL DOWN's watermark + object sidecar. The age LAYER itself
    -- persists natively as one of the .grle files just written; only the small
    -- sidecar needs a home. No-ops when StateLedger is present (the ledger owns the
    -- state then, so nothing writes it twice).
    if SoilMaterialDownBridge and self.soilSystem.materialDown then
        SoilMaterialDownBridge.saveFallback(self.soilSystem.materialDown, missionInfo)
    end

    -- [D8] The sidecars that persist through StateLedger when it is present have an own
    -- file when it is not. Each call no-ops when the ledger owns the state.
    if SoilScoutingBridge and self.soilSystem.spatialScouting then
        SoilScoutingBridge.saveFallback(self.soilSystem.spatialScouting)
    end
    if SoilMaterialDownBridge and self.soilSystem.materialWetness then
        SoilMaterialDownBridge.saveWaterFallback(self.soilSystem.materialWetness)
    end
    if g_CompostManager ~= nil then
        g_CompostManager:saveFallback()
    end

        end
        return
    end
    if not self.soilSystem then
        SoilLogger.error("saveSoilData: soilSystem is nil")
        return { ok = false, reason = "NO_SYSTEM" }
    end
    if not g_currentMission or not g_currentMission.missionInfo then
        SoilLogger.error("saveSoilData: missionInfo is nil")
        return { ok = false, reason = "NO_MISSION" }
    end
    if self.soilSystem._chemicalDailyCapInvalid==true then
        return {ok=false,reason="CHEMICAL_CAP_UNVERIFIED"}
    end
    local capCheck=self.soilSystem._chemicalDailyCapsValid
    if type(capCheck)=="function" then
        local checked,valid=pcall(capCheck,self.soilSystem)
        if not checked or valid~=true then return {ok=false,reason="CHEMICAL_CAP_UNVERIFIED"} end
    end
    if activeChemicalSaveTokens[self]~=nil then
        return {ok=false,reason="TREATMENT_IN_PROGRESS"}
    end
    -- A live claimed application may have spent product or updated only part of
    -- its effect bundle. Refuse before map or XML writes until this exact claim
    -- has retired. A cold held/in-flight record is not itself a live claim.
    local hooks=HookManager
    local owner=type(hooks)=="table" and rawget(hooks,"_patriotLegacyCoordinator") or nil
    local claims=type(owner)=="table" and rawget(owner,"claims") or nil
    if type(claims)=="table" then
        for _,claim in pairs(claims) do
            if type(claim)=="table" and rawget(claim,"released")~=true
                and (rawget(claim,"manager")==self
                    or (self.treatmentOps~=nil and rawget(claim,"store")==self.treatmentOps)) then
                return {ok=false,reason="TREATMENT_IN_PROGRESS"}
            end
        end
    end
    -- A parsed in-memory image alone cannot protect the only original if a
    -- direct write succeeds but its final readback fails. Until an owner proves
    -- a separate recoverable original, refuse before any map or scalar writes.
    if self.treatmentCoverageImage~=nil or (self.treatmentCoverageDisposition=='HELD'
        and self.treatmentCoverageConflict==nil) then
        SoilLogger.error("saveSoilData: coverage recovery image has no verified independent original; refusing overwrite")
        return {ok=false,reason="COVERAGE_ORIGINAL_UNPROTECTED"}
    end
    if protectedTreatmentOriginals[self] then
        return {ok=false,reason="TREATMENT_ORIGINAL_UNPROTECTED"}
    end
    if not treatmentOriginalStillKnown(self) then
        protectedTreatmentOriginals[self]=true
        return {ok=false,reason="TREATMENT_ORIGINAL_UNPROTECTED"}
    end

    local savegamePath = g_currentMission.missionInfo.savegameDirectory
    if not savegamePath then
        SoilLogger.error("saveSoilData: savegameDirectory is nil")
        return { ok = false, reason = "NO_DIRECTORY" }
    end

    if SoilFertilityManager.isSoilWriteLatched(self) then
        SoilLogger.error("saveSoilData: refused, the saved soil data is unresolved (%s); nothing was written",
            tostring(self.soilLoadState))
        return { ok = false, reason = "LATCHED" }
    end

    -- Before anything is written: a career whose snapshot requirement is not established is not saved.
    local plan, planReason, planDetail = SoilFertilityManager.planSnapshotWrite(self)
    -- [T16] A system that never initialized this session (the mod is off in the settings,
    -- or Precision Farming forced it off) never ran loadSoilData, so its fieldData is empty.
    -- Writing it would put an empty soilData.xml and empty value layers over the saved
    -- history. If the engine replaces the save folder with the staging folder, a file not
    -- written there is gone; if it merges, the copy is harmless. Carry the saved files forward.
    local neverStarted = self.soilSystem.isInitialized ~= true
    if plan == nil then
        local quarantineStage = nil
        local carried = nil
        if planReason == "SCALAR_NOT_LOADED" then
            quarantineStage = SoilFertilityManager._stageUnloadedQuarantine(self, missionInfo)
            if neverStarted then
                -- A stage the CD15 owner took part in is the owner's: it may have written soilData.xml
                -- and its payload, and the verified quarantine requires the payload to stay unstaged.
                local answers = SoilFertilityManager.QUARANTINE_STAGE
                local ownerStaged = quarantineStage == answers.VERIFIED or quarantineStage == answers.RAISED
                    or quarantineStage == answers.UNVERIFIED
                carried = self:_carryForwardSoilFiles(savegamePath,
                    ownerStaged and { ["soilData.xml"] = true, ["soilDisease.xml"] = true } or nil)
            end
        end
        if planReason == "OUT_OF_BOUNDARY" then
            SoilLogger.info("saveSoilData: deferred to the next career save; nothing was written")
        elseif planReason == "SCALAR_NOT_LOADED" and quarantineStage == SoilFertilityManager.QUARANTINE_STAGE.VERIFIED then
            SoilLogger.warning("saveSoilData: no soil data was written, the saved soil data was never loaded this session (%s); a verified quarantine only copy of the original was staged",
                tostring(planDetail))
        elseif planReason == "SCALAR_NOT_LOADED" then
            SoilLogger.warning("saveSoilData: nothing was written, the saved soil data was never loaded this session (%s); the original is preserved",
                tostring(planDetail))
        else
            SoilLogger.error("saveSoilData: refused, the snapshot requirement is not established (%s %s); nothing was written",
                tostring(planReason), tostring(planDetail))
        end
        return { ok = false, reason = planReason, detail = planDetail, quarantineStage = quarantineStage, carried = carried }
    end

    -- A career that is classified but whose soil system never started has nothing to write. A paired one
    -- is refused without a copy: its files belong to the fine-grid owner's attempt, and no append is reserved.
    if neverStarted then
        if plan.combined then
            SoilLogger.warning("saveSoilData: the soil system did not start this session but the career is paired; nothing was written or carried")
            return { ok = false, reason = "NOT_INITIALIZED", detail = "PAIRED_CAREER" }
        end
        SoilLogger.info("saveSoilData: the soil system did not start this session, so the saved soil files are carried forward")
        return { ok = false, reason = "NOT_INITIALIZED", carried = self:_carryForwardSoilFiles(savegamePath) }
    end

    -- A paired career reserves the fine-grid owner's append before anything below can fail or raise.
    local reservation = nil
    if plan.combined then
        local reserved, reservedWhy = SoilFertilityManager._reserveFineAppend(self)
        if reserved == nil then
            SoilLogger.error("saveSoilData: refused, the fine checkpoint append could not be reserved (%s); nothing was written and the paired attempt is withheld",
                tostring(reservedWhy))
            return { ok = false, reason = "FINE_APPEND_UNRESERVED", detail = reservedWhy }
        end
        reservation = reserved
    end

    -- Count fields with data
    local fieldCount = 0
    if self.soilSystem.fieldData then
        for _ in pairs(self.soilSystem.fieldData) do fieldCount = fieldCount + 1 end
    end

    -- A daily field pass updates both the scalar row and its map layers.
    -- Settle the admitted save before the first layer is persisted.
    if self.soilSystem._pendingDailyUpdate or self.soilSystem._dailyDeferred ~= nil then
        self.soilSystem:_flushDailyBacklog()
    end

    -- [MAINTENANCE row 137] The value maps first: the ground index's stamp goes into
    -- soilData.xml only after the membership, age and wetness layers all saved.
    local savedByKey = nil
    if self.soilSystem.valueMaps then
        -- [MAINTENANCE row 107] A membership index that took a refused write is
        -- reconciled from the truth before the layer files are written, so a save never
        -- persists a partial index. A ready index returns at once.
        local gcc = self.soilSystem.groundConditionCoordinator
        if gcc ~= nil and type(gcc.reconcileMembership) == "function" then
            pcall(gcc.reconcileMembership, gcc)
        end
        local _, byKey = self.soilSystem.valueMaps:saveToSavegame(savegamePath)
        savedByKey = byKey
    end
    local indexStamp = nil
    if SoilMaterialDownBridge ~= nil and type(savedByKey) == "table" and MaterialDown ~= nil and MaterialWetness ~= nil
       and savedByKey.groundMembership and savedByKey[MaterialDown.LAYER_KEY] and savedByKey[MaterialWetness.LAYER_KEY] then
        indexStamp = SoilMaterialDownBridge.saveGenerationFor(self.soilSystem.materialDown)
    end
    if not treatmentOriginalStillKnown(self) then
        protectedTreatmentOriginals[self]=true
        return {ok=false,reason="TREATMENT_ORIGINAL_UNPROTECTED"}
    end

    local xmlPath = savegamePath .. "/soilData.xml"
    local coverageImage=self.treatmentCoverageImage
    local coverageImageText=type(coverageImage)=='table' and coverageImage.image or nil
    local coverageCareer,coverageGeneration=self.treatmentCareerId,self.treatmentGeneration
    local coverageMission,coverageInfo=g_currentMission,g_currentMission.missionInfo
    local function coverageImageCurrent()
        return self.treatmentCoverageImage==coverageImage and coverageImage.image==coverageImageText
            and self.treatmentCareerId==coverageCareer and self.treatmentGeneration==coverageGeneration
            and g_currentMission==coverageMission and coverageMission.missionInfo==coverageInfo
            and coverageInfo.savegameDirectory==savegamePath
    end
    local xmlFile = createXMLFile("soilData", xmlPath, "soilData")
    local receipt

    -- createXMLFile returns 0 when it cannot create the file, and 0 is true in Lua.
    if xmlFile ~= nil and xmlFile ~= 0 then
        local encoded, encodeErr = pcall(function()
            self.soilSystem:saveToXMLFile(xmlFile, "soilData")
            -- Declared row count: lets a loader tell a complete document from one cut at a row boundary.
            if type(self.soilSystem.fieldData) == "table" then
                local rows = 0
                for _, field in pairs(self.soilSystem.fieldData) do
                    if type(field) == "table" then rows = rows + 1 end
                end
                setXMLInt(xmlFile, "soilData#fieldCount", rows)
            end
            -- FieldSentry (#651): persist the player's manual blacklist alongside soil data.
            if FieldSentry_API then FieldSentry_API.saveToXMLFile(xmlFile, "soilData.fieldSentry") end
            -- [SF-53 One Ground] Growth-credit small metadata rides the same soilData
            -- block; the dense cell truth is the two GRLE files SoilValueMaps writes.
            if self.growthCredit and type(self.growthCredit.saveToXMLFile) == 'function' then
                self.growthCredit:saveToXMLFile(xmlFile, "soilData.growthCredit")
            end
            -- [SF-78 One Ground] Growth-block hold metadata rides the same soilData
            -- block; the dense capture truth is the two GRLE files SoilValueMaps writes.
            if self.growthBlock and type(self.growthBlock.saveToXMLFile) == 'function' then
                self.growthBlock:saveToXMLFile(xmlFile, "soilData.growthBlock")
            end
            -- [SF-14 One Ground] Zone-yield receipt/fallback metadata rides the same
            -- soilData block; the dense capture truth is the yieldEfficiency GRLE file.
            if self.zoneYield and type(self.zoneYield.saveToXMLFile) == 'function' then
                self.zoneYield:saveToXMLFile(xmlFile, "soilData.zoneYield")
            end
            -- Treatment operations ride the same soilData block. This is the SAFETY COPY: when
            -- the StateLedger is elected its delivered block is the load authority, so the same
            -- store is written there too and a transaction cannot exist on only one path.
            if SoilTreatmentOperation ~= nil then
                -- Carry a quarantined payload forward rather than dropping it: a record we
                -- cannot read is not a record we may destroy. The scope is passed because a
                -- held record may only ever be written back into the career and generation it
                -- was read from; without it, restoring an earlier career imported a later
                -- career's operations.
                local careerId = self.treatmentCareerId
                local generation = self.treatmentGeneration
                if careerId == nil then
                    careerId, generation = self:resolveTreatmentScope(xmlFile)
                    self.treatmentCareerId, self.treatmentGeneration = careerId, generation
                end
                local _, carried, scopeWhy = SoilTreatmentOperation.writeXMLCarrying(
                    xmlFile, "soilData.treatmentOps", self.treatmentOps, self.treatmentOpsHeld,
                    careerId, generation)
                if scopeWhy == "LIVE_AND_HELD_HISTORY_UNREPRESENTABLE" then
                    error(scopeWhy, 0)
                end
                if scopeWhy ~= nil and SoilLogger ~= nil then
                    -- Say it out loud. A held record that is not written is a record the player
                    -- keeps in its original file but will not see carried forward, and silence
                    -- here is how a save quietly stops preserving it.
                    SoilLogger.warning("saveSoilData: held treatment record not carried (%s)",
                        tostring(scopeWhy))
                end
                -- Stamp a generation only where we are entitled to. A career with no treatment
                -- history at all initializes at 1; a career that HAS history but whose generation
                -- is unknown stamps nothing, because writing 1 there would grant an unreadable
                -- record an ownership it has not earned
                -- (WORK-20261210-CHARLIE-ELECTED-GENERATION-RULING).
                local hasRecord = self.treatmentOps ~= nil or self.treatmentOpsHeld ~= nil
                local stampGeneration = self:treatmentGenerationToWrite(hasRecord)
                if stampGeneration ~= nil then
                    setXMLInt(xmlFile, "soilData#treatmentGeneration", stampGeneration)
                    self.treatmentGeneration = stampGeneration
                end
                self.treatmentOpsCarried = carried
            end
            if SoilTreatmentCoverageSave~=nil then
                if self.treatmentCoverageDisposition=='HELD' then
                    local ok,why
                    if self.treatmentCoverageImage~=nil then
                        if self.treatmentCoverageImage~=coverageImage or coverageImage.image~=coverageImageText
                            or self.treatmentCareerId~=coverageCareer or self.treatmentGeneration~=coverageGeneration then
                            error('COVERAGE_IMAGE_SCOPE_CHANGED',0)
                        end
                        ok,why=SoilTreatmentCoverageSave.writeImage(xmlFile,'soilData.treatmentCoverageHold',
                            self.treatmentCoverageImage,self.treatmentCareerId,self.treatmentGeneration)
                    else
                        ok,why=SoilTreatmentCoverageSave.writeConflict(xmlFile,'soilData.treatmentCoverage',
                            self.treatmentCoverageConflict,self.treatmentCareerId,self.treatmentGeneration)
                    end
                    if not ok then error('COVERAGE_HELD_'..tostring(why),0) end
                elseif self.treatmentCoverageLedgers~=nil then
                    local ok,why=SoilTreatmentCoverageSave.writeXML(xmlFile,'soilData.treatmentCoverage',
                        self.treatmentCoverageLedgers,self.treatmentCareerId,self.treatmentGeneration)
                    if not ok then error('COVERAGE_WRITE_'..tostring(why),0) end
                end
            elseif self.treatmentCoverageLedgers~=nil or self.treatmentCoverageDisposition=='HELD' then
                error('COVERAGE_CODEC_MISSING',0)
            end
            setXMLString(xmlFile, "soilData#lastSeenVersion", self.lastSeenVersion or "")
            if indexStamp ~= nil then
                setXMLString(xmlFile, SoilMaterialDownBridge.INDEX_STAMP_KEY, string.format("%.17g", indexStamp))
            end
            -- [GCC 6] The native save stamp, and this save's attempt when a boundary began one:
            -- the condition layers pair with the height image only through it.
            if GroundConditionSave ~= nil and GroundConditionSave.current ~= nil then
                local layersSaved = type(savedByKey) == "table" and MaterialDown ~= nil and MaterialWetness ~= nil
                    and savedByKey.groundMembership == true and savedByKey[MaterialDown.LAYER_KEY] == true and savedByKey[MaterialWetness.LAYER_KEY] == true
                local stamped = GroundConditionSave.current:stampSoilData(xmlFile, layersSaved, plan.combined or nil)
                if plan.combined and stamped ~= true then error("the ground stamp refused the paired attempt", 0) end
            end
            -- SAME-COMMIT EVIDENCE for the treatment record, taken AFTER the ground stamp because
            -- that is when the attempt id is in the document. The ground owner already writes a
            -- per-attempt id bound to this committed save, so the treatment block records the
            -- attempt it was written alongside and a later load can tell whether the two were
            -- committed by the SAME save or whether one of them is left over from another
            -- (WORK-20261210-CHARLIE-SAME-SLOT-AND-DIVERGENT-RECEIPTS). It is copied out of the
            -- document rather than read from the owner's private pending state, and it is treated
            -- as an opaque token: it evidences a commit, not a career.
            if SoilTreatmentOperation ~= nil
                and getXMLString(xmlFile, "soilData.treatmentOps#version") ~= nil then
                local attemptId = getXMLInt(xmlFile, "soilData.nativeSave#attemptId")
                if attemptId ~= nil then
                    SoilTreatmentOperation.writeCommitStamp(xmlFile, "soilData.treatmentOps",
                        attemptId)
                end
            end
            -- [CD-15 1b] The local disease header (extensions.cd15Disease), the same one the
            -- StateLedger bridge carries; the cell tree itself is only in soilDisease.xml.
            if CD15Save ~= nil and CD15Save.current ~= nil then
                local okCd, errCd = pcall(CD15Save.current.writeHeaderXML, CD15Save.current, xmlFile)
                if not okCd then SoilLogger.warning("[CD15] header write failed: %s", tostring(errCd)) end
            end
        end)
        if not encoded then
            delete(xmlFile)
            SoilLogger.error("Soil data NOT saved to %s: a participant raised while encoding (%s); saveXMLFile was not called",
                xmlPath, tostring(encodeErr))
            receipt = { ok = false, reason = "ENCODE_FAILED" }
        else
            local stamp, stampReason, stampDetail
            if plan.combined then stamp, stampReason, stampDetail = SoilFertilityManager._stampSnapshot(self, xmlFile, reservation) end
            if plan.combined and stamp == nil then
                delete(xmlFile)
                SoilLogger.error("Soil data NOT saved to %s: the snapshot step failed (%s: %s); saveXMLFile was not called",
                    xmlPath, tostring(stampReason), tostring(stampDetail))
                receipt = { ok = false, reason = stampReason, detail = stampDetail }
            elseif not treatmentOriginalStillKnown(self) then
                delete(xmlFile)
                protectedTreatmentOriginals[self]=true
                receipt={ok=false,reason="TREATMENT_ORIGINAL_UNPROTECTED"}
            else
                local called, wrote = pcall(saveXMLFile, xmlFile)
                delete(xmlFile)
                if not (called and wrote == true) then
                    SoilLogger.error("Soil data NOT saved to %s: saveXMLFile did not succeed (%s)", xmlPath, tostring(wrote))
                    receipt = { ok = false, reason = "SAVE_FAILED" }
                elseif coverageImage~=nil and (not coverageImageCurrent()
                    or SoilTreatmentCoverageSave==nil or not SoilTreatmentCoverageSave.verifyImageFile(
                        xmlPath,coverageImage,coverageCareer,coverageGeneration) or not coverageImageCurrent()) then
                    SoilLogger.error("Soil data save at %s: coverage image readback was not verified",xmlPath)
                    receipt = { ok = false, reason = "COVERAGE_IMAGE_UNVERIFIED" }
                elseif stamp == nil then
                    SoilLogger.info("Soil data saved to %s (%d fields)", xmlPath, fieldCount)
                    receipt = { ok = true }
                else
                    local verified, stageWhy = SoilFertilityManager._verifyStage(self, stamp)
                    if verified then
                        local snap = self.scalarSnapshot
                        snap.state = SoilFertilityManager.SNAPSHOT_STATE.STAGED
                        snap.label, snap.generation, snap.attemptId = stamp.label, stamp.generation, stamp.attemptId
                        SoilLogger.info("Soil data saved to %s (%d fields, snapshot generation %d)", xmlPath, fieldCount, stamp.generation)
                        receipt = { ok = true, snapshot = { label = stamp.label, generation = stamp.generation, attemptId = stamp.attemptId } }
                    else
                        SoilLogger.error("Soil data NOT confirmed at %s: the fine-grid owner could not verify the staged file (%s)",
                            xmlPath, tostring(stageWhy))
                        receipt = { ok = false, reason = "SNAPSHOT_STAGE_UNVERIFIED", detail = stageWhy }
                    end
                end
            end
        end
    else
        SoilLogger.error("Failed to create XML file for save: %s", xmlPath)
        receipt = { ok = false, reason = "CREATE_FAILED" }
    end

    -- [SF-43] MATERIAL DOWN's watermark + object sidecar. The age LAYER itself
    -- persists natively as one of the .grle files just written; only the small
    -- sidecar needs a home. No-ops when StateLedger is present (the ledger owns the
    -- state then, so nothing writes it twice).
    if SoilMaterialDownBridge and self.soilSystem.materialDown then
        SoilMaterialDownBridge.saveFallback(self.soilSystem.materialDown, missionInfo)
    end

    -- [D8] The sidecars that persist through StateLedger when it is present have an own
    -- file when it is not. Each call no-ops when the ledger owns the state.
    if SoilScoutingBridge and self.soilSystem.spatialScouting then
        SoilScoutingBridge.saveFallback(self.soilSystem.spatialScouting)
    end
    if SoilMaterialDownBridge and self.soilSystem.materialWetness then
        SoilMaterialDownBridge.saveWaterFallback(self.soilSystem.materialWetness)
    end
    if g_CompostManager ~= nil then
        g_CompostManager:saveFallback()
    end
    -- RECLAIM TREATMENT CAPACITY, but only after a CONFIRMED save and only under real pressure.
    -- A career records one row per work cycle and the store holds 4,096, so a long career can
    -- exhaust it and then every further pass is refused inside reserve with no row to explain it.
    -- The reclaim moves prior-day finished records into the lossless folded block beside them.
    --
    -- IT IS HERE, AFTER THE WRITE, ON PURPOSE. This save wrote every row including the ones about
    -- to be moved, so they are durable on disk at this moment; the reclaim is then in memory only
    -- and the block replacing them is written by the NEXT save. The file is therefore never less
    -- complete than memory, and a crash in between loses the reclaim rather than a record. It
    -- changes nothing on an unconfirmed receipt, nothing with a held record, and nothing while
    -- there is still room, so an ordinary save on an ordinary career does not reach past the
    -- first few checks. Every refusal leaves the records exactly as they are.
    if SoilChemicalCycleOwner ~= nil
        and type(SoilChemicalCycleOwner.reclaimAfterSave) == "function" then
        pcall(SoilChemicalCycleOwner.reclaimAfterSave, self, receipt)
    end
    return receipt
end

--- [GCC 6] "Don't show again" (SoilVersionDialog): persist lastSeenVersion alone, edited in
--- place in the save's existing soilData.xml, so the condition layers and the native save
--- stamp (soilData.nativeSave) stay exactly as the last native save paired them. Never
--- creates the file: a career not saved yet has none, and an empty one would end SF-76's
--- genesis eligibility; the value lands with the first save. Skipped while a native
--- save attempt is open; the value is in memory and lands with the next save.
---@return boolean written
function SoilFertilityManager:persistLastSeenVersion()
    local mi = g_currentMission and g_currentMission.missionInfo
    local dir = mi and mi.savegameDirectory
    if dir == nil or loadXMLFile == nil or fileExists == nil then return false end
    if GroundConditionSave ~= nil and GroundConditionSave.current ~= nil and GroundConditionSave.current.pending ~= nil then return false end
    local path = dir .. "/soilData.xml"
    if not fileExists(path) then return false end
    local xmlFile = loadXMLFile("soilDataVersion", path)
    if xmlFile == nil or xmlFile == 0 then return false end
    setXMLString(xmlFile, "soilData#lastSeenVersion", self.lastSeenVersion or "")
    local saved = saveXMLFile(xmlFile)
    delete(xmlFile)
    return saved ~= false
end

-- SF-76: does this save already carry soil data? A new save has neither a
-- soilData.xml nor a StateLedger soil block, so genesis may seed from terrain.
function SoilFertilityManager:_hasSavedSoilData()
    if SoilStateLedgerBridge ~= nil and SoilStateLedgerBridge.hasLedgerState ~= nil
        and SoilStateLedgerBridge.hasLedgerState() then
        return true
    end
    local path = g_currentMission and g_currentMission.missionInfo
        and g_currentMission.missionInfo.savegameDirectory
    if path == nil then return false end
    return fileExists(path .. "/soilData.xml")
end

-- SF-76: the deterministic per-save seed. The savegame directory path is the
-- save's stable identity across two loads of one save, so hashing it yields
-- the same seed twice (the byte-identical acceptance). Stable across reloads,
-- differs between saves.
local function genesisSeed(path)
    local seed = 0
    for i = 1, #path do seed = (seed * 31 + string.byte(path, i)) % 2147483647 end
    return seed
end

function SoilFertilityManager:_genesisSeed()
    local path = g_currentMission and g_currentMission.missionInfo
        and g_currentMission.missionInfo.savegameDirectory or ""
    local seed = 0
    for i = 1, #path do
        local c = string.byte(path, i)
        seed = (seed * 31 + c) % 2147483647
    end
    return seed
end

--- [SF-79] Read ONLY the root #sf79PHSchema marker from the soilData.xml safety
--- copy, for the StateLedger load path. Every ledger snapshot written before #982
--- lacks the key, so on that path the marker those same builds wrote into the
--- safety copy is the only proof that a save already had the positional contract.
--- A missing safety copy counts as UNMARKED (false): the only saves with a ledger
--- block and no soilData.xml are hand-edited or pre-marker ones, and for a
--- released player's pre-marker save the freeze is exactly what 3.B wants.
---@return boolean marked
function SoilFertilityManager:_readSoilXMLSchemaMarker()
    local savegamePath = g_currentMission and g_currentMission.missionInfo
        and g_currentMission.missionInfo.savegameDirectory
    if savegamePath == nil then return false end
    local xmlPath = savegamePath .. "/soilData.xml"
    if not fileExists(xmlPath) then return false end
    local xmlFile = loadXMLFile("soilDataSchemaMarker", xmlPath)
    -- loadXMLFile returns 0 when it cannot load the file, and 0 is true in Lua.
    if xmlFile == nil or xmlFile == 0 then return false end
    local marked = (getXMLInt(xmlFile, "soilData#sf79PHSchema") or 0) == 1
    delete(xmlFile)
    return marked
end

--- Resolve the treatment scope BEFORE the elected Ledger callback decodes anything.
---
--- WORK-20261210-CHARLIE-ELECTED-GENERATION-RULING permits two sources for a generation: one the
--- save owner has independently established and bound to this career instance and this load, or
--- one on the outer elected save record that the save owner binds to the same committed save. The
--- second needs the StateLedger owner to publish it and is not mine to add. This is the first:
--- the generation THIS career's own save committed, read from the soilData.xml safety copy, which
--- is on disk whether or not the Ledger is elected.
---
--- Without this, a cold elected load had no scope at all: decode skipped its career check and slot
--- 7 adopted slot 99's history, and a refused record could not be stamped so it vanished from the
--- next snapshot (George, RESULT-20261210-GEORGE-TREATMENT-LEDGER-COLD-RECOVERY). The pattern is
--- the one directly above: open the safety copy, take one value, close it.
---
--- Where the safety copy is missing or carries no generation, the generation stays UNKNOWN. That
--- is the honest answer and it makes a present history HELD rather than adopted.
function SoilFertilityManager:_resolveTreatmentScopeFromSafetyCopy()
    local careerId, generation = self:resolveTreatmentScope(nil)
    if careerId == nil then
        self.treatmentCareerId, self.treatmentGeneration = nil, nil
        return
    end
    if generation == nil then
        local savegamePath = g_currentMission and g_currentMission.missionInfo
            and g_currentMission.missionInfo.savegameDirectory
        local xmlPath = savegamePath ~= nil and (savegamePath .. "/soilData.xml") or nil
        if xmlPath ~= nil and fileExists(xmlPath) then
            local xmlFile = loadXMLFile("soilDataTreatmentScope", xmlPath)
            -- loadXMLFile returns 0 when it cannot load the file, and 0 is true in Lua.
            if xmlFile ~= nil and xmlFile ~= 0 then
                local stored = getXMLInt(xmlFile, "soilData#treatmentGeneration")
                delete(xmlFile)
                if type(stored) == "number" and stored == math.floor(stored) and stored >= 1 then
                    generation = stored
                end
            end
        end
    end
    self.treatmentCareerId, self.treatmentGeneration = careerId, generation
end

--- THE ONLY WAY A CALLER MAY OBTAIN A STORE TO ISSUE AGAINST.
---
--- WORK-20261210-CHARLIE-SAME-SLOT-AND-DIVERGENT-RECEIPTS: "Where independent identity or
--- same-commit evidence is unavailable, retain the evidence and hold issuing."
---
--- Why an accessor and not a field. A HELD record hands back no store, which stops anything being
--- credited FROM it. That is NOT the same as stopping a reissue: a caller holding no store can
--- make a fresh one and reserve the same pass again, because the history that would have refused
--- the replay is precisely the thing we declined to load. "No authority" and "no reissue" are two
--- different guarantees and I had only built the first. The replay guard lives in the history, so
--- an unresolved history cannot provide it, and the only honest answer is to refuse to issue at
--- all until it is resolved.
---
--- So: while any treatment record is unresolved, this returns nil and a reason, and a caller must
--- not spray. It is not advisory. Barry's contract says reserve is reached through here.
---@return table|nil store, string|nil reason  nil store ALWAYS means do not issue
--- CLASSIFICATION MUST HAVE COMPLETED. A nil disposition is "the load has not said yet", and that
--- is not permission. WORK-20261210-CHARLIE-ISSUE-BEFORE-CLASSIFICATION: with the career and
--- generation known, the disposition nil and no loaded store, the first version of this accessor
--- minted and installed an empty store, because the guard read
---     if disp ~= nil and disp ~= ABSENT then refuse end
--- which skips itself when disp is nil. That is the same inert-gate shape as the career and
--- generation checks inside decode, and it is the third time today the same mistake has cost me:
--- an unknown value silently behaving like the permissive one. Every check here is written so that
--- the ONLY way through is a value that was positively established.
function SoilFertilityManager:treatmentStoreForIssue()
    if SoilTreatmentOperation == nil then return nil, "MODULE_UNAVAILABLE" end
    local D = SoilTreatmentOperation.DISPOSITION
    -- An unresolved record outranks everything else, including a store we might also be holding:
    -- if the two disagree we do not know which history is real.
    if self.treatmentOpsHeld ~= nil then
        return nil, "RECORD_UNRESOLVED_" .. tostring(self.treatmentOpsReason or "HELD")
    end
    local disp = self.treatmentOpsDisposition
    if disp == nil then return nil, "CLASSIFICATION_PENDING" end
    if disp == D.held then
        return nil, "RECORD_UNRESOLVED_" .. tostring(self.treatmentOpsReason or "HELD")
    end
    -- The load itself has to have finished in a state that permits a write, or we would be issuing
    -- against a history nobody has established. NONE and VALID are the completed loads.
    local states = SoilFertilityManager.LOAD_STATE
    local loadState = self.soilLoadState
    if loadState ~= nil and loadState ~= states.NONE and loadState ~= states.VALID then
        return nil, "LOAD_UNRESOLVED_" .. tostring(loadState)
    end
    if SoilFertilityManager.isSoilWriteLatched(self) then return nil, "LOAD_LATCHED" end
    -- Ownership has to be established before anything is issued, or the operation we mint cannot
    -- be placed either.
    if self.treatmentCareerId == nil then return nil, "CAREER_UNKNOWN" end
    if self.treatmentGeneration == nil then return nil, "GENERATION_UNKNOWN" end
    local store = self.treatmentOps
    if store ~= nil then
        -- An existing store is only usable where the load positively classified it as one we may
        -- use. OK is a complete history; UNKNOWN is an interrupted one, which is adopted on
        -- purpose so its outstanding operation can be seen and refuses its own replay. ABSENT
        -- counts only for a store THIS accessor initialized from that very absence: the
        -- disposition still correctly records what the load found, and the flag records that we
        -- are the ones who started the history, so the second call does not refuse the store the
        -- first call just created.
        local mine = self._treatmentOpsInitialized == store
        if disp ~= D.ok and disp ~= D.unknown and not (disp == D.absent and mine) then
            return nil, "RECORD_UNRESOLVED_" .. tostring(disp)
        end
        return store, nil
    end
    -- No store: only a POSITIVELY established empty history may create one.
    if disp ~= D.absent then return nil, "RECORD_UNRESOLVED_" .. tostring(disp) end
    store = SoilTreatmentOperation.newStore(self.treatmentCareerId, self.treatmentGeneration)
    if store == nil then return nil, "STORE_NOT_CREATED" end
    self.treatmentOps = store
    self._treatmentOpsInitialized = store
    return store, nil
end

--- The treatment history in the soilData.xml safety copy, read as a SECOND OPINION before the
--- elected block is believed about absence.
---
--- BUILD-20261210-CHARLIE-SAFETY-COPY-CONFLICT (George, through the normal manager): save a
--- completed spray to XML, then cold load an elected Ledger block with no treatmentOps. The block
--- is the load authority, so its silence was read as ABSENT, the manager kept nothing, and the
--- next ordinary save overwrote the only receipt of that spray with nothing.
---
--- ABSENT is a positive claim: this career never treated anything. One source being silent is not
--- evidence for it while the other source holds a record. So the elected block's absence is only
--- legacy absence when the safety copy is empty too; otherwise the two disagree, and a
--- disagreement is held, not resolved by whichever source happened to be asked.
---@return string|nil disposition, table|nil raw, string|nil reason  nil disposition when there is
---        no safety copy to consult at all, which is different from one that says nothing
function SoilFertilityManager:_readTreatmentSafetyCopy()
    if SoilTreatmentOperation == nil then
        protectedTreatmentOriginals[self]=true
        return 'HELD',nil,'TREATMENT_READER_UNAVAILABLE',false
    end
    local mission=g_currentMission
    local info=mission and mission.missionInfo
    local savegamePath=info and info.savegameDirectory
    local slot,soil=info and info.savegameIndex,self.soilSystem
    local function current()
        return g_currentMission==mission and mission~=nil and mission.missionInfo==info
            and info~=nil and info.savegameDirectory==savegamePath and info.savegameIndex==slot
            and self.soilSystem==soil and g_SoilFertilityManager==self
    end
    if savegamePath == nil then
        protectedTreatmentOriginals[self]=true
        return 'HELD',nil,'TREATMENT_PATH_UNAVAILABLE',false
    end
    local xmlPath = savegamePath .. "/soilData.xml"
    local checked,present=pcall(fileExists,xmlPath)
    if not checked or type(present)~='boolean' or not current() then
        protectedTreatmentOriginals[self]=true
        return 'HELD',nil,'TREATMENT_PRESENCE_UNKNOWN',false
    end
    if not present then return nil, nil, nil end
    local opened,xmlFile=pcall(loadXMLFile,"soilDataTreatmentSecondOpinion",xmlPath)
    -- loadXMLFile returns 0 when it cannot load the file, and 0 is true in Lua.
    if not opened or type(xmlFile)~='number' or xmlFile<=0 then
        protectedTreatmentOriginals[self]=true
        return 'HELD',nil,'TREATMENT_ORIGINAL_UNREADABLE',false
    end
    if not current() then
        pcall(delete,xmlFile);protectedTreatmentOriginals[self]=true
        return 'HELD',nil,'TREATMENT_SCOPE_CHANGED',false
    end
    rememberTreatmentSource(self,mission,info,savegamePath)
    local known=SoilTreatmentOperation.knownXML
    local inspected,shapeKnown=false,false
    if type(known)=='function' then inspected,shapeKnown=pcall(known,xmlFile,'soilData.treatmentOps') end
    shapeKnown=inspected==true and shapeKnown==true and current()
    if not shapeKnown then protectedTreatmentOriginals[self]=true end
    local read,disp,_,why=pcall(SoilTreatmentOperation.readXML,
        xmlFile, "soilData.treatmentOps", self.treatmentCareerId, self.treatmentGeneration)
    if not read then disp,why='HELD','TREATMENT_READ_FAILED';protectedTreatmentOriginals[self]=true end
    if not shapeKnown and disp~=SoilTreatmentOperation.DISPOSITION.held then
        disp,why=SoilTreatmentOperation.DISPOSITION.held,'XML_SHAPE_UNVERIFIED'
    end
    local raw = nil
    if disp ~= SoilTreatmentOperation.DISPOSITION.absent then
        local captured,value=pcall(SoilTreatmentOperation.readRawXML,xmlFile,"soilData.treatmentOps")
        if captured then raw=value end
        if type(raw)~='table' then shapeKnown=false;protectedTreatmentOriginals[self]=true end
    end
    local closed,result=pcall(delete,xmlFile)
    if not closed or result==false or not current() then
        protectedTreatmentOriginals[self]=true
        return 'HELD',nil,'TREATMENT_SCOPE_CHANGED',false
    end
    return disp, raw, why, shapeKnown
end

function SoilFertilityManager:_readCoverageSafetyCopy()
    local info=g_currentMission and g_currentMission.missionInfo
    local dir=info and info.savegameDirectory
    if SoilTreatmentCoverageSave==nil or dir==nil then return 'UNAVAILABLE' end
    local path=dir..'/soilData.xml'
    if not fileExists(path) then return 'ABSENT' end
    local xml=loadXMLFile('soilCoverageSecondOpinion',path)
    if xml==nil or xml==0 then return 'UNAVAILABLE' end
    local imageOK,imageState=pcall(SoilTreatmentCoverageSave.readImage,xml,'soilData.treatmentCoverageHold',
        self.treatmentCareerId,self.treatmentGeneration)
    if not imageOK or imageState~='ABSENT' then delete(xml);return 'HELD',nil,'IMAGE_HELD_OR_UNREADABLE' end
    local ok,disp,ledgers,why=pcall(SoilTreatmentCoverageSave.readXML,xml,'soilData.treatmentCoverage',
        self.treatmentCareerId,self.treatmentGeneration)
    delete(xml)
    if not ok then return 'UNAVAILABLE' end
    return disp,ledgers,why
end

local legacyLoadAttempts = setmetatable({}, { __mode = "k" })
local freshCareerRefusalLogged = setmetatable({}, { __mode = "k" })
local soilLoadWitnesses = setmetatable({}, { __mode = "k" })
local coverageElectionProofs = setmetatable({}, { __mode = "k" })
local pendingLoads = {
    cold = setmetatable({}, { __mode = "k" }),
    startup = setmetatable({}, { __mode = "k" }),
}
local pairedGridOwner = SoilFineGridSave
local comparePairedSnapshots = pairedGridOwner and pairedGridOwner.sameStandaloneColdSnapshot

function SoilFertilityManager:getSoilLoadWitness()
    return soilLoadWitnesses[self]
end

-- Clear staged startup and detached read authority before teardown callbacks.
function SoilFertilityManager:_closeSoilLoad()
    self._soilLoadClosed = true
    coverageElectionProofs[self] = nil
    freshCareerRefusalLogged[self] = nil
    local startup = pendingLoads.startup[self]
    pendingLoads.cold[self], pendingLoads.startup[self], soilLoadWitnesses[self] = nil, nil, nil
    if startup ~= nil and startup.soil._newFieldScan == startup.ticket then
        local soil = startup.soil
        soil.genesisActive = false
        soil._newFieldScan, soil._fieldScanState, soil.fieldsScanPending = nil, "HELD", false
    end
end

local observedLegacyOriginals = setmetatable({}, { __mode = "k" })

local function legacyLoadScope(manager, mission, info)
    local ledger = SoilStateLedgerBridge
    return {
        mission = mission, info = info, server = g_server, slot = info.savegameIndex,
        path = info.savegameDirectory, soil = manager.soilSystem, ledger = ledger,
        ledgerActive = ledger and ledger.active, ledgerDelivered = ledger and ledger.delivered,
        ledgerState = ledger and ledger.pendingState,
    }
end

local function sameLegacyLoadScope(manager, attempt)
    local mission, info, ledger = attempt.mission, attempt.info, attempt.ledger
    return not manager._soilLoadClosed and g_currentMission == mission and g_server == attempt.server
        and mission.missionInfo == info and info.savegameIndex == attempt.slot
        and info.savegameDirectory == attempt.path and manager.soilSystem == attempt.soil
        and SoilStateLedgerBridge == ledger
        and (ledger == nil or ledger.active == attempt.ledgerActive
            and ledger.delivered == attempt.ledgerDelivered and ledger.pendingState == attempt.ledgerState)
end

-- Authority is minted only by the completed manager-owned load below. It is
-- tied to the exact career, load witness, selected backend and ledger object.
function SoilFertilityManager:coverageElectionCurrent()
    local proof=coverageElectionProofs[self]
    if proof==nil then return false end
    if self~=g_SoilFertilityManager or g_server==nil
        or not sameLegacyLoadScope(self,proof.attempt) or soilLoadWitnesses[self]~=proof.witness
        or self.soilLoadState~='VALID' or self.soilLoadWinner~=proof.winner
        or self.treatmentCoverageDisposition~='OK' or self.treatmentCoverageLedgers~=proof.ledgers
        or self.treatmentCareerId~=proof.career or self.treatmentGeneration~=proof.generation then
        coverageElectionProofs[self]=nil
        return false
    end
    return true
end

local function canUseLegacyXML(manager, attempt, expectedFreshDirectory)
    if attempt.ledgerActive then
        if type(attempt.ledger.emptyReadVerified) ~= "function" then
            return false, "LEDGER_EMPTY_READ_CHECK_MISSING"
        end
        local ok, verified, verifyReason = pcall(
            attempt.ledger.emptyReadVerified, attempt.mission, expectedFreshDirectory)
        if not ok or verified ~= true then
            if expectedFreshDirectory ~= nil and type(verifyReason) == "string" then
                return false, verifyReason
            end
            return false, expectedFreshDirectory ~= nil and "LEDGER_EMPTY_READ_UNVERIFIED_FRESH_PATH"
                or "LEDGER_EMPTY_READ_UNVERIFIED"
        end
    end
    if not sameLegacyLoadScope(manager, attempt) then return false, "LEGACY_LOAD_SCOPE_CHANGED" end
    return true
end

-- FS25 deliberately gives a genuinely new career no savegameDirectory while
-- its first world is loading. The dedicated-server path reaches this callback
-- too, but unlike the desktop loading screen it may not bind a directory until
-- the first ordinary save. Accept that state as NEW only when the engine says
-- the selected career is invalid/new, the native owner independently resolves
-- the same slot directory, and every Soil original at that destination is
-- positively absent. A valid saved career with missing layers never enters this
-- route; it remains unresolved rather than being mistaken for a clean start.
local function freshCareerWithoutDirectory(manager, attempt)
    local function refused(reason)
        return nil, nil, reason
    end
    local mission, info = attempt.mission, attempt.info
    local native = SoilNativeSave
    local boundary = native and native.current
    local identity = boundary and boundary.careerIdentity
    local resolver = type(FSCareerMissionInfo) == "table" and FSCareerMissionInfo.getSavegameDirectory
    local maps, fineSave, fileProbe = SoilValueMaps, SoilFineGridSave, fileExists
    local layers = maps and maps.LAYER_DEFS
    local slot = info and info.savegameIndex
    if g_server == nil then return refused("SERVER_UNAVAILABLE") end
    if g_currentMission ~= mission or mission.missionInfo ~= info then return refused("MISSION_SCOPE_CHANGED") end
    if info.isValid ~= false then return refused("CAREER_NOT_CONFIRMED_NEW") end
    if info.savegameDirectory ~= nil then return refused("CAREER_DIRECTORY_ALREADY_BOUND") end
    if type(slot) ~= "number" or slot < 1 or slot % 1 ~= 0 then return refused("CAREER_SLOT_INVALID") end
    if type(resolver) ~= "function" then return refused("CAREER_DIRECTORY_RESOLVER_MISSING") end
    if info.getSavegameDirectory ~= resolver then return refused("CAREER_DIRECTORY_RESOLVER_MISMATCH") end
    if type(boundary) ~= "table" or boundary.mission ~= mission or boundary.closed
        or boundary.attempt ~= nil or (boundary.mode ~= "OWN" and boundary.mode ~= "JOINED") then
        return refused("NATIVE_SAVE_OWNER_UNAVAILABLE")
    end
    if type(identity) ~= "table" or identity.info ~= info or identity.index ~= slot
        or SoilNativeSave ~= native then return refused("NATIVE_CAREER_IDENTITY_MISMATCH") end

    local okPath, resolved = pcall(resolver, info, slot)
    if not okPath then return refused("CAREER_DIRECTORY_RESOLVER_FAILED") end
    if type(resolved) ~= "string" or resolved == "" then return refused("CAREER_DIRECTORY_UNAVAILABLE") end
    local directory = resolved:gsub("\\", "/"):gsub("/+$", "")
    local identityDirectory = type(identity.directory) == "string"
        and identity.directory:gsub("\\", "/"):gsub("/+$", "") or nil
    if directory == "" then return refused("CAREER_DIRECTORY_INVALID") end
    if identityDirectory ~= directory then return refused("NATIVE_CAREER_DIRECTORY_MISMATCH") end

    local server, mapId = g_server, info.mapId
    local function current(allowFirstJoinedSave, context)
        local firstJoinedSave = allowFirstJoinedSave == true and info.isValid == true
            and info.savegameDirectory == nil and type(context) == "table"
            and context.mission == mission and context.careerSave == info and context.ownBoundary ~= true
            and type(context.attemptId) == "number" and context.attemptId >= 1
            and context.attemptId % 1 == 0 and type(context.results) == "table"
            and type(context.stagingDirectory) == "string"
            and context.stagingDirectory:gsub("\\", "/"):gsub("/+$", "") ~= directory
            and type(context.controller) == "table"
            and rawget(context.controller, "currentSavegame") == info
            and rawget(context.controller, "isSavingGame") == true
            and boundary.mode == "JOINED" and boundary.mission == mission and not boundary.closed
            and native.current == boundary and boundary.careerIdentity == identity
        if g_server ~= server or server == nil or g_currentMission ~= mission or mission.missionInfo ~= info
            or info.savegameIndex ~= slot or info.isValid ~= false and not firstJoinedSave or info.savegameDirectory ~= nil
            or info.getSavegameDirectory ~= resolver or info.mapId ~= mapId
            or SoilNativeSave ~= native or native.current ~= boundary or boundary.mission ~= mission
            or boundary.closed or boundary.attempt ~= nil or boundary.careerIdentity ~= identity
            or identity.info ~= info or identity.index ~= slot
            or type(identity.directory) ~= "string"
            or identity.directory:gsub("\\", "/"):gsub("/+$", "") ~= directory
            or type(FSCareerMissionInfo) ~= "table" or FSCareerMissionInfo.getSavegameDirectory ~= resolver then
            return false
        end
        if SoilValueMaps ~= maps or SoilFineGridSave ~= fineSave or fileExists ~= fileProbe
            or maps == nil or maps.LAYER_DEFS ~= layers then return false end
        local checked, now = pcall(resolver, info, slot)
        return checked and type(now) == "string"
            and now:gsub("\\", "/"):gsub("/+$", "") == directory
    end
    if not current() then return refused("NATIVE_SCOPE_CHANGED_DURING_CHECK") end
    local legacyOK, legacyReason = canUseLegacyXML(manager, attempt, directory)
    if not legacyOK then return refused(legacyReason) end
    if not current() then return refused("NATIVE_SCOPE_CHANGED_AFTER_LEDGER_CHECK") end

    local companions, companionsCurrent
    local companionProbe = SoilFertilityManager.probeOriginalSoilCompanions
    if type(companionProbe) == "function" then
        companions, companionsCurrent = companionProbe(mission, attempt.soil, directory)
    end
    if companions ~= false then return refused("SOIL_COMPANION_PRESENT_OR_UNKNOWN") end
    if type(companionsCurrent) ~= "function" or not current() or not companionsCurrent() then
        return refused("SOIL_COMPANION_SCOPE_UNVERIFIED")
    end

    if type(layers) ~= "table" or fileProbe == nil then return refused("SOIL_LAYER_CATALOG_UNAVAILABLE") end
    -- FS25 can create careerSavegame.xml as an invalid/new header before the
    -- first ordinary save. info.isValid == false above is the engine's
    -- new/invalid signal; the header itself is not a Soil original. Continue
    -- requiring positive absence of soilData.xml and every persisted Soil map.
    local files = { "soilData.xml" }
    for _, layer in ipairs(layers) do
        if type(layer) ~= "table" then return refused("SOIL_LAYER_CATALOG_INVALID") end
        if layer.ephemeral == true then
            if layer.file ~= nil then return refused("EPHEMERAL_LAYER_HAS_FILE") end
        elseif type(layer.file) == "string" and layer.file ~= "" then
            files[#files + 1] = layer.file
        else
            return refused("PERSISTED_LAYER_FILENAME_INVALID")
        end
    end
    for _, name in ipairs(files) do
        if not current() then return refused("NATIVE_SCOPE_CHANGED_DURING_FILE_CHECK") end
        local checked, present = pcall(fileProbe, directory .. "/" .. name)
        if not checked then return refused("SOIL_FILE_PROBE_FAILED") end
        if present ~= false then return refused("SOIL_ORIGINAL_PRESENT_OR_UNKNOWN:" .. name) end
        if not current() then return refused("NATIVE_SCOPE_CHANGED_AFTER_FILE_CHECK") end
    end
    if current() then return directory, current end
    return refused("NATIVE_SCOPE_CHANGED_AT_COMPLETION")
end

-- Internal inspection seam for the same production fresh-career source closure
-- used by loadSoilData. Kept on the manager owner so the native transition can
-- be exercised without substituting a permissive freshCurrent callback.
SoilFertilityManager._freshCareerWithoutDirectory = freshCareerWithoutDirectory

-- Consume the original raw handle while it is still owned by this load. The
-- wrapper is only a view and must be released before the caller closes the raw
-- handle. A recovered candidate does not release the scalar write latch.
local function prepareStandaloneColdLoad(manager, raw, attempt)
    local stamp, save, wrapper = SoilScalarSnapshot, SoilFineGridSave, XMLFile
    local ground, native = GroundConditionSave, SoilNativeSave
    local owner = native and native.current
    local condition = ground and ground.current
    local groundId = "soilGroundCondition"
    local participants, groundSpec = owner and owner.participants, condition and condition.spec
    if attempt.ledgerActive or g_SoilFertilityManager ~= manager or type(stamp) ~= "table"
        or type(save) ~= "table" or type(save.reopenStandaloneFineSnapshot) ~= "function"
        or type(wrapper) ~= "table" or type(wrapper.wrap) ~= "function"
        or type(participants) ~= "table" or type(groundSpec) ~= "table" or ground.PARTICIPANT_ID ~= groundId
        or condition.mission ~= attempt.mission or rawget(participants, groundId) ~= groundSpec then return nil end
    local wrap, reopen, decode = wrapper.wrap, save.reopenStandaloneFineSnapshot, attempt.soil.decodeStandaloneScalarXML
    local parseLabel, matchesContent = stamp.parseLabel, stamp.matchesContent
    local witness, beforeFields, beforeRegistry = soilLoadWitnesses[manager], attempt.soil.fieldData, attempt.soil.fineGridRegistry
    local function sameOwner()
        return sameLegacyLoadScope(manager, attempt) and soilLoadWitnesses[manager] == witness
            and attempt.soil.fieldData == beforeFields and attempt.soil.fineGridRegistry == beforeRegistry
            and g_SoilFertilityManager == manager and SoilScalarSnapshot == stamp and SoilFineGridSave == save
            and save.reopenStandaloneFineSnapshot == reopen and XMLFile == wrapper and wrapper.wrap == wrap
            and stamp.parseLabel == parseLabel and stamp.matchesContent == matchesContent
            and SoilNativeSave == native and native.current == owner and GroundConditionSave == ground
            and ground.current == condition and ground.PARTICIPANT_ID == groundId and condition.spec == groundSpec
            and owner.participants == participants and rawget(participants, groundId) == groundSpec
            and attempt.soil.decodeStandaloneScalarXML == decode
    end
    if type(decode) ~= "function" or not sameOwner() then return nil end
    local opened, xml = pcall(wrap, raw)
    if not opened or type(xml) ~= "table" or type(xml.delete) ~= "function" then return nil end
    local dispose = xml.delete
    local checked, candidate = pcall(function()
        if rawget(xml, "noDeletion") ~= true or type(xml.getHandle) ~= "function" or xml:getHandle() ~= raw or not sameOwner() then
            return nil
        end
        local registry, state, origin, readScalar, label, current = reopen(attempt.mission, xml, nil, stamp, attempt.soil)
        if registry == nil or state ~= "CURRENT" or type(readScalar) ~= "function" or type(label) ~= "string"
            or type(current) ~= "function" or not sameOwner() then return nil end
        local scalar = readScalar(function(image) return decode(attempt.soil, image) end)
        if type(scalar) ~= "table" or not current() or not sameOwner() then return nil end
        local retired = false
        return { scalar = scalar, registry = registry, origin = origin, label = label,
            current = function()
                if not retired then retired = not (sameOwner() and current() and sameOwner()) end
                return not retired
            end }
    end)
    -- The real XMLFile.wrap sets noDeletion. A foreign wrapper must not
    -- be allowed to consume the caller's original raw handle.
    if rawget(xml, "noDeletion") ~= true then return nil end
    local closed, result = pcall(dispose, xml)
    if checked and candidate ~= nil and closed and result ~= false and candidate.current() and sameOwner() then
        return candidate
    end
end

local function readLegacySoilXML(self, xmlFile, attempt)
    local hasRoot
    if type(hasXMLProperty) == "function" then
        local inspected, present = pcall(hasXMLProperty, xmlFile, "soilData")
        if inspected then hasRoot = present end
    end
    if not sameLegacyLoadScope(self, attempt) then return end
    if hasRoot ~= true then return hasRoot end
    rememberTreatmentSource(self,g_currentMission,g_currentMission and g_currentMission.missionInfo,attempt.path)
    local treatmentShapeKnown=type(SoilTreatmentOperation)=='table'
        and type(SoilTreatmentOperation.knownXML)=='function'
        and SoilTreatmentOperation.knownXML(xmlFile,'soilData.treatmentOps')
    if not treatmentShapeKnown then protectedTreatmentOriginals[self]=true end
    local probe = hasXMLProperty
    local sawFine, fine = pcall(probe, xmlFile, "soilData.fineCheckpoint")
    local sawStamp, stamp = pcall(probe, xmlFile, "soilData.snapshot")
    if not sawFine or not sawStamp or hasXMLProperty ~= probe
        or not sameLegacyLoadScope(self, attempt) then return end
    if fine == true and stamp == true then
        return true, nil, nil, nil, prepareStandaloneColdLoad(self, xmlFile, attempt)
    end
    if fine ~= false or stamp ~= false then return end
    local soil = attempt.soil
    local count, loadedFields, roster = soil:loadFromXMLFile(xmlFile, "soilData")
    -- FieldSentry (#651): restore the manual blacklist (no-op if none saved).
    if FieldSentry_API then FieldSentry_API.loadFromXMLFile(xmlFile, "soilData.fieldSentry") end
    -- [SF-53 One Ground] Restore the growth-credit small metadata (the GRLE
    -- pair already restored inside valueMaps:initialize). The bank stays
    -- PENDING_VALIDATION until current-session membership/fruit validation.
    if self.growthCredit and type(self.growthCredit.loadFromXMLFile) == 'function' then
        self.growthCredit:loadFromXMLFile(xmlFile, "soilData.growthCredit")
    end
    -- [SF-78 One Ground] Restore the growth-block hold metadata (the GRLE
    -- pair already restored inside valueMaps:initialize). The capture stays
    -- PENDING_VALIDATION until current-session membership/fruit validation.
    if SoilTreatmentOperation ~= nil then
        -- ELECTION IS THE CALLER'S DECISION, NOT RE-TESTED HERE. loadLegacySoilData handles a
        -- delivered block first and RETURNS on every branch of it, so reaching this function is
        -- itself the evidence that the Ledger did not deliver and the XML is the authority.
        --
        -- There used to be a `delivered` guard here reading SoilStateLedgerBridge.pendingState.
        -- The manager battery reported the mutant that deletes it as a SURVIVOR, which is how I
        -- found it was dead: unreachable, because the caller has already returned. It was also a
        -- latent hazard worth removing rather than declaring equivalent, because it tested
        -- pendingState ALONE rather than the attempt's own election facts. A pendingState
        -- lingering while ledgerActive and ledgerDelivered were false would have suppressed this
        -- read on a path where the XML IS the authority, and the career's history would have come
        -- back ABSENT with nothing quarantined: the same "believe one source's silence" defect as
        -- everything else in this group, arriving through dead code that had become live.
        --
        -- WHO OWNS THESE OPERATIONS. Resolved BEFORE the read, because the scope is what decides
        -- whether a record on disk belongs to the career being loaded. These two fields were
        -- referenced here and assigned nowhere, so the career and generation checks inside decode
        -- were reading nil and skipping themselves: a gate that looked like a check and was not
        -- one (REVIEW-20261210-CHARLIE-SOIL-CAREER-CHECKPOINT).
        self.treatmentCareerId, self.treatmentGeneration = self:resolveTreatmentScope(xmlFile)
        local disp, store, why = SoilTreatmentOperation.readXML(
            xmlFile, "soilData.treatmentOps", self.treatmentCareerId, self.treatmentGeneration)
        if not treatmentShapeKnown and disp~=SoilTreatmentOperation.DISPOSITION.held then
            disp,store,why=SoilTreatmentOperation.DISPOSITION.held,nil,'XML_SHAPE_UNVERIFIED'
        end
        self.treatmentOpsDisposition, self.treatmentOpsReason = disp, why
        if SoilTreatmentCoverageSave~=nil then
            local imageState,image,imageWhy=SoilTreatmentCoverageSave.readImage(xmlFile,'soilData.treatmentCoverageHold',
                self.treatmentCareerId,self.treatmentGeneration)
            local cd,ledgers,cwhy,conflict
            if imageState~='ABSENT' then
                cd,cwhy='HELD',imageWhy
            else
                cd,ledgers,cwhy,conflict=SoilTreatmentCoverageSave.readXML(xmlFile,'soilData.treatmentCoverage',
                    self.treatmentCareerId,self.treatmentGeneration)
                if cd=='HELD' and conflict==nil then
                    image=SoilTreatmentCoverageSave.captureImage(xmlFile,'soilData.treatmentCoverageHold',
                        self.treatmentCareerId,self.treatmentGeneration)
                end
            end
            self.treatmentCoverageDisposition,self.treatmentCoverageLedgers,self.treatmentCoverageReason=cd,ledgers,cwhy
            self.treatmentCoverageConflict=conflict
            self.treatmentCoverageImage=image
        end
        -- ABSENT is a genuine old save: keep nothing and claim nothing. HELD and UNKNOWN are
        -- NOT adopted as a working store either; the reason is kept so the caller can see it.
        if disp == SoilTreatmentOperation.DISPOSITION.ok
            or disp == SoilTreatmentOperation.DISPOSITION.unknown then
            -- UNKNOWN is adopted so its outstanding operations can be seen and resolved;
            -- restored operations are never consumable.
            self.treatmentOps = store
            self.treatmentOpsHeld = nil
        else
            self.treatmentOps = nil
            self.treatmentOpsHeld = nil
            if disp == SoilTreatmentOperation.DISPOSITION.held then
                -- Quarantined and STAMPED with the scope it was read under, so the next save
                -- can only put it back where it came from.
                local raw = SoilTreatmentOperation.readRawXML(xmlFile, "soilData.treatmentOps")
                if raw ~= nil then
                    self.treatmentOpsHeld = SoilTreatmentOperation.quarantine(
                        raw, self.treatmentCareerId, self.treatmentGeneration)
                end
            end
        end
    end
    if self.growthBlock and type(self.growthBlock.loadFromXMLFile) == 'function' then
        self.growthBlock:loadFromXMLFile(xmlFile, "soilData.growthBlock")
    end
    -- [SF-14 One Ground] Restore the zone-yield receipt/fallback metadata
    -- (the yieldEfficiency GRLE already restored inside valueMaps:initialize).
    -- Receipts stay PENDING_VALIDATION until a current plan arrives.
    if self.zoneYield and type(self.zoneYield.loadFromXMLFile) == 'function' then
        self.zoneYield:loadFromXMLFile(xmlFile, "soilData.zoneYield")
    end
    self.lastSeenVersion = getXMLString(xmlFile, "soilData#lastSeenVersion") or ""
    -- [CD-15 1b] The local disease header of this backend (the restore decides once
    -- the native barrier has also passed).
    if CD15Save ~= nil then CD15Save.noteLoadedXML(xmlFile) end
    return hasRoot, count, loadedFields, roster
end

local observedLegacyCompanions = setmetatable({}, { __mode = "k" })

-- NEW requires positive absence of all prior Soil companions at the original
-- career. An observed companion stays evidence for this load owner and slot.
function SoilFertilityManager.probeOriginalSoilCompanions(mission, soil, directory)
    if g_currentMission ~= mission or type(soil) ~= "table" or type(directory) ~= "string" then return nil end
    local path = directory:gsub("\\", "/"):gsub("/+$", "")
    if path == "" then return nil end
    local info, server = mission.missionInfo, g_server
    local slot = info and info.savegameIndex
    local save, disease, probe = SoilFineGridSave, CD15Save, fileExists
    local diseaseOwner = disease and disease.current
    local observedDisease = diseaseOwner and diseaseOwner.evidenceAtInstall
    local readFine = save and save.fineSidecarPresence
    local function current()
        return g_currentMission == mission and g_server == server and mission.missionInfo == info
            and (info == nil or info.savegameIndex == slot)
            and SoilFineGridSave == save and CD15Save == disease and fileExists == probe
            and (save == nil or save.fineSidecarPresence == readFine)
            and (disease == nil or disease.current == diseaseOwner)
            and (diseaseOwner == nil or diseaseOwner.evidenceAtInstall == observedDisease)
    end
    local prior = observedLegacyCompanions[soil]
    if prior ~= nil and prior.mission == mission and prior.info == info and prior.slot == slot and prior.path == path then
        return true, current
    end
    local function remember()
        observedLegacyCompanions[soil] = { mission = mission, info = info, slot = slot, path = path }
        return true, current
    end
    if diseaseOwner ~= nil and diseaseOwner.mission == mission and observedDisease == true
        and type(diseaseOwner.loadedDir) == "string"
        and diseaseOwner.loadedDir:gsub("\\", "/"):gsub("/+$", "") == path then return remember() end
    local function readPresence(name)
        local checked, present = pcall(probe, path .. "/" .. name)
        if checked and type(present) == "boolean" then return present end
    end
    local payload, seal
    if save == nil then
        -- Older or partially loaded packages can still leave these names.
        payload, seal = readPresence("soilFineGrid.xml"), readPresence("soilFineGridSeal.xml")
    elseif type(readFine) == "function" then
        local checked
        checked, payload, seal = pcall(readFine, path)
        if not checked then return nil end
    else
        return nil
    end
    local savedDisease, savedGround = readPresence("soilDisease.xml"), readPresence("soilGroundConditionCompletion.xml")
    if not current() then return nil end
    if payload == true or seal == true or savedDisease == true or savedGround == true then return remember() end
    if payload == false and seal == false and savedDisease == false and savedGround == false then return false, current end
end

local function loadLegacySoilData(self, attempt)
    local save, soil = SoilFineGridSave, attempt.soil
    local mission, native = attempt.mission, SoilNativeSave
    local owner = native and native.current
    local missionLedger, globalLedger = rawget(mission, "stateLedger"), g_stateLedger
    local function newOriginalAuthorityCurrent()
        return sameLegacyLoadScope(self, attempt)
            and rawget(mission, "stateLedger") == missionLedger and g_stateLedger == globalLedger
            and (attempt.ledgerActive or missionLedger == nil and globalLedger == nil)
            and SoilNativeSave == native and (native and native.current) == owner
            and (owner == nil or owner.mission ~= mission or owner.attempt == nil)
    end
    local completeLegacyLoad, legacyOwnerCurrent
    if save ~= nil and type(save.beginLegacyLoad) == "function" then
        completeLegacyLoad, legacyOwnerCurrent = save.beginLegacyLoad(attempt.mission, soil)
    end
    local ledger = attempt.ledger

    -- A delivered Soil block is the save winner. A settled empty Ledger
    -- delegates to the existing XML safety copy.
    if attempt.ledgerActive and attempt.ledgerDelivered and attempt.ledgerState ~= nil then
        observedLegacyOriginals[self] = true
        local xmlRootMarked = self:_readSoilXMLSchemaMarker()
        -- BEFORE the elected callback decodes: establish who owns the treatment history. The
        -- bridge cannot do this for itself, because by the time it runs there is no handle on the
        -- safety copy that holds the committed generation.
        self:_resolveTreatmentScopeFromSafetyCopy()
        if not sameLegacyLoadScope(self, attempt) then return "UNAVAILABLE" end
        local applied, soilBlock, roster, currentReceipt = ledger.applyState(self, xmlRootMarked)
        local fieldCount = 0
        if soil.fieldData then
            for _ in pairs(soil.fieldData) do fieldCount = fieldCount + 1 end
        end
        if applied then SoilLogger.info("Applied the StateLedger Soil candidate (%d fields)", fieldCount) end
        -- #1275 (R-149): a field whose packed zone cells could not be read from the
        -- ledger block takes its cells from the soilData.xml safety copy instead of
        -- from field averages. applySoilStateTable marks those fields, so this opens
        -- nothing on a healthy load. It has to run HERE, before completeLegacyLoad
        -- publishes the witness, because everything downstream of that reads zone data
        -- as settled. The legacy-only branch calls this in its own tail; this is the
        -- elected path's equivalent, under the same load-owner guard, so a stale
        -- attempt cannot reopen the safety copy for a career it no longer owns.
        if applied and sameLegacyLoadScope(self, attempt) then
            self:_restoreZoneCellsFromXML()
        end
        if applied and type(currentReceipt) == "function" and attempt.path
            and sameLegacyLoadScope(self, attempt) and currentReceipt() then
            if completeLegacyLoad then completeLegacyLoad("LEDGER", soilBlock, roster) end
            return "VALID", "LEDGER"
        end
        return "UNAVAILABLE"
    end

    if not attempt.path then
        local freshDirectory, freshCurrent, freshRefusal = freshCareerWithoutDirectory(self, attempt)
        if freshDirectory ~= nil then
            if save == nil or type(save.beginLegacyLoad) ~= "function" then return "UNAVAILABLE" end
            completeLegacyLoad, legacyOwnerCurrent = save.beginLegacyLoad(
                attempt.mission, soil, freshDirectory, freshCurrent)
            if type(completeLegacyLoad) ~= "function" or type(legacyOwnerCurrent) ~= "function"
                or not sameLegacyLoadScope(self, attempt) or not freshCurrent() then return "UNAVAILABLE" end
            SoilLogger.info("loadSoilData: native career %d is positively new; Soil originals are absent at its resolved destination",
                attempt.slot)
            if CD15Save ~= nil then CD15Save.noteLoadedHeader(nil, "NONE") end
            if soil._fieldScanState ~= "WAITING_FOR_LOAD" or type(soil.scanFields) ~= "function" then
                return "UNAVAILABLE"
            end
            local witness = soilLoadWitnesses[self]
            local ticket = {}
            local function decisionCurrent()
                return soilLoadWitnesses[self] == witness and self.soilSystem == soil
                    and self.soilLoadState == "NONE" and self.soilLoadWinner == "NEW"
                    and soil._fieldScanState == "NEW_FIELDS" and soil._newFieldScan == ticket
            end
            local function sameBoot()
                return decisionCurrent() and newOriginalAuthorityCurrent() and freshCurrent()
            end
            local function release()
                local owned = pendingLoads.startup[self]
                if owned ~= nil and owned.ticket == ticket then pendingLoads.startup[self] = nil end
            end
            ticket.isCurrent = function()
                return sameBoot() and legacyOwnerCurrent()
            end
            ticket.verify = function(scanCompleted, scanRows)
                if not sameBoot() or not legacyOwnerCurrent() then return false end
                if scanCompleted then
                    if type(scanRows) ~= "table" then return false end
                    local roster = save.captureLegacyRoster(soil.fieldData, scanRows)
                    if roster == nil or completeLegacyLoad("NEW", nil, roster) ~= true then
                        ticket.retire()
                        return false
                    end
                    release()
                    return true
                end
                soil.genesisSeed, soil.genesisActive = genesisSeed(freshDirectory), true
                return true
            end
            ticket.retire = function()
                release()
                if decisionCurrent() then
                    soilLoadWitnesses[self] = {}
                    self.soilLoadState, self.soilLoadWinner, soil.genesisActive = "UNAVAILABLE", nil, false
                end
            end
            return "NONE", "NEW", nil, ticket
        end
        if not freshCareerRefusalLogged[self] then
            freshCareerRefusalLogged[self] = true
            SoilLogger.warning("loadSoilData: fresh-career admission held (%s)",
                tostring(freshRefusal or "FRESH_ADMISSION_UNCLASSIFIED"))
        end
        if CD15Save ~= nil then CD15Save.noteLoadedHeader(nil, "NONE") end
        return "UNAVAILABLE"
    end

    local xmlPath = attempt.path .. "/soilData.xml"
    local present = fileExists(xmlPath)
    if present == true then observedLegacyOriginals[self] = true end
    if not sameLegacyLoadScope(self, attempt) then return "UNAVAILABLE" end
    local ledgerPending = attempt.ledgerActive and not attempt.ledgerDelivered
    if present == true then
        local xmlFile = loadXMLFile("soilData", xmlPath)
        -- A zero handle means an existing file could not be opened.
        if xmlFile == nil or xmlFile == 0 then
            SoilLogger.error("loadSoilData: loadXMLFile could not load: %s", xmlPath)
            if CD15Save ~= nil then CD15Save.noteLoadedHeader({ schema = -1, status = "UNREADABLE" }, "XML") end
            if not sameLegacyLoadScope(self, attempt) then return "UNAVAILABLE" end
            return "PENDING_RETRY"
        end
        if not sameLegacyLoadScope(self, attempt) then
            delete(xmlFile)
            return "UNAVAILABLE"
        end
        local previousFields = soil.fieldData
        local read, root, count, loadedFields, roster, candidate = pcall(readLegacySoilXML, self, xmlFile, attempt)
        local closed, closeResult = pcall(delete, xmlFile)
        if not read then error(root, 0) end
        if not closed then error(closeResult, 0) end

        local fieldCount = 0
        if soil.fieldData then
            for _ in pairs(soil.fieldData) do fieldCount = fieldCount + 1 end
        end
        SoilLogger.info("Soil data loaded from %s (%d fields)", xmlPath, fieldCount)
        if closeResult == false or fileExists(xmlPath) ~= true or not sameLegacyLoadScope(self, attempt) then
            return "UNAVAILABLE"
        end
        if ledgerPending then return "PENDING_RETRY" end
        if candidate ~= nil and candidate.current() and sameLegacyLoadScope(self, attempt) then
            return "UNAVAILABLE", nil, candidate
        end
        if root == false then return "INVALID_CONFIRMED" end
        if root == true and canUseLegacyXML(self, attempt) and type(count) == "number" and count == fieldCount
            and loadedFields ~= previousFields and soil.fieldData == loadedFields
            and save == SoilFineGridSave and save and save.isLegacyRosterCurrent(roster, loadedFields, count) then
            if completeLegacyLoad then completeLegacyLoad("XML", nil, roster) end
            return "VALID", "XML"
        end
        return "UNAVAILABLE"
    end

    -- Keep the legacy default/header routing. Write permission requires a
    -- positive absence check after all load callbacks have returned.
    SoilLogger.info("No saved soil data found at %s, using defaults", xmlPath)
    if CD15Save ~= nil then CD15Save.noteLoadedHeader(nil, "NONE") end
    if present == false and sameLegacyLoadScope(self, attempt) then
        local currentPresence = fileExists(xmlPath)
        if not sameLegacyLoadScope(self, attempt) then return "UNAVAILABLE" end
        if currentPresence == true then observedLegacyOriginals[self] = true end
        if currentPresence == false and ledgerPending then return "PENDING_RETRY" end
        if currentPresence == false and not observedLegacyOriginals[self] and canUseLegacyXML(self, attempt) then
            local prior, companionsCurrent = SoilFertilityManager.probeOriginalSoilCompanions(attempt.mission, soil, attempt.path)
            local finalPresence = fileExists(xmlPath)
            if not sameLegacyLoadScope(self, attempt) then return "UNAVAILABLE" end
            if prior == true or finalPresence == true then observedLegacyOriginals[self] = true end
            if prior == false and finalPresence == false and companionsCurrent() then
                if completeLegacyLoad ~= nil and soil._fieldScanState == "WAITING_FOR_LOAD"
                    and type(soil.scanFields) == "function" then
                    local witness, read = soilLoadWitnesses[self], fileExists
                    local ticket = {}
                    local function decisionCurrent()
                        return soilLoadWitnesses[self] == witness and self.soilSystem == soil
                            and self.soilLoadState == "NONE" and self.soilLoadWinner == "NEW"
                            and soil._fieldScanState == "NEW_FIELDS" and soil._newFieldScan == ticket
                    end
                    local function sameBoot()
                        return decisionCurrent() and newOriginalAuthorityCurrent()
                    end
                    -- The first scan creates the new roster. Seal that roster
                    -- only after it exists, while this original is still empty.
                    local function ownerCurrent()
                        return SoilFineGridSave == save and type(legacyOwnerCurrent) == "function" and legacyOwnerCurrent()
                    end
                    local function release()
                        local owned = pendingLoads.startup[self]
                        if owned ~= nil and owned.ticket == ticket then pendingLoads.startup[self] = nil end
                    end
                    ticket.isCurrent = function()
                        return sameBoot() and ownerCurrent()
                    end
                    ticket.verify = function(scanCompleted, scanRows)
                        if not sameBoot() then return false end
                        if ownerCurrent() then
                            local absent, ownsCompanions = SoilFertilityManager.probeOriginalSoilCompanions(
                                attempt.mission, soil, attempt.path)
                            local checked, existsNow = pcall(read, xmlPath)
                            if sameBoot() and (absent == true or checked and existsNow == true) then
                                observedLegacyOriginals[self] = true
                            end
                            if absent == false and checked and existsNow == false and fileExists == read and sameBoot()
                                and ownsCompanions() and not observedLegacyOriginals[self] and ownerCurrent() then
                                if scanCompleted then
                                    if type(scanRows) ~= "table" then return false end
                                    local roster = save.captureLegacyRoster(soil.fieldData, scanRows)
                                    if roster == nil or completeLegacyLoad("NEW", nil, roster) ~= true then return false end
                                    release()
                                else
                                    -- SF-76 uses the verified original directory. Initial
                                    -- startup and later enable share this first-scan path.
                                    soil.genesisSeed, soil.genesisActive = genesisSeed(attempt.path), true
                                end
                                return true
                            end
                        end
                        return false
                    end
                    ticket.retire = function()
                        release()
                        if decisionCurrent() then
                            soilLoadWitnesses[self] = {}
                            self.soilLoadState, self.soilLoadWinner, soil.genesisActive = "UNAVAILABLE", nil, false
                        end
                    end
                    return "NONE", "NEW", nil, ticket
                end
                if completeLegacyLoad then completeLegacyLoad("NEW") end
                return "NONE", "NEW"
            end
        end
    end
    return "UNAVAILABLE"
end


--- #1275 (R-149): a field whose packed zone cells could not be read from the ledger block gets its
--- cells from the soilData.xml safety copy, not from field averages. Runs only when
--- applySoilStateTable marked at least one field, so a normal load never opens the file for this.
--- A field missing from the file, or a missing file, keeps empty cells, which the load-time
--- pre-population then fills from the field averages as it does for any field without cells.
function SoilFertilityManager:_restoreZoneCellsFromXML()
    local sys = self.soilSystem
    local marks = sys ~= nil and sys._zoneXmlFallback or nil
    if type(marks) ~= "table" or next(marks) == nil then return end
    sys._zoneXmlFallback = nil

    local savegamePath = g_currentMission and g_currentMission.missionInfo
        and g_currentMission.missionInfo.savegameDirectory
    local xmlPath = savegamePath ~= nil and (savegamePath .. "/soilData.xml") or nil
    local restored, wanted = 0, 0
    for _ in pairs(marks) do wanted = wanted + 1 end

    if xmlPath ~= nil and fileExists(xmlPath) then
        local xmlFile = loadXMLFile("soilDataZoneFallback", xmlPath)
        if xmlFile ~= nil and xmlFile ~= 0 then
            local index = 0
            while true do
                local fieldKey = string.format("soilData.field(%d)", index)
                local fieldId = getXMLInt(xmlFile, fieldKey .. "#id")
                if not fieldId then break end
                local f = marks[fieldId] ~= nil and sys.fieldData[fieldId] or nil
                if f ~= nil and sys:_readZoneCellsXML(xmlFile, fieldKey, f.zoneData) > 0 then
                    restored = restored + 1
                end
                index = index + 1
            end
            delete(xmlFile)
        end
    end
    SoilLogger.warning("Soil zone cells: %d of %d unreadable field(s) restored from soilData.xml", restored, wanted)
end
--- Load the existing scalar Soil winner and communicate its disposition to the save owner.
--- NONE and VALID are the only completed loads that permit a future scalar write.
function SoilFertilityManager:loadSoilData()
    -- Legacy-only builds retain their original lifecycle when no fine owner is installed.
    if SoilFineGridSave == nil and type(self.soilSystem) == "table" and self.soilSystem.fineGridRegistry == nil
        and self.soilLoadState == nil and self.soilSystem._fieldScanState == nil and type(self.soilSystem.loadFromXMLFile) == "function" then
        do
    if not SoilFertilityManager.legacyFineFilesAbsent(false) then
        self.soilLoadState = "UNAVAILABLE"
        return
    end
    if not self.soilSystem then
        SoilLogger.error("loadSoilData: soilSystem is nil")
        return
    end
    if not g_currentMission or not g_currentMission.missionInfo then
        SoilLogger.error("loadSoilData: missionInfo is nil")
        return
    end

    -- StateLedger (bedrock): when installed and it delivered an actual soil block,
    -- it is the load source of truth. On a new save, or the first load after
    -- installing the ledger onto an existing save, it delivers nothing, so we fall
    -- through and import the existing soilData.xml (which the ledger then carries
    -- forward). soilData.xml is still written every save as a safety copy.
    if SoilStateLedgerBridge and SoilStateLedgerBridge.hasLedgerState() then
        -- [SF-79] The ledger block is the only loader on this path, so the schema
        -- marker from the soilData.xml safety copy travels with it (see
        -- _readSoilXMLSchemaMarker and applySoilStateTable).
        SoilStateLedgerBridge.applyState(self, self:_readSoilXMLSchemaMarker())
        self:_restoreZoneCellsFromXML()
        local fieldCount = 0
        if self.soilSystem.fieldData then
            for _ in pairs(self.soilSystem.fieldData) do fieldCount = fieldCount + 1 end
        end
        SoilLogger.info("Soil data loaded from StateLedger (%d fields)", fieldCount)
        return
    end

    local savegamePath = g_currentMission.missionInfo.savegameDirectory
    if not savegamePath then
        SoilLogger.warning("loadSoilData: savegameDirectory not set yet (new career or early load) - starting with defaults")
        if CD15Save ~= nil then CD15Save.noteLoadedHeader(nil, "NONE") end
        return
    end

    local xmlPath = savegamePath .. "/soilData.xml"
    if fileExists(xmlPath) then
        local xmlFile = loadXMLFile("soilData", xmlPath)
        -- loadXMLFile returns 0 when it cannot load the file (a corrupt soilData.xml),
        -- and 0 is true in Lua: such a file must take the UNREADABLE branch below.
        if xmlFile ~= nil and xmlFile ~= 0 then
            self.soilSystem:loadFromXMLFile(xmlFile, "soilData")
            -- FieldSentry (#651): restore the manual blacklist (no-op if none saved).
            if FieldSentry_API then FieldSentry_API.loadFromXMLFile(xmlFile, "soilData.fieldSentry") end
            -- [SF-53 One Ground] Restore the growth-credit small metadata (the GRLE
            -- pair already restored inside valueMaps:initialize). The bank stays
            -- PENDING_VALIDATION until current-session membership/fruit validation.
            if self.growthCredit and type(self.growthCredit.loadFromXMLFile) == 'function' then
                self.growthCredit:loadFromXMLFile(xmlFile, "soilData.growthCredit")
            end
            -- [SF-78 One Ground] Restore the growth-block hold metadata (the GRLE
            -- pair already restored inside valueMaps:initialize). The capture stays
            -- PENDING_VALIDATION until current-session membership/fruit validation.
            if self.growthBlock and type(self.growthBlock.loadFromXMLFile) == 'function' then
                self.growthBlock:loadFromXMLFile(xmlFile, "soilData.growthBlock")
            end
            -- [SF-14 One Ground] Restore the zone-yield receipt/fallback metadata
            -- (the yieldEfficiency GRLE already restored inside valueMaps:initialize).
            -- Receipts stay PENDING_VALIDATION until a current plan arrives.
            if self.zoneYield and type(self.zoneYield.loadFromXMLFile) == 'function' then
                self.zoneYield:loadFromXMLFile(xmlFile, "soilData.zoneYield")
            end
            self.lastSeenVersion = getXMLString(xmlFile, "soilData#lastSeenVersion") or ""
            -- [CD-15 1b] The local disease header of this backend (the restore decides once
            -- the native barrier has also passed).
            if CD15Save ~= nil then CD15Save.noteLoadedXML(xmlFile) end
            delete(xmlFile)
            local fieldCount = 0
            if self.soilSystem.fieldData then
                for _ in pairs(self.soilSystem.fieldData) do fieldCount = fieldCount + 1 end
            end
            SoilLogger.info("Soil data loaded from %s (%d fields)", xmlPath, fieldCount)
        else
            SoilLogger.error("loadSoilData: loadXMLFile could not load: %s", xmlPath)
            -- [CD-15 1b] A file that exists and cannot be read is evidence, not a first activation.
            if CD15Save ~= nil then CD15Save.noteLoadedHeader({ schema = -1, status = "UNREADABLE" }, "XML") end
        end
    else
        SoilLogger.info("No saved soil data found at %s, using defaults", xmlPath)
        -- [CD-15 1b] No header in this backend.
        if CD15Save ~= nil then CD15Save.noteLoadedHeader(nil, "NONE") end
        -- Fresh start: scanFields already seeded fieldData from GRLE layers (if available).
        -- Push that data to the density map layers now so the PDA DMV overlay and minimap
        -- heatmap show real values immediately rather than after the first fertilizer event.
        -- GRLE minimap heatmap fills in per-pixel from sprayer events.
        -- No bulk AABB seed here - see SoilFertilitySystem.lua loadFromXMLFile note.
    end

        end
        return
    end
    if self._soilLoadClosed or legacyLoadAttempts[self] then return end
    coverageElectionProofs[self] = nil
    pendingLoads.cold[self], pendingLoads.startup[self] = nil, nil
    soilLoadWitnesses[self] = {}
    self.soilLoadState = "PENDING_RETRY"
    self.soilLoadWinner, self.soilLoadSnapshotLabel = nil, nil
    local mission = g_currentMission
    local info = mission and mission.missionInfo
    if not self.soilSystem or not info then
        self.soilLoadState = "UNAVAILABLE"
        SoilLogger.error("loadSoilData: soilSystem or missionInfo is nil")
        return
    end
    local attempt = legacyLoadScope(self, mission, info)
    attempt.soil.genesisActive = false
    legacyLoadAttempts[self] = attempt
    local ok, state, winner, candidate, newFieldScan = pcall(loadLegacySoilData, self, attempt)
    legacyLoadAttempts[self] = nil
    self.soilLoadState = ok and state or "UNAVAILABLE"
    if not ok then error(state, 0) end
    self.soilLoadWinner = winner
    -- CLASSIFY A CAREER WITH NO SAVED SOIL DATA AT ALL.
    -- The treatment read lives inside readLegacySoilXML, which only runs when soilData.xml
    -- exists. A brand new career has no such file, so the load used to finish with the treatment
    -- disposition still nil, and an unclassified history refuses issuing for ever: a new career
    -- could never spray at all. That is the other half of
    -- WORK-20261210-CHARLIE-ISSUE-BEFORE-CLASSIFICATION, and it only became visible once issuing
    -- demanded a positive classification.
    --
    -- NONE is the load's own statement that there was nothing saved, which is exactly the
    -- "positively identified older career with no treatment history" that may initialize. Any
    -- other unclassified outcome is left alone: an unresolved load must not be upgraded into an
    -- absence just because nobody looked.
    if SoilTreatmentOperation ~= nil and self.treatmentOpsDisposition == nil
        and state == SoilFertilityManager.LOAD_STATE.NONE then
        self.treatmentCareerId, self.treatmentGeneration = self:resolveTreatmentScope(nil)
        if self.treatmentGeneration == nil then self.treatmentGeneration = 1 end
        self.treatmentOpsDisposition = SoilTreatmentOperation.DISPOSITION.absent
        self.treatmentOpsReason = "NO_RECORD"
        self.treatmentOps, self.treatmentOpsHeld = nil, nil
    end
    if state == "VALID" and winner ~= nil and FieldSentry_API ~= nil
        and type(FieldSentry_API.flushPendingRetro) == "function" then
        local flushed, failure = pcall(FieldSentry_API.flushPendingRetro)
        if not flushed then SoilLogger.warning("FieldSentry pending harvest reconciliation failed: %s", tostring(failure)) end
    end
    if newFieldScan ~= nil then
        pendingLoads.startup[self] = { soil = attempt.soil, ticket = newFieldScan }
    end
    if candidate ~= nil and SoilFineGridSave == pairedGridOwner and comparePairedSnapshots ~= nil
        and pairedGridOwner.sameStandaloneColdSnapshot == comparePairedSnapshots then
        pendingLoads.cold[self] = { candidate = candidate, current = candidate.current,
            registry = candidate.registry, attempt = attempt, open = loadXMLFile, close = delete }
    end
    if state=='VALID' and (winner=='XML' or winner=='LEDGER') and self==g_SoilFertilityManager
        and self.treatmentCoverageDisposition=='OK' and type(self.treatmentCoverageLedgers)=='table'
        and self.treatmentOpsDisposition~='HELD' and self.treatmentOpsHeld==nil
        and type(SoilTreatmentCoverageSave)=='table' and sameLegacyLoadScope(self,attempt) then
        local witness,ledgers,career,generation=soilLoadWitnesses[self],self.treatmentCoverageLedgers,
            self.treatmentCareerId,self.treatmentGeneration
        local checked,copyState,copy=pcall(self._readCoverageSafetyCopy,self)
        local matched=checked and copyState=='OK' and SoilTreatmentCoverageSave.sameLedgers(ledgers,copy,career,generation)
        if matched and sameLegacyLoadScope(self,attempt) and soilLoadWitnesses[self]==witness
            and self==g_SoilFertilityManager and self.treatmentCoverageLedgers==ledgers
            and self.treatmentCoverageDisposition=='OK' and self.treatmentCareerId==career
            and self.treatmentOpsDisposition~='HELD' and self.treatmentOpsHeld==nil
            and self.treatmentGeneration==generation then
            coverageElectionProofs[self]={attempt=attempt,witness=witness,winner=winner,ledgers=ledgers,
                career=career,generation=generation}
        end
    end
    return candidate, newFieldScan
end

-- Reopen the exact final career for a one-use election read. This read uses
-- the stamped decoder exclusively so a replaced legacy file cannot be applied
-- as an ordinary fallback during election. It returns a fresh detached pair.
function SoilFertilityManager:revalidateStandaloneColdLoad(candidate)
    local pending = pendingLoads.cold[self]
    if pending == nil or pending.candidate ~= candidate or legacyLoadAttempts[self] then
        return nil, "PAIRED_ELECTION_UNAVAILABLE"
    end
    pendingLoads.cold[self] = nil
    local attempt, save, compare = pending.attempt, pairedGridOwner, comparePairedSnapshots
    local open, close = pending.open, pending.close
    local function current()
        return self.soilLoadState == "UNAVAILABLE" and self.soilLoadWinner == nil
            and pending.current() and SoilFineGridSave == save and save.sameStandaloneColdSnapshot == compare
            and loadXMLFile == open and delete == close
    end
    if type(compare) ~= "function" or type(open) ~= "function" or type(close) ~= "function"
        or not current() then return nil, "PAIRED_ELECTION_UNAVAILABLE" end
    legacyLoadAttempts[self] = attempt
    local opened, raw = pcall(open, "soilPairedElection", attempt.path .. "/soilData.xml")
    if not opened or type(raw) ~= "number" or raw <= 0 or raw % 1 ~= 0 then
        legacyLoadAttempts[self] = nil
        return nil, "PAIRED_ELECTION_UNVERIFIED"
    end
    local decoded, fresh = pcall(prepareStandaloneColdLoad, self, raw, attempt)
    local closed, released = pcall(close, raw)
    legacyLoadAttempts[self] = nil
    if not decoded or fresh == nil or not closed or released == false
        or not current() or not fresh.current() or not compare(pending.registry, fresh.registry) or not current() then
        return nil, "PAIRED_ELECTION_UNVERIFIED"
    end
    return fresh
end

-- Seed all GRLE layers (including N/P/K/pH/OM) with the current fieldData values
-- so the DMV minimap heatmap shows a full field heatmap on session start.
-- Called once after loadSoilData() has populated fieldData.
function SoilFertilityManager:seedGRLEFromFieldData()
    local soilSys = self.soilSystem
    if not soilSys then return end
    local layerSys = soilSys.layerSystem
    if not layerSys or not layerSys.available then return end
    if g_dedicatedServer then return end

    local fieldData = soilSys.fieldData
    if not fieldData then return end

    -- Build a farmland-id → Field lookup once so the per-field loop is O(n), not O(n²).
    -- On large maps (200+ fields) the old nested ipairs scan blocked the main thread
    -- long enough to cause an apparent crash/freeze at ~40% map load (#583).
    local farmlandToField = {}
    if g_fieldManager and g_fieldManager.fields then
        for _, f in ipairs(g_fieldManager.fields) do
            if f and f.farmland then
                farmlandToField[f.farmland.id] = f
            end
        end
    end

    local count = 0
    for fieldId, field in pairs(fieldData) do
        local fsField = farmlandToField[fieldId]
        if fsField then
            layerSys:writeFieldToLayers(fieldId, field, fsField)
            count = count + 1
        end
    end

    if self.soilMinimapLayer then
        self.soilMinimapLayer:markDirty()
    end

    SoilLogger.info("GRLE startup seed complete: %d field(s) seeded to all layers", count)
end

--- Update loop called every frame
---@param dt number Delta time in milliseconds
-- Deferred fill type registration retry (dedicated server timing fix: #431)
-- Also re-patches ALL vehicles every frame until all custom types are resolvable,
-- so modded maps that shift fill-type indices (e.g. Carpathian Countryside, #727)
-- are handled without depending on _sprayTypesComplete.
--
-- Lifted out of update() so it can be driven directly by a test. update() runs a
-- dozen unrelated systems after this point, and a bar that had to survive all of
-- them to reach its assertions would be testing those instead of this.
--
-- WHAT WAS WRONG, from the 2026-09-21 session log this rewrite is built on:
--   19:49:55.179  reapplyFillUnitPatch reports unavailable, and spray types report
--                 64 registered with 0 skipped, so _sprayTypesComplete became true
--   19:49:55.293  "still unavailable after 120 retries"
--   19:51:24.700  Entered Gameplay, ie. isMissionStarted only becomes true HERE
--   19:51:28.150  the dependency actually arrives: 13 solid + 49 liquid detected
--   19:51:28.151  Hook installation complete: 33/33 successful, 0 failed
-- Both warnings landed about 89 seconds before the mission started and 93 before
-- the thing they were waiting for existed, and the feature then worked perfectly.
--
-- The old loop did NOT burn a 120 budget. Each of those two warnings appears
-- exactly once in a log whose logger does not deduplicate, so the body ran a
-- SINGLE tick: 121 was assigned as a "stop" sentinel, and the unconditional
-- increment at the top of the next tick walked it straight to 122, which was the
-- give-up branch. Success and failure therefore reached the same warning, on every
-- load, having retried zero times. Raising 120 would not have changed one line of
-- that; the budget was never the mechanism.
--
-- The retry now ends on the real completion signal (spray types complete AND the
-- fill unit re-patch reporting true) and the timeout is only a ceiling for a
-- genuinely broken setup. The ceiling is MISSION time: isMissionStarted is the
-- engine's own signal, set in BaseMission:onStartMission (BaseMission.lua:247)
-- beside the "Entered Gameplay" line, its only other writer being the false
-- initialiser at :56. isRunning is NOT that signal: BaseMission.lua:53 is one of
-- many writers and AIJob/AITask own the others.
function SoilFertilityManager:_updateDeferredInit(dt)
    if self._deferredInitDone then return end
    if not self.soilSystem or not self.soilSystem.hookManager then return end

    local hm = self.soilSystem.hookManager
    hm:registerCustomSprayTypes()
    local fillUnitsPatched = hm:reapplyFillUnitPatch()
    hm:reapplyEffectTypeRemap()
    hm:patchExistingSilos()

    if hm._sprayTypesComplete and fillUnitsPatched then
        self._deferredInitDone = true
        if (self._deferredInitMs or 0) > 0 then
            SoilLogger.info("[DeferredInit] Fill-type re-patch complete %.1fs after gameplay started",
                self._deferredInitMs / 1000)
        end
        return
    end

    -- Not complete. Only spend the budget once the mission is actually running:
    -- update() ticks throughout loading, and load ticks measure nothing this is
    -- waiting for. Elapsed time rather than frames, because a frame budget means a
    -- different amount of waiting on every machine while the dependency arrives on
    -- a wall clock: 3.45 seconds after Entered Gameplay in the reference log.
    if g_currentMission == nil or g_currentMission.isMissionStarted ~= true then return end

    self._deferredInitMs = (self._deferredInitMs or 0) + (dt or 0)
    if self._deferredInitMs >= SoilConstants.TIMING.DEFERRED_INIT_TIMEOUT then
        self._deferredInitDone = true
        -- State what is known and nothing else. The previous text volunteered
        -- "dedicated server or modded map may have incomplete fill type loading",
        -- naming a suspect it had no evidence for, and that guess sent a night of
        -- investigation after a fill-type cap that was never involved.
        SoilLogger.warning(
            "[DeferredInit] Gave up %.1fs after gameplay started. sprayTypesComplete=%s, fillUnitRepatch=%s, fillUnitHookInstalled=%s. Custom fill types may be incomplete. No cause is established by this message.",
            self._deferredInitMs / 1000,
            tostring(hm._sprayTypesComplete == true),
            tostring(fillUnitsPatched == true),
            tostring(hm._fuSolidNames ~= nil))
    end
end

function SoilFertilityManager:isFieldSetupSessionCurrent()
    return self.mission ~= nil and self.mission == g_currentMission and g_SoilFertilityManager == self
        and self.soilSystem ~= nil and not self._soilLoadClosed
end

-- Bind remote setup status to the current server connection, not to player
-- settings or to a previous career's manager.
function SoilFertilityManager:getFieldSetupServerLink()
    local client, mission = g_client, self.mission
    if g_server ~= nil or type(client) ~= "table" or not self:isFieldSetupSessionCurrent() then return nil end
    -- The stock Client getter returns serverConnection. A wrapper can still
    -- report a retired link, so require the same backing before and after it.
    local backing = rawget(client, "serverConnection")
    local getConnection = client.getServerConnection
    if backing == nil or type(getConnection) ~= "function" then return nil end
    local ok, connection = pcall(getConnection, client)
    if ok and connection == backing and self:isFieldSetupSessionCurrent()
        and self.mission == mission and g_server == nil and g_client == client
        and rawget(client, "serverConnection") == backing then
        return backing, client
    end
end

function SoilFertilityManager:receiveFieldSetupStatus(connection, held)
    if connection == nil or type(held) ~= "boolean" then return end
    local current, client = self:getFieldSetupServerLink()
    if current ~= connection or rawget(client, "serverConnection") ~= connection then return end
    self._remoteFieldSetupHold = held and { connection = connection, client = client } or nil
end

function SoilFertilityManager:isFieldSetupHeld()
    if not self:isFieldSetupSessionCurrent() then return false end
    if g_server ~= nil then return self.soilSystem._fieldScanState == "HELD" end
    local remote = self._remoteFieldSetupHold
    if remote == nil then return false end
    local connection, client = self:getFieldSetupServerLink()
    return self._remoteFieldSetupHold == remote and remote.connection == connection and remote.client == client
end

function SoilFertilityManager:updateFieldSetupFeedback()
    if self._fieldSetupWarningShown and (g_server == nil or self._fieldSetupPublished) then return end
    local mission = self.mission
    if not self:isFieldSetupHeld() then return end
    if g_server ~= nil and not self._fieldSetupPublished then
        self._fieldSetupPublished = true
        SoilLogger.warning("Soil field setup stopped. Pause fieldwork and reload the career. Keep the server log if this returns.")
        if type(SoilNetworkEvents_SendFieldSetupStatus) == "function" then
            SoilNetworkEvents_SendFieldSetupStatus(self)
        end
    end

    if self.mission ~= mission or not self:isFieldSetupSessionCurrent() then return end
    local hud = mission.hud
    local showWarning = hud and hud.showBlinkingWarning
    if self._fieldSetupWarningShown or self.disableGUI or mission.isMissionStarted ~= true
        or type(showWarning) ~= "function" then return end
    local fallback = "Soil field setup stopped. Pause fieldwork and open Soil settings."
    local text = SoilL10n and SoilL10n.tr("sf_setup_held_notice", fallback) or fallback
    if not self:isFieldSetupHeld() or self.mission ~= mission or mission.hud ~= hud
        or hud.showBlinkingWarning ~= showWarning or mission.isMissionStarted ~= true
        or self.disableGUI or self._fieldSetupWarningShown then return end
    self._fieldSetupWarningShown = true
    showWarning(hud, text, 8000)
end

function SoilFertilityManager:update(dt)
    self:updateFieldSetupFeedback()
    if self == g_SoilFertilityManager and FieldSentry_API ~= nil
        and type(FieldSentry_API.retryPendingRetro) == "function" then
        FieldSentry_API.retryPendingRetro(dt)
    end
    if SoilHeldKitNetwork and SoilHeldKitNetwork.update then SoilHeldKitNetwork.update() end
    -- RSF-F201: admission reset is the first input act of every update interval,
    -- before the #677 one-shot below, so its attempt marks survive the interval.
    SoilContextInput.resetAdmission(SoilContextInput.record(SoilFertilityManager, "_f201Input"))
    self:_updateRateKeyPresence(dt)

    -- 2058 slice 2: retry any Smart Sensor snapshot entry whose vehicle had not streamed
    -- in when the join sync arrived. No-op once the held table is empty, which is the
    -- normal case within seconds of joining and always in single player.
    if type(SoilNetworkEvents_UpdatePendingSensorSync) == "function" then
        SoilNetworkEvents_UpdatePendingSensorSync(dt)
    end
    if type(SoilFineGridViewOwner) == "table" and type(SoilFineGridViewOwner.update) == "function" then
        SoilFineGridViewOwner.update()
    end

    -- REFINED: periodic value-map sync round (MP drift detection). Server-only,
    -- every 5 real minutes. [#995] The round patches the rows written since the
    -- last one to every client, drip-fed, then broadcasts the checksums from the
    -- row cache; nothing walks a whole layer in one tick any more.
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo
       and g_currentMission.missionDynamicInfo.isMultiplayer then
        self._vmChecksumTimer = (self._vmChecksumTimer or 0) + dt
        if self._vmChecksumTimer >= 300000 then
            self._vmChecksumTimer = 0
            if SoilNetworkEvents_BroadcastValueMapChecksums then
                SoilNetworkEvents_BroadcastValueMapChecksums()
            end
        end
    end

    -- Deferred fill type registration retry, extracted to its own method so a
    -- test can drive it without running the rest of update(). See above.
    self:_updateDeferredInit(dt)

    -- Deferred incompatibility dialog (Precision Farming)
    if self._pendingIncompatDialog then
        self._pendingIncompatDelay = (self._pendingIncompatDelay or 0) - dt
        if self._pendingIncompatDelay <= 0 then
            self._pendingIncompatDialog = nil
            self._pendingIncompatDelay  = nil
            if g_gui then
                SoilLogger.info("Showing incompatibility dialog (PF detected)")
                InfoDialog.show(g_i18n:getText("sf_incompatibility_pf_text"))
            end
        end
    end

    -- Deferred version dialog - fired 3s after mission start so the GUI is stable.
    -- Must run BEFORE the settings.enabled guard so it shows even when mod is disabled.
    if self._pendingVersionDialog then
        self._pendingVersionDialogDelay = (self._pendingVersionDialogDelay or 0) - dt
        if self._pendingVersionDialogDelay <= 0 then
            local ver = self._pendingVersionDialog
            self._pendingVersionDialog      = nil
            self._pendingVersionDialogDelay = nil
            SoilLogger.info("Showing version dialog for %s", ver)
            SoilVersionDialog.show(ver)
        end
    end

    -- #677: one-shot PLAYER-context input re-assert after load settles. Runs before
    -- the enabled guard so on-foot hotkeys are restored even while the mod is toggled
    -- off (the settings panel is how the player turns it back on).
    if self._pendingInputReassert then
        self._pendingInputReassertDelay = (self._pendingInputReassertDelay or 0) - dt
        if self._pendingInputReassertDelay <= 0 then
            self._pendingInputReassert      = nil
            self._pendingInputReassertDelay = nil
            self:registerPlayerContextInputEvents(g_inputBinding)
        end
    end

    -- ── MANDATORY GUARD: Mod must be enabled ──────────────────
    if not (self.settings and self.settings.enabled) then
        return
    end

    -- [SF-14 One Ground] Advance the bounded zone-yield capture job pump. Server
    -- only (the module checks); a zero budget leaves queued jobs PENDING. One
    -- bounded step per frame, never a full-field sweep.
    if self.zoneYield and type(self.zoneYield.advanceJobs) == 'function' then
        local budget = (ZoneYield and ZoneYield.JOB_OPS_PER_UPDATE) or 96
        self.zoneYield:advanceJobs(budget)
    end

    -- [#1128] ViabilityMask's daily pass runs a slice per update; Time Guard's
    -- midnight settle only starts it.
    if self.viability and type(self.viability.stepPassTimed) == 'function' then
        self.viability:stepPassTimed(ViabilityMask.PASS_MS_PER_UPDATE)
    end

    -- Always update soil system (server side)
    if self.soilSystem then
        self.soilSystem:update(dt)
    end

    -- DMV minimap heatmap async build cycle (client only)
    if self.soilMinimapLayer and self.soilMapOverlay then
        self.soilMinimapLayer:update(dt, self.soilMapOverlay)
    end

    -- Minimap zoom smooth interpolation
    if self.soilMapOverlay then
        self.soilMapOverlay:updateMinimapZoom(dt)
    end

    self:_updateHud(dt)

    -- Settings panel camera-lock and cursor keepalive
    if self.settingsPanel then
        self.settingsPanel:update()
    end

    -- Tuning panel camera-lock and cursor keepalive
    if self.tuningPanel then
        self.tuningPanel:update()
    end

    if self.cropTuningPanel then
        self.cropTuningPanel:update()
    end

    -- Compaction: periodic check for local player's heavy vehicle driving over fields.
    -- getIsServer() is the documented API; the .isServer field is not guaranteed on FSBaseMission.
    -- Sampled on a short interval (CHECK_INTERVAL_MS) so the wheels lay a continuous
    -- compaction trail along the driven path, not one cell every 30 seconds.
    if g_currentMission and g_currentMission:getIsServer() then
        self._compactionTimer = (self._compactionTimer or 0) + dt
        local interval = (SoilConstants.COMPACTION and SoilConstants.COMPACTION.CHECK_INTERVAL_MS) or 1000
        if self._compactionTimer >= interval then
            self._compactionTimer = 0
            self:_checkVehicleCompaction()
        end
    end

    -- Auto-rate control: adjust sprayer rate based on current field soil data
    self:updateAutoRates(dt)
end

--- Advance the decaying soil-wetness value (0..1) that feeds the compaction moisture
--- multiplier. Pinned to 1 while raining, fades to 0 over MOISTURE.DECAY_HOURS of game
--- time afterwards. Uses a monotonic game-hours clock from currentDay + dayTime.
function SoilFertilityManager:_updateSoilWetness()
    local env = g_currentMission and g_currentMission.environment
    if not env then return end

    local gameH = ((env.currentDay or 0) * 24) + ((env.dayTime or 0) / 3600000.0)
    local lastH = self._wetnessLastGameH
    local dtH = 0
    if lastH then
        dtH = gameH - lastH
        if dtH < 0 then dtH = 0 end     -- clock moved backwards (load): treat as no time
        if dtH > 24 then dtH = 24 end   -- clamp big jumps (sleep / fast-forward)
    end
    self._wetnessLastGameH = gameH

    -- #740: soil wetness (which drives compaction susceptibility) follows the same rain
    -- source as the rest of the sim - real weather by default, or the synthetic climate
    -- preset - so an Arid/Wet setting makes soil correspondingly drier/wetter to compact.
    local isRaining = false
    local soil = self.soilSystem
    local thr = (SoilConstants.RAIN and SoilConstants.RAIN.MIN_RAIN_THRESHOLD) or 0.1
    if soil and soil.getEffectiveRainScale then
        local okR, rs = pcall(function() return soil:getEffectiveRainScale() end)
        isRaining = okR and rs ~= nil and rs > thr
    elseif env.weather and env.weather.getRainFallScale then
        local okR, rs = pcall(function() return env.weather:getRainFallScale() end)
        isRaining = okR and rs ~= nil and rs > thr
    end

    self._soilWetness01 = SoilCompactionModel.advanceWetness(self._soilWetness01, dtH, isRaining)
end

--- F111 (SF-55): the compaction pass, enumerated across EVERY server-side vehicle.
--- The old path resolved the vehicle from getPlayerVehicle(), which is nil on a
--- dedicated server (compaction dead for everyone) and single-vehicle on a listen
--- server (only the host's tractor laid a trail). Enumerating the mission vehicle
--- list at the existing CHECK_INTERVAL_MS cadence closes that for every actor:
--- other farmers, AI helpers, hired workers, convoys. Server-side only, gated by
--- the caller (update() checks getIsServer()).
function SoilFertilityManager:_checkVehicleCompaction()
    if not (self.settings.compactionEnabled and SoilConstants.COMPACTION) then return end
    if not (self.soilSystem and self.soilSystem.hookManager) then return end

    -- Keep the moisture term current even when no heavy vehicle is around.
    self:_updateSoilWetness()

    -- BUILD 21:59: a zip that carried this manager without src/TrafficDrag.lua indexed nil
    -- here once per update tick. It falls back rather than returning: compaction is the older
    -- shipped feature and should keep working when the newer module is absent, and the drag
    -- write already stands down on its own guards.
    local vList
    if TrafficDrag ~= nil and type(TrafficDrag.resolveVehicleList) == "function" then
        vList = TrafficDrag.resolveVehicleList()
    else
        vList = (g_currentMission ~= nil and g_currentMission.vehicleSystem
                 and g_currentMission.vehicleSystem.vehicles)
                or (g_currentMission ~= nil and g_currentMission.vehicles) or {}
    end
    local checked = 0
    for _, vehicle in pairs(vList) do
        if self:_checkOneVehicleCompaction(vehicle) then checked = checked + 1 end
    end
    if checked > 0 then
        SoilLogger.debug("Compaction pass: %d heavy vehicles with a wheel on ground", checked)
    end
end

--- Per-vehicle compaction + traffic-drag pass (F111 body). Returns true when the
--- vehicle was relevant (heavy, wheels on ground, points laid).
function SoilFertilityManager:_checkOneVehicleCompaction(vehicle)
    local cp = SoilConstants.COMPACTION
    if not (vehicle and vehicle.rootNode) then return false end
    if not self:_vehicleHasWheelOnGround(vehicle) then return false end

    local okM, totalMass = pcall(function() return vehicle:getTotalMass(false) end)
    -- Cheap relevance gate: skip light vehicles (cars/quads) entirely. This is a perf
    -- floor only - actual compaction is decided by ground pressure, not this threshold.
    if not (okM and totalMass and totalMass >= cp.HEAVY_VEHICLE_THRESHOLD_T) then return false end
    local ok, x, _, z = pcall(getWorldTranslation, vehicle.rootNode)
    if not (ok and x) then return false end

    -- SF-55 wetness-input substitution: a real positional wetness read (SCS field-level
    -- moisture, blended with the rain-scalar fallback per confirm 2) instead of the
    -- bare global scalar. SCS absent or untracked -> the rain scalar exactly as today.
    local wet = self:_blendedWetness01(x, z)

    -- Ground-pressure points for this vehicle this pass (identical for every sub-step of
    -- the driven segment). Reads Variable Tire Pressure live when installed, else wheel
    -- geometry. Big flotation tyres / aired-down / dry soil -> ~0 -> nothing is laid.
    local points, source = SoilCompactionModel.pointsForVehicle(vehicle, wet)
    if not points or points <= 0 then
        self:_rememberCompactionPos(vehicle, x, z)  -- keep continuity, lay nothing
        return false
    end

    -- One stepped position: write the traffic drag when the gate holds. Compaction is
    -- laid once for the whole segment below, as a strip as wide as the vehicle.
    local function stepAt(px, pz)
        self:_maybeWriteTrafficDrag(px, pz, wet)
    end

    local lx, lz = self:_compactionLastPos(vehicle)

    -- First sample, or a teleport/fast-travel jump: record position but lay NOTHING.
    -- Compaction only accrues along ground actually driven over, so sitting still or
    -- spawning on a field never raises it (Talia: "equipment just sitting raises it").
    if not (lx and lz) then
        self:_rememberCompactionPos(vehicle, x, z)
        return false
    end

    local dx, dz = x - lx, z - lz
    local dist   = math.sqrt(dx * dx + dz * dz)
    -- Below the minimum the stored position stays put, so a slow vehicle builds up its
    -- travel and lays the strip once it has really moved MIN_MOVE_DISTANCE_M. It used to
    -- move on every sample, so nothing under 7.2 km/h (a working combine) ever laid
    -- compaction here (2026-10-15). Parked jitter never reaches the minimum.
    if dist < (cp.MIN_MOVE_DISTANCE_M or 2.0) then return false end   -- parked / barely moved
    self:_rememberCompactionPos(vehicle, x, z)
    if dist > (cp.MAX_SEGMENT_M or 30.0) then return false end        -- discontinuity: no line across the gap

    -- Walk the driven segment in ~half-cell steps so the drag skips no cell at speed.
    -- This is what keeps the trail continuous whether crawling or driving fast.
    local cellSize = (SoilConstants.ZONE and SoilConstants.ZONE.CELL_SIZE) or 10.0
    local step     = cellSize * 0.5
    local steps    = math.max(1, math.ceil(dist / step))
    for i = 1, steps do
        local t = i / steps
        stepAt(lx + dx * t, lz + dz * t)
    end

    -- Compaction: the strip as wide as the vehicle along the driven segment
    -- (2026-10-14). compactStrip gates each 2 m pixel to once a day and to real field
    -- ground, and finds the field under each pixel itself.
    local width = (vehicle.size and vehicle.size.width) or cp.VEHICLE_WIDTH_FALLBACK_M or 3.0
    pcall(function() self.soilSystem:compactStrip(lx, lz, x, z, width, points) end)

    SoilLogger.debug("Compaction: %s pass +%.2f raw pts  wet=%.2f  steps=%d",
        tostring(source), points, wet, steps)
    return true
end

--- Per-vehicle last-position continuity (replaces the old single-vehicle
--- _lastCompactionX/_lastCompactionZ state).
function SoilFertilityManager:_compactionLastPos(vehicle)
    local t = self._compactionLast
    if not t or not t[vehicle.id] then return nil end
    return t[vehicle.id].x, t[vehicle.id].z
end

function SoilFertilityManager:_rememberCompactionPos(vehicle, x, z)
    local key = vehicle.id
    if key == nil then return end   -- an id-less entry degrades to "first sample" (lays nothing)
    if not self._compactionLast then self._compactionLast = {} end
    self._compactionLast[key] = { x = x, z = z }
end

--- Wheel-on-ground gate for the F111 enumeration (brief: "for each vehicle with a
--- wheel on ground"). Reads the live wheel physics contact state; a vehicle whose
--- wheels are all airborne (jump, teleport) or that has no wheels is skipped.
--- Verified: WheelPhysics:updateContact sets physics.hasGroundContact from the wheel
--- shape contact point (LUADOC WheelPhysics.md). RealisticWeather overwrites
--- WheelPhysics.updateFriction only (RW vehicles/wheels/WheelPhysics.lua:50), never
--- the contact fields, so this read is RW-safe.
function SoilFertilityManager:_vehicleHasWheelOnGround(vehicle)
    local spec = vehicle.spec_wheels
    if spec == nil or spec.wheels == nil then return false end
    for _, wheel in pairs(spec.wheels) do
        local phys = wheel.physics
        if phys and phys.hasGroundContact then return true end
    end
    return false
end

--- SF-55 wetness-input substitution: blend SCS's field-level moisture for the field
--- under (x, z) with the rain-scalar fallback (confirm 2). Neutral-when-absent: no
--- SCS, no field, or a throwing read all fall back to the rain scalar exactly as
--- before. fieldId, when given, skips the re-lookup (harvest pass already resolved it).
function SoilFertilityManager:_blendedWetness01(x, z, fieldId)
    local rainScalar = self._soilWetness01 or 0
    if TrafficDrag == nil then return rainScalar end

    local fid = fieldId
    if not (fid and fid > 0) then
        fid = self.soilSystem.hookManager:getFieldIdAtWorldPosition(x, z, false)
    end
    if not (fid and fid > 0) then return rainScalar end

    local ok, scsMoisture = pcall(function()
        -- [MAINTENANCE row 248] SCS's manager from the mission (SCS main.lua:285), as CD15Model's
        -- moistureSource reads it (src/disease/CD15Model.lua:317): SCS writes g_cropStressManager into
        -- its own mod environment (getfenv(0), :282), so a bare read here is nil in a game and the
        -- blend always fell back to the rain scalar. The bare global stays as the fallback.
        local csm = (g_currentMission ~= nil and g_currentMission.cropStressManager) or g_cropStressManager
        if csm == nil or type(csm.getMoisture) ~= "function" then return nil end
        return csm:getMoisture(fid)
    end)
    return TrafficDrag.blendWetness(ok and scsMoisture or nil, rainScalar)
end

--- The bruise gate for the blended wetness. SCS's manager publishing getFieldWater means its moisture
--- is on the millimetre scale (0.8 = field capacity), where the gate is MM_WETNESS_THRESHOLD; any other
--- SCS, or none, keeps WETNESS_THRESHOLD (the old scale). Only the presence of the function is read:
--- it is not called, so it cannot raise here. The compaction multiplier does not use this.
function SoilFertilityManager:_trafficWetnessThreshold(td)
    local base = td.WETNESS_THRESHOLD or 0.5
    local ok, mm = pcall(function()
        local csm = (g_currentMission ~= nil and g_currentMission.cropStressManager) or g_cropStressManager
        return type(csm) == "table" and type(csm.getFieldWater) == "function"
    end)
    if ok and mm then return td.MM_WETNESS_THRESHOLD or 0.65 end
    return base
end

--- SF-55 crop drag: when the stepped position reads wet above the threshold AND a
--- standing crop occupies it, accrue MAGNITUDE_PER_EVENT on the trafficDrag layer,
--- once per cell per day (dedupe keyed on TimeGuard monotonicDay, never
--- environment.currentDay). The cap binds at the write; the write is
--- addValueAtWorld-shaped (read-modify-write) with the first event birthing the
--- record. The second-writer fence holds: this never touches yieldEfficiency.
--- Without TimeGuard's monotonicDay the accrual stands down (no private clock).
function SoilFertilityManager:_maybeWriteTrafficDrag(px, pz, wet)
    local td = SoilConstants and SoilConstants.COMPACTION and SoilConstants.COMPACTION.TRAFFIC_DRAG
    if not td then return end
    if TrafficDrag == nil then return end
    if not (self.soilSystem and self.soilSystem:vmAvailable()) then return end
    if wet < self:_trafficWetnessThreshold(td) then return end

    local day = TrafficDrag.getMonotonicDay()
    if day == nil then return end

    local fruitIndex, growthState = TrafficDrag.readStandingCrop(px, pz)
    if not TrafficDrag.isStandingCrop(fruitIndex, growthState, td.MIN_STANDING_GROWTH_STATE) then return end

    local cellKey = TrafficDrag.cellKey(px, pz, SoilConstants.ZONE.CELL_SIZE)
    if TrafficDrag.dedupeFired(self._trafficDragDays, cellKey, day) then return end
    self._trafficDragDays = TrafficDrag.markDedupe(self._trafficDragDays, cellKey, day)

    local valueMaps = self.soilSystem.valueMaps
    local current = valueMaps:readValueAtWorld("trafficDrag", px, pz)
    local nextVal = TrafficDrag.accrue(current, td.MAGNITUDE_PER_EVENT, td.CAP)
    valueMaps:writeValueAtWorld("trafficDrag", px, pz, nextVal, SoilConstants.ZONE.CELL_SIZE * 0.5)
    SoilLogger.debug("TrafficDrag: +%.2f at (%.1f, %.1f) day %s",
        nextVal, px, pz, tostring(day))
end

--- Auto-rate control update - throttled, client-side only.
--- Reads the current field soil data and the loaded fill type, then computes the
--- optimal sprayer rate index via calculateAutoRateIndex.  Sends a network rate
--- event only when the index actually changes to avoid unnecessary traffic.
---@param dt number Delta time in milliseconds
function SoilFertilityManager:updateAutoRates(dt)
    -- Only meaningful on clients with the setting enabled
    if not self.settings or not self.settings.autoRateControl then return end
    if not g_currentMission or not g_currentMission:getIsClient() then return end

    -- Throttle to 5-second intervals (5000 ms)
    self._autoRateTimer = self._autoRateTimer + dt
    if self._autoRateTimer < 5000 then return end
    self._autoRateTimer = 0

    -- Need HUD for fill-type and field-id access (client-only objects)
    if not self.soilHUD then
        SoilLogger.debug("Auto-rate trace: bail - soilHUD nil")
        return
    end

    -- Find the player's active applicator vehicle
    local vehicle = getApplicatorVehicle()
    if not vehicle then
        SoilLogger.debug("Auto-rate trace: bail - no applicator vehicle (not in one, or rootVehicle nil)")
        return
    end

    -- Only act when auto mode is engaged for this vehicle
    local rm = self.sprayerRateManager
    if not rm then
        SoilLogger.debug("Auto-rate trace: bail - sprayerRateManager nil")
        return
    end
    if not rm:getAutoMode(vehicle.id) then
        SoilLogger.debug("Auto-rate trace: bail - auto mode OFF for vehicle %d (toggle with the AUTO key)", vehicle.id)
        return
    end

    -- Use the HUD's cached field id (updated every frame in SoilHUD:update)
    local fieldId = self.soilHUD.cachedFieldId
    if not fieldId or fieldId <= 0 then
        SoilLogger.debug("Auto-rate trace: bail - cachedFieldId nil/0 (field detection not resolving)")
        return
    end

    -- Retrieve live soil data for this field
    if not self.soilSystem then
        SoilLogger.debug("Auto-rate trace: bail - soilSystem nil")
        return
    end
    local fieldData = self.soilSystem:getFieldInfo(fieldId)
    if not fieldData then
        SoilLogger.debug("Auto-rate trace: bail - getFieldInfo(%s) nil", tostring(fieldId))
        return
    end

    -- Get the fill type currently loaded in the vehicle
    local fillType = self.soilHUD:getSprayerFillType(vehicle)
    if not fillType then
        SoilLogger.debug("Auto-rate trace: bail - getSprayerFillType nil for vehicle %d (field %s)",
            vehicle.id, tostring(fieldId))
        return
    end

    -- Calculate the ideal index and send if it changed
    local newIdx = self:calculateAutoRateIndex(fieldData, fillType)
    local currentIdx = rm:getIndex(vehicle.id)
    if newIdx == nil then
        -- [SF-79 D] A product sized by pH on a field with no current pH report:
        -- "an unavailable required sample retains the selected rate", so nothing is
        -- set and nothing is sent. [#1192] The same for an N-only product on a field
        -- where soybean or pea stands.
        local prof = SoilConstants.FERTILIZER_PROFILES[fillType.name]
        local why = (prof ~= nil and (prof.pH or 0) > 0 and type(fieldData.pH) ~= 'number')
            and "pH unknown" or "N met on standing soybean or pea"
        SoilLogger.debug("Auto-rate: vehicle %d holds index %d [%s on field %d] - %s, rate held",
            vehicle.id, currentIdx, fillType.name, fieldId, why)
        return
    end
    if newIdx ~= currentIdx then
        rm:setIndex(vehicle.id, newIdx)
        if SoilNetworkEvents_SendSprayerRate then
            SoilNetworkEvents_SendSprayerRate(vehicle, newIdx)
        end
        SoilLogger.debug(
            "Auto-rate: vehicle %d → index %d (%.2fx) [%s on field %d]",
            vehicle.id, newIdx,
            SoilConstants.SPRAYER_RATE.STEPS[newIdx],
            fillType.name, fieldId)
    else
        SoilLogger.debug("Auto-rate: vehicle %d holds index %d (%.2fx) [%s on field %d] - no change",
            vehicle.id, currentIdx,
            SoilConstants.SPRAYER_RATE.STEPS[currentIdx] or 1.0,
            fillType.name, fieldId)
    end
end

--- Calculate the optimal sprayer rate index for a given field state and fill type.
--- Uses the fertilizer profile's per-nutrient contribution values as weights,
--- computing a weighted average of nutrient deficit fractions, then maps that
--- fraction linearly to the safe rate range 0.20x–1.20x (indices 2–12).
---
--- Crop-protection products (Soil's INSECTICIDE and FUNGICIDE, and HERBICIDE) apply at
--- the full rate: they are not sized by a nutrient deficit or by their pressure.
---
--- Shape Contract: `fieldData` must be the output of `SoilFertilitySystem:getFieldInfo()`.
--- Expected fields: `nitrogen.value`, `phosphorus.value`, `potassium.value`, `pH`, `organicMatter`,
--- `pestPressure` (number), `diseasePressure` (number), `weedPressure` (number).
--- `pH` is nil when the field has no current pH report (SF-79 D, "No unknown-to-7.0"):
--- the pH term then drops out, weight and deficit both, and nothing stands in for it.
---
--- The cap of 1.20x keeps the rate below BURN_RISK_THRESHOLD (1.25x) even when
--- the field is completely depleted, protecting the player from accidental burns.
---
---@param fieldData table  Return value of SoilFertilitySystem:getFieldInfo()
---@param fillType  table  FillType object (has .name string)
---@return number|nil      1-based index into SoilConstants.SPRAYER_RATE.STEPS, or nil when
---                        no known term is left to size it by: the product is sized by pH and
---                        the pH is unknown, or (#1192) it carries only N on a field where
---                        soybean or pea stands; the caller then holds the selected rate
---                        (SF-79 D: "An unavailable required sample retains the selected rate")
function SoilFertilityManager:calculateAutoRateIndex(fieldData, fillType)
    local steps    = SoilConstants.SPRAYER_RATE.STEPS
    local defaults = SoilConstants.SPRAYER_RATE.AUTO_RATE_TARGETS
    local ct       = fieldData.cropTargets
    local targets  = ct and {
        N  = ct.N and ct.N.opt or defaults.N,
        P  = ct.P and ct.P.opt or defaults.P,
        K  = ct.K and ct.K.opt or defaults.K,
        pH = defaults.pH,
        OM = defaults.OM,
    } or defaults
    local limits  = SoilConstants.NUTRIENT_LIMITS
    local phMin   = limits and limits.PH_MIN or 5.0

    -- Safe multiplier bounds - never exceed BURN_RISK_THRESHOLD
    local MULT_MIN = 0.20
    local MULT_MAX = 1.20

    local multiplier = 1.0  -- default fallback

    local profile = SoilConstants.FERTILIZER_PROFILES[fillType.name]

    if profile then
        if profile.pestReduction then
            -- Insecticide: always apply at full rate (preventive/curative - not pressure-scaled)
            multiplier = 1.0

        elseif profile.diseaseReduction then
            -- Fungicide: always apply at full rate (preventive/curative - not pressure-scaled)
            multiplier = 1.0

        else
            -- Weighted nutrient deficit across the profile's N/P/K/pH (and optionally OM).
            -- Each nutrient's deficit is weighted by its coefficient in the product profile,
            -- so a product is sized by the nutrients it actually carries. Returns nil when the
            -- profile contributes no weighted nutrients.
            -- [#1192] On a field where soybean or pea stands (getFieldInfo's nitrogenExempt),
            -- N is met: it leaves the weights, so the product is sized by what else it carries.
            local nExempt = fieldData.nitrogenExempt == true
            local function weightedNutrientDeficit(includeOM)
                local totalWeight     = 0
                local weightedDeficit = 0

                if profile.N and profile.N > 0 and not nExempt then
                    local deficit = math.max(0, targets.N - fieldData.nitrogen.value) / targets.N
                    weightedDeficit = weightedDeficit + deficit * profile.N
                    totalWeight     = totalWeight     + profile.N
                end
                if profile.P and profile.P > 0 then
                    local deficit = math.max(0, targets.P - fieldData.phosphorus.value) / targets.P
                    weightedDeficit = weightedDeficit + deficit * profile.P
                    totalWeight     = totalWeight     + profile.P
                end
                if profile.K and profile.K > 0 then
                    local deficit = math.max(0, targets.K - fieldData.potassium.value) / targets.K
                    weightedDeficit = weightedDeficit + deficit * profile.K
                    totalWeight     = totalWeight     + profile.K
                end
                if profile.pH and profile.pH > 0 and type(fieldData.pH) == 'number' then
                    -- pH: how far below target normalised to the possible range [PH_MIN, target]
                    local phRange = targets.pH - phMin
                    if phRange > 0 then
                        local deficit = math.max(0, targets.pH - fieldData.pH) / phRange
                        weightedDeficit = weightedDeficit + deficit * profile.pH
                        totalWeight     = totalWeight     + profile.pH
                    end
                end
                if includeOM and profile.OM and profile.OM > 0 then
                    local deficit = math.max(0, targets.OM - fieldData.organicMatter) / targets.OM
                    weightedDeficit = weightedDeficit + deficit * profile.OM
                    totalWeight     = totalWeight     + profile.OM
                end

                if totalWeight > 0 then
                    return weightedDeficit / totalWeight
                end
                return nil
            end

            -- Check if this is an OM-primary product (manure, compost, digestate, etc.)
            local omPrimary = SoilConstants.SPRAYER_RATE.OM_PRIMARY_PRODUCTS
            if omPrimary and omPrimary[fillType.name] and profile.OM and profile.OM > 0 then
                -- Organic product. Size the pass by whichever need is bigger: organic matter
                -- OR the N/P/K it carries. Driving off OM deficit alone starved a nutrient-rich
                -- organic (chicken / pelletized manure) on a field that was already high in OM
                -- but low in N/P/K - the exact situation a player reaches for it (#668).
                local omDeficit  = math.max(0, targets.OM - fieldData.organicMatter) / math.max(0.01, targets.OM)
                local npkDeficit = weightedNutrientDeficit(false) or 0
                local effective  = math.max(omDeficit, npkDeficit)
                multiplier = MULT_MIN + effective * (MULT_MAX - MULT_MIN)
                SoilLogger.debug(
                    "Auto-rate calc (organic): %s | omDeficit=%.3f | npkDeficit=%.3f | using=%.3f | target multiplier=%.3f",
                    fillType.name, omDeficit, npkDeficit, effective, multiplier)
            else
                -- Nutrient fertilizer: weighted deficit across all profile nutrients (incl. OM).
                local deficitFraction = weightedNutrientDeficit(true)
                if deficitFraction then
                    -- Map [0, 1] deficit fraction → [0.20, 1.20] multiplier
                    multiplier = MULT_MIN + deficitFraction * (MULT_MAX - MULT_MIN)
                    SoilLogger.debug(
                        "Auto-rate calc: %s | deficit=%.3f | target multiplier=%.3f",
                        fillType.name, deficitFraction, multiplier)
                elseif profile.pH and profile.pH > 0 and type(fieldData.pH) ~= 'number' then
                    -- [SF-79 D] Sized by pH, and the pH is unknown: no known term is left.
                    -- Falling through to 1.0 would reset the selected rate, so return nil
                    -- and let the caller hold it.
                    return nil
                elseif nExempt and profile.N and profile.N > 0 then
                    -- [#1192] N was its only term and N is met where soybean or pea stands:
                    -- no known term is left to size it by. AUTO-off does not reset the index
                    -- and the manual rate then applies it, so return nil and let the caller
                    -- hold the index that is set now instead of the 1.0x fallback.
                    return nil
                end
            end
        end

    else
        -- Not in FERTILIZER_PROFILES - check if it is a herbicide type
        local herbTypes = SoilConstants.WEED_PRESSURE and SoilConstants.WEED_PRESSURE.HERBICIDE_TYPES
        if herbTypes and herbTypes[fillType.name] then
            -- Herbicide: always apply at full rate (preventive/knockdown - not weed-pressure-scaled)
            multiplier = 1.0
        else
            -- Unknown product type: leave at 1.0 (no adjustment). Traced so a nil-profile
            -- fill type (e.g. a seeder resolving its seed hopper instead of the fertilizer)
            -- is visible in a debug run (#809).
            SoilLogger.debug("Auto-rate calc: %s NOT in FERTILIZER_PROFILES - holding 1.0x (pinned rate)",
                tostring(fillType.name))
        end
    end

    -- Clamp to safe range before finding closest step
    multiplier = math.max(MULT_MIN, math.min(MULT_MAX, multiplier))

    -- Find the closest STEPS index to the desired multiplier
    local bestIdx  = SoilConstants.SPRAYER_RATE.DEFAULT_INDEX
    local bestDiff = math.huge
    for i, step in ipairs(steps) do
        local diff = math.abs(step - multiplier)
        if diff < bestDiff then
            bestDiff = diff
            bestIdx  = i
        end
    end
    return bestIdx
end

--- Cleanup on mod unload
--- Uninstalls hooks and flushes logs. Does NOT save soil data on purpose: persistence
--- goes through the FSCareerMissionInfo:saveToXMLFile hook only, so soilData.xml stays in
--- sync with the actual savegame. Writing here would persist unsaved soil changes on a
--- quit-without-save (the #730 follow-up HStein72 reported). Console force-saves and the
--- save hook remain the only write paths for gameplay soil state.
function SoilFertilityManager:delete()
    local system = self.soilSystem
    self:_closeSoilLoad()

    local function successor()
        local manager = g_SoilFertilityManager
        if type(manager) ~= "table" or manager == self or rawget(manager, "_soilLoadClosed") then return nil end
        local sameSystem = system ~= nil and rawget(manager, "soilSystem") == system
        local sameMission = g_currentMission ~= nil and rawget(manager, "mission") == g_currentMission
        if sameSystem or sameMission then return manager end
    end

    local function shared(key, resource)
        local manager = successor()
        return manager ~= nil and rawget(manager, key) == resource
    end

    local function dispose(key)
        local resource = self[key]
        if resource == nil then return end
        if not shared(key, resource) then resource:delete() end
        self[key] = nil
    end

    -- Detach immediately when a successor has taken the same system. Even
    -- a failed flush must not leave the deleting manager as its owner.
    if system ~= nil and shared("soilSystem", system) then self.soilSystem = nil end
    if successor() == nil and SoilHeldKitNetwork and SoilHeldKitNetwork.cancel then
        SoilHeldKitNetwork.cancel(false)
    end

    -- A callback may start a replacement owner. Check the module-wide
    -- sensor queue after the flush instead of clearing the newer session.
    SoilLogger.flushDebugLog()
    if successor() == nil and type(SoilNetworkEvents_ClearPendingSensorSync) == "function" then
        SoilNetworkEvents_ClearPendingSensorSync()
    end

    for _, key in ipairs({ "sprayerRateManager", "sensorManager", "variableRatePanel",
        "smartSensorPanel", "sprayerInfoPanel", "harvesterPanel" }) do
        dispose(key)
    end

    local inputs = SoilContextInput.record(SoilFertilityManager, "_f201Input")
    local binding = g_inputBinding
    local owned, preserved = {}, {}
    local manager = successor()
    local function recordId(ids, id)
        if id then ids[id] = true end
    end
    local function collectField(key)
        recordId(owned, rawget(self, key))
        if manager ~= nil then recordId(preserved, rawget(manager, key)) end
        self[key] = nil
    end
    local function collectContext(context, specs)
        local target = context and inputs.targets[context]
        local liveIds = inputs.owner == self and owned or inputs.owner == manager and preserved
        for _, spec in ipairs(specs) do
            collectField(spec.idField)
            if liveIds and target ~= nil and InputAction ~= nil then
                local ev = SoilContextInput.findOwnedEvent(binding, context, InputAction[spec.action], target,
                    target.__f201Callbacks[spec.action], spec.up, spec.down, spec.always)
                if ev ~= nil then recordId(liveIds, ev.id) end
            end
        end
    end
    -- Reused native targets already belong to the successor before its first
    -- reconciliation copies the engine event IDs into the manager fields.
    collectContext(PlayerInputComponent and PlayerInputComponent.INPUT_CONTEXT_NAME, SF_PLAYER_SPECS)
    collectContext(Vehicle and Vehicle.INPUT_CONTEXT_NAME, SF_VEHICLE_SPECS)
    for _, key in ipairs({ "seeSprayPestEventId", "seeSprayDiseaseEventId", "seeSprayWeedEventId" }) do
        collectField(key)
    end
    if inputs.owner == self or inputs.owner == nil then SoilContextInput.retire(inputs) end
    if binding ~= nil then
        for id in pairs(owned) do
            if not preserved[id] then binding:removeActionEvent(id) end
        end
    end

    dispose("soilMinimapLayer")
    dispose("soilMapOverlay")
    if self.soilHUD and not shared("soilHUD", self.soilHUD) then self.soilHUD:saveLayout() end
    dispose("soilHUD")
    dispose("tuningPanel")
    dispose("cropTuningPanel")
    dispose("settingsPanel")

    -- Unsubscribe this manager's callbacks before disposing its growth
    -- providers and the Soil system that owns their shared value maps.
    self:unregisterGrowthFamilyDispatch()
    dispose("growthCredit")
    dispose("growthBlock")
    dispose("zoneYield")

    if system ~= nil and self.soilSystem == system then
        if not shared("soilSystem", system) then system:delete() end
        self.soilSystem = nil
    end

    dispose("topography")
    -- Do NOT flush settings on shutdown. delete() runs on every quit, including a
    -- quit-without-save, so a save here rewrote FS25_SoilFertilizer.xml out of step
    -- with the rest of the savegame (the settings twin of the soilData-on-quit bug,
    -- #730). Real persistence is already covered: every change point saves immediately
    -- and the FSCareerMissionInfo:saveToXMLFile hook writes on a genuine save/autosave.
    SoilLogger.info("Shutting down")
end
-- ============================================================
-- [SF-53 One Ground] THE SINGLE FAMILY GROWTH DISPATCH
--
-- The manager owns the one START_GROWTH_PERIOD / FINISHED_GROWTH_PERIOD message
-- pair for the SF-2M family and routes each delivery to its conformed members
-- (brief 3.6, 9: "Receive START and FINISHED only from SoilFertilityManager's
-- one server family dispatch. Do not subscribe independently."). GrowthCredit,
-- GrowthBlock and ZoneYield are all routed here; none subscribes independently.
-- The dispatch is server-only (fruit-plane writes are server consequence). Each
-- member call is pcall-guarded so one member can never take the others down with
-- it.
-- ============================================================

function SoilFertilityManager:registerGrowthFamilyDispatch()
    if self._growthDispatchSubscribed then return true end
    if g_messageCenter == nil or MessageType == nil then return false end
    local ok = pcall(function()
        g_messageCenter:subscribe(MessageType.START_GROWTH_PERIOD, self.onGrowthStart, self)
        g_messageCenter:subscribe(MessageType.FINISHED_GROWTH_PERIOD, self.onGrowthFinished, self)
    end)
    if ok then self._growthDispatchSubscribed = true end
    return ok
end

function SoilFertilityManager:unregisterGrowthFamilyDispatch()
    if not self._growthDispatchSubscribed then return end
    local mc = g_messageCenter
    if mc and MessageType and type(mc.unsubscribe) == 'function' then
        pcall(function() mc:unsubscribe(MessageType.START_GROWTH_PERIOD, self) end)
        pcall(function() mc:unsubscribe(MessageType.FINISHED_GROWTH_PERIOD, self) end)
    end
    self._growthDispatchSubscribed = false
end

--- START_GROWTH_PERIOD delivery. GrowthSystem publishes START before it installs
--- the current period; route the transition period to every conformed member.
function SoilFertilityManager:onGrowthStart(transitionPeriod)
    if self.growthCredit and type(self.growthCredit.onStartGrowthPeriod) == 'function' then
        pcall(self.growthCredit.onStartGrowthPeriod, self.growthCredit, transitionPeriod)
    end
    if self.growthBlock and type(self.growthBlock.onStartGrowthPeriod) == 'function' then
        pcall(self.growthBlock.onStartGrowthPeriod, self.growthBlock, transitionPeriod)
    end
    if self.zoneYield and type(self.zoneYield.onStartGrowthPeriod) == 'function' then
        pcall(self.zoneYield.onStartGrowthPeriod, self.zoneYield, transitionPeriod)
    end
end

--- FINISHED_GROWTH_PERIOD delivery, payload (finishedPeriod, hasPendingGrowth).
--- Routed to conformed members in the family's consequence order: credit spend
--- first, then the hold restore/active cleanup (SF-78), then the SF-14 capture
--- job queue.
function SoilFertilityManager:onGrowthFinished(finishedPeriod, hasPendingGrowth)
    if self.growthCredit and type(self.growthCredit.onFinishedGrowthPeriod) == 'function' then
        pcall(self.growthCredit.onFinishedGrowthPeriod, self.growthCredit, finishedPeriod, hasPendingGrowth)
    end
    if self.growthBlock and type(self.growthBlock.onFinishedGrowthPeriod) == 'function' then
        pcall(self.growthBlock.onFinishedGrowthPeriod, self.growthBlock, finishedPeriod, hasPendingGrowth)
    end
    if self.zoneYield and type(self.zoneYield.onFinishedGrowthPeriod) == 'function' then
        pcall(self.zoneYield.onFinishedGrowthPeriod, self.zoneYield, finishedPeriod, hasPendingGrowth)
    end
end

-- ============================================================
-- SF-52 THE PUBLISHED GROWTH CONTRACT (cross-mod surface)
--
-- SF-53, SF-54 and SCS-020 bind to these two, and two of them live in other
-- mods. They are delegates on the MANAGER rather than reads of the `viability`
-- field on purpose: `g_currentMission.soilFertilityManager` is the only handle
-- that crosses the mod boundary (g_SoilFertilityManager is per-mod scoped via
-- getfenv(0) and is not reachable from another mod), and a consumer reaching
-- through `.viability` would be binding to an internal field name that a
-- refactor here could rename out from under three mods at once.
--
-- Both are nil-safe in every direction: absent subsystem, absent field, mask
-- disabled, or a value map that is not carrying data all return nil rather
-- than throwing across the boundary.
--
-- Consumers should call these as:
--   local sfm = g_currentMission and g_currentMission.soilFertilityManager
--   local info = sfm and sfm:getCellGrowthInfo(fieldId, x, z)
-- ============================================================

-- ============================================================
-- RSF-F208 THE PUBLISHED CAPABILITY GETTER (cross-mod surface)
--
-- This is the ONE thing a consumer may test to decide whether Soil can receive a
-- ground-condition delivery. StockGuard SG-2 binds to it as:
--
--   local sfm = g_currentMission and g_currentMission.soilFertilityManager
--   local caps = sfm and sfm:getCapabilities()
--   local live = caps and caps.groundCondition
--                and caps.groundCondition.admissionRevision == 2
--
-- Everything else is explicitly NOT proof, by the contract's own words:
--   * a registered `soil.groundCondition` property is not proof;
--   * StockGuard's own getCapabilities() is not proof;
--   * the presence of the `groundCondition` table on this manager is not proof.
--
-- Missing handle, missing or throwing getCapabilities, a revision other than 2,
-- or a call failure all mean the same thing: Soil is ABSENT for this join. The
-- consumer then suppresses nothing, delivers nothing, keeps its own quantity
-- observation running, and reports live ground condition unavailable. There is no
-- hard dependency in either direction and no guessed condition.
--
-- Absent is the NORMAL path. The ground-material family is gated, so on an
-- ordinary save this returns an empty table, and that is correct.
-- ============================================================

--- Published capabilities of this Soil install.
--- @return table  possibly empty; never nil, and never throws across the boundary
function SoilFertilityManager:getCapabilities()
    local sys = self.soilSystem
    local admission = sys ~= nil and sys.groundConditionAdmission or nil
    if admission == nil or type(admission.getCapabilities) ~= 'function' then
        return {}
    end
    local ok, caps = pcall(function() return admission:getCapabilities() end)
    if not ok or type(caps) ~= 'table' then return {} end
    return caps
end

-- ============================================================
-- [RSF-F215] The limited bale condition provider (SG-3's read and notification join)
-- ============================================================
-- Server-local. Listeners register at trusted server initialization only and are never
-- saved or supplied by a client. Every answer is detached data; exact native unique id
-- binding, never farm, fill type or capacity similarity. While the ground-material family
-- is not armed the capabilities are nil and every read is UNAVAILABLE.

local function yardLadderOf(self)
    local sys = self.soilSystem
    local yl = sys ~= nil and sys.yardLadder or nil
    if yl == nil or type(yl.isArmed) ~= 'function' or not yl:isArmed() then return nil end
    return yl
end

--- @return table|nil  { schema = "SG_SOIL_CONDITION_1", version = 1, ready, portions = true, notifications = true }
function SoilFertilityManager:getBaleConditionCapabilities()
    local yl = yardLadderOf(self)
    if yl == nil then return nil end
    local ok, caps = pcall(yl.getCapabilities, yl)
    if not ok then return nil end
    return caps
end

--- @return table|nil lease, string|nil reason
function SoilFertilityManager:registerBaleConditionListener(listenerId, callbacks)
    local yl = yardLadderOf(self)
    if yl == nil then return nil, "UNAVAILABLE" end
    local ok, lease, why = pcall(yl.registerListener, yl, listenerId, callbacks)
    if not ok then return nil, "ERROR" end
    return lease, why
end

--- @return boolean removed
function SoilFertilityManager:unregisterBaleConditionListener(lease)
    local yl = yardLadderOf(self)
    if yl == nil then return false end
    local ok, removed = pcall(yl.unregisterListener, yl, lease)
    return ok and removed == true
end

--- @return table  { state = READY | RESTORING | UNAVAILABLE, reason, carrierRevision, carrierEventSequence, nativeBaleUniqueId, nativeFillType, actualLitres, portions }
function SoilFertilityManager:getBaleConditionPortions(nativeBaleUniqueId)
    local yl = yardLadderOf(self)
    if yl == nil then return { state = "UNAVAILABLE", reason = "NOT_ARMED", nativeBaleUniqueId = nativeBaleUniqueId, portions = {} } end
    local ok, result = pcall(yl.getConditionPortions, yl, nativeBaleUniqueId)
    if not ok or type(result) ~= 'table' then
        return { state = "UNAVAILABLE", reason = "ERROR", nativeBaleUniqueId = nativeBaleUniqueId, portions = {} }
    end
    return result
end

--- The same-owner compatibility delegate: a bale node resolved to its exact unique id.
function SoilFertilityManager:getConditionPortionsForNode(nodeId)
    local yl = yardLadderOf(self)
    if yl == nil then return { state = "UNAVAILABLE", reason = "NOT_ARMED", portions = {} } end
    local ok, result = pcall(yl.getConditionPortionsForNode, yl, nodeId)
    if not ok or type(result) ~= 'table' then return { state = "UNAVAILABLE", reason = "ERROR", portions = {} } end
    return result
end

--- [RSF-F215, MAINTENANCE rows 137 and 195] The ground-material family's mission start,
--- run at the end of activateSoilSystem, after initialize() has armed the family (row 195:
--- both owners' starts return early while unarmed). Every savegame item has loaded by now:
--- the bale condition store's load is decided (if no bale did it first), a row whose bale
--- never registered stops reading as restoring, and the ground coordinator's availability
--- hold ends. EACH OWNER TRIGGERS ITS OWN decision: the coordinator arms on the condition
--- owners alone, so it must not depend on the yard ladder being armed to leave its hold
--- (the review's MAJOR on #1022).
function SoilFertilityManager:_groundMissionStarted()
    local sys = self.soilSystem
    if sys == nil then return end
    if sys.yardLadder ~= nil and type(sys.yardLadder.onMissionStarted) == "function" then
        pcall(sys.yardLadder.onMissionStarted, sys.yardLadder)
    end
    local gcc = sys.groundConditionCoordinator
    if gcc ~= nil and type(gcc.onMissionStarted) == "function" then
        pcall(gcc.onMissionStarted, gcc)
    end
end

--- Per-cell growth judgement at a world position.
--- @return table|nil { blocked, blockedBy, bands, credit, capturedEfficiency }
function SoilFertilityManager:getCellGrowthInfo(fieldId, x, z)
    local v = self.viability
    if v == nil or type(v.getCellGrowthInfo) ~= 'function' then return nil end
    local ok, info = pcall(function() return v:getCellGrowthInfo(fieldId, x, z) end)
    if not ok then return nil end
    return info
end

--- Field-level area fractions in the outer bands.
--- @return table|nil { blockedFrac, excellentFrac }
function SoilFertilityManager:getFieldGrowthSummary(fieldId)
    local v = self.viability
    if v == nil or type(v.getFieldGrowthSummary) ~= 'function' then return nil end
    local ok, summary = pcall(function() return v:getFieldGrowthSummary(fieldId) end)
    if not ok then return nil end
    return summary
end

--- Current-aware status of a farmland's growth summary.
--- @return string UNAVAILABLE|PENDING|CURRENT|STALE
function SoilFertilityManager:getFieldGrowthSummaryStatus(fieldId)
    local v = self.viability
    if v == nil or type(v.getFieldGrowthSummaryStatus) ~= 'function' then return 'UNAVAILABLE' end
    local ok, status = pcall(function() return v:getFieldGrowthSummaryStatus(fieldId) end)
    if not ok then return 'UNAVAILABLE' end
    return status
end

-- ============================================================
-- MACHINE VIEWS (cross-mod read surface, #1285)
--
-- Two read-only getters for a companion mod that shows the state of the machine
-- the local player drives. Each returns a NEW plain table, or nil when there is
-- no such machine (no player, not in a vehicle, no HUD, a dedicated server).
-- Each calls the functions Soil's own HUD and panels call, so the values equal
-- the ones on Soil's own screens. No state change, no event, no network traffic.
-- They report the machine of the local player only and read no field values
-- except the harvest panel's own yield estimate; soil values stay behind
-- getFieldInfo and its land rules.
-- ============================================================

-- (module functions on the class, not file locals: the main chunk is near Lua's 200-local limit)
function SoilFertilityManager._copyPlain(v, depth, seen)
    local t = type(v)
    if t == "function" or t == "userdata" or t == "thread" then return nil end
    if t ~= "table" then return v end
    seen = seen or {}
    if seen[v] ~= nil then return seen[v] end
    -- Only plain data goes out: an object with a metatable (a vehicle, an engine table) or
    -- anything deeper than the limit is left out, never handed over by reference.
    if getmetatable(v) ~= nil or depth > 6 then return nil end
    local out = {}
    seen[v] = out
    for k, x in pairs(v) do
        local kt = type(k)
        if kt == "string" or kt == "number" then out[k] = SoilFertilityManager._copyPlain(x, depth + 1, seen) end
    end
    return out
end
-- A view that throws gives nil, the same as no machine, so the first failure of each getter
-- is logged once: a broken view must not look like a player on foot.
function SoilFertilityManager._viewFailed(name, err)
    SoilFertilityManager._viewFailedLogged = SoilFertilityManager._viewFailedLogged or {}
    if SoilFertilityManager._viewFailedLogged[name] then return end
    SoilFertilityManager._viewFailedLogged[name] = true
    SoilLogger.warning("%s failed, returning nil: %s", name, tostring(err))
end

function SoilFertilityManager._buildSprayerView(self)
    local hud = self.soilHUD
    if hud == nil or type(hud.getCurrentSprayer) ~= "function" then return nil end
    local sprayer = hud:getCurrentSprayer()
    if sprayer == nil then return nil end

    -- The rate key is the root vehicle when a tanker and a boom are separate (#754),
    -- the same id the HUD uses for SprayerRateManager.
    local root = sprayer.rootVehicle
    local rateVehicleId = (((root and root ~= sprayer) and (root.id or 0)) or sprayer.id) or 0

    local view = { vehicle = sprayer, rateVehicleId = rateVehicleId, nutrientRows = {} }

    local fillType = hud:getSprayerFillType(sprayer)
    if fillType ~= nil then
        view.fillTypeName  = fillType.name
        view.fillTypeIndex = fillType.index
        local profile = SoilConstants and SoilConstants.FERTILIZER_PROFILES
            and SoilConstants.FERTILIZER_PROFILES[fillType.name]
        if SoilSprayerInfoPanel ~= nil and type(SoilSprayerInfoPanel.activeNutrientRows) == "function" then
            for _, nd in ipairs(SoilSprayerInfoPanel.activeNutrientRows(profile, fillType.name)) do
                view.nutrientRows[#view.nutrientRows + 1] = nd.label
            end
        end
    end

    local rm = self.sprayerRateManager
    if rm ~= nil then
        view.rateIndex      = rm:getIndex(rateVehicleId)
        view.rateMultiplier = rm:getMultiplier(rateVehicleId)
        view.autoMode       = rm:getAutoMode(rateVehicleId)
    end

    local base = hud:getRateConfig(fillType, sprayer)
    if base ~= nil then view.baseRate = { value = base.value, unit = base.unit } end

    -- The AUTO target view the HUD built for this applicator on its last frame. The HUD
    -- builds it with side effects (a notice), so it is copied, never rebuilt here.
    if hud._cachedTargetView ~= nil and hud._cachedSprayer == sprayer then
        view.targetView = SoilFertilityManager._copyPlain(hud._cachedTargetView, 0)
    end
    return view
end

--- The applicator that the local player drives, as the Soil rate keys see it, or nil.
--- { vehicle, rateVehicleId, fillTypeName, fillTypeIndex, rateIndex, rateMultiplier,
---   autoMode, baseRate = { value, unit } or nil, nutrientRows = { "N", "P", ... },
---   targetView = <copy of the AUTO target view> or nil }
--- targetView is the HUD's last built view for this applicator (up to a frame old, absent while
--- the HUD does not update); the other fields are read live. getCurrentSprayer's own debug-log
--- state is the only thing the call touches.
--- @return table|nil
function SoilFertilityManager:getSprayerView()
    local ok, view = pcall(SoilFertilityManager._buildSprayerView, self)
    if not ok then
        SoilFertilityManager._viewFailed("getSprayerView", view)
        return nil
    end
    return view
end

function SoilFertilityManager._buildHarvestView(self)
    local panel = self.harvesterPanel
    if panel == nil or type(panel.getActiveCombine) ~= "function" then return nil end
    local combine = panel:getActiveCombine()
    if combine == nil then return nil end

    local view = { vehicle = combine }
    local tank = panel:getGrainTank(combine)
    local crop = panel:getCropFillType(combine, tank)
    if crop ~= nil then
        view.cropFillTypeName  = crop.name
        view.cropFillTypeIndex = crop.index
        -- The panel's own field info for the field under the combine (a getFieldInfo result).
        -- Only when the panel's last scan was of this combine, never a field left from another.
        local info = (panel._cachedCombine == combine) and panel._fieldInfo or nil
        view.yieldEstimate = panel:computeYieldEstimate(crop, info)
    end
    -- The panel keeps its session counter after the player leaves a combine, so it is
    -- reported only for a combine the panel has scanned: never a past harvest's litres.
    if panel._cachedCombine == combine then
        view.sessionGrainLitres = panel._sessGrainL
        view.sessionFieldId     = panel._lastHarvFId
    end
    return view
end

--- The combine that the local player drives, or nil.
--- { vehicle, cropFillTypeName, cropFillTypeIndex, yieldEstimate = <t/ha> or nil,
---   sessionGrainLitres, sessionFieldId }
--- yieldEstimate, sessionGrainLitres and sessionFieldId come from the harvester panel's own scan
--- (every 0.5 s): nil for the first half second in a combine, and while the panel is off.
--- @return table|nil
function SoilFertilityManager:getHarvestView()
    local ok, view = pcall(SoilFertilityManager._buildHarvestView, self)
    if not ok then
        SoilFertilityManager._viewFailed("getHarvestView", view)
        return nil
    end
    return view
end

--- One immutable complete ground-only region plan for a farmland (the SF-54
--- condition source). Ground-only: no fruit identity, state or growth period.
--- @return table|nil
function SoilFertilityManager:getGrowthEligibleRegionPlan(farmlandId)
    local v = self.viability
    if v == nil or type(v.getGrowthEligibleRegionPlan) ~= 'function' then return nil end
    local ok, plan = pcall(function() return v:getGrowthEligibleRegionPlan(farmlandId) end)
    if not ok then return nil end
    return plan
end

-- ============================================================
-- SF-52 ONE GROUND: growth-input observation coordinates (cross-mod surface)
--
-- Additive manager delegates over SoilValueMaps' server-owned growth-input
-- revision family (brief 3.2). A growth consumer reads getGrowthInputToken
-- before and after it samples a farmland; equal coordinates prove the ground
-- did not move mid-read. All three are nil-safe and pcall-safe, returning nil
-- before coherent server initialization, for an unknown farmland, or on a
-- non-authoritative client. Consumers compare equality, never an exact +1.
-- ============================================================

--- Global growth-input revision, or nil when unavailable.
--- @return number|nil
function SoilFertilityManager:getGrowthInputRevision()
    local vm = self.soilSystem and self.soilSystem.valueMaps
    if vm == nil or type(vm.getGrowthInputRevision) ~= 'function' then return nil end
    local ok, rev = pcall(function() return vm:getGrowthInputRevision() end)
    if not ok then return nil end
    return rev
end

--- The three-part observation token for a farmland (the public `fieldId`
--- argument means farmland id), or nil when unavailable.
--- @return table|nil { globalRevision, farmlandRevision, unscopedRevision }
function SoilFertilityManager:getGrowthInputToken(fieldId)
    local vm = self.soilSystem and self.soilSystem.valueMaps
    if vm == nil or type(vm.getGrowthInputToken) ~= 'function' then return nil end
    local ok, token = pcall(function() return vm:getGrowthInputToken(fieldId) end)
    if not ok then return nil end
    return token
end

--- Metres per pixel of the loaded value-map carrier - the honest truth grain,
--- never the friendly family name - or nil when the maps are unavailable.
--- @return number|nil
function SoilFertilityManager:getGrowthTruthGrainMetres()
    local vm = self.soilSystem and self.soilSystem.valueMaps
    if vm == nil or type(vm.getGrainMetres) ~= 'function' then return nil end
    local ok, grain = pcall(function() return vm:getGrainMetres() end)
    if not ok then return nil end
    return grain
end

-- ============================================================
-- SF-49 THE WATER RECORD READ (cross-mod surface)
--
-- SeasonalCropStress's caught-up-hour (SCS-037 round 2) reconstructs the rain
-- switch across a skipped day from SoilFertilizer's Water Record. The record
-- lives on the wetness subsystem, three internal field names deep, which is
-- exactly the coupling SoilFertilizer's own cross-boundary rule forbids. So it
-- is delegated here, on the manager, at the same boundary the growth contract
-- above crosses: `g_currentMission.soilFertilityManager`.
--
-- NEUTRAL, not a claim. nil means "we do not know", never "it was dry". A
-- closed ground_material gate, a missing or unarmed wetness subsystem, a
-- throwing read, and an empty record all return nil so the consumer falls back
-- to the honest approximation instead of trusting a zero it did not earn.
-- ============================================================

--- How many of the last `days` days (through `throughDay`) brought water.
---@param days number how many trailing days to ask about
---@param throughDay number|nil day cursor; nil means the record's own applied-through
---@return number|nil count number of wet days, nil when unknown
---@return number|nil known how many of the window the record covers
function SoilFertilityManager:getWaterDaysInLast(days, throughDay)
    local mw = self.soilSystem and self.soilSystem.materialWetness
    if mw == nil or type(mw.waterDaysInLast) ~= 'function' then return nil end
    if not mw:isArmed() then return nil end
    local ok, count, known = pcall(mw.waterDaysInLast, mw, days, throughDay)
    if not ok then return nil end
    if known == nil or known <= 0 then return nil end
    return count, known
end

--- [SF-23] Positional nutrient/OM sample for cross-mod consumers (the brief's
--- reciprocal read). SeasonalCropStress reads SF's spatial state the way SF reads
--- its moisture: read-only, nil when the value maps are unavailable or the pixel
--- is unwritten. Never a write across the firewall.
---@param key string  "nitrogen" | "phosphorus" | "potassium" | "pH" | "organicMatter"
---@param x number
---@param z number
---@return number|nil
function SoilFertilityManager:getSoilValueAtWorld(key, x, z)
    if SpatialNutrients == nil or SpatialNutrients.getSoilValueAtWorld == nil then return nil end
    -- [SCS-041] Pass through the optional second return (metres-per-pixel grain)
    -- without breaking one-value callers, which ignore it.
    local ok, v, grain = pcall(SpatialNutrients.getSoilValueAtWorld, SpatialNutrients, self.soilSystem, key, x, z)
    if not ok then return nil end
    return v, grain
end
