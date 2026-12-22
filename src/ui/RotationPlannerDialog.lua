-- =========================================================
-- Rotation Planner Dialog (in-game menu surface, Wizard #739)
-- =========================================================
-- Farm-wide summary + per-field what-if compare. Same engine as
-- FarmTablet Rotation Planner and field-detail foresight.
-- Opened from Soil PDA footer (MENU_EXTRA_2).
-- =========================================================

---@class RotationPlannerDialog
RotationPlannerDialog = RotationPlannerDialog or {}
local RotationPlannerDialog_mt = Class(RotationPlannerDialog, ScreenElement)

local SF_RP_MOD_DIR = (SoilFertilizerModDirectory or g_currentModDirectory)
RotationPlannerDialog.INSTANCE = nil
RotationPlannerDialog.xmlPath = nil

local function tr(key, fallback)
    if g_i18n ~= nil and g_i18n.hasText ~= nil and g_i18n:hasText(key) then
        local t = g_i18n:getText(key)
        if t ~= nil and t ~= "" then return t end
    end
    return fallback or key
end

function RotationPlannerDialog.new(target, customMt)
    -- MUST chain the ScreenElement constructor so GuiElement state (self.elements,
    -- etc.) is initialized; a bare setmetatable({}) leaves self.elements nil and
    -- loadGui crashes on table.insert(self.elements, rootElement) (#744).
    local self = ScreenElement.new(target, customMt or RotationPlannerDialog_mt)
    self._fieldIds = {}
    self._index = 1
    return self
end

function RotationPlannerDialog.register(modDirectory)
    if RotationPlannerDialog.INSTANCE ~= nil then return end
    SF_RP_MOD_DIR = modDirectory
    RotationPlannerDialog.xmlPath = modDirectory .. "xml/gui/RotationPlannerDialog.xml"
    RotationPlannerDialog.INSTANCE = RotationPlannerDialog.new()
    local ok, err = pcall(function()
        g_gui:loadGui(
            RotationPlannerDialog.xmlPath,
            "RotationPlannerDialog",
            RotationPlannerDialog.INSTANCE
        )
    end)
    if not ok then
        SoilLogger.error("RotationPlannerDialog: loadGui failed: %s", tostring(err))
        RotationPlannerDialog.INSTANCE = nil
    else
        SoilLogger.info("RotationPlannerDialog: registered")
    end
end

function RotationPlannerDialog.show(startFieldId)
    if RotationPlannerDialog.INSTANCE == nil then
        RotationPlannerDialog.register(SF_RP_MOD_DIR)
    end
    local inst = RotationPlannerDialog.INSTANCE
    if inst == nil then return end
    inst._startFieldId = startFieldId
    if g_gui:getIsGuiVisible() then
        g_gui:showDialog("RotationPlannerDialog")
    else
        g_gui:showGui("RotationPlannerDialog")
    end
end

function RotationPlannerDialog:onGuiSetupFinished()
    RotationPlannerDialog:superClass().onGuiSetupFinished(self)
    self.rpTitle = self:getDescendantById("rpTitle")
    self.rpFarmSummary = self:getDescendantById("rpFarmSummary")
    self.rpFieldHeader = self:getDescendantById("rpFieldHeader")
    self.rpStanding = self:getDescendantById("rpStanding")
    self.rpHint = self:getDescendantById("rpHint")
    self.rpPlan = self:getDescendantById("rpPlan")          -- #1197
    self.rpPlanBtn = self:getDescendantById("rpPlanBtn")    -- #1197
    self.rpCandCrop = {
        self:getDescendantById("rpCand1Crop"),
        self:getDescendantById("rpCand2Crop"),
        self:getDescendantById("rpCand3Crop"),
    }
    self.rpCandStatus = {
        self:getDescendantById("rpCand1Status"),
        self:getDescendantById("rpCand2Status"),
        self:getDescendantById("rpCand3Status"),
    }
    self.rpCandEffect = {
        self:getDescendantById("rpCand1Effect"),
        self:getDescendantById("rpCand2Effect"),
        self:getDescendantById("rpCand3Effect"),
    }
end

function RotationPlannerDialog:onOpen()
    RotationPlannerDialog:superClass().onOpen(self)
    self:_rebuildFieldList()
    if self._startFieldId ~= nil then
        for i, id in ipairs(self._fieldIds) do
            if id == self._startFieldId then self._index = i break end
        end
    end
    -- Prev/next are real XML footer <Button>s (onClickPrev/onClickNext), the same
    -- BoxLayout pattern the working SoilScoutDialog uses. The old setMenuButtonInfo
    -- route was a TabbedMenuFrameElement API absent on a ScreenElement dialog, so it
    -- never wired anything and the buttons did nothing (#744). ESC/Back comes from
    -- the XML buttonBack.
    self:_refresh()
end

--- #1197: the planned crop selector. One press moves to the next crop (none, each crop of the
--- start list, none) for every farmland of the shown row that the player's farm owns. The
--- server checks the sender's farm and sets each farmland; nothing is stored here.
function RotationPlannerDialog:onClickPlan()
    local fieldId = self._fieldIds[self._index]
    local sfm = g_SoilFertilityManager
    if fieldId == nil or sfm == nil or sfm.soilSystem == nil or PlannedCrop == nil then return end
    local farmId = OrganicCertification ~= nil and OrganicCertification.localActingFarmId() or nil
    local state = PlannedCrop.rowState(sfm.soilSystem, self._members and self._members[fieldId] or { fieldId }, farmId)
    if not state.canSet then return end
    PlannedCrop.request(sfm.soilSystem, state.owned, PlannedCrop.nextChoice(state.crop, PlannedCrop.options()))
    self:_refresh()
end

--- #1197: the plan line and the selector button of the shown row.
function RotationPlannerDialog:_refreshPlan(fieldId)
    local sfm = g_SoilFertilityManager
    local show, line, label = false, "", ""
    if fieldId ~= nil and sfm ~= nil and sfm.soilSystem ~= nil and PlannedCrop ~= nil then
        local farmId = OrganicCertification ~= nil and OrganicCertification.localActingFarmId() or nil
        local state = PlannedCrop.rowState(sfm.soilSystem, self._members and self._members[fieldId] or { fieldId }, farmId)
        if state.canSet then
            show = true
            line = PlannedCrop.describe(state, tr)
            label = string.format(tr("sf_planned_crop_btn", "Planned crop: %s"), PlannedCrop.choiceText(state, tr))
        end
    end
    self._planSig = line
    if self.rpPlan then self.rpPlan:setText(line); self.rpPlan:setVisible(show) end
    if self.rpPlanBtn then self.rpPlanBtn:setText(label); self.rpPlanBtn:setVisible(show) end
end

--- #1197: a plan the server changed shows without reopening the dialog.
function RotationPlannerDialog:update(dt)
    RotationPlannerDialog:superClass().update(self, dt)
    self._planClock = (self._planClock or 0) + (dt or 0)
    if self._planClock < 500 then return end
    self._planClock = 0
    local fieldId = self._fieldIds and self._fieldIds[self._index]
    local sfm = g_SoilFertilityManager
    if fieldId == nil or sfm == nil or sfm.soilSystem == nil or PlannedCrop == nil then return end
    local farmId = OrganicCertification ~= nil and OrganicCertification.localActingFarmId() or nil
    local state = PlannedCrop.rowState(sfm.soilSystem, self._members and self._members[fieldId] or { fieldId }, farmId)
    if (state.canSet and PlannedCrop.describe(state, tr) or "") ~= (self._planSig or "") then self:_refreshPlan(fieldId) end
end

function RotationPlannerDialog:onClickBack()
    g_gui:closeDialogByName("RotationPlannerDialog")
end

function RotationPlannerDialog:onClickPrev()
    self:_step(-1)
end

function RotationPlannerDialog:onClickNext()
    self:_step(1)
end

function RotationPlannerDialog:_step(delta)
    if #self._fieldIds == 0 then return end
    self._index = self._index + delta
    if self._index < 1 then self._index = #self._fieldIds end
    if self._index > #self._fieldIds then self._index = 1 end
    self:_refresh()
end

--- BUILD 19:23 (George CLOSED DESIGN 19:12): the stepper walks block LEADS (RfPdaSoilMerge
--- .buildGroups, Soil's own module, direct call); _members[lead] holds every farmland id of the
--- block and _allIds every real farmland id, so the rotation cache and the farm summary stay
--- per farmland id (RotationPlannerData.cacheForFields is never fed a merged id).
function RotationPlannerDialog:_rebuildFieldList()
    self._fieldIds = {}
    self._allIds = {}
    self._members = {}
    local sfm = g_SoilFertilityManager or (g_currentMission and g_currentMission.soilFertilityManager)
    local soil = sfm and sfm.soilSystem
    if soil == nil or soil.fieldData == nil then return end
    for fieldId, _ in pairs(soil.fieldData) do
        if type(fieldId) == "number" and fieldId > 0 then
            self._allIds[#self._allIds + 1] = fieldId
        end
    end
    table.sort(self._allIds)
    local groups = nil
    if RfPdaSoilMerge ~= nil and type(RfPdaSoilMerge.buildGroups) == "function" then
        local ok, built = pcall(RfPdaSoilMerge.buildGroups, self._allIds)
        if ok and type(built) == "table" then
            groups = built
        end
    end
    if groups ~= nil then
        for _, g in ipairs(groups) do
            if g.fieldId ~= nil then
                self._fieldIds[#self._fieldIds + 1] = g.fieldId
                self._members[g.fieldId] = g.memberIds or { g.fieldId }
            end
        end
    else
        for _, fieldId in ipairs(self._allIds) do
            self._fieldIds[#self._fieldIds + 1] = fieldId
            self._members[fieldId] = { fieldId }
        end
    end
    table.sort(self._fieldIds)
    if self._index < 1 or self._index > #self._fieldIds then self._index = 1 end
end

function RotationPlannerDialog:_refresh()
    if RotationPlannerData == nil then return end
    local ids = self._fieldIds
    -- BUILD 19:23: the rotation cache and the farm summary run over every real farmland id;
    -- only the stepper (ids) walks block leads.
    local allIds = self._allIds or ids
    local cache = RotationPlannerData.cacheForFields(allIds)

    local bonusN, fatigueN, okN, unknownN = 0, 0, 0, 0
    for _, id in ipairs(allIds) do
        local info = cache.byId[id]
        local _, kind = RotationPlannerData.standingLine(info)
        if kind == "bonus" then bonusN = bonusN + 1
        elseif kind == "fatigue" then fatigueN = fatigueN + 1
        elseif kind == "ok" then okN = okN + 1
        else unknownN = unknownN + 1 end
    end
    if self.rpFarmSummary then
        self.rpFarmSummary:setText(string.format(
            tr("sf_rp_farm_summary", "%d fields · Bonus %d · OK %d · Fatigue %d · Unknown %d"),
            #allIds, bonusN, okN, fatigueN, unknownN
        ))
    end

    local fieldId = ids[self._index]
    self:_refreshPlan(fieldId)
    if fieldId == nil then
        if self.rpFieldHeader then self.rpFieldHeader:setText(tr("sf_rp_no_fields", "No fields")) end
        if self.rpStanding then self.rpStanding:setText("") end
        for i = 1, 3 do
            if self.rpCandCrop[i] then self.rpCandCrop[i]:setText("") end
            if self.rpCandStatus[i] then self.rpCandStatus[i]:setText("") end
            if self.rpCandEffect[i] then self.rpCandEffect[i]:setText("") end
        end
        return
    end

    if self.rpFieldHeader then
        local members = self._members and self._members[fieldId] or nil
        if members ~= nil and #members > 1 and RfPdaSoilMerge ~= nil and type(RfPdaSoilMerge.shortLabel) == "function" then
            -- A block: "Field 86-87  (3 / 9)" via the merge label (fallback-only key).
            self.rpFieldHeader:setText(string.format(
                tr("sf_rp_field_header_block", "Field %s  (%d / %d)"),
                RfPdaSoilMerge.shortLabel(members), self._index, #ids
            ))
        else
            self.rpFieldHeader:setText(string.format(
                tr("sf_rp_field_header", "Field #%d  (%d / %d)"),
                fieldId, self._index, #ids
            ))
        end
    end

    local info = cache.byId[fieldId]
    local line = RotationPlannerData.standingLine(info)
    if self.rpStanding then self.rpStanding:setText(line) end

    local current = info and info.lastCrop
    if current == nil or current == "" then
        for i = 1, 3 do
            if self.rpCandCrop[i] then self.rpCandCrop[i]:setText("") end
            if self.rpCandStatus[i] then self.rpCandStatus[i]:setText("") end
            if self.rpCandEffect[i] then self.rpCandEffect[i]:setText("") end
        end
        if self.rpHint then
            self.rpHint:setText(tr("sf_rp_hint_no_history",
                "No crop history yet on this field. Grow a crop before comparing."))
        end
        return
    end

    if self.rpHint then
        self.rpHint:setText(tr("sf_rp_hint",
            "Same candidates as the field-detail foresight. Read-only; nothing is planted."))
    end

    local candidates = RotationPlannerData.pickCandidates(current, cache and cache.soil, info and info.plannedCrop)
    for i = 1, 3 do
        local cand = candidates[i]
        if cand == nil then
            if self.rpCandCrop[i] then self.rpCandCrop[i]:setText("") end
            if self.rpCandStatus[i] then self.rpCandStatus[i]:setText("") end
            if self.rpCandEffect[i] then self.rpCandEffect[i]:setText("") end
        else
            local proj = RotationPlannerData.project(cache, fieldId, cand)
            local word = RotationPlannerData.statusWord(proj and proj.status)
            if self.rpCandCrop[i] then
                self.rpCandCrop[i]:setText(RotationPlannerData.cropLabel(cand))
            end
            if self.rpCandStatus[i] then self.rpCandStatus[i]:setText(word) end
            if self.rpCandEffect[i] then
                self.rpCandEffect[i]:setText(RotationPlannerData.effectText(proj))
            end
        end
    end
end
