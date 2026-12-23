-- =========================================================
-- FS25 Realistic Soil & Fertilizer
-- =========================================================
-- Soil HUD Overlay - live field soil monitor
-- Shows N/P/K/pH/OM for the field the player is standing on.
-- Toggle with J key. Shift+H to enter HUD edit mode; RMB or Shift+H again to exit.
-- =========================================================
-- Author: TisonK
-- =========================================================
---@class SoilHUD

-- BUILD 17:57 + ATTN 18:02 (Wizard hot-reload law, FS25-HotReload-Guide.md Part 1):
-- reuse the existing class table on Ctrl+R reload so updated methods land on the
-- table live metatables already reference, instead of orphaning it.
SoilHUD = SoilHUD or {}
local SoilHUD_mt = Class(SoilHUD)

-- RSF-F345 wave 1: the status tokens "Good" / "Fair" / "Poor" / "Unknown" are internal
-- values (colour keys in statusColor, comparisons in overallStatus and the grade fold).
-- They are translated at the render call only; nothing that produces or compares
-- them changes. hasText gates getText, which is what closes the missing-key hole:
-- the engine's I18N:getText returns a "Missing '<key>' in l10n" string on a miss,
-- never nil, so a bare `getText(key) or fallback` can put that on screen. The
-- "$l10n_<key>" rejection mirrors this file's sibling tr() helpers, which guard
-- the placeholder shape other i18n shims in the ecosystem hand back. A missing
-- key renders today's bare English token and never a key name.
SoilHUD.STATUS_TEXT_KEYS = {
    Good    = "sf_hud_status_good",
    Fair    = "sf_hud_status_fair",
    Poor    = "sf_hud_status_poor",
    Unknown = "sf_hud_status_unknown",
}
function SoilHUD.statusText(status)
    local key = SoilHUD.STATUS_TEXT_KEYS[status]
    if key and g_i18n and g_i18n.hasText and g_i18n.getText then
        local ok, has = pcall(g_i18n.hasText, g_i18n, key)
        if ok and has == true then
            local okText, text = pcall(g_i18n.getText, g_i18n, key)
            if okText and type(text) == "string" and text ~= "" and text ~= ("$l10n_" .. key) then
                return text
            end
        end
    end
    return status
end

-- ── Scale / resize ──────────────────────────────────────
SoilHUD.MIN_SCALE          = 0.60
SoilHUD.MAX_SCALE          = 1.80
SoilHUD.RESIZE_HANDLE_SIZE = 0.008
-- Wizard 2026-08-21 width wave: left/right edge drag adjusts a width multiplier,
-- independent of corner-scale (NPCFavor/Workplace pattern, suite-wide). Interior
-- text anchors already derive proportionally from the panel width (see BASE_W
-- note above), so the content stretches with the pane.
SoilHUD.MIN_WIDTH_MULT = 0.7
SoilHUD.MAX_WIDTH_MULT = 2.5
SoilHUD.EDGE_BAND_W    = 0.008
SoilHUD.EDGE_SENS      = 3.0

-- ── Base panel dimensions at scale 1.0 ─────────────────
-- BUILD 14:39 (Sam DESIGN 14:20): 0.190 -> 0.180. Every panel surface, column and
-- text anchor in this file derives proportionally from BASE_W * scale, so the whole
-- layout adapts to the narrower width - no absolute offsets to clip.
SoilHUD.BASE_W = 0.180
SoilHUD.BASE_H = 0.228   -- Default fallback height

-- ── Layout constants at scale 1.0 ──────────────────────
SoilHUD.TITLE_H   = 0.024   -- title accent bar height
SoilHUD.ROW_H     = 0.022   -- nutrient row height
local sharedTextStyle = SoilHUDStyleRenderer ~= nil and SoilHUDStyleRenderer.STYLE
    or { bodyFontSize = 12, lineHeight = 1.45, padding = 0.005 }
SoilHUD.LINE_H    = (sharedTextStyle.bodyFontSize * sharedTextStyle.lineHeight) / 1000
SoilHUD.PAD       = sharedTextStyle.padding
-- The medium/default opacity follows MasterHUD's canonical panel style. The
-- other four Soil transparency choices remain explicit per-player overrides.
if SoilConstants ~= nil and SoilConstants.HUD ~= nil
and type(SoilConstants.HUD.TRANSPARENCY_LEVELS) == "table"
and type(sharedTextStyle.bgAlpha) == "number" then
    SoilConstants.HUD.TRANSPARENCY_LEVELS[3] = sharedTextStyle.bgAlpha
end
-- Six pixels at 1080p: the same bar height used by FillLevelsDisplay and the
-- base-game feed-mixer HUD extension.
SoilHUD.BAR_H     = 0.005556
SoilHUD.BAR_W     = 0.095   -- nutrient bar width

-- ── Colors ──────────────────────────────────────────────
SoilHUD.C_BG         = {0.05, 0.05, 0.05, 0.82}   -- dark, matches native Field Info
SoilHUD.C_TITLE_BG   = {0.10, 0.10, 0.10, 0.90}   -- subtle dark header, no colored accent
SoilHUD.C_BORDER     = {0.20, 0.20, 0.20, 0.40}   -- neutral dark border
SoilHUD.C_DIVIDER    = {0.25, 0.25, 0.25, 0.45}   -- neutral divider
SoilHUD.C_SHADOW     = {0.00, 0.00, 0.00, 0.30}
SoilHUD.C_BAR_BG     = {0.18, 0.18, 0.18, 0.90}   -- neutral bar track
SoilHUD.C_GOOD       = {0.25, 0.85, 0.25, 1.00}   -- green  - data color, keep
SoilHUD.C_FAIR       = {0.90, 0.82, 0.18, 1.00}   -- yellow - data color, keep
SoilHUD.C_POOR       = {0.88, 0.25, 0.25, 1.00}   -- red    - data color, keep
-- Okabe-Ito colorblind-safe palette (orange / yellow / blue)
SoilHUD.CB_GOOD      = {0.00, 0.45, 0.70, 1.00}   -- blue
SoilHUD.CB_FAIR      = {0.94, 0.86, 0.00, 1.00}   -- yellow
SoilHUD.CB_POOR      = {0.90, 0.37, 0.00, 1.00}   -- vermillion/orange
SoilHUD.C_LABEL      = {0.72, 0.72, 0.72, 1.00}   -- neutral gray, no green tint
SoilHUD.C_VALUE      = {1.00, 1.00, 1.00, 1.00}
SoilHUD.C_DIM        = {0.52, 0.52, 0.52, 0.85}   -- neutral dim
SoilHUD.C_HINT       = {0.45, 0.45, 0.58, 0.75}
SoilHUD.C_EDIT_HDL   = {0.20, 0.60, 1.00, 0.85}

-- ── Field detection throttle ────────────────────────────
SoilHUD.FIELD_DETECT_INTERVAL = 0.5   -- seconds between position queries

-- Resolve the style contract once per MasterHUD/mission renderer binding. A HUD
-- panel draws many text runs each frame; probing the external API and allocating
-- its copied defaults for every run needlessly multiplies that work.
function SoilHUD.invalidateRendererBinding()
    SoilHUD._rendererBinding = nil
end

local function validSharedStyle(style, schema, canonical)
    if type(style) ~= "table" or style.schemaVersion ~= schema then return false end
    for _, key in ipairs({ "titleFontSize", "bodyFontSize", "secondaryFontSize", "lineHeight", "padding", "gap", "bgAlpha" }) do
        if type(style[key]) ~= "number" or style[key] ~= style[key]
        or style[key] == math.huge or style[key] == -math.huge then return false end
        if type(canonical) == "table" and style[key] ~= canonical[key] then return false end
    end
    return style.titleFontSize > 0 and style.bodyFontSize > 0 and style.secondaryFontSize > 0
        and style.lineHeight > 0 and style.padding >= 0 and style.gap >= 0
        and style.bgAlpha >= 0 and style.bgAlpha <= 1
end

function SoilHUD.resolveRendererBinding()
    local mission = g_currentMission
    local missionHud = type(mission) == "table" and mission.masterHUD or nil
    local globalHud = g_masterHUD
    local hostHud = missionHud or globalHud
    local hostRenderer = type(hostHud) == "table" and hostHud.renderer or nil
    local bundledClass = SoilHUDStyleRenderer
    local bundledStyle = bundledClass ~= nil and bundledClass.STYLE or nil
    local old = SoilHUD._rendererBinding
    if old ~= nil and old.mission == mission and old.missionHud == missionHud
    and old.globalHud == globalHud and old.hostRenderer == hostRenderer
    and old.bundledClass == bundledClass and old.bundledStyle == bundledStyle then
        return old
    end

    local schema = bundledClass ~= nil and bundledClass.STYLE_SCHEMA or 1
    local hostStyle
    if type(hostRenderer) == "table" and type(hostRenderer.getStyleDefaults) == "function" then
        local ok, result = pcall(hostRenderer.getStyleDefaults, hostRenderer)
        if ok and validSharedStyle(result, schema, bundledStyle) then hostStyle = result end
    end
    local compatible = type(hostRenderer) == "table"
        and type(hostRenderer.renderPanel) == "function"
        and type(hostRenderer.renderProgressBar) == "function"
        and type(hostRenderer.renderTextAt) == "function"
        and hostStyle ~= nil

    if not compatible and SoilHUD._standaloneStyleRenderer == nil and bundledClass ~= nil then
        SoilHUD._standaloneStyleRenderer = bundledClass.new()
    end
    local renderer = compatible and hostRenderer or SoilHUD._standaloneStyleRenderer
    local style = compatible and hostStyle or bundledStyle
    if style == nil then
        style = { schemaVersion = schema, titleFontSize = 14, bodyFontSize = 12,
            secondaryFontSize = 10, lineHeight = 1.45, padding = 0.005,
            gap = 0.006, bgAlpha = 0.6 }
    end
    local binding = { mission = mission, missionHud = missionHud, globalHud = globalHud,
        hostRenderer = hostRenderer, bundledClass = bundledClass, bundledStyle = bundledStyle,
        renderer = renderer, style = style, compatibleHost = compatible }
    SoilHUD._rendererBinding = binding
    return binding
end

-- Panels, bars and text all use this same compatibility decision. An old host
-- renderer is bypassed as a unit so its chrome cannot disagree with its text.
function SoilHUD.getBaseGameRenderer()
    return SoilHUD.resolveRendererBinding().renderer
end

function SoilHUD.getSharedTextRenderer()
    return SoilHUD.resolveRendererBinding().renderer
end

function SoilHUD.getStyleDefaults()
    return SoilHUD.resolveRendererBinding().style
end

function SoilHUD.getTextSize(role, scale)
    local style = SoilHUD.getStyleDefaults()
    local size = role == "title" and style.titleFontSize
        or (role == "secondary" and style.secondaryFontSize or style.bodyFontSize)
    return (size or style.titleFontSize or 14) / 1000 * (scale or 1)
end

function SoilHUD.getPanelOpacity(settings)
    local levels = SoilConstants ~= nil and SoilConstants.HUD ~= nil
        and SoilConstants.HUD.TRANSPARENCY_LEVELS or nil
    local index = settings ~= nil and settings.hudTransparency or 3
    local style = SoilHUD.getStyleDefaults()
    return levels ~= nil and levels[index] or style.bgAlpha or 0.6
end

SoilHUD._textStyle = SoilHUD._textStyle or {
    color = { 1, 1, 1, 1 },
    alignment = RenderText ~= nil and RenderText.ALIGN_LEFT or 0,
    bold = false,
}

function SoilHUD.setTextColor(r, g, b, a)
    SoilHUD._textStyle.color = { r or 1, g or 1, b or 1, a or 1 }
    if type(setTextColor) == "function" then setTextColor(r or 1, g or 1, b or 1, a or 1) end
end

function SoilHUD.setTextAlignment(alignment)
    local alignLeft = RenderText ~= nil and RenderText.ALIGN_LEFT or 0
    SoilHUD._textStyle.alignment = alignment or alignLeft
    if type(setTextAlignment) == "function" then setTextAlignment(SoilHUD._textStyle.alignment) end
end

function SoilHUD.setTextBold(enabled)
    SoilHUD._textStyle.bold = enabled == true
    if type(setTextBold) == "function" then setTextBold(SoilHUD._textStyle.bold) end
end

function SoilHUD.resetTextStyle()
    local alignLeft = RenderText ~= nil and RenderText.ALIGN_LEFT or 0
    SoilHUD._textStyle.color = { 1, 1, 1, 1 }
    SoilHUD._textStyle.alignment = alignLeft
    SoilHUD._textStyle.bold = false
    if type(setTextAlignment) == "function" then setTextAlignment(alignLeft) end
    if type(setTextBold) == "function" then setTextBold(false) end
    if type(setTextColor) == "function" then setTextColor(1, 1, 1, 1) end
end

function SoilHUD.drawStyledText(x, y, size, text)
    local style = SoilHUD._textStyle
    local renderer = SoilHUD.getSharedTextRenderer()
    if renderer ~= nil and type(renderer.renderTextAt) == "function"
    and renderer:renderTextAt(x, y, size, text, style.color, style.alignment, style.bold) then
        -- MasterHUD deliberately resets native text state after each shared
        -- run; restore Soil's tracked state for the next row in this panel.
        if type(setTextColor) == "function" then setTextColor(style.color[1], style.color[2], style.color[3], style.color[4]) end
        if type(setTextAlignment) == "function" then setTextAlignment(style.alignment) end
        if type(setTextBold) == "function" then setTextBold(style.bold) end
        return true
    end
    renderText(x, y, size, tostring(text or ""))
    return true
end

function SoilHUD.releaseStyleRenderer()
    local renderer = SoilHUD._standaloneStyleRenderer
    if renderer ~= nil and renderer.delete ~= nil then renderer:delete() end
    SoilHUD._standaloneStyleRenderer = nil
    SoilHUD.invalidateRendererBinding()
end

function SoilHUD.getSeparatorHeight()
    return g_pixelSizeY or (1 / 1080)
end

function SoilHUD.new(soilSystem, settings)
    local self = setmetatable({}, SoilHUD_mt)

    self.soilSystem  = soilSystem
    self.settings    = settings
    self.initialized = false
    self.visible     = true

    -- Position (from preset, overridden by drag)
    local defaultPos = SoilConstants.HUD.POSITIONS[1]
    self.panelX          = defaultPos.x
    self.panelY          = defaultPos.y
    self.lastHudPosition = nil

    -- Scale & edit state
    self.scale            = 1.085710   -- factory suite layout (Wizard 2026-08-22)
    self.editMode         = false
    self.dragging         = false
    self.resizing         = false
    self.dragOffsetX      = 0
    self.dragOffsetY      = 0
    self.resizeStartX     = 0
    self.resizeStartY     = 0
    self.resizeStartScale = 1.0
    self.hoverCorner      = nil
    self.animTimer        = 0

    -- Width state (edge-drag, NPCFavor/Workplace pattern)
    self.widthMult          = 0.967188   -- factory suite layout (Wizard 2026-08-22 21:xx capture)
    self.edgeDragging       = nil   -- nil | "left" | "right"
    self.edgeDragStartX     = 0
    self.edgeDragStartWidth = 1.0

    -- Sub-panel free positioning (independent mode)
    self.freePos        = { appRate = {}, varRate = {}, smartSensor = {} }
    self.draggingSubKey = nil   -- key into freePos while dragging a sub-panel
    self.subDragOffX    = 0
    self.subDragOffY    = 0
    self.subDragMoved   = false
    self.subDragStartX  = 0
    self.subDragStartY  = 0
    self.subDragHadPos  = false
    self.appRateDrawRect = nil

    -- Loaded-from-disk collapsed states applied on first panel draw
    self.savedCollapsed = { varRate = false, smartSensor = false }

    -- Camera freeze (NPCFavor pattern)
    self.savedCamRotX = nil
    self.savedCamRotY = nil
    self.savedCamRotZ = nil
    -- Vehicle camera freeze (the driven vehicle's active VehicleCamera)
    self.savedVehicleCamRotX = nil
    self.savedVehicleCamRotY = nil

    -- Field detection cache (throttled)
    self.cachedFieldId    = nil
    self.cachedFieldInfo  = nil
    self.fieldDetectTimer = 0

    -- Pre-formatted display strings (updated in refreshFieldData at 2 Hz, not in draw at 60 FPS)
    self._fmt_fieldText = nil
    self._fmt_cropText  = nil
    self._fmt_pHStr     = nil
    self._fmt_omStr     = nil
    self._fmt_N         = nil
    self._fmt_P         = nil
    self._fmt_K         = nil

    -- Cached sprayer state (updated in update(), consumed in draw())
    self._cachedSprayer    = nil
    self._cachedFillType   = nil
    self._cachedProfile    = nil
    self._cachedRateMult   = 1.0
    self._cachedTargetMode = false
    self._cachedTargetView = nil   -- SF-73 section 7: the rate panel's target block
    self._targetMemory     = {}    -- vehicle -> what this HUD saw of its target results

    -- Height dirty flag: set by refreshFieldData, cleared after calculateHeight()
    self._heightDirty = true

    -- Mini-report display-mode stabilizer: prevents rapid cell↔field-avg flipping (#531)
    self._miniLastIsCell      = nil
    self._miniModePendingAt   = nil
    self._miniStableSamples   = nil
    self._miniStableCellLabel = nil

    -- Single overlay handle
    self.fillOverlay = nil

    -- Native FS25 InfoDisplay box (appears alongside base game FIELD INFO panel)
    self.fieldInfoBox = nil

    return self
end

-- ── Initialize ───────────────────────────────────────────
function SoilHUD:initialize()
    if self.initialized then return true end
    self:updatePosition()
    self:loadLayout()   -- override preset with saved position/scale if available

    if createImageOverlay ~= nil then
        self.fillOverlay = createImageOverlay("dataS/menu/base/graph_pixel.dds")
    else
        SoilLogger.warning("SoilHUD: createImageOverlay not available")
    end

    -- NOTE: we used to spawn a standalone InfoDisplayKeyValueBox here
    -- (g_currentMission.hud.infoDisplay:createBox(...)) as a sibling panel next to the
    -- base game's FIELD INFO box. That never matched the feature description ("Show soil
    -- nutrients in the native Field Info panel") and produced a duplicate floating panel.
    -- Soil data is now injected directly into the base game's own box - see
    -- HookManager:installNativeFieldInfoHook(), which appends to
    -- PlayerHUDUpdater.fieldAddFarmland. self.fieldInfoBox is kept nil/unused so the old
    -- delete()/destroyBox() guards remain harmless no-ops.
    self.fieldInfoBox = nil

    self.initialized = true
    SoilLogger.info("SoilHUD initialized at (%.3f, %.3f) scale=%.2f", self.panelX, self.panelY, self.scale)
    return true
end

-- ── Delete ───────────────────────────────────────────────
function SoilHUD:delete()
    if self.editMode then self:exitEditMode() end
    if self.fillOverlay then
        delete(self.fillOverlay)
        self.fillOverlay = nil
    end
    -- Remove the native FieldInfoBox from the HUD before shutdown
    if self.fieldInfoBox then
        if g_currentMission and g_currentMission.hud and g_currentMission.hud.infoDisplay then
            pcall(function()
                g_currentMission.hud.infoDisplay:destroyBox(self.fieldInfoBox)
            end)
        end
        self.fieldInfoBox = nil
    end
    self.initialized = false
    SoilHUD.releaseStyleRenderer()
end

-- ── Position preset ──────────────────────────────────────
function SoilHUD:updatePosition()
    -- hudPosition 6 = Custom: use whatever loadLayout() restored, don't overwrite
    if (self.settings.hudPosition or 1) == 6 then return end
    local pos = SoilConstants.HUD.POSITIONS[self.settings.hudPosition or 1]
    if pos then
        self.panelX = pos.x
        self.panelY = pos.y
    end
end

-- ── Edit mode ────────────────────────────────────────────
function SoilHUD:enterEditMode()
    -- An uninitialized HUD draws nothing; edit mode on it would lock the cursor and
    -- freeze the camera every frame around an invisible panel. (The mod loaded
    -- disabled, or initialize raised: see SoilFertilityManager:onMissionLoaded.)
    if not self.initialized then return end
    self.editMode = true
    self.dragging = false
    self.subDragMoved = false
    self.movedInEditMode = false
    if g_inputBinding and g_inputBinding.setShowMouseCursor then
        g_inputBinding:setShowMouseCursor(true, true)
    end
    if getCamera and getRotation then
        local ok, cam = pcall(getCamera)
        if ok and cam and cam ~= 0 then
            local ok2, rx, ry, rz = pcall(getRotation, cam)
            if ok2 then
                self.savedCamRotX, self.savedCamRotY, self.savedCamRotZ = rx, ry, rz
            end
        end
    end
    -- Also freeze the vehicle camera of the vehicle the player is in (handles in-vehicle camera orbit)
    self.savedVehicleCamRotX = nil
    self.savedVehicleCamRotY = nil
    local ac = SoilUtils.getLocalPlayerVehicleCamera()
    if ac then
        self.savedVehicleCamRotX = ac.rotX
        self.savedVehicleCamRotY = ac.rotY
    end
    SoilLogger.debug("[SoilHUD] Edit mode ON")
end

function SoilHUD:exitEditMode()
    if self.draggingSubKey and not self.subDragMoved and not self.subDragHadPos then
        self.freePos[self.draggingSubKey] = nil
    end
    self.editMode       = false
    self.dragging       = false
    self.resizing       = false
    self.edgeDragging   = nil
    self.hoverCorner    = nil
    self.draggingSubKey = nil
    self.subDragMoved   = false
    self.subDragHadPos  = false
    self.savedCamRotX, self.savedCamRotY, self.savedCamRotZ = nil, nil, nil
    self.savedVehicleCamRotX = nil
    self.savedVehicleCamRotY = nil
    if g_inputBinding and g_inputBinding.setShowMouseCursor then
        g_inputBinding:setShowMouseCursor(false)
    end
    self:saveLayout()
    -- If the player actually moved/resized, switch setting to Custom (6)
    if self.movedInEditMode then
        self.movedInEditMode = false
        self.settings.hudPosition = 6
        self.settings:save()
        if g_SoilFertilityManager and g_SoilFertilityManager.settingsUI then
            g_SoilFertilityManager.settingsUI:refreshUI()
        end
    end
    SoilLogger.debug("[SoilHUD] Edit mode OFF - pos=(%.3f,%.3f) scale=%.2f",
        self.panelX, self.panelY, self.scale)
end

-- ── HUD layout persistence ────────────────────────────────
function SoilHUD:getLayoutPath()
    local base = SettingsManager and SettingsManager.getModProfileDir and SettingsManager.getModProfileDir()
    if base then
        return base .. "/HUD/hud.xml"
    end
    -- Fallback for self-hosted / singleplayer environments without a profile path.
    if g_currentMission and g_currentMission.missionInfo and g_currentMission.missionInfo.savegameDirectory then
        return g_currentMission.missionInfo.savegameDirectory .. "/FS25_SoilFertilizer_hud.xml"
    end
end

function SoilHUD:saveLayout()
    -- hud.xml is per player profile and shared by every savegame. An uninitialized HUD
    -- (the mod loaded disabled, or initialize raised) never read it, so writing would
    -- replace the player's layout with the constructor defaults.
    if not self.initialized then return end
    local path = self:getLayoutPath()
    if not path then return end
    local xml = XMLFile.create("sf_hud", path, "hudLayout")
    if xml then
        xml:setFloat("hudLayout.panelX",  self.panelX)
        xml:setFloat("hudLayout.panelY",  self.panelY)
        xml:setFloat("hudLayout.scale",   self.scale)
        xml:setFloat("hudLayout.widthMult", self.widthMult or 1.0)
        xml:setBool("hudLayout.visible",  self.visible)

        -- Sub-panel free positions
        do
            local fp = self.freePos["appRate"]
            if fp and fp.x ~= nil then
                xml:setFloat("hudLayout.freePosX_appRate", fp.x)
                xml:setFloat("hudLayout.freePosY_appRate", fp.y)
            end
        end
        do
            local fp = self.freePos["varRate"]
            if fp and fp.x ~= nil then
                xml:setFloat("hudLayout.freePosX_varRate", fp.x)
                xml:setFloat("hudLayout.freePosY_varRate", fp.y)
            end
        end
        do
            local fp = self.freePos["smartSensor"]
            if fp and fp.x ~= nil then
                xml:setFloat("hudLayout.freePosX_smartSensor", fp.x)
                xml:setFloat("hudLayout.freePosY_smartSensor", fp.y)
            end
        end

        -- Sub-panel collapsed states
        local sfm = g_SoilFertilityManager
        -- A panel retired this session (its initialize raised) keeps the state it loaded
        -- with, instead of dropping the key and coming back expanded next time.
        local kept = self.savedCollapsed or {}
        if sfm and sfm.variableRatePanel then
            xml:setBool("hudLayout.collapsed_varRate", sfm.variableRatePanel.collapsed)
        elseif kept.varRate ~= nil then
            xml:setBool("hudLayout.collapsed_varRate", kept.varRate)
        end
        if sfm and sfm.smartSensorPanel then
            xml:setBool("hudLayout.collapsed_smartSensor", sfm.smartSensorPanel.collapsed)
        elseif kept.smartSensor ~= nil then
            xml:setBool("hudLayout.collapsed_smartSensor", kept.smartSensor)
        end

        xml:save()
        xml:delete()
    end
end

function SoilHUD:loadLayout()
    local path = self:getLayoutPath()
    if not path or not fileExists(path) then return end
    local xml = XMLFile.load("sf_hud", path)
    if xml then
        self.panelX  = xml:getFloat("hudLayout.panelX",  self.panelX)
        self.panelY  = xml:getFloat("hudLayout.panelY",  self.panelY)
        self.scale   = xml:getFloat("hudLayout.scale",   self.scale)
        self.widthMult = math.max(SoilHUD.MIN_WIDTH_MULT, math.min(SoilHUD.MAX_WIDTH_MULT,
            xml:getFloat("hudLayout.widthMult", self.widthMult or 1.0)))
        self.visible = xml:getBool("hudLayout.visible",  self.visible)

        -- Sub-panel free positions
        do
            local x = xml:getFloat("hudLayout.freePosX_appRate", nil)
            local y = xml:getFloat("hudLayout.freePosY_appRate", nil)
            if x ~= nil and y ~= nil then self.freePos["appRate"] = { x = x, y = y } end
        end
        do
            local x = xml:getFloat("hudLayout.freePosX_varRate", nil)
            local y = xml:getFloat("hudLayout.freePosY_varRate", nil)
            if x ~= nil and y ~= nil then self.freePos["varRate"] = { x = x, y = y } end
        end
        do
            local x = xml:getFloat("hudLayout.freePosX_smartSensor", nil)
            local y = xml:getFloat("hudLayout.freePosY_smartSensor", nil)
            if x ~= nil and y ~= nil then self.freePos["smartSensor"] = { x = x, y = y } end
        end

        -- Sub-panel collapsed states (applied on first draw since panels may not exist yet)
        self.savedCollapsed = {
            varRate     = xml:getBool("hudLayout.collapsed_varRate",     false),
            smartSensor = xml:getBool("hudLayout.collapsed_smartSensor", false),
        }

        xml:delete()
        SoilLogger.info("[SoilHUD] Layout loaded: pos=(%.3f,%.3f) scale=%.2f", self.panelX, self.panelY, self.scale)
    end
end

-- ── Geometry helpers ─────────────────────────────────────
function SoilHUD:getDetailRowCount(info)
    if info == nil or info.simDisabled then return 0 end

    local rows = 0
    local mgr = g_SoilFertilityManager
    if mgr and mgr.settings then
        if mgr.settings.weedPressure
            and ((info.weedPressure or 0) > 0 or info.herbicideActive) then rows = rows + 1 end
        if mgr.settings.pestPressure
            and ((info.pestPressure or 0) > 0 or info.insecticideActive) then rows = rows + 1 end
        if mgr.settings.diseasePressure
            and ((info.diseasePressure or 0) > 0 or info.fungicideActive) then rows = rows + 1 end
        if self._cachedSprayer then
            if (info.coverageFraction or 0) > 0 then rows = rows + 1 end
            if (info.sessionCoverageFraction or 0) > 0 then rows = rows + 1 end
        end
        if mgr.settings.compactionEnabled and (info.compaction or 0) > 0 then
            rows = rows + 1
        end
    end
    -- RSF-F905: both burn rows need a KNOWN value. A client that has not received the
    -- pair draws neither, so the count must skip both or the panel height lies.
    local burnKnown = info.amendBurnKnown == true
    if burnKnown and (info.amendBurnPenalty or 0) > 0 then rows = rows + 1 end
    if burnKnown and (info.amendBurnPenalty or 0) <= 0 and info.amendBurnRisk == true then rows = rows + 1 end
    if info.yieldEfficiency then rows = rows + 1 end
    return rows
end

--- Leave the owning suite edit session when one exists; otherwise close the
--- standalone Soil editor and its two independently positioned vehicle panels.
function SoilHUD:exitOwningEditMode()
    local masterHUD = (g_currentMission ~= nil and g_currentMission.masterHUD) or g_masterHUD
    if masterHUD ~= nil and masterHUD.layoutEditMode
        and masterHUD.setLayoutEditMode ~= nil then
        masterHUD:setLayoutEditMode(false)
        return
    end

    self:exitEditMode()
    local sfm = g_SoilFertilityManager
    if sfm and sfm.sprayerInfoPanel then sfm.sprayerInfoPanel:exitEditMode() end
    if sfm and sfm.harvesterPanel   then sfm.harvesterPanel:exitEditMode()   end
end

function SoilHUD:calculateHeight()
    local h = SoilHUD.TITLE_H + SoilHUD.PAD

    local info = self.cachedFieldInfo
    local ys = SoilConstants and SoilConstants.YIELD_SENSITIVITY
    
    if info and info.simDisabled then
        -- Compact "field asleep" layout (#692): field/crop row + one message line, no metrics.
        h = h + SoilHUD.LINE_H        -- field / crop row
        h = h + SoilHUD.PAD * 1.6     -- divider gap before the message
        h = h + SoilHUD.LINE_H        -- asleep message line
        h = h + SoilHUD.PAD * 1.6     -- divider gap after the message
    elseif info then
        h = h + SoilHUD.LINE_H
        h = h + SoilHUD.PAD * 1.6

        h = h + SoilHUD.ROW_H * 3
        h = h + SoilHUD.PAD * 1.3

        h = h + SoilHUD.ROW_H   -- pH bar row
        h = h + SoilHUD.LINE_H  -- OM text row
        local detailRows = self:getDetailRowCount(info)
        -- One separator band before the hint is always present. A second band
        -- below OM is needed only when detail rows actually sit between them.
        if detailRows > 0 then h = h + SoilHUD.PAD * 1.3 end
        h = h + SoilHUD.LINE_H * detailRows
        h = h + SoilHUD.PAD * 1.3
    else
        h = h + SoilHUD.LINE_H
        h = h + SoilHUD.LINE_H * 4
    end

    h = h + SoilHUD.LINE_H
    h = h + SoilHUD.PAD

    self.currentHeight = h
end

-- ONE width source; every consumer (rect, draw, clamp, hit tests) reads this so
-- an edge-drag reshapes everything together.
function SoilHUD:getW()
    return SoilHUD.BASE_W * (self.widthMult or 1.0) * self.scale
end

-- Keep bounded gauges inside a width-resized panel while retaining the
-- trailer-sized maximum at normal/wide layouts. labelOffset is the space from
-- the content origin to the bar; rightReserve protects value/status text.
function SoilHUD:getMetricBarWidth(panelWidth, scale, labelOffset, rightReserve)
    local fixed = (SoilHUD.PAD * 2 + labelOffset + rightReserve) * scale
    local available = panelWidth - fixed
    return math.max(0.025 * scale, math.min(SoilHUD.BAR_W * scale, available))
end

function SoilHUD:getHUDRect()
    local s = self.scale
    local h = self.currentHeight or SoilHUD.BASE_H
    return self.panelX, self.panelY, self:getW(), h * s
end

function SoilHUD:isPointerOverHUD(posX, posY)
    local px, py, pw, ph = self:getHUDRect()
    return posX >= px and posX <= px + pw
       and posY >= py and posY <= py + ph
end

function SoilHUD:getResizeHandleRects()
    local px, py, pw, ph = self:getHUDRect()
    local hs = SoilHUD.RESIZE_HANDLE_SIZE
    return {
        bl = {x = px,        y = py,        w = hs, h = hs},
        br = {x = px+pw-hs,  y = py,        w = hs, h = hs},
        tl = {x = px,        y = py+ph-hs,  w = hs, h = hs},
        tr = {x = px+pw-hs,  y = py+ph-hs,  w = hs, h = hs},
    }
end

function SoilHUD:hitTestCorner(posX, posY)
    for key, r in pairs(self:getResizeHandleRects()) do
        if posX >= r.x and posX <= r.x + r.w
        and posY >= r.y and posY <= r.y + r.h then
            return key
        end
    end
    return nil
end

function SoilHUD:hitTestEdge(posX, posY)
    local band = SoilHUD.EDGE_BAND_W
    local px, py, pw, ph = self:getHUDRect()
    if posY >= py and posY <= py + ph then
        if posX >= px - band / 2 and posX <= px + band / 2 then return "left" end
        if posX >= px + pw - band / 2 and posX <= px + pw + band / 2 then return "right" end
    end
    return nil
end

function SoilHUD:clampPosition()
    local s = self.scale
    local h = self.currentHeight or SoilHUD.BASE_H
    local pw, ph = self:getW(), h * s
    self.panelX = math.max(0.01, math.min(1.0 - pw - 0.01, self.panelX))
    self.panelY = math.max(0.01, math.min(0.98 - ph, self.panelY))
end

-- ── Sub-panel helpers ────────────────────────────────────

-- Returns (x, y) for sub-panel key. Initialises to (defX, defY) on first call.
function SoilHUD:getFreePos(key, defX, defY)
    local fp = self.freePos[key]
    if not fp then self.freePos[key] = {} ; fp = self.freePos[key] end
    if fp.x == nil then
        fp.x = defX
        fp.y = defY
    end
    return fp.x, fp.y
end

-- Simple AABB hit test for a {x,y,w,h} rect.
function SoilHUD:hitRect(px, py, rect)
    if not rect then return false end
    return px >= rect.x and px <= rect.x + rect.w
       and py >= rect.y and py <= rect.y + rect.h
end

-- ── Mouse event ──────────────────────────────────────────
-- Returns true when the event is consumed so the caller can propagate eventUsed correctly.
function SoilHUD:onMouseEvent(posX, posY, isDown, isUp, button, eventUsed)
    if not self.initialized then return false end

    -- RMB: cancel/exit edit mode only. Never enters edit mode (that's Shift+H via SF_HUD_DRAG).
    -- This ensures RMB is never consumed during normal play, so CoursePlay and AutoDrive
    -- receive their RMB events uninterrupted.
    if isDown and button == Input.MOUSE_BUTTON_RIGHT then
        if self.editMode then
            self:exitOwningEditMode()
            return true
        end
        return false
    end

    -- BUILD 20:40 one-shot drag diagnostic (Brian 20:07: Soil orange, drag dead).
    -- Every gate below this comment reads correct from source, so the first LMB
    -- press in edit mode logs every gate's live value once - whichever one is
    -- false live is the fault, and if all print true while drag still fails, the
    -- press is dying UPSTREAM of this handler (listener order), which is engine
    -- territory, not this file's.
    if isDown and button == Input.MOUSE_BUTTON_LEFT and self.editMode and not self._dragDiagLogged then
        self._dragDiagLogged = true
        local px, py, pw, ph = self:getHUDRect()
        SoilLogger.info(
            "SoilHUD drag diag: enabled=%s showHUD=%s visible=%s over=%s click=%.3f,%.3f rect=%.3f,%.3f,%.3f,%.3f",
            tostring(self.settings.enabled), tostring(self.settings.showHUD),
            tostring(self.visible), tostring(self:isPointerOverHUD(posX, posY)),
            posX, posY, px, py, pw, ph)
    end

    if not self.settings.enabled then return false end
    if not self.settings.showHUD and not self.editMode then return false end
    if not self.visible and not self.editMode then return false end
    if not self.editMode then return false end

    -- Respect UI/input handlers that already claimed a new click. Ongoing Soil
    -- drags still receive move/up events below, so a captured edit cannot get
    -- stranded when another HUD reports the event as used.
    if isDown and button == Input.MOUSE_BUTTON_LEFT and eventUsed then
        return false
    end

    -- LMB down: start drag or resize
    if isDown and button == Input.MOUSE_BUTTON_LEFT then
        local sfm = g_SoilFertilityManager

        -- These two panels render after SoilHUD and therefore sit above it.
        -- The shared mouse listener dispatches SoilHUD first, so explicitly
        -- yield clicks inside their cached edit rectangles; their own handlers
        -- will claim the event later in the same dispatch.
        if sfm then
            -- Indexed by count, not ipairs: a panel retired at load leaves a nil hole.
            local directPanels = { sfm.harvesterPanel, sfm.sprayerInfoPanel }
            for i = 1, 2 do
                local panel = directPanels[i]
                local px = panel and panel._lastPanelX
                local py = panel and panel._lastPanelY
                local pw = panel and panel._lastPanelW
                local ph = panel and panel._lastPanelH
                if panel and panel.editMode
                    and type(px) == "number" and type(py) == "number"
                    and type(pw) == "number" and type(ph) == "number"
                    and posX >= px and posX <= px + pw
                    and posY >= py and posY <= py + ph then
                    return false
                end
            end
        end

        -- Sub-panels render after the main monitor, so they own overlapping
        -- pixels. Smart Sensor renders after Variable Rate and is tested first.
        if sfm then
            local subPanels = {
                { panel = sfm.smartSensorPanel,  key = "smartSensor" },
                { panel = sfm.variableRatePanel, key = "varRate" },
                { rect = self.appRateDrawRect,    key = "appRate" },
            }
            for _, sp in ipairs(subPanels) do
                local p = sp.panel
                if p and self:hitRect(posX, posY, p.collapseButtonRect) then
                    p.collapsed = not p.collapsed
                    self:saveLayout()
                    return true
                end
            end
            for _, sp in ipairs(subPanels) do
                local p = sp.panel
                local rect = sp.rect or (p and p.lastDrawRect)
                if self:hitRect(posX, posY, rect) then
                    self.draggingSubKey = sp.key
                    self.subDragMoved = false
                    local fp = self.freePos[sp.key]
                    self.subDragHadPos = fp ~= nil and fp.x ~= nil and fp.y ~= nil
                    self.subDragStartX = rect.x
                    self.subDragStartY = rect.y
                    self.subDragOffX = posX - rect.x
                    self.subDragOffY = posY - rect.y
                    return true
                end
            end
        end

        -- Main panel: corner scale, edge width, then body move.
        local corner = self:hitTestCorner(posX, posY)
        if corner then
            self.resizing = true ; self.dragging = false
            self.edgeDragging = nil
            self.resizeStartX = posX ; self.resizeStartY = posY
            self.resizeStartScale = self.scale
            self.movedInEditMode = true
            return true
        end
        local edge = self:hitTestEdge(posX, posY)
        if edge then
            self.edgeDragging       = edge
            self.dragging           = false
            self.resizing           = false
            self.edgeDragStartX     = posX
            self.edgeDragStartWidth = self.widthMult or 1.0
            self.movedInEditMode    = true
            return true
        end
        if self:isPointerOverHUD(posX, posY) then
            self.dragging = true ; self.resizing = false
            self.dragOffsetX = posX - self.panelX
            self.dragOffsetY = posY - self.panelY
            self.movedInEditMode = true
            return true
        end
        return false
    end

    -- LMB up: release drag/resize
    if isUp and button == Input.MOUSE_BUTTON_LEFT then
        if self.draggingSubKey then
            local moved = self.subDragMoved
            local key = self.draggingSubKey
            if not moved and not self.subDragHadPos then
                self.freePos[key] = nil
            end
            self.draggingSubKey = nil
            self.subDragMoved = false
            self.subDragHadPos = false
            if moved then self:saveLayout() end
            return true
        end
        if self.dragging or self.resizing or self.edgeDragging then
            self.dragging = false ; self.resizing = false
            self.edgeDragging = nil
            self:clampPosition()
            return true
        end
        return false
    end

    -- Mouse move
    if self.draggingSubKey then
        local fp = self.freePos[self.draggingSubKey]
        if not fp then
            fp = { x = self.subDragStartX, y = self.subDragStartY }
            self.freePos[self.draggingSubKey] = fp
        elseif fp.x == nil or fp.y == nil then
            fp.x = self.subDragStartX
            fp.y = self.subDragStartY
        end
        local sfm = g_SoilFertilityManager
        local panel = nil
        if sfm and self.draggingSubKey == "varRate" then
            panel = sfm.variableRatePanel
        elseif sfm and self.draggingSubKey == "smartSensor" then
            panel = sfm.smartSensorPanel
        end
        local rect = self.draggingSubKey == "appRate" and self.appRateDrawRect
            or (panel and panel.lastDrawRect or nil)
        local panelW = rect and rect.w or self:getW()
        local panelH = rect and rect.h or 0
        local nextX = math.max(0, math.min(1 - panelW, posX - self.subDragOffX))
        local nextY = math.max(0, math.min(1 - panelH, posY - self.subDragOffY))
        if not self.subDragMoved
            and (math.abs(nextX - self.subDragStartX) > 0.00001
                or math.abs(nextY - self.subDragStartY) > 0.00001) then
            self.subDragMoved = true
            if self.settings and not self.settings.independentPanels then
                self.settings.independentPanels = true
                if self.settings.save then self.settings:save() end
            end
        end
        if self.subDragMoved then
            fp.x = nextX
            fp.y = nextY
        end
        return true
    end

    if self.dragging then
        local pw = self:getW()
        self.panelX = math.max(0.0, math.min(1.0 - pw, posX - self.dragOffsetX))
        self.panelY = math.max(0.05, math.min(0.95, posY - self.dragOffsetY))
        return true
    end

    if self.resizing then
        local px, py, pw, ph = self:getHUDRect()
        local cx, cy = px + pw * 0.5, py + ph * 0.5
        local startDist = math.sqrt((self.resizeStartX-cx)^2 + (self.resizeStartY-cy)^2)
        local currDist  = math.sqrt((posX-cx)^2 + (posY-cy)^2)
        local delta = (currDist - startDist) * 2.5
        self.scale = math.max(SoilHUD.MIN_SCALE,
            math.min(SoilHUD.MAX_SCALE, self.resizeStartScale + delta))
        self:clampPosition()
        return true
    end

    -- Edge width drag: dx scaled by EDGE_SENS, left edge inverted so pulling
    -- outward always widens (NPCFavor/Workplace pattern).
    if self.edgeDragging then
        local dx = posX - self.edgeDragStartX
        if self.edgeDragging == "left" then dx = -dx end
        self.widthMult = math.max(SoilHUD.MIN_WIDTH_MULT,
            math.min(SoilHUD.MAX_WIDTH_MULT, self.edgeDragStartWidth + dx * SoilHUD.EDGE_SENS))
        self:clampPosition()
        return true
    end

    self.hoverCorner = self:hitTestCorner(posX, posY)
    return false
end

-- ── Update ───────────────────────────────────────────────
function SoilHUD:update(dt)
    self.animTimer = self.animTimer + dt

    -- Field detection runs BEFORE calculateHeight so the panel is always
    -- sized with the freshest data (avoids rows appearing outside the box).
    self.fieldDetectTimer = self.fieldDetectTimer + dt * 0.001
    if self.fieldDetectTimer >= SoilHUD.FIELD_DETECT_INTERVAL then
        self.fieldDetectTimer = 0
        self:refreshFieldData()
    end

    if self._heightDirty then
        self:calculateHeight()
        self._heightDirty = false
    end

    local currentPosition = self.settings.hudPosition or 1
    if not self.editMode and not self.dragging and self.lastHudPosition ~= currentPosition then
        self:updatePosition()
        self.lastHudPosition = currentPosition
    end


    if self.editMode then
        -- Re-apply cursor lock every frame - the game resets cursor state each tick
        if g_inputBinding and g_inputBinding.setShowMouseCursor then
            g_inputBinding:setShowMouseCursor(true, true)
        end
        if self.savedCamRotX ~= nil and getCamera and setRotation then
            local ok, cam = pcall(getCamera)
            if ok and cam and cam ~= 0 then
                pcall(setRotation, cam, self.savedCamRotX, self.savedCamRotY, self.savedCamRotZ)
            end
        end
        -- Vehicle camera freeze: restore rotX/rotY and push to the scene node each frame.
        -- Setting ac.rotX/Y alone isn't enough - VehicleCamera calls setRotation(rotateNode)
        -- BEFORE our update runs (APPEND hook), so we must re-apply to the actual scene node.
        if self.savedVehicleCamRotX ~= nil then
            local ac = SoilUtils.getLocalPlayerVehicleCamera()
            if ac then
                ac.rotX = self.savedVehicleCamRotX
                ac.rotY = self.savedVehicleCamRotY
                local node = ac.rotateNode or ac.cameraNode
                if node and setRotation then
                    -- The camera applies its own rotZ with rotX and rotY (VehicleCamera.lua:228).
                    pcall(setRotation, node, self.savedVehicleCamRotX, self.savedVehicleCamRotY, ac.rotZ or 0)
                end
            end
        end
        if g_gui and (g_gui:getIsGuiVisible() or g_gui:getIsDialogVisible()) then
            self:exitOwningEditMode()
        end
        if not self.dragging and not self.resizing then
            if g_inputBinding and g_inputBinding.mousePosXLast then
                self.hoverCorner = self:hitTestCorner(
                    g_inputBinding.mousePosXLast, g_inputBinding.mousePosYLast)
            end
        end
    else
        self.hoverCorner = nil
    end

    -- Cache sprayer state once per frame here so draw() never traverses vehicle tables
    local sprayer = self:getCurrentSprayer()
    self._cachedSprayer  = sprayer
    self._cachedFillType = self:getSprayerFillType(sprayer)
    self._cachedProfile  = self._cachedFillType and SoilConstants.FERTILIZER_PROFILES[self._cachedFillType.name]
    local rm             = g_SoilFertilityManager and g_SoilFertilityManager.sprayerRateManager
    -- Resolve rate via rootVehicle so separate tanker + boom setups match (#754).
    local _sprRoot = sprayer and sprayer.rootVehicle
    local _rateVehId = sprayer and ((_sprRoot and _sprRoot ~= sprayer) and (_sprRoot.id or 0) or sprayer.id) or 0
    self._cachedRateMult = (rm and sprayer) and rm:getMultiplier(_rateVehId) or 1.0
    -- SF-73 section 7 (:89): under target mode the projection below cannot stand in for
    -- the plan's confirmed footprint result, so the N/P/K ghost draws nothing.
    local _ss = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    self._cachedTargetMode = sprayer ~= nil and _ss ~= nil and type(_ss.isTargetModeForDisplay) == "function"
        and _ss:isTargetModeForDisplay(sprayer) == true or false
    -- SF-73 section 7: the rate panel's target block, read once here (draw only renders it).
    self._cachedTargetView = self:buildTargetView(sprayer, _ss, rm, _rateVehId, self._cachedProfile)

    -- updateFieldInfoBox() no longer runs here - soil data is injected directly into the
    -- base game's native FIELD INFO box via HookManager:installNativeFieldInfoHook()
    -- instead of a separate panel. The function is kept below (now building line data via
    -- buildFieldInfoLines) in case it's needed for debugging or a future standalone mode.

    -- Pre-format draw() strings that depend on both field info and sprayer state.
    -- Doing this in update() (5 Hz for field data, every frame for sprayer state)
    -- avoids string.format calls inside draw() which runs at 60 FPS.
    local info = self.cachedFieldInfo
    if info then
        -- Coverage text: show both session (per-pass, resets on save/reload) and daily (persists)
        local sessCov = info.sessionCoverageFraction or 0
        local dayCov  = info.coverageFraction or 0
        local showSession = sprayer and sessCov > 0
        local showDay     = dayCov > 0
        if showSession or showDay then
            local parts = {}
            if showDay then
                local minCov = SoilConstants.COVERAGE and SoilConstants.COVERAGE.MIN_FULL_CREDIT or 0.70
                local dayPct = math.floor(dayCov * 100 + 0.5)
                local minPct = math.floor(minCov * 100 + 0.5)
                table.insert(parts, string.format(g_i18n:getText("sf_hud_coverage"), dayPct, minPct))
            end
            if showSession then
                local sessPct = math.floor(sessCov * 100 + 0.5)
                local lastProd = info.sessionLastProduct
                local passLine
                if lastProd then
                    local ft = g_fillTypeManager and g_fillTypeManager:getFillTypeByName(lastProd)
                    local productLabel = (ft and ft.title) or lastProd
                    passLine = string.format(g_i18n:getText("sf_hud_pass_coverage"), sessPct, productLabel)
                else
                    passLine = string.format(g_i18n:getText("sf_hud_pass_noproduct"), sessPct)
                end
                -- #1063: a pass coverage worked out from litres, not counted from boom
                -- cells, says so: the same test the pass-coverage notice uses.
                if info.sessionCoverageEstimated == true then
                    passLine = passLine .. " " .. g_i18n:getText("sf_hud_pass_estimated")
                end
                table.insert(parts, passLine)
            end
            self._fmt_covLines = parts
        else
            self._fmt_covLines = nil
        end
        -- Compaction text
        local comp = info.compaction or 0
        if comp > 0 then
            self._fmt_compText = string.format(g_i18n:getText("sf_hud_compaction"), math.floor(comp + 0.5))
        else
            self._fmt_compText = nil
        end
        -- Amendment burn text (lime/OM applied to a growing crop → big yield burn, #437).
        -- Surfaces the reason for a low yield once the burnDaysLeft warning has lapsed.
        -- RSF-F905: three states. Known non-zero shows the percentage; known zero shows
        -- the pre-emptive risk row (when at risk); not-known (a client that has not yet
        -- received the pair) shows neither, because the warning would assert a
        -- confirmed no-burn the client cannot support.
        local burn = info.amendBurnPenalty or 0
        local burnKnown = info.amendBurnKnown == true
        if burnKnown and burn > 0 then
            self._fmt_burnText = string.format(g_i18n:getText("sf_hud_amend_burn"), math.floor(burn * 100 + 0.5))
        else
            self._fmt_burnText = nil
        end
        -- Pre-emptive amendment-burn-risk warning (#684): the crop is established enough that
        -- liming or manuring it NOW would scorch it. Only shown before any burn has hit (the
        -- burn row above already explains it after the fact).
        if burnKnown and info.amendBurnRisk == true and burn <= 0 then
            self._fmt_burnRiskText = g_i18n:getText("sf_hud_burn_risk")
        else
            self._fmt_burnRiskText = nil
        end
        -- Yield efficiency text
        local yieldEff = info.yieldEfficiency
        if yieldEff then
            self._fmt_yieldText = string.format(g_i18n:getText("sf_hud_yield_eff"), yieldEff)
        else
            self._fmt_yieldText = nil
        end
    else
        self._fmt_covLines  = nil
        self._fmt_compText  = nil
        self._fmt_burnText  = nil
        self._fmt_burnRiskText = nil
        self._fmt_yieldText = nil
    end
end

-- ── Field info line builder ───────────────────────────────
-- Pure data builder: turns a soilSystem:getFieldInfo() result into an ordered list of
-- {label, value} rows. Used by both updateFieldInfoBox() (legacy standalone panel, kept
-- for compatibility) and HookManager:installNativeFieldInfoHook() (injects the same rows
-- into the base game's own FIELD INFO box). Keeping this box-agnostic means both call
-- sites stay in sync automatically - no more drifting copies of the grade/yield/needs math.
---@param info table Result of soilSystem:getFieldInfo(fieldId)
---@return table lines Ordered array of { label = string, value = string }
function SoilHUD:buildFieldInfoLines(info)
    local lines = {}
    if not info then return lines end

    local rc  = SoilConstants.REPORT_COLORS or {}
    local phGoodLow  = rc.PH_GOOD_LOW  or 6.0
    local phGoodHigh = rc.PH_GOOD_HIGH or 7.0
    local phFairLow  = rc.PH_FAIR_LOW  or 5.5
    local phFairHigh = rc.PH_FAIR_HIGH or 7.5
    local omGood     = rc.OM_GOOD      or 4.0
    local omFair     = rc.OM_FAIR      or 2.5

    local weedMed    = (SoilConstants.WEED_PRESSURE    and SoilConstants.WEED_PRESSURE.MEDIUM)    or 50
    local pestMed    = (SoilConstants.PEST_PRESSURE    and SoilConstants.PEST_PRESSURE.MEDIUM)    or 50
    local diseaseMed = (SoilConstants.DISEASE_PRESSURE and SoilConstants.DISEASE_PRESSURE.MEDIUM) or 50

    -- ── Overall soil grade (worst-case of all indicators) ──
    local grade = "Good"
    for _, key in ipairs({"nitrogen", "phosphorus", "potassium"}) do
        local st = info[key] and info[key].status
        if     st == "Poor"                  then grade = "Poor"
        elseif st == "Fair" and grade ~= "Poor" then grade = "Fair" end
    end
    if info.pH then
        if   info.pH < phFairLow or info.pH > phFairHigh then grade = "Poor"
        elseif (info.pH < phGoodLow or info.pH > phGoodHigh) and grade ~= "Poor" then grade = "Fair" end
    end
    if info.organicMatter then
        if   info.organicMatter < omFair and grade ~= "Poor" then grade = "Poor"
        elseif info.organicMatter < omGood  and grade ~= "Poor" then grade = "Fair" end
    end
    local weedPct    = math.floor((info.weedPressure    or 0) + 0.5)
    local pestPct    = math.floor((info.pestPressure    or 0) + 0.5)
    local diseasePct = math.floor((info.shownDiseasePressure or 0) + 0.5)  -- unscouted (nil) counts as 0: never leaks into the grade
    local compPct    = math.floor((info.compaction      or 0) + 0.5)
    -- Discovery gate: a named infection is UNKNOWN until scouted. While hidden we show a
    -- "? (scout to identify)" row and let neither the pressure %, the name, the soil grade,
    -- nor the Needs list leak its severity. Mirrors getScoutReport's own gate exactly.
    local diseaseHidden = (info.activeDisease ~= nil) and (info.diseaseDiscovered ~= true)
    if weedPct    >= weedMed    and grade ~= "Poor" then grade = "Fair" end
    if pestPct    >= pestMed                        then grade = "Poor" end
    if diseasePct >= diseaseMed and not diseaseHidden then grade = "Poor" end

    -- ── Yield ────────────────────────────────────────────────
    -- Single source of truth: info.yieldEfficiency is the SAME field-average
    -- number shown on the Soil Monitor panel and actually applied at harvest
    -- via computeYieldModifier (see SoilFertilitySystem.lua). This row used to
    -- run its own separate N/P/K-only deficit calc here (excluding OM/weed/
    -- pest/disease/amendment-burn) and display it as a "~-X%" penalty -- a
    -- different number, in a different format, from a different formula than
    -- the Soil Monitor's "Yield: X%" efficiency figure. That's why the two
    -- boxes could show e.g. 84% and -27% for the same field. Formatting
    -- yieldEfficiency directly here guarantees the FIELD INFO box and the
    -- Soil Monitor panel can never disagree again.
    local yieldStr = SoilL10n.tr("sf_hud_optimal", SoilL10n.tr("sf_report_rec_optimal", "Optimal"))
    if info.yieldEfficiency ~= nil then
        local pct = math.floor(info.yieldEfficiency + 0.5)
        yieldStr = string.format("%d%%", pct)
        if pct < 100 and grade == "Good" then grade = "Fair" end
    end

    -- ── Crop rotation label ─────────────────────────────────
    local rotStr
    if info.rotationStatus then
        if     info.rotationStatus == "Bonus"   then rotStr = SoilL10n.tr("sf_report_rotation_bonus", "Bonus")
        elseif info.rotationStatus == "Fatigue" then
            rotStr = SoilL10n.tr("sf_report_rotation_fatigue", "Fatigue")
            if grade == "Good" then grade = "Fair" end
        else                                         rotStr = SoilL10n.tr("sf_report_rotation_ok", "OK")
        end
    end

    -- ── Active named disease (display name) ─────────────────
    -- info.activeDisease is a DISEASE_DEFS id (e.g. "late_blight"); sf_dis_<id> keys give
    -- the human-readable name (already used by the disease report/recommend flow). Falls
    -- back to a title-cased version of the id itself if a key is ever missing.
    local activeDiseaseStr = nil
    if info.activeDisease then
        local key = "sf_dis_" .. info.activeDisease
        activeDiseaseStr = g_i18n:hasText(key) and g_i18n:getText(key) or nil
        if not activeDiseaseStr then
            activeDiseaseStr = string.gsub(info.activeDisease, "_", " ")
            activeDiseaseStr = string.gsub(activeDiseaseStr, "(%a)(%w*)", function(first, rest)
                return string.upper(first) .. rest
            end)
        end
    end

    -- ── Amendment burn risk (#684) ───────────────────────────
    -- Pre-emptive warning that liming/manuring THIS crop RIGHT NOW would scorch it.
    -- Same condition the standalone Soil Monitor panel uses (amendBurnRisk and no burn
    -- already in progress) so the two never disagree about when to show it.
    -- RSF-F905: and only when the burn value is KNOWN (never on a client that has not
    -- received the pair).
    local showBurnRisk = info.amendBurnKnown == true and info.amendBurnRisk == true and (info.amendBurnPenalty or 0) <= 0

    -- ── Sim asleep status (FieldSentry, #651) ────────────────
    -- A slept field's soil values are frozen by design (e.g. far from any active player) --
    -- without this, a field that never seems to change looks like a bug, not a feature.
    -- Only shown when actually asleep; active fields don't need a row saying so.
    local simStatusStr = nil
    if info.simDisabled then
        simStatusStr = SoilL10n.tr(info.simDisabledReasonKey, info.simDisabledReason or SoilL10n.tr("sf_fieldsentry_asleep", "asleep"))
    end

    -- ── Needs summary (actionable issues list) ─────────────
    local needs = {}
    if     info.nitrogen.status   == "Poor" then table.insert(needs, "N!")
    elseif info.nitrogen.status   == "Fair" then table.insert(needs, "N")  end
    if     info.phosphorus.status == "Poor" then table.insert(needs, "P!")
    elseif info.phosphorus.status == "Fair" then table.insert(needs, "P")  end
    if     info.potassium.status  == "Poor" then table.insert(needs, "K!")
    elseif info.potassium.status  == "Fair" then table.insert(needs, "K")  end
    if info.pH and (info.pH < phGoodLow or info.pH > phGoodHigh) then table.insert(needs, "pH") end
    if weedPct    >= weedMed    then table.insert(needs, SoilL10n.tr("sf_hud_weeds", SoilL10n.tr("sf_pda_weed_label", "Weed Risk")))   end
    if pestPct    >= pestMed    then table.insert(needs, SoilL10n.tr("sf_hud_pests", SoilL10n.tr("sf_pda_pest_label", "Pests")))   end
    if diseasePct >= diseaseMed and not diseaseHidden then table.insert(needs, SoilL10n.tr("sf_hud_disease", SoilL10n.tr("sf_pda_disease_label", "Disease"))) end
    if compPct    > 10          then table.insert(needs, SoilL10n.tr("sf_map_layer_compaction", "Compaction")) end

    local protected = SoilL10n.tr("sf_hud_protected", "(protected)")
    local function pressureLine(pct, active)
        if active then return string.format("%d%% (%s)", pct, protected) end
        return string.format("%d%%", pct)
    end

    -- ── Assemble rows ────────────────────────────────────────
    -- Each row carries a `group` ("early" or "late") that controls where it lands in the
    -- native FIELD INFO box. That box draws rows in the order addLine is called, so a row's
    -- on-screen position is fixed by the native call it is appended after -- not by the order
    -- we build `lines` in here. installNativeFieldInfoHook appends "early" rows right after
    -- the native Farmland/Owned by rows (fieldAddFarmland), and "late" rows right after the
    -- native Crop type/Growth/Yield bonus rows (fieldAddField), which is what actually produces:
    --   Farmland, Owned by, Soil Grade, pH, OM, Needs, Rotation, Crop type, Growth, Yield bonus,
    --   Yield (only when there is no Yield bonus row), Amend. burn risk, Drilling, then the
    --   native weed and field-action rows
    if simStatusStr then
        table.insert(lines, {
            group = "early",
            label = SoilL10n.tr("sf_fieldinfo_sim_status", "Sim Status"),
            value = SoilL10n.tr("sf_fieldsentry_asleep", "sim asleep") .. " (" .. simStatusStr .. ")"
        })
    end
    table.insert(lines, { group = "early", label = SoilL10n.tr("sf_fieldinfo_grade", "Soil Grade"), value = SoilHUD.statusText(grade) })
    -- "late": appended in the fieldAddField pass after the native Yield bonus row has taken
    -- this number, so the hook can skip it when that row exists (one yield row, not two).
    table.insert(lines, { group = "late",  label = SoilL10n.tr("sf_fieldinfo_yield", "Yield"),      value = yieldStr })
    -- N/P/K (ppm) and Compaction are intentionally NOT duplicated here -- they're already
    -- shown live with bar graphs on the Soil Monitor HUD panel, so repeating them as plain
    -- numbers in this box was redundant. Compaction still feeds the "Needs" summary below
    -- via compPct even though its own row is gone.
    table.insert(lines, { group = "early", label = "pH",      value = info.pH and string.format("%.1f", info.pH) or "--" })
    table.insert(lines, { group = "early", label = "OM",      value = string.format("%.1f%%", info.organicMatter) })
    if weedPct    > 0 then table.insert(lines, { group = "early", label = SoilL10n.tr("sf_hud_weeds", SoilL10n.tr("sf_pda_weed_label", "Weed Risk")), value = pressureLine(weedPct,    info.herbicideActive) }) end
    if pestPct    > 0 then table.insert(lines, { group = "early", label = SoilL10n.tr("sf_hud_pests", SoilL10n.tr("sf_pda_pest_label", "Pests")),     value = pressureLine(pestPct,    info.insecticideActive) }) end
    if diseaseHidden then
        local unknownStr = SoilL10n.tr("sf_hud_disease_unknown", SoilL10n.tr("sf_hud_disease", "? (scout to identify)"))
        table.insert(lines, { group = "early", label = SoilL10n.tr("sf_hud_disease", "Disease"), value = unknownStr })
    else
        if diseasePct > 0 then table.insert(lines, { group = "early", label = SoilL10n.tr("sf_hud_disease", "Disease"),   value = pressureLine(diseasePct, info.fungicideActive) }) end
        if activeDiseaseStr then
            table.insert(lines, { group = "early", label = SoilL10n.tr("sf_fieldinfo_disease", "Active Disease"), value = activeDiseaseStr })
        end
    end
    table.insert(lines, {
        group = "early",
        label = SoilL10n.tr("sf_fieldinfo_needs", "Needs"),
        value = #needs > 0 and table.concat(needs, ", ") or SoilL10n.tr("sf_report_rec_optimal", "All good")
    })
    -- Crop Rotation: always shown (Bonus/Fatigue/OK, or a neutral fallback when rotation
    -- tracking has no data for this field yet -- e.g. crop rotation setting disabled, or
    -- the field has no harvest history). Previously this row only appeared when
    -- info.rotationStatus was set, which made it look "missing" rather than informative.
    table.insert(lines, {
        group = "early",
        label = SoilL10n.tr("sf_fieldinfo_rotation", "Rotation"),
        value = rotStr or SoilL10n.tr("sf_report_rotation_na", "N/A")
    })
    if showBurnRisk then
        table.insert(lines, { group = "late", label = SoilL10n.tr("sf_fieldinfo_burn_risk", "Amend. burn risk"), value = "Yes" })
    end

    -- The drilling-window advisory (SF-55-wave2 brief): whether the coming days
    -- are a good or risky window for putting seed in this ground. Silent when
    -- SCS is absent; the verdict is an l10n key. Never gates or writes.
    if info.fieldId ~= nil and g_SoilFertilityManager ~= nil
        and g_SoilFertilityManager.soilSystem ~= nil then
        local ss = g_SoilFertilityManager.soilSystem
        if ss._drillingAdvisory ~= nil then
            local verdictKey = ss:_drillingAdvisory(info.fieldId)
            if verdictKey ~= nil then
                table.insert(lines, {
                    group = "late",
                    label = SoilL10n.tr("sf_fieldinfo_drilling", "Drilling"),
                    value = SoilL10n.tr(verdictKey, verdictKey),
                })
            end
        end
    end

    return lines
end

-- ── Native FIELD INFO box (legacy standalone panel) ──────
-- Kept for compatibility / debugging only. Not called during normal play anymore -
-- see buildFieldInfoLines() above and HookManager:installNativeFieldInfoHook(), which
-- injects the same rows directly into the base game's own FIELD INFO box instead of a
-- separate panel.
function SoilHUD:updateFieldInfoBox()
    local box = self.fieldInfoBox
    if not box then return end

    if self.settings and self.settings.showFieldInfoBox == false then return end

    -- Only show the native FIELD INFO style box when actually on a field.
    -- This prevents it from showing up on roads, grass, or yards (Tier 2 farmland fallback).
    if not self.isOnField then return end

    local info = self.cachedFieldInfo
    if not info then return end

    if not g_SoilFertilityManager or not g_SoilFertilityManager.settings.enabled then return end

    box:clear()
    box:setTitle(SoilL10n.tr("sf_fieldinfo_box_title", "Soil Nutrients"))

    for _, line in ipairs(self:buildFieldInfoLines(info)) do
        box:addLine(line.label, line.value)
    end

    box:showNextFrame()
end

-- ── Field detection ──────────────────────────────────────
function SoilHUD:refreshFieldData()
    local soilSys = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    if not soilSys then
        self.cachedFieldId   = nil
        self.cachedFieldInfo = nil
        return
    end

    local fieldId, x, z = self:detectCurrentFieldId()
    local prevId  = self.cachedFieldId
    self.cachedFieldId = fieldId
    self.isOnField     = (fieldId ~= nil)
    self.cachedPlayerX = x
    self.cachedPlayerZ = z

    if fieldId then
        -- Always use field-average values in the HUD bars so the player can
        -- track whole-field progress while spraying. Local cell values are
        -- available in the map overlay cell tooltip. (#555 user feedback)
        self.cachedFieldInfo = soilSys:getFieldInfo(fieldId)

        if fieldId ~= prevId and self.cachedFieldInfo then
            local info = self.cachedFieldInfo
            local ppm  = SoilConstants.PPM_DISPLAY or { N=1, P=1, K=1 }
            SoilLogger.debug("HUD field → %s | N=%d (raw) → %dppm | P=%d → %dppm | K=%d → %dppm | pH=%s | OM=%.1f",
                tostring(fieldId),
                math.floor(info.nitrogen.value + 0.5),
                math.floor(info.nitrogen.value   * ppm.N + 0.5),
                math.floor(info.phosphorus.value + 0.5),
                math.floor(info.phosphorus.value * ppm.P + 0.5),
                math.floor(info.potassium.value  + 0.5),
                math.floor(info.potassium.value  * ppm.K + 0.5),
                tostring(info.pH),
                info.organicMatter
            )
            SoilLogger.debug("HUD status → N:%s P:%s K:%s",
                tostring(info.nitrogen.status),
                tostring(info.phosphorus.status),
                tostring(info.potassium.status)
            )
        end
    else
        self.cachedFieldInfo = nil
        if prevId and prevId ~= fieldId then
            SoilLogger.debug("HUD field → off-field (was %s)", tostring(prevId))
        end
    end

    -- Pre-format display strings so draw() at 60 FPS never calls string.format
    local info = self.cachedFieldInfo
    if info and fieldId then
        self._fmt_fieldText = string.format(g_i18n:getText("sf_hud_field"), fieldId)
        -- Localize the crop name (#635): info.lastCrop is the raw uppercase fruit-type
        -- identifier (e.g. "GREENRYE"); SoilUtils maps it to the engine's localized title.
        local cropText = SoilUtils.getCropDisplayName(info.lastCrop)
        if cropText then
            self._fmt_cropText = cropText
        elseif info.isMeadow then
            -- Field Sentry meadow: a managed sward, not idle ground - say so (#697)
            self._fmt_cropText = g_i18n:getText("sf_hud_meadow")
        else
            self._fmt_cropText = g_i18n:getText("sf_hud_fallow")
        end
        self._fmt_pHStr = info.pH and string.format("%.1f",  info.pH) or "--"
        self._fmt_omStr = string.format("%.1f%%", info.organicMatter)
        -- N/P/K value strings pre-computed here; ghost-bar delta is still live in draw()
        local ppm = SoilConstants.PPM_DISPLAY or { N=1, P=1, K=1 }
        self._fmt_N = tostring(math.floor(info.nitrogen.value   * (ppm.N or 1) + 0.5))
        self._fmt_P = tostring(math.floor(info.phosphorus.value * (ppm.P or 1) + 0.5))
        self._fmt_K = tostring(math.floor(info.potassium.value  * (ppm.K or 1) + 0.5))
    else
        self._fmt_fieldText = g_i18n:getText("sf_hud_noField")
        self._fmt_cropText  = nil
        self._fmt_pHStr     = nil
        self._fmt_omStr     = nil
        self._fmt_N         = nil
        self._fmt_P         = nil
        self._fmt_K         = nil
        self._fmt_covLines  = nil
        self._fmt_compText  = nil
        self._fmt_yieldText = nil
    end

    self._heightDirty = true
end

function SoilHUD:detectCurrentFieldId()
    local x, z

    -- Priority 1: g_localPlayer
    if g_localPlayer then
        if type(g_localPlayer.getIsInVehicle) == "function" and g_localPlayer:getIsInVehicle() then
            local v = g_localPlayer:getCurrentVehicle()
            if v and v.rootNode then
                local ok, vx, vy, vz = pcall(getWorldTranslation, v.rootNode)
                if ok then x, z = vx, vz end
            end
        end
        if not x and g_localPlayer.rootNode then
            local ok, px, py, pz = pcall(getWorldTranslation, g_localPlayer.rootNode)
            if ok then x, z = px, pz end
        end
    end

    -- Priority 2: controlled vehicle
    if not x and g_currentMission and g_currentMission.controlledVehicle then
        local v = g_currentMission.controlledVehicle
        if v and v.rootNode then
            local ok, vx, vy, vz = pcall(getWorldTranslation, v.rootNode)
            if ok then x, z = vx, vz end
        end
    end

    if not x then return nil end

    -- Tier 1: direct field lookup via position
    -- NOTE: do NOT guard with g_fieldManager.getFieldAtWorldPosition - in FS25's OOP
    -- system methods live on the metatable, not the instance, so that check returns nil
    -- even when the method is callable. Always use pcall directly.
    -- NOTE: field.fieldId / field.id / field.index all return nil in FS25.
    -- The correct identifier is field.farmland.id (confirmed in SoilFertilitySystem).
    local fieldId = nil
    if g_fieldManager then
        local ok, field = pcall(function()
            return g_fieldManager:getFieldAtWorldPosition(x, z)
        end)
        if ok and field and field.farmland and field.farmland.id then
            fieldId = field.farmland.id
        end
    end

    -- Tier 2: farmland object lookup
    -- NOTE: getFarmlandIdAtWorldPosition does not exist in FS25.
    -- getFarmlandAtWorldPosition returns a farmland object; read .id from it.
    if not fieldId and g_farmlandManager then
        local ok, farmland = pcall(function()
            return g_farmlandManager:getFarmlandAtWorldPosition(x, z)
        end)
        if ok and farmland and farmland.id and farmland.id > 0
           and SoilHUD.farmlandHasField(farmland.id) then
            fieldId = farmland.id
        end
    end

    return fieldId, x, z
end

-- A farmland is a parcel you BUY; a field is ground you FARM, and only that has soil. Tier 2
-- above accepted any farmland, so standing in the farmyard (or woodland, or the shop forecourt)
-- read as "Field 1 - Fallow" with nutrient values and made a field record on demand.
-- The set is built from g_fieldManager.fields keyed on field.farmland.id, the same source
-- scanFields uses. It runs every frame the HUD draws, so it is cached and rebuilt when the
-- field table is replaced or its count changes.
local _farmlandFieldCache = { hasField = nil, count = -1, source = nil }
function SoilHUD.farmlandHasField(farmlandId)
    local fields = g_fieldManager and g_fieldManager.fields
    if fields == nil then
        -- FieldManager not up yet: claim nothing. Tier 1 resolves a real field once it is.
        return false
    end
    local n = 0
    for _ in pairs(fields) do n = n + 1 end
    if _farmlandFieldCache.hasField == nil
       or n ~= _farmlandFieldCache.count
       or fields ~= _farmlandFieldCache.source then
        _farmlandFieldCache.hasField = {}
        _farmlandFieldCache.count = n
        _farmlandFieldCache.source = fields
        for _, f in pairs(fields) do
            if type(f) == "table" and f.farmland ~= nil and f.farmland.id ~= nil then
                _farmlandFieldCache.hasField[f.farmland.id] = true
            end
        end
    end
    return _farmlandFieldCache.hasField[farmlandId] == true
end

-- ── Toggle visibility (J key) ────────────────────────────
function SoilHUD:toggleVisibility()
    -- An uninitialized monitor draws nothing: flipping `visible` and saying "Soil HUD
    -- shown" would be a lie. Every door (J, the Control Center action) lands here.
    if not self.initialized then return end
    self.visible = not self.visible
    local msg = self.visible and "Soil HUD shown" or "Soil HUD hidden"
    if g_currentMission and g_currentMission.hud and g_currentMission.hud.showBlinkingWarning then
        g_currentMission.hud:showBlinkingWarning(msg, 2000)
    end
    self:saveLayout()
end

-- ── Color helpers ────────────────────────────────────────

-- Returns poor, fair, good color tables based on colorblind setting.
function SoilHUD:palette()
    if self.settings and self.settings.colorblindMode then
        return SoilHUD.CB_POOR, SoilHUD.CB_FAIR, SoilHUD.CB_GOOD
    end
    return SoilHUD.C_POOR, SoilHUD.C_FAIR, SoilHUD.C_GOOD
end

function SoilHUD:statusColor(status)
    local poor, fair, good = self:palette()
    if status == "Good" then return good
    elseif status == "Fair" then return fair
    else return poor end
end

function SoilHUD:pHColor(pH)
    local poor, fair, good = self:palette()
    if pH >= 6.5 and pH <= 7.0 then return good            -- optimal band
    elseif pH > 7.0 and pH <= 7.5 then return poor         -- over-limed: treat as poor so players stop adding lime
    elseif pH >= 5.5 then return fair                       -- slightly acidic: fair
    else return poor end                                    -- very acidic
end

function SoilHUD:omColor(om)
    local poor, fair, good = self:palette()
    if om >= 4.0 then return good
    elseif om >= 2.5 then return fair
    else return poor end
end

function SoilHUD:overallStatus(info)
    local rank = {Good = 1, Fair = 2, Poor = 3}
    local worst = 1
    -- N / P / K
    for _, key in ipairs({"nitrogen", "phosphorus", "potassium"}) do
        local r = rank[info[key].status] or 3
        if r > worst then worst = r end
    end
    -- pH (threshold-based, palette-independent)
    if info.pH then
        local phR = math.floor((info.pH * 10) + 0.5) / 10
        local s = (phR >= 6.5 and phR <= 7.0) and "Good"
               or (phR >= 5.5 and phR <= 7.5) and "Fair"
               or "Poor"
        local r = rank[s] or 1
        if r > worst then worst = r end
    end
    -- OM (threshold-based, palette-independent)
    if info.organicMatter then
        local s = (info.organicMatter >= 4.0) and "Good"
               or (info.organicMatter >= 2.5) and "Fair"
               or "Poor"
        local r = rank[s] or 1
        if r > worst then worst = r end
    end
    -- Weed / pest / disease pressures (0-100, 3-level: <25 Good, <60 Fair, else Poor)
    for _, key in ipairs({"weedPressure", "pestPressure", "diseasePressure"}) do
        local val = info[key]
        if val and val >= 0 then
            local r = (val >= 60) and 3 or (val >= 25) and 2 or 1
            if r > worst then worst = r end
        end
    end
    local poor, fair, good = self:palette()
    if worst == 1 then return "Good", good
    elseif worst == 2 then return "Fair", fair
    else return "Poor", poor end
end

-- ── Draw helper ──────────────────────────────────────────
function SoilHUD:drawRect(x, y, w, h, c, a)
    if not self.fillOverlay then return end
    local alpha = a or c[4] or 1.0
    setOverlayColor(self.fillOverlay, c[1], c[2], c[3], alpha)
    renderOverlay(self.fillOverlay, x, y, w, h)
end

--- Draws amber dots for each cell the combine has passed over today.
--- Disappears automatically when full-field coverage is reached.
function SoilHUD:drawHarvestTrail()
    if not self.fillOverlay then return end
    local soilSys = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    if not soilSys then return end
    local fieldId = self.cachedFieldId
    if not fieldId or fieldId <= 0 then return end
    local field = soilSys.fieldData and soilSys.fieldData[fieldId]
    if not field or not field.harvestTrailPts or #field.harvestTrailPts == 0 then return end

    local px, pz = 0, 0
    if g_localPlayer then
        local ok, lx, _, lz = pcall(function() return g_localPlayer:getPosition() end)
        if ok and lx then px, pz = lx, lz end
    end

    local maxDistSq = 200 * 200
    local half = 0.0030

    setOverlayColor(self.fillOverlay, 0.95, 0.65, 0.10, 0.45)
    for _, pt in ipairs(field.harvestTrailPts) do
        local dx = pt.wx - px
        local dz = pt.wz - pz
        if dx*dx + dz*dz <= maxDistSq then
            local sx, sy, sz = project(pt.wx, pt.wy, pt.wz)
            if sz <= 1 then
                renderOverlay(self.fillOverlay, sx - half, sy - half, half*2, half*2)
            end
        end
    end
end

--- Draws a semi-transparent dot at every boom cell sprayed this session.
--- Disappears automatically when full-field coverage reaches 100%.
function SoilHUD:drawSprayTrail()
    if not self.fillOverlay then return end
    local soilSys = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    if not soilSys then return end
    local fieldId = self.cachedFieldId
    if not fieldId or fieldId <= 0 then return end
    local field = soilSys.fieldData and soilSys.fieldData[fieldId]
    if not field or not field.sprayTrailPts or #field.sprayTrailPts == 0 then return end

    -- Player world position for distance culling
    local px, pz = 0, 0
    if g_localPlayer then
        local ok, lx, _, lz = pcall(function() return g_localPlayer:getPosition() end)
        if ok and lx then px, pz = lx, lz end
    end

    local maxDistSq = 200 * 200
    local half = 0.004  -- slightly larger than original 0.0025

    setOverlayColor(self.fillOverlay, 0.25, 0.95, 0.55, 0.38)
    for _, pt in ipairs(field.sprayTrailPts) do
        local dx = pt.wx - px
        local dz = pt.wz - pz
        if dx*dx + dz*dz <= maxDistSq then
            local sx, sy, sz = project(pt.wx, pt.wy, pt.wz)
            if sz <= 1 then
                renderOverlay(self.fillOverlay, sx - half, sy - half, half*2, half*2)
            end
        end
    end
end

--- Draws earth-brown (plow) or tan (cultivate) dots for each cell tilled today.
--- Disappears automatically when full-field coverage is reached.
function SoilHUD:drawTillageTrail()
    if not self.fillOverlay then return end
    local soilSys = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    if not soilSys then return end
    local fieldId = self.cachedFieldId
    if not fieldId or fieldId <= 0 then return end
    local field = soilSys.fieldData and soilSys.fieldData[fieldId]
    if not field or not field.tillageTrailPts or #field.tillageTrailPts == 0 then return end

    local px, pz = 0, 0
    if g_localPlayer then
        local ok, lx, _, lz = pcall(function() return g_localPlayer:getPosition() end)
        if ok and lx then px, pz = lx, lz end
    end

    local maxDistSq = 200 * 200
    local half = 0.0030

    for _, pt in ipairs(field.tillageTrailPts) do
        local dx = pt.wx - px
        local dz = pt.wz - pz
        if dx*dx + dz*dz <= maxDistSq then
            local sx, sy, sz = project(pt.wx, pt.wy, pt.wz)
            if sz <= 1 then
                if pt.isPlow then
                    setOverlayColor(self.fillOverlay, 0.55, 0.28, 0.05, 0.50)
                else
                    setOverlayColor(self.fillOverlay, 0.72, 0.52, 0.22, 0.45)
                end
                renderOverlay(self.fillOverlay, sx - half, sy - half, half*2, half*2)
            end
        end
    end
end

-- ── Draw ─────────────────────────────────────────────────
function SoilHUD:draw()
    if not self.initialized then return end
    if not self.settings.enabled then return end
    if not self.settings.showHUD and not self.editMode then return end
    if not self.visible and not self.editMode then return end
    if not g_currentMission then return end

    if not self.editMode then
        -- The monitor, its rate panel and the work trails follow the base-game HUD, as the cab panels do:
        -- FSBaseMission:draw draws the base HUD only while hud:getIsVisible() is true, and
        -- HUD:getIsVisible returns hud.isVisible (HUD.lua:383).
        if g_currentMission.hud and type(g_currentMission.hud.getIsVisible) == "function"
            and not g_currentMission.hud:getIsVisible() then return end
        if g_gui and (g_gui:getIsGuiVisible() or g_gui:getIsDialogVisible()) then return end
        if g_currentMission.hud and g_currentMission.hud.ingameMap then
            if g_currentMission.hud.ingameMap.state == IngameMap.STATE_LARGE_MAP then return end
        end
    end

    if self.settings.showWorkTrail then
        self:drawSprayTrail()
        self:drawHarvestTrail()
        self:drawTillageTrail()
    end

    self:drawPanel()

    self:drawSprayerRatePanel()

end

--- Draws one run of text that must not be wider than maxWidth (#771). A string that is too
--- wide is drawn smaller, down to the shared floor, and only then cut with an ellipsis, the
--- way the game's own text elements resize; a string that fits is drawn exactly as renderText
--- would. The caller sets bold, colour and alignment first, because the measuring reads the
--- current bold state. Returns the width the text was drawn at, so a neighbour can be given
--- what is left of the row.
---@return number width
function SoilHUD.drawFitted(x, y, size, text, maxWidth)
    text = text or ""
    local drawSize = size
    if UIHelper ~= nil and UIHelper.fitText ~= nil then
        text, drawSize = UIHelper.fitText(text, size, maxWidth)
    end
    SoilHUD.drawStyledText(x, y, drawSize, text)
    if type(getTextWidth) ~= "function" then return 0 end
    return getTextWidth(drawSize, text) or 0
end

--- The coverage rows (the daily coverage and the per-pass Pass line), left-aligned in the
--- panel, one LINE_H slot each. A row wider than the panel's inner width is drawn smaller
--- rather than spilling past its edge, as the rate panel's target block does (#1063).
---@return number cy  the y of the last row's slot
function SoilHUD:drawCoverageLines(covLines, px, cy, pw, s, fontMult)
    local pad  = SoilHUD.PAD * s
    local maxW = pw - 2 * pad
    for _, line in ipairs(covLines) do
        cy = cy - SoilHUD.LINE_H * s
        local size = SoilHUD.getTextSize("body", fontMult * s)
        local w = type(getTextWidth) == "function" and getTextWidth(size, line) or nil
        if w ~= nil and w > maxW and w > 0 then size = size * maxW / w end
        SoilHUD.drawStyledText(px + pad, cy + (SoilHUD.LINE_H - SoilHUD.getTextSize("body", fontMult)) * 0.5 * s, size, line)
    end
    return cy
end

-- ── Main panel ───────────────────────────────────────────
function SoilHUD:drawPanel()
    local s   = self.scale
    local px  = self.panelX
    local py  = self.panelY
    local pw  = self:getW()
    local ph  = (self.currentHeight or SoilHUD.BASE_H) * s

    local alpha = SoilHUD.getPanelOpacity(self.settings)
    local fontMult = SoilConstants.HUD.FONT_SIZE_MULTIPLIERS[self.settings.hudFontSize or 2]

    -- Blend the chosen color theme into the background so transparency changes are visible.
    -- Pure black at any alpha looks identical; a slight tint from the theme accent makes
    -- the difference between Clear (0.42) and Solid (1.00) actually perceptible.
    local theme = SoilConstants.HUD.COLOR_THEMES[self.settings.hudColorTheme or 1]
    local bgR = 0.05 + theme.r * 0.04
    local bgG = 0.05 + theme.g * 0.04
    local bgB = 0.05 + theme.b * 0.04

    local titleH = SoilHUD.TITLE_H * s
    local renderer = SoilHUD.getBaseGameRenderer()
    local usedNativePanel = renderer ~= nil and renderer.renderPanel ~= nil
        and renderer:renderPanel(px, py, pw, ph, alpha)
    if not usedNativePanel then
        -- Standalone fallback: retain the original custom panel.
        self:drawRect(px + 0.003*s, py - 0.003*s, pw, ph, SoilHUD.C_SHADOW)
        self:drawRect(px, py, pw, ph, {bgR, bgG, bgB, 1}, alpha)
        self:drawRect(px, py + ph - titleH, pw, titleH, SoilHUD.C_TITLE_BG)
        local bw = 0.001
        self:drawRect(px,           py,            pw, bw, SoilHUD.C_BORDER)
        self:drawRect(px,           py + ph - bw,   pw, bw, SoilHUD.C_BORDER)
        self:drawRect(px,           py,            bw, ph, SoilHUD.C_BORDER)
        self:drawRect(px + pw - bw, py,             bw, ph, SoilHUD.C_BORDER)
    end

    -- Edit mode chrome
    if self.editMode then
        local pulse = 0.55 + 0.45 * math.sin(self.animTimer * 0.004)
        local ebw   = 0.002
        self:drawRect(px,            py,             pw, ebw, {1.0, 0.55, 0.10, pulse})
        self:drawRect(px,            py + ph - ebw,   pw, ebw, {1.0, 0.55, 0.10, pulse})
        self:drawRect(px,            py,             ebw, ph, {1.0, 0.55, 0.10, pulse})
        self:drawRect(px + pw - ebw,  py,             ebw, ph, {1.0, 0.55, 0.10, pulse})
        for key, r in pairs(self:getResizeHandleRects()) do
            local isHover = (self.hoverCorner == key)
            self:drawRect(r.x, r.y, r.w, r.h, SoilHUD.C_EDIT_HDL, isHover and 1.0 or 0.65)
        end

        -- Left/right edge width handles (suite width vocabulary)
        local ehW   = 0.004
        local inset = ph * 0.15
        self:drawRect(px - ehW / 2,      py + inset, ehW, ph - inset * 2,
            SoilHUD.C_EDIT_HDL, self.edgeDragging == "left" and 1.0 or 0.65)
        self:drawRect(px + pw - ehW / 2, py + inset, ehW, ph - inset * 2,
            SoilHUD.C_EDIT_HDL, self.edgeDragging == "right" and 1.0 or 0.65)
    end

    -- ── Content ───────────────────────────────────────────
    SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)

    local pad  = SoilHUD.PAD * s
    local tx   = px + pad
    local ty   = py + ph - titleH * 0.5  -- vertical center of title bar

    local info = self.cachedFieldInfo
    -- Field put to sleep / disabled by Field Sentry: soil is frozen by intent, so the
    -- monitor shows that state instead of stale frozen metrics (#692).
    local asleep = info ~= nil and info.simDisabled == true

    -- Title + overall status badge
    -- Every text run below goes through SoilHUD.drawFitted with the width it has: a long
    -- translation is drawn smaller, then cut with an ellipsis, instead of running into its
    -- neighbour or past the panel edge (#771). Where a left and a right text share a row, the
    -- right one is fitted first (at most 45% of the row) and the left one gets what is left.
    local innerW = pw - 2 * pad
    local gap    = pad * 0.5

    SoilHUD.setTextBold(true)
    local badgeW = 0
    if info and not asleep then
        local statusLabel, statusCol = self:overallStatus(info)
        SoilHUD.setTextAlignment(RenderText.ALIGN_RIGHT)
        SoilHUD.setTextColor(statusCol[1], statusCol[2], statusCol[3], 1.0)
        badgeW = SoilHUD.drawFitted(px + pw - pad, ty - 0.006*s, 0.011 * fontMult * s,
            g_i18n:getText("sf_report_rec_" .. statusLabel:lower()), innerW * 0.45) + gap
    end
    SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
    SoilHUD.setTextColor(1, 1, 1, 1)
    SoilHUD.drawFitted(tx, ty - 0.006*s, SoilHUD.getTextSize("title", fontMult * s), g_i18n:getText("sf_hud_title"), innerW - badgeW)
    SoilHUD.setTextBold(false)

    -- Current Y cursor (below title bar)
    local cy = py + ph - titleH - pad

    -- Field / crop row (strings pre-formatted in refreshFieldData at 2 Hz)
    local fieldText = self._fmt_fieldText
    local cropText  = self._fmt_cropText

    cy = cy - SoilHUD.LINE_H * s
    local cropW = 0
    if cropText then
        SoilHUD.setTextAlignment(RenderText.ALIGN_RIGHT)
        SoilHUD.setTextColor(SoilHUD.C_DIM[1], SoilHUD.C_DIM[2], SoilHUD.C_DIM[3], SoilHUD.C_DIM[4])
        cropW = SoilHUD.drawFitted(px + pw - pad, cy, SoilHUD.getTextSize("body", fontMult * s), cropText, innerW * 0.45) + gap
        SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
    end
    SoilHUD.setTextColor(SoilHUD.C_LABEL[1], SoilHUD.C_LABEL[2], SoilHUD.C_LABEL[3], SoilHUD.C_LABEL[4])
    SoilHUD.drawFitted(tx, cy, SoilHUD.getTextSize("body", fontMult * s), fieldText or "", innerW - cropW)

    if asleep then
        -- Asleep / disabled field (#692): one explanatory line in place of the soil metrics,
        -- bracketed by dividers so the compact panel still reads as a deliberate state.
        cy = cy - pad * 0.8
        self:drawRect(px + pad, cy, pw - pad*2, SoilHUD.getSeparatorHeight(), SoilHUD.C_DIVIDER)
        cy = cy - pad * 0.8
        cy = cy - SoilHUD.LINE_H * s
        SoilHUD.setTextAlignment(RenderText.ALIGN_CENTER)
        SoilHUD.setTextColor(SoilHUD.C_DIM[1], SoilHUD.C_DIM[2], SoilHUD.C_DIM[3], SoilHUD.C_DIM[4])
        SoilHUD.drawFitted(px + pw * 0.5, cy + (SoilHUD.LINE_H - SoilHUD.getTextSize("body", fontMult)) * 0.5 * s, SoilHUD.getTextSize("body", fontMult * s),
            g_i18n:getText("sf_hud_asleep"), innerW)
        SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
        cy = cy - pad * 0.8
        self:drawRect(px + pad, cy, pw - pad*2, SoilHUD.getSeparatorHeight(), SoilHUD.C_DIVIDER)
        cy = cy - pad * 0.8
    end

    -- Divider above N/P/K block; "(ppm)" unit label right-aligned on the same line
    -- so the user sees the unit context once, not repeated on every row.
    if not asleep then
        cy = cy - pad * 0.8
        self:drawRect(px + pad, cy, pw - pad*2, SoilHUD.getSeparatorHeight(), SoilHUD.C_DIVIDER)
        SoilHUD.setTextAlignment(RenderText.ALIGN_RIGHT)
        SoilHUD.setTextColor(SoilHUD.C_DIM[1], SoilHUD.C_DIM[2], SoilHUD.C_DIM[3], 0.60)
        SoilHUD.drawFitted(px + pw - pad, cy + 0.001*s, 0.007 * fontMult * s, g_i18n:getText("sf_hud_unit_ppm"), innerW * 0.3)
        SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
        cy = cy - pad * 0.8
    end

    if info and not asleep then
        -- Use cached sprayer state (populated in update() to keep draw() free of game-object traversal)
        local sprayer        = self._cachedSprayer
        local fillType       = self._cachedFillType
        local profile        = self._cachedProfile
        local rateMultiplier = self._cachedRateMult

        -- N / P / K rows
        cy = self:drawNutrientRow("N", "N", info.nitrogen, px, cy, pw, s, fontMult, info, profile, fillType, rateMultiplier, self._fmt_N)
        cy = self:drawNutrientRow("P", "P", info.phosphorus,  px, cy, pw, s, fontMult, info, profile, fillType, rateMultiplier, self._fmt_P)
        cy = self:drawNutrientRow("K", "K", info.potassium,   px, cy, pw, s, fontMult, info, profile, fillType, rateMultiplier, self._fmt_K)

        -- Divider
        cy = cy - pad * 0.5
        self:drawRect(px + pad, cy, pw - pad*2, SoilHUD.getSeparatorHeight(), SoilHUD.C_DIVIDER)
        cy = cy - pad * 0.8

        -- pH bar row (issue #438: center-anchored bar with ghost bar)
        cy = self:drawPHRow(info, px, cy, pw, s, fontMult, fillType)

        -- OM text row (compact, alongside divider)
        cy = cy - SoilHUD.LINE_H * s
        local omCol = self:omColor(info.organicMatter)
        local omLabelX = tx
        local omValX   = tx + 0.018*s
        SoilHUD.setTextColor(SoilHUD.C_LABEL[1], SoilHUD.C_LABEL[2], SoilHUD.C_LABEL[3], SoilHUD.C_LABEL[4])
        SoilHUD.drawFitted(omLabelX, cy, SoilHUD.getTextSize("body", fontMult * s), g_i18n:getText("sf_hud_label_om"), 0.030*s)
        SoilHUD.setTextColor(omCol[1], omCol[2], omCol[3], 1.0)
        SoilHUD.drawFitted(omValX + 0.015*s, cy, SoilHUD.getTextSize("body", fontMult * s), self._fmt_omStr or "",
            px + pw - pad - (omValX + 0.015*s))

        local hasDetailRows = self:getDetailRowCount(info) > 0
        if hasDetailRows then
            -- Divider below pH/OM only when another detail section follows.
            -- With no details, the footer divider below is the single boundary
            -- before the hint (avoids a doubled empty separator band).
            cy = cy - pad * 0.5
            self:drawRect(px + pad, cy, pw - pad*2, SoilHUD.getSeparatorHeight(), SoilHUD.C_DIVIDER)
            cy = cy - pad * 0.8
        end

        -- Weed / pest / disease pressure rows
        local mgr = g_SoilFertilityManager
        if mgr then
            if mgr.settings.weedPressure    and ((info.weedPressure    or 0) > 0 or info.herbicideActive) then
                cy = self:drawPressureRow("sf_hud_weeds", info.weedPressure or 0,
                    info.herbicideActive, px, cy, pw, s, fontMult)
            end
            if mgr.settings.pestPressure    and ((info.pestPressure    or 0) > 0 or info.insecticideActive) then
                cy = self:drawPressureRow("sf_hud_pests", info.pestPressure or 0,
                    info.insecticideActive, px, cy, pw, s, fontMult)
            end
            if mgr.settings.diseasePressure and ((info.diseasePressure or 0) > 0 or info.fungicideActive) then
                if info.shownDiseasePressure == nil then
                    -- Unscouted: the pressure row reads "Unscouted", identical for an
                    -- unscouted infected field and an unscouted clean one (no % leaks).
                    local unknownStr = (g_i18n:hasText("sf_unscouted") and g_i18n:getText("sf_unscouted"))
                        or (g_i18n:hasText("sf_hud_disease_unknown") and g_i18n:getText("sf_hud_disease_unknown"))
                        or "Unscouted"
                    cy = self:drawPressureRow("sf_hud_disease", 0, false, px, cy, pw, s, fontMult, unknownStr)
                else
                    cy = self:drawPressureRow("sf_hud_disease", info.shownDiseasePressure or 0,
                        info.fungicideActive, px, cy, pw, s, fontMult)
                end
            end

            -- Coverage rows: only show when player is actively in a fertilizer applicator.
            -- May be two lines (daily coverage + per-pass PASS); each gets its own LINE_H
            -- slot so the second line never overlaps the compaction/yield row below.
            local covLines = self._fmt_covLines
            if self._cachedSprayer and covLines then
                local cov = info.sessionCoverageFraction or info.coverageFraction or 0
                local minCov = SoilConstants.COVERAGE and SoilConstants.COVERAGE.MIN_FULL_CREDIT or 0.70
                local covPoor, _, covGood = self:palette()
                local cr, cg, cb = covPoor[1], covPoor[2], covPoor[3]
                if cov >= minCov then cr, cg, cb = covGood[1], covGood[2], covGood[3] end
                SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
                SoilHUD.setTextColor(cr, cg, cb, 1.0)
                cy = self:drawCoverageLines(covLines, px, cy, pw, s, fontMult)
            end

            -- Compaction row
            local compText = self._fmt_compText
            if mgr.settings.compactionEnabled and compText then
                local comp = info.compaction or 0
                local cCol
                if comp > 60 then
                    cCol = SoilPalette.poor(self.settings)
                elseif comp > 20 then
                    -- The mid step used its own amber. Under the colorblind palette that
                    -- sits too close to the vermillion "poor", so it takes the shared
                    -- FAIR instead and stays a step the player can actually tell apart.
                    cCol = SoilPalette.fair(self.settings)
                else
                    cCol = SoilPalette.goodAccent(self.settings)
                end
                local pad = SoilHUD.PAD * s
                SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
                SoilHUD.setTextColor(cCol[1], cCol[2], cCol[3], 1.0)
                cy = cy - SoilHUD.LINE_H * s
                SoilHUD.drawFitted(px + pad, cy + (SoilHUD.LINE_H - SoilHUD.getTextSize("body", fontMult)) * 0.5 * s, SoilHUD.getTextSize("body", fontMult * s), compText, innerW)
            end
        end

        -- Amendment burn row - explains a low yield caused by lime/OM on a growing crop (#437)
        local burnText = self._fmt_burnText
        if burnText then
            local pad = SoilHUD.PAD * s
            SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
            local bCol = SoilPalette.poor(self.settings)  -- this is a penalty, not a warning
            SoilHUD.setTextColor(bCol[1], bCol[2], bCol[3], 1.0)
            cy = cy - SoilHUD.LINE_H * s
            SoilHUD.drawFitted(px + pad, cy + (SoilHUD.LINE_H - SoilHUD.getTextSize("body", fontMult)) * 0.5 * s, SoilHUD.getTextSize("body", fontMult * s), burnText, innerW)
        end

        -- Amendment burn-risk row (#684) - heads-up that liming/manuring NOW would scorch the
        -- crop. Mutually exclusive with the burn row above (only shown before any burn hits).
        local burnRiskText = self._fmt_burnRiskText
        if burnRiskText then
            local pad = SoilHUD.PAD * s
            SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
            SoilHUD.setTextColor(0.95, 0.62, 0.15, 1.0)  -- amber: a warning, not yet a penalty
            cy = cy - SoilHUD.LINE_H * s
            SoilHUD.drawFitted(px + pad, cy + (SoilHUD.LINE_H - SoilHUD.getTextSize("body", fontMult)) * 0.5 * s, SoilHUD.getTextSize("body", fontMult * s), burnRiskText, innerW)
        end

        -- Yield efficiency summary (nil when no managed crop)
        local yieldText = self._fmt_yieldText
        if yieldText then
            local yieldEff = info.yieldEfficiency or 0
            local yCol
            if yieldEff >= 90 then
                yCol = SoilPalette.goodAccent(self.settings)
            elseif yieldEff >= 70 then
                yCol = SoilPalette.fair(self.settings)
            else
                yCol = SoilPalette.poor(self.settings)
            end
            SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
            SoilHUD.setTextColor(yCol[1], yCol[2], yCol[3], 1.0)
            cy = cy - SoilHUD.LINE_H * s
            SoilHUD.drawFitted(px + pad, cy + (SoilHUD.LINE_H - SoilHUD.getTextSize("body", fontMult)) * 0.5 * s, SoilHUD.getTextSize("body", fontMult * s), yieldText, innerW)
        end

        -- Divider before hint
        cy = cy - pad * 0.5
        self:drawRect(px + pad, cy, pw - pad*2, SoilHUD.getSeparatorHeight(), SoilHUD.C_DIVIDER)
        cy = cy - pad * 0.8
    elseif not info then
        cy = cy - SoilHUD.LINE_H * s * 4  -- skip nutrient rows space (no field; asleep draws its own line)
    end

    -- Hint row
    SoilHUD.setTextAlignment(RenderText.ALIGN_CENTER)
    SoilHUD.setTextColor(SoilHUD.C_HINT[1], SoilHUD.C_HINT[2], SoilHUD.C_HINT[3], SoilHUD.C_HINT[4])
    -- [SF-66] Both hint strings ship "Shift+H" while the modDesc default for
    -- SF_HUD_DRAG is Right Shift+P, so this row has been telling every player
    -- the wrong key in every language. Rewrite to the live binding at draw.
    local hintText = g_i18n:getText(self.editMode and "sf_hud_hint_edit" or "sf_hud_hint_normal")
    if SoilLiveHint ~= nil and SoilLiveHint.rewrite ~= nil then
        hintText = SoilLiveHint.rewrite(hintText, { "SF_HUD_DRAG" })
    end
    SoilHUD.drawFitted(px + pw * 0.5, cy, SoilHUD.getTextSize("secondary", fontMult * s), hintText, innerW)

    -- Reset text state
    SoilHUD.setTextBold(false)
    SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
    SoilHUD.setTextColor(1, 1, 1, 1)
end

-- ── Nutrient bar row ─────────────────────────────────────
-- Returns the new cy after drawing the row.
-- label is the display label ("N", "N*", "P", "K"). baseLabel is the clean version ("N", "P", "K").
-- cachedValStr is the pre-formatted base value string (no ghost-bar delta suffix yet).
function SoilHUD:drawNutrientRow(label, baseLabel, nutrient, px, cy, pw, s, fontMult, info, profile, fillType, rateMultiplier, cachedValStr)
    local pad   = SoilHUD.PAD * s
    local rowH  = SoilHUD.ROW_H * s
    local barH  = SoilHUD.BAR_H * s
    local barW  = self:getMetricBarWidth(pw, s, 0.015, 0.055)
    local tx    = px + pad
    local col   = self:statusColor(nutrient.status)

    local cropTarget    = info and info.cropTargets and info.cropTargets[baseLabel]
    local displayCol    = col
    local displayStatus = nutrient.status
    -- [#1196] With need levels, getFieldInfo's own status word already judges the standing
    -- crop's yield threshold (or the bare-ground levels): the row shows it as it is. The
    -- target tick and the target text below still use the crop target.
    local ownWord = info ~= nil and info.needLevels ~= nil
    if cropTarget and not ownWord then
        if nutrient.value >= cropTarget.opt then
            displayCol    = self:statusColor("Good")
            displayStatus = "Good"
        elseif nutrient.value >= cropTarget.min then
            displayCol    = self:statusColor("Fair")
            displayStatus = "Fair"
        else
            displayCol    = self:statusColor("Poor")
            displayStatus = "Poor"
        end
    end
    -- [#1192] While soybean or pea stands, the N bar still shows the soil reading, in a
    -- neutral colour, with the word "Fixed" (the crop fixes its own N) in place of a status.
    -- Keep the word short: the status gets at most 45% of the row, and a three-word
    -- label was cut with an ellipsis at 1920x1200.
    -- No target tick, no minimum tick and no "/target" suffix either: nothing points at a need.
    local statusWord = nil
    local nExempt = baseLabel == "N" and info ~= nil and info.nitrogenExempt == true
    if nExempt then
        displayCol = SoilHUD.C_LABEL
        statusWord = SoilL10n.tr("sf_n_fixed_by_crop", "Fixed")
        cropTarget = nil
    end

    cy = cy - rowH

    -- Label (N / P / K)
    SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
    SoilHUD.setTextColor(SoilHUD.C_LABEL[1], SoilHUD.C_LABEL[2], SoilHUD.C_LABEL[3], SoilHUD.C_LABEL[4])
    SoilHUD.drawStyledText(tx, cy + (rowH - SoilHUD.getTextSize("body", fontMult * s)) * 0.5, SoilHUD.getTextSize("body", fontMult * s), label)

    -- Bar geometry. Rendering is deferred until the projected value has been
    -- calculated so one native three-part bar can draw track, ghost and fill.
    local barX = tx + 0.015*s
    local barY = cy + (rowH - barH) * 0.5
    local fill = math.max(0, math.min(1, nutrient.value / 100))

    -- Projected "Ghost Bar" (V1.7 Realism Update)
    -- Shows the expected nutrient gain for the remainder of the current application pass.
    local projectedDelta = 0
    local ghostFill = 0
    -- Not under SF-73 target mode: the plan, not this field-wide projection, decides what
    -- goes down (section 7 :89; the honest footprint surface is Wizard's, DESIGN-CHECK 138).
    if profile and profile[label] and info and info.nutrientBuffer and not self._cachedTargetMode then
        local fillTypeIndex = fillType and fillType.index
        if fillTypeIndex then
            local currentBuffer = info.nutrientBuffer[fillTypeIndex] or 0
            -- #1063 W4: 1.0x is the map's own base rate for the product, not BASE_RATES
            -- standing in for a rate the map never gave. No rate for it, no projection.
            local baseRate = self:getRateConfig(fillType, self._cachedSprayer)
            
            if baseRate then
                -- Scale target volume by the current rate so the ghost bar reflects
                -- what you'll actually apply at this rate setting (issue #278).
                local targetVolume = (info.fieldArea or 1.0) * baseRate.value * (rateMultiplier or 1.0)

                -- Ghost bar shows the gain remaining to reach the 90% threshold
                local threshold = targetVolume * (SoilConstants.SPRAYER_RATE.FERTILIZER_COVERAGE_THRESHOLD or 0.90)
                -- RSF-F196 U3 (site 4 of 4): the buffer is litres and the threshold is
                -- kg-derived. The SAME function applyFertilizer's fully-treated check
                -- uses converts the litres, so the ghost bar and the threshold can never
                -- disagree. Guarded only for a bench that loads the HUD alone.
                local bufferMass = currentBuffer
                if HookManager and type(HookManager.massEquivalent) == "function" then
                    bufferMass = HookManager.massEquivalent(fillType, currentBuffer)
                else
                    -- Observable, never silent (#976 cold review): a bar can assert this
                    -- branch was not taken.
                    SoilHUD.unitRuleFallbacks = (SoilHUD.unitRuleFallbacks or 0) + 1
                end
                local remaining = math.max(0, threshold - bufferMass)
                
                if remaining > 0 then
                    -- Apply replenishment rate multiplier: the actual nutrient gain in
                    -- applyFertilizer is scaled by rrMult; the ghost bar must match (#555).
                    local sfm = g_SoilFertilityManager
                    local rrIdx  = sfm and sfm.settings and sfm.settings.replenishmentRate or 3
                    local rrMult = SoilConstants.DIFFICULTY and
                        SoilConstants.DIFFICULTY.REPLENISHMENT_MULTIPLIERS and
                        SoilConstants.DIFFICULTY.REPLENISHMENT_MULTIPLIERS[rrIdx] or 1.0
                    projectedDelta = profile[label] * (remaining / 1000) / (info.fieldArea or 1.0) * rrMult
                    ghostFill = math.min(1.0 - fill, projectedDelta / 100)
                end
            end
        end
    end

    local renderer = SoilHUD.getBaseGameRenderer()
    local usedNativeBar = renderer ~= nil and renderer.renderProgressBar ~= nil
        and renderer:renderProgressBar(barX, barY, barW, barH, fill,
            displayCol, fill + ghostFill, displayCol)
    if not usedNativeBar then
        self:drawRect(barX, barY, barW, barH, SoilHUD.C_BAR_BG)
        if fill > 0 then
            self:drawRect(barX, barY, barW * fill, barH, displayCol)
        end
        if ghostFill > 0 then
            self:drawRect(barX + barW * fill, barY, barW * ghostFill, barH, displayCol, 0.35)
        end
    end

    -- Threshold tick marks - only the poor/fair (minimum) boundary.
    -- The fair/good yellow tick was removed (#554): with per-crop optimal ticks
    -- already shown in cyan, having fair above the orange minimum caused the cyan
    -- target to appear "outside" the high/low range on well-stocked crops.
    -- [#1192] No minimum tick on an exempt N row (an if, not "nExempt and nil or ...":
    -- that form falls through to "nitrogen").
    local thresholdKey = nil
    if not nExempt then
        thresholdKey = baseLabel == "N" and "nitrogen"
                    or baseLabel == "P" and "phosphorus"
                    or baseLabel == "K" and "potassium"
                    or nil
    end
    if thresholdKey then
        local th = SoilConstants.STATUS_THRESHOLDS[thresholdKey]
        if th then
            local tickW  = 0.0005 * s
            local tickH  = barH + 0.002 * s
            local tickY  = barY - 0.001 * s
            local poorX  = barX + barW * (th.poor / 100) - tickW * 0.5
            self:drawRect(poorX, tickY, tickW, tickH, {0.90, 0.35, 0.20, 0.75})  -- orange-red = minimum threshold
        end
    end

    -- Per-crop target tick at optimal level (bright cyan, taller than status ticks)
    if cropTarget then
        local tickW = 0.0008 * s
        local tickH = barH + 0.005 * s
        local tickY = barY - 0.0025 * s
        local optX  = barX + barW * (cropTarget.opt / 100) - tickW * 0.5
        self:drawRect(optX, tickY, tickW, tickH, {0.20, 0.85, 0.85, 0.90})
    end

    -- ppmMult uses baseLabel ("N"/"P"/"K") so it always resolves correctly in PPM_DISPLAY.
    local ppmMult = SoilConstants.PPM_DISPLAY and SoilConstants.PPM_DISPLAY[baseLabel] or 1.0
    local valX    = barX + barW + 0.006*s

    -- Base value string is pre-formatted in refreshFieldData (cachedValStr); only the
    -- optional ghost-bar delta suffix is computed live here because it depends on the
    -- current sprayer state which changes independently of the 0.5s field-detect cycle.
    local valStr = cachedValStr or tostring(math.floor(nutrient.value * ppmMult + 0.5))
    if cropTarget then
        local optPpm = math.floor(cropTarget.opt * ppmMult + 0.5)
        valStr = valStr .. "/" .. tostring(optPpm)
    end
    if projectedDelta > 0 then
        local projPpm = math.floor(projectedDelta * ppmMult + 0.5)
        if projPpm > 0 then
            valStr = valStr .. string.format(" (+%d)", projPpm)
        end
    end
    -- Status label first (right edge, at most 45% of the room right of the value's start),
    -- then the value gets the rest of the row (#771).
    local rightEdge = px + pw - pad
    local rowRoom   = rightEdge - valX
    SoilHUD.setTextAlignment(RenderText.ALIGN_RIGHT)
    SoilHUD.setTextColor(displayCol[1], displayCol[2], displayCol[3], 0.80)
    local statusW = SoilHUD.drawFitted(rightEdge, cy + (rowH - SoilHUD.getTextSize("secondary", fontMult * s)) * 0.5, SoilHUD.getTextSize("secondary", fontMult * s),
        statusWord or SoilHUD.statusText(displayStatus), rowRoom * 0.45)
    SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
    SoilHUD.setTextColor(displayCol[1], displayCol[2], displayCol[3], 1.0)
    SoilHUD.drawFitted(valX, cy + (rowH - SoilHUD.getTextSize("body", fontMult * s)) * 0.5, SoilHUD.getTextSize("body", fontMult * s), valStr,
        rowRoom - statusW - pad * 0.5)

    return cy
end

-- ── pH bar row ───────────────────────────────────────────
-- Left-fill bar: fills from left edge to current pH position, colored by status.
-- Optimal tick mark at pH 6.75 so the player can see how far they are from target.
-- Ghost bar shows directional preview when a pH-modifying product is loaded.
-- Returns updated cy.
function SoilHUD:drawPHRow(info, px, cy, pw, s, fontMult, fillType)
    local pad  = SoilHUD.PAD * s
    local rowH = SoilHUD.ROW_H * s
    local barH = SoilHUD.BAR_H * s
    local barW = self:getMetricBarWidth(pw, s, 0.015, 0.055)
    local tx   = px + pad

    cy = cy - rowH

    -- Label
    SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
    SoilHUD.setTextColor(SoilHUD.C_LABEL[1], SoilHUD.C_LABEL[2], SoilHUD.C_LABEL[3], SoilHUD.C_LABEL[4])
    SoilHUD.drawFitted(tx, cy + (rowH - SoilHUD.getTextSize("body", fontMult * s)) * 0.5, SoilHUD.getTextSize("body", fontMult * s), g_i18n:getText("sf_hud_label_ph"), 0.013*s)

    local barX  = tx + 0.015*s
    local barY  = cy + (rowH - barH) * 0.5
    local PH_MIN, PH_MAX, PH_OPT = 5.0, 8.5, 6.75
    local phRange = PH_MAX - PH_MIN

    local pH = info.pH
    local phKnown = (pH ~= nil)
    if not phKnown then pH = PH_OPT end   -- layout only; text/status report unknown
    local phNorm  = (math.max(PH_MIN, math.min(PH_MAX, pH)) - PH_MIN) / phRange
    local optNorm = (PH_OPT - PH_MIN) / phRange

    local pHCol = phKnown and self:pHColor(pH) or {0.5, 0.5, 0.5, 1.0}

    -- Same rounded fill-level track as the N/P/K rows. Directional pH preview
    -- remains a translucent overlay because it can move either left or right.
    local renderer = SoilHUD.getBaseGameRenderer()
    local usedNativeBar = renderer ~= nil and renderer.renderProgressBar ~= nil
        and renderer:renderProgressBar(barX, barY, barW, barH, phKnown and phNorm or 0, pHCol)
    if not usedNativeBar then
        self:drawRect(barX, barY, barW, barH, SoilHUD.C_BAR_BG)
        if phKnown and phNorm > 0 then
            self:drawRect(barX, barY, phNorm * barW, barH, pHCol)
        end
    end

    -- Ghost bar: directional preview if a pH-modifying product is loaded
    if fillType then
        local profile = SoilConstants.FERTILIZER_PROFILES and SoilConstants.FERTILIZER_PROFILES[fillType.name]
        if profile and profile.pH then
            local ghostW = barW * 0.15 * (math.abs(profile.pH) / 0.16)
            ghostW = math.max(barW * 0.04, math.min(barW * 0.25, ghostW))
            if profile.pH > 0 then
                -- Raises pH: ghost extends right from current fill edge
                self:drawRect(barX + phNorm * barW, barY, ghostW, barH, pHCol, 0.35)
            else
                -- Lowers pH: ghost extends left from current fill edge
                local gx = barX + phNorm * barW - ghostW
                self:drawRect(math.max(barX, gx), barY, ghostW, barH, pHCol, 0.35)
            end
        end
    end

    -- Optimal tick mark at pH 6.75
    local divW = 0.0005 * s
    local optX = barX + optNorm * barW
    self:drawRect(optX - divW*0.5, barY - 0.001*s, divW, barH + 0.002*s, {0.85, 0.85, 0.85, 0.70})

    -- Numeric value and status text (right-aligned). The status is fitted first, then the
    -- value gets the rest of the row (#771).
    local valX = barX + barW + 0.006*s
    local phStatus
    if not phKnown then phStatus = "Unknown"
    elseif pH >= 6.5 and pH <= 7.0 then phStatus = "Good"
    elseif pH >= 5.5 and pH <= 7.5 then phStatus = "Fair"
    else phStatus = "Poor" end
    local rightEdge = px + pw - pad
    local rowRoom   = rightEdge - valX
    SoilHUD.setTextAlignment(RenderText.ALIGN_RIGHT)
    SoilHUD.setTextColor(pHCol[1], pHCol[2], pHCol[3], 0.80)
    local statusW = SoilHUD.drawFitted(rightEdge, cy + (rowH - SoilHUD.getTextSize("secondary", fontMult * s)) * 0.5, SoilHUD.getTextSize("secondary", fontMult * s),
        SoilHUD.statusText(phStatus), rowRoom * 0.45)
    SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
    SoilHUD.setTextColor(pHCol[1], pHCol[2], pHCol[3], 1.0)
    SoilHUD.drawFitted(valX, cy + (rowH - SoilHUD.getTextSize("body", fontMult * s)) * 0.5, SoilHUD.getTextSize("body", fontMult * s),
        phKnown and string.format("%.1f", pH) or "--", rowRoom - statusW - pad * 0.5)

    return cy
end

-- ── Pressure bar row ─────────────────────────────────────
-- Draws a single weed/pest/disease pressure row.
-- pressure is 0-100.  isProtected shows "(protected)" suffix when true.
-- Returns updated cy after the row.
function SoilHUD:drawPressureRow(labelKey, pressure, isProtected, px, cy, pw, s, fontMult, hiddenText)
    local pad      = SoilHUD.PAD * s
    local rowH     = SoilHUD.LINE_H * s
    local barH     = SoilHUD.BAR_H * s
    local barW     = self:getMetricBarWidth(pw, s, 0.038, 0.035)
    local textSize = SoilHUD.getTextSize("body", fontMult * s)
    local tx       = px + pad
    local rightEdge = px + pw - pad

    -- Pre-decrement so the row occupies [cy, cy+rowH] - same pattern as drawNutrientRow,
    -- which ensures bars are centred within their own row and not in the row above (#HUD).
    cy = cy - rowH

    -- Discovery gate: an unscouted named infection renders "? (scout to identify)" in place
    -- of the bar + %, so neither the severity nor the name leaks on the free monitor.
    if hiddenText then
        if isProtected then hiddenText=hiddenText.." "..g_i18n:getText("sf_hud_protected") end
        SoilHUD.setTextColor(SoilHUD.C_LABEL[1], SoilHUD.C_LABEL[2], SoilHUD.C_LABEL[3], SoilHUD.C_LABEL[4])
        SoilHUD.drawFitted(tx, cy + (rowH - textSize) * 0.5, textSize, g_i18n:getText(labelKey), 0.036*s)
        SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
        local hCol = SoilPalette.fair(self.settings)
        SoilHUD.setTextColor(hCol[1], hCol[2], hCol[3], 1.0)
        SoilHUD.drawFitted(tx + 0.038*s, cy + (rowH - textSize) * 0.5, textSize, hiddenText, rightEdge - (tx + 0.038*s))
        return cy
    end

    -- 3-level color aligned with Constants thresholds (WEED_PRESSURE.LOW / MEDIUM)
    local wp = SoilConstants.WEED_PRESSURE  -- LOW=20, MEDIUM=50 (shared by weed/pest/disease)
    local col
    if pressure < wp.LOW        then col = SoilHUD.C_GOOD
    elseif pressure < wp.MEDIUM then col = SoilHUD.C_FAIR
    else                             col = SoilHUD.C_POOR end

    -- Label - vertically centred in row, no wider than the gap before the bar
    SoilHUD.setTextColor(SoilHUD.C_LABEL[1], SoilHUD.C_LABEL[2], SoilHUD.C_LABEL[3], SoilHUD.C_LABEL[4])
    SoilHUD.drawFitted(tx, cy + (rowH - textSize) * 0.5, textSize, g_i18n:getText(labelKey), 0.036*s)

    -- Bar - centred in row, horizontally aligned with nutrient bars
    local barX = tx + 0.038*s
    local barY = cy + (rowH - barH) * 0.5
    local fill = math.max(0, math.min(1, pressure / 100))
    local renderer = SoilHUD.getBaseGameRenderer()
    local usedNativeBar = renderer ~= nil and renderer.renderProgressBar ~= nil
        and renderer:renderProgressBar(barX, barY, barW, barH, fill, col)
    if not usedNativeBar then
        self:drawRect(barX, barY, barW, barH, SoilHUD.C_BAR_BG)
        if fill > 0 then
            self:drawRect(barX, barY, barW * fill, barH, col)
        end
    end

    -- Value + protection tag - left-aligned right after bar (matches N/P/K value position)
    local label = string.format("%.0f%%", pressure)
    if isProtected then label = label .. " " .. g_i18n:getText("sf_hud_protected") end
    SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
    SoilHUD.setTextColor(col[1], col[2], col[3], 1.0)
    SoilHUD.drawFitted(barX + barW + 0.006*s, cy + (rowH - textSize) * 0.5, textSize, label,
        rightEdge - (barX + barW + 0.006*s))

    return cy
end

-- ── Sprayer fill-type helpers ─────────────────────────────
--- Returns the FillType object currently loaded in the sprayer, or nil.
-- Handles vehicles with spec_sprayer (standard sprayers), as well as
-- slurry tankers, manure spreaders, and lime spreaders (e.g. Vredo DLC, #728).
function SoilHUD:getSprayerFillType(sprayer)
    if not sprayer then return nil end
    local fillTypeIndex

    -- Priority 1: spec_sprayer workAreaParameters (populated while actively spraying)
    local spec = sprayer.spec_sprayer
    if spec and spec.workAreaParameters then
        local ft = spec.workAreaParameters.sprayFillType
        if ft and ft > 0 then fillTypeIndex = ft end
    end

    -- Priority 2: Issue #708 - prefer the physical tank contents over wap.sprayFillType,
    -- which AI/CP can leave pointing at the wrong product after a headland restart.
    fillTypeIndex = SoilUtils.resolveSprayerFillTypeIndex(sprayer, fillTypeIndex)

    -- Priority 3: check slurry/manure/lime tanker specifications directly.
    -- The Vredo DLC VT7138 and similar vehicles have spec_slurryTanker or
    -- spec_manureSpreader but the implement sub-entity may not have spec_sprayer
    -- at all, so the standard sprayer-based queries above return nil. (#728)
    if not fillTypeIndex then
        for _, specName in ipairs({"spec_slurryTanker", "spec_manureSpreader", "spec_limeSpreader", "spec_manureBarrel"}) do
            local tankSpec = sprayer[specName]
            if tankSpec and tankSpec.fillUnitIndex then
                local ok, ft = pcall(function() return sprayer:getFillUnitFillType(tankSpec.fillUnitIndex) end)
                if ok and ft and ft > 0 and ft ~= FillType.UNKNOWN then
                    fillTypeIndex = ft
                    break
                end
            end
        end
    end

    -- Priority 4: fall back to generic fill unit query (works when parked).
    --
    -- [FIX-4] Only consider fill types this mod can actually APPLY. The old loop
    -- took the first non-empty unit, and on a tractor or a self-propelled machine
    -- that is the fuel tank -- so auto-rate read DIESEL, found it absent from
    -- FERTILIZER_PROFILES, and pinned the rate at 1.00x. Measured live: 1,226 LIME
    -- applications went down at full rate while the log repeated
    -- "Auto-rate calc: DIESEL NOT in FERTILIZER_PROFILES - holding 1.0x", which is
    -- exactly the over-liming the player saw. Auto-rate cannot back off a product
    -- it does not know it is spreading.
    --
    -- Two passes on purpose: prefer a unit holding something we have a profile for,
    -- and only then accept any other non-fuel product, so an unrecognised custom
    -- fertiliser still resolves rather than falling back to diesel.
    if not fillTypeIndex then
        local profiles = SoilConstants.FERTILIZER_PROFILES or {}
        local NON_PRODUCT = {
            DIESEL = true, DEF = true, ADBLUE = true, AIR = true, ELECTRICCHARGE = true,
            METHANE = true, LIQUIDMANURE = false,   -- liquid manure IS a product
        }
        -- Search the machine AND anything attached to it: on a tractor + spreader the
        -- lime is in the implement's hopper, never in the tractor. Filtering fuel out
        -- without also looking at implements just turned "reads DIESEL" into "reads
        -- nothing", and auto-rate bailed instead of pinning -- worse, not better.
        local candidates = { sprayer }
        local function addImplements(v, depth)
            if v == nil or depth > 3 then return end
            local ok, impls = pcall(function()
                return v.getAttachedImplements and v:getAttachedImplements() or nil
            end)
            if not ok or impls == nil then return end
            for _, impl in ipairs(impls) do
                local obj = impl and impl.object
                if obj ~= nil then
                    candidates[#candidates + 1] = obj
                    addImplements(obj, depth + 1)
                end
            end
        end
        addImplements(sprayer, 1)
        local root = sprayer.rootVehicle
        if root and root ~= sprayer then
            candidates[#candidates + 1] = root
            addImplements(root, 1)
        end

        local firstOther
        for _, v in ipairs(candidates) do
            if fillTypeIndex then break end
            local ok, units = pcall(function() return v:getFillUnits() end)
            if ok and units then
                for i = 1, #units do
                    local ft = v:getFillUnitFillType(i)
                    if ft and ft > 0 and ft ~= FillType.UNKNOWN then
                        local desc = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(ft)
                        local name = desc and desc.name
                        if name and NON_PRODUCT[name] ~= true then
                            if profiles[name] ~= nil then
                                fillTypeIndex = ft   -- known product: take it
                                break
                            elseif firstOther == nil then
                                firstOther = ft      -- plausible product, keep as fallback
                            end
                        end
                    end
                end
            end
        end
        if not fillTypeIndex then fillTypeIndex = firstOther end
    end

    if not fillTypeIndex then return nil end
    return g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
end

--- [#1063 W4] The 1.0x rate for the product a sprayer holds, as the map applies it:
--- { value, unit } from HookManager.getMapBaseRate, or nil when the map gives no rate
--- for it (the readout then shows the multiplier alone). BASE_RATES no longer stands in
--- for a rate the map did not give, and DEFAULT is no longer shown as a measured rate.
---@return table|nil rateConfig
function SoilHUD:getRateConfig(fillType, sprayer)
    if HookManager == nil or type(HookManager.getMapBaseRate) ~= "function" then
        -- Observable, never silent: a bench that loads the HUD alone can assert this.
        SoilHUD.mapRateFallbacks = (SoilHUD.mapRateFallbacks or 0) + 1
        return nil
    end
    return HookManager.getMapBaseRate(sprayer, fillType)
end

--- Returns a formatted rate string with units for the given multiplier.
--- Shows gal/ac (liquid) or lb/ac (dry) when useImperialUnits is true,
--- otherwise L/ha or kg/ha.
function SoilHUD:formatRate(multiplier, rateConfig)
    -- No rate from the map: the multiplier alone, never an invented amount (#1063 W4).
    if rateConfig == nil then return string.format("%.2fx", multiplier) end
    local value    = rateConfig.value * multiplier
    local imperial = (self.settings.useImperialUnits ~= false)
    local conv     = SoilConstants.SPRAYER_RATE

    -- For very low base rates (Insecticide/Fungicide), show 1 decimal place
    local fmt = (rateConfig.value < 10.0) and "%.1f" or "%.0f"

    if rateConfig.unit == "liquid" then
        if imperial then
            local impVal = value * conv.L_PER_HA_TO_GAL_PER_AC
            return string.format(fmt .. " gal/ac", impVal)
        else
            return string.format(fmt .. " L/ha", value)
        end
    else
        if imperial then
            local impVal = value * conv.KG_PER_HA_TO_LB_PER_AC
            return string.format(fmt .. " lb/ac", impVal)
        else
            return string.format(fmt .. " kg/ha", value)
        end
    end
end

--- Returns just the numeric part of the rate (no unit suffix), for adjacent step labels.
function SoilHUD:formatRateNumber(multiplier, rateConfig)
    if rateConfig == nil then return string.format("%.2f", multiplier) end
    local value    = rateConfig.value * multiplier
    local imperial = (self.settings.useImperialUnits ~= false)
    local conv     = SoilConstants.SPRAYER_RATE

    -- For very low base rates, show 1 decimal place
    local fmt = (rateConfig.value < 10.0) and "%.1f" or "%.0f"

    if rateConfig.unit == "liquid" then
        if imperial then
            return string.format(fmt, value * conv.L_PER_HA_TO_GAL_PER_AC)
        else
            return string.format(fmt, value)
        end
    else
        if imperial then
            return string.format(fmt, value * conv.KG_PER_HA_TO_LB_PER_AC)
        else
            return string.format(fmt, value)
        end
    end
end

-- Computes the STEPS index corresponding to the optimal application rate for the
-- currently planted crop, using the same weighted-deficit formula as calculateAutoRateIndex
-- but substituting per-crop opt targets from cropTargets instead of AUTO_RATE_TARGETS.
-- Returns nil when: no crop planted, fill type has no N/P/K, or field already at/above
-- all relevant crop targets (no tick needed when the field is already fine).
function SoilHUD:_calcCropTargetRateIdx(fillType)
    if not fillType then return nil end
    local info = self.cachedFieldInfo
    if not info or not info.cropTargets then return nil end

    local profile = SoilConstants.FERTILIZER_PROFILES and SoilConstants.FERTILIZER_PROFILES[fillType.name]
    if not profile then return nil end

    local ct           = info.cropTargets
    local totalWeight  = 0
    local weightedDef  = 0
    local anyDeficit   = false

    -- [#1192] No N weight while soybean or pea stands: N is not a need there.
    if profile.N and profile.N > 0 and ct.N and ct.N.opt > 0 and not info.nitrogenExempt then
        local deficit = math.max(0, ct.N.opt - info.nitrogen.value) / ct.N.opt
        if deficit > 0 then anyDeficit = true end
        weightedDef  = weightedDef  + deficit * profile.N
        totalWeight  = totalWeight  + profile.N
    end
    if profile.P and profile.P > 0 and ct.P and ct.P.opt > 0 then
        local deficit = math.max(0, ct.P.opt - info.phosphorus.value) / ct.P.opt
        if deficit > 0 then anyDeficit = true end
        weightedDef  = weightedDef  + deficit * profile.P
        totalWeight  = totalWeight  + profile.P
    end
    if profile.K and profile.K > 0 and ct.K and ct.K.opt > 0 then
        local deficit = math.max(0, ct.K.opt - info.potassium.value) / ct.K.opt
        if deficit > 0 then anyDeficit = true end
        weightedDef  = weightedDef  + deficit * profile.K
        totalWeight  = totalWeight  + profile.K
    end

    -- No relevant nutrients in this fertilizer, or field already at/above all targets
    if totalWeight <= 0 or not anyDeficit then return nil end

    local defFraction = weightedDef / totalWeight
    local targetMult  = 0.20 + defFraction * (1.20 - 0.20)
    targetMult = math.max(0.20, math.min(1.20, targetMult))

    local steps   = SoilConstants.SPRAYER_RATE.STEPS
    local bestIdx = SoilConstants.SPRAYER_RATE.DEFAULT_INDEX
    local bestDiff = math.huge
    for i, step in ipairs(steps) do
        local diff = math.abs(step - targetMult)
        if diff < bestDiff then
            bestDiff = diff
            bestIdx  = i
        end
    end
    return bestIdx
end

--- The legacy Auto-Mode "Target:" line under the rate (not under SF-73 target mode):
--- the field's crop targets, else the AUTO defaults, for each nutrient the product
--- carries. nil when the product has no profile or there are no defaults.
---@param fillType table
---@return string|nil
function SoilHUD:_autoTargetText(fillType)
    local profile = fillType and SoilConstants.FERTILIZER_PROFILES[fillType.name]
    if not profile then return nil end
    local defaults = SoilConstants.SPRAYER_RATE.AUTO_RATE_TARGETS
    if not defaults then return nil end
    local targetText = g_i18n:getText("sf_sprayer_target")
    local ct = self.cachedFieldInfo and self.cachedFieldInfo.cropTargets
    local targets = ct and {
        N  = ct.N and ct.N.opt or defaults.N,
        P  = ct.P and ct.P.opt or defaults.P,
        K  = ct.K and ct.K.opt or defaults.K,
        pH = defaults.pH,
        OM = defaults.OM,
    } or defaults
    local omPrimarySet = SoilConstants.SPRAYER_RATE and SoilConstants.SPRAYER_RATE.OM_PRIMARY_PRODUCTS
    local isOMPrimary = omPrimarySet and omPrimarySet[fillType.name]
    local ppm = SoilConstants.PPM_DISPLAY or { N=1, P=1, K=1 }
    -- Organic products are sized by whichever need is bigger (OM or N/P/K), so show
    -- the OM target as well as the nutrients - the readout then matches the rate.
    if isOMPrimary then
        targetText = targetText .. string.format("%.1f", targets.OM) .. "% OM "
    end
    -- [#1192] No N target while soybean or pea stands: N is not a need there.
    -- An N-only product over soybean or pea then has no target at all: no line.
    local nExempt = self.cachedFieldInfo and self.cachedFieldInfo.nitrogenExempt
    local label = targetText
    if profile.N and profile.N > 0 and not nExempt then targetText = targetText .. math.floor(targets.N * (ppm.N or 1) + 0.5) .. "N " end
    if profile.P and profile.P > 0 then targetText = targetText .. math.floor(targets.P * (ppm.P or 1) + 0.5) .. "P " end
    if profile.K and profile.K > 0 then targetText = targetText .. math.floor(targets.K * (ppm.K or 1) + 0.5) .. "K " end
    if profile.pH and profile.pH > 0 then targetText = targetText .. targets.pH .. "pH " end
    if nExempt and targetText == label then return nil end
    return targetText
end

-- ── SF-73 section 7: the rate panel's target block ──────────────────────────
-- The host's own floor for target automatic (Implementation v1.1 section 7, the Wizard
-- brief sections 2 and 3, Iris's answer of 2026-10-02 section 1). It is built only from
-- the soil system's reads: the machine-pass result (getApplicationTargetResult), the
-- target-mode read (isTargetModeForDisplay). Under target mode the block
-- replaces the legacy "Target:" line, which is built from field info and defaults and
-- "cannot stand in for the new confirmed implement-footprint result" (:89).

-- The refusal reason the block names when a cycle carries several, and the three result
-- classifiers, are TargetNutrientCore's (W1b's pre-build ruling): the HUD and the PDA read
-- one order and one test, so both name the same reason for the same result. These names
-- are the core's own objects, not copies. TargetNutrientCore is sourced before this file
-- (main.lua); without it (a bench that loads the HUD alone) they are nil and the block is
-- never built, as the lock read answers closed without a target engine.
SoilHUD.TARGET_REASON_PRIORITY = TargetNutrientCore and TargetNutrientCore.REASON_DISPLAY_ORDER or nil
SoilHUD.isTargetOutcome        = TargetNutrientCore and TargetNutrientCore.isOutcome or nil
SoilHUD.isTargetHold           = TargetNutrientCore and TargetNutrientCore.isHold or nil
SoilHUD.targetPrimaryReason    = TargetNutrientCore and TargetNutrientCore.primaryReason or nil

-- One state line per reason, and a note where the line alone does not tell the
-- reasons apart. UNKNOWN_GROUND and OUTSIDE_MAP share Iris's line and differ by note.
SoilHUD.TARGET_REASON_COPY = {
    UNSUPPORTED_CROP            = { line = "sf_tgt_r_unsupported_crop", tone = "paused" },
    UNKNOWN_GROUND              = { line = "sf_tgt_r_unavailable", note = "sf_tgt_n_unknown_ground", tone = "paused" },
    BARE_GROUND                 = { line = "sf_tgt_r_bare_ground", tone = "paused" },
    OUTSIDE_MAP                 = { line = "sf_tgt_r_unavailable", note = "sf_tgt_n_outside_map", tone = "paused" },
    MIXED_CROP                  = { line = "sf_tgt_r_mixed_crop", tone = "paused" },
    MIXED_FIELD                 = { line = "sf_tgt_r_mixed_field", tone = "paused" },
    FARM_ACCESS                 = { line = "sf_tgt_r_farm_access", tone = "paused" },
    UNKNOWN_PRODUCT             = { line = "sf_tgt_r_unknown_product", tone = "paused" },
    SOWABILITY_UNKNOWN          = { line = "sf_tgt_r_sowability", tone = "paused" },
    NOZZLE_PARTIAL              = { line = "sf_tgt_r_nozzle_partial", tone = "paused" },
    CELL_OVERLAP                = { line = "sf_tgt_r_cell_overlap", tone = "paused" },
    CULTIVATION_NO_TARGET       = { line = "sf_tgt_r_cultivation", tone = "paused" },
    SOURCE_CONTRACT_UNAVAILABLE = { line = "sf_tgt_r_source_contract", tone = "paused" },
    DOUBLED_AMOUNT_ACTIVE       = { line = "sf_tgt_r_doubled", tone = "paused" },
    -- the first boom line is observed, not a paid pass, and not a refusal (no notice)
    FOOTPRINT_PRIMING           = { line = "sf_tgt_r_priming", note = "sf_tgt_n_priming", tone = "neutral", notRefusal = true },
}
-- Iris's manual hint: only when no crop (none growing, or none planted, #1182) is all the
-- cycle names, and never past denied access, an invalid product or a failed write.
SoilHUD.TARGET_MANUAL_HINT = "sf_tgt_n_manual"
-- The same hint with the way to turn AUTO off (#1182): the live key, or, when no key can be
-- read for the action (normally because the player cleared it), where to assign one.
-- SF_TOGGLE_AUTO ships on Right Shift+Insert (modDesc.xml). Never a key that is not live.
SoilHUD.TARGET_MANUAL_HINT_KEY  = "sf_tgt_n_manual_key"
SoilHUD.TARGET_MANUAL_HINT_BIND = "sf_tgt_n_manual_bind"
SoilHUD.TARGET_NO_CROP = { UNSUPPORTED_CROP = true, BARE_GROUND = true }

--- True when every reason the result carries is a no-crop reason (and it carries one).
function SoilHUD.isNoCropOnly(r)
    local reasons = type(r) == "table" and r.reasons or nil
    if type(reasons) ~= "table" or #reasons == 0 then return false end
    for _, x in ipairs(reasons) do
        if not SoilHUD.TARGET_NO_CROP[x] then return false end
    end
    return true
end

--- The manual hint's key and argument: the live key when there is one, the Controls entry
--- when the action is unbound, the plain hint when the binding cannot be read.
---@return string key, string|nil arg
function SoilHUD.manualHint()
    if SoilLiveHint == nil or type(SoilLiveHint.chordKind) ~= "function" then
        return SoilHUD.TARGET_MANUAL_HINT, nil
    end
    local ok, chord, kind = pcall(SoilLiveHint.chordKind, "SF_TOGGLE_AUTO")
    if ok and kind == "live" and type(chord) == "string" and chord ~= "" then
        return SoilHUD.TARGET_MANUAL_HINT_KEY, chord
    end
    if ok and kind == "unassigned" and g_i18n ~= nil then
        local okName, name = pcall(g_i18n.getText, g_i18n, "input_SF_TOGGLE_AUTO")
        if okName and type(name) == "string" and name ~= "" then
            return SoilHUD.TARGET_MANUAL_HINT_BIND, name
        end
    end
    return SoilHUD.TARGET_MANUAL_HINT, nil
end

-- A closed footprint's outcome. The four shortfalls share a line and name their kind
-- in the note (the Wizard brief :46: binding, hardware, supply, quantization).
SoilHUD.TARGET_STATE_COPY = {
    REACHED            = { line = "sf_tgt_state_reached", note = "sf_tgt_n_reached", tone = "good" },
    SHORT_BINDING      = { line = "sf_tgt_state_short", note = "sf_tgt_n_short_binding", tone = "short" },
    SHORT_HARDWARE     = { line = "sf_tgt_state_short", note = "sf_tgt_n_short_hardware", tone = "short" },
    SHORT_SUPPLY       = { line = "sf_tgt_state_short", note = "sf_tgt_n_short_supply", tone = "short" },
    SHORT_QUANTIZED    = { line = "sf_tgt_state_short", note = "sf_tgt_n_short_quantized", tone = "short" },
    APPLICATION_FAILED = { line = "sf_tgt_state_failed", note = "sf_tgt_n_failed", tone = "failed" },
}

-- The block's situations with no footprint outcome to show.
SoilHUD.TARGET_VIEW_COPY = {
    pending     = { line = "sf_tgt_state_pending", note = "sf_tgt_n_pending", tone = "neutral" },
    idle        = { line = "sf_tgt_state_idle", tone = "neutral" },
    ready       = { line = "sf_tgt_state_ready", tone = "neutral" },
    waiting     = { line = "sf_tgt_state_waiting", tone = "neutral" },
    expired     = { line = "sf_tgt_state_unavailable", note = "sf_tgt_n_expired", tone = "neutral" },
    unavailable = { line = "sf_tgt_state_unavailable", tone = "neutral" },
}

SoilHUD.TARGET_REL_COPY = {
    BELOW = "sf_tgt_rel_below", APPROACHING = "sf_tgt_rel_approaching", IDEAL = "sf_tgt_rel_ideal",
    ABOVE = "sf_tgt_rel_above", UNDETERMINED = "sf_tgt_rel_unknown",
}

-- The other keys the block reads: the title of a final result, the detail rows, the
-- notice's join. The notice's title and a client's failure notice reuse
-- sf_target_failed_title and sf_target_failed_body.
SoilHUD.TARGET_KEYS = {
    title = "sf_tgt_title_last", pass = "sf_tgt_d_pass", passBuild = "sf_tgt_d_pass_build", passBuildPlan = "sf_tgt_d_pass_build_plan", footprint = "sf_tgt_d_footprint",
    nutrient = "sf_tgt_d_nutrient", binding = "sf_tgt_d_binding", litres = "sf_tgt_d_litres",
    useful = "sf_tgt_d_useful", notify = "sf_tgt_notify",
}

SoilHUD.TARGET_TONE = {
    good    = {0.40, 1.00, 0.40, 1.00},
    short   = {0.95, 0.75, 0.20, 1.00},
    paused  = {1.00, 0.62, 0.20, 1.00},
    failed  = {1.00, 0.30, 0.30, 1.00},
    neutral = {0.82, 0.82, 0.82, 1.00},
    note    = {0.78, 0.78, 0.78, 0.90},
    detail  = {0.80, 0.90, 0.80, 0.90},
}

-- The block's helpers, one table (the file keeps its count of top-level locals).
local tgt = {}
tgt.NUTRIENTS = { "N", "P", "K" }

function tgt.finite(x)
    return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

--- The product carries N/P/K (the target product rule, TargetApplication's carriesNPK).
function SoilHUD.carriesNPK(profile)
    if type(profile) ~= "table" then return false end
    for _, n in ipairs(tgt.NUTRIENTS) do
        if tgt.finite(profile[n]) and profile[n] > 0 then return true end
    end
    return false
end

--- The block for a result. `confirmed` is the last footprint outcome this HUD saw in the
--- same epoch: the held cycles between closures show it rather than replacing it with a
--- blank, since a hold confirms nothing new. A final (inactive) result stays inspectable
--- until the next activation (the Wizard brief :42).
function SoilHUD.targetViewForResult(r, confirmed)
    local final = r.active == false
    local shown = r
    if SoilHUD.isTargetHold(r) and confirmed ~= nil and confirmed.epoch == r.epoch then shown = confirmed end
    local view = { final = final, result = shown }
    if SoilHUD.isTargetOutcome(shown) then
        local c = SoilHUD.TARGET_STATE_COPY[shown.doseState]
        view.line, view.note, view.tone = c.line, c.note, c.tone
        if shown.doseState == "SHORT_BINDING" then view.noteArg = shown.binding or "?" end
        view.details = true
        return view
    end
    local reason = SoilHUD.targetPrimaryReason(shown)
    if reason ~= nil then
        local c = SoilHUD.TARGET_REASON_COPY[reason]
        view.line, view.note, view.tone, view.reason = c.line, c.note, c.tone, reason
        if SoilHUD.isNoCropOnly(shown) and not final then
            view.note, view.noteArg = SoilHUD.manualHint()
        end
        return view
    end
    local kind = "unavailable"
    if SoilHUD.isTargetHold(shown) then
        -- a final hold was never charged: the deactivation dropped the held region
        kind = final and "unavailable" or "pending"
    elseif shown.doseState == "INACTIVE" and #(shown.reasons or {}) == 0 then
        kind = "idle"
    end
    local c = SoilHUD.TARGET_VIEW_COPY[kind]
    view.line, view.note, view.tone, view.kind = c.line, c.note, c.tone, kind
    return view
end

function tgt.text(key)
    return g_i18n:getText(key)
end

function tgt.number(x, decimals)
    if not tgt.finite(x) then return "?" end
    return string.format("%." .. decimals .. "f", x)
end

function tgt.litres(x)
    if not tgt.finite(x) then return "?" end
    return string.format(math.abs(x) < 10 and "%.2f" or "%.1f", x)
end

function tgt.productTitle(r)
    if r.productFillType ~= nil and g_fillTypeManager ~= nil then
        local ok, ft = pcall(g_fillTypeManager.getFillTypeByIndex, g_fillTypeManager, r.productFillType)
        if ok and ft ~= nil and type(ft.title) == "string" and ft.title ~= "" then return ft.title end
    end
    return r.productName or "?"
end

function tgt.cropTitle(r)
    if r.cropFruitIndex ~= nil and g_fruitTypeManager ~= nil then
        local ok, desc = pcall(g_fruitTypeManager.getFruitTypeByIndex, g_fruitTypeManager, r.cropFruitIndex)
        local ft = ok and desc ~= nil and desc.fillType or nil
        if ft ~= nil and type(ft.title) == "string" and ft.title ~= "" then return ft.title end
    end
    if type(r.cropKey) == "string" and SoilUtils ~= nil and SoilUtils.getCropDisplayName ~= nil then
        local ok, name = pcall(SoilUtils.getCropDisplayName, r.cropKey)
        if ok and name ~= nil then return name end
    end
    return "?"
end

--- The block's text rows for a view, formatted once in update() (draw only renders).
function SoilHUD.formatTargetRows(view)
    local rows = {}
    local K = SoilHUD.TARGET_KEYS
    if view.final then rows[#rows + 1] = { text = tgt.text(K.title), tone = "note" } end
    rows[#rows + 1] = { text = tgt.text(view.line), tone = view.tone, bold = true }
    if view.note ~= nil then
        local note = tgt.text(view.note)
        if view.noteArg ~= nil then note = string.format(note, tostring(view.noteArg)) end
        rows[#rows + 1] = { text = note, tone = "note" }
    end
    local r = view.details and view.result or nil
    if r == nil then return rows end
    -- #1182: a pre-plant build names no crop: "<product>, pre-plant build, field <id>", and no N
    -- row (the build has no N target, so an N window and relationship would mislead)
    local build = TargetApplication ~= nil and TargetApplication.isBuildOutcome ~= nil
        and TargetApplication.isBuildOutcome(r)
    if build and type(r.plannedCropKey) == "string" and r.plannedCropKey ~= "" then
        -- #1197: the build aimed at a planned crop
        local planName = SoilUtils ~= nil and SoilUtils.getCropDisplayName and SoilUtils.getCropDisplayName(r.plannedCropKey)
            or r.plannedCropKey
        rows[#rows + 1] = { text = string.format(tgt.text(K.passBuildPlan), tgt.productTitle(r), planName,
            tostring(r.fieldId or "?")), tone = "detail" }
    elseif build then
        rows[#rows + 1] = { text = string.format(tgt.text(K.passBuild), tgt.productTitle(r),
            tostring(r.fieldId or "?")), tone = "detail" }
    else
        rows[#rows + 1] = { text = string.format(tgt.text(K.pass), tgt.productTitle(r), tgt.cropTitle(r),
            tostring(r.fieldId or "?")), tone = "detail" }
    end
    if tgt.finite(r.grainMetres) and r.grainMetres > 0 then
        rows[#rows + 1] = { text = string.format(tgt.text(K.footprint), tgt.number(r.grainMetres, 1)), tone = "detail" }
    end
    if r.doseState ~= "APPLICATION_FAILED" then
        -- a failed write confirms no local N/P/K: no reading is shown as if it were
        local ppmTable = SoilConstants.PPM_DISPLAY or {}
        for _, n in ipairs(tgt.NUTRIENTS) do
            local x = r.nutrients and r.nutrients[n]
            if x ~= nil and not (build and n == "N") then
                local ppm = ppmTable[n] or 1
                local value = tgt.finite(x.after) and x.after or x.reading
                local relKey = SoilHUD.TARGET_REL_COPY[x.relationship] or SoilHUD.TARGET_REL_COPY.UNDETERMINED
                rows[#rows + 1] = { text = string.format(tgt.text(K.nutrient), n,
                    tgt.number(tgt.finite(value) and value * ppm or nil, 1),
                    tgt.number(tgt.finite(x.lower) and x.lower * ppm or nil, 1),
                    tgt.number(tgt.finite(x.upper) and x.upper * ppm or nil, 1),
                    tgt.text(relKey)), tone = "detail" }
            end
        end
        if r.binding ~= nil then
            rows[#rows + 1] = { text = string.format(tgt.text(K.binding), tostring(r.binding)), tone = "detail" }
        end
    end
    rows[#rows + 1] = { text = string.format(tgt.text(K.litres), tgt.litres(r.plannedLitres),
        tgt.litres(r.physicalLitres)), tone = "detail" }
    if tgt.finite(r.agronomicLitres) then
        -- useful litres only where the equivalent is known, never a guessed figure
        rows[#rows + 1] = { text = string.format(tgt.text(K.useful), tgt.litres(r.agronomicLitres)), tone = "detail" }
    end
    return rows
end

--- True when the target view is a live refusal: AUTO is on, the result is current (not the
--- final one after AUTO went off) and names a refusal reason. Priming is not one: it is the
--- first boom line, shown in its own neutral words.
function SoilHUD.isTargetPauseView(view)
    if type(view) ~= "table" or view.final or view.reason == nil then return false end
    local c = SoilHUD.TARGET_REASON_COPY[view.reason]
    return c ~= nil and not c.notRefusal
end

--- One notice on entering a refusal (Iris, 2026-10-02 section 1): once per reason in an
--- AUTO activation (the result's epoch) for this vehicle, never per cycle, through the
--- soil system's helper, which respects showNotifications. A client also hears of an
--- APPLICATION_FAILED here; on the server and host TA:notifyFailure has already said it.
--- A failure is always the final result (TA:fail stops target automatic before storing
--- it), so only a final refusal stays quiet: AUTO is already off.
function SoilHUD:notifyTargetEntry(ss, mem, r, view)
    if type(ss.showNotification) ~= "function" or g_i18n == nil then return end
    local key, body
    if r.doseState == "APPLICATION_FAILED" then
        if g_server ~= nil then return end
        key = "APPLICATION_FAILED"
        body = string.format(tgt.text("sf_target_failed_body"), tonumber(r.fieldId) or 0)
    elseif r.active ~= false and view.reason ~= nil and not SoilHUD.TARGET_REASON_COPY[view.reason].notRefusal then
        key = view.reason
        body = tgt.text(view.line)
        if view.note ~= nil then
            local note = tgt.text(view.note)
            if view.noteArg ~= nil then note = string.format(note, tostring(view.noteArg)) end
            body = string.format(tgt.text(SoilHUD.TARGET_KEYS.notify), body, note)
        end
    else
        return
    end
    if mem.notified[key] then return end
    mem.notified[key] = true
    pcall(function() ss:showNotification(tgt.text("sf_target_failed_title"), body) end)
end

--- Forget what this HUD saw of a deleted vehicle (a later object never inherits it).
function SoilHUD:pruneTargetMemory()
    for vehicle in pairs(self._targetMemory) do
        if type(vehicle) ~= "table" or vehicle.isDeleted == true then self._targetMemory[vehicle] = nil end
    end
end

--- This frame's target block for the sprayer the player sits in, or nil for today's panel.
---@return table|nil view { line, note, tone, rows, ... }
function SoilHUD:buildTargetView(sprayer, ss, rm, rateVehId, profile)
    if self._targetMemory == nil then self._targetMemory = {} end
    self:pruneTargetMemory()
    if sprayer == nil or ss == nil then return nil end
    local mem = self._targetMemory[sprayer]
    if mem == nil then
        mem = { notified = {} }
        self._targetMemory[sprayer] = mem
    end
    local r = type(ss.getApplicationTargetResult) == "function" and ss:getApplicationTargetResult(sprayer) or nil
    local view
    if r ~= nil then
        if mem.epoch ~= r.epoch then mem.epoch, mem.confirmed, mem.notified = r.epoch, nil, {} end
        mem.seen = true
        if SoilHUD.isTargetOutcome(r) then mem.confirmed = r end
        view = SoilHUD.targetViewForResult(r, mem.confirmed)
        self:notifyTargetEntry(ss, mem, r, view)
    else
        local isAuto = rm ~= nil and rm:getAutoMode(rateVehId) == true and self.settings.autoRateControl
        if not isAuto or not SoilHUD.carriesNPK(profile) then return nil end
        -- AUTO does not take a planter or cultivator: the server publishes no result for
        -- one, so a client must not wait for it
        if TargetApplication ~= nil and TargetApplication.isGroundTool(sprayer) then return nil end
        local kind
        if g_server ~= nil then
            if type(ss.isTargetModeForDisplay) ~= "function" or ss:isTargetModeForDisplay(sprayer) ~= true then
                return nil
            end
            kind = "ready"
        else
            -- a client: nothing yet from the server, or the last active result expired
            kind = mem.seen and "expired" or "waiting"
        end
        local c = SoilHUD.TARGET_VIEW_COPY[kind]
        view = { kind = kind, line = c.line, note = c.note, tone = c.tone }
    end
    view.rows = SoilHUD.formatTargetRows(view)
    return view
end


function SoilHUD:drawSprayerRatePanel()
    self.appRateDrawRect = nil
    local sprayer = self:getCurrentSprayer()
    local rm = g_SoilFertilityManager and g_SoilFertilityManager.sprayerRateManager
    if not self.editMode and (sprayer == nil or rm == nil) then return end

    local s          = self.scale
    local steps      = SoilConstants.SPRAYER_RATE.STEPS
    local _sprRoot2  = sprayer and sprayer.rootVehicle or nil
    local _rateVehId2 = sprayer
        and (((_sprRoot2 and _sprRoot2 ~= sprayer) and (_sprRoot2.id or 0)) or sprayer.id)
        or 0
    local currentIdx = (sprayer and rm and rm:getIndex(_rateVehId2))
        or SoilConstants.SPRAYER_RATE.DEFAULT_INDEX
    currentIdx = math.max(1, math.min(#steps, currentIdx or 1))
    local fontMult   = SoilConstants.HUD.FONT_SIZE_MULTIPLIERS[self.settings.hudFontSize or 2]
    local fillType   = sprayer and self:getSprayerFillType(sprayer) or nil
    -- With a sprayer, the readout is the map's own 1.0x rate for its product (#1063 W4).
    -- Edit mode with no sprayer only previews the layout, so it keeps the placeholder.
    local rateConfig
    if sprayer ~= nil then
        rateConfig = self:getRateConfig(fillType, sprayer)
    else
        rateConfig = SoilConstants.SPRAYER_RATE.BASE_RATES.DEFAULT
    end
    local curMult    = steps[currentIdx] or 1.0
    local burnGuaranteed = curMult >= SoilConstants.SPRAYER_RATE.BURN_GUARANTEED_THRESHOLD
    local burnPossible = not burnGuaranteed
        and curMult > SoilConstants.SPRAYER_RATE.BURN_RISK_THRESHOLD

    -- Panel geometry
    local pw      = self:getW()
    local padV    = self:py(5)  * s
    local barH    = self:py(6)  * s
    local scrollH = self:py(22) * s
    local headerH = self:py(16) * s
    local warningH = (burnGuaranteed or burnPossible) and (self:py(16) * s) or 0
    -- SF-73 section 7: the target block sits under the header and grows the panel by the
    -- rows it draws (a height change, never a reposition). Built in update() for this sprayer.
    local tview = self._cachedTargetView
    if tview ~= nil and (sprayer == nil or self._cachedSprayer ~= sprayer) then tview = nil end
    local tRows = tview and tview.rows or nil
    local tLineH = math.max(self:py(12) * s, 0.0105 * fontMult * s)
    local blockH = (tRows ~= nil and #tRows > 0) and (#tRows * tLineH + padV) or 0
    local panelH  = warningH + padV + barH + padV + scrollH + padV + headerH + blockH
    local gap     = self:py(6) * s
    local stackedX = self.panelX
    local stackedY = self.panelY - gap - panelH
    local independent = self.settings and self.settings.independentPanels == true
    local panelX, panelY
    if independent then
        panelX, panelY = self:getFreePos("appRate", stackedX, stackedY)
    else
        panelX, panelY = stackedX, stackedY
    end
    panelX = math.max(0, math.min(1 - pw, panelX))
    panelY = math.max(0, math.min(1 - panelH, panelY))
    if independent then
        local fp = self.freePos and self.freePos.appRate
        if fp then fp.x, fp.y = panelX, panelY end
    end
    local cx      = panelX + pw * 0.5
    local contentY = panelY + warningH
    self.appRateDrawRect = { x = panelX, y = panelY, w = pw, h = panelH }

    -- Base-game HUD-extension chrome, with the former panel retained as the
    -- standalone fallback when MasterHUD is absent.
    local rTheme = SoilConstants.HUD.COLOR_THEMES[self.settings.hudColorTheme or 1]
    local rBgR = 0.05 + rTheme.r * 0.04
    local rBgG = 0.05 + rTheme.g * 0.04
    local rBgB = 0.05 + rTheme.b * 0.04
    local rAlpha = SoilHUD.getPanelOpacity(self.settings)
    local renderer = SoilHUD.getBaseGameRenderer()
    local usedNativePanel = renderer ~= nil and renderer.renderPanel ~= nil
        and renderer:renderPanel(panelX, panelY, pw, panelH, rAlpha)
    if not usedNativePanel then
        self:drawRect(panelX + 0.002*s, panelY - 0.002*s, pw, panelH, SoilHUD.C_SHADOW)
        self:drawRect(panelX, panelY, pw, panelH, {rBgR, rBgG, rBgB, 1}, rAlpha)
        local bw = 0.001
        self:drawRect(panelX,          panelY,              pw, bw, SoilHUD.C_BORDER)
        self:drawRect(panelX,          panelY + panelH - bw, pw, bw, SoilHUD.C_BORDER)
        self:drawRect(panelX,          panelY,              bw, panelH, SoilHUD.C_BORDER)
        self:drawRect(panelX + pw - bw, panelY,             bw, panelH, SoilHUD.C_BORDER)
    end

    if self.editMode then
        local pulse = 0.55 + 0.45 * math.sin((self.animTimer or 0) * 0.004)
        local ebw = 0.0015
        self:drawRect(panelX, panelY, pw, ebw, {1.0, 0.55, 0.10, pulse})
        self:drawRect(panelX, panelY + panelH - ebw, pw, ebw, {1.0, 0.55, 0.10, pulse})
        self:drawRect(panelX, panelY, ebw, panelH, {1.0, 0.55, 0.10, pulse})
        self:drawRect(panelX + pw - ebw, panelY, ebw, panelH, {1.0, 0.55, 0.10, pulse})
    end

    -- Header: "APP. RATE  AUTO: OFF [<key>]" or "APP. RATE  ( AUTO: ON )".
    -- The toggle key is read live from the input binding. SF_TOGGLE_AUTO ships on
    -- Right Shift+Insert; if the action has no binding we show no key hint at all.
    -- isAuto = auto rate mode active on this vehicle AND the setting is enabled
    local isAuto = sprayer ~= nil and rm ~= nil
        and rm:getAutoMode(_rateVehId2) and self.settings.autoRateControl
    -- AUTO is on but this cycle is refused: the sprayer draws nothing (TargetApplication
    -- enforceStart, a refused plan sets usage 0), so the rate reads 0 in the paused colour
    -- instead of the selected step in AUTO green (#1182).
    local autoPaused = isAuto and SoilHUD.isTargetPauseView(tview)
    local autoKey = ""   -- stays empty until a real bound key is found below
    if g_inputDisplayManager ~= nil then
        local ok, helpElement = pcall(function()
            -- Four-argument form per FS25 API: (action1, action2, text, ignoreComboButtons)
            return g_inputDisplayManager:getControllerSymbolOverlays(InputAction.SF_TOGGLE_AUTO, "", "", false)
        end)
        if ok and helpElement ~= nil and helpElement.keys ~= nil and #helpElement.keys > 0 then
            -- keys is an array of display strings, one per key in the combo (e.g. {"Shift","L"})
            -- Join them with "+" to produce "Shift+L"
            local parts = {}
            for _, k in ipairs(helpElement.keys) do
                table.insert(parts, tostring(k))
            end
            autoKey = table.concat(parts, "+")
        end
    end
    -- Separate the mode status from the toggle hint so AUTO is never ambiguous
    local headerText
    if isAuto then
        headerText = g_i18n:getText("sf_sprayer_auto_on")
    elseif autoKey ~= "" then
        headerText = string.format(g_i18n:getText("sf_sprayer_auto_off"), autoKey)
    else
        -- Action is unbound: drop the "[key]" hint instead of showing a fake key
        headerText = string.format(g_i18n:getText("sf_sprayer_auto_off"), "")
        headerText = headerText:gsub("%s*%[%s*%]", ""):gsub("%s+$", "")
    end

    SoilHUD.setTextBold(true)
    SoilHUD.setTextAlignment(RenderText.ALIGN_CENTER)
    SoilHUD.setTextColor(1, 1, 1, 0.90)
    if autoPaused then
        local pc = SoilHUD.TARGET_TONE.paused
        SoilHUD.setTextColor(pc[1], pc[2], pc[3], pc[4])
    elseif isAuto then
        SoilHUD.setTextColor(0.4, 1.0, 0.4, 1.0)
    end
    SoilHUD.drawFitted(cx, panelY + panelH - headerH * 0.5 - self:py(3)*s,
        SoilHUD.getTextSize("secondary", fontMult * s), headerText, pw * 0.94)
    SoilHUD.setTextBold(false)

    -- SF-73 section 7: the target block, one row per line, under the header. A row too
    -- wide for the panel is drawn smaller rather than spilling past its edge.
    if tRows ~= nil then
        local top = panelY + panelH - headerH
        local maxW = pw * 0.94
        SoilHUD.setTextAlignment(RenderText.ALIGN_CENTER)
        for i, row in ipairs(tRows) do
            local size = (row.bold and 0.0085 or 0.0075) * fontMult * s
            local w = getTextWidth(size, row.text)
            if w ~= nil and w > maxW and w > 0 then size = size * maxW / w end
            local col = SoilHUD.TARGET_TONE[row.tone] or SoilHUD.TARGET_TONE.neutral
            SoilHUD.setTextBold(row.bold == true)
            SoilHUD.setTextColor(col[1], col[2], col[3], col[4])
            SoilHUD.drawStyledText(cx, top - i * tLineH + tLineH * 0.22, size, row.text)
        end
        SoilHUD.setTextBold(false)
    end

    -- Rate scroll row base Y
    local scrollY = contentY + padV + barH + padV

    -- Current rate color (burn-aware or auto-aware)
    local curCol
    if autoPaused then
        curCol = SoilHUD.TARGET_TONE.paused
    elseif isAuto then
        curCol = {0.4, 1.0, 0.4, 1.0}
    elseif burnGuaranteed then
        curCol = {1.0, 0.20, 0.20, 1.0}
    elseif burnPossible then
        curCol = {0.95, 0.65, 0.10, 1.0}
    else
        curCol = {1.0, 1.0, 1.0, 1.0}
    end

    -- Current rate (large, centered, bold)
    local curRateStr = self:formatRate(autoPaused and 0 or curMult, rateConfig)
    SoilHUD.setTextBold(true)
    SoilHUD.setTextAlignment(RenderText.ALIGN_CENTER)
    SoilHUD.setTextColor(curCol[1], curCol[2], curCol[3], 1.0)
    SoilHUD.drawStyledText(cx, scrollY + self:py(7)*s, 0.013 * fontMult * s, curRateStr)
    SoilHUD.setTextBold(false)

    -- In Auto-Mode, show what we are targeting below the rate. Under SF-73 target mode the
    -- target block above stands in its place: this line is built from field info and
    -- defaults and cannot stand in for a confirmed footprint result (section 7, :89).
    if isAuto and fillType and tRows == nil then
        local targetText = self:_autoTargetText(fillType)
        if targetText ~= nil then
            SoilHUD.setTextColor(0.7, 0.9, 0.7, 0.8)
            SoilHUD.drawFitted(cx, scrollY - self:py(6)*s, 0.008 * fontMult * s, targetText, pw * 0.94)
        end
    end

    -- Adjacent steps: offsets -2, -1, +1, +2
    -- Positioned symmetrically around center, dimming by distance
    local adjPositions = { [-2] = -0.38, [-1] = -0.21, [1] = 0.21, [2] = 0.38 }
    local adjSizes     = { [-2] = 0.008, [-1] = 0.009, [1] = 0.009, [2] = 0.008 }
    local adjAlphas    = { [-2] = 0.28,  [-1] = 0.50,  [1] = 0.50,  [2] = 0.28  }

    SoilHUD.setTextAlignment(RenderText.ALIGN_CENTER)
    for _, offset in ipairs({-2, -1, 1, 2}) do
        local adjIdx = currentIdx + offset
        if adjIdx >= 1 and adjIdx <= #steps then
            local adjStr = self:formatRateNumber(steps[adjIdx], rateConfig)
            SoilHUD.setTextColor(1.0, 1.0, 1.0, adjAlphas[offset])
            SoilHUD.drawStyledText(cx + pw * adjPositions[offset], scrollY + self:py(7)*s,
                adjSizes[offset] * fontMult * s, adjStr)
        end
    end

    -- Progress bar
    local progress = (currentIdx - 1) / (#steps - 1)
    local barPad   = pw * 0.06
    local barW     = pw - barPad * 2
    local barY     = contentY + padV
    local usedNativeBar = renderer ~= nil and renderer.renderProgressBar ~= nil
        and renderer:renderProgressBar(panelX + barPad, barY, barW, barH, progress, curCol)
    if not usedNativeBar then
        self:drawRect(panelX + barPad, barY, barW, barH, SoilHUD.C_BAR_BG)
        if progress > 0 then
            self:drawRect(panelX + barPad, barY, barW * progress, barH, curCol)
        end
    end

    -- Crop-optimal rate marker (cyan tick on the progress bar)
    -- Only shown when a crop is planted AND the field is below that crop's optimal level
    -- for at least one nutrient covered by the current fill type.
    local cropOptIdx = self:_calcCropTargetRateIdx(fillType)
    if cropOptIdx then
        local optProgress = (cropOptIdx - 1) / (#steps - 1)
        local tickW = 0.0012 * s
        local tickH = barH + 0.006 * s
        local tickX = panelX + barPad + barW * optProgress - tickW * 0.5
        local tickY = barY - 0.003 * s
        self:drawRect(tickX, tickY, tickW, tickH, {0.20, 0.85, 0.85, 1.0})
    end

    -- Burn warning occupies a reserved band inside the panel so a stacked HUD
    -- below cannot cover it and the cached edit rectangle matches what is drawn.
    local warnFontSize = SoilHUD.getTextSize("body", fontMult * s)
    local warnY = panelY + math.max(self:py(1) * s, (warningH - warnFontSize) * 0.5)
    SoilHUD.setTextAlignment(RenderText.ALIGN_CENTER)
    if burnGuaranteed then
        SoilHUD.setTextColor(1.0, 0.15, 0.15, 1.0)
        SoilHUD.drawFitted(cx, warnY, warnFontSize, g_i18n:getText("sf_sprayer_burn_guaranteed"), pw * 0.94)
    elseif burnPossible then
        SoilHUD.setTextColor(0.95, 0.65, 0.10, 1.0)
        SoilHUD.drawFitted(cx, warnY, warnFontSize, g_i18n:getText("sf_sprayer_burn_possible"), pw * 0.94)
    end

    SoilHUD.setTextAlignment(RenderText.ALIGN_LEFT)
    SoilHUD.setTextColor(1, 1, 1, 1)
end

-- ── Sprayer / spreader detection ────────────────────────────────────
-- Recursively walks the attacher-joint implement tree of `vehicle` looking
-- for the first attached object that passes isFertilizerApplicator.
-- Used so that tractor+spreader combos show the rate panel even though the
-- player is seated in the tractor, not the spreader.
-- Safe: wrapped in pcall; returns nil on any API error.
local function findApplicatorImplement(vehicle)
    if not vehicle then return nil end
    local ok, spec = pcall(function() return vehicle.spec_attacherJoints end)
    if not ok or not spec then return nil end
    local ok2, implements = pcall(function() return spec.attachedImplements end)
    if not ok2 or not implements then return nil end
    for _, impl in pairs(implements) do
        local obj = impl.object
        if obj then
            if SoilFertilityManager.isFertilizerApplicator(obj) then
                return obj
            end
            -- Recurse: implements can themselves have implements (e.g. wagon train)
            local found = findApplicatorImplement(obj)
            if found then return found end
        end
    end
    return nil
end

-- Returns the fertilizer applicator the player should adjust rate for:
--   1. The directly driven vehicle (self-propelled sprayer / spreader)
--   2. First attached implement that passes isFertilizerApplicator (tractor+spreader)
-- Returns the current vehicle if it is any fertilizer applicator (liquid sprayer,
-- dry spreader, or planter with fertilizer capability).  Uses isFertilizerApplicator
-- so the rate panel appears for all equipment types, not just spec_sprayer vehicles.
function SoilHUD:getCurrentSprayer()
    local player = g_localPlayer
    if player == nil then return nil end
    if type(player.getIsInVehicle) ~= "function" then return nil end
    if not player:getIsInVehicle() then
        -- State change: was in sprayer, now not
        if self._lastSprayerDetected ~= false then
            self._lastSprayerDetected = false
            SoilLogger.debug("getCurrentSprayer: player NOT in vehicle - rate panel hidden")
        end
        return nil
    end
    local vehicle = player:getCurrentVehicle()
    if not vehicle then return nil end

    local result = nil
    if SoilFertilityManager and SoilFertilityManager.isFertilizerApplicator then
        if SoilFertilityManager.isFertilizerApplicator(vehicle) then
            -- Self-propelled: the driven vehicle is the applicator.
            -- ALSO scan for an attached implement that carries the actual product
            -- (e.g. the Vredo DLC VT7138 where the chassis has spec_sprayer but
            --  the slurry tank + boom is an implement sub-entity). Prefer the
            --  implement when one exists so fill-type resolution reads the correct
            --  physical tank (LIQUIDMANURE, not LIQUIDFERTILIZER, #728).
            local implement = findApplicatorImplement(vehicle)
            result = implement or vehicle
        else
            -- Pulled implement: scan the attacher joint tree
            result = findApplicatorImplement(vehicle)
        end
    elseif vehicle.spec_sprayer then
        -- Fallback: SoilFertilityManager not yet available, accept any sprayer
        result = vehicle
    end

    -- Log only on state change to avoid log spam
    local prevId = self._lastSprayerVehicleId
    local newId  = result and result.id or nil
    if prevId ~= newId then
        self._lastSprayerVehicleId = newId
        self._lastSprayerDetected  = (result ~= nil)
        if result then
            local isImpl = (result ~= vehicle) and "IMPLEMENT" or "DIRECT"
            SoilLogger.debug("getCurrentSprayer: APPLICATOR %s id=%s cfg=%s",
                isImpl, tostring(result.id), tostring(result.configFileName))
        else
            SoilLogger.debug("getCurrentSprayer: no applicator on vehicle cfg=%s - rate panel hidden",
                tostring(vehicle.configFileName))
        end
    end
    return result
end

-- ── Pixel helpers ────────────────────────────────────────
function SoilHUD:px(pixels) return pixels / 1920 end
function SoilHUD:py(pixels) return pixels / 1080 end

-- =========================================================
-- BUILD 17:57 + ATTN 18:02 (hot-reload guide Part 2): force-patch the live
-- instance after a Ctrl+R reload - mission.soilFertilityManager published in src/main.lua; holds .soilHUD.
if g_currentMission ~= nil and g_currentMission.soilFertilityManager ~= nil and g_currentMission.soilFertilityManager.soilHUD ~= nil then
    local inst = g_currentMission.soilFertilityManager.soilHUD
    for k, v in pairs(SoilHUD) do
        if type(v) == "function" then
            inst[k] = v
        end
    end
    -- Fields new in the width wave that a pre-wave live instance lacks.
    if inst.widthMult == nil then inst.widthMult = 1.0 end
    -- A reload can land between mouse-down and mouse-up. Cancel that transient
    -- capture before installing the expanded sub-panel drag state so an old
    -- in-flight drag cannot reach the new arithmetic with constructor-only nils.
    inst.draggingSubKey = nil
    inst.subDragMoved = false
    inst.subDragStartX = inst.subDragStartX or 0
    inst.subDragStartY = inst.subDragStartY or 0
    inst.subDragHadPos = false
    inst.freePos = inst.freePos or {}
    inst.freePos.appRate = inst.freePos.appRate or {}
    -- Delivery proof in log.txt (Wizard 2026-08-21).
    print("[SoilFertilizer] SoilHUD hot-patched onto live instance")
end
