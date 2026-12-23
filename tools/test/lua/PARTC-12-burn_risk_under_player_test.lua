-- PARTC-12-burn_risk_under_player_test.lua
--
-- Part C fault 9 (guide shoot): the amendment-burn-risk warning appeared over fresh stubble.
--
-- isAmendmentBurnRisk already exempts a cut state, and that exemption is correct:
-- FieldState.growthState comes from the engine's own
-- getGrowthStateByDensityState (FruitTypeDesc.lua:822-829), which returns the
-- growth state in the SAME key space as cutStates (populated beside cutState at
-- FruitTypeDesc.lua:234-237), so there is no off-by-one and getIsCut reads
-- cutStates[growthState] the same way.
--
-- The fault was WHERE the crop was read. getFieldInfo sampled the field polygon
-- centroid only - one point for the whole field. On a part-harvested field the
-- centroid can still carry the standing crop while the player/controlled vehicle
-- root is on stubble, so the cut state that exempts the burn was never tested.
-- The burn risk is now read at the caller's supplied position. The HUD and panel
-- currently supply a player/vehicle root point, not the implement working area;
-- the centroid remains authoritative for whole-field crop and nitrogen decisions.
--
-- THE ENTRY POINT is the real SoilFertilitySystem.new + scanFields + getFieldInfo.
-- The ground is position-keyed, so "centroid" and "under the player/vehicle root" can disagree -
-- which is the whole point, and is what a single shared ground table cannot show.
--
-- Groups:
--   A  the warning still fires on a standing crop (control: the fix must not mute it)
--   B  stubble at the queried player/vehicle-root point no longer takes the centroid's standing crop
--   C  the centroid stays the answer when no position is asked about
--   D  a position that is not this field, or carries no fruit, falls back
--   F  the HUD keeps field averages and reads burn risk at the player/vehicle root
--   I  the native FIELD INFO hook overlays that same point answer without changing field averages
--
-- Group F drives the real SoilHUD:refreshFieldData: the HUD deliberately reads the FIELD
-- average for its bars (#555) and never passes a position to getFieldInfo, so the guarded
-- read alone would not have reached it. It overlays only the burn answer.
--
-- What this does NOT prove: the native game's actual density result at those coordinates or
-- live display timing. The hook's box injection is driven here; actual engine reads remain a
-- native check.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, src/ui/SoilHUD.lua, src/ui/SoilSmartSensorPanel.lua

SoilLogger.debug   = function() end
SoilLogger.info    = function() end
SoilLogger.warning = function() end

FruitType = FruitType or { UNKNOWN = 0 }
FieldGroundType = FieldGroundType or { NONE = 0 }

-- ── the crop, as FruitTypeDesc builds it ─────────────────────────────────────
-- cutStates and cutState are set together from the same isCut foliage state
-- (FruitTypeDesc.lua:234-237), so state 8 is the stubble and 6-7 are harvest ready.
local WHEAT = {
    index = 1,
    name = "WHEAT",
    cutState = 8,
    cutStates = { [8] = true },
    minHarvestingGrowthState = 6,
    maxHarvestingGrowthState = 7,
    witheredState = 9,
    yieldScales = {},
}

-- ── ground keyed by position, so the centroid and the player can disagree ────
-- key is "x:z"; a position absent from the table carries no fruit at all.
local GROUND = {}
local function groundKey(x, z) return tostring(x) .. ":" .. tostring(z) end
local function setGround(x, z, growthState, farmlandId)
    GROUND[groundKey(x, z)] = { growthState = growthState, farmlandId = farmlandId or 7 }
end

local CENTROID_X, CENTROID_Z = 50, 50

-- ── the engine's FieldState (FieldState.lua:18-39, :86-120 modelled) ─────────
FieldState = {}
local FieldState_mt = { __index = FieldState }
function FieldState.new()
    local self = setmetatable({}, FieldState_mt)
    self.isValid         = false
    self.fruitTypeIndex  = FruitType.UNKNOWN
    self.growthState     = 0
    self.lastGrowthState = 0
    self.groundType      = FieldGroundType.NONE
    return self
end
function FieldState:update(wx, wz)
    local g = GROUND[groundKey(wx, wz)]
    if g == nil then
        -- off the field, a headland or a gateway: no fruit here
        self.isValid        = false
        self.fruitTypeIndex = FruitType.UNKNOWN
        self.growthState    = 0
        return
    end
    self.isValid        = true
    self.fruitTypeIndex = WHEAT.index
    self.growthState    = g.growthState
end

-- ── the field, the farmland, the managers ───────────────────────────────────
local function buildWorld()
    GROUND = {}
    g_fruitTypeManager = {
        getFruitTypeByIndex = function(_, i) return i == WHEAT.index and WHEAT or nil end,
        getFruitTypeByName  = function(_, n)
            return tostring(n):upper() == "WHEAT" and WHEAT or nil
        end,
    }
    local farmland = { id = 7, areaInHa = 1.0 }
    function farmland:getId() return self.id end
    local fsField = { farmland = farmland, areaHa = 1.0,
                      posX = CENTROID_X, posZ = CENTROID_Z,
                      getDensityMapPolygon = function() return "field7-polygon" end }
    function fsField:getId() return self.farmland:getId() end
    g_fieldManager = { fields = { fsField }, farmlandIdFieldMapping = { [7] = fsField } }
    g_farmlandManager = {
        farmlands = { [7] = farmland },
        getFarmlandById = function(_, id) return id == 7 and farmland or nil end,
        getFarmlandOwner = function(_, id) return id == 7 and 1 or 0 end,
        -- the farmland under a point: taken from the same position-keyed ground,
        -- defaulting to this field so only the cases that mean to differ do
        getFarmlandIdAtWorldPosition = function(_, x, z)
            local g = GROUND[groundKey(x, z)]
            return g ~= nil and g.farmlandId or 7
        end,
    }
    g_farmManager = { getFarmById = function() return nil end }
    g_server = {}

    local settings = Settings.new(nil)
    settings.save = function() end
    local sys = SoilFertilitySystem.new(settings)
    sys:scanFields()
    g_SoilFertilityManager = { settings = settings, soilSystem = sys }
    return sys
end

-- Reads the field the way the HUD does, from a position, and reports the three
-- things the fault was about.
local function readAt(sys, x, z)
    local ok, info = pcall(function() return sys:getFieldInfo(7, x, z) end)
    if not ok then return nil, tostring(info) end
    return info, nil
end

-- ============================================================
-- A. CONTROL: a standing crop still raises the warning
-- ============================================================
do
    local sys = buildWorld()
    -- harvest-ready wheat on the centroid AND at the queried point
    setGround(CENTROID_X, CENTROID_Z, 6)
    setGround(10, 10, 6)

    local info, err = readAt(sys, 10, 10)
    T.ok("A1 getFieldInfo ran: " .. tostring(err), info ~= nil)
    T.ok("A1 the field was found at all", info ~= nil and info.fieldArea ~= nil)
    T.eq("A2 CONTROL a standing crop still raises burn risk",
        info and info.amendBurnRisk, true)
    -- getFieldInfo reports the resolved crop as lastCrop (line 9380), which is the
    -- live crop when one was detected and the sown/previous crop otherwise.
    T.eq("A3 and the crop is named", info and info.lastCrop, "WHEAT")
    T.eq("A4 field-level growth state remains the centroid", info and info.growthState, 6)
end

-- ============================================================
-- B. The fault: stubble at the queried point, standing crop at the centroid
-- ============================================================
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)   -- centroid: still standing wheat
    setGround(10, 10, WHEAT.cutState)      -- queried root point: cut stubble

    local info, err = readAt(sys, 10, 10)
    T.ok("B1 getFieldInfo ran: " .. tostring(err), info ~= nil)
    T.eq("B2 field-level growth state remains the standing centroid crop",
        info and info.growthState, 6)
    T.eq("B3 so no burn risk is claimed over stubble", info and info.amendBurnRisk, false)
end

-- The same field read from the standing part still warns, in the same session:
-- the answer follows the ground, it is not a one-way latch.
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)
    setGround(10, 10, WHEAT.cutState)
    setGround(80, 80, 6)

    local stubble = readAt(sys, 10, 10)
    local standing = readAt(sys, 80, 80)
    T.eq("B4 stubble end: no risk", stubble and stubble.amendBurnRisk, false)
    T.eq("B5 standing end of the SAME field: risk", standing and standing.amendBurnRisk, true)
end

-- A withered crop at the queried point is exempt too, by the same read.
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)
    setGround(10, 10, WHEAT.witheredState)
    local info = readAt(sys, 10, 10)
    T.eq("B6 withered at the queried point is exempt", info and info.amendBurnRisk, false)
end

-- ============================================================
-- C. No position asked about: the centroid is still the answer
-- ============================================================
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)
    setGround(10, 10, WHEAT.cutState)

    local info, err = readAt(sys, nil, nil)
    T.ok("C1 a whole-field read runs: " .. tostring(err), info ~= nil)
    T.eq("C2 it reports the centroid's standing crop", info and info.growthState, 6)
    T.eq("C3 and still raises the risk", info and info.amendBurnRisk, true)
end

-- ============================================================
-- D. A position that cannot be trusted falls back to the centroid
-- ============================================================
do
    -- D1: the point is on the NEIGHBOUR's farmland, so its crop is not this field's.
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)
    GROUND[groundKey(10, 10)] = { growthState = WHEAT.cutState, farmlandId = 9 }

    local info = readAt(sys, 10, 10)
    T.eq("D1 a point on another farmland does not speak for this field",
        info and info.growthState, 6)
    T.eq("D1 so the centroid's risk stands", info and info.amendBurnRisk, true)
end
do
    -- D2: the point carries no fruit at all (headland, gateway) - fall back.
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)
    -- (10,10) deliberately left out of GROUND

    local info = readAt(sys, 10, 10)
    T.eq("D2 a point with no fruit falls back to the centroid",
        info and info.growthState, 6)
    T.eq("D2 and the risk stands", info and info.amendBurnRisk, true)
end
do
    -- D3: nothing anywhere - no crop, no risk, and no error.
    local sys = buildWorld()
    local info, err = readAt(sys, 10, 10)
    T.ok("D3 a bare field reads without error: " .. tostring(err), info ~= nil)
    T.ok("D3 no crop is claimed", info == nil or info.growthState == nil)
    T.ok("D3 and no burn risk", info == nil or info.amendBurnRisk ~= true)
end

-- ============================================================
-- E. The helper itself
-- ============================================================
do
    local sys = buildWorld()
    setGround(10, 10, 6)
    T.ok("E1 nil coordinates read nothing", sys:_readFieldStateAt(nil, nil) == nil)
    T.ok("E2 a position with no fruit reads nothing", sys:_readFieldStateAt(99, 99) == nil)
    local st = sys:_readFieldStateAt(10, 10)
    T.ok("E3 a position with a crop reads a state", st ~= nil)
    T.eq("E3 at the right growth state", st and st.growthState, 6)
end

-- ============================================================
-- F. The HUD: field-average bars, burn answer at player/vehicle root
-- ============================================================
g_i18n = g_i18n or {}
g_i18n.getText = function(_, key) return key end
g_i18n.hasText = function() return true end

local function hudAt(sys, x, z)
    g_SoilFertilityManager.soilSystem = sys
    local hud = setmetatable({}, { __index = SoilHUD })
    hud.detectCurrentFieldId = function() return 7, x, z end
    local ok, err = pcall(hud.refreshFieldData, hud)
    return hud, ok, err
end

do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)        -- centroid: still standing wheat
    setGround(10, 10, WHEAT.cutState)           -- player on fresh stubble
    setGround(80, 80, 6)                        -- the standing end of the same field

    local hud, ok, err = hudAt(sys, 10, 10)
    T.ok("F0 [reached: the real refreshFieldData ran] " .. tostring(err), ok)
    T.ok("F0 it cached field info for field 7",
        hud.cachedFieldInfo ~= nil and hud.cachedFieldInfo.fieldId == 7)
    T.eq("F1 the field-level answer (centroid) is the standing crop's risk",
        sys:getFieldInfo(7).amendBurnRisk, true)
    T.eq("F2 but over fresh stubble the HUD reports no burn risk",
        hud.cachedFieldInfo and hud.cachedFieldInfo.amendBurnRisk, false)

    local hudStanding = hudAt(sys, 80, 80)
    T.eq("F3 on the standing end of the SAME field the HUD still warns",
        hudStanding.cachedFieldInfo and hudStanding.cachedFieldInfo.amendBurnRisk, true)
    T.eq("F4 the bars stay field-average: same nitrogen as the whole-field read",
        hud.cachedFieldInfo and hud.cachedFieldInfo.nitrogen and hud.cachedFieldInfo.nitrogen.value,
        sys:getFieldInfo(7).nitrogen.value)
end

-- The current lookup intentionally samples the vehicle/player root. A spreader
-- root can be elsewhere; this regression prevents the help text from claiming
-- boom or work-area precision that this path does not read.
do
    buildWorld()
    local savedPlayer, savedMission, savedTranslation = g_localPlayer, g_currentMission, getWorldTranslation
    local vehicle = { rootNode = 101 }
    local spreader = { rootNode = 202 }
    local nodes = {
        [101] = { 10, 20, 30 },
        [202] = { 80, 90, 100 },
        [303] = { 40, 50, 60 },
    }
    local lookedUpX, lookedUpZ
    getWorldTranslation = function(node)
        local p = nodes[node]
        return p[1], p[2], p[3]
    end
    g_fieldManager.getFieldAtWorldPosition = function(_, x, z)
        lookedUpX, lookedUpZ = x, z
        return g_fieldManager.fields[1]
    end
    g_localPlayer = {
        getIsInVehicle = function() return true end,
        getCurrentVehicle = function() return vehicle end,
        rootNode = 303,
    }
    g_currentMission = { controlledVehicle = vehicle }
    local hud = setmetatable({}, { __index = SoilHUD })
    local fieldId, x, z = hud:detectCurrentFieldId()
    T.eq("H1 controlled field resolves", fieldId, 7)
    T.eq("H1 vehicle sample x comes from vehicle root", x, 10)
    T.eq("H1 vehicle sample z comes from vehicle root", z, 30)
    T.eq("H1 field lookup sees vehicle root x", lookedUpX, 10)
    T.eq("H1 field lookup sees vehicle root z", lookedUpZ, 30)
    T.ok("H1 spreader root is distinct from the sample", spreader.rootNode ~= vehicle.rootNode)

    g_localPlayer = { getIsInVehicle = function() return false end, rootNode = 303 }
    local footId, footX, footZ = hud:detectCurrentFieldId()
    T.eq("H2 on-foot field resolves", footId, 7)
    T.eq("H2 on-foot sample x comes from player root", footX, 40)
    T.eq("H2 on-foot sample z comes from player root", footZ, 60)
    g_localPlayer, g_currentMission, getWorldTranslation = savedPlayer, savedMission, savedTranslation
end

-- the overlay works both ways: stubble at the centroid, standing crop at the queried point
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, WHEAT.cutState)
    setGround(80, 80, 6)
    T.eq("F5 CONTROL the field-level answer is no risk when the centroid is stubble",
        sys:getFieldInfo(7).amendBurnRisk, false)
    local hud = hudAt(sys, 80, 80)
    T.eq("F5 standing at the player/vehicle-root point: the HUD warns",
        hud.cachedFieldInfo and hud.cachedFieldInfo.amendBurnRisk, true)
end

-- a position that cannot speak for the field keeps the field-level answer
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)
    GROUND[groundKey(10, 10)] = { growthState = WHEAT.cutState, farmlandId = 9 }
    local neighbour = hudAt(sys, 10, 10)
    T.eq("F6 a point on another farmland keeps the field-level warning",
        neighbour.cachedFieldInfo and neighbour.cachedFieldInfo.amendBurnRisk, true)

    local noFruit = hudAt(sys, 99, 99)
    T.eq("F7 a point with no fruit keeps the field-level warning",
        noFruit.cachedFieldInfo and noFruit.cachedFieldInfo.amendBurnRisk, true)

    local noPos = hudAt(sys, nil, nil)
    T.ok("F8 [reached: no position] " , noPos.cachedFieldInfo ~= nil)
    T.eq("F8 no position keeps the field-level warning",
        noPos.cachedFieldInfo and noPos.cachedFieldInfo.amendBurnRisk, true)
end

-- the helper's own contract: nil means "cannot tell", never "safe"
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)
    setGround(10, 10, WHEAT.cutState)
    setGround(80, 80, 6)
    T.eq("F9 stubble point: false", sys:getAmendBurnRiskAt(7, 10, 10), false)
    T.eq("F9 standing point: true", sys:getAmendBurnRiskAt(7, 80, 80), true)
    T.eq("F9 no position: nil", sys:getAmendBurnRiskAt(7, nil, nil), nil)
    T.eq("F9 no fruit under the point: nil", sys:getAmendBurnRiskAt(7, 99, 99), nil)
    T.eq("F9 asked about a different field than the point is on: nil",
        sys:getAmendBurnRiskAt(8, 10, 10), nil)
end

-- a stand-in soil system without the helper must not break the HUD refresh
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)
    local real = sys
    local stub = { getFieldInfo = function(_, id, x, z) return real:getFieldInfo(id, x, z) end }
    local hud, ok, err = hudAt(stub, 10, 10)
    T.ok("F10 a system without getAmendBurnRiskAt still refreshes: " .. tostring(err), ok)
    T.eq("F10 and keeps the field-level answer",
        hud.cachedFieldInfo and hud.cachedFieldInfo.amendBurnRisk, true)
end

-- ============================================================
-- G. Asymmetric positions: x and z must reach the read in the right order.
-- Every point above has x == z, which cannot tell the two apart.
-- ============================================================
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)
    setGround(20, 60, WHEAT.cutState)    -- stubble
    setGround(60, 20, 6)                 -- standing crop, the mirror point

    local stubble = readAt(sys, 20, 60)
    T.eq("G1 read at (20,60) retains centroid growth state", stubble and stubble.growthState, 6)
    local standing = readAt(sys, 60, 20)
    T.eq("G2 mirror read (60,20) retains centroid growth state", standing and standing.growthState, 6)
    T.eq("G3 helper: stubble at (20,60) is no risk", sys:getAmendBurnRiskAt(7, 20, 60), false)
    T.eq("G4 helper: the mirror point (60,20) is a risk", sys:getAmendBurnRiskAt(7, 60, 20), true)

    local hudA = hudAt(sys, 20, 60)
    T.eq("G5 the HUD at (20,60) shows no burn risk",
        hudA.cachedFieldInfo and hudA.cachedFieldInfo.amendBurnRisk, false)
    local hudB = hudAt(sys, 60, 20)
    T.eq("G6 the HUD at (60,20) shows the burn risk",
        hudB.cachedFieldInfo and hudB.cachedFieldInfo.amendBurnRisk, true)
end

-- The native FIELD INFO hook must apply the same local warning that Soil Monitor
-- gets from refreshFieldData. Before this wiring, it resolved the root position
-- to a field id but called getFieldInfo(fieldId) only, leaving the field-centre
-- crop's risk in the native row even when the sampled root stood on stubble.
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6) -- standing at the field centre
    setGround(20, 60, WHEAT.cutState)   -- stubble at the sampled root
    setGround(60, 20, 6)                -- standing at another point in the same field

    local savedUpdater, savedPlayer, savedTranslation = PlayerHUDUpdater, g_localPlayer, getWorldTranslation
    local root, x, z = 701, 20, 60
    getWorldTranslation = function(node)
        if node ~= root then error("unexpected native field-info node") end
        return x, 0, z
    end
    g_localPlayer = {
        rootNode = root,
        getCurrentVehicle = function() return nil end,
        getIsInVehicle = function() return false end,
    }
    PlayerHUDUpdater = { fieldAddFarmland = function() end, fieldAddField = function() end }

    local seen = {}
    g_SoilFertilityManager.soilHUD = {
        buildFieldInfoLines = function(_, info)
            seen[#seen + 1] = info.amendBurnRisk
            if info.amendBurnRisk == true then
                return { { group = "late", label = "Amend. burn risk", value = "Yes" } }
            end
            return {}
        end,
    }
    local hm = HookManager.new()
    hm.getFieldIdAtWorldPosition = function(_, px, pz)
        return px == x and pz == z and 7 or nil
    end
    T.ok("I0 [reached] the real native field-info hooks install", hm:installNativeFieldInfoHook())

    local function readNativeRisk()
        local rows = {}
        local box = { addLine = function(_, label, value) rows[#rows + 1] = { label = label, value = value } end }
        PlayerHUDUpdater.fieldAddField({}, { fieldId = 7 }, box)
        for _, row in ipairs(rows) do
            if row.label == "Amend. burn risk" then return row.value end
        end
        return nil
    end

    T.eq("I1 native Field Info suppresses centroid risk over sampled stubble", readNativeRisk(), nil)
    T.eq("I1 local stubble result reaches the row builder", seen[#seen], false)
    x, z = 60, 20
    T.eq("I2 native Field Info retains the warning on standing crop", readNativeRisk(), "Yes")
    T.eq("I2 local standing result reaches the row builder", seen[#seen], true)
    x, z = 99, 99 -- no local fruit evidence: retain the field-level fallback
    T.eq("I3 unknown local ground keeps the existing field-level warning", readNativeRisk(), "Yes")
    T.eq("I3 unavailable local result stays nil for fallback", seen[#seen], true)

    PlayerHUDUpdater, g_localPlayer, getWorldTranslation = savedUpdater, savedPlayer, savedTranslation
end

-- J. Smart Sensors asks for local nutrients on every draw. It has no burn row.
do
    local sys = buildWorld()
    setGround(CENTROID_X, CENTROID_Z, 6)
    setGround(20, 60, WHEAT.cutState)
    local oldTranslation, oldUpdate = getWorldTranslation, FieldState.update
    getWorldTranslation = function() return 20, 0, 60 end
    g_farmlandManager.getFarmlandAtWorldPosition = function() return g_farmlandManager.farmlands[7] end
    local pointReads = 0
    FieldState.update = function(self, x, z)
        if x == 20 and z == 60 then pointReads = pointReads + 1 end
        return oldUpdate(self, x, z)
    end
    local getInfo, sampleX, sampleZ = sys.getFieldInfo
    sys.getFieldInfo = function(self, id, x, z, ...)
        sampleX, sampleZ = x, z
        return getInfo(self, id, x, z, ...)
    end
    local panel = SoilSmartSensorPanel.new(sys, {})
    local id, info
    for i = 1, 10 do id, info = panel:getFieldData({ rootNode = 202 }) end
    T.ok("J1 the sensor still gets field data", id == 7 and info and info.nitrogen ~= nil)
    T.ok("J1 local zone coordinates retained", sampleX == 20 and sampleZ == 60)
    T.eq("J2 ten sensor refreshes need no positional crop reads", pointReads, 0)
    pointReads = 0
    T.eq("J3 a warning caller still sees stubble", sys:getFieldInfo(7, 20, 60).amendBurnRisk, false)
    T.eq("J4 a warning caller samples the crop once", pointReads, 1)
    getWorldTranslation, FieldState.update = oldTranslation, oldUpdate
end

T.summary()
