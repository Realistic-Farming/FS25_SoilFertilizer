-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Sprayer Info Panel
-- =========================================================
-- Renders a compact overlay showing soil nutrient levels for
-- the nutrients the loaded fertilizer covers, whenever the
-- player is driving a sprayer.
--
-- Position: free-floating, draggable via Shift+H edit mode.
-- Default: left side of screen below the typical F1 area.
-- Saved to sprayerPanel.xml (same dir as hud.xml).
--
-- Rendering: FSBaseMission.draw (always fires, not tied to F1).
-- F1 geometry cached from InputHelpDisplay.draw for auto-anchor.
-- =========================================================
-- Author: TisonK
-- =========================================================

---@class SoilSprayerInfoPanel
SoilSprayerInfoPanel = SoilSprayerInfoPanel or {}
local SoilSprayerInfoPanel_mt = Class(SoilSprayerInfoPanel)

local function drawSoilText(x, y, size, text)
    if SoilHUD ~= nil and type(SoilHUD.drawStyledText) == "function" then
        return SoilHUD.drawStyledText(x, y, size, text)
    end
    return renderText(x, y, size, text)
end
local function setSoilTextColor(r, g, b, a)
    if SoilHUD ~= nil and type(SoilHUD.setTextColor) == "function" then
        return SoilHUD.setTextColor(r, g, b, a)
    end
    return setTextColor(r, g, b, a)
end
local function setSoilTextAlignment(alignment)
    if SoilHUD ~= nil and type(SoilHUD.setTextAlignment) == "function" then
        return SoilHUD.setTextAlignment(alignment)
    end
    return setTextAlignment(alignment)
end
local function setSoilTextBold(enabled)
    if SoilHUD ~= nil and type(SoilHUD.setTextBold) == "function" then
        return SoilHUD.setTextBold(enabled)
    end
    return setTextBold(enabled)
end
local function soilTextSize(role, scale)
    if SoilHUD ~= nil and type(SoilHUD.getTextSize) == "function" then
        return SoilHUD.getTextSize(role, scale)
    end
    local defaults = { title = 0.014, body = 0.012, secondary = 0.010 }
    return defaults[role] * (scale or 1)
end

-- ── Layout constants ──────────────────────────────────────
SoilSprayerInfoPanel.GAP      = SoilHUDStyleRenderer ~= nil and SoilHUDStyleRenderer.STYLE.gap or 0.006
SoilSprayerInfoPanel.PAD      = SoilHUDStyleRenderer ~= nil and SoilHUDStyleRenderer.STYLE.padding or 0.005
SoilSprayerInfoPanel.TITLE_H  = 0.022
SoilSprayerInfoPanel.ROW_H    = 0.022
-- Six pixels at 1080p, matching the base fill/work-width bars.
SoilSprayerInfoPanel.BAR_H    = 0.005556
SoilSprayerInfoPanel.FLAG_W   = 0.0018
SoilSprayerInfoPanel.FLAG_CAP = 0.0030
SoilSprayerInfoPanel.STAT_H   = 0.036

-- Default position / scale: the suite layout Wizard arranged in-game (2026-08-22).
SoilSprayerInfoPanel.DEFAULT_X     = 0.300
SoilSprayerInfoPanel.DEFAULT_Y     = 0.122482
SoilSprayerInfoPanel.DEFAULT_SCALE = 1.290716

-- ── Colors ───────────────────────────────────────────────
SoilSprayerInfoPanel.C_BG       = {0.05, 0.05, 0.05, 0.82}
SoilSprayerInfoPanel.C_TITLE_BG = {0.10, 0.10, 0.10, 0.90}
SoilSprayerInfoPanel.C_BORDER   = {0.20, 0.20, 0.20, 0.40}
SoilSprayerInfoPanel.C_BAR_BG   = {0.18, 0.18, 0.18, 0.90}
SoilSprayerInfoPanel.C_GOOD     = {0.25, 0.85, 0.25, 1.00}
SoilSprayerInfoPanel.C_FAIR     = {0.90, 0.82, 0.18, 1.00}
SoilSprayerInfoPanel.C_POOR     = {0.88, 0.25, 0.25, 1.00}
SoilSprayerInfoPanel.C_LABEL    = {0.72, 0.72, 0.72, 1.00}
SoilSprayerInfoPanel.C_VALUE    = {1.00, 1.00, 1.00, 1.00}
SoilSprayerInfoPanel.C_DIM      = {0.52, 0.52, 0.52, 0.85}
SoilSprayerInfoPanel.C_FLAG     = {1.00, 1.00, 0.70, 0.92}
SoilSprayerInfoPanel.C_EDIT_HDL = {0.20, 0.60, 1.00, 0.85}

-- ── Nutrient row definitions ──────────────────────────────
local NUTRIENT_ROWS = {
    { profileKey = "N",  fieldKey = "nitrogen",      maxVal = 100, label = "N"  },
    { profileKey = "P",  fieldKey = "phosphorus",    maxVal = 100, label = "P"  },
    { profileKey = "K",  fieldKey = "potassium",     maxVal = 100, label = "K"  },
    { profileKey = "OM", fieldKey = "organicMatter", maxVal = 10,  label = "OM" },
    { profileKey = "pH", fieldKey = "pH",            maxVal = 14,  label = "pH" },
}

-- ── Constructor ───────────────────────────────────────────

function SoilSprayerInfoPanel.new(soilSystem, settings)
    local self = setmetatable({}, SoilSprayerInfoPanel_mt)
    self.soilSystem  = soilSystem
    self.settings    = settings
    self.fillOverlay = nil
    self.initialized = false

    -- Position state: nil = use default auto-anchor, non-nil = custom (saved) position
    -- panelX/panelY = bottom-left corner (matches renderOverlay convention)
    self.panelX = nil
    self.panelY = nil

    -- Edit mode / drag / resize state
    self.editMode         = false
    self.dragging         = false
    self.dragOffsetX      = 0
    self.dragOffsetY      = 0
    self.resizing         = false
    self.resizeStartX     = 0
    self.resizeStartY     = 0
    self.resizeStartScale = 1.0
    self.userScale        = SoilSprayerInfoPanel.DEFAULT_SCALE
    self.movedInEditMode  = false
    self._animTimer       = 0

    -- Last rendered rect (for hit testing in edit mode)
    self._lastPanelX = SoilSprayerInfoPanel.DEFAULT_X
    self._lastPanelY = SoilSprayerInfoPanel.DEFAULT_Y
    self._lastPanelW = 0.190
    self._lastPanelH = 0.100

    -- Cached F1 geometry (populated by cacheF1Geometry from InputHelpDisplay.draw hook)
    self._f1Cache = nil

    -- Field detection cache (populated by update, throttled)
    self._detectTimer   = 0
    self._fieldId       = nil
    self._fieldInfo     = nil
    -- Smoothed display values: interpolated toward _fieldInfo every frame (~400ms time constant)
    self._smoothValues  = {}

    -- Per-frame draw cache (set by update, consumed by draw to avoid per-frame API calls)
    self._cachedSprayer = nil

    return self
end

function SoilSprayerInfoPanel:initialize()
    if self.initialized then return end
    if createImageOverlay then
        local ov = createImageOverlay("dataS/menu/base/graph_pixel.dds")
        if ov and ov ~= 0 then
            self.fillOverlay = ov
            self.initialized = true
            self:loadLayout()
            SoilLogger.info("[SoilSprayerInfoPanel] Initialized")
        else
            SoilLogger.warning("[SoilSprayerInfoPanel] createImageOverlay failed - panel will not render")
        end
    end
end

function SoilSprayerInfoPanel:delete()
    if self.editMode then self:exitEditMode() end
    if self.fillOverlay and self.fillOverlay ~= 0 then
        delete(self.fillOverlay)
        self.fillOverlay = nil
    end
    self.initialized = false
end

-- ── Edit mode ─────────────────────────────────────────────

function SoilSprayerInfoPanel:enterEditMode()
    self.editMode        = true
    self.dragging        = false
    self.movedInEditMode = false
end

function SoilSprayerInfoPanel:exitEditMode()
    self.editMode = false
    self.dragging = false
    self.resizing = false
    if self.movedInEditMode then
        self.movedInEditMode = false
        self:saveLayout()
    end
end

-- ── Layout persistence ────────────────────────────────────

function SoilSprayerInfoPanel:getLayoutPath()
    local base = SettingsManager and SettingsManager.getModProfileDir and SettingsManager.getModProfileDir()
    if base then return base .. "/HUD/sprayerPanel.xml" end
    if g_currentMission and g_currentMission.missionInfo and g_currentMission.missionInfo.savegameDirectory then
        return g_currentMission.missionInfo.savegameDirectory .. "/FS25_SoilFertilizer_sprayerPanel.xml"
    end
end

function SoilSprayerInfoPanel:saveLayout()
    local path = self:getLayoutPath()
    if not path then return end
    local xml = XMLFile.create("sf_sprayerPanel", path, "sprayerPanelLayout")
    if xml then
        xml:setFloat("sprayerPanelLayout.panelX", self.panelX or SoilSprayerInfoPanel.DEFAULT_X)
        xml:setFloat("sprayerPanelLayout.panelY", self.panelY or SoilSprayerInfoPanel.DEFAULT_Y)
        xml:setFloat("sprayerPanelLayout.scale",  self.userScale or 1.0)
        xml:save()
        xml:delete()
        SoilLogger.debug("[SoilSprayerInfoPanel] Layout saved: (%.3f, %.3f)", self.panelX or 0, self.panelY or 0)
    end
end

function SoilSprayerInfoPanel:loadLayout()
    local path = self:getLayoutPath()
    if not path or not fileExists(path) then return end
    local xml = XMLFile.load("sf_sprayerPanel", path)
    if xml then
        local x = xml:getFloat("sprayerPanelLayout.panelX", nil)
        local y = xml:getFloat("sprayerPanelLayout.panelY", nil)
        if x ~= nil and y ~= nil then
            self.panelX = x
            self.panelY = y
            SoilLogger.info("[SoilSprayerInfoPanel] Layout loaded: (%.3f, %.3f)", x, y)
        end
        self.userScale = xml:getFloat("sprayerPanelLayout.scale", SoilSprayerInfoPanel.DEFAULT_SCALE)
        xml:delete()
    end
end

-- ── Mouse event handler ───────────────────────────────────

function SoilSprayerInfoPanel:onMouseEvent(posX, posY, isDown, isUp, button, eventUsed)
    if not self.editMode then return false end

    -- Only claim a fresh click when it is still available. Move/up events for
    -- an already captured drag continue below even if another listener marks
    -- the shared event used.
    if isDown and button == Input.MOUSE_BUTTON_LEFT and eventUsed then
        return false
    end

    local px = self._lastPanelX
    local py = self._lastPanelY
    local pw = self._lastPanelW
    local ph = self._lastPanelH
    local hs = 0.015 * (self.userScale or 1.0)

    -- LMB up: release drag or resize
    if isUp and button == Input.MOUSE_BUTTON_LEFT then
        if self.dragging or self.resizing then
            self.dragging = false
            self.resizing = false
            return true
        end
        return false
    end

    -- Mouse move: update position while dragging
    if self.dragging then
        self.panelX = math.max(0, math.min(1 - pw, posX - self.dragOffsetX))
        self.panelY = math.max(0, math.min(1 - ph, posY - self.dragOffsetY))
        return true
    end

    -- Mouse move: update scale while resizing (distance-from-center approach)
    if self.resizing then
        local cx = px + pw * 0.5
        local cy = py + ph * 0.5
        local startDist = math.sqrt((self.resizeStartX - cx)^2 + (self.resizeStartY - cy)^2)
        local currDist  = math.sqrt((posX - cx)^2 + (posY - cy)^2)
        local delta = (currDist - startDist) * 2.5
        local oldScale = self.userScale or 1.0
        local newScale = math.max(0.5, math.min(2.5, self.resizeStartScale + delta))
        local ratio = oldScale > 0 and newScale / oldScale or 1
        self.userScale = newScale
        self.panelX = math.max(0, math.min(1 - pw * ratio, self.panelX or px))
        self.panelY = math.max(0, math.min(1 - ph * ratio, self.panelY or py))
        return true
    end

    -- LMB down: resize corner (bottom-right) takes priority over drag
    if isDown and button == Input.MOUSE_BUTTON_LEFT then
        -- Harvester renders after this panel and is visually above it. Yield an
        -- overlapping click so the later handler gets the topmost panel.
        local sfm = g_SoilFertilityManager
        local harvester = sfm and sfm.harvesterPanel
        local hx = harvester and harvester._lastPanelX
        local hy = harvester and harvester._lastPanelY
        local hw = harvester and harvester._lastPanelW
        local hh = harvester and harvester._lastPanelH
        if harvester and harvester.editMode
            and type(hx) == "number" and type(hy) == "number"
            and type(hw) == "number" and type(hh) == "number"
            and posX >= hx and posX <= hx + hw
            and posY >= hy and posY <= hy + hh then
            return false
        end

        if posX >= (px + pw - hs) and posX <= (px + pw) and
           posY >= py and posY <= (py + hs) then
            -- Freeze an auto-anchored panel at the exact preview position before
            -- resizing so the saved layout cannot jump back to DEFAULT_X/Y.
            self.panelX            = px
            self.panelY            = py
            self.resizing         = true
            self.dragging         = false
            self.resizeStartX     = posX
            self.resizeStartY     = posY
            self.resizeStartScale = self.userScale or 1.0
            self.movedInEditMode  = true
            return true
        end
        if posX >= px and posX <= px + pw and posY >= py and posY <= py + ph then
            self.panelX         = px
            self.panelY         = py
            self.dragging        = true
            self.dragOffsetX     = posX - px
            self.dragOffsetY     = posY - py
            self.movedInEditMode = true
            return true
        end
        return false
    end

    return false
end

-- ── F1 geometry cache (called from InputHelpDisplay.draw hook) ────

function SoilSprayerInfoPanel:cacheF1Geometry(displaySelf)
    if not displaySelf then return end
    self._f1Cache = {
        x        = (type(displaySelf.x) == "number") and displaySelf.x or 0.015625,
        y        = (type(displaySelf.y) == "number") and displaySelf.y or 0.9722,
        lineBgW  = (displaySelf.lineBg and displaySelf.lineBg.width)  or 0.190,
        lineBgH  = (displaySelf.lineBg and displaySelf.lineBg.height) or 0.023148,
        comboBgH = (displaySelf.comboBg and type(displaySelf.comboBg.height) == "number"
                    and displaySelf.comboBg.height > 0)
                   and displaySelf.comboBg.height or 0.023148,
    }
end

-- ── Sprayer helpers ───────────────────────────────────────

function SoilSprayerInfoPanel:getActiveSprayer()
    -- Reuse SoilHUD's recursive applicator resolver so this panel follows the
    -- same equipment set as the application-rate HUD: self-propelled sprayers,
    -- dry spreaders, slurry/manure applicators, lime tools, fertilising seeders
    -- and cultivators, including implements nested behind another attachment.
    local sfm = g_SoilFertilityManager
    local hud = sfm and sfm.soilHUD
    if hud and type(hud.getCurrentSprayer) == "function" then
        local applicator = hud:getCurrentSprayer()
        if applicator then return applicator end
    end

    -- Startup/fallback path retained for the short window before SoilHUD exists.
    local player = g_localPlayer
    if not player or type(player.getIsInVehicle) ~= "function" then return nil end
    if not player:getIsInVehicle() then return nil end
    local vehicle = player:getCurrentVehicle()
    if not vehicle then return nil end
    if vehicle.spec_sprayer then return vehicle end
    local impl = vehicle.spec_attacherJoints and vehicle.spec_attacherJoints.attachedImplements
    if impl then
        for _, att in ipairs(impl) do
            if att.object and att.object.spec_sprayer then return att.object end
        end
    end
    return nil
end

function SoilSprayerInfoPanel:getSprayerFillType(sprayer)
    if not sprayer then return nil end

    -- Keep fill-type resolution identical to the application-rate HUD. That
    -- broader path understands custom slurry/manure/lime specifications as well
    -- as ordinary spec_sprayer tools and nested implement tanks.
    local sfm = g_SoilFertilityManager
        or (g_currentMission and g_currentMission.soilFertilityManager or nil)
    local hud = sfm and sfm.soilHUD
    if hud and type(hud.getSprayerFillType) == "function" then
        local fillType = hud:getSprayerFillType(sprayer)
        if fillType then return fillType end
    end

    local fillTypeIndex
    local spec = sprayer.spec_sprayer
    if spec and spec.workAreaParameters then
        local ft = spec.workAreaParameters.sprayFillType
        if ft and ft > 0 then fillTypeIndex = ft end
    end
    -- Issue #708: physical tank contents win over wap.sprayFillType (AI/CP can set the
    -- wrong one after a headland restart); falls back to wap when the tank is empty.
    fillTypeIndex = SoilUtils.resolveSprayerFillTypeIndex(sprayer, fillTypeIndex)
    if not fillTypeIndex then
        local ok, units = pcall(function() return sprayer:getFillUnits() end)
        if ok and units then
            for i = 1, #units do
                local ft = sprayer:getFillUnitFillType(i)
                if ft and ft > 0 and ft ~= FillType.UNKNOWN then
                    fillTypeIndex = ft
                    break
                end
            end
        end
    end
    if not fillTypeIndex then return nil end
    return g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
end

-- ── Field detection (throttled, called from update) ───────

function SoilSprayerInfoPanel:update(dt)
    self._animTimer   = self._animTimer + dt
    self._detectTimer = self._detectTimer - dt * 0.001

    -- Smooth nutrient display values toward field data every frame (~400ms time constant).
    -- This eases field-boundary transitions instead of snapping, matching PF's UsageBuffer approach.
    local sv    = self._smoothValues
    local info  = self._fieldInfo
    local alpha = 1.0 - math.exp(-dt * 0.0025)
    for _, nd in ipairs(NUTRIENT_ROWS) do
        if info then
            local raw = info[nd.fieldKey]
            if nd.profileKey == "pH" and type(raw) ~= "number" then
                -- [RSF-F219] No current pH at this sample: the smoothed slot is
                -- cleared, never written to 0 or eased toward 0, so a previous
                -- local value cannot survive as a current measurement. A later
                -- real sample snaps in from the actual pH.
                sv[nd.fieldKey] = nil
            else
                -- [#1196] ease toward the unrounded value: the colour and flag compare it
                -- with the field's need level, which is not a whole number
                local tgt = (type(raw) == "table") and (raw.exact or raw.value or 0) or (raw or 0)
                local cur = sv[nd.fieldKey]
                sv[nd.fieldKey] = (cur == nil) and tgt or (cur + (tgt - cur) * alpha)
            end
        else
            sv[nd.fieldKey] = nil
        end
    end

    if self._detectTimer > 0 then return end
    self._detectTimer = 0.5

    local sprayer = self:getActiveSprayer()
    self._cachedSprayer = sprayer
    if not sprayer then
        self._fieldId   = nil
        self._fieldInfo = nil
        return
    end

    local x, z
    local vehicle = g_localPlayer and
                    type(g_localPlayer.getIsInVehicle) == "function" and
                    g_localPlayer:getIsInVehicle() and
                    g_localPlayer:getCurrentVehicle()
    local posNode = (vehicle and vehicle.rootNode) or sprayer.rootNode
    if posNode then
        local ok, px, _, pz = pcall(getWorldTranslation, posNode)
        if ok then x, z = px, pz end
    end
    if not x then
        self._fieldId   = nil
        self._fieldInfo = nil
        return
    end

    local fieldId = nil
    if g_farmlandManager then
        local ok, farmland = pcall(function()
            return g_farmlandManager:getFarmlandAtWorldPosition(x, z)
        end)
        if ok and farmland and farmland.id and farmland.id > 0 then
            fieldId = farmland.id
        end
    end

    self._fieldId = fieldId
    if fieldId and self.soilSystem then
        self._fieldInfo = self.soilSystem:getFieldInfo(fieldId, x, z)
    else
        self._fieldInfo = nil
    end
end

-- ── Draw helpers ──────────────────────────────────────────

function SoilSprayerInfoPanel:drawRect(x, y, w, h, c, a)
    if not self.fillOverlay or self.fillOverlay == 0 then return end
    setOverlayColor(self.fillOverlay, c[1], c[2], c[3], a or c[4] or 1.0)
    renderOverlay(self.fillOverlay, x, y, w, h)
end

-- [#1196] `levels`: getFieldInfo.needLevels of the field under the boom. N, P and K are
-- Good at or above the need level (the standing crop's yield threshold) when it is
-- known, and the flag stands at it; else the fixed fair level.
local function statusColor(profileKey, value, levels)
    local P = SoilSprayerInfoPanel
    if profileKey == "pH" then
        local d = math.abs(value - 6.75)
        if d < 0.5 then return P.C_GOOD elseif d < 1.0 then return P.C_FAIR end
        return P.C_POOR
    end
    if profileKey == "OM" then
        if value >= 3.0 then return P.C_GOOD elseif value >= 1.5 then return P.C_FAIR end
        return P.C_POOR
    end
    local nameMap = { N = "nitrogen", P = "phosphorus", K = "potassium" }
    local th = SoilConstants.STATUS_THRESHOLDS and SoilConstants.STATUS_THRESHOLDS[nameMap[profileKey]]
    if th then
        local level = levels and levels[profileKey]
        local fair = level or th.fair
        local poor = level and math.min(th.poor, level) or th.poor
        if value >= fair then return P.C_GOOD
        elseif value >= poor then return P.C_FAIR end
        return P.C_POOR
    end
    return P.C_FAIR
end

local function targetFraction(profileKey, maxVal, levels)
    local level = levels and levels[profileKey]
    if level then return level / maxVal end
    if profileKey == "N" then
        local th = SoilConstants.STATUS_THRESHOLDS and SoilConstants.STATUS_THRESHOLDS.nitrogen
        return th and (th.fair / maxVal) or (50 / maxVal)
    elseif profileKey == "P" then
        local th = SoilConstants.STATUS_THRESHOLDS and SoilConstants.STATUS_THRESHOLDS.phosphorus
        return th and (th.fair / maxVal) or (40 / maxVal)
    elseif profileKey == "K" then
        local th = SoilConstants.STATUS_THRESHOLDS and SoilConstants.STATUS_THRESHOLDS.potassium
        return th and (th.fair / maxVal) or (40 / maxVal)
    elseif profileKey == "OM" then
        return 3.0 / maxVal
    elseif profileKey == "pH" then
        return 6.75 / maxVal
    end
    return 0.6
end

-- ── Row filter ────────────────────────────────────────────

--- The nutrient rows the panel shows for a fertilizer profile: every nutrient the product
--- carries, minus trace amounts (< 20% of the primary one). This keeps e.g. MAP (N=11, P=111)
--- from showing an N bar beside the P bar. It was 8% until #1263 put mineral P on a 0.27 scale,
--- which made the N of MAP 10%, of DAP 18% and of POLIFOSKA 11% of the primary. The OM row of an
--- organic product (OM_PRIMARY_PRODUCTS, given by `fillTypeName`) always shows: OM is per 1,000 L
--- or kg and is much smaller than N, P and K, so the trace rule would hide it, and OM is the reason
--- a player picks the product.
--- The panel's draw() and the manager's getSprayerView() both come here, so they cannot disagree.
---@param profile table|nil SoilConstants.FERTILIZER_PROFILES entry
---@param fillTypeName string|nil
---@return table rows list of NUTRIENT_ROWS entries (empty when no profile)
function SoilSprayerInfoPanel.activeNutrientRows(profile, fillTypeName)
    local activeRows = {}
    if type(profile) ~= "table" then return activeRows end
    local maxProfileVal = 0
    for _, nd in ipairs(NUTRIENT_ROWS) do
        local v = profile[nd.profileKey] or 0
        if v > maxProfileVal then maxProfileVal = v end
    end
    local threshold = maxProfileVal * 0.2
    local omPrimary = SoilConstants.SPRAYER_RATE and SoilConstants.SPRAYER_RATE.OM_PRIMARY_PRODUCTS
    local isOrganic = fillTypeName ~= nil and omPrimary ~= nil and omPrimary[fillTypeName] == true
    for _, nd in ipairs(NUTRIENT_ROWS) do
        local v = profile[nd.profileKey] or 0
        if v > 0 and (v >= threshold or (isOrganic and nd.profileKey == "OM")) then
            table.insert(activeRows, nd)
        end
    end
    return activeRows
end

-- ── Main draw (called from FSBaseMission.draw) ────────────

function SoilSprayerInfoPanel:draw()
    if not self.initialized then return end
    if not self.settings or not self.settings.enabled then return end
    if not g_currentMission or not g_currentMission.isRunning then return end
    local sfm = g_SoilFertilityManager
    -- Cab tool readouts follow the base-game HUD only. Suite hide-all and the
    -- Soil monitor toggle must not hide a working tool panel. Vanilla HUD-hide does.
    if not self.editMode and g_currentMission.hud
        and type(g_currentMission.hud.getIsVisible) == "function"
        and not g_currentMission.hud:getIsVisible() then return end
    -- Edit mode always exposes a placement placeholder, even when the runtime
    -- display preference is off or no sprayer/spreader/slurry tool is active.
    if not self.editMode and sfm and sfm.settings
        and sfm.settings.showSprayerInfoPanel == false then return end
    if g_gui and (g_gui:getIsGuiVisible() or g_gui:getIsDialogVisible()) then
        if not self.editMode then return end
    end

    -- Determine what to show (sprayer cached by update() to avoid per-frame API calls)
    local sprayer  = self._cachedSprayer
    local fillType = sprayer and self:getSprayerFillType(sprayer)
    local profile  = fillType and SoilConstants.FERTILIZER_PROFILES and SoilConstants.FERTILIZER_PROFILES[fillType.name]

    local activeRows = SoilSprayerInfoPanel.activeNutrientRows(profile, fillType and fillType.name)

    local isActive = sprayer ~= nil and profile ~= nil and #activeRows > 0

    -- Only draw when in a sprayer (or in edit mode for positioning)
    if not self.editMode and not isActive then return end

    -- Panel dimensions (scaled by userScale)
    local sc      = self.userScale or 1.0
    local pad     = SoilSprayerInfoPanel.PAD    * sc
    local titleH  = SoilSprayerInfoPanel.TITLE_H * sc
    local rowH    = SoilSprayerInfoPanel.ROW_H   * sc
    local barH    = SoilSprayerInfoPanel.BAR_H   * sc
    local flagW   = SoilSprayerInfoPanel.FLAG_W  * sc
    local flagCap = SoilSprayerInfoPanel.FLAG_CAP * sc

    local hasField   = self._fieldInfo ~= nil
    local numContent = isActive and (#activeRows + (hasField and 0 or 1)) or 1
    local statH      = (isActive and hasField) and (SoilSprayerInfoPanel.STAT_H * sc) or 0
    local panelH     = titleH + pad + numContent * rowH + statH + pad
    local panelW     = 0.190 * sc

    -- Determine panel bottom-left corner
    local panelX, panelBot
    if self.panelX ~= nil then
        -- Custom (saved/dragged) position
        panelX  = self.panelX
        panelBot = self.panelY
    else
        -- InputHelpDisplay also draws schemas, combos and extensions. Its
        -- visible height cannot be inferred from the input-row count. Keep
        -- the default readout in its own lane, clear of the stock help area.
        panelX   = SoilSprayerInfoPanel.DEFAULT_X
        panelBot = SoilSprayerInfoPanel.DEFAULT_Y
    end

    local panelTop = panelBot + panelH

    -- Cache for hit testing in edit mode
    self._lastPanelX = panelX
    self._lastPanelY = panelBot
    self._lastPanelW = panelW
    self._lastPanelH = panelH

    -- ── Render ──────────────────────────────────────────────

    local renderer = SoilHUD and SoilHUD.getBaseGameRenderer and SoilHUD.getBaseGameRenderer() or nil
    local usedNativePanel = renderer ~= nil and renderer.renderPanel ~= nil
        and renderer:renderPanel(panelX, panelBot, panelW, panelH,
            SoilHUD ~= nil and SoilHUD.getPanelOpacity ~= nil
                and SoilHUD.getPanelOpacity(self.settings) or (SoilSprayerInfoPanel.C_BG[4] or 0.82))
    if not usedNativePanel then
        -- Shadow
        self:drawRect(panelX + 0.002*sc, panelBot - 0.002*sc, panelW, panelH, {0, 0, 0, 1}, 0.22)
        -- Background
        self:drawRect(panelX, panelBot, panelW, panelH, SoilSprayerInfoPanel.C_BG)
        -- Border
        self:drawRect(panelX, panelBot, panelW, panelH, SoilSprayerInfoPanel.C_BORDER, 0.55)
        -- Title bar
        self:drawRect(panelX, panelTop - titleH, panelW, titleH, SoilSprayerInfoPanel.C_TITLE_BG)
    end

    -- Edit mode chrome: pulsing border + resize handle
    if self.editMode then
        local pulse = 0.55 + 0.45 * math.sin(self._animTimer * 0.004)
        local ebw = 0.002 * sc
        setOverlayColor(self.fillOverlay, SoilSprayerInfoPanel.C_EDIT_HDL[1], SoilSprayerInfoPanel.C_EDIT_HDL[2],
                        SoilSprayerInfoPanel.C_EDIT_HDL[3], SoilSprayerInfoPanel.C_EDIT_HDL[4] * pulse)
        renderOverlay(self.fillOverlay, panelX,                panelBot,          ebw,    panelH)
        renderOverlay(self.fillOverlay, panelX + panelW - ebw,  panelBot,          ebw,    panelH)
        renderOverlay(self.fillOverlay, panelX,                panelBot,          panelW, ebw)
        renderOverlay(self.fillOverlay, panelX,                panelTop - ebw,    panelW, ebw)
        -- Resize handle (bottom-right corner)
        local hs = 0.015 * sc
        self:drawRect(panelX + panelW - hs, panelBot, hs, hs, SoilSprayerInfoPanel.C_EDIT_HDL)
    end

    -- Title text
    local titleFontSize = soilTextSize("title", sc)
    local fertTitle = (fillType and (fillType.title or fillType.name)) or "Sprayer Panel"
    local fieldStr  = ""
    if self._fieldId then
        local fmtStr = SoilL10n.tr("sf_hud_field")
        fieldStr = " · " .. (fmtStr and string.format(fmtStr, self._fieldId) or tostring(self._fieldId))
    end

    setSoilTextBold(true)
    setSoilTextAlignment(RenderText.ALIGN_LEFT)
    setSoilTextColor(1, 1, 1, 1)
    drawSoilText(panelX + pad, panelTop - titleH * 0.5 - titleFontSize * 0.5, titleFontSize,
               fertTitle .. fieldStr)
    setSoilTextBold(false)

    -- SF rate multiplier badge (top-right of title bar)
    if sprayer and g_SoilFertilityManager and g_SoilFertilityManager.sprayerRateManager then
        local _spRoot = sprayer.rootVehicle
        local _spRateId = (_spRoot and _spRoot ~= sprayer) and (_spRoot.id or 0) or (sprayer.id or 0)
        local mult = g_SoilFertilityManager.sprayerRateManager:getMultiplier(_spRateId)
        local rateTxt = string.format("%.1fx", mult)
        local rateColor = (math.abs(mult - 1.0) < 0.01)
            and SoilSprayerInfoPanel.C_DIM
            or  { 1.00, 0.88, 0.30, 1.00 }
        setSoilTextAlignment(RenderText.ALIGN_RIGHT)
        setSoilTextColor(unpack(rateColor))
        drawSoilText(panelX + panelW - pad, panelTop - titleH * 0.5 - titleFontSize * 0.5,
                   titleFontSize, rateTxt)
    end

    -- Content rows
    local labelW = 0.020 * sc
    local valW   = 0.032 * sc
    local barX   = panelX + pad + labelW
    local barW   = panelW - pad - labelW - pad * 0.5 - valW
    local lblSz  = soilTextSize("secondary", sc)
    local valSz  = soilTextSize("secondary", sc)
    local cy     = panelTop - titleH - pad

    if not isActive then
        -- Edit mode placeholder when not in a sprayer
        setSoilTextAlignment(RenderText.ALIGN_LEFT)
        setSoilTextColor(unpack(SoilSprayerInfoPanel.C_DIM))
        drawSoilText(panelX + pad, cy - rowH + (rowH - lblSz) * 0.45, lblSz, "Active in sprayer")

    elseif not hasField then
        -- On field with sprayer but not yet detecting a field
        local txt = SoilL10n.tr("sf_sprayer_no_field", "Drive onto a field")
        setSoilTextAlignment(RenderText.ALIGN_LEFT)
        setSoilTextColor(unpack(SoilSprayerInfoPanel.C_DIM))
        drawSoilText(panelX + pad, cy - rowH + (rowH - lblSz) * 0.45, lblSz, txt)

    else
        -- Nutrient rows
        local info = self._fieldInfo
        for _, nd in ipairs(activeRows) do
            local pKey    = nd.profileKey
            local smooth  = self._smoothValues[nd.fieldKey]
            -- [RSF-F219] The pH row is unavailable as a whole when the current
            -- sample carries no numeric pH: no or-0 coercion, no fill ratio or
            -- status colour from a fake number, the host dash in the dim colour
            -- over an empty bar. N/P/K/OM keep their smoothing and drawing.
            local phUnknown = (pKey == "pH")
                and (smooth == nil or info == nil or type(info.pH) ~= "number")
            local rawVal  = phUnknown and nil or (smooth or 0)
            local maxVal  = nd.maxVal
            local rowBot  = cy - rowH
            local barMidY = rowBot + (rowH - barH) * 0.5

            setSoilTextAlignment(RenderText.ALIGN_LEFT)
            setSoilTextColor(unpack(SoilSprayerInfoPanel.C_LABEL))
            drawSoilText(panelX + pad, rowBot + (rowH - lblSz) * 0.42, lblSz, nd.label)

            local fillRatio, barColor
            if phUnknown then
                fillRatio = 0
                barColor  = SoilSprayerInfoPanel.C_DIM
            else
                fillRatio = math.max(0, math.min(rawVal / maxVal, 1))
                barColor  = statusColor(pKey, rawVal, info and info.needLevels)
            end
            -- [#1192] N while soybean or pea stands: the reading, neutral, no finish flag.
            local nExempt = pKey == "N" and self._fieldInfo ~= nil and self._fieldInfo.nitrogenExempt == true
            if nExempt then barColor = SoilSprayerInfoPanel.C_DIM end
            local usedNativeBar = renderer ~= nil and renderer.renderProgressBar ~= nil
                and renderer:renderProgressBar(barX, barMidY, barW, barH, fillRatio, barColor)
            if not usedNativeBar then
                -- Bar track
                self:drawRect(barX, barMidY, barW, barH, SoilSprayerInfoPanel.C_BAR_BG)
                -- Bar fill
                if barW * fillRatio > 0 then
                    self:drawRect(barX, barMidY, barW * fillRatio, barH, barColor)
                end
            end
            -- Finish flag at target threshold
            if not nExempt then
                local tFrac = targetFraction(pKey, maxVal, info and info.needLevels)
                local fX    = barX + barW * tFrac - flagW * 0.5
                self:drawRect(fX, barMidY - 0.0012*sc, flagW, barH + 0.0024*sc, SoilSprayerInfoPanel.C_FLAG)
                self:drawRect(fX + flagW, barMidY + barH * 0.35, flagCap, barH * 0.55, SoilSprayerInfoPanel.C_FLAG, 0.80)
            end

            -- Value
            local valStr
            if phUnknown then
                valStr = "--"
            elseif pKey == "pH" then
                valStr = string.format("%.1f", rawVal)
            elseif pKey == "OM" then
                valStr = string.format("%.1f%%", rawVal)
            else
                valStr = string.format("%d", math.floor(rawVal + 0.5))
            end
            setSoilTextAlignment(RenderText.ALIGN_RIGHT)
            setSoilTextColor(barColor[1], barColor[2], barColor[3], 1)
            drawSoilText(panelX + panelW - pad * 0.5, rowBot + (rowH - valSz) * 0.42, valSz, valStr)

            cy = cy - rowH
        end
    end

    -- ── Stats bar (coverage, session ha, field area, days since harvest) ──
    if isActive and hasField and statH > 0 then
        local info          = self._fieldInfo
        local sessCov       = (info and info.sessionCoverageFraction) or 0
        local fieldArea     = (info and info.fieldArea) or 0
        local sessHa        = sessCov * fieldArea
        local daysSinceHarv = (info and info.daysSinceHarvest) or 0
        -- #1063: a pass coverage worked out from litres, not counted from boom cells, is an
        -- estimate, and so is the session area taken from it. The HUD's Pass line says so in
        -- words; these two cells are narrow, so a "~" says it (no new text to translate).
        -- Only while a pass is under way (session coverage above 0, as the HUD's own Pass
        -- line requires): before anything is counted, after a reload or a product switch,
        -- and on a client, the flag is still true but there is nothing to estimate. (On a
        -- sectioned rig the first metres of a pass are counted by the 2 m overlap cells before
        -- the first boom cell sets the owner: a known, owed gap, see getFieldInfo.)
        local approx = (sessCov > 0 and info and info.sessionCoverageEstimated == true) and "~" or ""

        local sbY   = panelBot
        local sbH   = statH
        local cellW = panelW / 4
        local statSz = sbH * 0.38
        local statFs = soilTextSize("secondary", sc) * 0.85

        local dividerH = SoilHUD and SoilHUD.getSeparatorHeight
            and SoilHUD.getSeparatorHeight() or (g_pixelSizeY or (1 / 1080))
        local dividerW = g_pixelSizeX or (1 / 1920)
        -- Separator line
        self:drawRect(panelX, sbY + sbH - dividerH, panelW, dividerH,
                      SoilSprayerInfoPanel.C_BORDER, 0.80)
        -- Cell dividers
        for i = 1, 3 do
            self:drawRect(panelX + cellW * i - dividerW * 0.5, sbY + pad,
                          dividerW, sbH - pad * 2,
                          SoilSprayerInfoPanel.C_BORDER, 0.60)
        end

        -- ── Cell 1: Coverage % + mini bar ────────────────────────
        -- NOTE (#725): this is sessionCoverageFraction, a per-pass counter that
        -- intentionally resets to 0 on save/reload (see SoilFertilitySystem.lua,
        -- fix for #640). It is NOT the field's overall/daily coverage, and it does
        -- NOT reflect nutrient/pH state. Without a caption, players read "0%"
        -- after a reload as "my spraying got erased", when only the pass counter
        -- restarted and applied pH/nutrients were saved correctly. The tiny
        -- "PASS" caption below disambiguates this, mirroring the session/day
        -- split already shown in SoilHUD.lua's coverage text.
        local covPct = math.floor(sessCov * 100 + 0.5)
        local covStr = string.format("%s%d%%", approx, covPct)
        local covCol = (sessCov >= 0.80) and SoilSprayerInfoPanel.C_GOOD
                    or (sessCov >= 0.40) and SoilSprayerInfoPanel.C_FAIR
                    or SoilSprayerInfoPanel.C_LABEL
        local mbW  = cellW * 0.72
        local mbH  = (6 / 1080) * sc
        local mbX  = panelX + (cellW - mbW) * 0.5
        local mbY  = sbY + sbH * 0.62
        local mSeg = 4
        local mGap = 0.0015 * sc
        local mSW  = (mbW - (mSeg-1)*mGap) / mSeg
        local mFill = sessCov * mSeg
        for mi = 0, mSeg - 1 do
            local msx = mbX + mi * (mSW + mGap)
            local mfrac = math.max(0, math.min(1, mFill - mi))
            local usedNativeSegment = renderer ~= nil and renderer.renderProgressBar ~= nil
                and renderer:renderProgressBar(msx, mbY, mSW, mbH, mfrac, covCol)
            if not usedNativeSegment then
                self:drawRect(msx, mbY, mSW, mbH, SoilSprayerInfoPanel.C_BAR_BG)
                if mfrac > 0 then
                    self:drawRect(msx, mbY, mSW * mfrac, mbH, covCol)
                end
            end
        end
        -- Tiny caption above the mini bar so the % isn't mistaken for overall
        -- field coverage. Left as a short unlocalized abbreviation, matching
        -- the existing precedent of hardcoded "ha" unit labels in cells 2/3.
        local capFs = statFs * 0.55
        setSoilTextAlignment(RenderText.ALIGN_CENTER)
        setSoilTextColor(SoilSprayerInfoPanel.C_DIM[1], SoilSprayerInfoPanel.C_DIM[2],
                     SoilSprayerInfoPanel.C_DIM[3], SoilSprayerInfoPanel.C_DIM[4] or 1)
        drawSoilText(panelX + cellW * 0.5, mbY + mbH + 0.0018*sc, capFs, "PASS")
        setSoilTextAlignment(RenderText.ALIGN_CENTER)
        setSoilTextColor(covCol[1], covCol[2], covCol[3], covCol[4] or 1)
        drawSoilText(panelX + cellW * 0.5,
                   sbY + (sbH * 0.30 - statFs) * 0.5 + mbH + 0.003*sc, statFs, covStr)

        -- ── Cell 2: Session ha sprayed ────────────────────────────
        local cell2X    = panelX + cellW
        local sessHaStr = string.format("%s%.2f ha", approx, sessHa)
        setSoilTextAlignment(RenderText.ALIGN_CENTER)
        setSoilTextColor(unpack(SoilSprayerInfoPanel.C_VALUE))
        drawSoilText(cell2X + cellW * 0.5, sbY + (sbH * 0.35 - statFs) * 0.5, statFs, sessHaStr)

        -- ── Cell 3: Field icon + total field area ─────────────────
        local cell3X = panelX + cellW * 2
        local ic3sz  = statSz
        local ic3lx  = cell3X + (cellW - ic3sz) * 0.5
        local ic3by  = sbY + sbH * 0.45
        local ib3    = ic3sz * 0.11
        local icm3   = ib3 * 0.70
        self:drawRect(ic3lx,                ic3by,                ic3sz,       ib3,   SoilSprayerInfoPanel.C_LABEL, 0.80)
        self:drawRect(ic3lx,                ic3by + ic3sz - ib3,  ic3sz,       ib3,   SoilSprayerInfoPanel.C_LABEL, 0.80)
        self:drawRect(ic3lx,                ic3by,                ib3,         ic3sz, SoilSprayerInfoPanel.C_LABEL, 0.80)
        self:drawRect(ic3lx + ic3sz - ib3,  ic3by,                ib3,         ic3sz, SoilSprayerInfoPanel.C_LABEL, 0.80)
        self:drawRect(ic3lx + ib3,          ic3by + ic3sz*0.5 - icm3*0.5, ic3sz-ib3*2, icm3, SoilSprayerInfoPanel.C_LABEL, 0.40)
        self:drawRect(ic3lx + ic3sz*0.5 - icm3*0.5, ic3by + ib3, icm3, ic3sz-ib3*2, SoilSprayerInfoPanel.C_LABEL, 0.40)
        local areaStr = string.format("%.1f ha", fieldArea)
        setSoilTextAlignment(RenderText.ALIGN_CENTER)
        setSoilTextColor(unpack(SoilSprayerInfoPanel.C_VALUE))
        drawSoilText(cell3X + cellW * 0.5, sbY + (sbH * 0.35 - statFs) * 0.5, statFs, areaStr)

        -- ── Cell 4: Calendar icon + days since last harvest ───────
        local cell4X = panelX + cellW * 3
        local ic4sz  = statSz
        local ic4lx  = cell4X + (cellW - ic4sz) * 0.5
        local ic4by  = sbY + sbH * 0.45
        self:drawRect(ic4lx,               ic4by,               ic4sz,       ic4sz * 0.85, SoilSprayerInfoPanel.C_DIM, 0.40)
        self:drawRect(ic4lx,               ic4by + ic4sz * 0.72, ic4sz,      ic4sz * 0.13, SoilSprayerInfoPanel.C_DIM, 0.90)
        self:drawRect(ic4lx + ic4sz*0.22,  ic4by + ic4sz * 0.79, ic4sz*0.16, ic4sz * 0.22, SoilSprayerInfoPanel.C_BG, 1.0)
        self:drawRect(ic4lx + ic4sz*0.62,  ic4by + ic4sz * 0.79, ic4sz*0.16, ic4sz * 0.22, SoilSprayerInfoPanel.C_BG, 1.0)
        local dayStr = (daysSinceHarv > 0) and string.format("%dd", math.floor(daysSinceHarv)) or "--"
        setSoilTextAlignment(RenderText.ALIGN_CENTER)
        setSoilTextColor(SoilSprayerInfoPanel.C_DIM[1], SoilSprayerInfoPanel.C_DIM[2], SoilSprayerInfoPanel.C_DIM[3], 0.90)
        drawSoilText(cell4X + cellW * 0.5, sbY + (sbH * 0.35 - statFs) * 0.5, statFs, dayStr)
    end

    -- Reset text state
    setSoilTextAlignment(RenderText.ALIGN_LEFT)
    setSoilTextColor(1, 1, 1, 1)
    setSoilTextBold(false)
end

-- Hot-reload: preserve the class table and patch the already-constructed panel.
local sfm = g_SoilFertilityManager
if sfm == nil and g_currentMission ~= nil then sfm = g_currentMission.soilFertilityManager end
if sfm ~= nil and sfm.sprayerInfoPanel ~= nil then
    for k, v in pairs(SoilSprayerInfoPanel) do
        if type(v) == "function" then sfm.sprayerInfoPanel[k] = v end
    end
end
