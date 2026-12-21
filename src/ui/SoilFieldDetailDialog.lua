-- =========================================================
-- FS25 Soil & Fertilizer - Field Detail Dialog
-- =========================================================
-- Full per-field nutrient + pressure detail popup.
-- Opened by clicking a row in the Fields or Treatment tab
-- of SoilPDAScreen.
--
-- Pattern: ScreenElement (proven pattern for popups in this mod).
-- =========================================================
-- Author: TisonK
-- =========================================================

---@class SoilFieldDetailDialog
SoilFieldDetailDialog = SoilFieldDetailDialog or {}
local SoilFieldDetailDialog_mt = Class(SoilFieldDetailDialog, ScreenElement)

-- Capture mod name at source-time
local SF_DETAIL_MOD_DIR  = (SoilFertilizerModDirectory or g_currentModDirectory)

-- Singleton
SoilFieldDetailDialog.INSTANCE = nil
SoilFieldDetailDialog.xmlPath  = nil

-- Status colors (static defaults; overridden per-call when colorblind mode is on)
local COLOR_WHITE = {1.00, 1.00, 1.00, 1.0}
local COLOR_GREEN = {0.35, 0.85, 0.40, 1.0}
local COLOR_DIM   = {0.60, 0.60, 0.60, 1.0}

-- Rotation Foresight candidate pools. v1 shows a small curated set that always
-- exercises the three rotation outcomes so the tradeoff reads at a glance: the
-- same crop again (Fatigue), a legume (Bonus), and a neutral cereal (OK). The
-- REAL status for each row comes from soilSystem:projectRotation(), which runs
-- the mod's own rotation logic, so the preview can never disagree with what the
-- player actually gets. Names are lowercase; getFruitTypeByName upper-cases
-- internally so they resolve on any map (falling back to a title-cased label).
-- Published pool (#739): both this dialog and the rotation planner read the same
-- blessed constant, so the two surfaces can never disagree on the candidate set.
local RF_LEGUME_CANDIDATES  = SoilConstants.ROTATION_CANDIDATE_POOL.LEGUME
local RF_NEUTRAL_CANDIDATES = SoilConstants.ROTATION_CANDIDATE_POOL.NEUTRAL

--- Curated 3-crop candidate set for the field's current crop.
--- Returns { sameCrop, aLegume, aNeutralCereal } (entries may be nil when the
--- pools cannot offer one distinct from the current crop).
local function rfPickCandidates(currentCrop, plannedCrop)
    local cur = currentCrop and string.lower(currentCrop) or ""

    -- A legume different from the current crop (demonstrates the Bonus outcome).
    local legume
    for _, c in ipairs(RF_LEGUME_CANDIDATES) do
        if c ~= cur and c ~= plannedCrop then legume = c break end
    end

    -- A neutral cereal different from both the current crop and the legume
    -- (demonstrates a plain OK rotation).
    local neutral
    for _, c in ipairs(RF_NEUTRAL_CANDIDATES) do
        if c ~= cur and c ~= legume and c ~= plannedCrop then neutral = c break end
    end

    -- #1197: the planned crop leads the rows
    if type(plannedCrop) == "string" and plannedCrop ~= "" then
        local out = { plannedCrop }
        local rest = { cur ~= "" and cur or nil, legume, neutral }
        for i = 1, 3 do   -- not ipairs: an entry may be nil
            local c = rest[i]
            if c ~= nil and #out < 3 and c ~= plannedCrop then out[#out + 1] = c end
        end
        return out
    end
    return { cur, legume, neutral }
end

local function getStatusColors()
    local cb = g_SoilFertilityManager and g_SoilFertilityManager.settings and g_SoilFertilityManager.settings.colorblindMode
    if cb then
        return {0.90, 0.37, 0.00, 1.0}, {0.94, 0.86, 0.00, 1.0}, {0.00, 0.45, 0.70, 1.0}
    end
    return {0.88, 0.25, 0.25, 1.0}, {0.90, 0.82, 0.18, 1.0}, {0.25, 0.85, 0.25, 1.0}
end

-- ── i18n helper ───────────────────────────────────────────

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

-- ── Constructor ───────────────────────────────────────────

function SoilFieldDetailDialog.new(target, customMt)
    local self = ScreenElement.new(target, customMt or SoilFieldDetailDialog_mt)

    -- Current field ID being shown
    self._fieldId = nil

    return self
end

-- Capture mod directory at source-time (valid during loading only)
local SF_DETAIL_MOD_DIR = (SoilFertilizerModDirectory or g_currentModDirectory)

---@param modDirectory string  Path to mod directory (with trailing slash)
function SoilFieldDetailDialog.register(modDirectory)
    if SoilFieldDetailDialog.INSTANCE ~= nil then return end

    SF_DETAIL_MOD_DIR = modDirectory -- Global to store for later lazy-reloads
    SoilFieldDetailDialog.xmlPath = modDirectory .. "xml/gui/SoilFieldDetailDialog.xml"
    
    SoilFieldDetailDialog.INSTANCE = SoilFieldDetailDialog.new()
    SoilLogger.info("SoilFieldDetailDialog: registering from %s", SoilFieldDetailDialog.xmlPath)
    
    local ok, err = pcall(function()
        g_gui:loadGui(
            SoilFieldDetailDialog.xmlPath,
            "SoilFieldDetailDialog",
            SoilFieldDetailDialog.INSTANCE
        )
    end)
    
    if not ok then
        SoilLogger.error("SoilFieldDetailDialog: loadGui failed: %s", tostring(err))
        SoilFieldDetailDialog.INSTANCE = nil
    else
        SoilLogger.info("SoilFieldDetailDialog: registered successfully")
    end
end

---@param fieldId number
function SoilFieldDetailDialog.show(fieldId)
    SoilLogger.debug("SoilFieldDetailDialog.show(fieldId=%s)", tostring(fieldId))
    
    -- Lazy-register if not yet loaded
    if SoilFieldDetailDialog.INSTANCE == nil then
        SoilLogger.debug("SoilFieldDetailDialog: lazy-registering from show()")
        SoilFieldDetailDialog.register(SF_DETAIL_MOD_DIR)
    end

    local inst = SoilFieldDetailDialog.INSTANCE
    if inst == nil then
        SoilLogger.warning("SoilFieldDetailDialog.show: no instance available")
        return
    end

    inst._fieldId = fieldId
    
    -- Ensure we are in a state to show a dialog
    if g_gui:getIsGuiVisible() then
        SoilLogger.debug("SoilFieldDetailDialog: showing dialog via showDialog()")
        g_gui:showDialog("SoilFieldDetailDialog")
    else
        -- PDA might be closed, but we were called somehow?
        SoilLogger.debug("SoilFieldDetailDialog: showing via showGui()")
        g_gui:showGui("SoilFieldDetailDialog")
    end
end

-- ── Lifecycle ─────────────────────────────────────────────

function SoilFieldDetailDialog:onGuiSetupFinished()
    SoilFieldDetailDialog:superClass().onGuiSetupFinished(self)
    SoilLogger.debug("SoilFieldDetailDialog: onGuiSetupFinished")

    -- Cache references
    self.detailTitle         = self:getDescendantById("detailTitle")
    self.detailFieldId       = self:getDescendantById("detailFieldId")
    self.detailUrgency       = self:getDescendantById("detailUrgency")
    self.detailN             = self:getDescendantById("detailN")
    self.detailNStatus       = self:getDescendantById("detailNStatus")
    self.detailP             = self:getDescendantById("detailP")
    self.detailPStatus       = self:getDescendantById("detailPStatus")
    self.detailK             = self:getDescendantById("detailK")
    self.detailKStatus       = self:getDescendantById("detailKStatus")
    self.detailPH            = self:getDescendantById("detailPH")
    self.detailPHStatus      = self:getDescendantById("detailPHStatus")
    self.detailOM            = self:getDescendantById("detailOM")
    self.detailOMStatus      = self:getDescendantById("detailOMStatus")
    self.detailWeed          = self:getDescendantById("detailWeed")
    self.detailWeedStatus    = self:getDescendantById("detailWeedStatus")
    self.detailPest          = self:getDescendantById("detailPest")
    self.detailPestStatus    = self:getDescendantById("detailPestStatus")
    self.detailPestCarry     = self:getDescendantById("detailPestCarry")   -- SF-A3
    self.detailPestDamage    = self:getDescendantById("detailPestDamage")    -- SF-A3
    self.detailPestOutlook   = self:getDescendantById("detailPestOutlook")   -- SF-A3
    self.detailDisease       = self:getDescendantById("detailDisease")
    self.detailDiseaseStatus = self:getDescendantById("detailDiseaseStatus")
    self.detailInoculum      = self:getDescendantById("detailInoculum")   -- #1210
    self.detailLastCrop         = self:getDescendantById("detailLastCrop")
    self.detailRotation         = self:getDescendantById("detailRotation")
    self.detailYieldEff         = self:getDescendantById("detailYieldEff")
    self.detailYieldEffStatus   = self:getDescendantById("detailYieldEffStatus")
    self.detailNoData           = self:getDescendantById("detailNoData")
    self.detailPlanned          = self:getDescendantById("detailPlanned")   -- #1197
    self.detailPlanBtn          = self:getDescendantById("detailPlanBtn")   -- #1197

    -- Rotation Foresight rows (crop / status / effect, x3)
    self.detailRfIntro  = self:getDescendantById("detailRfIntro")
    self.detailRfHint   = self:getDescendantById("detailRfHint")
    self.detailRfCrop   = {
        self:getDescendantById("detailRfCrop1"),
        self:getDescendantById("detailRfCrop2"),
        self:getDescendantById("detailRfCrop3"),
    }
    self.detailRfStatus = {
        self:getDescendantById("detailRfStatus1"),
        self:getDescendantById("detailRfStatus2"),
        self:getDescendantById("detailRfStatus3"),
    }
    self.detailRfEffect = {
        self:getDescendantById("detailRfEffect1"),
        self:getDescendantById("detailRfEffect2"),
        self:getDescendantById("detailRfEffect3"),
    }
end

function SoilFieldDetailDialog:onOpen()
    SoilLogger.debug("SoilFieldDetailDialog: onOpen(fieldId=%s)", tostring(self._fieldId))
    SoilFieldDetailDialog:superClass().onOpen(self)
    self:_populateData()
end

function SoilFieldDetailDialog:onClose()
    SoilLogger.debug("SoilFieldDetailDialog: onClose()")
    SoilFieldDetailDialog:superClass().onClose(self)
    self._fieldId = nil
end

-- ── Button callbacks ──────────────────────────────────────

--- #1197: the planned crop selector. One press moves to the next crop (none, each crop of the
--- start list, none) for every farmland of this field's Soil list row that the player's farm
--- owns. The server checks the sender's farm and sets each farmland; nothing is stored here.
function SoilFieldDetailDialog:onClickPlan()
    local sfm = g_SoilFertilityManager
    if self._fieldId == nil or sfm == nil or sfm.soilSystem == nil or PlannedCrop == nil then return end
    local farmId = OrganicCertification ~= nil and OrganicCertification.localActingFarmId() or nil
    PlannedCrop.press(sfm.soilSystem, self._fieldId, farmId)
    self:_refreshPlan()
end

--- #1197: draw the plan line and the selector button for this field's row.
function SoilFieldDetailDialog:_refreshPlan()
    local sfm = g_SoilFertilityManager
    local show, line, label = false, "", ""
    if self._fieldId ~= nil and sfm ~= nil and sfm.soilSystem ~= nil and PlannedCrop ~= nil then
        local farmId = OrganicCertification ~= nil and OrganicCertification.localActingFarmId() or nil
        local state = PlannedCrop.rowState(sfm.soilSystem, PlannedCrop.members(sfm.soilSystem, self._fieldId), farmId)
        if state.canSet then
            show = true
            line = PlannedCrop.describe(state, tr)
            label = string.format(tr("sf_planned_crop_btn", "Planned crop: %s"), PlannedCrop.choiceText(state, tr))
            self._planSig = line
        end
    end
    if self.detailPlanned then
        self.detailPlanned:setText(line)
        self.detailPlanned:setVisible(show)
    end
    if self.detailPlanBtn then
        self.detailPlanBtn:setText(label)
        self.detailPlanBtn:setVisible(show)
    end
end

--- #1197: a plan that the server changed (a client's request answered, another member's change)
--- shows without reopening the dialog.
function SoilFieldDetailDialog:update(dt)
    SoilFieldDetailDialog:superClass().update(self, dt)
    self._planClock = (self._planClock or 0) + (dt or 0)
    if self._planClock < 500 or self._fieldId == nil then return end
    self._planClock = 0
    local sfm = g_SoilFertilityManager
    if sfm == nil or sfm.soilSystem == nil or PlannedCrop == nil then return end
    local farmId = OrganicCertification ~= nil and OrganicCertification.localActingFarmId() or nil
    local state = PlannedCrop.rowState(sfm.soilSystem, PlannedCrop.members(sfm.soilSystem, self._fieldId), farmId)
    if (state.canSet and PlannedCrop.describe(state, tr) or "") ~= (self._planSig or "") then self:_refreshPlan() end
end

-- ⚠ Must NOT be named onClose - that conflicts with GUI lifecycle
function SoilFieldDetailDialog:onClickClose()
    self:close()
end

-- ── Close helper ─────────────────────────────────────────

function SoilFieldDetailDialog:close()
    g_gui:closeDialogByName("SoilFieldDetailDialog")
end

-- ── Data population ───────────────────────────────────────

function SoilFieldDetailDialog:_populateData()
    local COLOR_POOR, COLOR_FAIR, COLOR_GOOD = getStatusColors()
    local fieldId = self._fieldId
    local sfm = g_SoilFertilityManager

    -- Guard: no field ID or no soil system
    if fieldId == nil or sfm == nil or sfm.soilSystem == nil then
        self:_showNoData()
        return
    end

    local ok, info = pcall(function()
        return sfm.soilSystem:getFieldInfo(fieldId)
    end)
    if not ok or info == nil then
        -- #748: show at least the field ID so the user can report it, rather than a
        -- blank dialog. Log the pcall error for diagnosis.
        if not ok then
            SoilLogger.warning("SoilFieldDetailDialog: getFieldInfo pcall error for field %d: %s",
                fieldId, tostring(info))
        else
            SoilLogger.debug("SoilFieldDetailDialog: getFieldInfo returned nil for field %d", fieldId)
        end
        self:_showNoData()
        -- Still show the field ID so the reporter has something useful.
        if self.detailFieldId then
            self.detailFieldId:setText(tr("sf_detail_field_label", "Field #") .. tostring(fieldId))
        end
        return
    end

    local urgOk, urgency = pcall(function()
        return sfm.soilSystem:getFieldUrgency(fieldId)
    end)
    if not urgOk then urgency = 0 end

    -- Hide no-data hint, show content
    if self.detailNoData then self.detailNoData:setVisible(false) end

    -- Field ID in title
    if self.detailFieldId then
        local label = tr("sf_detail_field_label", "Field #") .. tostring(fieldId)
        -- FieldSentry (#651): a slept field's soil is frozen by player intent. Flag it
        -- here so a static field doesn't read as a bug. tr() falls back to English when
        -- the l10n key is absent, so this works before the 26-language keys are added.
        if info.simDisabled then
            -- Localize the reason via its l10n key when one exists, else the English reason.
            local reasonText = info.simDisabledReasonKey
                and tr(info.simDisabledReasonKey, info.simDisabledReason)
                or tostring(info.simDisabledReason)
            label = label .. "  (" .. tr("sf_fieldsentry_asleep", "sim asleep") ..
                    ": " .. reasonText .. ")"
        end
        self.detailFieldId:setText(label)
    end

    -- Urgency
    if self.detailUrgency then
        local urgRounded = math.floor(urgency)
        self.detailUrgency:setText(urgRounded .. "%")
        if urgRounded >= 60 then
            self.detailUrgency:setTextColor(unpack(COLOR_POOR))
        elseif urgRounded >= 25 then
            self.detailUrgency:setTextColor(unpack(COLOR_FAIR))
        else
            self.detailUrgency:setTextColor(unpack(COLOR_GOOD))
        end
    end

    -- Nutrients (pass per-crop targets when a crop is planted). [#1196] Only while the
    -- crop stands (getFieldInfo.needLevels.crop), and Good from its yield threshold.
    local lv = info.needLevels or {}
    local ct = (info.needLevels == nil or lv.crop ~= nil) and info.cropTargets or nil
    self:_setNutrient(self.detailN, self.detailNStatus,
        info.nitrogen.value, info.nitrogen.status, "%", ct and ct.N, lv.N, info.nitrogen.exact)
    if info.nitrogenExempt and self.detailNStatus then
        -- #1192: soybean or pea standing; the reading stays, N is not a need
        self.detailNStatus:setText(tr("sf_n_fixed_by_crop", "Fixed"))
        self.detailNStatus:setTextColor(unpack(COLOR_DIM))
    end
    self:_setNutrient(self.detailP, self.detailPStatus,
        info.phosphorus.value, info.phosphorus.status, "%", ct and ct.P, lv.P, info.phosphorus.exact)
    self:_setNutrient(self.detailK, self.detailKStatus,
        info.potassium.value, info.potassium.status, "%", ct and ct.K, lv.K, info.potassium.exact)

    -- pH (0-14 scale, not %)
    if self.detailPH then
        self.detailPH:setText(info.pH and string.format("%.2f", info.pH) or "-")
    end
    if self.detailPHStatus then
        local ph = info.pH and (math.floor((info.pH * 10) + 0.5) / 10) or nil
        local phStatus, phColor
        if ph == nil then
            phStatus = tr("sf_pda_status_unknown", "Unknown")
            phColor  = COLOR_DIM
        elseif ph >= 6.5 and ph <= 7.0 then
            phStatus = tr("sf_pda_status_good",  "Good")
            phColor  = COLOR_GOOD
        elseif ph >= 6.0 and ph < 7.5 then
            phStatus = tr("sf_pda_status_fair",  "Fair")
            phColor  = COLOR_FAIR
        else
            phStatus = tr("sf_pda_status_poor",  "Poor")
            phColor  = COLOR_POOR
        end
        self.detailPHStatus:setText(phStatus)
        self.detailPHStatus:setTextColor(unpack(phColor))
    end

    -- Organic Matter
    if self.detailOM then
        self.detailOM:setText(string.format("%.1f", info.organicMatter or 3.5))
    end
    if self.detailOMStatus then
        local om = math.floor(((info.organicMatter or 3.5) * 10) + 0.5) / 10
        local omStatus, omColor
        if om >= 4.0 then
            omStatus = tr("sf_pda_status_good", "Good")
            omColor  = COLOR_GOOD
        elseif om >= 2.5 then
            omStatus = tr("sf_pda_status_fair", "Fair")
            omColor  = COLOR_FAIR
        else
            omStatus = tr("sf_pda_status_poor", "Poor")
            omColor  = COLOR_POOR
        end
        self.detailOMStatus:setText(omStatus)
        self.detailOMStatus:setTextColor(unpack(omColor))
    end

    -- Crop pressure
    self:_setPressure(self.detailWeed,    self.detailWeedStatus,    info.weedPressure    or 0, info.herbicideActive)
    self:_setPressure(self.detailPest,    self.detailPestStatus,    info.pestPressure    or 0, info.insecticideActive)
    self:_setPestCarry(info)
    self:_setPestGrowthLines(info)
    -- Disease uses the scouting-gated value: nil (unscouted) renders "Unscouted".
    self:_setPressure(self.detailDisease, self.detailDiseaseStatus, info.shownDiseasePressure, info.fungicideActive)
    -- #1210: the inoculum line (built here from the synced field), empty when none waits.
    if self.detailInoculum then
        local line = sfm.soilSystem.diseaseCarryLine and sfm.soilSystem:diseaseCarryLine(info) or nil
        self.detailInoculum:setText(line or "")
    end

    -- History
    if self.detailLastCrop then
        -- Localized crop name (#635) - info.lastCrop is the raw uppercase identifier.
        local cropName = SoilUtils.getCropDisplayName(info.lastCrop)
        if cropName == nil then
            cropName = tr("sf_detail_no_crop", "None recorded")
        end
        self.detailLastCrop:setText(cropName)
    end

    if self.detailRotation then
        local rotStatus = info.rotationStatus
        local rotText, rotColor
        if rotStatus == "Bonus" then
            rotText  = tr("sf_detail_rotation_bonus",   "Legume Bonus (+N)")
            rotColor = COLOR_GOOD
        elseif rotStatus == "Fatigue" then
            rotText  = tr("sf_detail_rotation_fatigue", "Fatigue (×1.15 depletion)")
            rotColor = COLOR_POOR
        else
            rotText  = tr("sf_detail_rotation_ok",      "OK")
            rotColor = COLOR_DIM
        end
        self.detailRotation:setText(rotText)
        self.detailRotation:setTextColor(unpack(rotColor))
    end

    -- Yield efficiency
    local yEff = info.yieldEfficiency
    if self.detailYieldEff then
        if yEff then
            local yr, yg, yb, statusText
            if yEff >= 90 then
                yr, yg, yb = unpack(COLOR_GOOD)
                statusText = tr("sf_detail_yield_optimal", "Optimal")
            elseif yEff >= 70 then
                yr, yg, yb = unpack(COLOR_FAIR)
                statusText = tr("sf_pda_status_fair", "Fair")
            else
                yr, yg, yb = unpack(COLOR_POOR)
                statusText = tr("sf_pda_status_poor", "Poor")
            end
            self.detailYieldEff:setText(yEff .. "%")
            self.detailYieldEff:setTextColor(yr, yg, yb, 1.0)
            if self.detailYieldEffStatus then
                self.detailYieldEffStatus:setText(statusText)
                self.detailYieldEffStatus:setTextColor(yr, yg, yb, 1.0)
            end
        else
            self.detailYieldEff:setText("--")
            if self.detailYieldEffStatus then self.detailYieldEffStatus:setText("") end
        end
    end

    -- Rotation Foresight: read-only preview of what each candidate crop would do
    -- to this field if planted next. Writes no soil state.
    self:_populateRotationForesight(info)
    self:_refreshPlan()
end

--- Compose the plain-language effect summary for a projectRotation() result.
--- Built from the projection's own magnitudes so it always tracks the sim.
---@param proj table|nil result of soilSystem:projectRotation()
---@return string
function SoilFieldDetailDialog:_rfEffectText(proj)
    if proj == nil or proj.status == nil then
        return tr("sf_rf_effect_neutral", "no change")
    end
    local parts = {}
    if proj.fatigue then
        parts[#parts + 1] = tr("sf_rf_effect_fatigue", "x1.15 depletion")
    end
    if proj.nitrogen == "up" then
        parts[#parts + 1] = tr("sf_rf_effect_nplus", "+N")
    end
    if proj.disease == "down" then
        parts[#parts + 1] = tr("sf_rf_effect_disease_down", "less disease")
    elseif proj.disease == "up" then
        parts[#parts + 1] = tr("sf_rf_effect_disease_up", "more disease")
    end
    if #parts == 0 then
        return tr("sf_rf_effect_neutral", "no change")
    end
    return table.concat(parts, ", ")
end

--- Populate the Rotation Foresight rows for the current field.
--- Read-only: every row's status comes from soilSystem:projectRotation(), never
--- a second opinion. Shows a hint (and hides the rows) when the field has no
--- crop history yet, since the projection is undefined until a crop has grown.
---@param info table field info from getFieldInfo (provides lastCrop = live crop)
function SoilFieldDetailDialog:_populateRotationForesight(info)
    if self.detailRfCrop == nil then return end

    local COLOR_POOR, _, COLOR_GOOD = getStatusColors()
    local sfm = g_SoilFertilityManager

    local function showRows(visible)
        for i = 1, 3 do
            if self.detailRfCrop[i]   then self.detailRfCrop[i]:setVisible(visible)   end
            if self.detailRfStatus[i] then self.detailRfStatus[i]:setVisible(visible) end
            if self.detailRfEffect[i] then self.detailRfEffect[i]:setVisible(visible) end
        end
    end

    local currentCrop = info and info.lastCrop
    if not currentCrop or currentCrop == "" or sfm == nil or sfm.soilSystem == nil then
        showRows(false)
        if self.detailRfIntro then self.detailRfIntro:setVisible(false) end
        if self.detailRfHint  then self.detailRfHint:setVisible(true)   end
        return
    end

    if self.detailRfIntro then self.detailRfIntro:setVisible(true)  end
    if self.detailRfHint  then self.detailRfHint:setVisible(false)  end
    showRows(true)

    local candidates = rfPickCandidates(currentCrop, info and info.plannedCrop)

    for i = 1, 3 do
        local candidate = candidates[i]
        local cropEl, statusEl, effectEl =
            self.detailRfCrop[i], self.detailRfStatus[i], self.detailRfEffect[i]

        if candidate == nil or candidate == "" then
            if cropEl   then cropEl:setText("")   end
            if statusEl then statusEl:setText("") end
            if effectEl then effectEl:setText("") end
        else
            local ok, proj = pcall(function()
                return sfm.soilSystem:projectRotation(self._fieldId, candidate)
            end)
            if not ok then proj = nil end

            -- Crop name (localized by the engine; falls back to a title-cased raw name)
            if cropEl then
                cropEl:setText(SoilUtils.getCropDisplayName(candidate) or candidate)
            end

            -- Status word + colour (Bonus/OK/Fatigue), matching the current-rotation row
            if statusEl then
                local status = proj and proj.status
                local word, color
                if status == "Bonus" then
                    word, color = tr("sf_rf_status_bonus", "Bonus"), COLOR_GOOD
                elseif status == "Fatigue" then
                    word, color = tr("sf_rf_status_fatigue", "Fatigue"), COLOR_POOR
                else
                    word, color = tr("sf_rf_status_ok", "OK"), COLOR_DIM
                end
                statusEl:setText(word)
                statusEl:setTextColor(unpack(color))
            end

            -- Effect summary with real magnitudes
            if effectEl then
                effectEl:setText(self:_rfEffectText(proj))
            end
        end
    end
end

---@param valueEl    table|nil
---@param statusEl   table|nil
---@param value      number    0-100
---@param statusStr  string    "Good"|"Fair"|"Poor"
---@param suffix     string    "%" or ""
---@param cropTarget table|nil {min=number, opt=number} per-crop target (internal scale)
---@param level number|nil  [#1196] the crop's yield threshold (getFieldInfo.needLevels): Good from it
---@param exactValue number|nil  [#1196] the unrounded value, compared with the targets
function SoilFieldDetailDialog:_setNutrient(valueEl, statusEl, value, statusStr, suffix, cropTarget, level, exactValue)
    local COLOR_POOR, COLOR_FAIR, COLOR_GOOD = getStatusColors()
    suffix = suffix or ""
    if valueEl then
        valueEl:setText(math.floor(value + 0.5) .. suffix)
    end
    if statusEl then
        local label, color
        if cropTarget then
            -- Colour by crop-specific target rather than global thresholds
            local cmp = exactValue or value
            local s = level ~= nil and statusStr and statusStr:lower() or nil
            if s ~= nil then
                -- [#1196] getFieldInfo's word already judges the crop's yield threshold
                -- (Good from it, Poor under min(poor, level)): show that word
                if s == "good" then label, color = tr("sf_pda_status_good", "Good"), COLOR_GOOD
                elseif s == "fair" then label, color = tr("sf_pda_status_fair", "Fair"), COLOR_FAIR
                else label, color = tr("sf_pda_status_poor", "Poor"), COLOR_POOR end
            elseif cmp >= cropTarget.opt then
                label = tr("sf_pda_status_good", "Good")
                color = COLOR_GOOD
            elseif cmp >= cropTarget.min then
                label = tr("sf_pda_status_fair", "Fair")
                color = COLOR_FAIR
            else
                label = tr("sf_pda_status_poor", "Poor")
                color = COLOR_POOR
            end
            -- Append crop-optimal hint so the player knows the target
            label = label .. " (" .. tostring(cropTarget.opt) .. ")"
        else
            -- No crop planted: use global status from getFieldInfo
            local s = statusStr and statusStr:lower() or "poor"
            if s == "good" then
                label = tr("sf_pda_status_good", "Good")
                color = COLOR_GOOD
            elseif s == "fair" then
                label = tr("sf_pda_status_fair", "Fair")
                color = COLOR_FAIR
            else
                label = tr("sf_pda_status_poor", "Poor")
                color = COLOR_POOR
            end
        end
        statusEl:setText(label)
        statusEl:setTextColor(unpack(color))
    end
end

--- SF-A3: two lines under the pest row: the season's pest damage so far ("Pest damage
--- this season: about -4%") and the local pest outlook of the crop's group. Empty with
--- the pest setting off.
function SoilFieldDetailDialog:_setPestGrowthLines(info)
    local dmgEl, outEl = self.detailPestDamage, self.detailPestOutlook
    local settings = g_SoilFertilityManager and g_SoilFertilityManager.settings
    if settings and settings.pestPressure == false then
        if dmgEl then dmgEl:setText("") end
        if outEl then outEl:setText("") end
        return
    end
    if dmgEl then
        local pct = (info and info.pestDamage) or 0
        local shown = pct >= 0.05 and string.format("%.1f", pct) or "0"
        dmgEl:setText(string.format(tr("sf_pest_damage_line", "Pest damage this season: about -%s%%"), shown))
    end
    if outEl and (info == nil or info.lastCrop == nil or info.lastCrop == "") then
        outEl:setText("")   -- no crop on the field: no outlook to show
    elseif outEl then
        local band = (info and info.pestOutlook) or 1
        local word
        if band == 0 then word = tr("sf_pest_outlook_low", "low")
        elseif band == 2 then word = tr("sf_pest_outlook_high", "high")
        else word = tr("sf_pest_outlook_normal", "normal") end
        outEl:setText(string.format(tr("sf_pest_outlook_line", "Local pest outlook this year: %s"), word))
    end
end

---@param valueEl       table|nil
---@param statusEl      table|nil
---@param pressure      number    0-100
---@param activeProduct boolean   true if protection product active
--- SF-A3: the pest carry-over line under the pest row ("Pests overwintering in the
--- field: 6.0, maize pests"). Empty with the pest setting off. A carry-over below
--- PEST_CARRY.DROP_BELOW does not exist (the rules remove it), so the line says "none".
function SoilFieldDetailDialog:_setPestCarry(info)
    local el = self.detailPestCarry
    if not el then return end
    local settings = g_SoilFertilityManager and g_SoilFertilityManager.settings
    if settings and settings.pestPressure == false then
        el:setText("")
        return
    end
    local carry = info and info.pestCarry or 0
    local floor = (SoilConstants and SoilConstants.PEST_CARRY and SoilConstants.PEST_CARRY.DROP_BELOW) or 0.05
    if carry >= floor then
        local group = info.pestCarryGroup or "other"
        -- A group with no key of its own (a crop that is its own group) reads "other".
        local groupText = tr("sf_pestgroup_" .. group, tr("sf_pestgroup_other", "other crop pests"))
        el:setText(string.format(tr("sf_pestcarry_line", "Pests overwintering in the field: %s, %s"),
            string.format("%.1f", carry), groupText))
    else
        el:setText(tr("sf_pestcarry_none", "Pests overwintering in the field: none"))
    end
end

---@param valueEl       table|nil
---@param statusEl      table|nil
---@param pressure      number    0-100
---@param activeProduct boolean   true if protection product active
function SoilFieldDetailDialog:_setPressure(valueEl, statusEl, pressure, activeProduct)
    local COLOR_POOR, COLOR_FAIR, COLOR_GOOD = getStatusColors()
    if pressure == nil then
        -- Unscouted disease: show "Unscouted", no percentage or severity (would leak).
        if valueEl  then valueEl:setText(tr("sf_unscouted", "Unscouted")) end
        if statusEl then statusEl:setText("") end
        return
    end
    if valueEl then
        valueEl:setText(string.format("%.0f%%", pressure))
    end
    if statusEl then
        local label, color
        if pressure < 20 then
            label = tr("sf_pda_status_good", "Good")
            color = COLOR_GOOD
        elseif pressure < 50 then
            label = tr("sf_pda_status_fair", "Fair")
            color = COLOR_FAIR
        else
            label = tr("sf_pda_status_poor", "High")
            color = COLOR_POOR
        end
        -- If a protection product is active, add a note
        if activeProduct and pressure > 0 then
            label = label .. " *"
        end
        statusEl:setText(label)
        statusEl:setTextColor(unpack(color))
    end
end

function SoilFieldDetailDialog:_showNoData()
    if self.detailNoData then self.detailNoData:setVisible(true) end
    if self.detailPlanned then self.detailPlanned:setVisible(false) end   -- #1197
    if self.detailPlanBtn then self.detailPlanBtn:setVisible(false) end
    if self.detailFieldId then
        self.detailFieldId:setText(tr("sf_detail_no_field", "No data available."))
    end
    -- Clear urgency
    if self.detailUrgency then self.detailUrgency:setText("--") end
    -- Clear all value/status cells
    local function clear(a, b)
        if a then a:setText("--") end
        if b then b:setText("") end
    end
    clear(self.detailN,       self.detailNStatus)
    clear(self.detailP,       self.detailPStatus)
    clear(self.detailK,       self.detailKStatus)
    clear(self.detailPH,      self.detailPHStatus)
    clear(self.detailOM,      self.detailOMStatus)
    clear(self.detailWeed,    self.detailWeedStatus)
    clear(self.detailPest,    self.detailPestStatus)
    if self.detailPestCarry then self.detailPestCarry:setText("") end
    if self.detailPestDamage  then self.detailPestDamage:setText("")  end   -- SF-A3
    if self.detailPestOutlook then self.detailPestOutlook:setText("") end   -- SF-A3
    clear(self.detailDisease, self.detailDiseaseStatus)
    if self.detailInoculum then self.detailInoculum:setText("") end   -- #1210
    if self.detailLastCrop then self.detailLastCrop:setText("--") end
    if self.detailRotation  then self.detailRotation:setText("--") end
    clear(self.detailYieldEff, self.detailYieldEffStatus)

    -- Rotation Foresight rows: blank them and drop to the hint.
    if self.detailRfCrop then
        for i = 1, 3 do
            if self.detailRfCrop[i]   then self.detailRfCrop[i]:setText("")   end
            if self.detailRfStatus[i] then self.detailRfStatus[i]:setText("") end
            if self.detailRfEffect[i] then self.detailRfEffect[i]:setText("") end
        end
    end
    if self.detailRfIntro then self.detailRfIntro:setVisible(false) end
    if self.detailRfHint  then self.detailRfHint:setVisible(false)  end
end
