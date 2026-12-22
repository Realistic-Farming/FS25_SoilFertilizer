-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Smart Sensor Panel
-- =========================================================
-- Compact in-vehicle overlay displayed when the player is
-- controlling a sprayer. Shows the three Smart Sensor states
-- (Pest / Disease / Nutrient) and current field readings for
-- the product loaded.  Sensor states are controlled via
-- Admin > Smart Systems in Settings.
--
-- Visual style matches SoilHUD and the rate panel:
--   • Same dark background with color-theme tinting
--   • Same transparency level from settings
--   • Orange pulse border in HUD edit mode
--
-- The panel is hidden when:
--   • Player is not in a sprayer with VWW sections
--   • Smart Sensor is globally disabled (admin toggle)
--   • The SF mod is disabled
--   • A GUI dialog / large map is visible (except in edit mode)
-- =========================================================
-- Author: TisonK
-- =========================================================

---@class SoilSmartSensorPanel
SoilSmartSensorPanel = SoilSmartSensorPanel or {}
local SoilSmartSensorPanel_mt = Class(SoilSmartSensorPanel)

-- Panel geometry at scale 1.0 (normalized screen space, Y=0 bottom)
SoilSmartSensorPanel.ROW_H   = 0.024   -- height per sensor row
SoilSmartSensorPanel.PAD     = 0.006   -- inner padding
SoilSmartSensorPanel.TITLE_H = 0.022   -- title bar height
SoilSmartSensorPanel.GAP     = 0.007   -- gap between this panel and the rate panel above

-- Colors (shared with SoilHUD palette - data indicators only)
SoilSmartSensorPanel.C_BORDER   = {0.20, 0.20, 0.20, 0.40}
SoilSmartSensorPanel.C_SHADOW   = {0.00, 0.00, 0.00, 0.30}
SoilSmartSensorPanel.C_ON       = {0.25, 0.85, 0.25, 1.00}
SoilSmartSensorPanel.C_OFF      = {0.52, 0.52, 0.52, 0.85}
SoilSmartSensorPanel.C_WARN     = {0.90, 0.82, 0.18, 1.00}
SoilSmartSensorPanel.C_LABEL    = {0.72, 0.72, 0.72, 1.00}
SoilSmartSensorPanel.C_VALUE    = {1.00, 1.00, 1.00, 1.00}
SoilSmartSensorPanel.C_DIM      = {0.52, 0.52, 0.52, 0.85}
SoilSmartSensorPanel.C_TITLE_BG = {0.10, 0.10, 0.10, 0.90}
SoilSmartSensorPanel.C_DIVIDER  = {0.25, 0.25, 0.25, 0.45}

function SoilSmartSensorPanel.new(soilSystem, settings)
    local self = setmetatable({}, SoilSmartSensorPanel_mt)
    self.soilSystem          = soilSystem
    self.settings            = settings
    self.fillOverlay         = nil
    self.initialized         = false
    self.collapsed           = false
    self.lastPanelH          = nil   -- actual rendered height; read by panels below for stacking
    self.lastDrawRect        = nil   -- {x,y,w,h} for hit-testing in independent drag mode
    self.collapseButtonRect  = nil   -- {x,y,w,h} for collapse toggle in edit mode
    return self
end

function SoilSmartSensorPanel:initialize()
    if self.initialized then return end
    if createImageOverlay then
        local ov = createImageOverlay("dataS/menu/base/graph_pixel.dds")
        if ov and ov ~= 0 then
            self.fillOverlay = ov
            self.initialized = true
            SoilLogger.info("[SoilSmartSensorPanel] Initialized")
        else
            SoilLogger.warning("[SoilSmartSensorPanel] createImageOverlay returned invalid handle - panel will not render")
        end
    else
        SoilLogger.warning("[SoilSmartSensorPanel] createImageOverlay not available - panel will not render")
    end
end

function SoilSmartSensorPanel:delete()
    if self.fillOverlay and self.fillOverlay ~= 0 then
        delete(self.fillOverlay)
        self.fillOverlay = nil
    end
    self.initialized = false
end

-- ── Internal helpers ─────────────────────────────────────

function SoilSmartSensorPanel:drawRect(x, y, w, h, c, a)
    if not self.fillOverlay or self.fillOverlay == 0 then return end
    setOverlayColor(self.fillOverlay, c[1], c[2], c[3], a or c[4] or 1.0)
    renderOverlay(self.fillOverlay, x, y, w, h)
end

-- Returns the current sprayer vehicle, or nil if not in one.
function SoilSmartSensorPanel:getActiveSprayer()
    local player = g_localPlayer
    if not player then return nil end
    if type(player.getIsInVehicle) ~= "function" then return nil end
    if not player:getIsInVehicle() then return nil end
    local vehicle = player:getCurrentVehicle()
    if not vehicle then return nil end
    if vehicle.spec_sprayer then return vehicle end
    local impl = vehicle.spec_attacherJoints and vehicle.spec_attacherJoints.attachedImplements
    if impl then
        for _, att in ipairs(impl) do
            if att.object and att.object.spec_sprayer then
                return att.object
            end
        end
    end
    return nil
end

-- Returns the field ID and field info for the vehicle's current position.
function SoilSmartSensorPanel:getFieldData(vehicle)
    if not vehicle or not vehicle.rootNode then return nil, nil end
    local ok, x, _, z = pcall(getWorldTranslation, vehicle.rootNode)
    if not ok or not x then return nil, nil end
    local sfm = g_SoilFertilityManager
    if not sfm or not sfm.soilSystem then return nil, nil end

    -- Tier 1: field lookup → farmland.id (field.fieldId is nil in FS25)
    local fieldId = nil
    if g_fieldManager then
        local fok, field = pcall(function() return g_fieldManager:getFieldAtWorldPosition(x, z) end)
        if fok and field and field.farmland then
            fieldId = field.farmland.id
        end
    end
    -- Tier 2: farmland object fallback
    if not fieldId and g_farmlandManager then
        local fok, farmland = pcall(function() return g_farmlandManager:getFarmlandAtWorldPosition(x, z) end)
        if fok and farmland and farmland.id and farmland.id > 0 then
            fieldId = farmland.id
        end
    end
    if not fieldId or fieldId <= 0 then return nil, nil end

    -- Use getFieldInfo so per-cell zone data is included when available
    local info = sfm.soilSystem:getFieldInfo(fieldId, x, z)
    return fieldId, info
end

-- Returns sensor key display string from input binding, or fallback.
local function getActionKey(actionName, fallback)
    if g_inputDisplayManager then
        local ok, el = pcall(function()
            return g_inputDisplayManager:getControllerSymbolOverlays(InputAction[actionName], "", "", false)
        end)
        if ok and el and el.keys and #el.keys > 0 then
            local parts = {}
            for _, k in ipairs(el.keys) do parts[#parts + 1] = tostring(k) end
            return table.concat(parts, "+")
        end
    end
    return fallback
end

-- getFieldInfo exposes nutrient records as {value, exact, status}; older callers
-- may still provide scalars. Keep unavailable distinct from a measured numeric zero.
local function sensorNutrientValue(value)
    if type(value) == "table" then
        local exact = value.exact
        if type(exact) == "number"
           and exact == exact and exact ~= math.huge and exact ~= -math.huge then
            return exact
        end
        value = value.value
    end
    if type(value) ~= "number" then return nil end
    if value ~= value or value == math.huge or value == -math.huge then return nil end
    return value
end

-- ── Main draw ────────────────────────────────────────────

function SoilSmartSensorPanel:draw()
    -- Reset stacking state; drawPanel will set if we actually render
    self.lastPanelH  = 0
    self.lastDrawRect = nil

    if not self.initialized then return end
    if not self.settings or not self.settings.enabled then return end
    if not g_currentMission then return end

    local sfm = g_SoilFertilityManager
    if not sfm or not sfm.sensorManager then return end

    local hud = sfm.soilHUD
    local inEditMode = hud and hud.editMode
    if not inEditMode and sfm.settings
        and sfm.settings.smartSensorEnabled == false then return end

    -- SF custom settings panel open → hide system panels
    if sfm.settingsPanel and sfm.settingsPanel.isVisible then return end

    -- Cab tool readouts follow the base-game HUD only. Suite hide-all and the
    -- Soil monitor toggle must not hide a working tool panel. Vanilla HUD-hide does.
    if not inEditMode and g_currentMission.hud
        and type(g_currentMission.hud.getIsVisible) == "function"
        and not g_currentMission.hud:getIsVisible() then return end

    if not inEditMode then
        if g_gui and (g_gui:getIsGuiVisible() or g_gui:getIsDialogVisible()) then return end
        if g_currentMission.hud and g_currentMission.hud.ingameMap then
            if g_currentMission.hud.ingameMap.state == IngameMap.STATE_LARGE_MAP then return end
        end
    end

    local sprayer = self:getActiveSprayer()

    -- The suite editor always exposes a placement frame, even without a matching
    -- applicator. Moving it opts into the existing independent-panels setting.
    if inEditMode then
        self:drawPanel(sprayer, sfm)
        return
    end

    if not sprayer then return end
    local vww = sprayer.spec_variableWorkWidth
    if not vww or not vww.sections or #vww.sections == 0 then return end

    self:drawPanel(sprayer, sfm)
end

function SoilSmartSensorPanel:drawPanel(sprayer, sfm)
    local hud = sfm.soilHUD
    if not hud then return end
    local indMode = sfm.settings and sfm.settings.independentPanels == true

    -- Apply saved collapsed state on first draw (loaded from hud.xml)
    if hud.savedCollapsed and hud.savedCollapsed.smartSensor ~= nil then
        self.collapsed = hud.savedCollapsed.smartSensor
        hud.savedCollapsed.smartSensor = nil
    end

    local s  = hud.scale or 1.0
    local pw = hud.getW and hud:getW()
        or (SoilHUD and (SoilHUD.BASE_W * s) or (0.190 * s))

    -- Compute stacked position (used as freePos default on first enable)
    local padV    = (5  / 1080) * s
    local barH    = (6  / 1080) * s
    local scrollH = (22 / 1080) * s
    local headerH = (16 / 1080) * s
    local ratePanelH = padV + barH + padV + scrollH + padV + headerH
    local gap     = (6  / 1080) * s

    local numRows      = 3
    local rowH         = SoilSmartSensorPanel.ROW_H   * s
    local pad          = SoilSmartSensorPanel.PAD     * s
    local titleH       = SoilSmartSensorPanel.TITLE_H * s
    local fullPanelH   = titleH + pad + numRows * rowH + pad

    -- Effective panel height (title bar only when collapsed)
    local collapsed = self.collapsed
    local panelH    = collapsed and titleH or fullPanelH

    local stackedX = hud.panelX
    -- Stack below variableRatePanel if it drew this frame, else below the sprayer rate bar
    local vrPanel = sfm and sfm.variableRatePanel
    local baseY
    if vrPanel and vrPanel.lastDrawRect then
        baseY = vrPanel.lastDrawRect.y
    else
        baseY = hud.appRateDrawRect and hud.appRateDrawRect.y
            or (hud.panelY - gap - ratePanelH)
    end
    local stackedY = baseY - SoilSmartSensorPanel.GAP * s - panelH

    -- Free position when independent mode is on
    local panelX, panelY
    if indMode then
        panelX, panelY = hud:getFreePos("smartSensor", stackedX, stackedY)
    else
        panelX, panelY = stackedX, stackedY
    end
    panelX = math.max(0, math.min(1 - pw, panelX))
    panelY = math.max(0, math.min(1 - panelH, panelY))
    if indMode and hud.freePos and hud.freePos.smartSensor then
        hud.freePos.smartSensor.x, hud.freePos.smartSensor.y = panelX, panelY
    end

    -- Store for stacking / hit-testing (read by panels below)
    self.lastPanelH  = panelH
    self.lastDrawRect = { x = panelX, y = panelY, w = pw, h = panelH }

    -- Colors
    local rTheme = SoilConstants.HUD and SoilConstants.HUD.COLOR_THEMES
        and SoilConstants.HUD.COLOR_THEMES[self.settings.hudColorTheme or 1]
        or { r = 0.4, g = 1.0, b = 0.4 }
    local bgR = 0.05 + rTheme.r * 0.04
    local bgG = 0.05 + rTheme.g * 0.04
    local bgB = 0.05 + rTheme.b * 0.04
    local alpha = SoilConstants.HUD and SoilConstants.HUD.TRANSPARENCY_LEVELS
        and SoilConstants.HUD.TRANSPARENCY_LEVELS[self.settings.hudTransparency or 3] or 0.70

    local renderer = SoilHUD and SoilHUD.getBaseGameRenderer and SoilHUD.getBaseGameRenderer() or nil
    local usedNativePanel = renderer ~= nil and renderer.renderPanel ~= nil
        and renderer:renderPanel(panelX, panelY, pw, panelH, alpha)
    if not usedNativePanel then
        self:drawRect(panelX + 0.002*s, panelY - 0.002*s, pw, panelH, SoilSmartSensorPanel.C_SHADOW)
        self:drawRect(panelX, panelY, pw, panelH, {bgR, bgG, bgB, 1}, alpha)
        self:drawRect(panelX, panelY + panelH - titleH, pw, titleH, SoilSmartSensorPanel.C_TITLE_BG)

        local bw = 0.001
        self:drawRect(panelX,          panelY,               pw, bw, SoilSmartSensorPanel.C_BORDER)
        self:drawRect(panelX,          panelY + panelH - bw,  pw, bw, SoilSmartSensorPanel.C_BORDER)
        self:drawRect(panelX,          panelY,               bw, panelH, SoilSmartSensorPanel.C_BORDER)
        self:drawRect(panelX + pw - bw, panelY,              bw, panelH, SoilSmartSensorPanel.C_BORDER)
    end

    if hud.editMode then
        local pulse = 0.55 + 0.45 * math.sin((hud.animTimer or 0) * 0.004)
        local ebw = 0.0015
        self:drawRect(panelX,            panelY,                pw, ebw, {1.0, 0.55, 0.10, pulse})
        self:drawRect(panelX,            panelY + panelH - ebw,  pw, ebw, {1.0, 0.55, 0.10, pulse})
        self:drawRect(panelX,            panelY,                ebw, panelH, {1.0, 0.55, 0.10, pulse})
        self:drawRect(panelX + pw - ebw, panelY,                ebw, panelH, {1.0, 0.55, 0.10, pulse})
    end

    -- Title text (shifted left in edit mode to leave room for collapse button)
    local titleFs  = 0.009 * s
    local titleCX  = hud.editMode and (panelX + pw * 0.42) or (panelX + pw * 0.5)
    local titleBarY = panelY + panelH - titleH * 0.5 - titleFs * 0.3
    setTextBold(true)
    setTextAlignment(RenderText.ALIGN_CENTER)
    setTextColor(1, 1, 1, 0.90)
    renderText(titleCX, titleBarY, titleFs, g_i18n:getText("sf_sensor_panel_title"))
    setTextBold(false)

    -- Collapse / expand button (edit mode only)
    self.collapseButtonRect = nil
    if hud.editMode then
        local cbSz = titleH * 0.72
        local cbX  = panelX + pw - cbSz - 0.003*s
        local cbY  = panelY + panelH - titleH + (titleH - cbSz) * 0.5
        self:drawRect(cbX, cbY, cbSz, cbSz, {0.18, 0.28, 0.38, 0.85})
        setTextBold(true)
        setTextAlignment(RenderText.ALIGN_CENTER)
        setTextColor(1, 1, 1, 0.90)
        renderText(cbX + cbSz * 0.5, cbY + cbSz * 0.18, titleFs, collapsed and "+" or "-")
        setTextBold(false)
        self.collapseButtonRect = { x = cbX, y = cbY, w = cbSz, h = cbSz }
    end

    -- When collapsed, skip body content
    if collapsed then
        setTextColor(1, 1, 1, 1)
        setTextAlignment(RenderText.ALIGN_LEFT)
        return
    end

    -- No sprayer: frame drawn for hit-testing only (edit+independent mode without vehicle)
    if not sprayer then
        setTextColor(1, 1, 1, 1)
        setTextAlignment(RenderText.ALIGN_LEFT)
        return
    end

    local cx = panelX + pw * 0.5

    -- Field data for status readout
    local _, fd = self:getFieldData(sprayer)

    -- The THREE SMART SENSOR switch states, per vehicle, read from the manager that
    -- owns them and that HookManager:installSectionControlHook gates the nozzle shutoff on.
    --
    -- This panel used to read sfSpec.seeSprayPest / .seeSprayDisease / .seeSprayWeed,
    -- which is See and Spray PURCHASE state from the SFNozzleEffects spec, and its third
    -- row was weed. That displayed a different triple from a different system than the
    -- one deciding whether a nozzle shuts. See and Spray keeps its own machinery and its
    -- operation is unchanged; it is simply no longer shown here as a sensor switch.
    local sensorMgr = g_SoilFertilityManager and g_SoilFertilityManager.sensorManager
    local vehId     = sprayer.id
    local pestOn    = sensorMgr ~= nil and sensorMgr:isPestEnabled(vehId)     or false
    local diseaseOn = sensorMgr ~= nil and sensorMgr:isDiseaseEnabled(vehId)  or false
    local nutrOn    = sensorMgr ~= nil and sensorMgr:isNutrientEnabled(vehId) or false

    -- ELIGIBILITY. Gate 3 of that hook returns unless the implement has
    -- variable-work-width sections, so without them no sensor can ever switch a nozzle.
    -- The switch states above stay truthful, because the switch really is on or off; what
    -- changes is that the value column says the sensor cannot act instead of printing a
    -- reading that implies it will.
    local vww       = sprayer.spec_variableWorkWidth
    local canAct    = vww ~= nil and vww.sections ~= nil and #vww.sections > 0

    -- The three product-specific section gates read different carrier nutrients. The
    -- panel's single nutrient summary therefore shows and labels the lowest N/P/K value;
    -- it is a compact field summary, not a claim about the active fill's decision.
    local pestVal, diseaseVal, nutrVal = "", "", ""
    if fd then
        local pest = fd.pestPressure    or 0
        local dis  = fd.diseasePressure or 0
        pestVal    = pest > 0 and string.format("%.0f%%", pest) or ""
        diseaseVal = dis  > 0 and string.format("%.0f%%", dis)  or ""
        local n = sensorNutrientValue(fd.nitrogen)
        local p = sensorNutrientValue(fd.phosphorus)
        local k = sensorNutrientValue(fd.potassium)
        if n ~= nil and p ~= nil and k ~= nil then
            local lowest = math.min(n, p, k)
            nutrVal = string.format(g_i18n:getText("sf_sensor_lowest_npk"), lowest)
        end
    end

    -- One implement-wide truth replaces every reading when the sensors cannot act at all.
    if not canAct then
        local note = SoilL10n ~= nil
            and SoilL10n.tr("sf_sensor_no_sections", "No section control")
            or "No section control"
        pestVal, diseaseVal, nutrVal = note, note, note
    end

    local rows = {
        { label = g_i18n:getText("sf_sensor_pest"),     on = pestOn,    val = pestVal    },
        { label = g_i18n:getText("sf_sensor_disease"),  on = diseaseOn, val = diseaseVal },
        { label = g_i18n:getText("sf_sensor_nutrient"), on = nutrOn,    val = nutrVal    },
    }

    local fs     = 0.0075 * s
    local fsDim  = 0.0065 * s
    local tx     = panelX + pad
    local valX   = panelX + pw - pad
    local rowY   = panelY + pad

    setTextAlignment(RenderText.ALIGN_LEFT)

    for i = #rows, 1, -1 do
        local row  = rows[i]
        local midY = rowY + (i - 1) * rowH + rowH * 0.5

        -- Divider between rows
        if i < #rows then
            local dividerH = SoilHUD and SoilHUD.getSeparatorHeight
                and SoilHUD.getSeparatorHeight() or (g_pixelSizeY or (1 / 1080))
            self:drawRect(tx, rowY + i * rowH - dividerH * 0.5, pw - pad*2, dividerH,
                SoilSmartSensorPanel.C_DIVIDER)
        end

        -- Status dot
        local dotC = row.on and SoilSmartSensorPanel.C_ON or SoilSmartSensorPanel.C_OFF
        self:drawRect(tx, midY - 0.004*s, 0.007*s, 0.007*s, dotC)

        -- Label
        local labelC = row.on and SoilSmartSensorPanel.C_VALUE or SoilSmartSensorPanel.C_DIM
        setTextColor(labelC[1], labelC[2], labelC[3], labelC[4] or 1.0)
        renderText(tx + 0.010*s, midY - fs * 0.45, fs, row.label)

        -- Pressure readout (always shown when > 0)
        if row.val ~= "" then
            setTextColor(SoilSmartSensorPanel.C_LABEL[1], SoilSmartSensorPanel.C_LABEL[2],
                SoilSmartSensorPanel.C_LABEL[3], 1.0)
            renderText(tx + 0.010*s, midY - fsDim * 0.45 - fsDim * 1.1, fsDim, row.val)
        end
    end

    setTextColor(1, 1, 1, 1)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextBold(false)
end

-- Hot-reload: preserve the class table and patch the already-constructed panel.
local sfm = g_SoilFertilityManager
if sfm == nil and g_currentMission ~= nil then sfm = g_currentMission.soilFertilityManager end
if sfm ~= nil and sfm.smartSensorPanel ~= nil then
    for k, v in pairs(SoilSmartSensorPanel) do
        if type(v) == "function" then sfm.smartSensorPanel[k] = v end
    end
end
