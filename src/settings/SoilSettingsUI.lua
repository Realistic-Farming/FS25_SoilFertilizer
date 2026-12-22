-- =========================================================
-- FS25 Realistic Soil & Fertilizer
-- =========================================================
-- Settings UI - profile-based element creation
-- Pattern from: FS25_UsedPlus/src/gui/UsedPlusSettingsMenuExtension.lua
-- =========================================================
-- Hooks InGameMenuSettingsFrame at file-load time (runs once).
-- Elements are created via FS25 profiles, not clone().
-- This eliminates the white settings page bug on dedicated
-- server clients (GitHub #21).
-- =========================================================
---@class SoilSettingsUI

SoilSettingsUI = SoilSettingsUI or {}
local SoilSettingsUI_mt = Class(SoilSettingsUI)

-- Capture mod name at load time - (SoilFertilizerModName or g_currentModName) is only valid during loading.

-- The 3 settings injected into the vanilla settings page (Shift+Esc).
-- Everything else lives in the custom SoilSettingsPanel (the SF_OPEN_SETTINGS action).
local VANILLA_SETTINGS = { "enabled", "showNotifications", "debugMode" }

-- Resolve a translation key. g_i18n DOES know this mod's keys: mods.lua:453
-- sets modEnv.g_i18n = g_i18n:addModI18N(modName), and that instance chains to
-- the global, so a mod key resolves through either. The g_modEnvironments table
-- this helper used to consult appears in zero files of the decompiled engine.
local function tr(key, fallback)
    -- Gate on hasText, never on the returned string: getText never returns nil,
    -- "" or ("$l10n_" .. key), and for an absent key I18N.lua:186 returns
    -- "Missing '<key>' in l10n<suffix>.xml", which is what the old guard let
    -- through to the player. Past hasText the return is opaque: check type and
    -- non-empty, never inspect it.
    local i18n = g_i18n
    if i18n == nil or type(i18n.hasText) ~= "function" or type(i18n.getText) ~= "function" then
        return fallback or key
    end
    local okHas, has = pcall(i18n.hasText, i18n, key)
    if not okHas or has ~= true then return fallback or key end
    local ok, text = pcall(i18n.getText, i18n, key)
    if not ok or type(text) ~= "string" or text == "" then return fallback or key end
    return text
end

function SoilSettingsUI.new(settings)
    local self = setmetatable({}, SoilSettingsUI_mt)
    self.settings = settings
    self._resetButton = nil
    return self
end

-- Check if current player is admin
function SoilSettingsUI:isPlayerAdmin()
    return SoilUtils.isPlayerAdmin()
end

-- Show admin-only warning
function SoilSettingsUI:showAdminOnlyWarning()
    if g_currentMission and g_currentMission.hud and g_currentMission.hud.showBlinkingWarning then
        g_currentMission.hud:showBlinkingWarning(
            "Only server admins can change Soil & Fertilizer settings",
            5000
        )
    end

    if g_gui and g_gui.showInfoDialog then
        g_gui:showInfoDialog({
            text = "Only the server admin can change Soil & Fertilizer Mod settings.\n\nIf you are the server owner, make sure you are logged in as admin.",
            callback = nil
        })
    end
end

-- Request setting change via network (or apply directly if server/singleplayer)
function SoilSettingsUI:requestSettingChange(settingName, value)
    -- Local-only settings (HUD display prefs) bypass admin check and network sync entirely
    local def = SettingsSchema.byId[settingName]
    if def and def.localOnly then
        self.settings[settingName] = value
        self.settings:save()
        return
    end

    if not self:isPlayerAdmin() then
        self:showAdminOnlyWarning()
        self:refreshUI()
        return
    end

    if SoilNetworkEvents_RequestSettingChange then
        SoilNetworkEvents_RequestSettingChange(settingName, value)
    else
        if type(self.settings.noteExplicitChange) == "function" then self.settings:noteExplicitChange(settingName) end
        self.settings[settingName] = value
        self.settings:save()
        SoilLogger.info("Setting '%s' changed to %s", settingName, tostring(value))
    end
end

-- Refresh UI elements to match current settings values
function SoilSettingsUI:refreshUI()
    -- Find the current settings frame
    if not g_gui or not g_gui.screenControllers then return end
    local inGameMenu = g_gui.screenControllers[InGameMenu]
    if not inGameMenu or not inGameMenu.pageSettings then return end
    local frame = inGameMenu.pageSettings
    if not frame.soilFertilizer_initDone then return end

    for _, id in ipairs(VANILLA_SETTINGS) do
        local def = SettingsSchema.byId[id]
        if def then
            local element = frame["soilFertilizer_" .. def.uiId]
            if element and element.setIsChecked then
                element:setIsChecked(self.settings[def.id] == true, false, false)
            end
        end
    end
end

--- Re-enable/disable all settings elements based on current admin status.
--- Called on every frame open so that players who gain admin after first open are handled.
function SoilSettingsUI:updateAdminState(frame)
    if not frame.soilFertilizer_initDone then return end
    local isAdmin = self:isPlayerAdmin()

    for _, id in ipairs(VANILLA_SETTINGS) do
        local def = SettingsSchema.byId[id]
        if def then
            local element = frame["soilFertilizer_" .. def.uiId]
            if element and element.setIsEnabled then
                element:setIsEnabled(isAdmin)
                if element.setToolTipText then
                    element:setToolTipText(isAdmin and "" or "Admin only")
                end
            end
        end
    end
end

--- Take the mod's ONE INPUT_BINDINGS_CHANGED subscription. The manager's post-load door
--- calls it, so a key change made before this page has ever opened is heard: SettingsHub's
--- keybind dialog commits without the page, and in a vehicle nothing else re-registers the
--- on-foot keys. onFrameOpen calls it again once the header element exists.
function SoilSettingsUI:subscribeBindingChanges()
    if g_messageCenter == nil or MessageType == nil
        or MessageType.INPUT_BINDINGS_CHANGED == nil then return end
    -- The message centre lives for the game session and does not dedupe subscribers.
    -- Drop the PREVIOUS subscriber first, then record this one. Passing `self` here
    -- would leave the previous mission's closure alive, which is exactly the
    -- accumulation this is meant to stop.
    SoilSettingsUI.releaseHeaderSubscription()
    SoilSettingsUI._headerSubscriber = self
    pcall(function()
        g_messageCenter:subscribe(MessageType.INPUT_BINDINGS_CHANGED,
            function()
                -- F201: the mod's ONE binding-change subscriber, so the stale
                -- active-binding repair and the context re-registration ride here
                -- too. Cleanup first, then re-register, then the cosmetic label.
                pcall(function()
                    if SoilContextInput ~= nil and SoilFertilityManager ~= nil
                        and type(SoilContextInput.onBindingsChanged) == "function" then
                        SoilContextInput.onBindingsChanged(
                            SoilContextInput.record(SoilFertilityManager, "_f201Input"),
                            g_inputBinding)
                    end
                end)
                pcall(function()
                    if self._headerEl == nil then return end  -- page not opened yet
                    local h = ""
                    if SoilLiveHint ~= nil and SoilLiveHint.chord ~= nil then
                        local c2 = SoilLiveHint.chord("SF_OPEN_SETTINGS")
                        if type(c2) == "string" and c2 ~= "" then
                            h = "  (" .. c2 .. " for full settings)"
                        end
                    end
                    self._headerEl:setText((tr("sf_section")
                        or "Soil & Fertilizer") .. h)
                end)
            end, self)
    end)
end

--- Called when InGameMenuSettingsFrame opens.
--- Only injects the 3 core settings kept in the vanilla page.
function SoilSettingsUI:onFrameOpen(frame)
    if frame.soilFertilizer_initDone then
        self:updateAdminState(frame)
        self:updateGameSettings(frame)
        return
    end

    local layout = frame.gameSettingsLayout
    if not layout then
        SoilLogger.warning("gameSettingsLayout not found on frame")
        return
    end

    local isAdmin = self:isPlayerAdmin()

    -- Section header with hint to open full settings panel
    -- The old "(SHIFT+O ...)" named a key SF_OPEN_SETTINGS does not ship on
    -- (Right Shift+S by default). Read the chord live from Soil's own
    -- helper rather than printing any default.
    local sfHint = ""
    if SoilLiveHint ~= nil and SoilLiveHint.chord ~= nil then
        local c = SoilLiveHint.chord("SF_OPEN_SETTINGS")
        if type(c) == "string" and c ~= "" then
            sfHint = "  (" .. c .. " for full settings)"
        end
    end
    local ok, err = pcall(UIHelper.createSectionHeader, layout,
        (tr("sf_section") or "Soil & Fertilizer") .. sfHint)
    -- The header is injected once per frame (soilFertilizer_initDone), so its chord is
    -- kept current by the binding-change subscriber. createSectionHeader returns the
    -- element, which pcall hands back as its second value on success. Subscribing
    -- again replaces the post-load subscriber; it never adds a second one.
    if ok and err ~= nil then
        self._headerEl = err
        self:subscribeBindingChanges()
    end
    if not ok then
        SoilLogger.warning("Failed to create section header: %s", tostring(err))
    end

    -- Only inject: enabled, showNotifications, debugMode
    for _, id in ipairs(VANILLA_SETTINGS) do
        local def = SettingsSchema.byId[id]
        if def and def.type == "boolean" then
            local callbackName = "on_" .. def.id .. "_Changed"
            local title   = tr(def.uiId .. "_short") or def.id
            local tooltip = tr(def.uiId .. "_long")  or ""
            local ok3, element = pcall(UIHelper.createBinaryOption, layout,
                SoilSettingsUI, callbackName, title, tooltip)
            if ok3 and element then
                local shouldDisable = not def.localOnly and not isAdmin
                if shouldDisable and element.setIsEnabled then
                    element:setIsEnabled(false)
                    if element.setToolTipText then element:setToolTipText("Admin only") end
                end
                frame["soilFertilizer_" .. def.uiId] = element
            else
                SoilLogger.warning("Failed to create toggle for %s: %s", id, tostring(element))
            end
        end
    end

    layout:invalidateLayout()
    if frame.updateAlternatingElements then frame:updateAlternatingElements(layout) end
    if frame.updateGeneralSettings     then frame:updateGeneralSettings(layout)     end

    frame.soilFertilizer_initDone = true
    self:updateGameSettings(frame)
    SoilLogger.info("Vanilla settings UI injected (3 core settings, Admin: %s)", tostring(isAdmin))
end

--- Sync the 3 vanilla settings elements with current values.
function SoilSettingsUI:updateGameSettings(frame)
    if not frame.soilFertilizer_initDone then return end

    for _, id in ipairs(VANILLA_SETTINGS) do
        local def = SettingsSchema.byId[id]
        if def then
            local element = frame["soilFertilizer_" .. def.uiId]
            if element then
                local val = self.settings[def.id]
                if def.type == "boolean" and element.setIsChecked then
                    element:setIsChecked(val == true, false, false)
                end
            end
        end
    end
end

-- Callbacks for the vanilla settings only
for _, id in ipairs(VANILLA_SETTINGS) do
    local def = SettingsSchema.byId[id]
    if def then
        SoilSettingsUI["on_" .. def.id .. "_Changed"] = function(self, state)
            if not g_SoilFertilityManager or not g_SoilFertilityManager.settingsUI then return end
            local isChecked = (state == BinaryOptionElement.STATE_RIGHT)
            g_SoilFertilityManager.settingsUI:requestSettingChange(def.id, isChecked)
        end
    end
end

-- Install hooks at file-load time (runs once, never accumulates on level reload)
local function init()
    InGameMenuSettingsFrame.onFrameOpen = Utils.appendedFunction(
        InGameMenuSettingsFrame.onFrameOpen,
        function(frame)
            if g_SoilFertilityManager and g_SoilFertilityManager.settingsUI then
                g_SoilFertilityManager.settingsUI:onFrameOpen(frame)
            end
        end
    )

    InGameMenuSettingsFrame.updateGameSettings = Utils.appendedFunction(
        InGameMenuSettingsFrame.updateGameSettings,
        function(frame)
            if g_SoilFertilityManager and g_SoilFertilityManager.settingsUI then
                g_SoilFertilityManager.settingsUI:updateGameSettings(frame)
            end
        end
    )

    SoilLogger.info("Settings UI hooks installed (file-load time)")
end

init()

--- Remove the header's binding-change subscription. Called before taking a new
--- one and from teardown, so a second mission in one session cannot inherit the
--- first mission's header element.
function SoilSettingsUI.releaseHeaderSubscription(target)
    local t = target or SoilSettingsUI._headerSubscriber
    if t == nil then return end
    if g_messageCenter ~= nil and MessageType ~= nil
        and MessageType.INPUT_BINDINGS_CHANGED ~= nil then
        pcall(function()
            g_messageCenter:unsubscribe(MessageType.INPUT_BINDINGS_CHANGED, t)
        end)
    end
    SoilSettingsUI._headerSubscriber = nil
end

if FSBaseMission ~= nil and Utils ~= nil and Utils.prependedFunction ~= nil then
    FSBaseMission.delete = Utils.prependedFunction(FSBaseMission.delete, function()
        SoilSettingsUI.releaseHeaderSubscription()
    end)
end
