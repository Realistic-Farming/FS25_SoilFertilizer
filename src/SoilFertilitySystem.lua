-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Core Simulation
-- =========================================================
-- Per-field N/P/K/pH/OM tracking: depletion on harvest,
-- restoration on fertilizer, rain leaching, seasonal effects,
-- and fallow recovery.
-- =========================================================
-- Author: TisonK
-- =========================================================

do
---@class SoilFertilitySystem
SoilFertilitySystem = SoilFertilitySystem or {}
local SoilFertilitySystem_mt = Class(SoilFertilitySystem)

-- [perf] Milliseconds of wall clock one update() call spends on the daily batch, and the same
-- while the batch of a late day drains (a new day arrived before the day before it finished).
SoilFertilitySystem.DAILY_BUDGET_MS       = 1.0
SoilFertilitySystem.DAILY_DRAIN_BUDGET_MS = 2.0

-- Private per-system use-site witness. It never removes or proxies row keys.
local chemicalUseActive=setmetatable({}, {__mode="k"})
local function chemicalUseSame(a,b)
    return type(a)=="number" and type(b)=="number" and a==a and b==b
        and a~=math.huge and b~=math.huge and a~=-math.huge and b~=-math.huge
        and math.abs(a-b)<=1e-9*math.max(1,math.abs(a),math.abs(b))
end
function SoilFertilitySystem._beginChemicalUse(system,fieldId)
    local manager=g_SoilFertilityManager
    local field=type(system)=="table" and type(system.fieldData)=="table" and system.fieldData[fieldId] or nil
    if type(manager)~="table" or manager.soilSystem~=system or type(field)~="table"
        or chemicalUseActive[system]~=nil then return nil end
    local token={}
    chemicalUseActive[system]={token=token,manager=manager,fieldId=fieldId,field=field,
        mission=g_currentMission}
    return token
end
local function chemicalUseSite(system,fieldId,field,kind,area,effective,entry,spent,reduction)
    local state=chemicalUseActive[system]
    if state==nil then return true end
    if state.site~=nil or state.manager~=g_SoilFertilityManager or state.manager.soilSystem~=system
        or state.mission~=g_currentMission or state.fieldId~=fieldId or state.field~=field
        or type(system.fieldData)~="table" or system.fieldData[fieldId]~=field
        or type(entry)~="table" or type(area)~="number" or area~=area or area==math.huge or area<=0
        or type(effective)~="number" or effective~=effective or effective==math.huge or effective<0
        or type(spent)~="number" or spent~=spent or spent==math.huge or spent<0
        or type(reduction)~="number" or reduction~=reduction or reduction==math.huge or reduction<0 then
        state.invalid=true;return false
    end
    local property=kind=="insecticide" and "pestPressure" or "diseasePressure"
    local setting=kind=="insecticide" and "pestPressure" or "diseasePressure"
    if type(system.settings)~="table" then state.invalid=true;return false end
    state.site={kind=kind,area=area,effective=effective,entry=entry,day=entry.day,
        spent=spent,reduction=reduction,pressure=field[property],property=property,
        settings=system.settings,setting=setting,pressureEnabled=not not system.settings[setting]}
    return true
end
local function chemicalPressureUse(system,fieldId,field,kind,reduction)
    local state=chemicalUseActive[system]
    if state==nil then return true end
    local site=state.site
    local daily=kind=="insecticide" and system.insecticideDailyApplied or system.fungicideDailyApplied
    local env=state.mission and state.mission.environment
    if state.invalid or type(site)~="table" or site.kind~=kind
        or state.manager~=g_SoilFertilityManager or state.manager.soilSystem~=system
        or state.mission~=g_currentMission or state.fieldId~=fieldId
        or system.settings~=site.settings or (not not system.settings[site.setting])~=site.pressureEnabled
        or state.field~=field or system.fieldData[fieldId]~=field
        or type(daily)~="table" or daily[fieldId]~=site.entry
        or site.entry.day~=site.day or not chemicalUseSame(site.entry.applied,site.spent+site.reduction)
        or (env and env.currentDay or 0)~=site.day
        or site.reduction~=reduction or field[site.property]~=site.pressure then
        state.invalid=true;return false
    end
    state.pressureStarted=true
    return true
end
function SoilFertilitySystem._endChemicalUse(system,token)
    local state=chemicalUseActive[system]
    if type(state)~="table" or state.token~=token then return nil,"TOKEN" end
    chemicalUseActive[system]=nil
    local site=state.site
    if state.invalid then return nil,"INVALID" end
    if type(site)~="table" then return nil,"NO_SITE" end
    if state.manager~=g_SoilFertilityManager then return nil,"MANAGER" end
    if state.manager.soilSystem~=system then return nil,"SYSTEM" end
    if state.mission~=g_currentMission then return nil,"MISSION" end
    if type(system.fieldData)~="table" or system.fieldData[state.fieldId]~=state.field then return nil,"ROW" end
    if system.settings~=site.settings or (not not system.settings[site.setting])~=site.pressureEnabled then return nil,"SETTINGS" end
    if site.reduction>0 and site.pressureEnabled and state.pressureStarted~=true then return nil,"NO_PRESSURE_WRITE" end
    local daily=site.kind=="insecticide" and system.insecticideDailyApplied or system.fungicideDailyApplied
    local env=state.mission and state.mission.environment
    if type(daily)~="table" or daily[state.fieldId]~=site.entry
        or site.entry.day~=site.day or not chemicalUseSame(site.entry.applied,site.spent+site.reduction)
        or (env and env.currentDay or 0)~=site.day then return nil,"CAP" end
    local expected=site.pressureEnabled and math.max(0,(site.pressure or 0)-site.reduction) or site.pressure
    if not chemicalUseSame(state.field[site.property],expected) then return nil,"PRESSURE" end
    return {area=site.area,effective=site.effective,spent=site.spent,reduction=site.reduction,pressure=site.pressure,
        kind=site.kind,field=state.field,pressureEnabled=site.pressureEnabled}
end

local COVERAGE_MILESTONES = { 0.10, 0.25, 0.50, 0.75, 1.0 }

-- CD-9: Mode of Action → FRAC group mapping for resistance tracking.
-- Physical fungicides only (generic FUNGICIDE has no MOA).
-- SULFUR and COPPER_HYDROXIDE are natural/bio (lower max resistance).
local MODE_FOR_FILLTYPE = {
    PROPICONAZOLE      = "3",   -- FRAC 3  (triazole)
    TEBUCONAZOLE       = "3",   -- FRAC 3  (triazole)
    AZOXYSTROBIN       = "11",  -- FRAC 11 (strobilurin)
    BOSCALID           = "7",   -- FRAC 7  (SDHI)
    MANCOZEB           = "M3",  -- FRAC M3 (dithiocarbamate)
    METALAXYL          = "4",   -- FRAC 4  (phenylamide)
    SULFUR             = "M2",  -- FRAC M2 (inorganic, natural)
    COPPER_HYDROXIDE   = "M1",  -- FRAC M1 (inorganic, natural)
}

-- Set of natural/bio fungicide names (lower max resistance).
local NATURAL_FUNGICIDE_NAMES = {
    SULFUR = true,
    COPPER_HYDROXIDE = true,
}

-- Resolve a 1-5 setting index to its TUNING LUT value.
-- Falls back to the index-3 value (the baseline) if the LUT is missing.
local function getTuningMult(settings, settingId, lutKey)
    local idx = (settings and settings[settingId]) or 3
    local lut = SoilConstants.TUNING and SoilConstants.TUNING[lutKey]
    if lut then return lut[idx] or lut[3] or 1.0 end
    return 1.0
end

--- RSF-F196 U2/U3: litres as the mass-equivalent a kg/ha rate can be compared
--- with. The one conversion lives in HookManager.massEquivalent (the HUD ghost bar
--- calls the same function, so bar and threshold cannot disagree); this wrapper
--- only exists so a bench that loads this file without HookManager still runs,
--- at passthrough, which is what every product outside the twelve dry ones is.
--- In production HookManager loads before this file (main.lua).
---@param fillType table|nil
---@param liters number
---@return number
local function massEquivalent(fillType, liters)
    if HookManager and type(HookManager.massEquivalent) == "function" then
        return HookManager.massEquivalent(fillType, liters)
    end
    -- Observable, never silent: converting by 1 is the defect the unit rule
    -- repairs, so a bar can assert this branch was not taken (#976 cold review).
    -- The unit is WRAPPER INVOCATIONS, not applications: one applyFertilizer call
    -- reaches this wrapper twice (the factor and the fully-treated comparison), so
    -- a per-pass count read here would be wrong by two (#978 cold review).
    SoilFertilitySystem.unitRuleFallbacks = (SoilFertilitySystem.unitRuleFallbacks or 0) + 1
    return liters
end

--- Invalidate cached polygon vertices for a field when farmland ownership or
--- geometry may have changed (F61). Forces the next coverage calculation to
--- re-resolve from the live g_fieldManager rather than using stale cached data.
---@param field table   self.fieldData[fieldId]
local function invalidatePolyVerts(field)
    if field then
        field._polyVerts = nil
    end
end

-- SF-74: the spray-path sky read, in the MaterialWetness.lua:305-323 pattern.
-- WeatherGuard's handle is published on g_currentMission by main.lua; absent
-- means we do not know, and heat scorch HOLDS rather than inventing a day.
local function weatherGuard()
    return (g_currentMission ~= nil and g_currentMission.weatherGuard) or nil
end

--- Current temperature at spray time. nil means we do not know, and scorch
--- HOLDS rather than inventing one: no WeatherGuard is not a mild day.
local function readSprayTemperature()
    local wg = weatherGuard()
    if wg == nil or wg.getCurrentSky == nil then return nil end
    local ok, sky = pcall(function() return wg:getCurrentSky() end)
    if not ok or sky == nil then return nil end
    return sky.temperature   -- number or nil; nil propagates as NO SCORCH
end

-- CD-9: Lookup the FRAC group for a fungicide fill type name.
-- Returns nil for generic FUNGICIDE (no MOA assigned).
---@param fillTypeName string
---@return string|nil
function SoilFertilitySystem.getModeForFillType(fillTypeName)
    return MODE_FOR_FILLTYPE[fillTypeName]
end

-- CD-9: True when the fill type is a natural/bio fungicide (lower max resistance).
---@param fillTypeName string
---@return boolean
function SoilFertilitySystem.isNaturalFungicide(fillTypeName)
    return NATURAL_FUNGICIDE_NAMES[fillTypeName] == true
end

-- CD-11: THE RESISTANCE READ SURFACE. The whole contract a presentation build consumes.
--
-- Returns a SoilConstants.RESISTANCE.BANDS value for a field's mode of action, resolved
-- against whatever picture this machine has: the server and single player band their own
-- raw score, a client reads only what the server sent. A raw score never leaves the server
-- and no caller ever sees one.
--
-- ALWAYS returns a band, NEVER nil. Unscouted ground, an unsynced field, and an unknown
-- field id all return BANDS.UNKNOWN, which callers must treat as distinct from every real
-- band -- rendering it as WORKING would tell a player their fungicide is fine about ground
-- nobody has looked at.
---@param fieldId number
---@param mode string   FRAC group ("3", "11", "M2", ...) from getModeForFillType
---@return number       a SoilConstants.RESISTANCE.BANDS value
function SoilFertilitySystem:getResistanceBand(fieldId, mode)
    local field = self.fieldData and self.fieldData[fieldId]
    return ResistanceBands.getBand(field, mode)
end

-- CD-11 convenience: the band for a CHEMICAL rather than a mode, since a player picks a
-- jug off a shelf and not a FRAC group. Generic FUNGICIDE has no mode and reads UNKNOWN.
---@param fieldId number
---@param fillTypeName string   e.g. "PROPICONAZOLE"
---@return number
function SoilFertilitySystem:getResistanceBandForChemical(fieldId, fillTypeName)
    local mode = SoilFertilitySystem.getModeForFillType(fillTypeName)
    if not mode then return SoilConstants.RESISTANCE.BANDS.UNKNOWN end
    return self:getResistanceBand(fieldId, mode)
end

function SoilFertilitySystem.new(settings)
    local self = setmetatable({}, SoilFertilitySystem_mt)
    self.settings = settings
    self.fieldData = {}
    self.lastUpdate = 0
    self.updateInterval = SoilConstants.TIMING.UPDATE_INTERVAL
    self.isInitialized = false
    self.lastUpdateDay = 0
    -- Monotonic day of the last processed daily pass, for skipped-day catch-up.
    -- 0 means "not yet observed" so the first day-change never spuriously catches up.
    self.lastUpdateMonotonicDay = 0
    self.frozenGround = FrozenGround ~= nil and FrozenGround.new() or nil  -- #1177
    -- SF-76 FIELD GENESIS: when active, the starting soil profile is seeded
    -- FROM TERRAIN (height-relative, slope, sink proximity) instead of the
    -- smooth regional gradient. Set by the manager on a NEW save (no soilData
    -- yet), server-derived, deterministic from the savegame directory hash.
    -- Off by default: an existing save is untouched (zero writes).
    self.genesisActive = false
    self.genesisSeed   = 0
    -- #880: deferred field re-scan. If the first scan finds no fields (a mod that
    -- alters the mission-start lifecycle can make onStartMission fire before
    -- g_fieldManager.fields is populated), the retry pump in update() re-runs the
    -- scan so the fresh-save seeding is not skipped. False until a deferral.
    self.fieldsScanPending = false
    self.scanRetryTimer    = 0
    self.scanRetryAttempts = 0
    self.hookManager = HookManager.new()
    -- [SF-73] Target-accurate N/P/K: the resolver, the footprint and the results.
    -- Inert until a vehicle's AUTO is on with an N/P/K product in the cycle.
    self.targetApplication = TargetApplication and TargetApplication.new(self) or nil
    -- Install early so custom fill types are in supportedFillTypes before Mission00.load
    -- restores vehicle fill levels from the savegame (fixes fertilizer disappearing on reload).
    self.hookManager:installFillUnitHookEarly()
    -- Install early so the PlaceableSilo.onLoad append is in place before savegame silos
    -- load - augments Storage.fillTypes before onFinalizePlacement builds the station
    -- aggregate, so bulk fertilizer/lime bins accept SF fill types automatically (#605).
    self.hookManager:installSiloFillTypeHook()
    self.layerSystem  = SoilLayerSystem  and SoilLayerSystem.new()  or nil
    self.bundledMaps  = SoilBundledMaps  and SoilBundledMaps.new()  or nil
    -- REFINED: engine bit-vector value maps (~2 m/px, PF-style). Replaces the
    -- 10-40 m zoneData cell grid as the per-pixel truth for N/P/K/pH/OM/compaction.
    self.valueMaps    = SoilValueMaps    and SoilValueMaps.new()    or nil
    -- CD-15 step 1a: the local disease grid beside the field model. Its day and update
    -- work run only where g_server exists, so a client holds an idle model; it binds
    -- its geometry to the value maps above on its first day.
    self.cd15         = CD15Model        and CD15Model.new(self)    or nil
    -- [SF-79] Positional pH: the map revision advances on every applied pH
    -- footprint write; a derived field report is CURRENT only at the revision it
    -- was computed from. Session-local; the map's own GRLE file is the truth.
    self._phMapRevision = 0
    -- [SF-43] MATERIAL DOWN. Created here beside the store it rides on; armed only
    -- after the store initializes, because arming asserts its layer keys resolved.
    self.materialDown = MaterialDown     and MaterialDown.new()     or nil
    -- [SF-49] WHAT THE SKY DID. Rides the sibling's machinery; armed after it.
    self.materialWetness = MaterialWetness and MaterialWetness.new() or nil
    -- [SF-44] THE HAY BET. The settle-pass member that reads condition and
    -- applies grass-to-hay conversion (once the bounced confirm lands).
    self.hayBet = HayBet and HayBet.new() or nil
    -- [SF-46] THE YARD LADDER. Per-bale condition tracking on the shelter
    -- ladder, ending in condemnation.
    self.yardLadder = YardLadder and YardLadder.new() or nil
    -- [RSF-F208] GROUND CONDITION RELOCATION. The exact-cell surface, the
    -- pre-operation settlement barrier and the StockGuard admission interface.
    -- Created beside the family it rides on; armed last, because it asserts that
    -- both condition owners are actually ARMED and not merely present.
    self.groundConditionCells = GroundConditionCells and GroundConditionCells.new() or nil
    self.groundConditionCoordinator = GroundConditionCoordinator and GroundConditionCoordinator.new() or nil
    self.groundConditionAdmission = GroundConditionAdmission and GroundConditionAdmission.new() or nil
    -- [SG2-4c-3] Soil's `soil.groundCondition` property for StockGuard's SG-1: registered
    -- after the coordinator arms, withdrawn at unload or when a condition owner stands down.
    self.groundConditionProperty = GroundConditionProperty and GroundConditionProperty.new() or nil
    -- Organic Origin Property: Soil's `harvestOrganicOriginV1` StockGuard SG-1
    -- producer (MD-16's organic premium). Independent of the ground-condition
    -- family: registered as soon as StockGuard's handle exists, not gated on the
    -- coordinator arming.
    self.organicOriginProperty = OrganicOriginProperty and OrganicOriginProperty.new(self.hookManager) or nil
    -- [SF-26] SPATIAL SCOUTING. The walked mask: per-farm, per-field walked
    -- cells that reveal the trouble's pattern where the player walked, on foot.
    -- Armed after the value maps initialize; its own bridges register in
    -- loadedMission.
    self.spatialScouting = SpatialScouting and SpatialScouting.new(self) or nil

    -- Per-day flag table for fertilizer application notifications (fieldId → game day last shown)
    -- Prevents notification spam since the sprayer hook fires every frame while active.
    -- Stores the game day, not a timestamp, so the notification fires at most once per field per in-game day.
    self.fertNotifyShown = {}

    -- Per-day throttle tables for crop protection pressure reductions (fieldId → game day last applied).
    -- The sprayer hook fires every frame while the sprayer is active. Without throttling, a single
    -- pass across a field applies the full pressure reduction 60+ times per second, instantly
    -- resetting weed/pest/disease pressure to 0 from even 1L of product applied.
    -- Fix: allow at most ONE reduction event per field per in-game day, matching real-world
    -- application logic (you spray a field once per day at most, not 3600 times per minute).
    self.herbicideAppliedDay  = {}   -- fieldId → game day herbicide last reduced pressure
    self.insecticideAppliedDay = {}  -- fieldId → game day insecticide last reduced pressure
    self.fungicideAppliedDay  = {}   -- fieldId → game day fungicide last reduced pressure

    -- Harvest event bus (cross-mod). External mods (the ecosystem diseased-food /
    -- feed model) register a listener via g_currentMission.soilHarvestBus and receive
    -- a payload at each harvest cut carrying the harvested fill type + liters AND the
    -- field's disease severity AT harvest. Disease is a growing-crop property that a
    -- plain harvest would otherwise drop at the combine, so we expose it here before it
    -- is gone. Keyed by name so a re-registering mod replaces its own listener.
    self.harvestListeners = {}

    -- =========================================================
    -- PERF: Owned-field active set + batched daily simulation
    -- =========================================================
    -- Only OWNED fields (farmId > 0) receive passive daily updates
    -- (fallow recovery, seasonal effects, pressure growth, etc.).
    -- Unowned fields still get fieldData created on first interaction
    -- but are excluded from the background simulation loop.
    -- On a typical 16x farm (25-50% ownership) this cuts update
    -- cost by 50-75% vs iterating all fieldData unconditionally.
    self.activeFieldIds   = {}    -- {[fieldId]=true}  – owned fields only
    self._activeFieldList = {}    -- ordered array for indexed batch iteration
    self._activeListDirty = false -- true when set changed, list needs rebuild

    -- Batched daily update: spread per-field work across multiple frames
    -- instead of processing every owned field in one potentially expensive call.
    self._pendingDailyUpdate = false  -- set true when game-day rolls over
    self._dailyBatchCursor   = 0     -- how many fields processed so far today
    self._dailyBatchDay      = 0     -- game day the active batch belongs to
    self._dailyBatchSeason   = nil   -- season snapshot taken at batch start
    self._dailyDeferred      = nil   -- [perf] days that arrived while a batch was pending, in arrival order: { {elapsed, day, season}, ... }
    self.DAILY_BATCH_SIZE    = 25    -- most field passes one update() call may run (a cap: the clock budget, DAILY_BUDGET_MS, usually stops it first)

    return self
end

-- Initialize system with ALL real hooks
function SoilFertilitySystem:initialize()
    if self.isInitialized then
        self:info("System already initialized, skipping")
        return
    end

    self:info("Initializing Soil Fertility System...")

    -- =========================================================
    -- PHASE 3: Adaptive cell resolution based on map size
    -- =========================================================
    -- On a 16x map (16384m) the default 10m cell would create 1638×1638 = ~2.7M
    -- possible cell keys per field. Scaling the cell size with map dimensions keeps
    -- spatial resolution proportional to field sizes and bounds the total key count.
    --   4x  (4096m):  scale=1 → cellSize=10m  (0.01 ha/cell)
    --   8x  (8192m):  scale=2 → cellSize=20m  (0.04 ha/cell)
    --   16x (16384m): scale=4 → cellSize=40m  (0.16 ha/cell)
    do
        local BASE_MAP  = 4096
        local BASE_CELL = SoilConstants.ZONE.CELL_SIZE   -- 10 m on standard map
        local mapSize   = (g_currentMission and g_currentMission.terrainSize) or BASE_MAP
        local scale     = mapSize / BASE_MAP
        -- Round to nearest integer multiple of BASE_CELL for exact metre boundaries
        self.cellSize   = math.max(BASE_CELL, math.floor(scale) * BASE_CELL)
        self.cellAreaHa = (self.cellSize * self.cellSize) / 10000.0
        -- Propagate to shared constants so SoilMapOverlay reads the same resolution
        SoilConstants.ZONE.CELL_SIZE    = self.cellSize
        SoilConstants.ZONE.CELL_AREA_HA = self.cellAreaHa
        SoilLogger.debug("[PERF-P3] Map %.0fm (%.1fx) → cell %dm  %.4f ha/cell",
            mapSize, scale, self.cellSize, self.cellAreaHa)
    end

    -- Initialize density map layer integration FIRST so scanFields can read from GRLE.
    -- layerSystem.available must be true before scanFields runs or the GRLE seed is skipped.
    if self.layerSystem then
        self.layerSystem:initialize()
    end

    -- Initialize bundled GRLE maps (spatially-aware defaults for vanilla maps)
    if self.bundledMaps then
        self.bundledMaps:initialize()
    end

    -- REFINED: per-pixel value maps. Restores persisted sfSoilMap_*.grle files
    -- from the savegame when present; otherwise creates blank maps that get
    -- seeded from fieldData/zoneData after loadSoilData (see seedValueMaps).
    if self.valueMaps then
        local savegameDir = g_currentMission and g_currentMission.missionInfo
                            and g_currentMission.missionInfo.savegameDirectory
        self.valueMaps:initialize(savegameDir)
    end

    -- [SF-43] BIND-TIME SELF-CHECK. Must run AFTER every candidate has loaded and
    -- AFTER SoilValueMaps:initialize: the community fork declares the same
    -- SoilValueMaps global with byte-identical filenames and none of our defs, and
    -- every store method returns early SILENTLY on an unknown key. Without this the
    -- system would look healthy while recording nothing at all.
    --
    -- Arming is the single door: a member that does not arm leaves every isArmed()
    -- check in the hooks, bridges and readers inert.
    if self.materialDown then
        self.materialDown:arm(self.valueMaps)
    end
    -- [SF-49] Armed after the sibling: it depends on that system being live, not
    -- merely present, and refuses to arm if it is not.
    if self.materialWetness then
        self.materialWetness:arm(self.valueMaps, self.materialDown, self)
    end
    -- [SF-44] Armed after the condition layer: depends on both sibling systems.
    if self.hayBet then
        self.hayBet:arm(self.materialDown, self.materialWetness)
    end
    -- [SF-46] Armed after HayBet; depends on all three sibling systems.
    if self.yardLadder then
        self.yardLadder:arm(self.materialDown, self.materialWetness, self.hayBet)
    end
    -- [RSF-F208] Armed last in the family: the cells assert both condition layers
    -- share one geometry, the coordinator asserts both owners are armed, and the
    -- admission interface publishes ONLY when the coordinator armed. On any
    -- refusal along that chain, getCapabilities() reports no groundCondition and
    -- every consumer correctly treats Soil as absent for this join.
    if self.groundConditionCells then
        if self.groundConditionCells:arm(self.valueMaps) and self.groundConditionCoordinator then
            if self.groundConditionCoordinator:arm(
                   self.groundConditionCells, self.materialDown, self.materialWetness, self)
               and self.groundConditionAdmission then
                self.groundConditionAdmission:arm(
                    self.groundConditionCoordinator, self.groundConditionCells)
            end
        end
    end
    -- [SG2-4c-3] Register `soil.groundCondition` with StockGuard when it published its
    -- mission handle; the property refuses unless the coordinator armed, so a client or
    -- any refusal above registers nothing. A separate registration from the
    -- admission interface: it moves no admissionRevision. StockGuard absent is the
    -- Soil-alone path.
    if self.groundConditionProperty and self.groundConditionCoordinator then
        self.groundConditionProperty:register(self.groundConditionCoordinator, g_currentMission)
    end
    -- Register `harvestOrganicOriginV1` with StockGuard when it published its mission
    -- handle. Only needs StockGuard itself, not the ground-condition coordinator.
    if self.organicOriginProperty then
        self.organicOriginProperty:register(g_currentMission)
    end
    -- [SF-26] Armed after the value maps; reads diseasePressure for the truth
    -- sample and writes it back for the display compose.
    if self.spatialScouting then
        self.spatialScouting:arm(self.valueMaps)
    end

    -- The career manager runs its first scan after a resolved load. Direct
    -- system initialization retains the ordinary scan for existing callers.
    if self._fieldScanState ~= "WAITING_FOR_LOAD" then
        if g_fieldManager then
            self:scanFields()
        else
            self:warning("FieldManager not available - will try delayed initialization")
        end
    end

    -- Populate HERBICIDE_TYPES from the engine's spray-type registry so map-added
    -- herbicides (Roundup, atrazine, etc.) are recognized without a manual table entry.
    -- Explicit entries in HERBICIDE_TYPES take precedence (custom effectiveness values).
    self:populateHerbicideTypesFromSprayCategory()

    -- Install hooks via HookManager
    self.hookManager:installAll(self)

    self.isInitialized = true
    self:info("Soil Fertility System initialized successfully")
    self:info("Fertility System: %s, Nutrient Cycles: %s",
        tostring(self.settings.fertilitySystem),
        tostring(self.settings.nutrientCycles))

    -- Log multifruit compatibility status
    self:logCropProfileStatus()

end

function SoilFertilitySystem:populateHerbicideTypesFromSprayCategory()
    if not g_sprayTypeManager then return end
    local wp = SoilConstants.WEED_PRESSURE
    if not wp then return end
    if not wp.HERBICIDE_TYPES then wp.HERBICIDE_TYPES = {} end

    local added = 0
    for _, sprayType in ipairs(g_sprayTypeManager:getSprayTypes()) do
        if sprayType.isHerbicide and sprayType.fillType then
            local name = sprayType.fillType.name
            if name and wp.HERBICIDE_TYPES[name] == nil then
                wp.HERBICIDE_TYPES[name] = 1.0
                added = added + 1
                self:info("Herbicide '%s' recognized by spray-type category", name)
            end
        end
    end
    if added > 0 then
        self:info("Added %d herbicide(s) from spray-type categories", added)
    end
end

-- Log which registered fruit types have explicit extraction profiles
-- and which will use the fallback (multifruit/custom map crops).
function SoilFertilitySystem:logCropProfileStatus()
    if not g_fruitTypeManager then return end
    local fruitTypes = g_fruitTypeManager:getFruitTypes()
    if not fruitTypes then return end

    local explicit = {}
    local fallback = {}

    for _, fruitDesc in pairs(fruitTypes) do
        local name = fruitDesc and fruitDesc.name
        if name then
            local lowerName = string.lower(name)
            if SoilConstants.CROP_EXTRACTION[lowerName] then
                table.insert(explicit, name)
            else
                table.insert(fallback, name)
            end
        end
    end

    table.sort(explicit)
    table.sort(fallback)

    local def = SoilConstants.CROP_EXTRACTION_DEFAULT
    self:info("Crop profiles: %d explicit, %d using fallback (N=%.2f P=%.2f K=%.2f)",
        #explicit, #fallback, def.N, def.P, def.K)
    if #explicit > 0 then
        self:info("  Explicit: %s", table.concat(explicit, ", "))
    end
    if #fallback > 0 then
        self:info("  Fallback (multifruit/unknown): %s", table.concat(fallback, ", "))
    end
end

-- Cleanup hooks and resources
function SoilFertilitySystem:delete()
    if SoilPestObservations and type(SoilPestObservations.close)=="function" then SoilPestObservations.close(self) end
    -- A foreign sprayer wrapper can retain our old chain; deactivate it before
    -- any callback or resource is withdrawn.
    if self.hookManager and self.hookManager.deactivateSprayerBoundary then
        self.hookManager:deactivateSprayerBoundary()
    end
    -- [SG2-4c-3] Withdraw the property before the layers it reads go.
    if self.groundConditionProperty then
        self.groundConditionProperty:withdraw("unload")
    end
    if self.organicOriginProperty then
        self.organicOriginProperty:withdraw("unload")
    end
    self.hookManager:uninstallAll()
    if self.layerSystem then
        self.layerSystem:delete()
        self.layerSystem = nil
    end
    if self.bundledMaps then
        self.bundledMaps:delete()
        self.bundledMaps = nil
    end
    if self.valueMaps then
        self.valueMaps:delete()
        self.valueMaps = nil
    end
    if self.cd15 ~= nil then
        self.cd15:delete()
        self.cd15 = nil
    end
    self.fieldData = {}
    self.isInitialized = false
end

--- Hook delegate: called by HookManager when harvest occurs
--- Depletes soil nutrients based on crop type and difficulty
---@param fieldId number The field being harvested
---@param fruitTypeIndex number FS25 fruit type index
---@param liters number Amount harvested in liters
---@param strawRatio number 0.0-1.0 fraction of straw that was chopped (0 = dropped/collected, 1 = fully chopped)
--- Pure yield-modifier calculation - the SINGLE source of truth for both the
--- applied harvest reduction (computeYieldModifier) and the monitor's forecast
--- (getFieldInfo.yieldEfficiency). Reads explicit N/P/K so callers control the
--- nutrient source; BOTH call sites pass FIELD-AVERAGE values, so OUR share of the
--- reduction is identical on the applied and displayed paths. The monitor then
--- additionally folds in SeasonalCropStress's upstream cut (SCS-002) before showing
--- a number, because that cut reaches the same grain without passing through here.
--- Read-only: never mutates field state. The amendment-burn one-shot is consumed
--- by the real harvest path (computeYieldModifier), not here, so the display can
--- evaluate it as often as it likes without clearing it.
---@param field table       Field data record
---@param cropName string   Fruit name (lowercased internally)
---@param nVal number       Nitrogen value to evaluate
---@param pVal number       Phosphorus value
---@param kVal number       Potassium value
---@param logFieldId number|nil  Field id for per-factor debug logging; nil = silent (display path)
---@return number modifier  Combined yield multiplier in [1-MAX_PENALTY, 1.0]
function SoilFertilitySystem:_yieldModifierFromNutrients(field, cropName, nVal, pVal, kVal, logFieldId)
    local modifier = 1.0
    cropName = cropName and string.lower(cropName) or ""
    local ys      = SoilConstants.YIELD_SENSITIVITY
    local isGrass = ys and ys.NON_CROP_NAMES and ys.NON_CROP_NAMES[cropName]

    local function plog(...) if logFieldId then self:log(...) end end

    -- Nutrient-based modifier (only when nutrientCycles enabled, skipped for grass/non-crop)
    if self.settings.nutrientCycles and ys and not isGrass then
        local nutrientPenalty, tier = self:_nutrientPenalty(cropName, nVal, pVal, kVal)
        if nutrientPenalty > 0 then
            modifier = modifier * (1.0 - nutrientPenalty)
            plog("Nutrient penalty field %d (%s/%s): N=%.0f P=%.0f K=%.0f → -%.0f%%",
                logFieldId, cropName, tier, nVal, pVal, kVal, nutrientPenalty * 100)
        end

        -- Organic matter influence (#695): rich humus gives a small yield bonus, depleted
        -- soil a penalty. Shared with the mower forage path via _omYieldModifier so hay and
        -- grain respond to soil health identically. May push the modifier slightly above 1.0
        -- (a genuine bonus on well-built soil); the hopper hook handles that fine.
        local omMod = self:_omYieldModifier(field)
        if omMod ~= 1.0 then
            modifier = modifier * omMod
            plog("OM modifier field %d: OM=%.1f → %+.0f%%", logFieldId,
                 field.organicMatter or SoilConstants.FIELD_DEFAULTS.organicMatter, (omMod - 1.0) * 100)
        end
    end

    -- Weed pressure modifier (skip for grassland; skip when herbicide is active)
    if self.settings.weedPressure and SoilConstants.WEED_PRESSURE and not isGrass then
        local isProtected = (field.herbicideDaysLeft or 0) > 0
        if not isProtected then
            local wp       = SoilConstants.WEED_PRESSURE
            local pressure = field.weedPressure or 0
            local penalty
            if pressure < wp.LOW then         penalty = wp.YIELD_PENALTY_LOW
            elseif pressure < wp.MEDIUM then  penalty = wp.YIELD_PENALTY_MID
            elseif pressure < wp.HIGH then    penalty = wp.YIELD_PENALTY_HIGH
            else                              penalty = wp.YIELD_PENALTY_PEAK end
            if penalty > 0 then
                modifier = modifier * (1.0 - penalty)
                plog("Weed penalty field %d: pressure=%.0f → -%.0f%%", logFieldId, pressure, penalty * 100)
            end
        end
    end

    -- Pest pressure modifier (skip for grassland / non-crop fields, same as weed pressure)
    if self.settings.pestPressure and SoilConstants.PEST_PRESSURE and not isGrass then
        local pp       = SoilConstants.PEST_PRESSURE
        local pressure = field.pestPressure or 0
        local penalty
        if pressure < pp.LOW then         penalty = pp.YIELD_PENALTY_LOW
        elseif pressure < pp.MEDIUM then  penalty = pp.YIELD_PENALTY_MID
        elseif pressure < pp.HIGH then    penalty = pp.YIELD_PENALTY_HIGH
        else                              penalty = pp.YIELD_PENALTY_PEAK end
        if penalty > 0 then
            modifier = modifier * (1.0 - penalty)
            plog("Pest penalty field %d: pressure=%.0f → -%.0f%%", logFieldId, pressure, penalty * 100)
        end
    end

    -- Disease pressure modifier
    if self.settings.diseasePressure and SoilConstants.DISEASE_PRESSURE then
        local dp       = SoilConstants.DISEASE_PRESSURE
        local pressure = field.diseasePressure or 0
        local penalty
        if pressure < dp.LOW then         penalty = dp.YIELD_PENALTY_LOW
        elseif pressure < dp.MEDIUM then  penalty = dp.YIELD_PENALTY_MID
        elseif pressure < dp.HIGH then    penalty = dp.YIELD_PENALTY_HIGH
        else                              penalty = dp.YIELD_PENALTY_PEAK end
        -- Scale the tier penalty by the named disease's severity (a -60% taro blight
        -- bites far harder than a -15% mildew). 1.0 when no named disease is active.
        if penalty > 0 and field.activeDisease and SoilDiseaseSystem then
            penalty = math.min(0.85, penalty * (field.activeDiseaseSeverity or 1.0))
        end
        if penalty > 0 then
            modifier = modifier * (1.0 - penalty)
            plog("Disease penalty field %d: pressure=%.0f → -%.0f%% (%s)", logFieldId, pressure, penalty * 100,
                tostring(field.activeDisease or "generic"))
        end
    end

    -- Soil compaction yield penalty (#713): compacted soil restricts root growth, so the
    -- crop yields less even when N/P/K are fully topped up. This is its own setting
    -- (independent of nutrientCycles) and is skipped for grass/non-crop, matching the
    -- pressures. It is separate from the extra harvest depletion applied in
    -- updateFieldNutrients - that hits future fertility, this hits the current crop.
    if self.settings.compactionEnabled and SoilConstants.COMPACTION and not isGrass then
        local cp = SoilConstants.COMPACTION
        local ymax = cp.YIELD_PENALTY_MAX or 0
        local compaction = math.min(field.compaction or 0, cp.MAX_COMPACTION or 100)
        if compaction > 0 and ymax > 0 then
            local penalty = (compaction / 100) * ymax
            modifier = modifier * (1.0 - penalty)
            plog("Compaction penalty field %d: compaction=%.0f%% → -%.0f%%", logFieldId, compaction, penalty * 100)
        end
    end

    -- Amendment burn penalty: lime or OM applied to growing crop (issue #437).
    -- Evaluated read-only here; computeYieldModifier consumes the one-shot after applying it.
    if field.amendBurnPenalty and field.amendBurnPenalty > 0 then
        modifier = modifier * (1.0 - field.amendBurnPenalty)
        plog("Amendment burn penalty field %d: -%.0f%%", logFieldId, field.amendBurnPenalty * 100)
    end

    return modifier
end

--- [#1196] The crop's row of CROP_NUTRIENT_TARGETS for the yield rule: its own row,
--- else its SF73_CROP_ALIASES row (PEA reads peas, GREENBEAN beans), else `default`.
---@param cropName string|nil  Fruit name, any letter case
---@return table entry, string key
function SoilFertilitySystem.cropTargetRow(cropName)
    local targets = SoilConstants.CROP_NUTRIENT_TARGETS
    local crop = type(cropName) == "string" and string.lower(cropName) or ""
    -- a row counts only with a numeric opt for N, P and K (as TargetNutrientCore.resolveCropKey)
    local function full(e)
        return type(e) == "table" and type(e.N) == "table" and type(e.N.opt) == "number"
            and type(e.P) == "table" and type(e.P.opt) == "number"
            and type(e.K) == "table" and type(e.K.opt) == "number"
    end
    if crop ~= "" and full(targets[crop]) then return targets[crop], crop end
    local alias = SoilConstants.SF73_CROP_ALIASES and SoilConstants.SF73_CROP_ALIASES[crop]
    if alias ~= nil and full(targets[alias]) then return targets[alias], alias end
    return targets.default, "default"
end

--- [#1196] Where the nutrient yield loss starts for a crop: the lower edge of the window
--- AUTO fills into for a crop with its own row (TargetNutrientCore.window: the row's opt
--- less two map steps, a step being (max - min) / 254 of the carrier layer, about 0.8
--- points on 0-100). A crop with no row reads the default row the same way. Ground at
--- or above it loses no yield to that nutrient. The step comes from the static layer
--- definitions, so it does not need the value maps to be loaded. With no crop name
--- (an unknown read) every nutrient keeps OPTIMAL_THRESHOLD.
---@param cropName string|nil
---@return table thresholds { N, P, K }, string|nil key  The row used; nil with no crop name
function SoilFertilitySystem.yieldThresholds(cropName)
    local ys = SoilConstants.YIELD_SENSITIVITY
    if type(cropName) ~= "string" or cropName == "" then
        local t = ys.OPTIMAL_THRESHOLD
        return { N = t, P = t, K = t }, nil
    end
    local entry, key = SoilFertilitySystem.cropTargetRow(cropName)
    -- The carrier steps come from static layer definitions: read once. (A table field, not a
    -- file-level local: this file is close to Lua's 200-local limit per chunk.)
    local steps = SoilFertilitySystem._carrierSteps
    if steps == nil then
        local C = TargetNutrientCore
        local bounds = TargetApplication and TargetApplication.carrierBounds and TargetApplication.carrierBounds() or {}
        steps = {}
        for _, n in ipairs({ "N", "P", "K" }) do
            local b = bounds[n]
            steps[n] = (C and b) and C.carrierStep(b.min, b.max) or (100 / 254)
        end
        SoilFertilitySystem._carrierSteps = steps
    end
    return { N = entry.N.opt - 2 * steps.N, P = entry.P.opt - 2 * steps.P, K = entry.K.opt - 2 * steps.K }, key
end

--- The N/P/K share of the yield cut, the one place it is computed: the harvest
--- (through _yieldModifierFromNutrients, so also ZoneYield's capture and the
--- monitor forecast) and the console forecast call it.
--- [#1196] Each nutrient's deficit below the crop's own threshold (yieldThresholds:
--- the lower edge of the AUTO window) is a fraction of that threshold; the average of
--- the three, times the crop tier's scale, capped at MAX_PENALTY. The tier is the
--- crop's own CROP_TIERS entry, else the entry of the row it reads, else DEFAULT_TIER.
--- A tierOverride is the forage path's (the swath mower): it keeps OPTIMAL_THRESHOLD.
--- [#1192] For soybean and pea (NExempt) the N deficit counts as 0 and the average
--- stays over three nutrients, so low P and K cost these crops what they cost any
--- other crop of the same tier.
---@param cropName string|nil  Fruit name, any letter case
---@param nVal number
---@param pVal number
---@param kVal number
---@param tierOverride string|nil  A YIELD_SENSITIVITY.TIERS key used instead of the crop's own tier
---@return number penalty  0 .. MAX_PENALTY
---@return string|nil tier  The tier used
function SoilFertilitySystem:_nutrientPenalty(cropName, nVal, pVal, kVal, tierOverride)
    local ys = SoilConstants.YIELD_SENSITIVITY
    if not ys then return 0, nil end
    local crop     = type(cropName) == "string" and string.lower(cropName) or ""
    local th, key  = SoilFertilitySystem.yieldThresholds(tierOverride == nil and crop or nil)
    local tier     = tierOverride or ys.CROP_TIERS[crop] or (key and ys.CROP_TIERS[key]) or ys.DEFAULT_TIER
    local tierData = ys.TIERS[tier]
    if not tierData then return 0, tier end

    local nDef = 0
    if not (NExempt and NExempt.isExemptCropName(crop)) then
        nDef = math.max(0, th.N - (nVal or 0)) / th.N
    end
    local pDef = math.max(0, th.P - (pVal or 0)) / th.P
    local kDef = math.max(0, th.K - (kVal or 0)) / th.K

    local avgDef = (nDef + pDef + kDef) / 3
    return math.min(ys.MAX_PENALTY, avgDef * tierData.scale), tier
end

--- Organic-matter yield factor (#695). Shared by the row-crop yield modifier and the
--- mower forage modifier (#696) so hay and grain respond to soil health identically.
--- Returns a multiplier that may sit slightly above 1.0 on well-built soil.
---@param field table
---@return number
function SoilFertilitySystem:_omYieldModifier(field)
    local omc = SoilConstants.YIELD_SENSITIVITY and SoilConstants.YIELD_SENSITIVITY.OM_YIELD
    if not omc then return 1.0 end
    local om = (field and field.organicMatter) or SoilConstants.FIELD_DEFAULTS.organicMatter
    if om >= omc.BONUS_THRESHOLD then
        return 1.0 + omc.BONUS_MAX
    elseif om >= omc.HEALTHY_LOW then
        return 1.0                                            -- healthy baseline band
    elseif om >= omc.PENALTY_MID then
        local f = (omc.HEALTHY_LOW - om) / (omc.HEALTHY_LOW - omc.PENALTY_MID)
        return 1.0 - f * omc.PENALTY_MID_MAX                  -- 0 → -10%
    else
        local f = math.min(1.0, (omc.PENALTY_MID - om) / omc.PENALTY_MID)
        return 1.0 - (omc.PENALTY_MID_MAX + f * (omc.PENALTY_MAX - omc.PENALTY_MID_MAX))  -- -10% → -25%
    end
end

--- SCS-002 read: SeasonalCropStress's drought-stress yield keep-factor for a field.
---
--- SCS reduces yield on its OWN hook, UPSTREAM of ours: Cutter.processCutterArea
--- scales spec.workAreaParameters.lastMultiplierArea, which the combine later turns
--- into the fill delta our hopper hook modifies. The two therefore MULTIPLY, and a
--- forecast that reports only our own modifier overstates the grain the player
--- actually receives on any stressed field whenever SCS is installed.
---
--- DISPLAY USE ONLY. computeYieldModifier must never include this: SCS applies its
--- own cut itself, upstream of ours, and the harvest underwrite measures SF's OWN share
--- from the healthy-versus-actual cutter pair around our scaling (RSF-741). Folding SCS
--- into the applied path would double-charge the player and hand the contract top-up a
--- share SF never took, in the same stroke.
---
--- Pull-only, pcall-guarded, neutral when absent - mirrors the SCS-001 moisture read
--- in _applyRainLeaching. The function-type guard also keeps us neutral against an
--- OLDER SCS that predates the getter, so the two mods version-skew safely.
---@param fieldId number
---@return number keep  Multiplier in [0,1]; 1.0 when SCS contributes no reduction
function SoilFertilitySystem:_scsYieldKeepFactor(fieldId)
    local csMgr = g_currentMission and g_currentMission.cropStressManager
    if not csMgr or type(csMgr.getYieldKeepFactor) ~= "function" then return 1.0 end
    local ok, keep = pcall(csMgr.getYieldKeepFactor, csMgr, fieldId)
    if ok and type(keep) == "number" and keep >= 0.0 and keep <= 1.0 then return keep end
    return 1.0
end

--- Forage yield modifier for windrow-drop mowers (#696). Forage crops are gated out of
--- _yieldModifierFromNutrients via NON_CROP_NAMES (correct - no yield % score for hay), so
--- the mower path needs its own nutrient read. Uses the "tolerant" tier (matching
--- alfalfa/luzerne/clover) plus the shared OM factor. Weed/pest/disease are intentionally
--- excluded - forage quality is not tracked per field.
--- [#1192] A mower converter can take soybean as an input fruit. For an N-exempt input
--- fruit (NExempt) N counts as 0 on every output. The tier follows the output: the base
--- game's MOWER converter makes STRAW from soybean (maps_fruitTypes.xml :66), a straw crop,
--- so it keeps the tolerant forage tier. Only a grain windrow, the crop's own <FRUIT>_CUT
--- (COMBINE_MOWER: SOYBEAN_CUT, :73), takes the crop's own tier, the combine's share:
--- Soil's pickup header hook only records underwrite data (no yield cut), so on that
--- route this factor is the crop's only Soil cut. Every other input fruit keeps the
--- tolerant tier with N counted.
---@param fieldId number
---@param fruitTypeIndex number|nil  The converter's input fruit type; nil keeps the tolerant tier
---@param outputFillTypeIndex number|nil  The converter's output fill type (converterData.fillTypeIndex)
---@return number modifier  Multiplier applied to windrow liters (≤ ~1.05)
function SoilFertilitySystem:computeMowerYieldModifier(fieldId, fruitTypeIndex, outputFillTypeIndex)
    if not self.settings.enabled or not self.settings.nutrientCycles then return 1.0 end
    local field = self.fieldData[fieldId]
    if not field then return 1.0 end
    local ys = SoilConstants.YIELD_SENSITIVITY
    if not ys then return 1.0 end

    local modifier = 1.0
    local cropName, tierOverride = nil, "tolerant"
    if NExempt and NExempt.isExemptFruitIndex(fruitTypeIndex) then
        local desc = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
        cropName = desc.name
        local outName = outputFillTypeIndex ~= nil and g_fillTypeManager ~= nil
            and g_fillTypeManager:getFillTypeNameByIndex(outputFillTypeIndex) or nil
        if type(outName) == "string" and string.upper(outName) == string.upper(desc.name) .. "_CUT" then
            tierOverride = nil
        end
    end
    if tierOverride == nil or (ys.TIERS and ys.TIERS[tierOverride]) then
        -- [#1196] the shared helper; a tier override keeps OPTIMAL_THRESHOLD (50) here
        local penalty = self:_nutrientPenalty(cropName, field.nitrogen, field.phosphorus,
            field.potassium, tierOverride)
        modifier = modifier * (1.0 - penalty)
    end

    -- Soil health affects hay tonnage the same way it affects grain.
    modifier = modifier * self:_omYieldModifier(field)
    return modifier
end

--- Computes the combined yield modifier actually applied at harvest. All yield-reducing
--- factors are multiplied together and the result is applied to liters BEFORE the combine
--- hopper receives grain in HookManager, so the engine sees fewer liters. Snapshotted
--- (frozen) on the first cut so the value does not slide as the combine crosses the field.
---@param fieldId number
---@param fruitTypeIndex number
---@return number modifier  Combined yield multiplier in [1-MAX_PENALTY, 1.0]
function SoilFertilitySystem:computeYieldModifier(fieldId, fruitTypeIndex)
    if not self.settings.enabled then return 1.0 end

    local field = self.fieldData[fieldId]
    if not field then return 1.0 end

    -- Return the frozen modifier if this crop's harvest is already in progress (#556).
    -- Without this, nutrient depletion from earlier passes drops the modifier for later
    -- passes of the same harvest run, causing yield to fall as the combine crosses the field.
    if field.frozenYieldModifier and field.frozenYieldFruitType == fruitTypeIndex then
        return field.frozenYieldModifier
    end

    local fruitDesc = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    local cropName  = fruitDesc and (fruitDesc.name or "") or ""

    -- Single source of truth for OUR reduction: driven by FIELD-AVERAGE nutrients.
    -- getFieldInfo()'s monitor forecast calls this same helper with the same
    -- field-average values, so SF's own share of the cut is identical on both paths.
    -- The monitor additionally multiplies in SeasonalCropStress's keep-factor
    -- (SCS-002) - deliberately NOT done here, because SCS applies that cut itself
    -- upstream, and the harvest underwrite measures only the cut this value causes (RSF-741).
    local modifier = self:_yieldModifierFromNutrients(
        field, cropName, field.nitrogen, field.phosphorus, field.potassium, fieldId)

    -- Amendment burn is a one-shot: consume it now that it has been applied so the
    -- next harvest is not penalised again (the display path never clears it).
    if field.amendBurnPenalty and field.amendBurnPenalty > 0 then
        field.amendBurnPenalty   = nil
        field._amendBurnNotified = nil
        field._amendBurnTickTime = nil
    end

    -- Freeze for the duration of this harvest cycle. All subsequent modifier
    -- calls for this field+fruitType will return this snapshot value.
    field.frozenYieldModifier  = modifier
    field.frozenYieldFruitType = fruitTypeIndex

    return modifier
end

--- Register a harvest-event listener (cross-mod). `fn` is called at each harvest cut
--- with a single payload table (see _emitHarvest). Keyed by `name` so a mod replaces
--- its own listener on re-register rather than stacking duplicates.
---@param name string  unique listener id (usually the consuming mod name)
---@param fn function  callback(payload)
function SoilFertilitySystem:subscribeHarvest(name, fn)
    if type(name) ~= "string" or type(fn) ~= "function" then return false end
    self.harvestListeners[name] = fn
    SoilLogger.info("Harvest bus: listener '%s' registered", name)
    return true
end

--- Remove a previously registered harvest-event listener.
---@param name string
function SoilFertilitySystem:unsubscribeHarvest(name)
    if self.harvestListeners[name] == nil then return false end
    self.harvestListeners[name] = nil
    SoilLogger.info("Harvest bus: listener '%s' removed", name)
    return true
end

--- Fire all harvest listeners with the harvested fill type + liters and the field's
--- disease state AT harvest. Called once per harvest cut (onHarvest is driven by
--- Combine.addCutterArea and fires many times per second), so `liters`/`area` are the
--- INCREMENTAL amount for this cut - a consumer accumulates them per field itself,
--- exactly as the internal nutrient path does. Each listener is pcall-guarded: a
--- misbehaving external listener must never crash the harvest path. No-op when no one
--- is listening, so the common case costs a single table lookup.
function SoilFertilitySystem:_emitHarvest(fieldId, fruitTypeIndex, liters, area)
    if next(self.harvestListeners) == nil then return end
    local field = self.fieldData[fieldId]
    -- #1210: a harvest paused across a host end (the pressure is 0 after it) still reports
    -- the crop's disease, from the snapshot the host end wrote, for the same fruit.
    local snap = nil
    if field and (field.diseasePressure or 0) <= 0 and field.hsFruit ~= nil and g_fruitTypeManager then
        local desc = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
        if desc and desc.name and string.lower(desc.name) == field.hsFruit then snap = field end
    end
    local payload = {
        fieldId              = fieldId,
        fruitTypeIndex       = fruitTypeIndex,
        liters               = liters or 0,
        area                 = area or 0,
        -- Disease severity at harvest. diseasePressure (0-100 live) + activeDisease
        -- (named pathogen id) are the meaningful inputs for a contamination/mycotoxin
        -- model; activeDiseaseSeverity is a yield-penalty tier multiplier, included for
        -- completeness. All read-only snapshots of the field's state this frame.
        diseasePressure      = snap and snap.hsPressure or (field and field.diseasePressure or 0),
        activeDisease        = snap and snap.hsDisease or (field and field.activeDisease or nil),
        activeDiseaseSeverity = snap and (snap.hsSeverity or 1.0) or (field and field.activeDiseaseSeverity or 1.0),
    }
    for name, fn in pairs(self.harvestListeners) do
        local ok, err = pcall(fn, payload)
        if not ok then
            SoilLogger.warning("Harvest bus: listener '%s' errored: %s", tostring(name), tostring(err))
        end
    end
end

function SoilFertilitySystem:onHarvest(fieldId, fruitTypeIndex, liters, strawRatio, area)
    -- #1210: a combine cut the field since the last daily pass, so the host step defers a
    -- host end. onHarvest runs once per frame of cutting (2,970 calls for one 0.96 ha
    -- helper harvest), so this is a flag, set the same way on every call.
    do
        local cutField = self.fieldData[fieldId]
        if cutField then
            cutField.cutSincePass = true
            -- A cut of the host crop itself: a sowing after it is a new crop (a new host,
            -- and it keeps sownAfterEnd). A cut of another fruit on the farmland is not.
            if cutField.hostLive == true and cutField.hostCrop ~= nil and g_fruitTypeManager then
                local cutDesc = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
                if cutDesc and cutDesc.name and string.lower(cutDesc.name) == cutField.hostCrop then
                    cutField.cutThisHost = true
                end
            end
        end
    end

    -- Harvest-time state resets: pest population disperses when crop is cleared.
    -- onHarvest runs once per frame of cutting, so the reset is applied at the first
    -- cut of a crop cycle only: pestHarvestResetDone is set here and cleared in
    -- onSowing, the same cycle boundary as the #598 yield freeze. Without the flag,
    -- one harvest multiplied the pressure by HARVEST_RESET_FRACTION on each frame
    -- (2,970 calls for a 0.96 ha field), so every harvest set it to 0. A field that
    -- no sowing hook reaches between two harvests keeps the flag, so its next
    -- harvest gets no reset. (The #598 freeze is also cleared only at sowing, but it
    -- is keyed by crop too, so a harvest of another crop gets a new freeze.)
    if self.settings.pestPressure and SoilConstants.PEST_PRESSURE then
        local field = self.fieldData[fieldId]
        if field then
            local pp = SoilConstants.PEST_PRESSURE
            if field.pestHarvestResetDone ~= true then
                field.pestPressure = (field.pestPressure or 0) * pp.HARVEST_RESET_FRACTION
                field.pestHarvestResetDone = true
            end
            field.insecticideDaysLeft = 0
        end
    end

    -- Clear weed/disease chemical protection on harvest too (#639). The crop cycle ends
    -- with the harvest, so carrying the previous spray's "protected" status into the bare
    -- field left the HUD showing weed/disease protection that the player could not clear.
    -- Mirrors the insecticide reset above (counters only - pressure is re-derived live).
    do
        local field = self.fieldData[fieldId]
        if field then
            field.herbicideDaysLeft = 0
            field.fungicideDaysLeft = 0
        end
    end

    -- Nutrient depletion uses original (biological) liters - the soil gave up these
    -- nutrients regardless of the yield modifier applied in the combine hook.
    self:updateFieldNutrients(fieldId, fruitTypeIndex, liters, strawRatio, area)

    -- Cross-mod harvest bus: emit BEFORE any harvest-time disease reset so the field's
    -- disease severity at harvest is still reachable (the ecosystem diseased-food model
    -- needs harvested liters + severity per field/fill type). No-op if nothing listens.
    self:_emitHarvest(fieldId, fruitTypeIndex, liters, area)

    -- Reset session spray coverage so the next fertilizing pass starts fresh
    local harvestField = self.fieldData[fieldId]
    if harvestField then
        harvestField.sessionCoverageHa       = 0
        harvestField.sessionCoverageFraction = 0
        harvestField.sessionCoverageCells    = {}
        harvestField.sessionOverlapOdo, harvestField.sessionOverlapBy = nil, nil   -- MAINTENANCE row 234
        harvestField.sessionLastProduct      = nil
        harvestField._geometricCoverageOwner = nil  -- #753
        harvestField._farmlandAreaConfirmed  = nil  -- re-confirm on next session's first spray (#507)

        -- #738 no-till OM: the crop is off the field. Fresh, untouched residue now covers
        -- bare ground, so reset the tillage-since-harvest tracker and end the no-till
        -- credit - fallow recovery governs OM until the next crop is sown/drilled.
        harvestField.tilledSinceHarvest = false
        harvestField.noTillActive       = false
        harvestField.sprayTrailPts           = nil
        harvestField.sownCrop                = nil  -- crop harvested; lastCrop now carries it (#661)
        -- frozenYieldModifier is NOT cleared here (#598): onHarvest fires per-cut, so
        -- clearing here defeats the freeze and causes yield to drop with each combine pass.
        -- The freeze is cleared once per crop cycle in onSowing (SF-14 owns the cycle).
    end

    SoilLogger.debug("Harvest: Field %d, Crop %d, %.0fL (biological), area=%.1f", fieldId, fruitTypeIndex, liters, area or 0)

    -- Broadcast to clients in multiplayer, throttled to once every 5 s per field.
    -- onHarvest is driven by Combine.addCutterArea, which fires many times per second
    -- per combine. An unthrottled broadcast here floods the network the instant the
    -- cutter engages the crop and stalls every client - the dedicated-server FPS
    -- collapse in issue #631. Mirror the same 5 s throttle already used by onMow and
    -- onFertilizerApplied so the per-tick fire-rate no longer reaches the wire.
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer then
        local field = self.fieldData[fieldId]
        if field and SoilFieldUpdateEvent then
            local now = g_currentMission.time or 0
            if not self._harvestBroadcastTime then self._harvestBroadcastTime = {} end
            local last = self._harvestBroadcastTime[fieldId] or 0
            if (now - last) >= 5000 then
                self._harvestBroadcastTime[fieldId] = now
                SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
            end
        end
    end
end

--- Hook delegate: called by HookManager when fertilizer applied
--- Hook delegate: called by HookManager when a mower/swather cuts forage crops.
--- Handles nutrient depletion for crops that are CUT but not direct-threshed:
--- grass, alfalfa, clover, mowed triticale, etc.
--- Uses area-based depletion (not liter-based) since no yield liters are produced
--- at mow time - the cut material is left as a windrow for later pickup.
---@param fieldId    number Field/farmland ID
---@param fruitTypeIndex number FS25 fruit type index
---@param areaHa     number Area mowed this tick in hectares
function SoilFertilitySystem:onMow(fieldId, fruitTypeIndex, areaHa)
    if not self.settings.enabled or not self.settings.nutrientCycles then return end
    if not areaHa or areaHa <= 0 then return end

    local field = self:getOrCreateField(fieldId, true)
    if not field then
        self:warning("onMow: field %d not found", fieldId)
        return
    end

    local fruitDesc = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    if not fruitDesc then
        self:warning("onMow: fruit type %d not found", fruitTypeIndex)
        return
    end

    -- Mowing ALWAYS uses CROP_EXTRACTION_FORAGE, never the per-crop grain rates.
    -- Reason: CROP_EXTRACTION rates are calibrated for harvested grain volume/density
    -- (threshed yield, e.g. wheat at 0.39 L/sqm). The Mower spec cuts whole-plant
    -- biomass (e.g. wheat windrow at 3.8 L/sqm) - a completely different density.
    -- Using grain rates with windrow-equivalent area would over-extract by ~10x.
    -- CROP_EXTRACTION_FORAGE is calibrated for cut green biomass at MOWER_HA_FACTOR.
    -- This also prevents "mowing wheat before harvest depletes N faster than combining"
    -- scenarios that would confuse players (TisonK's review note on PR #265).
    local rates = SoilConstants.CROP_EXTRACTION_FORAGE or SoilConstants.CROP_EXTRACTION_DEFAULT

    local diffMult = SoilConstants.DIFFICULTY.MULTIPLIERS[self.settings.difficulty] or 1.0
    local haFactor = SoilConstants.MOWER_HA_FACTOR or 6.0
    local fieldArea = field.fieldArea
    local fieldAreaHa = (fieldArea and fieldArea > 0) and fieldArea or 1.0

    -- Per-day area cap (same rationale as onPlowing/onCultivation/onMulching): total
    -- depletion from mowing cannot exceed one full-field-equivalent per day regardless of
    -- pass count. Grass on a permanent meadow extends past the registered field polygon and
    -- the header overlaps heavily, so without this clamp a single mowing session over-counts
    -- the worked area several times over and floors N/P/K in one go (#730, #706). The mower
    -- hook already feeds actually-cut area (lastChangedArea), so this cap is the backstop.
    local today = (g_currentMission and g_currentMission.environment and
                   g_currentMission.environment.currentDay) or 0
    local areaLedger = self._mowAreaToday
    local entry = areaLedger and areaLedger[fieldId]
    local entryDay, entryArea = entry and entry.day, entry and entry.used
    local used = entryDay == today and entryArea or 0
    local clampedArea = math.min(areaHa, math.max(0, fieldAreaHa - used))
    if clampedArea <= 0 then return end

    -- The hook supplies a field average, not a verified set of changed cells.
    -- Keep the cost and its daily cap on the elected legacy writer.
    local save, mission = SoilFineGridSave, g_currentMission
    if mission == nil or type(save) ~= "table" or type(save.canDrainLegacyField) ~= "function"
        or not save.canDrainLegacyField(mission, self, fieldId, field)
        or field.fieldArea ~= fieldArea
        or self._mowAreaToday ~= areaLedger or (areaLedger and areaLedger[fieldId] ~= entry)
        or (entry and (entry.day ~= entryDay or entry.used ~= entryArea))
        or (mission.environment and mission.environment.currentDay or 0) ~= today then
        return false, "LEGACY_NUTRIENT_AUTHORITY_UNAVAILABLE"
    end

    local factor   = (clampedArea / fieldAreaHa) * haFactor * diffMult

    local limits = SoilConstants.NUTRIENT_LIMITS
    local nitrogen = math.max(limits.MIN, field.nitrogen - rates.N * factor)
    local phosphorus = math.max(limits.MIN, field.phosphorus - rates.P * factor)
    local potassium = math.max(limits.MIN, field.potassium - rates.K * factor)
    if areaLedger == nil then areaLedger = {}; self._mowAreaToday = areaLedger end
    if entryDay ~= today then
        entry = { day = today }
        areaLedger[fieldId] = entry
    end
    entry.used = used + clampedArea
    field.nitrogen, field.phosphorus, field.potassium = nitrogen, phosphorus, potassium

    field.lastCrop    = fruitDesc.name
    field.lastHarvest = (g_currentMission and g_currentMission.environment
                         and g_currentMission.environment.currentDay) or 0

    SoilLogger.debug("Mow: Field %d, %s, %.5f ha (cut %.5f, day-used %.3f/%.2f) - N:%.1f P:%.1f K:%.1f",
        fieldId, fruitDesc.name, clampedArea, areaHa, entry.used, fieldAreaHa,
        field.nitrogen, field.phosphorus, field.potassium)

    -- Broadcast field update to clients in multiplayer (throttled - mower fires every tick)
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo
        and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent then
            local now = g_currentMission.time or 0
            if not self._tillBroadcastTime then self._tillBroadcastTime = {} end
            local last = self._tillBroadcastTime[fieldId] or 0
            if (now - last) >= 5000 then
                self._tillBroadcastTime[fieldId] = now
                SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
            end
        end
    end
end

--- Restores soil nutrients based on fertilizer type
---@param fieldId number The field being fertilized
---@param fillTypeIndex number FS25 fill type index for fertilizer
---@param liters number Amount applied in liters
---@param boomPoints table|nil RSF-F905: this tick's boom points, captured before the application
function SoilFertilitySystem:onFertilizerApplied(fieldId, fillTypeIndex, liters, boomPoints)
    -- RSF-F196 V7: the resolved result enters the application path HERE, as the
    -- second fence behind R2 (the dose is zeroed) and R3 (every consumer refuses
    -- by name). A refused product returns exactly false BEFORE the nutrient buffer,
    -- agronomy, organic input, overlay refresh or multiplayer broadcast; a valid
    -- pass returns exactly true after its side effects complete, and both callers
    -- gate the fertilizer-specific burn, scorch, boom paint and litre coverage on
    -- result == true. Not a whole-helper gate: herbicide-, insecticide- and
    -- fungicide-only products never come through this function and keep their
    -- direct effects, paint, coverage and heat scorch. A system with no refused
    -- table in reach (a bench) refuses nothing, which is today's behaviour.
    local hm = self.hookManager
    if hm ~= nil and type(hm.isRefusedProduct) == "function" and hm:isRefusedProduct(fillTypeIndex) then
        return false
    end

    self:applyFertilizer(fieldId, fillTypeIndex, liters, boomPoints)

    local fillType = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)

    SoilLogger.debug("Fertilizer: Field %d, %s, %.4fL", fieldId, fillType and fillType.name or "unknown", liters)

    -- Organic certification compliance: a synthetic (non-approved) input on a
    -- transitioning or certified field is a breach (full reset to conventional).
    if g_SoilFertilityManager and g_SoilFertilityManager.organic and fillType then
        g_SoilFertilityManager.organic:onInputApplied(fieldId, fillType.name)
    end

    -- Trigger overlay refresh so the map tile color updates promptly after spraying.
    -- Throttled to once every 2 seconds to avoid rebuilding samplePoints every frame.
    local now = (g_currentMission and g_currentMission.time) or 0
    if not self._fertOverlayRefreshTime then self._fertOverlayRefreshTime = 0 end
    if (now - self._fertOverlayRefreshTime) >= 2000 then
        self._fertOverlayRefreshTime = now
        local overlay = g_SoilFertilityManager and g_SoilFertilityManager.soilMapOverlay
        if overlay then overlay:requestRefresh() end
    end

    -- Broadcast to clients in multiplayer, throttled to once every 5 seconds per
    -- field+product combination. Keying on fillTypeIndex means switching fertilizer
    -- types (e.g. N → K) triggers an immediate first broadcast for the new product,
    -- rather than inheriting the cooldown from the previous product's last broadcast.
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer then
        local now = g_currentMission.time or 0
        if not self._fertBroadcastTime then self._fertBroadcastTime = {} end
        local bKey = fieldId .. "_" .. tostring(fillTypeIndex)
        local last = self._fertBroadcastTime[bKey] or 0
        if (now - last) >= 5000 then
            self._fertBroadcastTime[bKey] = now
            local field = self.fieldData[fieldId]
            if field and SoilFieldUpdateEvent then
                SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
            end
        end
    end
    return true
end

-- Hook delegate: called by HookManager when field ownership changes.
-- PHASE 1: Soil data is PRESERVED across ownership changes - real soil does not
-- reset when land is sold.  We only update active-set membership here.
function SoilFertilitySystem:onFieldOwnershipChanged(fieldId, farmlandId, farmId, authorityOnly)
    if not fieldId or fieldId <= 0 then return end

    -- #1197: a plan made by another farm ends with the owner change (before the early
    -- returns below: a sale to farm id 0 and NPC-managed ground both return).
    if PlannedCrop ~= nil and self.fieldData ~= nil then
        PlannedCrop.onOwnerChanged(fieldId, self.fieldData[fieldId], farmId)
    end

    if g_server~=nil and SoilPestObservations and type(SoilPestObservations.invalidate)=="function" then
        SoilPestObservations.invalidate(self,fieldId)
    end

    -- Legacy daily attempts and earned map remainders share the field's
    -- ownership lifetime even when the scalar field row is kept on transfer.
    if g_server ~= nil then
        self._dailyNpkOwnership = self._dailyNpkOwnership or {}
        self._dailyNpkOwnership[fieldId] = {}
        local field = self.fieldData and self.fieldData[fieldId]
        if field ~= nil and self._legacyDailyRemainders ~= nil then
            self._legacyDailyRemainders[field] = nil
        end
    end
    local deferred = self._deferredOwnedParcels
    if deferred ~= nil then deferred[fieldId] = nil end

    -- Ownership is a permission change, not a field-membership change. Bump
    -- the live server registry before either release path can return so a
    -- previously decided fine-grid receipt cannot retain its old access token.
    -- The registry is absent on clients and before Phase 2-C is installed.
    local reg = self.fineGridRegistry
    if reg ~= nil then
        local grid = SoilFineGrid
        local ok, noted = false, nil
        if grid ~= nil and g_server ~= nil then
            ok, noted = pcall(grid.notePermissionChange, reg, farmlandId)
        end
        if not ok or noted ~= true then
            if grid ~= nil then grid.markPermissionFault(reg, "OWNERSHIP_PERMISSION_REVISION")
            elseif type(reg) == "table" then reg.permissionFault = "PERMISSION_MODULE_UNAVAILABLE" end
            -- Do not log the thrown error: it may contain a private path or
            -- another mod's data. The hold is queryable through holdState.
            SoilLogger.warning("[Soil2m] ownership permission authority held; 2 m application unavailable")
        end
    elseif SoilFineGridSave ~= nil and type(SoilFineGridSave.noteDailyBootOwnership) == "function" then
        SoilFineGridSave.noteDailyBootOwnership(g_currentMission, self, farmlandId)
    end
    if g_server ~= nil and type(SoilFineGridViewOwner) == "table"
        and type(SoilFineGridViewOwner.onOwnershipChanged) == "function" then
        SoilFineGridViewOwner.onOwnershipChanged(self, fieldId)
    end
    if farmId == nil or farmId == 0 then
        -- Field sold / abandoned - pull it out of the active simulation set,
        -- UNLESS it is NPC-managed ground (the designation keeps it active; the
        -- symmetric leave only fires on a designation lapse, never on a farm
        -- release while an NPC works it). fieldData intentionally kept.
        if NpcSoilBridge and NpcSoilBridge:isNPCManaged(fieldId) == true then
            SoilLogger.debug("[PERF-P1] Field %d released by farm but NPC-managed - stays active", fieldId)
            return
        end
        self:_removeFromActiveSet(fieldId)
        -- #1276: nothing refreshes a field outside the active set, so drop its bands; a harvest
        -- on it (contract work, unowned) takes the uniform removal.
        if g_server ~= nil and SpatialNutrients and SpatialNutrients.ENABLED then
            SpatialNutrients:clearFieldBands(self, self.fieldData[fieldId])
        end
        if authorityOnly then return end
        -- Clear GRLE so unmasked DMV no longer colours this unowned field.
        if self.layerSystem and self.layerSystem.available then
            self.layerSystem:clearFieldFromLayers(fieldId, nil)
        end
        SoilLogger.debug("[PERF-P1] Field %d released by farm - removed from active set (data preserved)", fieldId)
        return
    end

    -- F61: invalidate cached poly verts so coverage re-resolves the polygon at next use
    -- Keep the roster current while disabled, without seeding a newly bought
    -- field or touching any density layers.
    local field = self:getOrCreateField(fieldId, not authorityOnly)
    if field then
        invalidatePolyVerts(field)
        -- [SF-52] a field can join or leave this farmland on transfer, changing
        -- the parcel union, so drop the union cache alongside the per-field one.
        self:_invalidateFarmlandPolygons()
        self:_addToActiveSet(fieldId)
        -- #1276: a bought field gets its bands at once (the polygon cache is clear), not at the
        -- next midnight.
        if not authorityOnly then self:_refreshFieldBandsForBatch(fieldId, field) end
        SoilLogger.debug("[PERF-P1] Field %d acquired by farm %d - added to active set", fieldId, farmId)
    elseif authorityOnly and g_server ~= nil then
        self:_queueDeferredOwnedParcel(fieldId, farmId)
    end
end

function SoilFertilitySystem:_queueDeferredOwnedParcel(fieldId, farmId)
    local mission, manager, land = g_currentMission, g_SoilFertilityManager, g_farmlandManager
    local info = mission and mission.missionInfo
    local farmlands, mapping = land and land.farmlands, land and land.farmlandMapping
    local unbuyable = FarmlandManager and FarmlandManager.NOT_BUYABLE_FARM_ID or 255
    if g_server == nil or info == nil or manager == nil or manager.soilSystem ~= self
        or type(fieldId) ~= "number" or fieldId % 1 ~= 0 or fieldId <= 0
        or type(farmId) ~= "number" or farmId % 1 ~= 0 or farmId <= 0 or farmId >= unbuyable
        or self.fieldData[fieldId] ~= nil or type(farmlands) ~= "table" or type(mapping) ~= "table" then return end
    local parcel = rawget(farmlands, fieldId)
    if parcel == nil or rawget(mapping, fieldId) ~= farmId then return end
    self._dailyNpkOwnership = self._dailyNpkOwnership or {}
    self._dailyNpkOwnership[fieldId] = self._dailyNpkOwnership[fieldId] or {}
    self._deferredOwnedParcels = self._deferredOwnedParcels or {}
    self._deferredOwnedParcels[fieldId] = { farm = farmId, mission = mission, server = g_server, manager = manager,
        info = info, slot = info.savegameIndex, directory = info.savegameDirectory,
        land = land, farmlands = farmlands, mapping = mapping, parcel = parcel }
end

-- Resume one deferred purchase per update. The parcel's live ownership and
-- the completed legacy load must still authorize creation in this career.
function SoilFertilitySystem:_resumeDeferredOwnedParcel()
    local queued = self._deferredOwnedParcels
    if queued == nil or next(queued) == nil or self._resumingOwnedParcel then return end
    local server, mission, manager, land = g_server, g_currentMission, g_SoilFertilityManager, g_farmlandManager
    local settings = self.settings
    if server == nil or mission == nil or manager == nil or manager.soilSystem ~= self or manager.settings ~= settings
        or not self.isInitialized or not settings.enabled or self.fieldsScanPending or self._fieldScanState ~= nil
        or self.fineGridRegistry ~= nil or self._fineDailyNpkOwned == true
        or (manager.soilLoadState ~= "VALID" and manager.soilLoadState ~= "NONE")
        or manager._soilLoadClosed or type(land) ~= "table" then return end
    local mapping, farmlands = land.farmlandMapping, land.farmlands
    if type(mapping) ~= "table" or type(farmlands) ~= "table" then return end
    local native = SoilNativeSave
    local boundary = native and native.current
    if boundary ~= nil and (boundary.mission ~= mission or boundary.closed or boundary.attempt ~= nil) then return end
    local save = SoilFineGridSave
    local authorizesDiscovery = save and save.canDiscoverLegacyParcel
    if type(authorizesDiscovery) ~= "function" then return end
    local attemptId = boundary and boundary.nextAttemptId
    local snapshot = manager.scalarSnapshot
    local snapshotState = snapshot and snapshot.state
    if snapshotState == "UNVERIFIED" then return end
    local loadState, records = manager.soilLoadState, self.fieldData
    local ownership = self._dailyNpkOwnership
    if type(records) ~= "table" or type(ownership) ~= "table" then return end
    local function sameCareer()
        return g_server == server and g_currentMission == mission and g_SoilFertilityManager == manager
            and manager.soilSystem == self and manager.soilLoadState == loadState and not manager._soilLoadClosed
            and manager.scalarSnapshot == snapshot and (snapshot == nil or snapshot.state == snapshotState)
            and self.fieldData == records and self.settings == settings and manager.settings == settings
            and settings.enabled == true and self.isInitialized
            and self._fieldScanState == nil and not self.fieldsScanPending
            and self.fineGridRegistry == nil and self._fineDailyNpkOwned ~= true
            and g_farmlandManager == land and land.farmlandMapping == mapping and land.farmlands == farmlands
            and SoilFineGridSave == save and save.canDiscoverLegacyParcel == authorizesDiscovery
            and SoilNativeSave == native and (native == nil or native.current == boundary)
            and (boundary == nil or boundary.mission == mission and not boundary.closed
                and boundary.attempt == nil and boundary.nextAttemptId == attemptId)
    end
    local function samePurchase(fieldId, purchase)
        local info = mission.missionInfo
        return purchase.mission == mission and purchase.server == server and purchase.manager == manager
            and g_currentMission == mission and g_server == server and g_SoilFertilityManager == manager
            and manager.soilSystem == self and purchase.info == info and info.savegameIndex == purchase.slot
            and info.savegameDirectory == purchase.directory
            and g_farmlandManager == land and purchase.land == land
            and land.farmlands == farmlands and purchase.farmlands == farmlands
            and land.farmlandMapping == mapping and purchase.mapping == mapping
            and rawget(farmlands, fieldId) == purchase.parcel and rawget(mapping, fieldId) == purchase.farm
            and self._dailyNpkOwnership == ownership
            and self._deferredOwnedParcels == queued and queued[fieldId] == purchase
    end

    -- Walk current parcel IDs cyclically, advancing even when the selected
    -- purchase stays queued. A removed or held purchase cannot strand the cursor.
    local cursor = self._lastDeferredOwnedParcel or 0
    local firstId, followingId
    for fieldId, purchase in pairs(queued) do
        if not samePurchase(fieldId, purchase) then
            queued[fieldId] = nil
        elseif not purchase.interrupted then
            if firstId == nil or fieldId < firstId then firstId = fieldId end
            if fieldId > cursor and (followingId == nil or fieldId < followingId) then followingId = fieldId end
        end
    end
    local fieldId = followingId or firstId
    if fieldId == nil then return end
    self._lastDeferredOwnedParcel = fieldId
    local purchase, revision = queued[fieldId], ownership[fieldId]
    local function sameSelectedPurchase()
        return samePurchase(fieldId, purchase) and ownership[fieldId] == revision
    end
    local function current()
        return sameCareer() and sameSelectedPurchase()
    end
    local function authorized()
        return current() and authorizesDiscovery(mission, self) and current()
    end
    -- A pre-admission refusal can recover on a later update while the
    -- original purchase survives. An admitted attempt may have effects.
    local admitted = false
    local function authorizeAllocation()
        if not authorized() then return false end
        admitted = true
        return true
    end
    self._resumingOwnedParcel = true
    local ok, complete = pcall(function()
        if not authorized() then return false end
        local field = self:getOrCreateField(fieldId, true, nil, authorizeAllocation)
        if field == nil or not authorized() or records[fieldId] ~= field then return false end
        invalidatePolyVerts(field)
        self:_invalidateFarmlandPolygons()
        self:_addToActiveSet(fieldId)
        return true
    end)
    self._resumingOwnedParcel = nil
    if self._deferredOwnedParcels == queued and queued[fieldId] == purchase then
        if (ok and complete) or not sameSelectedPurchase()
            or (not admitted and (self.fieldData ~= records or records[fieldId] ~= nil)) then
            queued[fieldId] = nil
        elseif admitted then
            purchase.interrupted = true
            SoilLogger.warning("[Soil] Deferred discovery of parcel %s was interrupted and is held", tostring(fieldId))
        elseif not ok and not purchase.retryPending then
            SoilLogger.warning("[Soil] Deferred discovery of parcel %s failed before allocation and can retry", tostring(fieldId))
            purchase.retryPending = true
        end
    end
end

--- Clears any pending amendment-burn one-shot (lime or OM applied over the previous
--- growing crop, #437). That penalty belongs to the crop that was growing when the
--- amendment landed; sowing a NEW crop (including direct drilling over the old one) or
--- tilling the field voids it. The one-shot is otherwise only consumed at harvest, so
--- replanting without harvesting left it stuck on the field and it wrongly docked the
--- next crop's yield by up to 80% - the persistent-burn-after-replant bug reported by
--- multiple players (direct seeding over a burned field never reset it).
---@param field table        Field data record
---@param fieldId number     Field id (logging only)
---@param reason string      What cleared it ("sowing"/"cultivation"/"plowing"), for logs
---@return boolean cleared   true if a pending burn was present and removed
function SoilFertilitySystem:clearAmendmentBurn(field, fieldId, reason)
    if not field or (field.amendBurnPenalty or 0) <= 0 then return false end
    field.amendBurnPenalty   = nil
    field._amendBurnNotified = nil
    field._amendBurnTickTime = nil
    SoilLogger.debug("Amendment burn cleared on %s for field %s", tostring(reason), tostring(fieldId))
    return true
end

--- Hook delegate: called by HookManager when sowing/planting occurs on a field.
--- Called when a field is sown. Reserved for future sowing-time logic.
--- NOTE: We previously cleared lastCrop here to force live HUD detection (#123),
--- but that caused duplicate crop entries in history when the same crop is replanted
--- (especially visible with FS25_CropRotation installed - issue #204).
--- Live FieldState detection in getFieldInfo() works regardless of lastCrop, so
--- the clearing was unnecessary and harmful to rotation history accuracy.
---@param fieldId number The field being sown
---@param area number Area processed in hectares
---@param seedsFruitType number|nil  Fruit type index of the seed going in the ground
---@param cropBiomass number|nil  Crop biomass factor 0..1 if a standing/dead cover crop was drilled in (#778)
-- SF-57: the seedbed ground-type weight captured once at the last sowing
-- position. GROUND_TYPE is read through the base game's density map util (the
-- third return of getFieldDataAtWorldPosition), banded into the SEEDBED_WEIGHT
-- table (plowed/seedbed resists, cultivated normal, stubble tillage eases).
-- A nil read or an unknown band degrades to the neutral 1.0.

-- The drilling-window advisory (the field-info line): whether the coming days
-- are a good or risky window for putting seed in this ground. It speaks from the
-- SCS sky-reading (clouds now, rain now, the season's habits) and the ground
-- moisture against the establishment kill condition. Advice never gates or
-- writes; it is silent when SCS is absent (never guessing), and the weaker
-- forecast-only form is used when the moisture read is unavailable. The verdict
-- is a stable l10n key.
function SoilFertilitySystem:_drillingAdvisory(fieldId)
    local cs = g_currentMission ~= nil and g_currentMission.cropStressManager
    if cs == nil or cs.getRainOutlook == nil then return nil end
    local d = SoilConstants.DRILLING
    local horizon = SoilDuration.seasonScaled(d.ESTABLISHMENT_HORIZON_DAYS)
    local ok, out = pcall(function() return cs:getRainOutlook(horizon) end)
    if not ok or out == nil or type(out.likelihood) ~= "number" then return nil end
    local moist, hasMoisture = 0.5, false
    if cs.getMoisture ~= nil then
        local ok2, m = pcall(function() return cs:getMoisture(fieldId) end)
        if ok2 and type(m) == "number" then moist, hasMoisture = m, true end
    end
    if out.likelihood < d.RISKY_LIKELIHOOD then
        return "sf_notify_drill_good"
    end
    -- An SCS that publishes getFieldWater reads on the millimetre scale, where the old 0.5
    -- is a moist field far below field capacity: it has its own threshold. Only the
    -- presence of the function decides the scale (getFieldWater and the mm getMoisture came in
    -- the same Seasonal Crop Stress change); the advice never calls it.
    local wetAt = d.WET_GROUND_MOISTURE
    if type(cs.getFieldWater) == "function" then wetAt = d.WET_GROUND_MOISTURE_MM end
    if hasMoisture and moist >= wetAt then
        return "sf_notify_drill_risky"
    end
    return "sf_notify_drill_forecast_only"
end
function SoilFertilitySystem:_seedbedWeightAtLastSow()
    local x = self._lastTillageX
    local z = self._lastTillageZ
    if x == nil or z == nil then return 1.0 end
    local groundType = nil
    pcall(function()
        local _, _, gt = FSDensityMapUtil.getFieldDataAtWorldPosition(x, 0, z)
        groundType = gt
    end)
    if groundType == nil then return 1.0 end
    local w = EstablishmentFailure.SEEDBED_WEIGHT[groundType]
    if w == nil then
        -- The enum value may be a number; map back through the weight table by
        -- matching the name from the util's lookup when available.
        return 1.0
    end
    return w
end

---@param fieldId number
---@param area number Area sown this tick, in ha
---@param seedsFruitType number|nil Fruit type index of the seed
---@param cropBiomass number|nil Crop biomass factor 0..1 of a standing crop drilled through (#778)
---@param residueHa number|nil Harvest residue area the drill worked this tick, in ha (#1211)
function SoilFertilitySystem:onSowing(fieldId, area, seedsFruitType, cropBiomass, residueHa)
    if not fieldId or fieldId <= 0 then return end
    local field = self:getOrCreateField(fieldId, true)
    if not field then return end

    -- SF-14: sowing opens a NEW crop cycle, so the previous crop's yield
    -- capture and freeze are cleared here (not on the next game day). The
    -- same crop does not change its yield result halfway through harvest, but
    -- a fresh sowing must start clean: the old capture no longer describes
    -- the standing crop and the old freeze no longer applies.
    field.frozenYieldModifier  = nil
    field.frozenYieldFruitType = nil
    field.zoneYieldCaptureReady = nil
    -- #1197: the planned crop has served once a crop with a target row goes in (the clear
    -- broadcasts itself).
    if PlannedCrop ~= nil then PlannedCrop.onSowing(fieldId, field, seedsFruitType) end
    -- A new crop cycle: its first harvest cut applies the pest reset one time (onHarvest).
    field.pestHarvestResetDone = nil
    -- RSF-741 item 10: a new crop cycle ends the harvest-underwrite record too.
    field.harvestUnderwriteProvenance = nil
    -- A new crop cycle: its first harvest shifts the crop history.
    -- false, not nil: nil means "an old save" to updateFieldNutrients. The first
    -- sowing pass of the cycle records its day, and each pass records the sown crop.
    -- Both tell a cut of the new crop from the rest of an old crop that is still
    -- standing (see updateFieldNutrients).
    if field.historyShiftedThisCycle ~= false or field.historyCycleSowDay == nil then
        field.historyCycleSowDay = (g_currentMission and g_currentMission.environment
                                    and g_currentMission.environment.currentDay) or 0
    end
    field.historyShiftedThisCycle = false
    field.historyCycleCrop = nil
    if seedsFruitType and g_fruitTypeManager then
        local cycleDesc = g_fruitTypeManager:getFruitTypeByIndex(seedsFruitType)
        if cycleDesc and cycleDesc.name and cycleDesc.name ~= "" then
            field.historyCycleCrop = cycleDesc.name
        end
    end

    -- SF-18: opening (or extending) the establishment window. Every sowing pass
    -- extends, making re-drilling and multi-day drilling the same case.
    -- SF-57: the seedbed ground-type weight is read once at the sowing position
    -- (a fact about how the seed went in, never resampled during the window).
    if g_SoilFertilityManager and g_SoilFertilityManager.establishment then
        local seedbedWeight = self:_seedbedWeightAtLastSow()
        g_SoilFertilityManager.establishment:onSowing(fieldId, seedbedWeight)
    end

    -- Record the crop being seeded so the HUD/map show it right away (#661). Live FieldState
    -- detection only returns the new crop once the sampled point (field centroid) has actually
    -- been seeded, so on a half-finished pass the readout fell back to lastCrop and showed the
    -- PREVIOUS crop (e.g. "beans" while drilling wheat). sownCrop is a bridge to the crop in
    -- the ground: it does NOT touch the lastCrop rotation-history chain (kept intact for #204)
    -- and is cleared on harvest and by a full establishment kill (EstablishmentFailure
    -- _recordFullKill). getFieldInfo prefers it over lastCrop when no live crop is detected.
    -- Disease selection reads it too (the selectDisease callers, the hybrid strainForPair,
    -- the scout report and the admin Set Disease list), so it is not display-only.
    if seedsFruitType and g_fruitTypeManager then
        local seedDesc = g_fruitTypeManager:getFruitTypeByIndex(seedsFruitType)
        if seedDesc and seedDesc.name and seedDesc.name ~= "" then
            field.sownCrop = seedDesc.name
        end
    end
    -- #1210: a crop was sown since the last host end (the host step clears it at the next
    -- host end). The fungicide gate lets this crop be sprayed before the host read sees it.
    -- Only a fruit the host read counts (a crop or a perennial forage): a cover crop such
    -- as oilseed radish is never a host, so it opens no gate.
    if seedsFruitType and g_fruitTypeManager and self:_hostCanBe(seedsFruitType) then
        field.sownAfterEnd = true
        if field.cutThisHost then field.sownAfterCut = true end
    end

    -- #738 no-till OM: a crop drilled into UNTILLED residue (no plough/cultivator/strip
    -- pass since the last harvest) is a no-till crop and accrues the daily OM credit while
    -- it grows. A crop sown after any tillage pass is conventional (tilledSinceHarvest set
    -- by those hooks, cleared at harvest). This is the agronomic definition of no-till -
    -- you drill instead of tilling - so it needs no implement-type detection.
    field.noTillActive = not field.tilledSinceHarvest

    local areaHa = area or 0.001
    local fieldAreaHa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0
    local factor = areaHa / fieldAreaHa

    local changed = false

    -- Planting a new crop voids any pending amendment burn from the previous crop.
    if self:clearAmendmentBurn(field, fieldId, "sowing") then changed = true end

    -- Seeding disrupts weed seedlings via seed opener soil disturbance.
    -- Partially resets weed pressure based on area processed.
    if self.settings.weedPressure and SoilConstants.WEED_PRESSURE and (field.weedPressure or 0) > 0 then
        local weedReduction = field.weedPressure * factor
        field.weedPressure = math.max(0, field.weedPressure - weedReduction)
        if factor > 0.01 then
            field.herbicideDaysLeft = 0
        end
        changed = true
    end

    -- CD-9: new crop planted → 50% resistance decay (partial reset).
    -- Resistance never fully resets on planting; the half-life means a resistant
    -- field stays somewhat resistant going into the new season.
    if field.resistance then
        for mode, val in pairs(field.resistance) do
            field.resistance[mode] = val * 0.5
            if field.resistance[mode] < 0.01 then field.resistance[mode] = 0 end
        end
        changed = true
    end

    -- #1211: the residue the drill worked this tick (stubble its openers cleared), paid once
    -- with the same amount as any other tool. A drill into bare or worked ground pays none.
    if self:_applyResidueCredit(fieldId, field, residueHa) then changed = true end

    -- Seeding disrupts weed seedlings in the local zone cell too (pressures stay on the
    -- coarse grid). #1211: outside the residue block, as on the tillage paths.
    local tx, tz = self._lastTillageX, self._lastTillageZ
    if tx and tz and self.settings.weedPressure then
        local zone = SoilConstants.ZONE
        local cellFactor = areaHa / zone.CELL_AREA_HA
        local cellKey = tostring(math.floor(tx / zone.CELL_SIZE) * 10000 + math.floor(tz / zone.CELL_SIZE))
        if not field.zoneData then field.zoneData = {} end
        local cell = field.zoneData[cellKey]
        if cell and cell.weedPressure then
            cell.weedPressure = math.max(0, cell.weedPressure - (cell.weedPressure * cellFactor))
        end
    end

    -- #778: green-manure incorporation by direct drill. A seeder that drills through a standing
    -- or dead cover crop (over-wintered oilseed radish, failed crop, sod) works its biomass into
    -- the opener slot - no inversion, so a smaller boost than mulching. Awarded ONLY when the
    -- crop-biomass probe actually detected a standing crop (biomass > 0).
    if self.settings.residueIncorporation and cropBiomass and cropBiomass > 0
       and SoilConstants.CROP_INCORPORATION and SoilConstants.CROP_INCORPORATION.SOWING then
        if self:_applyCropIncorporation(fieldId, field, SoilConstants.CROP_INCORPORATION.SOWING,
                                        cropBiomass, factor, areaHa) then
            changed = true
        end
    end

    if changed then self:_broadcastTillageUpdate(fieldId, field) end
end

--- Resets session spray coverage (pass %) for a field.
--- Called on harvest, tillage (plow/cultivate/weed) and game-day change so that
--- stale coverage does not suppress the next legitimate spraying pass.
---@param fieldId number
---@param reason string|nil Debug label for the log line
function SoilFertilitySystem:resetSessionCoverage(fieldId, reason)
    local field = self.fieldData[fieldId]
    if not field then return end
    local hasCells = field.sessionCoverageCells and next(field.sessionCoverageCells) ~= nil
    if not hasCells and (field.sessionCoverageHa or 0) == 0 then return end
    field.sessionCoverageHa       = 0
    field.sessionCoverageFraction = 0
    field.sessionCoverageCells    = {}
    field.sessionOverlapOdo, field.sessionOverlapBy = nil, nil   -- MAINTENANCE row 234
    field.sessionLastProduct      = nil
    field._farmlandAreaConfirmed  = nil
    field._geometricCoverageOwner = nil  -- #753: re-detect geometric path each session
    field.sprayTrailPts           = nil
    field._zoneBaseline           = nil   -- #735: re-snapshot the pre-spray baseline next session
    SoilLogger.debug("Session coverage reset: field %d (%s)", fieldId, reason or "?")
end

--- #674: incorporate standing/dead crop biomass (green manure) into the soil.
--- Applied on top of residue incorporation when a tillage or mulch pass works through
--- a detected crop. Scales the profile's OM/N/P/K by the crop biomass (0..1) and the
--- field-fraction processed this tick, and mirrors the bump into the local zoneData
--- cell so the HUD/overlay reflect it. Returns true if anything changed.
---@param fieldId number
---@param field table The field data table
---@param profile table A SoilConstants.CROP_INCORPORATION.* profile (OM/N/P/K)
---@param biomass number Crop biomass factor 0..1 (from growth state)
---@param factor number Field-fraction processed this tick (clampedArea / fieldAreaHa)
---@param areaHa number Area processed this tick, in hectares (for the per-cell write)
---@return boolean changed
function SoilFertilitySystem:_applyCropIncorporation(fieldId, field, profile, biomass, factor, areaHa)
    if not profile or not biomass or biomass <= 0 or not factor or factor <= 0 then return false end
    local limits = SoilConstants.NUTRIENT_LIMITS
    local scale  = factor * biomass

    local omBefore = field.organicMatter or SoilConstants.FIELD_DEFAULTS.organicMatter
    field.organicMatter = math.min(limits.ORGANIC_MATTER_MAX, omBefore + profile.OM * scale)
    field.nitrogen   = math.min(limits.MAX, (field.nitrogen   or 0) + profile.N * scale)
    field.phosphorus = math.min(limits.MAX, (field.phosphorus or 0) + profile.P * scale)
    field.potassium  = math.min(limits.MAX, (field.potassium  or 0) + profile.K * scale)

    -- REFINED: local per-pixel bump at the tillage position on the value maps
    local tx, tz = self._lastTillageX, self._lastTillageZ
    if tx and tz then
        local zone = SoilConstants.ZONE
        local cellScale = ((areaHa or 0) / zone.CELL_AREA_HA) * biomass
        self:vmLocalBump(tx, tz, {
            organicMatter = profile.OM * cellScale,
            nitrogen      = profile.N  * cellScale,
            phosphorus    = profile.P  * cellScale,
            potassium     = profile.K  * cellScale,
        }, zone.CELL_SIZE * 0.5)
    end

    SoilLogger.debug("Crop incorporation field %d: +OM%.3f +N%.3f (biomass=%.2f factor=%.4f)",
        fieldId or -1, profile.OM * scale, profile.N * scale, biomass, factor)
    return true
end

--- #738 no-till OM: apply a tillage pass's organic-matter OXIDATION loss (deep
--- disturbance aerating buried humus). Shared by the plough/cultivator/strip-till
--- hooks with each type's own gradient value. Reduces the field-average OM (floored
--- at DECAY_FLOOR), and mirrors the loss positionally onto the OM value map at the
--- pass location - the same scalar-uses-`factor`, VM-uses-`cellFactor` split the
--- residue-incorporation writes use, degrading to scalar-only when no value map is
--- present. Returns true if the field OM changed.
---@param field table The field data table
---@param oxid number OM lost per full pass (OM_DYNAMICS.OXIDATION.*)
---@param factor number Field-fraction processed this tick (areaHa / fieldAreaHa)
---@param areaHa number Area processed this tick, for the per-cell VM intensity
---@return boolean changed
function SoilFertilitySystem:_applyTillageOxidation(field, oxid, factor, areaHa)
    if not oxid or oxid <= 0 or not field then return false end
    local omDyn  = SoilConstants.OM_DYNAMICS
    local floor  = (omDyn and omDyn.DECAY_FLOOR) or SoilConstants.NUTRIENT_LIMITS.MIN
    -- SF-56: scale oxidation by the tillage class at the pass location
    local tx, tz = self._lastTillageX, self._lastTillageZ
    local tillMult = 1.0
    if tx and tz then tillMult = self:_tillageDecompMult(tx, tz) end
    local before = field.organicMatter or SoilConstants.FIELD_DEFAULTS.organicMatter
    local after  = math.max(floor, before - oxid * tillMult * factor)
    if after >= before then return false end
    field.organicMatter = after
    if tx and tz then
        local zone = SoilConstants.ZONE
        local cellFactor = areaHa / zone.CELL_AREA_HA
        self:vmLocalBump(tx, tz, { organicMatter = -(oxid * tillMult * cellFactor) }, zone.CELL_SIZE * 0.5)
    end
    return true
end

--- #1211: pay the residue credit for the harvest residue a pass worked this tick.
--- residueHa is the stubble area the tool cleared this tick (HookManager's start-minus-end
--- count); 0 or nil on bare or already-worked ground. One OM amount per residue, whatever
--- the tool; no N, P or K (SoilConstants.RESIDUE_INCORPORATION). Not bound by the per-day
--- tillage cap: the count is the limit, because a worked pixel holds no residue for the
--- next pass. Gated by the residueIncorporation setting. Returns true if the field changed.
---@param fieldId number
---@param field table The field data table
---@param residueHa number|nil Residue area worked this tick, in hectares
---@return boolean changed
function SoilFertilitySystem:_applyResidueCredit(fieldId, field, residueHa)
    if not self.settings.residueIncorporation or not field then return false end
    local ri = SoilConstants.RESIDUE_INCORPORATION
    if not ri or not ri.OM or ri.OM <= 0 then return false end
    if type(residueHa) ~= "number" or residueHa <= 0 then return false end

    local fieldAreaHa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0
    local factor = math.min(1, residueHa / fieldAreaHa)
    local limits = SoilConstants.NUTRIENT_LIMITS
    local omBefore = field.organicMatter or SoilConstants.FIELD_DEFAULTS.organicMatter
    local omAfter  = math.min(limits.ORGANIC_MATTER_MAX, omBefore + ri.OM * factor)
    if omAfter <= omBefore then return false end
    field.organicMatter = omAfter

    -- The value map: the same per-pixel bump at the tool position as the other tillage
    -- writes, sized on the residue area of this tick.
    local tx, tz = self._lastTillageX, self._lastTillageZ
    if tx and tz then
        local zone = SoilConstants.ZONE
        self:vmLocalBump(tx, tz, { organicMatter = ri.OM * residueHa / zone.CELL_AREA_HA }, zone.CELL_SIZE * 0.5)
    end
    SoilLogger.debug("Residue incorporation field %d: +OM%.5f (residue %.5f ha)", fieldId or -1, omAfter - omBefore, residueHa)
    return true
end

--- Throttled multiplayer broadcast of a field after a tillage or sowing pass: one send
--- per field every 5 s (the server computes; clients get the field update).
---@param fieldId number
---@param field table
function SoilFertilitySystem:_broadcastTillageUpdate(fieldId, field)
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo
        and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent then
            local now = g_currentMission.time or 0
            if not self._tillBroadcastTime then self._tillBroadcastTime = {} end
            local last = self._tillBroadcastTime[fieldId] or 0
            if (now - last) >= 5000 then
                self._tillBroadcastTime[fieldId] = now
                SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
            end
        end
    end
end

--- Hook delegate: called by HookManager when plowing occurs
--- OM oxidation, pH normalisation and the pressure reductions on the changed area
--- (per-day cap), and the residue credit on the residue area (#1211, no cap).
---@param fieldId number The field being plowed
---@param area number Area processed in hectares (e.g. from lastStatsArea)
---@param isAlsoSprayer boolean|nil True if the implement also sprays (combo tools) - skip coverage reset
---@param cropBiomass number|nil Crop biomass factor 0..1 if a standing/dead crop was incorporated (#674)
---@param residueHa number|nil Harvest residue area the pass worked this tick, in ha (#1211)
---@param toolClass string|nil The worked-share class of the tool (#1210)
function SoilFertilitySystem:onPlowing(fieldId, area, isAlsoSprayer, cropBiomass, residueHa, toolClass)
    if not fieldId or fieldId <= 0 then return end

    local field = self:getOrCreateField(fieldId, true)
    if not field then return end

    -- #1210: the worked share of this tool class, before the per-day area cap below (a
    -- plough tool by default; the hooks pass "plough" or "subsoiler").
    do
        local fa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0
        self:_tillShare(field, toolClass or "plough", (area or 0) / fa)
    end

    -- Tillage destroys the spray application context - reset pass % so the next
    -- spraying run is not overlap-suppressed by stale coverage. Combo implements
    -- that spray while tilling would wipe their own coverage every tick, so skip.
    if not isAlsoSprayer then
        self:resetSessionCoverage(fieldId, "plowing")
    end

    -- #1211: the residue the plough worked this tick. Before the day cap: the count
    -- itself is the limit (a worked pixel holds no residue for the next pass).
    local residueChanged = self:_applyResidueCredit(fieldId, field, residueHa)

    local areaHa = area or 0.001
    local fieldAreaHa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0

    -- Per-day area accumulation cap on the changed-area effects (oxidation, pH, the
    -- pressure reductions): one full-field-equivalent per day.
    local today = (g_currentMission and g_currentMission.environment and
                   g_currentMission.environment.currentDay) or 0
    if not self._plowAreaToday then self._plowAreaToday = {} end
    local entry = self._plowAreaToday[fieldId]
    if not entry or entry.day ~= today then
        entry = { day = today, used = 0 }
        self._plowAreaToday[fieldId] = entry
    end
    local clampedArea = math.min(areaHa, math.max(0, fieldAreaHa - entry.used))
    if clampedArea <= 0 then
        if residueChanged then
            -- The pass worked stubble (#738: the field is tilled since the harvest).
            field.tilledSinceHarvest = true
            field.noTillActive       = false
            self:_broadcastTillageUpdate(fieldId, field)
        end
        return
    end
    entry.used = entry.used + clampedArea
    local factor = clampedArea / fieldAreaHa

    local changed = residueChanged

    -- Tilling mixes the soil and ends the crop - void any pending amendment burn.
    if self:clearAmendmentBurn(field, fieldId, "plowing") then changed = true end

    -- #738: this field has now been TILLED since the last harvest, so the next crop sown
    -- into it is conventional, not no-till. Any crop currently growing is destroyed by the
    -- pass, so its no-till credit ends here too.
    field.tilledSinceHarvest = true
    field.noTillActive       = false

    -- Plowing effects 1 & 2: OM oxidation loss and pH normalization (only if plowingBonus enabled)
    if self.settings.plowingBonus then
        -- Deep inversion exposes buried humus to air, oxidising it - plowing COSTS organic
        -- matter rather than adding it (#695, reversed from the old +0.5/pass bonus). The residue
        -- credit (gated separately; #1211: paid once, for the stubble the plough works)
        -- offsets it on the first pass over stubble.
        -- #738: plough oxidation via the shared per-tillage gradient (positional VM
        -- write + floored scalar). Steepest of the gradient - deep inversion burns the
        -- most buried humus, so a residue-poor plough nets slightly negative on OM.
        local omDyn = SoilConstants.OM_DYNAMICS
        if self:_applyTillageOxidation(field, omDyn and omDyn.OXIDATION and omDyn.OXIDATION.PLOW, factor, areaHa) then
            changed = true
        end

        -- [SF-79 C] Plow normalisation targets 7.0 at the existing intensity
        -- (0.1 x clamped accepted hectares / field hectares), ROUTED THROUGH THE
        -- POSITIONAL WRITER like the meadow drift, with the scalar republished from
        -- the derived report. Before this fix the block wrote field.pH directly:
        -- the map never learned, and the next application's report refresh
        -- overwrote the scalar from a map that never saw the plow, so the plow's pH
        -- effect was discarded on the next spray. The magnitude is carried, not
        -- re-derived. Equal bounds are the brief's "plow's equal 7.0 bounds"; the
        -- writer banks a sub-step amount (brief 3.B) rather than losing it.
        local phBefore = field.pH or SoilConstants.FIELD_DEFAULTS.pH
        local phTarget = 7.0
        local phNormalization = 0.1 * factor
        if type(self._phApplyField) == "function" then
            self:_phApplyField(fieldId, PositionalPH.OP_NORMALIZE, phNormalization,
                phTarget, phTarget, 'plow')
            if (field.pH or phBefore) ~= phBefore then changed = true end
        else
            local phAfter = phBefore
            if phBefore < phTarget then
                phAfter = math.min(phBefore + phNormalization, phTarget)
            elseif phBefore > phTarget then
                phAfter = math.max(phBefore - phNormalization, phTarget)
            end
            if phAfter ~= phBefore then
                field.pH = phAfter
                changed = true
            end
        end
    end

    -- Plowing benefit 3: Reset weed pressure (independent of plowingBonus)
    -- This is a destructive mechanical action, so it instantly kills weeds in the processed area.
    -- Since we track average weed pressure, we reduce it proportionally.
    if self.settings.weedPressure and (field.weedPressure or 0) > 0 then
        local weedReduction = field.weedPressure * factor
        field.weedPressure = math.max(0, field.weedPressure - weedReduction)
        -- Only fully reset herbicide days if we did a large chunk, but for simplicity we let it be
        if factor > 0.01 then
            field.herbicideDaysLeft = 0
        end
        changed = true
    end

    -- Plowing benefit 4: Reduce pest pressure (independent of plowingBonus)
    if self.settings.pestPressure and SoilConstants.PLOWING.PEST_PRESSURE_REDUCTION and (field.pestPressure or 0) > 0 then
        local before = field.pestPressure
        local reduction = SoilConstants.PLOWING.PEST_PRESSURE_REDUCTION * factor
        field.pestPressure = math.max(0, before - reduction)
        changed = true
    end

    -- #1210: no flat disease reduction. Ploughing buries the residue-borne inoculum
    -- through the worked share (_tillShare above, src/carry/DiseaseCarry.lua).

    -- Plowing benefit 6: the per-cell pressure reductions on the coarse zone grid, at the
    -- plough position, sized on the area this tick changed (under the day cap above).
    -- #1211: these no longer sit inside the residue block - the residue credit is paid
    -- on the residue area (top of this function), and bare ground still loses its weeds,
    -- pests and disease here.
    local tx, tz = self._lastTillageX, self._lastTillageZ
    if tx and tz then
        local zone = SoilConstants.ZONE
        -- Cell-factor: area processed in THIS tick relative to one cell area (usually 0.01 ha)
        local cellFactor = areaHa / zone.CELL_AREA_HA
        local cellKey = tostring(math.floor(tx / zone.CELL_SIZE) * 10000 + math.floor(tz / zone.CELL_SIZE))
        if not field.zoneData then field.zoneData = {} end
        if not field.zoneData[cellKey] then
            field.zoneData[cellKey] = {
                weedPressure = field.weedPressure, pestPressure = field.pestPressure,
                diseasePressure = field.diseasePressure, compaction = field.compaction
            }
        end
        local cell = field.zoneData[cellKey]
        if self.settings.weedPressure then
            cell.weedPressure = math.max(0, (cell.weedPressure or field.weedPressure or 0) - (field.weedPressure or 0) * cellFactor)
        end
        if self.settings.pestPressure and SoilConstants.PLOWING.PEST_PRESSURE_REDUCTION then
            cell.pestPressure = math.max(0, (cell.pestPressure or field.pestPressure or 0) - SoilConstants.PLOWING.PEST_PRESSURE_REDUCTION * cellFactor)
        end
    end

    -- Plowing benefit 7 (#674): green-manure incorporation - plowing in a STANDING or
    -- dead crop (cover crop, failed/burned crop; not harvest stubble, #1211) returns its biomass to the
    -- soil as a large OM + N boost, far above the stubble residue credit.
    if self.settings.residueIncorporation and cropBiomass and cropBiomass > 0
       and SoilConstants.CROP_INCORPORATION then
        if self:_applyCropIncorporation(fieldId, field, SoilConstants.CROP_INCORPORATION.PLOW,
                                        cropBiomass, factor, areaHa) then
            changed = true
        end
    end

    if changed then self:_broadcastTillageUpdate(fieldId, field) end
end

--- Called when a shallow cultivator passes over a field.
--- Partially reduces weed and pest pressure; burial of disease residue goes through the
--- worked share of its tool class (#1210).
---@param fieldId number
---@param area number Area processed in hectares (e.g. from lastStatsArea)
---@param isAlsoSprayer boolean|nil True if the implement also sprays (combo tools) - skip coverage reset
---@param cropBiomass number|nil Crop biomass factor 0..1 if a standing/dead crop was incorporated (#674)
---@param residueHa number|nil Harvest residue area the pass worked this tick, in ha (#1211)
---@param toolClass string|nil The worked-share class of the tool (#1210)
function SoilFertilitySystem:onCultivation(fieldId, area, isAlsoSprayer, cropBiomass, residueHa, toolClass)
    if not fieldId or fieldId <= 0 then return end
    if not SoilConstants.CULTIVATION then return end

    local field = self:getOrCreateField(fieldId, true)
    if not field then return end

    -- #1210: the worked share of this tool class ("chisel", "disc", "subsoiler"; the
    -- weeder passes "weeder" and a call with no class adds nothing), before the per-day
    -- area cap below.
    do
        local fa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0
        self:_tillShare(field, toolClass, (area or 0) / fa)
    end

    -- Tillage destroys the spray application context - reset pass % (see onPlowing).
    if not isAlsoSprayer then
        self:resetSessionCoverage(fieldId, "cultivation")
    end

    -- #1211: the residue the cultivator worked this tick, before the day cap (see onPlowing).
    local residueChanged = self:_applyResidueCredit(fieldId, field, residueHa)

    local areaHa = area or 0.001
    local fieldAreaHa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0

    -- Per-day area accumulation cap on the changed-area effects (same as onPlowing).
    local today = (g_currentMission and g_currentMission.environment and
                   g_currentMission.environment.currentDay) or 0
    if not self._cultivAreaToday then self._cultivAreaToday = {} end
    local centry = self._cultivAreaToday[fieldId]
    if not centry or centry.day ~= today then
        centry = { day = today, used = 0 }
        self._cultivAreaToday[fieldId] = centry
    end
    local cclampedArea = math.min(areaHa, math.max(0, fieldAreaHa - centry.used))
    if cclampedArea <= 0 then
        if residueChanged then
            -- The pass worked stubble (#738: the field is tilled since the harvest).
            field.tilledSinceHarvest = true
            field.noTillActive       = false
            self:_broadcastTillageUpdate(fieldId, field)
        end
        return
    end
    centry.used = centry.used + cclampedArea
    local factor = cclampedArea / fieldAreaHa

    local changed = residueChanged
    local c = SoilConstants.CULTIVATION

    -- Tilling mixes the soil and ends the crop - void any pending amendment burn.
    if self:clearAmendmentBurn(field, fieldId, "cultivation") then changed = true end

    -- #738: a cultivator pass counts as tillage - the next sown crop is conventional,
    -- and any growing crop's no-till credit ends here.
    field.tilledSinceHarvest = true
    field.noTillActive       = false

    if self.settings.weedPressure and c.WEED_PRESSURE_REDUCTION and (field.weedPressure or 0) > 0 then
        local before = field.weedPressure
        local reduction = c.WEED_PRESSURE_REDUCTION * factor
        field.weedPressure = math.max(0, before - reduction)
        changed = true
    end

    if self.settings.pestPressure and c.PEST_PRESSURE_REDUCTION and (field.pestPressure or 0) > 0 then
        local before = field.pestPressure
        local reduction = c.PEST_PRESSURE_REDUCTION * factor
        field.pestPressure = math.max(0, before - reduction)
        changed = true
    end

    -- #1210: no flat disease reduction (burial through the worked share, as onPlowing).

    -- #738: cultivator oxidation (topsoil mixing aerates humus), on the changed area
    -- under the day cap. Gated by the residueIncorporation setting, as before #1211 (with
    -- the setting off there is no cultivator oxidation).
    if self.settings.residueIncorporation then
        local omDyn = SoilConstants.OM_DYNAMICS
        if self:_applyTillageOxidation(field, omDyn and omDyn.OXIDATION and omDyn.OXIDATION.CULTIVATOR, factor, areaHa) then
            changed = true
        end
    end

    -- The per-cell pressure reductions on the coarse zone grid, at the cultivator
    -- position, sized on the area this tick changed. #1211: outside the residue block,
    -- so bare ground still loses its weeds, pests and disease here.
    local tx, tz = self._lastTillageX, self._lastTillageZ
    if tx and tz then
        local zone = SoilConstants.ZONE
        local cellFactor = areaHa / zone.CELL_AREA_HA
        local cellKey = tostring(math.floor(tx / zone.CELL_SIZE) * 10000 + math.floor(tz / zone.CELL_SIZE))
        if not field.zoneData then field.zoneData = {} end
        if not field.zoneData[cellKey] then
            field.zoneData[cellKey] = {
                weedPressure = field.weedPressure, pestPressure = field.pestPressure,
                diseasePressure = field.diseasePressure, compaction = field.compaction
            }
        end
        local cell = field.zoneData[cellKey]
        if self.settings.weedPressure and c.WEED_PRESSURE_REDUCTION then
            cell.weedPressure = math.max(0, (cell.weedPressure or field.weedPressure or 0) - c.WEED_PRESSURE_REDUCTION * cellFactor)
        end
        if self.settings.pestPressure and c.PEST_PRESSURE_REDUCTION then
            cell.pestPressure = math.max(0, (cell.pestPressure or field.pestPressure or 0) - c.PEST_PRESSURE_REDUCTION * cellFactor)
        end
    end

    -- #674: green-manure incorporation - cultivating in a standing/dead cover crop mixes
    -- its biomass into the topsoil (shallower than plowing, so a smaller boost).
    if self.settings.residueIncorporation and cropBiomass and cropBiomass > 0
       and SoilConstants.CROP_INCORPORATION then
        if self:_applyCropIncorporation(fieldId, field, SoilConstants.CROP_INCORPORATION.CULTIVATOR,
                                        cropBiomass, factor, areaHa) then
            changed = true
        end
    end

    if changed then self:_broadcastTillageUpdate(fieldId, field) end
end

--- Hook delegate (#674): called by HookManager when a mulcher actively chops crop/stubble.
--- Mulching returns surface biomass to the soil as organic matter (no soil inversion, so
--- a smaller boost than tillage). Area is estimated from speed × width by the hook and is
--- bounded to one full-field-equivalent per day by the same per-day cap as plowing.
---@param fieldId number
---@param area number Estimated area processed this tick, in hectares
---@param cropBiomass number Crop/stubble biomass factor 0..1
function SoilFertilitySystem:onMulching(fieldId, area, cropBiomass)
    if not fieldId or fieldId <= 0 then return end
    if not self.settings.residueIncorporation then return end
    if not cropBiomass or cropBiomass <= 0 then return end
    if not SoilConstants.CROP_INCORPORATION then return end

    local field = self:getOrCreateField(fieldId, true)
    if not field then return end

    local areaHa = area or 0.001
    local fieldAreaHa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0

    -- Per-day area cap (same rationale as onPlowing/onCultivation): total mulch effect
    -- cannot exceed one full-field-equivalent per day regardless of pass count.
    local today = (g_currentMission and g_currentMission.environment and
                   g_currentMission.environment.currentDay) or 0
    if not self._mulchAreaToday then self._mulchAreaToday = {} end
    local entry = self._mulchAreaToday[fieldId]
    if not entry or entry.day ~= today then
        entry = { day = today, used = 0 }
        self._mulchAreaToday[fieldId] = entry
    end
    local clampedArea = math.min(areaHa, math.max(0, fieldAreaHa - entry.used))
    if clampedArea <= 0 then return end
    entry.used = entry.used + clampedArea
    local factor = clampedArea / fieldAreaHa

    local changed = self:_applyCropIncorporation(fieldId, field, SoilConstants.CROP_INCORPORATION.MULCHER,
                                                 cropBiomass, factor, clampedArea)

    if changed and g_server and g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent then
            local now = g_currentMission.time or 0
            if not self._tillBroadcastTime then self._tillBroadcastTime = {} end
            local last = self._tillBroadcastTime[fieldId] or 0
            if (now - last) >= 5000 then
                self._tillBroadcastTime[fieldId] = now
                SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
            end
        end
    end
end

--- Called when a ridge tiller / strip-till implement passes over a field.
--- Strip-till tills narrow deep knife-bands (~30% surface coverage), so
--- weed control is partial but pest disruption is deeper than cultivation.
--- No pH normalization (no soil-layer inversion). Light OM oxidation; the residue
--- credit (#1211) only for the residue area a caller counts.
---@param fieldId number
---@param area number Area processed in hectares
---@param residueHa number|nil Harvest residue area the pass worked this tick, in ha (#1211)
---@param toolClass string|nil The worked-share class of the tool (#1210)
function SoilFertilitySystem:onStripTill(fieldId, area, residueHa, toolClass)
    if not fieldId or fieldId <= 0 then return end
    if not SoilConstants.STRIP_TILL then return end

    local field = self:getOrCreateField(fieldId, true)
    if not field then return end

    -- #1210: the strip-till worked share (onStripTill has no caller today).
    do
        local fa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0
        self:_tillShare(field, toolClass or "strip", (area or 0) / fa)
    end

    local areaHa = area or 0.001
    local fieldAreaHa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0
    local factor = areaHa / fieldAreaHa

    local st = SoilConstants.STRIP_TILL
    local changed = false

    -- #738: strip-till is a (reduced) tillage pass. A crop drilled after it takes the
    -- strip-till residue profile, not the no-till daily credit, so mark the field tilled.
    field.tilledSinceHarvest = true
    field.noTillActive       = false

    -- Partial weed suppression (only tilled strips are disrupted)
    if self.settings.weedPressure and (field.weedPressure or 0) > 0 then
        local before = field.weedPressure
        field.weedPressure = math.max(0, before - st.WEED_PRESSURE_REDUCTION * factor)
        changed = true
    end

    -- Deep knife action disrupts soil-dwelling pest larvae (better than cultivator)
    if self.settings.pestPressure and (field.pestPressure or 0) > 0 then
        local before = field.pestPressure
        field.pestPressure = math.max(0, before - st.PEST_PRESSURE_REDUCTION * factor)
        changed = true
    end

    -- #1210: no flat disease reduction (burial through the worked share, as onPlowing).

    -- #1211: the residue credit, for the residue area the caller counted (none uncounted).
    if self:_applyResidueCredit(fieldId, field, residueHa) then changed = true end

    if self.settings.residueIncorporation then
        -- #738: strip-till oxidation (lightest of the tilling types - only narrow knife
        -- bands are disturbed). Gated by the residueIncorporation setting, as before #1211.
        local omDyn = SoilConstants.OM_DYNAMICS
        if self:_applyTillageOxidation(field, omDyn and omDyn.OXIDATION and omDyn.OXIDATION.STRIP_TILL, factor, areaHa) then
            changed = true
        end

        -- Local zoneData update for HUD/PDA visibility
        local tx, tz = self._lastTillageX, self._lastTillageZ
        if tx and tz then
            local zone = SoilConstants.ZONE
            local cellFactor = areaHa / zone.CELL_AREA_HA
            local cellKey = tostring(math.floor(tx / zone.CELL_SIZE) * 10000 + math.floor(tz / zone.CELL_SIZE))
            if not field.zoneData then field.zoneData = {} end
            if not field.zoneData[cellKey] then
                field.zoneData[cellKey] = {
                    weedPressure = field.weedPressure, pestPressure = field.pestPressure,
                    diseasePressure = field.diseasePressure, compaction = field.compaction
                }
            end
            local cell = field.zoneData[cellKey]
            -- Pressure reductions per cell for strip-till
            if self.settings.weedPressure then
                cell.weedPressure = math.max(0, (cell.weedPressure or field.weedPressure or 0) - st.WEED_PRESSURE_REDUCTION * cellFactor)
            end
            if self.settings.pestPressure then
                cell.pestPressure = math.max(0, (cell.pestPressure or field.pestPressure or 0) - st.PEST_PRESSURE_REDUCTION * cellFactor)
            end
            -- REFINED: mirror the tilled strip onto the per-pixel pressure maps
            if self:vmAvailable() then
                local halfCell = zone.CELL_SIZE * 0.5
                if self.settings.weedPressure then
                    self.valueMaps:writeValueAtWorld("weedPressure", tx, tz, cell.weedPressure, halfCell)
                end
                if self.settings.pestPressure then
                    self.valueMaps:writeValueAtWorld("pestPressure", tx, tz, cell.pestPressure, halfCell)
                end
                if self.settings.diseasePressure then
                    self.valueMaps:writeValueAtWorld("diseasePressure", tx, tz, cell.diseasePressure, halfCell)
                end
            end
        end
    end

    if changed and g_server and g_currentMission
       and g_currentMission.missionDynamicInfo
       and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent then
            local now = g_currentMission.time or 0
            if not self._tillBroadcastTime then self._tillBroadcastTime = {} end
            local last = self._tillBroadcastTime[fieldId] or 0
            if (now - last) >= 5000 then
                self._tillBroadcastTime[fieldId] = now
                SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
            end
        end
    end
end

--- Called when herbicide is applied to a field.
--- Reduces weed pressure and activates suppression window.
---@param fieldId number
---@param effectiveness number 0.0-1.0 herbicide effectiveness multiplier
function SoilFertilitySystem:onHerbicideApplied(fieldId, effectiveness)
    self:log("[Herbicide] onHerbicideApplied called: fieldId=%s effectiveness=%s weedPressureSetting=%s",
        tostring(fieldId), tostring(effectiveness), tostring(self.settings.weedPressure))
    if not self.settings.weedPressure then return end
    if not SoilConstants.WEED_PRESSURE then return end

    local field = self:getOrCreateField(fieldId, false)
    if not field then
        self:log("[Herbicide] SKIP: no field data for fieldId=%s", tostring(fieldId))
        return
    end

    -- Throttle: apply pressure reduction at most once per field per in-game day.
    -- The sprayer hook fires every frame (~60x/sec). Without this guard, a single
    -- pass applies the full reduction hundreds of times, instantly zeroing pressure.
    local today = (g_currentMission and g_currentMission.environment and
                   g_currentMission.environment.currentDay) or 0
    if self.herbicideAppliedDay[fieldId] == today then
        self:log("[Herbicide] SKIP: already applied today (day=%s) for fieldId=%s", tostring(today), tostring(fieldId))
        return
    end
    self.herbicideAppliedDay[fieldId] = today

    local wp = SoilConstants.WEED_PRESSURE
    local reduction = wp.HERBICIDE_PRESSURE_REDUCTION * (effectiveness or 1.0)
    local before = field.weedPressure or 0
    field.weedPressure = math.max(0, before - reduction)
    -- Duration is in in-game DAYS (the daily tick decrements it by 1 per game day), so
    -- it must equal the day count directly. Multiplying by daysPerPeriod made protection
    -- last DURATION_DAYS *months* - it never expired, so the HUD "protected" status stuck
    -- forever (#639). See HERBICIDE_DURATION_DAYS comment in Constants.lua.
    field.herbicideDaysLeft = SoilDuration.seasonScaled(wp.HERBICIDE_DURATION_DAYS)

    self:log("[Herbicide] Field %d: weed pressure %.0f -> %.0f, protected for %d days",
        fieldId, before, field.weedPressure, field.herbicideDaysLeft)

    -- MAINTENANCE row 166: no weed map write here either (see onHerbicideAppliedDirect). This
    -- once-per-day path has no caller in the mod; it keeps the same rule so it cannot bring the
    -- whole-polygon paint back if it is ever wired up again.

    -- Broadcast in multiplayer
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent then
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
        end
    end
end

--- Writes a weed state to the game's density map for the given field.
--- When targetState is WEED_STATE_WITHERED, reads the field's current weed state and
--- looks up its herbicide replacement via weedSystem:getHerbicideReplacements() so we
--- transition to the correct withered equivalent rather than hardcoding state 7.
--- When targetState is WEED_STATE_CLEAR (0), unconditionally clears all weeds.
--- Uses FieldUpdateTask - same API as EasyDevControls, server-side only.
---@param fieldId number
---@param targetState number  WEED_STATE_WITHERED or WEED_STATE_CLEAR
function SoilFertilitySystem:applyWeedMapState(fieldId, targetState)
    self:log("[WeedMap] applyWeedMapState called: fieldId=%s targetState=%s isServer=%s",
        tostring(fieldId), tostring(targetState), tostring(g_server ~= nil))

    if not g_server then
        self:log("[WeedMap] SKIP: not server")
        return
    end

    local weedSystem = g_currentMission and g_currentMission.weedSystem
    if not weedSystem then
        self:log("[WeedMap] SKIP: no weedSystem")
        return
    end
    local mapHasWeed = false
    local hwOk, hwResult = pcall(function() return weedSystem:getMapHasWeed() end)
    if hwOk then mapHasWeed = hwResult end
    self:log("[WeedMap] weedSystem:getMapHasWeed() = %s (pcallOk=%s)", tostring(mapHasWeed), tostring(hwOk))
    if not mapHasWeed then
        self:log("[WeedMap] SKIP: map has no weed system")
        return
    end

    -- fieldId is the farmland ID - getFieldById uses field's own internal ID (different).
    -- Search by farmland.id instead, matching the pattern used in the daily update.
    local fsField = nil
    if g_fieldManager and g_fieldManager.fields then
        fsField = g_fieldManager.fields[fieldId]
        if not fsField or not fsField.farmland then
            for _, f in pairs(g_fieldManager.fields) do
                if f and f.farmland and f.farmland.id == fieldId then
                    fsField = f
                    break
                end
            end
        end
    end
    if not fsField then
        self:log("[WeedMap] SKIP: could not find field object for farmlandId=%s (fields count=%s)",
            tostring(fieldId), tostring(g_fieldManager and g_fieldManager.fields and #g_fieldManager.fields or "nil"))
        return
    end
    self:log("[WeedMap] Found field: farmlandId=%s fieldId=%s name=%s",
        tostring(fieldId), tostring(fsField.fieldId or fsField.id or "?"), tostring(fsField.fieldName or "?"))

    local weedState = targetState

    -- For withered transitions: look up the correct target state from the game's
    -- own herbicide replacement table instead of hardcoding state 7.
    if targetState == SoilConstants.WEED_PRESSURE.WEED_STATE_WITHERED then
        local repOk, repData = pcall(function() return weedSystem:getHerbicideReplacements() end)
        self:log("[WeedMap] getHerbicideReplacements: ok=%s hasWeed=%s hasReplacements=%s",
            tostring(repOk),
            tostring(repOk and repData and repData.weed ~= nil),
            tostring(repOk and repData and repData.weed and repData.weed.replacements ~= nil))

        if repOk and repData and repData.weed and repData.weed.replacements then
            local posX, posZ = fsField.posX, fsField.posZ
            local fieldState = FieldState.new()
            fieldState:update(posX, posZ)
            local currentState = fieldState.weedState or 0
            local replacement = repData.weed.replacements[currentState]
            self:log("[WeedMap] Field %d: indicatorPos=(%.1f,%.1f) currentWeedState=%s replacement=%s",
                fieldId, posX or 0, posZ or 0, tostring(currentState), tostring(replacement))
            if replacement and replacement ~= 0 then
                weedState = replacement
                self:log("[WeedMap] Using replacement state %d", weedState)
            else
                -- No live weeds to wither here (state 0, or already withered/dying). Painting the
                -- withered state across the whole field polygon would fabricate "burnt weed"
                -- textures on a clean field - and that fake coverage bakes into the weed density
                -- map, so it reappears on every save/reload even at 0% pressure (#698). Skip:
                -- leave the weed map untouched. There is nothing to brown.
                self:log("[WeedMap] SKIP: no live weeds to wither (state %s) on field %d - not painting",
                    tostring(currentState), fieldId)
                return
            end
        else
            -- Replacement table unavailable: we cannot tell clean ground from weedy, so do NOT
            -- blanket-paint the withered state onto a possibly-clean field (avoids the #698
            -- fake-coverage bug). Better to skip the cosmetic browning than fabricate weeds.
            self:log("[WeedMap] SKIP: herbicide replacement table unavailable - not painting")
            return
        end
    end

    self:log("[WeedMap] Enqueuing FieldUpdateTask: fieldId=%s weedState=%s", tostring(fieldId), tostring(weedState))
    local ok, err = pcall(function()
        local task = FieldUpdateTask.new()
        task:setField(fsField)
        task:setArea(fsField:getDensityMapPolygon())
        task:setWeedState(weedState)
        task:enqueue(true)
    end)
    self:log("[WeedMap] FieldUpdateTask result: ok=%s err=%s", tostring(ok), tostring(err))
end

--- Restore a grass sward over a whole field after a grass-preserving deep tool worked it (#680).
--- Deep grassland sward-lifters (Latapia 5P1H, etc.) are built as Cultivator+isSubsoiler, so the
--- engine destroys the grass on the pass. This re-applies the snapshotted grass fruit + growth
--- state so the player decompacts pasture WITHOUT a reseed. Debounced per field because a
--- whole-field FieldUpdateTask is not free. Server-only (mirrors applyWeedMapState).
---@param farmlandId number
---@param fruitIndex number   Grass/forage fruit type to restore (sampled pre-pass)
---@param growthState number  Growth state to restore it to (sampled pre-pass)
function SoilFertilitySystem:restoreGrassSward(farmlandId, fruitIndex, growthState)
    if not g_server then return end
    if not fruitIndex or fruitIndex <= 0 then return end
    if FieldUpdateTask == nil then return end

    -- Debounce: a whole-field density write is expensive, so collapse the per-tick calls
    -- while the tool works into one restore every GRASS_RESTORE_DEBOUNCE_MS per field.
    local debounceMs = (SoilConstants.COMPACTION and SoilConstants.COMPACTION.GRASS_RESTORE_DEBOUNCE_MS) or 1000
    local nowMs = (g_currentMission and g_currentMission.time) or 0
    self._grassRestoreLast = self._grassRestoreLast or {}
    if (nowMs - (self._grassRestoreLast[farmlandId] or -math.huge)) < debounceMs then return end
    self._grassRestoreLast[farmlandId] = nowMs

    -- Find the field object by farmland id (same search applyWeedMapState uses).
    local fsField = nil
    if g_fieldManager and g_fieldManager.fields then
        fsField = g_fieldManager.fields[farmlandId]
        if not fsField or not fsField.farmland then
            for _, f in pairs(g_fieldManager.fields) do
                if f and f.farmland and f.farmland.id == farmlandId then fsField = f; break end
            end
        end
    end
    if not fsField then return end

    local ok, err = pcall(function()
        local task = FieldUpdateTask.new()
        task:setField(fsField)
        task:setArea(fsField:getDensityMapPolygon())
        task:setFruit(fruitIndex, growthState)
        task:enqueue(true)
    end)
    if ok then
        self:log("[Sward] Restored grass (fruit=%d gs=%d) on field %d after deep grassland pass",
            fruitIndex, growthState, farmlandId)
    else
        self:warning("[Sward] restore failed on field %d: %s", farmlandId, tostring(err))
    end
end

--- Called when insecticide is applied to a field.
---@param fieldId number
---@param effectiveness number 0.0-1.0 insecticide effectiveness multiplier
function SoilFertilitySystem:onInsecticideApplied(fieldId, effectiveness)
    if not self.settings.pestPressure then return end
    if not SoilConstants.PEST_PRESSURE then return end

    local field = self:getOrCreateField(fieldId, false)
    if not field then return end

    -- Throttle: once per field per in-game day (see onHerbicideApplied for rationale)
    local today = (g_currentMission and g_currentMission.environment and
                   g_currentMission.environment.currentDay) or 0
    if self.insecticideAppliedDay[fieldId] == today then return end
    self.insecticideAppliedDay[fieldId] = today

    local pp = SoilConstants.PEST_PRESSURE
    local reduction = pp.INSECTICIDE_PRESSURE_REDUCTION * (effectiveness or 1.0)
    local before = field.pestPressure or 0
    field.pestPressure = math.max(0, before - reduction)
    -- Duration is in in-game DAYS (decremented 1/game-day); see #639 / onHerbicideApplied.
    local protThreshold = SoilConstants.COVERAGE and SoilConstants.COVERAGE.PROTECTION_THRESHOLD or 0.80
    if (field.sessionCoverageFraction or 0) >= protThreshold then
        field.insecticideDaysLeft = SoilDuration.seasonScaled(pp.INSECTICIDE_DURATION_DAYS)
    end

    self:log("[Insecticide] Field %d: pest pressure %.0f -> %.0f, protected for %d days",
        fieldId, before, field.pestPressure, field.insecticideDaysLeft)

    if g_server and g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent then
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
        end
    end
end

--- Called when fungicide is applied to a field.
---@param fieldId number
---@param effectiveness number 0.0-1.0 fungicide effectiveness multiplier
function SoilFertilitySystem:onFungicideApplied(fieldId, effectiveness)
    if not self.settings.diseasePressure then return end
    if not SoilConstants.DISEASE_PRESSURE then return end

    local field = self:getOrCreateField(fieldId, false)
    if not field then return end
    -- #1210: no crop, nothing to protect. A fungicide does not clean the inoculum.
    if not self:_diseaseHostAllowsTreatment(field) then return end

    -- Throttle: once per field per in-game day (see onHerbicideApplied for rationale)
    local today = (g_currentMission and g_currentMission.environment and
                   g_currentMission.environment.currentDay) or 0
    if self.fungicideAppliedDay[fieldId] == today then return end
    self.fungicideAppliedDay[fieldId] = today

    local dp = SoilConstants.DISEASE_PRESSURE
    local cm = SoilConstants.DISEASE_CLIMATE_MOISTURE[self.settings.diseaseMoisture or 2]
        or SoilConstants.DISEASE_CLIMATE_MOISTURE[2]

    local reduction = dp.FUNGICIDE_PRESSURE_REDUCTION * (effectiveness or 1.0)
    local before = field.diseasePressure or 0
    field.diseasePressure = math.max(0, before - reduction)
    -- Duration is in in-game DAYS (decremented 1/game-day); see #639 / onHerbicideApplied.
    -- cm.fungicideMult still scales it (shorter in wet climates).
    local protThreshold = SoilConstants.COVERAGE and SoilConstants.COVERAGE.PROTECTION_THRESHOLD or 0.80
    if (field.sessionCoverageFraction or 0) >= protThreshold then
        field.fungicideDaysLeft = math.floor(SoilDuration.seasonScaled(dp.FUNGICIDE_DURATION_DAYS) * cm.fungicideMult)
    end

    self:log("[Fungicide] Field %d: disease pressure %.0f -> %.0f, protected for %d days",
        fieldId, before, field.diseasePressure, field.fungicideDaysLeft)

    -- A generic fungicide pass clears the named infection once pressure drops low.
    if (field.diseasePressure or 0) < (SoilConstants.DISEASE_PRESSURE.LOW or 20) * 0.5 then
        field.activeDisease = nil
        field.activeDiseaseSeverity = 1.0
    end

    if g_server and g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent then
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
        end
    end
end

-- ============================================================================
-- NAMED DISEASE & CHEMICAL LAYER (DiseaseSystem.lua-driven)
-- ============================================================================

--- Current in-game day (0 when the environment is not ready).
---@return number
function SoilFertilitySystem:_currentDay()
    return (g_currentMission and g_currentMission.environment
            and g_currentMission.environment.currentDay) or 0
end

local function knownDailyMonotonicDay(day)
    if type(day) == "number" and day >= 1 and day <= 2147483647 and day % 1 == 0 then return day end
end

local function readLegacyDailyNpkFence(value)
    if value == -1 then return -1 end
    return knownDailyMonotonicDay(value)
end

local function readDailyFieldCheckpoint(value)
    if value == nil then return nil end
    if type(value) == "string" and #value <= 40 then
        local first, last, field = value:match("^f1:(%-?%d+):(%-?%d+):(%d+)$")
        first, last, field = tonumber(first), tonumber(last), tonumber(field)
        if readLegacyDailyNpkFence(first) and readLegacyDailyNpkFence(last)
            and last >= first and knownDailyMonotonicDay(field) then
            return { firstDay = first, lastDay = last, fieldId = field }
        end
    end
    -- A present but unreadable record cannot prove any interval is safe to retry.
    return { firstDay = -1, lastDay = -1, fieldId = 0 }
end

local function writeDailyFieldCheckpoint(checkpoint)
    if checkpoint ~= nil then
        return string.format("f1:%d:%d:%d", checkpoint.firstDay, checkpoint.lastDay, checkpoint.fieldId)
    end
end

local function overlapsDailyFieldCheckpoint(checkpoint, firstDay)
    return checkpoint ~= nil and (firstDay == nil or firstDay < 1
        or checkpoint.lastDay == -1 or firstDay <= checkpoint.lastDay)
end

--- Monotonic day counter for ARITHMETIC (elapsed-day math). Unlike currentDay,
--- which wraps within a season and is only safe for change-detection,
--- currentMonotonicDay increases forever, so (now - last) is the true number of
--- days that passed - the value a skipped-day catch-up needs. Falls back to
--- currentDay when the field is unavailable.
function SoilFertilitySystem:_currentMonotonicDay()
    local env = g_currentMission and g_currentMission.environment
    if env then
        return env.currentMonotonicDay or env.currentDay or 0
    end
    return 0
end

--- Current season index (1=Spring 2=Summer 3=Fall 4=Winter), or nil if unavailable.
--- The shipped FS25 engine returns currentSeason 1-4 (spring=1); this is the same value
--- SeasonalCropStress reads and normalizes DOWN to its 0-based tables (WeatherIntegration
--- subtracts 1 when in [1,4]). CLIMATE_PRECIP is likewise 1-indexed, so the raw value
--- indexes it directly - NO offset (verified against SCS + SF's own shipped season use;
--- this is the #740 build-gate "season-index catch", discharged). The 0-based fallback
--- below only guards a hypothetical build that returns spring=0, so the climate can never
--- land a season off or nil-index the table.
---@return number|nil
function SoilFertilitySystem:_currentSeason()
    local raw = g_currentMission and g_currentMission.environment
                and g_currentMission.environment.currentSeason
    if raw == nil then return nil end
    if raw >= 1 and raw <= 4 then return raw end   -- shipped engine: 1-indexed (spring=1)
    if raw == 0 then return 1 end                  -- fallback: a 0-based build's spring
    return nil
end

--- #740: the rain scale SF's soil math should use. Real weather is ALWAYS primary. On a
--- short month the compressed calendar oversamples the sky as dry, which starves the
--- rain-driven modifiers (leaching, disease wet/dry, pest); the fill supplies the rain the
--- calendar skipped, at the season's climate, ONLY as the month shortens, and never on a
--- real rain day. weatherSource: 1 = opt-out (pure real weather, no fill); 2/3/4 = the
--- climate bias (Arid/Normal/Wet) the fill uses. Sets self._rainWasFilled so applyRainEffects
--- can apply the per-day precedence (a filled day is SF-supplied precipitation, so SCS's
--- rain-reflecting moisture is not double-counted). Deterministic per day => MP-consistent.
---@return number rainScale  (>= 0; > RAIN.MIN_RAIN_THRESHOLD counts as raining)
function SoilFertilitySystem:getEffectiveRainScale()
    -- Real weather (RealisticWeather-shaped when present) is primary and unchanged.
    local env = g_currentMission and g_currentMission.environment
    local real = 0
    if env and env.weather and env.weather.getRainFallScale then
        real = env.weather:getRainFallScale() or 0
    end

    local src = (self.settings and self.settings.weatherSource) or 1
    if src == 1 then
        -- Opt-out: pure real weather, no month-length fill at any calendar length.
        self._rainWasFilled = false
        return real
    end

    if real > SoilConstants.RAIN.MIN_RAIN_THRESHOLD then
        -- Real rain day: primary, never overridden. The fill only tops up dry days.
        self._rainWasFilled = false
        return real
    end

    -- Dry real day: engage the fill only as the month shortens.
    local dpm = (env and env.daysPerPeriod) or 1
    local w = self:_fillWeight(dpm)
    if w <= 0 then
        -- At/above the sampling reference the fill is off => byte-identical to real (0).
        self._rainWasFilled = false
        return 0
    end

    -- w gates ENGAGEMENT frequency (how often a dry day is filled toward the season
    -- shortfall), never intensity: a filled-wet day returns the FULL season intensity.
    local filled = self:_syntheticRainScale(src, w)
    self._rainWasFilled = (filled > SoilConstants.RAIN.MIN_RAIN_THRESHOLD)
    return filled
end

--- #740 month-length engagement weight for the short-month fill. 0 at/above the sampling
--- reference (weather samples adequately), rising to 1 as the month shortens.
--- w = clamp((REF - dpm) / (REF - 1), 0, 1) ^ EXP. See SoilConstants.SHORT_MONTH_FILL.
---@param daysPerMonth number  the calendar's days-per-period (days per in-game month)
---@return number w  engagement weight in [0, 1]
function SoilFertilitySystem:_fillWeight(daysPerMonth)
    local fill = SoilConstants.SHORT_MONTH_FILL
    local ref = (fill and fill.SAMPLING_REFERENCE) or 15
    local exp = (fill and fill.ENGAGEMENT_EXPONENT) or 2.5
    if not daysPerMonth or daysPerMonth >= ref then return 0 end
    local t = (ref - daysPerMonth) / (ref - 1)
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    return t ^ exp
end

--- Synthetic per-day fill rain for a climate bias (#740). A seeded per-day roll against the
--- season's rain-day fraction (scaled by the engagement weight w) decides wet vs dry; a wet
--- day returns the climate's intensity, a dry day returns 0. Scaling the probability by w
--- makes the filled wet-day fraction track the season climate (shortfall-targeting: real is
--- ~0 on short months, so w*P approaches the season target as the month shrinks, and stays
--- small on longer months where w is small, so no over-fill). The roll is a fract(sin(day))
--- hash (NOT an affine LCG - see the per-field hash pitfall), keyed on the monotonic day so
--- the whole map shares a day's weather and it is stable across a save/reload on the same day.
---@param src number  climate bias (2=Arid, 3=Normal, 4=Wet)
---@param w number     engagement weight in [0, 1] (nil => 1, the full climate)
---@return number rainScale
function SoilFertilitySystem:_syntheticRainScale(src, w)
    local preset = SoilConstants.CLIMATE_PRECIP and SoilConstants.CLIMATE_PRECIP[src]
    if not preset then return 0 end
    local season = self:_currentSeason() or 2   -- default to summer if the env is unavailable
    local baseProb = (preset.PROB and preset.PROB[season]) or 0
    if baseProb <= 0 then return 0 end
    local prob = baseProb * (w or 1)
    if prob <= 0 then return 0 end
    local env = g_currentMission and g_currentMission.environment
    local day = (env and (env.currentMonotonicDay or env.currentDay)) or 0
    local s    = math.sin(day * 12.9898 + 78.233) * 43758.5453
    local roll = s - math.floor(s)   -- fractional part in [0, 1)
    if roll < prob then
        return preset.INTENSITY or 0.6   -- filled-wet day: full climate intensity
    end
    return 0   -- dry day
end

--- Locate the g_fieldManager field object for a farmland id (shared search pattern).
---@param fieldId number farmland id
---@return table|nil fsField
function SoilFertilitySystem:_findFieldObject(fieldId)
    if not (g_fieldManager and g_fieldManager.fields) then return nil end
    local fsField = g_fieldManager.fields[fieldId]
    if fsField and fsField.farmland and fsField.farmland.id == fieldId then return fsField end
    for _, f in pairs(g_fieldManager.fields) do
        if f and f.farmland and f.farmland.id == fieldId then return f end
    end
    return fsField
end

--- Best-effort live growth-stage fraction (0..1) for a field, or nil when unknown.
--- Uses an FS25 FieldState probe - wrapped so any API hiccup degrades to "unknown".
---@param fieldId number
---@return number|nil
function SoilFertilitySystem:_getFieldGrowthFraction(fieldId)
    local fsField = self:_findFieldObject(fieldId)
    if not (fsField and fsField.posX and fsField.posZ and FieldState) then return nil end
    local frac = nil
    pcall(function()
        if not self._fieldStateCache then self._fieldStateCache = {} end
        local fs = self._fieldStateCache[fieldId]
        if not fs then
            local ok, newFs = pcall(FieldState.new)
            fs = (ok and newFs) or false
            self._fieldStateCache[fieldId] = fs
        end
        if fs then
            fs:update(fsField.posX, fsField.posZ)
            if fs.isValid and fs.fruitTypeIndex and fs.fruitTypeIndex ~= FruitType.UNKNOWN then
                local fruitDesc = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fs.fruitTypeIndex)
                local numStates = fruitDesc and fruitDesc.numGrowthStates
                if numStates and fs.growthState then
                    frac = SoilDiseaseSystem.growthFraction(fs.growthState, numStates)
                end
            end
        end
    end)
    return frac
end

--- Resolve whether the field is currently "wet" (recent/active rain) and "cool".
---@param season number|nil
---@return boolean isWet, boolean isCool
function SoilFertilitySystem:_diseaseClimateNow(season)
    -- #740: real in-game rain, topped up by the short-month climate fill on dry days.
    local rs = self:getEffectiveRainScale()
    local isWet = rs > SoilConstants.RAIN.MIN_RAIN_THRESHOLD
    -- Cool proxy from season (summer = warm; spring/fall/winter = cool). Avoids depending
    -- on an unverified temperature API while still steering disease selection sensibly.
    local isCool = season ~= 2
    return isWet, isCool
end

--- Select / refresh / clear the named active disease over the scalar pressure.
---@param fieldId number
---@param field table
---@param season number|nil
---@param isRaining boolean
---@param currentDay number
function SoilFertilitySystem:_updateActiveDisease(fieldId, field, season, isRaining, currentDay)
    if not SoilDiseaseSystem then return end
    local onset = (SoilConstants.DISEASE_PRESSURE.LOW or 20) * 0.5
    local pressure = field.diseasePressure or 0

    if pressure < onset * 0.5 then
        -- Infection has effectively cleared - drop the name.
        -- CD-10: if what cleared was a HYBRID, arm the re-onset cooldown so the field cannot
        -- immediately breed another from the same still-burned modes.
        if HybridStrains.isHybrid(field.activeDisease) then
            local daysPerMonth = (g_currentMission and g_currentMission.environment
                                  and g_currentMission.environment.daysPerPeriod) or 1
            HybridStrains.beginCooldown(field, currentDay, daysPerMonth)
        end
        field.activeDisease = nil
        field.activeDiseaseSeverity = 1.0
        return
    end

    if not field.activeDisease and pressure >= onset then
        -- CD-10 PRE-PASS, ahead of the normal roll and short-circuiting it on a hit.
        -- Runs AFTER this day's resistance decay (both live in _processOneDailyField, decay
        -- first), so a mode that decayed below threshold today reads as ineligible today.
        -- A hybrid is never reachable through selectDisease's weighted roll -- it is not in
        -- DISEASE_REGISTRY or any per-crop candidate list -- so this is its only door.
        do
            local hybridId = HybridStrains.selectOnset(field, currentDay)
            if hybridId then
                field.activeDisease = hybridId
                field.activeDiseaseSeverity = SoilDiseaseSystem.yieldSeverity(hybridId)
                field.diseaseDiscovered = false  -- as unknown as any fresh infection until scouted
                return
            end
        end

        -- #1210 rule 6: a record that infects the host names the onset.
        if field.hostLive == true then
            local carried = self:_diseaseCarryName(field, field.hostCrop)
            if carried then
                field.activeDisease = carried
                field.activeDiseaseSeverity = SoilDiseaseSystem.yieldSeverity(carried)
                field.diseaseDiscovered = false
                return
            end
        end

        local _, isCool = self:_diseaseClimateNow(season)
        local seed = fieldId * 1000 + (currentDay or 0)
        -- The crop in the ground, not last year's harvest. getFieldInfo uses the same fallback
        -- when it detects no live crop. #1210: the host from the ground read comes first
        -- (sownCrop is nil on every map-planted field of a new career).
        local hostCrop = field.hostLive == true and field.hostCrop or nil
        local picked = SoilDiseaseSystem.selectDisease(hostCrop or field.sownCrop or field.lastCrop, season, isRaining, isCool, seed)
        if picked then
            field.activeDisease = picked
            field.activeDiseaseSeverity = SoilDiseaseSystem.yieldSeverity(picked)
            field.diseaseDiscovered = false  -- a fresh infection is unknown until scouted
        end
    elseif field.activeDisease and (field.activeDiseaseSeverity == nil) then
        field.activeDiseaseSeverity = SoilDiseaseSystem.yieldSeverity(field.activeDisease)
    end
end

--- Scouting report for a field: named disease, severity tier, recommended chemicals.
--- Pure read - safe for UI / console / HUD callers.
---@param fieldId number
---@return table|nil report
function SoilFertilitySystem:getScoutReport(fieldId)
    local field = self.fieldData and self.fieldData[fieldId]
    if not field then return nil end
    if not self.settings.diseasePressure then
        return { fieldId = fieldId, enabled = false }
    end

    -- Discovery gate: a NAMED active infection stays UNKNOWN in the report until the
    -- field has been deliberately scouted (scoutField) or revealed by a future dog /
    -- ProStaff report. This is the single source of truth for the whole disease-intel
    -- economy - every consumer (scout menu, console, FarmTablet) inherits the gate from
    -- here. Pure read: it NEVER sets discovered itself, so merely viewing can't reveal.
    -- A field with no named infection is not gated (nothing to discover).
    if field.activeDisease and not field.diseaseDiscovered then
        return {
            fieldId = fieldId,
            enabled = true,
            discovered = false,
            inoculumLine = self:diseaseCarryLine(field),   -- #1210
            crop = (field.hostLive == true and field.hostCrop) or field.sownCrop or field.lastCrop,  -- the same crop as the disease pick (#1210: the host first)
            fungicideActive = (field.fungicideDaysLeft or 0) > 0,
            fungicideDaysLeft = field.fungicideDaysLeft or 0,
        }
    end

    local dp = SoilConstants.DISEASE_PRESSURE
    local pressure = field.diseasePressure or 0
    local tier
    if     pressure < dp.LOW    then tier = "none"
    elseif pressure < dp.MEDIUM then tier = "mild"
    elseif pressure < dp.HIGH   then tier = "moderate"
    else                             tier = "severe"
    end

    local report = {
        fieldId = fieldId,
        enabled = true,
        discovered = true,
        pressure = pressure,
        tier = tier,
        fungicideActive = (field.fungicideDaysLeft or 0) > 0,
        fungicideDaysLeft = field.fungicideDaysLeft or 0,
        diseaseId = field.activeDisease,
        crop = (field.hostLive == true and field.hostCrop) or field.sownCrop or field.lastCrop,  -- the same crop as the disease pick (#1210: the host first)
        inoculumLine = self:diseaseCarryLine(field),   -- #1210: nil when no record waits
    }

    if field.activeDisease then
        local def = SoilDiseaseSystem.diseaseDef(field.activeDisease)
        if def then
            report.diseaseCategory = def.cat
            report.diseaseSci = def.sci
            report.recommend = SoilDiseaseSystem.recommend(field.activeDisease)
        end
    end
    return report
end

--- [RSF-F231] The farm acting from THIS machine: the local player's record, as the
--- kneel reads it (SF-22: the player record, never getFarmId() and never a farm-1
--- fallback). A dedicated server has no local player, so its console has no farm
--- and every local scout door refuses there; the brief rejects an admin override
--- for what is ordinary land standing.
---@return number|nil
function SoilFertilitySystem.localScoutFarmId()
    local player = g_localPlayer
    if type(player) ~= "table" then return nil end
    return player.farmId
end

--- [RSF-F231] The one standing test every scout door runs: the walked-cell rule
--- (SpatialScouting.isFieldScoutAuthorized) against the farmland owner at the field,
--- contracting included. With SpatialScouting absent it fails closed.
---@param actingFarmId any
---@param fieldId any
---@return boolean
function SoilFertilitySystem.isScoutAuthorized(actingFarmId, fieldId)
    if SpatialScouting == nil or type(SpatialScouting.isFieldScoutAuthorized) ~= "function" then
        return false
    end
    return SpatialScouting.isFieldScoutAuthorized(actingFarmId, fieldId) == true
end

--- The second return of scoutField when the acting farm has no standing.
SoilFertilitySystem.SCOUT_REFUSED = "NO_STANDING"

--- [MAINTENANCE row 116] The standing every treatment door runs: the acting farm must
--- own the field's farmland or be contracting its owner, the engine's own land rule
--- (AccessHandler.canFarmAccessLand, farms/AccessHandler.lua:51-63: the owner, else
--- Farm:getIsContractingFor, which canFarmAccessOtherId :35-49 asks). Unowned land
--- (owner 0, economy/FarmlandManager.lua:275) is nobody's to treat, and a farm the
--- engine does not name (nil or 0) is refused. Fails closed on a missing manager.
---@param actingFarmId any
---@param fieldId any
---@return boolean
function SoilFertilitySystem.isTreatAuthorized(actingFarmId, fieldId)
    if type(actingFarmId) ~= "number" or actingFarmId <= 0 then return false end
    if type(fieldId) ~= "number" then return false end
    local fm = g_farmlandManager
    if fm == nil or type(fm.getFarmlandOwner) ~= "function" then return false end
    local ok, owner = pcall(fm.getFarmlandOwner, fm, fieldId)
    if not ok or type(owner) ~= "number" or owner <= 0 then return false end
    if owner == actingFarmId then return true end
    local handler = g_currentMission and g_currentMission.accessHandler
    if handler == nil or type(handler.canFarmAccessOtherId) ~= "function" then return false end
    local ok2, allowed = pcall(handler.canFarmAccessOtherId, handler, actingFarmId, owner)
    return ok2 and allowed == true
end

--- Deliberately scout a field: reveal its disease so getScoutReport returns the full
--- truth from here on. The free bottom rung of the disease-intel economy - the player
--- scouts each field one at a time (or buys a ProStaff report / gets a dog ping) to learn
--- what is on it. A fresh infection re-hides (onset resets diseaseDiscovered), so a new
--- outbreak must be re-scouted. Server-authoritative in MP: a client marks it locally
--- (optimistic - discovery is monotonic) and asks the server to make it authoritative and
--- sync it farm-wide via the field-update broadcast.
---
--- CD-11 also records the durable `fieldEverScouted` bit here. This is the only place
--- that SETS it; the one path that clears it is the one-time F66 resistance relief in
--- _finalizeLoadedField (RSF-F237), which zeroes a field's scores and drops the bit with
--- them so the readout says UNKNOWN rather than WORKING until the next scout. It is the
--- gate the resistance readout reads (ResistanceBands.isFieldRevealed) and it outlives the
--- per-outbreak diseaseDiscovered reset, so a farmer's resistance history stays visible
--- through a new infection. It is written by the server alone: a client may reveal the
--- disease optimistically but never sets the durable bit, which reaches it on the next
--- field delivery. A client whose field is already revealed but still lacks the bit (an
--- optimistic mark that never round-tripped) re-asks the server, which performs the
--- durable write and one field update.
---
--- [RSF-F231] THE STANDING TEST SITS HERE, on the writer, because this is where the
--- durable fact and the discovery flip are set: every door (the network event, the
--- hotkey, the console, the dialog) supplies the farm it is acting for, and a
--- caller that reaches the writer another way cannot bypass the rule. The acting
--- farm must own the farmland or be contracting its owner (the walked-cell rule).
--- A refusal writes NOTHING, flips nothing, sends nothing and broadcasts nothing,
--- and returns NO report at all (nil plus SCOUT_REFUSED): the current report would be
--- the full truth once the owner has scouted, so a refused door must not read it
--- back (review of #998). On a client the same test runs against the synced farmland
--- owner before the optimistic flip and the event; the server tests again from the
--- sender's own player record.
---@param fieldId number
---@param actingFarmId number|nil  the farm this scout is made for; nil refuses
---@return table|nil report  the now-revealed scout report; nil on a refusal
---@return string|nil refused  SoilFertilitySystem.SCOUT_REFUSED when the farm has no standing
function SoilFertilitySystem:scoutField(fieldId, actingFarmId)
    local field = self.fieldData and self.fieldData[fieldId]
    if not field then return self:getScoutReport(fieldId) end
    if not SoilFertilitySystem.isScoutAuthorized(actingFarmId, fieldId) then
        return nil, SoilFertilitySystem.SCOUT_REFUSED
    end

    local changed = false
    if not field.diseaseDiscovered then
        field.diseaseDiscovered = true
        changed = true
    end
    if g_server ~= nil and field.fieldEverScouted ~= true then
        field.fieldEverScouted = true
        changed = true
    end

    if g_currentMission and g_currentMission.missionDynamicInfo
       and g_currentMission.missionDynamicInfo.isMultiplayer then
        if not g_server then
            if SoilScoutFieldEvent and (changed or field.fieldEverScouted ~= true) then
                g_client:getServerConnection():sendEvent(SoilScoutFieldEvent.new(fieldId))
            end
        elseif changed and SoilFieldUpdateEvent then
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
        end
    end
    return self:getScoutReport(fieldId)
end

--- Apply a named fungicide to a field via the menu/console path (no physical fill type).
--- Computes control from the effectiveness matrix × timing × disease stage × weather ×
--- difficulty, reduces pressure, grants protection, and charges the field area cost.
---@param fieldId number
---@param chemId string  catalog id (e.g. "AZOXYSTROBIN")
---@param opts table|nil { charge=true, farmId=number }
---@return boolean ok, string messageKey, table detail
function SoilFertilitySystem:applyNamedFungicide(fieldId, chemId, opts)
    opts = opts or {}
    if not self.settings.diseasePressure then
        return false, "sf_scout_disabled", {}
    end
    local chem = SoilDiseaseSystem and SoilDiseaseSystem.chemical(chemId)
    if not chem then
        return false, "sf_treat_bad_chem", {}
    end

    local field = self:getOrCreateField(fieldId, false)
    if not field then
        return false, "sf_treat_no_field", {}
    end

    -- STANDING (MAINTENANCE row 116). Every door supplies the farm it acts for in
    -- opts.farmId: the network event from the sender's player record, the console and
    -- the dialog from the local player. That farm must own the field's farmland or be
    -- contracting its owner; a door with no farm (a dedicated server's console) is
    -- refused. On a pure client the same test runs against the synced owner before the
    -- request is sent; the server tests again from the sender's own record. A refusal
    -- writes nothing, charges nobody and broadcasts nothing.
    --
    -- A caller that pays nothing (opts.charge == false) is not a player's door: it is
    -- another mod's server-side treatment on land that mod admitted by its own rule
    -- (NPCFavor's NPC treatment, NPCTreatment.lua:201, on land with no owner; ProStaff's
    -- disease flush, ProStaffDiseaseFlush.lua:393, on the farm's own fields). Those keep
    -- their behaviour. No client reaches this exemption: the event builds its own opts
    -- with charge = true and the wire carries no opts, and a pure client's call is only
    -- a request the server re-tests with charge = true.
    if opts.charge ~= false and not SoilFertilitySystem.isTreatAuthorized(opts.farmId, fieldId) then
        return false, "sf_treat_no_standing", {}
    end

    -- Clients ask the server to perform the authoritative application (MP).
    if g_currentMission and g_currentMission.missionDynamicInfo
       and g_currentMission.missionDynamicInfo.isMultiplayer and not g_server then
        if SoilTreatFieldEvent then
            g_client:getServerConnection():sendEvent(SoilTreatFieldEvent.new(fieldId, chemId))
            return true, "sf_treat_sent", {}
        end
    end

    -- #1210: no crop on the field: refused before any change or charge. A fungicide
    -- protects a crop; it does not reduce the inoculum on residue or in the soil.
    if not self:_diseaseHostAllowsTreatment(field) then
        return false, "sf_treat_no_host", {}
    end

    -- The menu application is authoritative here, after permission and host checks.
    self:_reportOrganicInput(fieldId, chemId)

    local diseaseId = field.activeDisease
    local pressure = field.diseasePressure or 0
    local isWet = select(1, self:_diseaseClimateNow(nil))
    local growthFrac = self:_getFieldGrowthFraction(fieldId)

    -- With no named infection yet, treat as a preventative against the most likely threat.
    local effDiseaseId = diseaseId
    if not effDiseaseId then
        local season = self:_currentSeason()
        local _, isCool = self:_diseaseClimateNow(season)
        effDiseaseId = SoilDiseaseSystem.selectDisease((field.hostLive == true and field.hostCrop) or field.sownCrop or field.lastCrop, season, isWet, isCool,
            fieldId * 1000 + (self:_currentDay() or 0))
    end

    local control, breakdown = SoilDiseaseSystem.computeControl(chemId, effDiseaseId, {
        pressure = pressure,
        growthFrac = growthFrac,
        isRaining = isWet,
        diseaseDifficulty = self.settings.diseaseDifficulty or 2,
    })

    local t = SoilConstants.DISEASE_TREATMENT
    local before = pressure
    local reduction = control * t.MAX_PRESSURE_REDUCTION
    field.diseasePressure = math.max(0, before - reduction)

    -- Protection scales with climate (shorter in wet climates) and the control achieved.
    local cm = SoilConstants.DISEASE_CLIMATE_MOISTURE[self.settings.diseaseMoisture or 2]
        or SoilConstants.DISEASE_CLIMATE_MOISTURE[2]
    -- #1261: a pass the catalog says does nothing against a KNOWN disease (control 0) grants
    -- no window. The 0.25 floor is for a weak product, not a useless one. A disease id the
    -- catalog does not know is no verdict, so it keeps the old floor.
    local protDays = 0
    if control > 0 or SoilDiseaseSystem.diseaseDef(effDiseaseId) == nil then
        protDays = math.floor((chem.prot or 10) * (cm.fungicideMult or 1.0) * math.max(0.25, control) + 0.5)
    end
    field.fungicideDaysLeft = math.max(field.fungicideDaysLeft or 0, protDays)
    field.lastFungicide = chemId
    self.fungicideAppliedDay[fieldId] = self:_currentDay() or 0

    -- Clear the named infection once knocked down.
    if field.diseasePressure < (SoilConstants.DISEASE_PRESSURE.LOW or 20) * 0.5 then
        field.activeDisease = nil
        field.activeDiseaseSeverity = 1.0
    end

    -- Charge cost (server authoritative). area × $/ha, gated by fertilizerCosts.
    -- [SF-27] B4 attribution: an NPC-attributed treatment never moves the player's
    -- money. Fail-closed: UNKNOWN attribution (designated or uncertain) skips the
    -- charge entirely. The explicit opts.charge=false path is the NPC-treatment
    -- build's own; this predicate is the safety net for the player-facing path.
    local cost = 0
    local npcAttributed = NpcSoilBridge and NpcSoilBridge:isNPCAttributed(fieldId) == true
    if opts.charge ~= false and not npcAttributed and self.settings.fertilizerCosts and g_server then
        local area = field.fieldArea or 1.0
        cost = (chem.costPerHa or 0) * area
        if cost > 0 then
            -- THE ACTING FARM PAYS, and only it (row 116): the standing test above
            -- admitted opts.farmId, so there is no fallback to the host's farm or to
            -- farm 1 here; a treatment with no farm was refused before any write.
            local farmId = opts.farmId
            if g_currentMission and g_currentMission.addMoney and farmId and farmId > 0 then
                pcall(function()
                    g_currentMission:addMoney(-cost, farmId, MoneyType.PURCHASE_FERTILIZER, true, true)
                end)
            end
        end
    end

    self:log("[NamedFungicide] Field %d: %s vs %s control=%.0f%% pressure %.0f->%.0f prot=%dd cost=%.0f",
        fieldId, chemId, tostring(effDiseaseId or "none"), control * 100, before, field.diseasePressure, protDays, cost)

    if g_server and g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent then
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
        end
    end

    return true, "sf_treat_done", {
        control = control,
        reduction = reduction,
        protDays = protDays,
        cost = cost,
        disease = effDiseaseId,
        breakdown = breakdown,
    }
end

--- DEBUG/TEST: force a field's disease pressure (and optionally a specific named
--- disease) so the scout + treat loop can be exercised without waiting for the
--- weather-driven build-up. Server/SP authoritative; broadcasts the result in MP.
---@param fieldId number
---@param pressure number 0-100
---@param diseaseId string|nil  explicit DISEASE_DEFS id, else auto-selected by crop+weather
---@return boolean ok, table info
function SoilFertilitySystem:debugSetDisease(fieldId, pressure, diseaseId)
    local field = self:getOrCreateField(fieldId, false)
    if not field then return false, {} end

    field.diseasePressure = math.max(0, math.min(100, pressure or 0))
    field.fungicideDaysLeft = 0  -- lift any existing protection so the infection can show

    local onset = (SoilConstants.DISEASE_PRESSURE.LOW or 20) * 0.5
    if field.diseasePressure < onset then
        field.activeDisease = nil
        field.activeDiseaseSeverity = 1.0
    elseif diseaseId and SoilConstants.DISEASE_DEFS[diseaseId] then
        field.activeDisease = diseaseId
        field.activeDiseaseSeverity = SoilDiseaseSystem.yieldSeverity(diseaseId)
    else
        local season = self:_currentSeason()
        local isWet, isCool = self:_diseaseClimateNow(season)
        local picked = SoilDiseaseSystem.selectDisease(field.sownCrop or field.lastCrop, season, isWet, isCool,
            fieldId * 1000 + (self:_currentDay() or 0))
        field.activeDisease = picked
        field.activeDiseaseSeverity = picked and SoilDiseaseSystem.yieldSeverity(picked) or 1.0
    end
    -- Forced test disease starts unknown on purpose: SoilSetDisease leaves it GATED so the
    -- discovery gate is testable (the Soil Monitor shows "?"), then SoilScout reveals it.
    field.diseaseDiscovered = false

    if g_server and g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent then
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
        end
    end

    self:log("[DebugDisease] Field %d: pressure=%.0f disease=%s",
        fieldId, field.diseasePressure, tostring(field.activeDisease or "none"))
    return true, { pressure = field.diseasePressure, disease = field.activeDisease, crop = field.sownCrop or field.lastCrop }
end

-- Hook delegate: called by HookManager on environment update
function SoilFertilitySystem:onEnvironmentUpdate(env, dt)
    -- Daily soil updates
    local currentDay = env.currentDay or 0
    if currentDay ~= self.lastUpdateDay then
        self.lastUpdateDay = currentDay
        -- Skipped-day catch-up: currentDay only proves a NEW day, not how many
        -- passed (it wraps within a season), so a sleep or time-skip across
        -- several days used to collapse into a single daily pass and silently
        -- drop the missing days' soil changes. The monotonic day gives the true
        -- gap. Clamped so a huge jump (or a pre-tracking save whose monotonic day
        -- has not been observed yet) can never stall the frame; the first
        -- observation is always treated as one day.
        local monoDay = self:_currentMonotonicDay()
        local elapsed = 1
        if self.lastUpdateMonotonicDay > 0 and monoDay > self.lastUpdateMonotonicDay then
            elapsed = monoDay - self.lastUpdateMonotonicDay
            local maxCatchup = (SoilConstants.TIMING and SoilConstants.TIMING.MAX_DAILY_CATCHUP) or 10
            if elapsed > maxCatchup then elapsed = maxCatchup end
        end
        self.lastUpdateMonotonicDay = monoDay
        if self.frozenGround ~= nil then self.frozenGround:closeDay() end  -- #1177
        -- An open rain window belongs to the day that ends: apply it first.
        if (self._rainLeachAccumMs or 0) > 0 then self:_flushRainLeach() end
        self:updateDailySoil(elapsed)
        -- Advance organic transitions (uses the monotonic day internally).
        if g_SoilFertilityManager and g_SoilFertilityManager.organic then
            g_SoilFertilityManager.organic:onDayChanged()
        end
        -- CD-15 step 1a: the local disease model captures its logical day here, at the
        -- existing daily settlement (server only; nil on a client). [CD-15 1b, #1062's
        -- MINOR 1] Under pcall: a raise marks the model unavailable and the pass runs on.
        if self.cd15 ~= nil then
            local okCd, errCd = pcall(self.cd15.onDayChanged, self.cd15)
            if not okCd then self.cd15:fail("onDayChanged", errCd) end
        end
    end

    -- #1177: after the day close (the new day's first hour is the new day's) and
    -- before the leach (so a reload's first frame already knows the ground).
    if self.frozenGround ~= nil then self.frozenGround:sampleHour(currentDay, env) end

    -- Rain effects (+ SCS-001 irrigation-driven leaching)
    -- #740: getEffectiveRainScale is the real weather, topped up by the short-month climate
    -- fill on dry days (and it sets self._rainWasFilled for applyRainEffects' per-day
    -- precedence); rainEffects stays the master on/off. Skipped-day catch-up replays the
    -- landing day's fill roll (per-day deterministic hash, scaled by elapsed) - no worse
    -- than the real-weather replay, and no new persisted state (CC-D, simple option).
    if self.settings.rainEffects then
        -- dt is REAL ms. The leach takes "leach time", so one game hour leaches the
        -- same at every game speed (see _leachTimeFactor).
        local factor, ts = self:_leachTimeFactor()
        local leachMs = dt * factor
        local rainScale = self:getEffectiveRainScale()
        local raining = rainScale and rainScale > SoilConstants.RAIN.MIN_RAIN_THRESHOLD
        -- The rain ended: apply what the last window collected before anything else.
        if not raining and (self._rainLeachAccumMs or 0) > 0 then self:_flushRainLeach() end
        if raining then
            -- Raining: the leach is linear in leach time, so the frames are summed and
            -- applied about once a second, not as one full pass over every owned field
            -- per frame (perf audit: 0.57 ms and 74 KB per frame at 109 fields). The
            -- rain scale is averaged weighted by leach time, so a changing sky gives the
            -- same total as the per-frame calls. The pass also runs once a game hour has
            -- passed, so that sleep stays about hourly.
            local rainCfg = SoilConstants.RAIN
            -- A window is applied under ONE day rule (real rain or SF's fill, #740): when the
            -- rule changes, the window so far is applied under the rule it was collected under.
            if (self._rainLeachAccumMs or 0) > 0 and self._rainLeachAccumFilled ~= (self._rainWasFilled == true) then
                self:_flushRainLeach()
            end
            if (self._rainLeachAccumMs or 0) == 0 then self._rainLeachAccumFilled = (self._rainWasFilled == true) end
            self._rainLeachAccumMs = (self._rainLeachAccumMs or 0) + dt
            self._rainLeachAccumLeachMs = (self._rainLeachAccumLeachMs or 0) + leachMs
            self._rainLeachAccumScaled = (self._rainLeachAccumScaled or 0) + leachMs * rainScale
            self._rainLeachAccumGameMs = (self._rainLeachAccumGameMs or 0) + dt * (ts or 0)
            if self._rainLeachAccumMs >= rainCfg.RAIN_LEACH_INTERVAL_MS
               or self._rainLeachAccumGameMs >= rainCfg.IRRIGATION_LEACH_MAX_GAME_MS then
                self:_flushRainLeach()
            end
            self._irrigLeachAccumMs = 0
            self._irrigLeachAccumLeachMs = 0
            self._irrigLeachAccumGameMs = 0
        elseif g_currentMission and g_currentMission.cropStressManager then
            -- No rain, but SeasonalCropStress is loaded: irrigation can still leach a
            -- pivot-watered field. Throttled (accumulate dt, fire every interval) so this
            -- never becomes a permanent per-frame full-field loop. Zero cost when SCS absent.
            -- The throttle counts real ms; the amount counts leach time, converted each
            -- frame, so a speed change inside the window is exact. The pass also runs
            -- once a game hour has passed, so that sleep reads the moisture about hourly.
            local rain = SoilConstants.RAIN
            self._irrigLeachAccumMs = (self._irrigLeachAccumMs or 0) + dt
            self._irrigLeachAccumLeachMs = (self._irrigLeachAccumLeachMs or 0) + leachMs
            self._irrigLeachAccumGameMs = (self._irrigLeachAccumGameMs or 0) + dt * (ts or 0)
            if self._irrigLeachAccumMs >= rain.IRRIGATION_LEACH_INTERVAL_MS
               or self._irrigLeachAccumGameMs >= rain.IRRIGATION_LEACH_MAX_GAME_MS then
                local accumLeachMs = self._irrigLeachAccumLeachMs
                self._irrigLeachAccumMs = 0
                self._irrigLeachAccumLeachMs = 0
                self._irrigLeachAccumGameMs = 0
                self:applyRainEffects(accumLeachMs, 0)  -- rainScale 0; per-field SCS moisture drives it
            end
        end
    else
        -- Rain effects off: an open window is dropped, as the per-frame code dropped its time.
        self._rainLeachAccumMs = 0
        self._rainLeachAccumLeachMs = 0
        self._rainLeachAccumScaled = 0
        self._rainLeachAccumGameMs = 0
        self._rainLeachAccumFilled = nil
    end
end

--- Applies the rain leach collected since the last pass (see onEnvironmentUpdate): the
--- summed leach time with the leach-time weighted mean rain scale, then clears the window.
function SoilFertilitySystem:_flushRainLeach()
    local leachMs = self._rainLeachAccumLeachMs or 0
    local scaled = self._rainLeachAccumScaled or 0
    self._rainLeachAccumMs = 0
    self._rainLeachAccumLeachMs = 0
    self._rainLeachAccumScaled = 0
    self._rainLeachAccumGameMs = 0
    local filled = self._rainLeachAccumFilled
    self._rainLeachAccumFilled = nil
    if leachMs > 0 then
        local current = self._rainWasFilled
        if filled ~= nil then self._rainWasFilled = filled end
        self:applyRainEffects(leachMs, scaled / leachMs)
        self._rainWasFilled = current
    end
end

--- The effective time scale (game ms per real ms), or nil when it is not known.
--- getEffectiveTimeScale first (it includes sleep: 5000 in the in-game probe), then
--- missionInfo.timeScale. A value that is not a finite number >= 0 counts as not known
--- (NaN fails every comparison, so the range check also refuses it).
--- Paused: 0. The game clock does not move while paused, but getEffectiveTimeScale
--- still returns the set speed (in-game probe), so it cannot be used alone.
--- A method, not a file local: the test bench joins this file with others into one
--- chunk, which is close to Lua's 200-local limit.
---@return number|nil
function SoilFertilitySystem:_effectiveTimeScale()
    local mission = g_currentMission
    if mission == nil then return nil end
    if mission.paused == true then return 0 end
    local ts = nil
    if type(mission.getEffectiveTimeScale) == "function" then
        local ok, v = pcall(mission.getEffectiveTimeScale, mission)
        if ok then ts = v end
    end
    if not (type(ts) == "number" and ts >= 0 and ts < math.huge)
       and mission.missionInfo ~= nil then
        ts = mission.missionInfo.timeScale
    end
    if type(ts) == "number" and ts >= 0 and ts < math.huge then return ts end
    return nil
end

--- The month-length part of the leach time: 1 up to LEACH_FULL_DAYS_PER_MONTH days per
--- month, then LEACH_FULL_DAYS_PER_MONTH / daysPerPeriod. A value that is not a finite
--- number above the limit gives 1 (NaN fails the comparison).
---@return number
function SoilFertilitySystem:_leachMonthFactor()
    local full = SoilConstants.RAIN.LEACH_FULL_DAYS_PER_MONTH
    local env = g_currentMission and g_currentMission.environment
    local dpm = env and env.daysPerPeriod
    if type(dpm) == "number" and dpm > full and dpm < math.huge then
        return full / dpm
    end
    return 1.0
end

--- Leach time per real ms: timeScale / SoilConstants.RAIN.LEACH_REFERENCE_SPEED, times
--- the month-length part. If no time scale is known, the speed part is 1: the amount of
--- the reference speed.
---@return number factor
---@return number|nil ts  the time scale read (nil if not known)
function SoilFertilitySystem:_leachTimeFactor()
    local ts = self:_effectiveTimeScale()
    local speed = 1.0
    if ts ~= nil then
        speed = ts / SoilConstants.RAIN.LEACH_REFERENCE_SPEED
    end
    return speed * self:_leachMonthFactor(), ts
end

-- Logging helpers
function SoilFertilitySystem:log(msg, ...)
    SoilLogger.debug(msg, ...)
end

function SoilFertilitySystem:info(msg, ...)
    SoilLogger.info(msg, ...)
end

function SoilFertilitySystem:warning(msg, ...)
    SoilLogger.warning(msg, ...)
end

-- Notification helper
function SoilFertilitySystem:showNotification(title, message)
    if not self.settings or not self.settings.showNotifications then return end

    if g_currentMission and g_currentMission.hud and g_currentMission.hud.showBlinkingWarning then
        g_currentMission.hud:showBlinkingWarning(title .. ": " .. message, 6000)
    else
        self:info("%s - %s", title, message)
    end
end

-- Update function called every frame
function SoilFertilitySystem:update(dt)
    if not self.settings.enabled then return end

    -- #880: bounded deferred field re-scan (see _scanRetryTick). Server-side only
    -- in effect: on a client scanFields returns true immediately and never sets
    -- the pending flag.
    self:_scanRetryTick(dt)

    -- #1197: one sweep of dead plans at the first update (farmland owners are read by
    -- Mission00.load before any update runs).
    if not self._plannedCropSwept and self.isInitialized and g_server ~= nil and PlannedCrop ~= nil then
        self._plannedCropSwept = true
        PlannedCrop.sweep(self)
    end

    -- CD-15 step 1a: the local disease day cursor, at most 256 cells a call. [CD-15 1b,
    -- #1062's MINOR 1] Under pcall: a raise marks the model unavailable and the pass runs on.
    if self.cd15 ~= nil then
        local okCd, errCd = pcall(self.cd15.update, self.cd15, dt)
        if not okCd then self.cd15:fail("update", errCd) end
    end

    -- [SG2-4c-3] A condition owner that stood down withdraws `soil.groundCondition`.
    if self.groundConditionProperty ~= nil then self.groundConditionProperty:update() end

    self.lastUpdate = self.lastUpdate + dt

    if self.lastUpdate >= self.updateInterval then
        self.lastUpdate = 0
        -- Periodic checks could go here
    end

    -- [SF-73] result cadence and deleted-vehicle cleanup
    if self.targetApplication then
        self.targetApplication:update()
    end

    -- Handle network sync retry for multiplayer clients
    if SoilNetworkEvents_UpdateSyncRetry then
        SoilNetworkEvents_UpdateSyncRetry(dt)
    end

    -- [SF-26] SPATIAL SCOUTING: server-side on-foot sampling. Cheap: iterates the
    -- authoritative player list and only records a NEW cell on a field. The walk
    -- only reveals for the farm the server's player record says the player owns.
    if self.spatialScouting then
        local day = g_currentMission and g_currentMission.environment
            and g_currentMission.environment.currentDay
        if day then
            self.spatialScouting:onUpdate(day)
        end
    end

    -- [SF-18] ESTABLISHMENT FAILURE: daily cadence pump. When Time Guard is
    -- present its accrual drives the sweep; this call continues a pending
    -- frame-budgeted sweep and, absent Time Guard, starts the daily sweep on a
    -- day boundary (SF's own day tracking is the brief's fallback). Server only:
    -- the kill write is server-authoritative and clients see it via base-game
    -- crop density sync.
    if g_server ~= nil and g_SoilFertilityManager and g_SoilFertilityManager.establishment
        and g_SoilFertilityManager.establishment.isInitialized
        and g_SoilFertilityManager.establishment.checkDayFallback then
        g_SoilFertilityManager.establishment:checkDayFallback()
    end

    -- [SF-14] ZONE YIELD: no daily pump. The capture runs once per drained
    -- FINISHED_GROWTH_PERIOD delivery (server-only by the value-map write's
    -- nature); Time Guard creates no second ordinary capture.

    -- REFINED: round-robin display-layer mirror. Keeps the per-pixel
    -- weed/pest/disease/urgency/yield maps in step with the field-level
    -- simulation values (herbicide passes, burn effects, nutrient changes
    -- feeding urgency...) without touching every write site. A few fields
    -- per tick, engine-side ops only when a value actually moved.
    self:_vmMirrorDisplayTick(dt)

    self:_tickDailyWork()
end

-- The save barrier runs these same slices, including the final day's read gates.
function SoilFertilitySystem:_tickDailyWork()
    -- #1037: one slice of the whole-field weed read (server only).
    self:_weedReadTick()

    -- #1210: the host read (src/carry/HostStep.lua). After load every active field gets
    -- a read; then one step of the queued reads a frame (server only).
    self:_queueLoadHostReads()
    self:_hostReadTick()

    -- =========================================================
    -- PHASE 4: Batched daily field processing
    -- =========================================================
    -- Drains the queue set by updateDailySoil() by a wall-clock budget per frame
    -- (DAILY_BUDGET_MS, at most DAILY_BATCH_SIZE field passes) so no single frame
    -- pays the full update cost.
    if self._pendingDailyUpdate or self._dailyDeferred ~= nil then
        -- Guard: clients must never run the daily simulation.
        -- Field data is authoritative on the server and pushed via SoilFieldUpdateEvent.
        if g_server == nil then
            self._pendingDailyUpdate = false
            self._dailyDeferred = nil
            return
        end

        -- [perf] A day arrived while the batch before it was pending (updateDailySoil
        -- queued it): the old batch finishes first, by budget, then the waiting day starts.
        if self._dailyDeferred ~= nil then
            if self._pendingDailyUpdate then
                self:_drainDailyBatchSync()
            else
                self:_startDeferredDay()
            end
            return
        end

        -- Lazily rebuild ordered list if membership changed
        if self._activeListDirty then
            self:_rebuildActiveList()
        end

        local list = self._activeFieldList
        local n    = #list

        if n == 0 then
            -- No owned fields - batch is trivially complete
            self._pendingDailyUpdate = false
            SoilLogger.debug("[PERF-P4] Day %d daily batch: 0 active fields, nothing to process",
                self._dailyBatchDay)
        else
            local processed = 0
            local cursor    = self._dailyBatchCursor

            local clock    = SoilFertilitySystem._dailyClock()
            local deadline = clock ~= nil and (clock() + self.DAILY_BUDGET_MS / 1000) or nil
            local repeats  = self._dailyBatchRepeat or 1
            local maxUnits = math.max(self.DAILY_BATCH_SIZE, repeats)   -- [perf] field passes: a field standing in for N days is N

            while cursor < n do
                -- #1037: a field waits while its whole-field weed read for today runs.
                -- #1210: and while its host read runs (never an older host read).
                if self:_weedReadPending(list[cursor + 1]) or self:_hostReadPending(list[cursor + 1]) then break end
                cursor = cursor + 1
                local fid = list[cursor]
                local fd  = self.fieldData[fid]
                if fd then
                    -- REFINED: snapshot the field averages so every daily process
                    -- (fallow recovery, seasonal shift, pressures, pH drift, OM
                    -- decay...) is mirrored onto the per-pixel value maps as one
                    -- uniform whole-field shift that preserves spatial variation.
                    local vmSnap = self:_vmSnapshotField(fd)
                    self:_refreshFieldBandsForBatch(fid, fd)   -- #1276: once, outside the repeat loop
                    for _ = 1, (self._dailyBatchRepeat or 1) do
                        self:_processOneDailyField(fid, fd)
                    end
                    self:_vmApplySnapshotDeltas(fid, fd, vmSnap)
                    -- Display layers (pressures/urgency/yield) mirror immediately
                    -- rather than waiting for the round-robin sweep to reach us
                    if self:vmAvailable() then
                        self:_vmMirrorDisplayField(fid, fd)
                    end
                    processed = processed + 1
                    -- [perf] at least one field a call; then the pass cap or the clock stops the frame
                    if processed * repeats >= maxUnits then break end
                    if deadline ~= nil and clock() >= deadline then break end
                end
            end

            self._dailyBatchCursor = cursor

            if cursor >= n then
                -- Batch complete for today
                self._pendingDailyUpdate = false
                -- Update lastSeason only after the full pass so all fields see the
                -- same spring-transition flag (captured at batch-queue time).
                self.lastSeason = self._dailyBatchSeason
                SoilLogger.debug("[PERF-P4] Day %d daily batch complete: %d field(s) in final slice, %d total",
                    self._dailyBatchDay, processed, n)
            elseif processed > 0 then   -- #1037: no line for a frame spent waiting on a weed read
                SoilLogger.debug("[PERF-P4] Day %d batch progress: cursor %d/%d (+%d this frame)",
                    self._dailyBatchDay, cursor, n, processed)
            end
        end
    end
end

-- Scan all fields from FieldManager
---@return boolean True if successfully scanned fields, false if fields not ready yet
-- #880: bounded deferred field re-scan window. If the first scan finds nothing,
-- the retry pump in update() re-runs it at this cadence for at most this many
-- attempts, so a mod that delays g_fieldManager.fields (e.g. one that alters the
-- mission-start lifecycle) does not strand a fresh save with empty fieldData,
-- which seeds nothing and reads as every field at zero on the maps.
local SCAN_RETRY_INTERVAL_MS = 1000  -- retry cadence
local SCAN_RETRY_MAX         = 20    -- ~20 s window, then give up (lazy path remains)

function SoilFertilitySystem:_holdNewFieldScan(scan)
    if self._newFieldScan ~= scan then return end
    scan.retire()
    self.genesisActive = false
    self._newFieldScan, self._fieldScanState, self.fieldsScanPending = nil, "HELD", false
end

local function scanFields(self)
    local state = self._fieldScanState
    if state == "WAITING_FOR_LOAD" or state == "HELD" then return false end
    local restored = state == "RESTORE"
    local newFields = self._newFieldScan
    if state == "NEW_FIELDS" and (newFields == nil or newFields.running) then return false end
    local function deferScan()
        if self._newFieldScan ~= newFields then return false end
        if newFields ~= nil then
            newFields.running = false
            self.genesisActive = false
        end
        self.fieldsScanPending = true
        return false
    end
    -- Guard: clients must not create local fieldData.
    -- Soil values are authoritative on the server and arrive via network sync events.
    if g_currentMission
       and g_currentMission.missionDynamicInfo
       and g_currentMission.missionDynamicInfo.isMultiplayer
       and g_server == nil then
        if newFields ~= nil then
            self:_holdNewFieldScan(newFields)
            return false
        end
        self:info("Client: skipping local field scan - waiting for server sync")
        self.fieldsScanPending = false
        return true   -- signal 'done' to suppress further retries
    end

    if not g_fieldManager or not g_fieldManager.fields then
        self:warning("FieldManager not available yet")
        return deferScan()   -- #880: retry in update()
    end

    if next(g_fieldManager.fields) == nil then
        self:log("FieldManager fields table empty - not ready yet")
        return deferScan()
    end

    local records = self.fieldData
    local seed, expectedRows
    local function scanCurrent()
        return newFields == nil or self._newFieldScan == newFields and self.fieldData == records
            and self.genesisActive == true and self.genesisSeed == seed and newFields.isCurrent()
    end
    local function stopScan()
        if newFields ~= nil and self._newFieldScan == newFields then self:_holdNewFieldScan(newFields) end
        return false
    end
    if newFields ~= nil then
        -- Reserve before checking the original so a nested scan cannot
        -- act on the same roster or retire a successor's load.
        newFields.running = true
        expectedRows = {}
        for id, row in next, records do expectedRows[id] = row end
        local current = newFields.verify(false)
        seed = self.genesisSeed
        if not current or not scanCurrent() then return stopScan() end
    end
    local canCreate = newFields ~= nil and scanCurrent or nil
    local function seedFieldLayers(fieldId, row, fsField, writeMissing)
        local layers = self.layerSystem
        if layers == nil or not layers.available then return true end
        local function currentLayer()
            return scanCurrent() and self.layerSystem == layers and layers.available == true
                and records[fieldId] == row
        end
        local guard = newFields ~= nil and currentLayer or nil
        if guard ~= nil and not guard() then return false end
        local seeded, authority, emptyCurrent = layers:readFieldFromLayers(fieldId, row, fsField, guard)
        if guard ~= nil and (authority == false or not guard()) then return false end
        if writeMissing and not seeded then
            local writeCurrent
            if guard ~= nil then
                if type(emptyCurrent) ~= "function" or not emptyCurrent() then return false end
                writeCurrent = emptyCurrent
            end
            local written = layers:writeFieldToLayers(fieldId, row, fsField, false, writeCurrent)
            if writeCurrent ~= nil and (written == false or not writeCurrent()) then return false end
        end
        return true
    end
    self:log("Scanning fields via FieldManager...")

    local fieldCount = 0
    local farmlandCount = 0

    -- Count farmlands (for logging only)
    if g_farmlandManager and g_farmlandManager.farmlands then
        for _ in pairs(g_farmlandManager.farmlands) do
            farmlandCount = farmlandCount + 1
        end
    end

    -- TRUE FS25 SOURCE OF TRUTH
    -- field.fieldId / field.id / field.index do NOT exist in FS25 - all return nil.
    -- The correct field identifier is field.farmland.id (confirmed in-game).
    -- g_currentMission.fieldManager does not exist; use the global g_fieldManager.fields table directly.
    if not g_fieldManager or not g_fieldManager.fields then
        self:warning("g_fieldManager.fields not available - scan deferred")
        if not scanCurrent() then return stopScan() end
        return deferScan()
    end
    local fields = g_fieldManager.fields
    -- ipairs is safe on FS25's C++ backed fields table; pairs can trigger __pairs metamethods
    -- and freeze on large maps. Use ipairs for the primary scan.
    for _, field in ipairs(fields) do
        if field and type(field) == "table" then
            local actualFieldId = field.farmland and field.farmland.id

            if actualFieldId and actualFieldId > 0 then
                -- Prefer the actual crop polygon area (field.areaHa) over farmland.areaInHa.
                -- Farmlands include roads, hedges, and uncultivable land - typically ~2× the
                -- actual sprayed area - which causes Pass% to cap at ~50% after a full field pass.
                -- field.areaHa defaults to 1.0 before the polygon loads; skip it when it is
                -- suspiciously close to that sentinel value so we don't record tiny false areas.
                -- initialize() runs after loadMission00Finished so polygons are loaded by now.
                local farmlandArea = (field.farmland and field.farmland.areaInHa) or 1.0
                local cropArea     = field.areaHa
                local area
                if cropArea and math.abs(cropArea - 1.0) > 0.05 and cropArea <= farmlandArea + 0.1 then
                    area = cropArea
                else
                    area = farmlandArea
                end

                SoilLogger.debug("Found field %d (%.2f ha)", actualFieldId, area)

                -- A verified scalar load already refreshed field areas. Its
                -- exact roster is the migration source, so discovering other
                -- parcels here can only rebuild the active set.
                local row
                if not restored then
                    if not scanCurrent() then return stopScan() end
                    local prior = self.fieldData[actualFieldId]
                    if expectedRows ~= nil and not rawequal(expectedRows[actualFieldId], prior) then return stopScan() end
                    local isNew = prior == nil
                    row = self:getOrCreateField(actualFieldId, true, area, isNew and canCreate or nil)
                    if not scanCurrent() then return stopScan() end
                    if expectedRows ~= nil then
                        if row == nil or prior ~= nil and not rawequal(row, prior) then return stopScan() end
                        expectedRows[actualFieldId] = row
                    end

                    -- Read the pre-seeded GRLE for new fields. An empty layer
                    -- retains the initial values and receives those defaults.
                    if isNew and not seedFieldLayers(actualFieldId, row or self.fieldData[actualFieldId], field, true) then
                        return stopScan()
                    end
                end

                -- PHASE 1/2: owned farmlands AND NPC-managed farmlands enter the
                -- active simulation set. Unowned, unmanaged land still gets
                -- fieldData but is excluded from daily updates.
                if g_farmlandManager then
                    local farmlandOwner = g_farmlandManager:getFarmlandOwner(actualFieldId)
                    local isNpc = NpcSoilBridge and NpcSoilBridge:isNPCManaged(actualFieldId) == true
                    if not scanCurrent() or canCreate ~= nil and records[actualFieldId] ~= row then return stopScan() end
                    if ((farmlandOwner and farmlandOwner > 0) or isNpc)
                        and (not restored or self.fieldData[actualFieldId] ~= nil) then
                        self:_addToActiveSet(actualFieldId)
                    end
                end

                fieldCount = fieldCount + 1
            end
        end
    end

    -- SECONDARY SCAN: catch farmlands whose field entry was unreachable via ipairs on
    -- large/custom maps where g_fieldManager.fields has non-sequential indices (64x maps).
    if g_farmlandManager and g_farmlandManager.farmlands then
        for farmlandId, farmlandObj in pairs(g_farmlandManager.farmlands) do
            if type(farmlandId) == "number" and farmlandId > 0 and (restored or not self.fieldData[farmlandId]) then
                local row
                if not restored then
                    if not scanCurrent() or expectedRows ~= nil and expectedRows[farmlandId] ~= nil then return stopScan() end
                    local flArea = (farmlandObj and farmlandObj.areaInHa) or 1.0
                    row = self:getOrCreateField(farmlandId, true, flArea, canCreate)
                    if not scanCurrent() or canCreate ~= nil and row == nil then return stopScan() end
                    if expectedRows ~= nil then expectedRows[farmlandId] = row end
                    if farmlandObj and not seedFieldLayers(farmlandId, row or self.fieldData[farmlandId], farmlandObj, false) then
                        return stopScan()
                    end
                    fieldCount = fieldCount + 1
                    SoilLogger.debug("Secondary scan caught missed farmland %d (%.2f ha)", farmlandId, flArea)
                end
                local farmlandOwner2 = g_farmlandManager:getFarmlandOwner(farmlandId)
                local isNpc2 = NpcSoilBridge and NpcSoilBridge:isNPCManaged(farmlandId) == true
                if not scanCurrent() or canCreate ~= nil and records[farmlandId] ~= row then return stopScan() end
                if ((farmlandOwner2 and farmlandOwner2 > 0) or isNpc2)
                    and (not restored or self.fieldData[farmlandId] ~= nil) then
                    self:_addToActiveSet(farmlandId)
                end
            end
        end
    end

    self:info("Scanned %d farmlands and %d field entries", farmlandCount, fieldCount)

    if self._newFieldScan ~= newFields or not scanCurrent() then return stopScan() end
    if fieldCount > 0 or restored then
        if newFields ~= nil then
            local completed = newFields.verify(true, expectedRows)
            if not completed or not scanCurrent() then return stopScan() end
            self._newFieldScan, self._fieldScanState = nil, nil
        end
        self.fieldsScanPending = false
        if restored then
            self._fieldScanState = nil
            local mission, save, native, land = g_currentMission, SoilFineGridSave, SoilNativeSave, g_farmlandManager
            local owner = native and native.current
            local mapping = land and land.farmlandMapping
            -- Reconstruct missing owned parcels from the applied legacy XML
            -- roster and current land mapping. Discovery runs after startup.
            if owner ~= nil and type(mapping) == "table" and save ~= nil and type(save.legacyLoadSource) == "function"
                and save.legacyLoadSource(mission, self, owner) == "XML" then
                for fieldId, farmId in pairs(mapping) do
                    self:_queueDeferredOwnedParcel(fieldId, farmId)
                end
            end
        end

        -- Broadcast all field data to connected clients immediately after scan.
        -- Without this, clients on a dedicated server never receive the initial state
        -- because per-field syncs only fire on harvest / fertilizer events.
        self:broadcastAllFieldData()

        return true, newFields ~= nil
    end

    return deferScan()   -- #880: nothing usable scanned yet
end

function SoilFertilitySystem:scanFields()
    local ticket = self._newFieldScan
    if ticket == nil or ticket.running then return scanFields(self) end
    local ok, scanned, firstScanCompleted = pcall(scanFields, self)
    if ok then return scanned, firstScanCompleted end
    -- A layer may already have been painted. Retire this scan rather than
    -- letting a deferred retry apply any of its effects a second time.
    self:_holdNewFieldScan(ticket)
    error(scanned, 0)
end

-- #880: bounded deferred field re-scan. The initial scan can run while
-- g_fieldManager.fields is still empty (mods that alter the mission-start
-- lifecycle); fieldData left empty seeds nothing, which reads as every field at
-- zero on the maps. Retry at a fixed cadence until the fields appear or the
-- window closes. No-op unless the pending flag is set.
function SoilFertilitySystem:_scanRetryTick(dt)
    if not self.fieldsScanPending or self._fieldScanState == "WAITING_FOR_LOAD" then return end
    self.scanRetryTimer = (self.scanRetryTimer or 0) + dt
    if self.scanRetryTimer < SCAN_RETRY_INTERVAL_MS then return end
    self.scanRetryTimer = 0
    self.scanRetryAttempts = (self.scanRetryAttempts or 0) + 1
    if self.scanRetryAttempts > SCAN_RETRY_MAX then
        self.fieldsScanPending = false
        local pending = self._newFieldScan
        if pending ~= nil then
            self:_holdNewFieldScan(pending)
            self:warning("[#880] New-career field scan timed out after %d retries. Soil saves remain held until a fresh load.",
                SCAN_RETRY_MAX)
        else
            self:warning("[#880] Field scan still empty after %d retries - giving up (lazy field creation remains)", SCAN_RETRY_MAX)
        end
        return
    end
    local scanned, firstScanCompleted = self:scanFields()
    if scanned then
        self:_reseedAfterDeferredScan(firstScanCompleted)
    end
end

-- #880: replay the post-load seed steps that activateSoilSystem skipped when the
-- initial scan found no fields (they looped over an empty fieldData and painted
-- nothing). Called once a deferred scan finally populates the field list, so the
-- maps and per-cell zone data match what a normal fresh save would have had.
function SoilFertilitySystem:_reseedAfterDeferredScan(firstScanCompleted)
    local mgr = g_SoilFertilityManager
    if not mgr or mgr.soilSystem ~= self then return end
    self:prePopulateAllZoneData()
    if not firstScanCompleted and mgr.seedGRLEFromFieldData then
        mgr:seedGRLEFromFieldData()
    end
    if self:vmAvailable() then
        self:seedValueMaps()
    end
    local mm = mgr.soilMinimapLayer
    if mm and mm.markDirty then mm:markDirty() end
    self:info("[#880] Deferred field scan seeded: zone data + GRLE + value maps")
end

--- Broadcast every tracked field to all connected clients.
--- Called once after a successful field scan and can be called again
--- at any time to force a full re-sync (e.g. after a save/load cycle).
function SoilFertilitySystem:broadcastAllFieldData()
    if not g_server then return end
    if not g_currentMission then return end
    if not (g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer) then return end
    if not SoilFieldBatchSyncEvent then return end

    local fieldIds = {}
    for fieldId in pairs(self.fieldData) do
        table.insert(fieldIds, fieldId)
    end
    local fieldCount = #fieldIds
    if fieldCount == 0 then return end

    local batchSize  = SoilConstants.NETWORK.FULL_SYNC_BATCH_SIZE
    local batchDelay = SoilConstants.NETWORK.FULL_SYNC_BATCH_DELAY
    local totalBatches = math.ceil(fieldCount / batchSize)
    local fieldData = self.fieldData

    if g_dedicatedServer then
        -- Dedicated server: send all batches synchronously (no live rendering pressure)
        self:info("Broadcasting %d fields to all clients in %d synchronous batches", fieldCount, totalBatches)
        for batchIndex = 1, totalBatches do
            local startIdx = (batchIndex - 1) * batchSize + 1
            local endIdx   = math.min(batchIndex * batchSize, fieldCount)
            local batch = {}
            for i = startIdx, endIdx do
                local id = fieldIds[i]
                batch[id] = fieldData[id]
            end
            local isLast = (batchIndex == totalBatches)
            g_server:broadcastEvent(SoilFieldBatchSyncEvent.new(batch, isLast))
        end
    else
        -- Listen server: drip-feed batches across frames to avoid a single-frame spike
        self:info("Broadcasting %d fields to all clients in %d batched frames", fieldCount, totalBatches)
        local batchDispatcher = {
            batchIndex   = 1,
            totalBatches = totalBatches,
            batchSize    = batchSize,
            batchDelay   = batchDelay,
            timer        = 0,
            fieldIds     = fieldIds,
            fieldData    = fieldData,
            update = function(self, dt)
                if self.batchIndex > self.totalBatches then
                    g_currentMission:removeUpdateable(self)
                    return
                end
                self.timer = self.timer + dt
                if self.timer < self.batchDelay then return end
                self.timer = 0
                local startIdx = (self.batchIndex - 1) * self.batchSize + 1
                local endIdx   = math.min(self.batchIndex * self.batchSize, #self.fieldIds)
                local batch = {}
                for i = startIdx, endIdx do
                    local id = self.fieldIds[i]
                    batch[id] = self.fieldData[id]
                end
                local isLast = (self.batchIndex == self.totalBatches)
                g_server:broadcastEvent(SoilFieldBatchSyncEvent.new(batch, isLast))
                self.batchIndex = self.batchIndex + 1
                if self.batchIndex > self.totalBatches then
                    g_currentMission:removeUpdateable(self)
                end
            end,
            delete = function(self)
                g_currentMission:removeUpdateable(self)
            end
        }
        g_currentMission:addUpdateable(batchDispatcher)
    end
end

--- Send all tracked field data to a single newly-joined client.
--- Called from FSBaseMission.onClientConnected via HookManager.
---@param connection table The network connection object for the joining client
function SoilFertilitySystem:onClientJoined(connection)
    if g_server == nil then return end
    if not connection then return end
    if not SoilFieldUpdateEvent then return end

    local count = 0
    for fieldId, field in pairs(self.fieldData) do
        connection:sendEvent(SoilFieldUpdateEvent.new(fieldId, field))
        count = count + 1
    end

    self:info("Sent %d fields to newly joined client", count)
end

-- =========================================================
-- PHASE 1: Active set management
-- =========================================================
-- Owned fields are tracked in activeFieldIds {[fieldId]=true} so that
-- daily simulation, rain leaching, and pressure growth only iterate
-- the subset of fields the player actually owns - skipping the potentially
-- hundreds of unowned parcels on a large map.
--
-- _activeFieldList is a sorted array derived from the set.  It is rebuilt
-- lazily whenever _activeListDirty=true (on add/remove). A daily batch retains
-- the ordered array it started with as rebuilding replaces this table.

--- Add a field to the owned simulation set.
---@param fieldId number
function SoilFertilitySystem:_addToActiveSet(fieldId)
    if not self.activeFieldIds[fieldId] then
        self.activeFieldIds[fieldId] = true
        self._activeListDirty = true
        SoilLogger.debug("[PERF-P1] Field %d → active set (owned)", fieldId)
    end
end

--- Remove a field from the owned simulation set.
---@param fieldId number
function SoilFertilitySystem:_removeFromActiveSet(fieldId)
    if self.activeFieldIds[fieldId] then
        self.activeFieldIds[fieldId] = nil
        if self._dailyBatchMembers then self._dailyBatchMembers[fieldId] = nil end
        self._activeListDirty = true
        SoilLogger.debug("[PERF-P1] Field %d ← active set (released)", fieldId)
    end
end

function SoilFertilitySystem:_queuedDailyField(fid)
    local member = self._dailyBatchMembers and self._dailyBatchMembers[fid]
    if member ~= nil and self.activeFieldIds[fid] and self.fieldData[fid] == member then return member end
end

--- Rebuild the ordered array from the active set hash.
--- Called lazily before any indexed batch access.
function SoilFertilitySystem:_rebuildActiveList()
    local list = {}
    for fieldId in pairs(self.activeFieldIds) do
        table.insert(list, fieldId)
    end
    table.sort(list)  -- stable order for deterministic batch processing
    self._activeFieldList = list
    self._activeListDirty = false
    SoilLogger.debug("[PERF-P1] Active list rebuilt: %d owned field(s)", #list)
end

-- Get or create field data
-- Roll a fresh field's starting soil profile (N/P/K/pH/OM). Single source of truth
-- for both lazy field creation and the SoilRerollFields console command, so the
-- variation formula is never duplicated.
--
-- Two parts are summed:
--   • a smooth REGIONAL gradient sampled at the farmland centre, so neighbouring
--     fields cohere into believable good/poor regions across the map, and
--   • per-field NOISE that decorrelates individual fields within a region.
-- Amounts live in SoilConstants.FIELD_VARIATION.
--
-- NOTE (issue #632): the previous "deterministic hash" was an affine LCG
-- (a*n+b mod m) with no nonlinear step. Evaluated on the arithmetic input
-- fieldId*67890+slot it returned an ARITHMETIC sequence - every field stepped in
-- lockstep along one ramp and all five nutrients shared the same step, so the whole
-- map looked uniform. fract(sin(x)) supplies the nonlinearity (math.sin is the only
-- Lua 5.1 primitive that breaks the progression) so values are genuinely independent
-- per (field, nutrient), while staying stable across save/load and avoiding
-- math.randomseed (which would pollute the shared global PRNG).
-- SF-76 FIELD GENESIS: a terrain-derived deviation in [-1.0, 1.0] replacing the
-- smooth regional gradient on a new save. Height-relative, slope and sink
-- proximity from SF-77's TopographyCache when present; one direct terrain
-- sample when not. Deterministic from the per-save genesis seed: the same seed
-- twice yields identical soil (the acceptance's byte-identical bar). Same
-- amplitude bounds as regionalField, so every value stays inside the shipped
-- clamps.
function SoilFertilitySystem:_genesisDeviation(fieldId, slot)
    local cx, cz = nil, nil
    local farmlandObj = g_farmlandManager and g_farmlandManager:getFarmlandById(fieldId)
    if farmlandObj and self.bundledMaps then
        cx, cz = self.bundledMaps:getFarmlandCenter(farmlandObj)
    end

    -- Terrain facts: height-relative value, slope class, sink proximity.
    local heightNorm, slopeN, sink = 0, 0, false
    local topo = g_SoilFertilityManager and g_SoilFertilityManager.topography
    if topo ~= nil and type(topo.getCellInfo) == "function" and cx ~= nil then
        local ok, info = pcall(function() return topo:getCellInfo(cx, cz) end)
        if ok and info ~= nil then
            -- Height-relative: low ground deviates negative (collects), high positive.
            heightNorm = math.max(-1.0, math.min(1.0, (info.height or 0) / 50.0))
            -- Slope classes are strings; compare against known names without
            -- requiring the TopographyCache module to be present (SF-77 absent
            -- degrades to the direct sample path below).
            local slopeClass = info.slope
            if slopeClass == "gentle" then slopeN = 0.25
            elseif slopeClass == "moderate" then slopeN = 0.5
            elseif slopeClass == "steep" then slopeN = 1.0 end
            sink = info.sink == true
        end
    else
        -- One direct sample when the cache is absent.
        local gs = g_terrainNode
        if gs ~= nil then
            local ok, h = pcall(getTerrainHeightAtWorldPos, gs, cx or 0, 0, cz or 0)
            if ok then heightNorm = math.max(-1.0, math.min(1.0, (h or 0) / 50.0)) end
        end
    end

    -- Compose with the per-save seed + per-slot jitter (the same hash01 the
    -- noise field uses, so it stays deterministic and PRNG-pure).
    local seedMix = math.sin(self.genesisSeed * 1.13 + slot * 7.7) * 43758.5453
    seedMix = seedMix - math.floor(seedMix)   -- [0,1)
    local dev = heightNorm * 0.5 + slopeN * 0.3 - (sink and 0.4 or 0.0) + (seedMix * 2.0 - 1.0) * 0.2
    return math.max(-1.0, math.min(1.0, dev))
end

function SoilFertilitySystem:_computeInitialSoil(fieldId, farmlandObj)
    if farmlandObj == nil and g_farmlandManager then
        farmlandObj = g_farmlandManager:getFarmlandById(fieldId)
    end

    local fieldCX, fieldCZ  -- farmland centre (world XZ); nil → pseudo-position fallback
    if farmlandObj and self.bundledMaps then
        fieldCX, fieldCZ = self.bundledMaps:getFarmlandCenter(farmlandObj)
    end

    local function hash01(a, b)
        -- Nonlinear 2-input hash → [0.0, 1.0). Classic fract(sin(dot)) mix.
        local s = math.sin(a * 12.9898 + b * 78.233) * 43758.5453
        return s - math.floor(s)
    end
    local function noiseField(slot)
        -- Per-field jitter in [-1.0, 1.0]; each nutrient uses its own slot.
        return hash01(fieldId, slot) * 2.0 - 1.0
    end
    local function regionalField(slot)
        -- Smooth low-frequency gradient sampled at the farmland centre, in [-1.0, 1.0].
        -- When the centre is unknown, fall back to a hash-derived pseudo-position so
        -- fields still spread out (just without true spatial correlation).
        local cx, cz = fieldCX, fieldCZ
        if cx == nil then
            cx = hash01(fieldId, 91) * 4096.0 - 2048.0
            cz = hash01(fieldId, 92) * 4096.0 - 2048.0
        end
        local f  = SoilConstants.FIELD_VARIATION.REGION_FREQ
        local ph = slot * 1.7  -- per-nutrient phase so N-rich regions ≠ P-rich regions
        local a  = math.sin(cx * f + ph) * math.cos(cz * f * 1.3 + ph * 0.6)
        local b  = math.sin((cx + cz) * f * 0.5 + ph * 2.1)
        return math.max(-1.0, math.min(1.0, a * 0.7 + b * 0.3))
    end
    local function randomize(baseValue, regionalAmt, noiseAmt, slot)
        if self.genesisActive then
            return baseValue + self:_genesisDeviation(fieldId, slot) * regionalAmt + noiseField(slot) * noiseAmt
        end
        return baseValue + regionalField(slot) * regionalAmt + noiseField(slot) * noiseAmt
    end

    local tunN  = getTuningMult(self.settings, "tuningDefaultN",  "DEFAULT_N")
    local tunP  = getTuningMult(self.settings, "tuningDefaultP",  "DEFAULT_P")
    local tunK  = getTuningMult(self.settings, "tuningDefaultK",  "DEFAULT_K")
    local tunPH = getTuningMult(self.settings, "tuningDefaultPH", "DEFAULT_PH")
    local tunOM = getTuningMult(self.settings, "tuningDefaultOM", "DEFAULT_OM")
    local V     = SoilConstants.FIELD_VARIATION

    -- Clamp to [0,100] / range to match the load path so init and reload stay consistent.
    -- At tuning index 5 DEFAULT_N/DEFAULT_K = 100 and the spread can push above 100, so
    -- an unclamped value would read >100 until the first save/reload snapped it back.
    local soil = {
        nitrogen      = math.max(0,   math.min(100,  math.floor(randomize(tunN, tunN * V.NPK_REGIONAL, tunN * V.NPK_NOISE, 1)))),
        phosphorus    = math.max(0,   math.min(100,  math.floor(randomize(tunP, tunP * V.NPK_REGIONAL, tunP * V.NPK_NOISE, 2)))),
        potassium     = math.max(0,   math.min(100,  math.floor(randomize(tunK, tunK * V.NPK_REGIONAL, tunK * V.NPK_NOISE, 3)))),
        organicMatter = math.max(1.0, math.min(10.0, randomize(tunOM, V.OM_REGIONAL, V.OM_NOISE, 4))),
        pH            = math.max(5.0, math.min(8.5,  randomize(tunPH, V.PH_REGIONAL, V.PH_NOISE, 5))),
    }

    -- Bundled GRLE override: replace the rolled pH with a spatially-aware value from the
    -- pre-baked regional map. Only fires when terrain info layers are absent
    -- (SoilLayerSystem.available = false), so map-prepared saves are unaffected.
    if not (self.layerSystem and self.layerSystem.available) then
        if self.bundledMaps and self.bundledMaps.available and farmlandObj then
            local cx, cz = self.bundledMaps:getFarmlandCenter(farmlandObj)
            if cx ~= nil then
                local sampledPH = self.bundledMaps:sampleAtWorldPos(cx, cz)
                if sampledPH ~= nil then
                    soil.pH = sampledPH
                    SoilLogger.debug("BundledMaps: field %d pH set to %.2f from GRLE (world %.0f,%.0f)", fieldId, sampledPH, cx, cz)
                end
            end
        end
    end

    return soil
end

--- Arable crop-polygon area (ha) for a farmland parcel, or nil if it cannot be resolved yet.
--- The soil model is keyed by farmland id (getOrCreateField(farmlandId)), but one parcel can
--- bundle a farmstead / roads / hedges with the arable field (#719, Riverbend Springs farmland
--- 66). Using the mapped crop field's own areaHa scopes per-hectare math and the compaction
--- average to worked ground instead of the whole parcel, which is ~2x larger. Returns nil (not
--- the parcel area) so each caller keeps control of its own fallback.
---@param farmlandId number
---@return number|nil cropAreaHa
function SoilFertilitySystem:_resolveCropAreaHa(farmlandId)
    if not (g_fieldManager and g_fieldManager.farmlandIdFieldMapping) then return nil end
    local cropField = g_fieldManager.farmlandIdFieldMapping[farmlandId]
    if not cropField then return nil end
    -- Read the areaHa property directly, the proven pattern from the #475/#476 area fix.
    local areaHa = cropField.areaHa
    if type(areaHa) == "number" and areaHa > 0 and areaHa < math.huge then
        -- Field.new starts at 1 ha, but Field:load replaces that value with
        -- MathUtil.getPolygon2DSize(polygonPoints) before FieldUtil registers it.
        -- FieldManager publishes the farmland mapping only after it binds that
        -- loaded Field to a farmland. Therefore the near-1 ha band is ambiguous
        -- only for incomplete/unbound objects; a mapped field with its loaded
        -- polygon is the authoritative crop area even when its true size is 1 ha.
        if math.abs(areaHa - 1.0) > 0.05 then return areaHa end
        local points = cropField.polygonPoints
        if cropField.rootNode ~= nil and cropField.farmland ~= nil
            and type(points) == "table" and #points >= 3 then
            return areaHa
        end
    end
    return nil
end

local function holdsLazyFieldCreation(soil)
    local state = soil._fieldScanState
    return state == "WAITING_FOR_LOAD" or state == "NEW_FIELDS" or state == "HELD"
end

local function pinLazyFieldRoster(soil)
    local mission, server, manager = g_currentMission, g_server, g_SoilFertilityManager
    local info = mission and mission.missionInfo
    local slot, directory = info and info.savegameIndex, info and info.savegameDirectory
    local managerClass = SoilFertilityManager
    local readWitness = managerClass and managerClass.getSoilLoadWitness
    local managerSoil, loadState, witness
    if manager ~= nil then
        managerSoil, loadState = manager.soilSystem, manager.soilLoadState
        if type(readWitness) == "function" then witness = readWitness(manager) end
    end
    return function()
        return not holdsLazyFieldCreation(soil)
            and g_currentMission == mission and g_server == server and g_SoilFertilityManager == manager
            and (mission == nil or mission.missionInfo == info)
            and (info == nil or info.savegameIndex == slot and info.savegameDirectory == directory)
            and SoilFertilityManager == managerClass
            and (manager == nil or manager.soilSystem == managerSoil and manager.soilLoadState == loadState
                and not manager._soilLoadClosed
                and (managerClass == nil or managerClass.getSoilLoadWitness == readWitness)
                and (type(readWitness) ~= "function" or readWitness(manager) == witness))
    end
end

function SoilFertilitySystem:getOrCreateField(fieldId, createIfMissing, area, canCreate)
    if not fieldId or fieldId <= 0 then return nil end

    -- Return existing field
    if self.fieldData[fieldId] then
        if canCreate ~= nil then return nil end
        -- Update area if provided (handles initial scan or later updates)
        if area and area > 0 then
            self.fieldData[fieldId].fieldArea = area
        end
        return self.fieldData[fieldId]
    end

    -- Only the guarded first scan may create rows while it is proving the
    -- initial roster. An ordinary lookup would otherwise persist its defaults.
    if not createIfMissing or canCreate == nil and holdsLazyFieldCreation(self) then return nil end

    -- MULTIPLAYER SAFETY: Only server should create new fields
    -- Clients must wait for sync to avoid desync issues with randomized initial values
    if g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer then
        if g_server == nil then
            -- Client in multiplayer - return nil and wait for server sync
            return nil
        end
    end

    local records = self.fieldData
    local canPublish = canCreate or pinLazyFieldRoster(self)

    -- Allow lazy creation (HUD-safe, server-only in multiplayer).
    -- Attempt a farmland area lookup at creation time so the correct area is used for
    -- nutrient/herbicide calculations from the very first plow or spray pass. Without
    -- this, area defaults to 1.0 ha and only corrects on first fertilizer spray.
    local confirmedArea = false
    local initialArea = area or 1.0
    local farmlandObj = g_farmlandManager and g_farmlandManager:getFarmlandById(fieldId) or nil
    if area and area > 0 then
        confirmedArea = true
    else
        -- Prefer the arable crop-polygon area over the whole farmland parcel (#719).
        local cropArea = self:_resolveCropAreaHa(fieldId)
        if cropArea then
            initialArea = cropArea
            confirmedArea = true
        elseif farmlandObj and farmlandObj.areaInHa and farmlandObj.areaInHa > 0 then
            -- Crop polygon not loaded yet: seed a sane nonzero area from the parcel but leave it
            -- UNconfirmed so the first spray/herbicide pass swaps in the real crop area.
            initialArea = farmlandObj.areaInHa
            confirmedArea = false
        end
    end

    -- Roll the starting soil profile (regional gradient + per-field noise, plus any
    -- bundled-GRLE pH override). Shared with the SoilRerollFields console command.
    local soil = self:_computeInitialSoil(fieldId, farmlandObj)
    if not canPublish() or self.fieldData ~= records or records[fieldId] ~= nil then return nil end

    records[fieldId] = {
        fieldArea = initialArea,
        _farmlandAreaConfirmed = confirmedArea,
        nitrogen      = soil.nitrogen,
        phosphorus    = soil.phosphorus,
        potassium     = soil.potassium,
        organicMatter = soil.organicMatter,
        pH            = soil.pH,
        lastCrop = nil,
        lastCrop2 = nil,
        lastCrop3 = nil,
        rotationBonusDaysLeft = 0,
        lastHarvest = 0,
        tilledSinceHarvest = false,  -- #738: any plough/cultivator/strip pass since last harvest
        noTillActive = false,        -- #738: active crop drilled into untilled residue (daily OM credit)
        fertilizerApplied = 0,
        initialized = true,
        weedPressure = 0,
        herbicideDaysLeft = 0,
        pestPressure = 0,
        insecticideDaysLeft = 0,
        diseasePressure = 0,
        fungicideDaysLeft = 0,
        activeDisease = nil,        -- DISEASE_DEFS id of the current named infection (nil = none)
        activeDiseaseSeverity = 1.0,-- cached yield-severity multiplier for activeDisease
        diseaseDiscovered = false,  -- discovery gate: an active infection stays UNKNOWN in every scout report until deliberately scouted (or revealed by a future dog / ProStaff report)
        fieldEverScouted = false,   -- CD-11: durable "this field has been scouted at least once". Server-written on the first successful scout; survives every outbreak reset (resistance history follows the ground, disease identity does not)
        lastFungicide = nil,        -- last chemical applied (for resistance / UI flavor)
        resistance = {},            -- CD-9: { [mode] = score 0..max } per-MOA resistance scores
        dryDayCount = 0,
        nutrientBuffer = {},  -- Tracks [fillTypeIndex] = litersApplied (reset daily)
        zoneData = {},        -- Sparse {cellKey → {N,P,K,pH,OM}} for per-area overlay
        coveredCells = {},    -- Legacy: kept for daily reset compat (no longer used for coverage calc)
        coveredCellCount = 0, -- Legacy: kept for daily reset compat
        totalFieldCells = 0,  -- Legacy: kept for daily reset compat
        coveredAreaHa = 0,    -- Hectares covered today (cell-dedup, reset daily)
        coverageFraction = 0, -- Fraction of field covered today (0.0–1.0)
        dailyCoverageCells = {},     -- Unique 10×10 m cells sprayed today (reset daily)
        sessionCoverageHa = 0,       -- Hectares covered this session (cell-dedup, resets on harvest)
        sessionCoverageFraction = 0, -- Derived 0.0–1.0 fraction for HUD display
        sessionCoverageCells = {},   -- Unique 10×10 m cells sprayed this session (resets on harvest)
        sessionLastProduct = nil,    -- Fill type name of last product applied this session
        compaction = 0,            -- field-average compaction 0–100 (derived from cells)
        compactionCells = {},      -- {cellKey → 0-100} per-cell compaction (10×10 m grid)
        compactionSum = 0,         -- running sum of cell values for O(1) average
        compactionTotalCells = 0,  -- total estimated field cells (set lazily from fieldArea)
        lastAlertSeason = nil, -- Season when the last critical alert fired (persisted)
    }
    local allocated = records[fieldId]
    local function mayInitialize()
        return canPublish() and self.fieldData == records and records[fieldId] == allocated
    end

    self:log("Lazy-created field %d area=%.2f ha confirmed=%s",
        fieldId, self.fieldData[fieldId].fieldArea, tostring(confirmedArea))

    -- [SF-73] A field born here freezes its N/P/K baseline at once, from its
    -- genesis scalars, before any target write can change them.
    if TargetApplication and mayInitialize() then
        TargetApplication.freezeBaseline(self.fieldData[fieldId])
    end

    -- Pre-populate zone tiles immediately so the overlay shows at full opacity
    -- as soon as a new field is created (e.g. on farmland purchase).
    if mayInitialize() then self:_prePopulateZoneData(fieldId, mayInitialize) end

    -- [SF-79 3.B] "New cultivated ground uses the frozen seed, never the later
    -- report." A field born here has its genesis pH frozen as the seed at once,
    -- and its raw-zero ground seeded from it before any write can land. The seed
    -- returns 0 when the maps are not up yet; the load-time migration in
    -- seedValueMaps catches that field later from the same frozen value.
    if type(self._seedPHFootprint) == "function" and mayInitialize() then
        local limits = SoilConstants.NUTRIENT_LIMITS
        local seed = math.max(limits.PH_MIN, math.min(limits.PH_MAX, soil.pH))
        self.fieldData[fieldId]._phSeedScalar = seed
        self:_seedPHFootprint(fieldId, seed, mayInitialize)
    end

    if mayInitialize() then return allocated end
end

-- [SF-79 3.C] Route a re-rolled field's pH through the positional writer, shared by
-- both re-rolls. A FIELD SET at the re-rolled scalar over the parcel union, then the
-- scalar is republished from the derived report so it equals the quantised map value.
-- The writer refuses off the server (UNAVAILABLE 'not-server'), matching the console
-- commands that call the re-rolls. When PositionalPH is absent nothing is painted,
-- which is what the re-roll did on this branch before (vmSeedField skips pH).
-- _phSeedScalar and _phPending are deliberately left alone: after a FIELD SET no
-- raw-zero ground is left in the union, and re-freezing the seed would change what
-- "frozen" means, which is not this item's call.
function SoilFertilitySystem:_phRerollField(fieldId, field)
    if type(self._applyPHFootprint) ~= "function" or field == nil then return nil end
    local result = self:_applyPHFootprint(fieldId, {
        operation = PositionalPH.OP_SET, scope = PositionalPH.SCOPE_FIELD,
        value = field.pH, source = 'reroll',
    })
    if type(self._phRefreshScalar) == "function" then
        self:_phRefreshScalar(fieldId)
    end
    return result
end

-- Re-roll the starting soil profile of EVERY known field using the current variation
-- logic (:_computeInitialSoil). Lets players on an existing save pick up the regional
-- variation introduced in 2.4.2.6 without starting a new game (issue #632). Resets
-- N/P/K/pH/OM and clears per-zone data so the soil maps repaint from the new averages;
-- crop history, pressures, money and progression are left untouched.
-- Returns the number of fields re-rolled.
function SoilFertilitySystem:rerollAllFields()
    local count = 0
    for fieldId, field in pairs(self.fieldData) do
        if type(fieldId) == "number" and type(field) == "table" then
            local soil = self:_computeInitialSoil(fieldId)
            field.nitrogen          = soil.nitrogen
            field.phosphorus        = soil.phosphorus
            field.potassium         = soil.potassium
            field.organicMatter     = soil.organicMatter
            field.pH                = soil.pH
            field.fertilizerApplied = 0
            -- Drop cached per-zone values and rebuild from the new field average so the
            -- overlay / minimap reflect the re-rolled profile immediately.
            field.zoneData = {}
            self:_prePopulateZoneData(fieldId)
            -- REFINED: repaint the per-pixel value maps with the re-rolled profile
            self:vmSeedField(fieldId, true)
            -- [SF-79 3.C] pH is not in vmSeedField's keys any more (the map is the
            -- chemical authority), so the re-rolled pH goes through the positional
            -- writer as a FIELD SET, the admin path's shape (:3766-3772). Without it
            -- the map kept its old pixels, the report showed the OLD mean at once,
            -- and the next pH write republished that old mean over the scalar: the
            -- re-roll was invisible and then undone. SET's band is 0..RAW_MAX, so
            -- raw-zero ground in the union is written too, which is the right
            -- outcome for "re-roll the starting soil". The scalar is then refreshed
            -- from the report so it equals the quantised map value.
            self:_phRerollField(fieldId, field)
            -- [SF-73] a re-roll is a new legitimate starting soil: the baseline
            -- is established again from it (the ordinary recovery, section 6)
            if TargetApplication then
                field._sf73Baseline, field._sf73BaselineUnavailable = nil, nil
                TargetApplication.freezeBaseline(field)
            end
            count = count + 1
        end
    end
    SoilLogger.info("rerollAllFields: re-rolled soil for %d fields", count)
    return count
end

-- B5 for rerollUnownedFields: is this NPC-managed ground (kept)? A bridge that raises
-- keeps the field too, the same fail-closed rule as the owner read. A method, not a
-- file-level local: the bench joins many src files into one chunk, and Lua 5.1 allows
-- only 200 locals in a chunk's main function.
function SoilFertilitySystem:_rerollKeepsNpcGround(fieldId)
    if not NpcSoilBridge then return false end
    local ok, isNpc = pcall(NpcSoilBridge.isNPCManaged, NpcSoilBridge, fieldId)
    return (not ok) or isNpc == true
end

-- Re-roll the starting soil profile of every field that NO farm owns, leaving owned
-- fields (and all the fertilisation work done on them) untouched. Companion to
-- rerollAllFields for players who want to vary the rest of the map after the 2.4.2.6
-- spread change without wiping the soil they built up themselves (#632).
--
-- "Unowned" means FarmlandManager:getFarmlandOwner answers NO_OWNER_FARM_ID (0), the
-- engine's answer for land nobody has bought. An id the map does not know is NOT open land
-- any more: FarmOfRecord answers notFarmland and the field is kept. It does NOT mean
-- "not owned by the farm running the command": on a multiplayer server that reading
-- re-rolled every other farm's fields along with the open land. Anything that is not a
-- clean 0 (a farm id, nil, a non-number, a getter that raises) is treated as owned and
-- kept, and an NPC-bridge lookup that raises keeps the field too. With no farmland
-- manager at all nothing can be proven unowned, so we abort.
-- A field under a STARTED contract (running, or finished and not dismissed) holds the
-- contracting farm's work and is kept (T18); an offered contract nobody started is open
-- land and is re-rolled. FarmOfRecord answers both.
-- Returns: rerolled count, skipped (owned or NPC-managed) count, list of re-rolled field
-- ids; nil, reason on abort.
function SoilFertilitySystem:rerollUnownedFields()
    local fm = g_farmlandManager
    if fm == nil or type(fm.getFarmlandOwner) ~= "function" then
        SoilLogger.warning("rerollUnownedFields: farmland manager unavailable - aborting to protect owned fields")
        return nil, "the farmland manager is not available"
    end
    if FarmOfRecord == nil then
        SoilLogger.warning("rerollUnownedFields: FarmOfRecord is not loaded - aborting to protect contract fields")
        return nil, "the farm of record is not available"
    end

    local rerolled, skipped, rerolledIds = 0, 0, {}
    for fieldId, field in pairs(self.fieldData) do
        if type(fieldId) == "number" and type(field) == "table" then
            -- T18: the farm of record decides. "none" and "offered" are land nobody works;
            -- "owned", "contract", "finished" (a contract that is not dismissed yet, its
            -- farm's applied nutrients are still on it), "notFarmland" and "unknown" are kept.
            local _, reason = FarmOfRecord.forFarmland(fieldId)
            if reason ~= FarmOfRecord.NONE and reason ~= FarmOfRecord.OFFERED then
                -- Owned by some farm (any farm, not only ours), under a started contract,
                -- or the owner could not be read: leave its soil and progress alone.
                skipped = skipped + 1
            elseif self:_rerollKeepsNpcGround(fieldId) then
                -- B5: designated NPC ground is SKIPPED, never rerolled. This
                -- protects the disease/pest reservoir history the feature exists
                -- to create.
                skipped = skipped + 1
            else
                local soil = self:_computeInitialSoil(fieldId)
                field.nitrogen          = soil.nitrogen
                field.phosphorus        = soil.phosphorus
                field.potassium         = soil.potassium
                field.organicMatter     = soil.organicMatter
                field.pH                = soil.pH
                field.fertilizerApplied = 0
                -- Drop cached per-zone values so the overlay/minimap repaint from the
                -- new field average immediately (mirrors rerollAllFields).
                field.zoneData = {}
                self:_prePopulateZoneData(fieldId)
                -- REFINED: repaint the per-pixel value maps with the re-rolled profile
                self:vmSeedField(fieldId, true)
                -- [SF-79 3.C] The re-rolled pH reaches the map (see rerollAllFields).
                self:_phRerollField(fieldId, field)
                -- [SF-73] the baseline follows the re-rolled starting soil
                if TargetApplication then
                    field._sf73Baseline, field._sf73BaselineUnavailable = nil, nil
                    TargetApplication.freezeBaseline(field)
                end
                rerolled = rerolled + 1
                rerolledIds[#rerolledIds + 1] = fieldId
            end
        end
    end
    SoilLogger.info("rerollUnownedFields: re-rolled %d unowned field(s), kept %d owned, contracted or NPC-managed", rerolled, skipped)
    return rerolled, skipped, rerolledIds
end

-- ── Zone Data Pre-Population ──────────────────────────────────────────────────

-- Maximum zone cells stored per field. Prevents unbounded memory growth and network
-- packet overflow on large/intensively-farmed fields (see markBoomCells, applyFertilizer).
local MAX_ZONE_CELLS = 1000

-- Ray-casting point-in-polygon (XZ plane). verts: array of {x, z}.
local function _isPointInPoly(px, pz, verts)
    local n = #verts
    if n < 3 then return false end
    local inside = false
    local j = n
    for i = 1, n do
        local xi, zi = verts[i].x, verts[i].z
        local xj, zj = verts[j].x, verts[j].z
        if ((zi > pz) ~= (zj > pz)) and
           (px < (xj - xi) * (pz - zi) / (zj - zi) + xi) then
            inside = not inside
        end
        j = i
    end
    return inside
end

-- Pre-populate zoneData for a single field so overlay tiles show at full opacity on load.
-- Samples the field polygon at CELL_SIZE step, clamps total cells to MAX_ZONE_CELLS.
function SoilFertilitySystem:_prePopulateZoneData(fieldId, canPopulate)
    local field = self.fieldData[fieldId]
    if not field then return end
    -- Skip if already populated (sprayer has already been active this session)
    if next(field.zoneData) ~= nil then return end

    -- Find the FS25 field object (farmland-keyed) from g_fieldManager
    local fsField = nil
    if g_fieldManager and g_fieldManager.fields then
        for _, f in ipairs(g_fieldManager.fields) do
            if f and f.farmland and f.farmland.id == fieldId then
                fsField = f
                break
            end
        end
    end
    if not fsField then return end

    -- Collect polygon vertices
    local polyNodes = fsField.polygonPoints
    local verts = {}
    if polyNodes and #polyNodes > 0 then
        for i = 1, #polyNodes do
            local nodeId = polyNodes[i]
            if nodeId and nodeId ~= 0 then
                local ok, wx, _, wz = pcall(getWorldTranslation, nodeId)
                if ok and wx then
                    table.insert(verts, {x = wx, z = wz})
                end
            end
        end
    end

    if canPopulate ~= nil and not canPopulate() then return end

    -- Fallback to centroid only if polygon unavailable
    if #verts < 3 then
        if fsField.posX and fsField.posZ then
            local zone = SoilConstants.ZONE
            local cx = math.floor(fsField.posX / zone.CELL_SIZE)
            local cz = math.floor(fsField.posZ / zone.CELL_SIZE)
            local cellKey = tostring(cx * 10000 + cz)
            field.zoneData[cellKey] = {
                N = field.nitrogen, P = field.phosphorus, K = field.potassium,
                pH = field.pH, OM = field.organicMatter,
                weedPressure = field.weedPressure or 0,
                pestPressure = field.pestPressure or 0,
                diseasePressure = field.diseasePressure or 0,
                compaction = field.compaction or 0,
                gx = cx, gz = cz,   -- [SF-19] grid coords (see pre-populate)
            }
        end
        return
    end

    -- Bounding box
    local minX, maxX = verts[1].x, verts[1].x
    local minZ, maxZ = verts[1].z, verts[1].z
    for i = 2, #verts do
        if verts[i].x < minX then minX = verts[i].x end
        if verts[i].x > maxX then maxX = verts[i].x end
        if verts[i].z < minZ then minZ = verts[i].z end
        if verts[i].z > maxZ then maxZ = verts[i].z end
    end

    local zone = SoilConstants.ZONE
    local step = zone.CELL_SIZE  -- 10 m baseline

    -- Adaptive coarsening: if estimated cell count exceeds MAX_ZONE_CELLS, widen step
    local bboxW = maxX - minX
    local bboxH = maxZ - minZ
    local estCells = math.ceil(bboxW / step) * math.ceil(bboxH / step)
    if estCells > MAX_ZONE_CELLS then
        -- Scale step up so total fits, with a generous multiplier
        step = step * math.ceil(math.sqrt(estCells / MAX_ZONE_CELLS))
    end

    -- Snapshot current field-average values once (avoids repeated table lookups)
    local fN  = field.nitrogen
    local fP  = field.phosphorus
    local fK  = field.potassium
    local fPH = field.pH
    local fOM = field.organicMatter
    local fW  = field.weedPressure or 0
    local fPe = field.pestPressure or 0
    local fD  = field.diseasePressure or 0
    local fC  = field.compaction or 0

    local count = 0
    local startX = minX + step * 0.5
    local startZ = minZ + step * 0.5
    local x = startX
    while x <= maxX and count < MAX_ZONE_CELLS do
        local z = startZ
        while z <= maxZ and count < MAX_ZONE_CELLS do
            if _isPointInPoly(x, z, verts) then
                local cx2 = math.floor(x / zone.CELL_SIZE)
                local cz2 = math.floor(z / zone.CELL_SIZE)
                local cellKey = tostring(cx2 * 10000 + cz2)
                if not field.zoneData[cellKey] then
                    field.zoneData[cellKey] = {
                        N = fN, P = fP, K = fK,
                        pH = fPH, OM = fOM,
                        weedPressure = fW,
                        pestPressure = fPe,
                        diseasePressure = fD,
                        compaction = fC,
                        -- [SF-19] GRID COORDS kept on the cell so the spatial
                        -- pressure pass can recover world positions WITHOUT
                        -- decoding the cell key (the key is not safely
                        -- invertible for negative coordinates). Live grid
                        -- arithmetic only.
                        gx = cx2,
                        gz = cz2,
                    }
                    count = count + 1
                end
            end
            z = z + step
        end
        x = x + step
    end

    SoilLogger.debug("Pre-populated zone data: field %d, %d cells (step=%.0fm)", fieldId, count, step)
end

--- Re-stamp the per-cell overlay (zoneData) to the field's CURRENT average N/P/K/pH/OM.
--- Used after an admin "set field state" so the in-game map overlay reflects the change
--- immediately. The HUD reads field-average values live, but the map overlay reads the
--- per-cell zoneData written during the last spray pass, so without this the map kept
--- showing the pre-change values until the next fertiliser pass (#661).
---@param fieldId number
function SoilFertilitySystem:refreshFieldOverlay(fieldId)
    local field = self.fieldData and self.fieldData[fieldId]
    if not field then return end
    field.zoneData = field.zoneData or {}

    -- REFINED: an admin override sets the field-average, so repaint the field
    -- polygon uniformly on the per-pixel value maps (per-pixel variation from
    -- earlier partial passes is intentionally flattened, matching old behaviour).
    if self:vmAvailable() then
        local verts = self:_getFieldPolyVerts(fieldId, field)
        if verts then
            self.valueMaps:paintPolygon("nitrogen",      verts, field.nitrogen)
            self.valueMaps:paintPolygon("phosphorus",    verts, field.phosphorus)
            self.valueMaps:paintPolygon("potassium",     verts, field.potassium)
            -- [SF-79] The admin override sets a pH value through the writer (SET),
            -- not a direct display repaint; a report never paints chemical pH.
            if type(self._applyPHFootprint) == "function" then
                self:_applyPHFootprint(fieldId, {
                    operation = PositionalPH.OP_SET, scope = PositionalPH.SCOPE_FIELD,
                    value = field.pH, source = 'admin',
                })
            else
                self.valueMaps:paintPolygon("pH", verts, field.pH)
            end
            self.valueMaps:paintPolygon("organicMatter", verts, field.organicMatter)
            -- Display layers repaint to the new field state too
            local disp = self:_vmDisplayValues(field, fieldId)
            for key, v in pairs(disp) do
                self.valueMaps:paintPolygon(key, verts, v)
            end
            field._vmDisp = disp
            field._vmPend = nil   -- pending drifts are baked into the repaint
            local minimapLayer = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
            if minimapLayer then minimapLayer:markDirty() end
        end
    end

    -- Legacy zoneData path (fallback overlay + old-save compatibility)
    if next(field.zoneData) == nil then
        self:_prePopulateZoneData(fieldId)
        return
    end
    for _, cell in pairs(field.zoneData) do
        cell.N  = field.nitrogen
        cell.P  = field.phosphorus
        cell.K  = field.potassium
        cell.pH = field.pH
        cell.OM = field.organicMatter
    end
end

-- Pre-populate zone data for ALL loaded fields that have empty zoneData.
-- Called once after loadSoilData() so overlay tiles are visible from session start.
function SoilFertilitySystem:prePopulateAllZoneData()
    if not (g_fieldManager and g_fieldManager.fields) then return end
    local count = 0
    for fieldId in pairs(self.fieldData) do
        self:_prePopulateZoneData(fieldId)
        count = count + 1
    end
    SoilLogger.info("Zone data pre-population complete: %d field(s) processed", count)
end

-- =========================================================
-- REFINED: per-pixel value map integration (SoilValueMaps)
-- =========================================================

-- fieldData keys mirrored into value maps (compaction has its own write path)
-- [SF-79] pH is deliberately NOT here: the pH value map is written positionally
-- through PositionalPH's writer, and the scalar replay below would repaint the
-- whole field from a field average (the shortcut SF-79 retires).
local VM_NUTRIENT_KEYS = { "nitrogen", "phosphorus", "potassium", "organicMatter" }

-- REFINED: field-level display layers rendered per-pixel. Values come from
-- fieldData scalars / computed values; kept current by _vmMirrorDisplayTick.
local VM_DISPLAY_KEYS = { "weedPressure", "pestPressure", "diseasePressure", "urgency", "yieldEfficiency" }

-- Within-field seeding variation per layer (semantic units, +/-)
local VM_SEED_SPREAD = {
    nitrogen      = 6.0,
    phosphorus    = 5.0,
    potassium     = 5.0,
    pH            = 0.18,
    organicMatter = 0.5,
    compaction    = 0,
}

-- SF-20 RELIEF WEIGHT: seed one nutrient layer. Organic matter is painted from
-- the field's own terrain relief (low ground is richer); every other layer keeps
-- the cosmetic Perlin spread. Relief REPLACES the spread only where relief
-- exists - on a field flatter than the guard, seedPolygonByRelief declines and
-- this falls through to exactly today's behaviour.
--
-- Organic matter is the ONE property where a static terrain-derived deviation is
-- honest. Nitrogen here is plant-available N, a seasonal weather-driven
-- quantity, not a landscape-structural one: do NOT extend this to N/P/K/pH.
local function vmSeedNutrient(vm, key, verts, baseValue, spread)
    if key == "organicMatter" and baseValue and baseValue > 0 then
        local relief = SoilConstants.RELIEF
        -- Guarded on the method as well as the constants: seeding must degrade
        -- to the existing path on any value-maps object that predates SF-20
        -- rather than take a field's seeding down with it.
        if relief and vm.seedPolygonByRelief then
            local amplitude = baseValue * relief.AMPLITUDE_FRACTION * relief.AGRONOMY_SCALE
            if amplitude >= (relief.MIN_AMPLITUDE or 0)
               and vm:seedPolygonByRelief(key, verts, baseValue, amplitude) then
                return
            end
        end
    end
    vm:seedPolygon(key, verts, baseValue, spread)
end

--- True when the per-pixel value maps are usable.
function SoilFertilitySystem:vmAvailable()
    return self.valueMaps ~= nil and self.valueMaps.available
end

--- [SF-14] True when the captured per-cell `yieldEfficiency` layer owns the
--- value-map layer, i.e. the zone-yield capture is live. When true, the
--- field-average display mirror and seed must NOT write `yieldEfficiency`
--- (the captured per-cell truth is the layer's content; a uniform stamp or
--- whole-field delta would flatten it back to a display average). Fail-open:
--- no subsystem = not owned = the display stamp stays today's behaviour.
function SoilFertilitySystem:_zoneYieldOwnsYieldLayer()
    local zy = g_SoilFertilityManager and g_SoilFertilityManager.zoneYield
    if zy == nil or type(zy.isLive) ~= 'function' then return false end
    local ok, live = pcall(function() return zy:isLive() end)
    if not ok then return false end
    return live == true
end

-- Seed this layer? Skips layers restored from savegame files (their pixel
-- data is newer/finer than anything re-derivable from field averages).
local function vmShouldSeed(vm, key, force)
    if force then return true end
    local entry = vm:getLayerEntry(key)
    return entry ~= nil and not entry.loaded
end

--- Discovery gate for the display layers: an active infection stays invisible on
--- EVERY painted surface (the disease map, the urgency map, and via the mirror
--- the MP-synced client picture) until the field is scouted. Unscouted ground now
--- paints a uniform UNKNOWN marker (the reserved DMV state 1), not clean green, so
--- an unscouted infected field and an unscouted clean field are indistinguishable
--- yet neither pretends to be healthy (Unscouted Indicator). Returns the UNKNOWN
--- sentinel (< 0) for unscouted ground so the paint path floors it to UNKNOWN_RAW;
--- callers that need a number clamp it to 0 (it never counts as trouble). When the
--- disease system is OFF there is nothing to hide, so it falls back to clean (0).
--- This protects the scouting economy the same way the disease HUD self-gates on
--- diseaseDiscovered. Pest has no discovery concept, so it is not gated.
function SoilFertilitySystem:_vmShownDiseasePressure(field)
    if not field.diseaseDiscovered then
        if self.settings and self.settings.diseasePressure then
            return SoilValueMaps.UNKNOWN_VALUE   -- sentinel < 0 -> painted as UNKNOWN
        end
        return 0
    end
    return field.diseasePressure or 0
end

--- Field-average urgency (mirrors getFieldUrgency without the full getFieldInfo
--- status computation - used for the display mirroring, a few fields per tick).
--- [#1196] With `fieldId`, each N/P/K deficit is against the field's need level
--- (nutrientNeedLevels: the standing crop's yield threshold), as getFieldUrgency; a
--- call without an id, or a nil level, keeps 50. With an id it reads the field centre
--- (_readLiveCrop), so it is no longer a pure function of the record.
--- [#1192] With `fieldId`, no N deficit while soybean or pea stands there (the same
--- field read getFieldInfo makes); a call without an id keeps the N term.
function SoilFertilitySystem:_vmComputeUrgency(field, fieldId)
    local thresh = (SoilConstants.YIELD_SENSITIVITY and SoilConstants.YIELD_SENSITIVITY.OPTIMAL_THRESHOLD) or 70
    local lv = fieldId ~= nil and self:nutrientNeedLevels(fieldId, field) or {}
    local nExempt = fieldId ~= nil and self:isNitrogenExemptNow(fieldId)
    local function def(v, level) level = level or thresh; return math.max(0, level - (v or 0)) / level end
    local nDef = nExempt and 0 or def(field.nitrogen, lv.N)
    local pDef = def(field.phosphorus, lv.P)
    local kDef = def(field.potassium, lv.K)
    local phOpt = 6.5
    local phMin = (SoilConstants.NUTRIENT_LIMITS and SoilConstants.NUTRIENT_LIMITS.PH_MIN) or 5.0
    local phDef = math.max(0, phOpt - (field.pH or phOpt)) / (phOpt - phMin)
    local weedDef    = (field.weedPressure    or 0) / 100
    local pestDef    = (field.pestPressure    or 0) / 100
    local diseaseDef = math.max(0, self:_vmShownDiseasePressure(field)) / 100
    return math.min(100, ((nDef + pDef + kDef + phDef + weedDef + pestDef + diseaseDef) / 7) * 100)
end

--- Current semantic values of the five display layers for a field.
---@param fieldId number|nil  #1196 and #1192: the urgency needs it to read the standing crop
function SoilFertilitySystem:_vmDisplayValues(field, fieldId)
    return {
        weedPressure    = field.weedPressure    or 0,
        pestPressure    = field.pestPressure    or 0,
        diseasePressure = self:_vmShownDiseasePressure(field),
        urgency         = self:_vmComputeUrgency(field, fieldId),
        yieldEfficiency = field.yieldEfficiency or 100,
    }
end

--- Seed one field's polygon into the value maps.
--- Priority: migrate the legacy per-cell zoneData when it carries nutrient
--- values (old saves keep their sub-field detail), otherwise paint the field
--- averages with Perlin within-field variation. Layers restored from the
--- savegame files are left untouched (per-layer gating), so adding new
--- layers to an existing refined save seeds only the missing ones.
---@param force boolean|nil  Repaint even when a layer was loaded from savegame
function SoilFertilitySystem:vmSeedField(fieldId, force)
    if not self:vmAvailable() then return end
    local field = self.fieldData[fieldId]
    if not field then return end

    local vm = self.valueMaps
    local verts = self:_getFieldPolyVerts(fieldId, field)
    if not verts then return end

    -- Migration path: old-save zoneData cells carry per-cell N values
    local migrated = false
    if not force and field.zoneData and next(field.zoneData) ~= nil
       and vmShouldSeed(vm, "nitrogen", force) then
        local zone = SoilConstants.ZONE
        -- Only migrate when at least one cell differs from the field average -
        -- uniform zoneData carries no information the seeded noise wouldn't.
        for _, cell in pairs(field.zoneData) do
            -- N==0 is the "pressure-only cell" placeholder, not a real reading
            if cell.N and cell.N > 0 and math.abs(cell.N - (field.nitrogen or 0)) > 0.5 then
                migrated = true
                break
            end
        end
        if migrated then
            -- Base fill first so gaps between stamped cells are covered.
            -- [SF-20] The OM base fill is relief-painted; the legacy per-cell
            -- stamp below then lands ON TOP of it, so a migrated save's real
            -- stored soil always beats the derived relief picture and only the
            -- gaps between stamped cells take the terrain-true fill.
            for _, key in ipairs(VM_NUTRIENT_KEYS) do
                if vmShouldSeed(vm, key, force) then
                    vmSeedNutrient(vm, key, verts, field[key]
                        or SoilConstants.FIELD_DEFAULTS[key], VM_SEED_SPREAD[key])
                end
            end
            -- Recover each legacy cell's world position by ENCODING grid
            -- positions to keys, never DECODING the key. The legacy key
            -- cx*10000+cz is not invertible once a coordinate is negative (cell
            -- (2,-5) encodes to 19995 and a naive decode reads it back as
            -- (1,9995)), and FS25 maps are origin-centred so roughly half of any
            -- real field's cells carry a negative component. Decoding therefore
            -- paints those cells at the wrong world position on first load of a
            -- migrated save. Walking the field polygon and encoding each position
            -- is always safe (position -> key is the same map the store used).
            local half = zone.CELL_SIZE * 0.5
            local cs   = zone.CELL_SIZE
            local minX, maxX = verts[1].x, verts[1].x
            local minZ, maxZ = verts[1].z, verts[1].z
            for i = 2, #verts do
                local vx, vz = verts[i].x, verts[i].z
                if vx < minX then minX = vx end
                if vx > maxX then maxX = vx end
                if vz < minZ then minZ = vz end
                if vz > maxZ then maxZ = vz end
            end
            local cxMin, cxMax = math.floor(minX / cs), math.floor(maxX / cs)
            local czMin, czMax = math.floor(minZ / cs), math.floor(maxZ / cs)
            local budget = 100000   -- safety valve against a degenerate bbox
            for cx = cxMin, cxMax do
                for cz = czMin, czMax do
                    budget = budget - 1
                    if budget < 0 then break end
                    local cell = field.zoneData[tostring(cx * 10000 + cz)]
                    if cell then
                        local wx = (cx + 0.5) * cs
                        local wz = (cz + 0.5) * cs
                        if _isPointInPoly(wx, wz, verts) then
                            if cell.N  and cell.N  > 0   then vm:writeValueAtWorld("nitrogen",      wx, wz, cell.N,  half) end
                            if cell.P  and cell.P  > 0   then vm:writeValueAtWorld("phosphorus",    wx, wz, cell.P,  half) end
                            if cell.K  and cell.K  > 0   then vm:writeValueAtWorld("potassium",     wx, wz, cell.K,  half) end
                            if cell.pH and cell.pH > 5.0 then vm:writeValueAtWorld("pH",            wx, wz, cell.pH, half) end
                            if cell.OM and cell.OM > 0   then vm:writeValueAtWorld("organicMatter", wx, wz, cell.OM, half) end
                            if cell.compaction and cell.compaction > 0 and vmShouldSeed(vm, "compaction", force) then
                                vm:writeValueAtWorld("compaction", wx, wz, cell.compaction, half)
                            end
                        end
                    end
                end
                if budget < 0 then break end
            end
            SoilLogger.debug("ValueMaps: field %d migrated from zoneData cells", fieldId)
        end
    end

    if not migrated then
        for _, key in ipairs(VM_NUTRIENT_KEYS) do
            if vmShouldSeed(vm, key, force) then
                vmSeedNutrient(vm, key, verts, field[key]
                    or SoilConstants.FIELD_DEFAULTS[key], VM_SEED_SPREAD[key])
            end
        end
        if (field.compaction or 0) > 0 and vmShouldSeed(vm, "compaction", force) then
            vm:paintPolygon("compaction", verts, field.compaction)
        end
    end

    -- REFINED display layers: uniform field paint (rawFloor keeps zero-pressure
    -- fields visible as the "good" colour state). The mirror keeps them current.
    -- [SF-14] The captured per-cell yieldEfficiency layer is NOT seeded from the
    -- field-average stamp: it carries captured truth only, written by the
    -- zone-yield capture pass (and restored from the savegame file).
    local disp = self:_vmDisplayValues(field, fieldId)
    local yieldOwned = self:_zoneYieldOwnsYieldLayer()
    for _, key in ipairs(VM_DISPLAY_KEYS) do
        if key ~= "yieldEfficiency" or not yieldOwned then
            if vmShouldSeed(vm, key, force) then
                vm:paintPolygon(key, verts, disp[key])
            end
        end
    end
    field._vmDisp = disp   -- prime the mirror cache
end

--- Paint a field's organic certification state (0 conventional / 1 in-transition /
--- 2 certified) into the ephemeral organicStatus value-map layer. Conventional
--- encodes to a transparent DMV state, so a conventional field reads as no-data.
--- Rebuilt from field.organic, never persisted; the value-map join sync carries it
--- to clients. No-op when the value maps are unavailable.
function SoilFertilitySystem:paintOrganicStatus(fieldId, field)
    if not self:vmAvailable() then return end
    field = field or (self.fieldData and self.fieldData[fieldId])
    if not field then return end
    local stateInt = 0
    if field.organic and OrganicCertification then
        stateInt = OrganicCertification.encodeState(field.organic.state)
    end
    local verts = self:_getFieldPolyVerts(fieldId, field)
    if verts then
        self.valueMaps:paintPolygon("organicStatus", verts, stateInt)
    end
end

--- Seed ALL fields into the value maps. Called once after loadSoilData.
--- Per-layer gating: layers restored from savegame files keep their pixels;
--- only missing/new layers are painted.
function SoilFertilitySystem:seedValueMaps(force)
    if not self:vmAvailable() then return end
    local function establishGrowthReadBaseline()
        local vm = self.valueMaps
        if g_server ~= nil and self.fieldsScanPending ~= true and self._fieldScanState == nil
            and type(self.fieldData) == "table" and type(vm) == "table"
            and type(vm.establishGrowthInputRevisions) == "function" then
            -- Initial legacy reads happen before the later viability pass. Establish
            -- the same session-local mutation witness only after the ordinary field
            -- scan and all value-map seeding have completed; writes after this point
            -- continue to advance it through the existing public mutation hooks.
            vm:establishGrowthInputRevisions()
        end
    end
    -- organicStatus is ephemeral (never persisted); rebuild it from each field's
    -- organic state on every load so an already-certified field renders on first
    -- load, even when the persisted layers were all restored and seeding is skipped.
    for fieldId, field in pairs(self.fieldData) do
        self:paintOrganicStatus(fieldId, field)
    end
    -- [SF-79 3.B] pH is NOT in VM_NUTRIENT_KEYS (the map is the chemical
    -- authority, f9e3db4a), so nothing below seeds it, and until this ran nothing
    -- did: on any save created after f9e3db4a the pH layer stayed raw zero, the
    -- writer skipped it (every band starts at RAW_MIN), the report was EMPTY and
    -- pH read UNAVAILABLE. The migration runs BEFORE the all-layers-restored
    -- return because it is per-layer and preservation-first: band [0,0] fills
    -- only unwritten ground, so a restored layer gets its holes filled and a
    -- missing layer is recovered whole. One info line per call, never per field.
    if type(self._migratePH) == "function" then
        local phEntry = self.valueMaps.getLayerEntry and self.valueMaps:getLayerEntry(PositionalPH.PH_LAYER)
        local phRestored = phEntry ~= nil and phEntry.loaded == true
        local fields, polys, fromSeed, fromGenesis = 0, 0, 0, 0
        for fieldId in pairs(self.fieldData) do
            fields = fields + 1
            local written, source = self:_migratePH(fieldId)
            if written and written > 0 then
                polys = polys + written
                if source == 'seed' then fromSeed = fromSeed + 1
                elseif source == 'genesis' then fromGenesis = fromGenesis + 1 end
            end
        end
        -- "processed", not "seeded": setPolygonWhere reports success, never a changed-pixel
        -- count, so on a fully seeded save every polygon is processed and none changes.
        SoilLogger.info("[SF-79] pH seed: layer restored=%s, %d field(s), %d polygon(s) processed in band [0,0] (unwritten ground only; %d from a frozen seed, %d from genesis)",
            tostring(phRestored), fields, polys, fromSeed, fromGenesis)
    end
    if self.valueMaps.loadedFromSave and not force then
        establishGrowthReadBaseline()
        SoilLogger.info("ValueMaps: all layers restored from savegame - seeding skipped")
        return
    end
    local count = 0
    for fieldId in pairs(self.fieldData) do
        self:vmSeedField(fieldId, force)
        count = count + 1
    end
    establishGrowthReadBaseline()
    SoilLogger.info("ValueMaps: seeded %d field(s)%s", count, force and " (forced)" or "")
end

-- ── REFINED: display layer mirroring ─────────────────────

-- Fields checked per mirror slice, and ms between slices.
local VM_MIRROR_FIELDS_PER_TICK = 3
local VM_MIRROR_INTERVAL_MS     = 250
-- Minimum semantic change (units of 0-100) before an engine op is issued.
local VM_MIRROR_EPSILON         = 0.5

--- Mirror one field's display values onto the value maps as uniform
--- whole-field shifts (preserves any local detail e.g. strip-till lanes).
function SoilFertilitySystem:_vmMirrorDisplayField(fieldId, field)
    local prev = field._vmDisp
    if not prev then
        prev = self:_vmDisplayValues(field, fieldId)
        field._vmDisp = prev
        return
    end
    local cur = self:_vmDisplayValues(field, fieldId)
    local verts
    local changed = false
    local yieldOwned = self:_zoneYieldOwnsYieldLayer()
    for _, key in ipairs(VM_DISPLAY_KEYS) do
        -- [SF-14] The captured per-cell yieldEfficiency layer is NOT a display
        -- mirror surface while the zone-yield capture is live: a whole-field
        -- delta toward the field-average stamp would flatten the captured
        -- per-cell truth. The layer then carries captured truth only.
        if key == "yieldEfficiency" and yieldOwned then
            prev[key] = cur[key]
        else
        -- Unscouted<->scouted disease is a state switch (the UNKNOWN sentinel <-> a
        -- real pressure), not a smooth delta, so repaint that field's disease layer
        -- absolutely rather than applying a bogus raw delta across the reserved band.
        if key == "diseasePressure" and (cur[key] < 0) ~= (prev[key] < 0) then
            verts = verts or self:_getFieldPolyVerts(fieldId, field)
            if not verts then return end
            self.valueMaps:paintPolygon(key, verts, cur[key])
            prev[key] = cur[key]
            changed = true
        else
            local delta = cur[key] - prev[key]
            if math.abs(delta) >= VM_MIRROR_EPSILON then
                verts = verts or self:_getFieldPolyVerts(fieldId, field)
                if not verts then return end
                local applied = self.valueMaps:applyDeltaToPolygon(key, verts, delta)
                if applied ~= 0 then
                    prev[key] = prev[key] + applied
                    changed = true
                end
            end
        end
        end  -- yieldEfficiency && yieldOwned skip
    end
    if changed then
        local minimapLayer = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
        if minimapLayer then minimapLayer:markDirty() end
    end
end

--- Round-robin slice driven from update(dt).
function SoilFertilitySystem:_vmMirrorDisplayTick(dt)
    if not self:vmAvailable() then return end
    if g_server == nil then return end   -- clients receive map sync, not local sim

    self._vmMirrorTimer = (self._vmMirrorTimer or 0) + dt
    if self._vmMirrorTimer < VM_MIRROR_INTERVAL_MS then return end
    self._vmMirrorTimer = 0

    if not self._vmMirrorList or self._vmMirrorCursor == nil
       or self._vmMirrorCursor >= #self._vmMirrorList then
        -- Rebuild the field id list and restart the sweep
        local list = {}
        for fieldId in pairs(self.fieldData) do list[#list + 1] = fieldId end
        self._vmMirrorList   = list
        self._vmMirrorCursor = 0
    end

    local list = self._vmMirrorList
    local cursor = self._vmMirrorCursor
    local n = #list
    local slice = 0
    while slice < VM_MIRROR_FIELDS_PER_TICK and cursor < n do
        cursor = cursor + 1
        slice = slice + 1
        local fieldId = list[cursor]
        local field = self.fieldData[fieldId]
        if field then
            self:_vmMirrorDisplayField(fieldId, field)
        end
    end
    self._vmMirrorCursor = cursor
end

--- Snapshot the field-average nutrient values before a simulation step.
function SoilFertilitySystem:_vmSnapshotField(field)
    if not self:vmAvailable() then return nil end
    return {
        nitrogen      = field.nitrogen,
        phosphorus    = field.phosphorus,
        potassium     = field.potassium,
        pH            = field.pH,
        organicMatter = field.organicMatter,
    }
end

--- Diff the field against a snapshot and queue the per-key deltas as uniform
--- whole-field shifts on the value maps. Deltas below one raw map step
--- accumulate in field._vmPend until they are large enough to apply, so slow
--- daily drifts are never lost to quantisation.
function SoilFertilitySystem:_vmNutrientDeltas(field, snap)
    local deltas = {}
    for _, key in ipairs(VM_NUTRIENT_KEYS) do
        local before = snap[key]
        local after  = field[key]
        if before ~= nil and after ~= nil and after ~= before then
            deltas[key] = after - before
        end
    end
    return deltas
end

-- The fine daily compiler consumes N/P/K only. Organic matter retains its
-- existing independent route until the organic authority also cuts over.
function SoilFertilitySystem:_vmDailyNutrientInputs(field, snap)
    local npk = self:_vmNutrientDeltas(field, snap)
    local organic = npk.organicMatter
    npk.organicMatter = nil
    return npk, organic
end

local function dailyOwnership(soil, fieldId)
    local revision = soil._dailyNpkOwnership
    return revision and revision[fieldId] or false
end

function SoilFertilitySystem:_vmApplySnapshotDeltas(fieldId, field, snap)
    if not snap or not self:vmAvailable() then return end
    for _, key in ipairs(VM_NUTRIENT_KEYS) do
        local before = snap[key]
        local after  = field[key]
        if before ~= nil and after ~= nil and after ~= before then
            self:_vmQueueFieldDelta(field, key, after - before)
        end
    end
    self:_vmFlushFieldDeltas(fieldId, field)
end

function SoilFertilitySystem:_finishDailyInputObservation(completed)
    local legacyBatch = self._legacyDailyBatch
    self._legacyDailyBatch = nil
    if completed and legacyBatch ~= nil and legacyBatch.ownsFence
        and self._dailyBatchFields == legacyBatch.fields and self._dailyBatchMembers == legacyBatch.members
        and legacyBatch.completed == #legacyBatch.fields
        and self._legacyDailyNpkIncomplete == legacyBatch.firstDay then
        self._legacyDailyNpkIncomplete = nil
    end
    local observation = self._dailyInputObservation
    self._dailyInputObservation = nil
    if observation == nil then return end
    if completed then observation.finish() else observation.discard() end
end

function SoilFertilitySystem:_vmQueueFieldDelta(field, key, delta)
    if delta == 0 then return end
    if not field._vmPend then field._vmPend = {} end
    field._vmPend[key] = (field._vmPend[key] or 0) + delta
end

function SoilFertilitySystem:_vmFlushFieldDeltas(fieldId, field)
    local pend = field._vmPend
    if not pend or not self:vmAvailable() then return end
    local verts = self:_getFieldPolyVerts(fieldId, field)
    if not verts then return end
    for key, delta in pairs(pend) do
        if delta ~= 0 then
            local applied = self.valueMaps:applyDeltaToPolygon(key, verts, delta)
            if applied ~= 0 then
                pend[key] = delta - applied
            end
        end
    end
end

-- Keep the daily NPK inputs private until the admitted layers finish. An
-- interrupted effect cannot leak residual daily work to an ordinary flush.
function SoilFertilitySystem:_vmFlushGuardedDailyNutrients(fieldId, field, deltas, authority, carryScope)
    local maps = self.valueMaps
    local apply = maps and maps.applyDeltaToPolygon
    local fieldData = self.fieldData
    if type(apply) ~= "function" or type(fieldData) ~= "table" or type(carryScope) ~= "function" then return false end
    local verts = self:_getFieldPolyVerts(fieldId, field)
    local function mapsCurrent()
        return self.fieldData == fieldData and fieldData[fieldId] == field
            and self.valueMaps == maps and maps.applyDeltaToPolygon == apply
    end
    local function current()
        return authority() and mapsCurrent()
    end
    if not mapsCurrent() then return false end
    local pending = field._vmPend
    local organic = pending and pending.organicMatter or 0
    if verts ~= nil and organic ~= 0 then
        pending.organicMatter = nil
        local applied = apply(maps, "organicMatter", verts, organic)
        self:_vmQueueFieldDelta(field, "organicMatter", organic - applied)
    end
    if not current() then return false end

    local byField = self._legacyDailyRemainders
    local carry = byField and byField[field]
    if carry ~= nil and not carry.current() then return false end
    local earned = carry and carry.values or {}
    local function keepRemainder(values)
        if next(values) == nil then
            if byField ~= nil then byField[field] = nil end
            return
        end
        if byField == nil then
            byField = setmetatable({}, { __mode = "k" })
            self._legacyDailyRemainders = byField
        end
        byField[field] = { values = values, current = carryScope }
    end
    if verts == nil then
        for key, delta in pairs(deltas) do
            local total = (earned[key] or 0) + delta
            earned[key] = total ~= 0 and total or nil
        end
        keepRemainder(earned)
        return true
    end

    local remaining, ph = {}, 0
    local checkpoint = self._dailyFieldInFlight and self._dailyFieldUnresolved
    local effects
    if checkpoint and checkpoint.fieldId == fieldId and checkpoint.nutrientEffects == nil then
        effects = {}
        checkpoint.nutrientEffects = effects
    end
    for _, key in ipairs({ "nitrogen", "phosphorus", "potassium", "pH" }) do
        if not current() then return false end
        pending = field._vmPend
        local delta = (pending and pending[key] or 0) + (earned[key] or 0) + (deltas[key] or 0)
        if pending ~= nil then pending[key] = nil end
        earned[key] = nil
        if delta ~= 0 then
            local evidence = { requested = delta }
            if effects ~= nil then effects[key] = evidence end
            local applied, outcome, blocks = apply(maps, key, verts, delta, nil, current)
            evidence.outcome, evidence.blocks = outcome, blocks
            if type(applied) ~= "number" or not (applied > -math.huge and applied < math.huge) then return false end
            if outcome == "APPLIED" then
                evidence.applied = applied
            elseif applied ~= 0 or (outcome ~= "BELOW_STEP" and outcome ~= "DEFERRED") then
                return false
            end
            local residual = delta - applied
            if key == "pH" then ph = residual
            elseif residual ~= 0 then remaining[key] = residual end
        end
    end
    if not current() then return false end
    keepRemainder(remaining)
    self:_vmQueueFieldDelta(field, "pH", ph)
    return true
end

--- Local read-modify-write bump around a work position (residue/amendment
--- incorporation at the tillage tool). deltas = {nitrogen=dN, ...}.
-- [SF-934] Teleport guard for the tillage sweep, in multiples of the worked line
-- length: a jump farther than this never spans a quad, it seeds a fresh strip.
SoilFertilitySystem.TILLAGE_TELEPORT_FACTOR = 3.0

--- [SF-934] The parallelogram vmLocalBump paints this tick, plus the anchor
--- bookkeeping behind it. Split out so every write inside ONE tick shares ONE
--- footprint: cultivation bumps residue and then oxidation bumps OM in the same
--- tick, and a second call that reseeded would concentrate its delta onto a thin
--- strip while the first spread over the full swept quad. The per-tick cache keeps
--- both on the same ground, which is also what physically happened.
---@param fieldId number|nil  anchors are keyed per field so a pass never links fields
---@return table|nil  { sx, sz, wx, wz, hx, hz, areaM2 }, or nil when nothing to paint
function SoilFertilitySystem:_tillageQuad(fieldId, ax, az, bx, bz, lineLen)
    local nowMs = (g_currentMission and g_currentMission.time) or 0
    local cached = self._vmTillQuad
    if cached ~= nil and cached.time == nowMs and cached.fieldId == fieldId
        and cached.ax == ax and cached.az == az and cached.bx == bx and cached.bz == bz then
        return cached.quad
    end

    local anchors = self._vmTillAnchors
    if anchors == nil then anchors = {}; self._vmTillAnchors = anchors end
    local anchor = (fieldId ~= nil) and anchors[fieldId] or nil

    local sx, sz, wx, wz, hx, hz, areaM2

    if anchor ~= nil then
        -- Tip-swap guard: the work-area node pair can arrive in either order from one
        -- tick to the next, so pair each tip with whichever anchor tip it is nearer.
        -- Without it a swapped pair folds the quad into a bow tie and the paint dies.
        local dxS = (ax - anchor.ax) + (bx - anchor.bx)
        local dzS = (az - anchor.az) + (bz - anchor.bz)
        local dxW = (ax - anchor.bx) + (bx - anchor.ax)
        local dzW = (az - anchor.bz) + (bz - anchor.az)
        local travX, travZ
        if (dxW * dxW + dzW * dzW) < (dxS * dxS + dzS * dzS) then
            travX, travZ = dxW * 0.5, dzW * 0.5
        else
            travX, travZ = dxS * 0.5, dzS * 0.5
        end
        local travel = math.sqrt(travX * travX + travZ * travZ)
        if travel < 0.05 or travel > lineLen * SoilFertilitySystem.TILLAGE_TELEPORT_FACTOR then
            anchor = nil   -- standing still, or a teleport: seed, never span the gap
        else
            -- Quad between the previously worked line (base) and this one (travel edge).
            sx, sz = anchor.ax, anchor.az
            wx, wz = anchor.bx, anchor.bz
            hx, hz = ax, az
            areaM2 = math.abs((wx - sx) * (hz - sz) - (wz - sz) * (hx - sx))
        end
    end

    if anchor == nil then
        -- Seed: a thin strip centred on the current worked line.
        local ux, uz = -(bz - az) / lineLen, (bx - ax) / lineLen
        local h = math.max(0.5, lineLen * 0.02)
        sx, sz = ax - ux * h, az - uz * h
        wx, wz = bx - ux * h, bz - uz * h
        hx, hz = ax + ux * h, az + uz * h
        areaM2 = lineLen * (h * 2)
    end

    if areaM2 == nil or areaM2 <= lineLen * 0.02 then return nil end

    local quad = { sx = sx, sz = sz, wx = wx, wz = wz, hx = hx, hz = hz, areaM2 = areaM2 }
    if fieldId ~= nil then
        anchors[fieldId] = { ax = ax, az = az, bx = bx, bz = bz }
    end
    self._vmTillQuad = { time = nowMs, fieldId = fieldId,
                         ax = ax, az = az, bx = bx, bz = bz, quad = quad }
    return quad
end

--- Paint one tillage / sowing tick's deltas into the value maps ADDITIVELY, along
--- the strip the implement actually worked.
---
--- [SF-934] The old body called SoilValueMaps:addValueAtWorld, which despite the
--- name is a read-modify-SET. It sampled ONE pixel under the implement root, added
--- the delta, then stamped that single result flat across a CELL_SIZE square,
--- replacing every other pixel in the square with whatever the sampled pixel held.
--- The square is wider than most implements, so neighbouring passes overlap and each
--- pass copied its own sampled pixel over the overlap. Driving back down the same
--- track sampled a different neighbour, so an unchanged POSITIVE delta could stamp
--- the square DOWN instead of up: N and K fell on one pass and rose on the next. The
--- nutrient arithmetic never reversed; the stamp copied a different pixel each time.
---
--- This is the move spraying already made (RSF-762 / RSF-836): paint the swept quad
--- between the last worked line and the current one through addPaintStrip, a real
--- per-pixel executeAdd with a saturation band. Consecutive ticks share no overlap,
--- so a dose never stacks, and no pixel is overwritten with a neighbour's value.
---
--- MASS IS CONSERVED. Callers express each delta as this tick's whole amount
--- concentrated into one zone cell, so the real mass is delta * CELL_AREA_HA. Spread
--- over the strip's own area that becomes delta * CELL_AREA_HA / stripAreaHa per
--- pixel, the same arithmetic paintBoomStrip uses.
---
--- THE FALLBACK IS ADDITIVE TOO. A first tick, a field change, a teleport or a
--- missing work line cannot span a quad, so they seed a thin strip on the current
--- line, still through addPaintStrip. A point-write fallback would keep the
--- flattening stamp alive on exactly the ticks this bug appears on: the first tick
--- of every pass and every headland turn. There is deliberately no addValueAtWorld
--- path left here. An engine without executeAdd paints nothing rather than
--- reintroducing the destructive stamp, which is what paintBoomStrip already does.
---@param worldX number
---@param worldZ number
---@param deltas table        key -> semantic delta, pre-scaled to one zone cell
---@param radius number|nil   half-span used ONLY when no work line is available
---@param fieldId number|nil  defaults to the field the hook last recorded
function SoilFertilitySystem:vmLocalBump(worldX, worldZ, deltas, radius, fieldId)
    if not worldX or not worldZ or not deltas or not self:vmAvailable() then return end

    local fid  = fieldId or self._lastTillageFieldId
    local line = self._lastTillageLine

    -- The line worked this tick. Prefer the implement's real lateral span, which the
    -- hook derives from the work-area nodes so it carries width AND heading. Without
    -- one, stand a span of `radius` either side of the point: still an area, never a
    -- single sampled pixel.
    local ax, az, bx, bz
    if line ~= nil and line.ax ~= nil and line.bx ~= nil then
        ax, az, bx, bz = line.ax, line.az, line.bx, line.bz
    else
        local half = radius or 4.0
        ax, az, bx, bz = worldX - half, worldZ, worldX + half, worldZ
    end
    local lineLen = math.sqrt((bx - ax) * (bx - ax) + (bz - az) * (bz - az))
    if lineLen < 0.01 then
        -- A degenerate span (co-located work-area nodes) must not silently paint
        -- nothing: fall back to the same square the no-line case uses.
        local half = radius or 4.0
        ax, az, bx, bz = worldX - half, worldZ, worldX + half, worldZ
        lineLen = half * 2
        if lineLen < 0.01 then return end
    end

    local quad = self:_tillageQuad(fid, ax, az, bx, bz, lineLen)
    if quad == nil then return end

    local zone   = SoilConstants.ZONE
    local cellHa = (zone and zone.CELL_AREA_HA) or 0.01
    local scale  = cellHa / (quad.areaM2 / 10000)
    local vm     = self.valueMaps

    for key, d in pairs(deltas) do
        if d and d ~= 0 then
            vm:addPaintStrip(key, quad.sx, quad.sz, quad.wx, quad.wz, quad.hx, quad.hz, d * scale)
        end
    end
end

--- [OM map precision] One strip write of organic matter that keeps the part below a raw
--- step. The OM layer has 8 bits (0.0394 OM a step) and addPaintStrip floors, so a dose of
--- an organic product (a few thousandths) was lost on every call. The remainder stays on
--- the field (field._omMapBank, semantic OM, never saved: it is below one step) and joins
--- the next write. Used by the two OM strip writes that have no pixel loop to spread over.
---@return number semantic amount handed to addPaintStrip (0 when the bank holds it)
function SoilFertilitySystem:_addOMStripBanked(field, sx, sz, wx, wz, hx, hz, delta)
    return self:_addStripBanked(field, "organicMatter", "_omMapBank", sx, sz, wx, wz, hx, hz, delta)
end

--- [N/P/K dot bank] The same bank for any additive layer: one strip write that keeps the
--- part below a raw step on the field (field[bankKey], semantic units of that layer, never
--- saved: it is below one step) and joins the next write, instead of addPaintStrip flooring
--- it to nothing. The narrow-tool N/P/K dot uses it with its own bank for each layer.
---@return number semantic amount handed to addPaintStrip (0 when the bank holds it)
function SoilFertilitySystem:_addStripBanked(field, layerKey, bankKey, sx, sz, wx, wz, hx, hz, delta)
    local vm = self.valueMaps
    local entry = vm ~= nil and type(vm.getLayerEntry) == "function" and vm:getLayerEntry(layerKey) or nil
    local def = entry ~= nil and entry.def or nil
    local rawSpan = SoilValueMaps ~= nil and SoilValueMaps.RAW_SPAN or nil
    if field == nil or def == nil or def.maxVal == nil or def.minVal == nil or rawSpan == nil then
        return vm:addPaintStrip(layerKey, sx, sz, wx, wz, hx, hz, delta)
    end
    local upr = (def.maxVal - def.minVal) / rawSpan
    local total = (field[bankKey] or 0) + delta
    local n = total >= 0 and math.floor(total / upr) or -math.floor(-total / upr)
    field[bankKey] = total - n * upr
    if n == 0 then return 0 end
    return vm:addPaintStrip(layerKey, sx, sz, wx, wz, hx, hz, (n > 0 and (n + 0.5) or (n - 0.5)) * upr)
end

--- [SF-2m] The value-map keys the sprayer pass writes once per pixel (_nutrientPassStrip).
SoilFertilitySystem.PASS_NUTRIENT_KEYS = { "nitrogen", "phosphorus", "potassium", "organicMatter" }

--- [SF-2m] N, P, K and organic matter for one sprayer tick, one pass's dose per pixel:
--- the pass write #1125 gave pH (PositionalPH _phPassStrip), on its own anchor
--- (field._nutrientPass). The tick that starts a pass, or follows a jump of more than
--- three boom lengths, sets the anchor and drops its dose: that spray fell behind the
--- line, on ground no quad will cover. A tick that moves the boom less than
--- PASS_MIN_TRAVEL holds the anchor and carries its dose. A tick that moves it further
--- closes the quad from the anchor line to its own line and adds the carried dose's
--- density (dose over the quad's area) once to every pixel whose centre lies inside
--- it, each through a square well inside that pixel. Successive quads share edges, so
--- each pixel centre of a pass is in exactly one of them. A pause longer than
--- PASS_GAP_MS, a product change or time going backwards ends the pass.
---@return string 'seeded' | 'reset' | 'held' | 'written' | 'empty'
function SoilFertilitySystem:_nutrientPassStrip(field, sd, ax, az, bx, bz, boomLen, nowMs)
    local pass = field._nutrientPass
    if pass == nil or pass.product ~= sd.product or pass.time == nil
        or nowMs < pass.time or (nowMs - pass.time) > PositionalPH.PASS_GAP_MS then
        pass = { product = sd.product, carry = {} }
        field._nutrientPass = pass
    end
    pass.time = nowMs

    local anchor = pass.anchor
    if anchor == nil then
        pass.anchor = { ax = ax, az = az, bx = bx, bz = bz }
        pass.carry = {}
        pass.omRemainder = nil
        return 'seeded'
    end

    -- Tip pairing, as paintBoomStrip pairs them (RSF-836): the endpoints arrive in
    -- either order, so take whichever pairing moved less.
    local dxS = (ax - anchor.ax) + (bx - anchor.bx)
    local dzS = (az - anchor.az) + (bz - anchor.bz)
    local dxW = (ax - anchor.bx) + (bx - anchor.ax)
    local dzW = (az - anchor.bz) + (bz - anchor.az)
    if dxW * dxW + dzW * dzW < dxS * dxS + dzS * dzS then
        ax, az, bx, bz = bx, bz, ax, az
        dxS, dzS = dxW, dzW
    end
    local travel = math.sqrt(dxS * dxS + dzS * dzS) * 0.5
    if travel > boomLen * 3 then
        pass.anchor = { ax = ax, az = az, bx = bx, bz = bz }
        pass.carry = {}
        pass.omRemainder = nil
        return 'reset'
    end

    local carry = pass.carry
    carry.nitrogen      = (carry.nitrogen or 0)      + sd.dN
    carry.phosphorus    = (carry.phosphorus or 0)    + sd.dP
    carry.potassium     = (carry.potassium or 0)     + sd.dK
    carry.organicMatter = (carry.organicMatter or 0) + sd.dOM
    if travel < PositionalPH.PASS_MIN_TRAVEL then return 'held' end

    local quad = {
        { x = anchor.ax, z = anchor.az }, { x = anchor.bx, z = anchor.bz },
        { x = bx, z = bz }, { x = ax, z = az },
    }
    local twice = 0
    for i = 1, 4 do
        local p, q = quad[i], quad[i % 4 + 1]
        twice = twice + (p.x * q.z - q.x * p.z)
    end
    local areaM2 = math.abs(twice) * 0.5
    if areaM2 <= boomLen * 0.02 then return 'held' end

    pass.carry = {}
    pass.anchor = { ax = ax, az = az, bx = bx, bz = bz }

    local vm = self.valueMaps
    local grain = vm ~= nil and type(vm.getGrainMetres) == "function" and vm:getGrainMetres() or nil
    local cells = PositionalPH.centresInQuad(quad, grain, vm ~= nil and vm.terrainSize or nil)
    if #cells == 0 then return 'empty' end
    local r = grain * PositionalPH.CELL_HALF
    local perArea = sd.area / (areaM2 / 10000)
    local rawSpan = SoilValueMaps ~= nil and SoilValueMaps.RAW_SPAN or nil
    for _, key in ipairs(SoilFertilitySystem.PASS_NUTRIENT_KEYS) do
        local value = (carry[key] or 0) * perArea
        if value ~= 0 then
            local entry = rawSpan ~= nil and type(vm.getLayerEntry) == "function" and vm:getLayerEntry(key) or nil
            local def = entry ~= nil and entry.def or nil
            local hasDef = def ~= nil and def.maxVal ~= nil and def.minVal ~= nil
            local upr = hasDef and (def.maxVal - def.minVal) / rawSpan or nil
            if key == "organicMatter" and hasDef then
                -- [OM map precision] The organic matter layer has 8 bits: one raw step is
                -- 10 / 254 = 0.0394 OM. A pass of an organic product adds well under half a
                -- step to a pixel, so rounding every pixel to the nearest step wrote 0 and
                -- the map never showed the pass. Spread the dose over the pixels instead
                -- (error diffusion): each pixel still gets whole steps, and the remainder
                -- moves on to the next pixel and the next tick of the pass. The sum over the
                -- pixels is the dose, with no random numbers. Storage, unit and range stay.
                local acc = pass.omRemainder or 0
                local perCell = value / upr
                for _, c in ipairs(cells) do
                    acc = acc + perCell
                    local n = acc >= 0 and math.floor(acc) or -math.floor(-acc)
                    acc = acc - n
                    if n ~= 0 then
                        -- n + 0.5 steps: addPaintStrip floors, so this lands n steps
                        -- exactly and cannot lose one to floating point.
                        local d = (n > 0 and (n + 0.5) or (n - 0.5)) * upr
                        vm:addPaintStrip(key, c.x - r, c.z - r, c.x + r, c.z - r, c.x - r, c.z + r, d)
                    end
                end
                pass.omRemainder = acc
            else
                -- Round each pixel's write to the nearest raw step (2026-10-16):
                -- addPaintStrip floors toward zero, which under-applied every pass by up to
                -- one step. Half a step added away from zero turns that floor into rounding.
                if hasDef then
                    value = value + (value > 0 and 0.5 or -0.5) * upr
                end
                for _, c in ipairs(cells) do
                    vm:addPaintStrip(key, c.x - r, c.z - r, c.x + r, c.z - r, c.x - r, c.z + r, value)
                end
            end
        end
    end
    return 'written'
end

--- Paint the sprayer's real boom strip into the value maps additively as a
--- SWEPT QUAD (RSF-762). Each frame with a valid dose paints the parallelogram
--- between the last PAINTED boom line and the current boom line, then advances
--- the anchor. Consecutive frames share no overlap, so the dose never stacks;
--- a tick whose dose guard fails does not advance the anchor, so the next valid
--- tick's quad spans the gap and the orphan mechanism self-heals. First frame or
--- a teleport (anchor farther than 3x the boom length) seeds a thin strip instead.
--- Replaces the per-cell painting that used to live in markBoomCells, which now
--- only marks coverage: painting is decoupled from coverage bookkeeping.
---
--- The dose is the same mass-conserving arithmetic as before, with the strip's
--- own area as the denominator: painted delta = sd.dX * (sd.area / stripAreaHa),
--- so the total nutrient applied per tick is exactly sd.dX * sd.area. Consume-once
--- stays (the second HookManager site in the same tick cannot re-apply) and the
--- sd.time == nowMs stale-dose guard stays.
---@param fieldId    number
---@param boomPoints table   Array of {x=,z=} CELL-SWEEP positions for markBoomCells.
---   NOT a boom line: its last element is always the vehicle root (RSF-836).
---@param fillTypeName string  FERTILIZER_PROFILES key (unused; kept for the call sites)
---@param boomLine table|nil  { ax, az, bx, bz } the true boom endpoints in world,
---   derived in the vehicle's own frame (see HookManager:getBoomLineEndpoints).
---   When present the painted line runs tip to tip at any heading. The array ends
---   are only a defensive fallback for a caller that supplies no line.
function SoilFertilitySystem:paintBoomStrip(fieldId, boomPoints, _fillTypeName, boomLine)
    if not fieldId or not boomPoints or #boomPoints < 2 then return end
    local field = self.fieldData and self.fieldData[fieldId]
    if not field then return end
    if not self:vmAvailable() then return end

    local nowMs = (g_currentMission and g_currentMission.time) or 0
    local sd = field._sprayDose
    -- Stale-dose guard stays: only THIS tick's dose may paint, and only once.
    if not sd or sd.time ~= nowMs or not sd.area or sd.area <= 0 then return end

    -- Boom endpoints: the true boom line when the caller supplies it (RSF-836).
    -- The cell sweep is NOT a boom line and its last element is the vehicle root,
    -- so reading it positionally painted one tip to the middle of the machine,
    -- halved and foreshortened by the heading cosine.
    local ax, az, bx, bz
    if boomLine and boomLine.ax ~= nil and boomLine.bx ~= nil then
        ax, az, bx, bz = boomLine.ax, boomLine.az, boomLine.bx, boomLine.bz
    else
        ax, az = boomPoints[1].x, boomPoints[1].z
        bx, bz = boomPoints[#boomPoints].x, boomPoints[#boomPoints].z
    end
    local boomLen = math.sqrt((bx - ax) * (bx - ax) + (bz - az) * (bz - az))
    if boomLen < 0.01 then return end

    -- [SF-1098] pH goes on its own pass anchor, one pass's dose per pixel
    -- (PositionalPH _phPassStrip). It is consumed here every tick, so the strip
    -- below writes no pH while the positional writer is loaded.
    if sd.dPH ~= 0 and type(self._phPassStrip) == "function" then
        self:_phPassStrip(fieldId, field, sd, ax, az, bx, bz, boomLen, nowMs)
        sd.dPH = 0
    end

    -- [SF-2m] N, P, K and organic matter go on their own pass anchor too, one pass's
    -- dose per pixel (_nutrientPassStrip). They are consumed here every tick, so the
    -- strip below writes them only when the positional pass helpers are not loaded.
    if (sd.dN ~= 0 or sd.dP ~= 0 or sd.dK ~= 0 or sd.dOM ~= 0)
        and PositionalPH ~= nil and type(PositionalPH.centresInQuad) == "function" then
        self:_nutrientPassStrip(field, sd, ax, az, bx, bz, boomLen, nowMs)
        sd.dN, sd.dP, sd.dK, sd.dOM = 0, 0, 0, 0
        -- The boom took this tick's dose, so the narrow-tool dot in applyFertilizer defers.
        field._vmBoomPaintTime = nowMs
        local minimapLayer = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
        if minimapLayer then minimapLayer:markDirty() end
    end

    local anchor = field._vmLastBoomLine
    local sx, sz, wx, wz, hx, hz
    local areaM2

    if anchor then
        -- Tip-swap guard (RSF-836): the endpoint derivation is unordered, so the
        -- two tips can arrive in either order between frames. Pair each tip with
        -- whichever anchor point it is nearer to (straight vs swapped) and use the
        -- closer pairing, so a swapped pair never folds the quad into a bow tie.
        local dxS = (ax - anchor.ax) + (bx - anchor.bx)
        local dzS = (az - anchor.az) + (bz - anchor.bz)
        local dxW = (ax - anchor.bx) + (bx - anchor.ax)
        local dzW = (az - anchor.bz) + (bz - anchor.az)
        local straightSq = dxS * dxS + dzS * dzS
        local swappedSq = dxW * dxW + dzW * dzW
        local travX, travZ
        if swappedSq < straightSq then
            travX = dxW * 0.5
            travZ = dzW * 0.5
        else
            travX = dxS * 0.5
            travZ = dzS * 0.5
        end
        local travel = math.sqrt(travX * travX + travZ * travZ)
        if travel < 0.05 then
            anchor = nil   -- no forward progress this frame: seed instead
        elseif travel > boomLen * 3 then
            anchor = nil   -- teleport: never span the gap, seed fresh
        else
            -- Quad between the previous boom line (base) and this one (travel edge).
            sx, sz = anchor.ax, anchor.az
            wx, wz = anchor.bx, anchor.bz
            hx, hz = ax, az
            -- Parallelogram area = |(w-s) x (h-s)| (2D cross).
            areaM2 = math.abs((wx - sx) * (hz - sz) - (wz - sz) * (hx - sx))
        end
    end

    if anchor == nil then
        -- Seed: a thin strip centred on the current boom line.
        local ux, uz = -(bz - az) / boomLen, (bx - ax) / boomLen
        local h = math.max(0.5, boomLen * 0.02)
        sx, sz = ax - ux * h, az - uz * h
        wx, wz = bx - ux * h, bz - uz * h
        hx, hz = ax + ux * h, az + uz * h
        areaM2 = boomLen * (h * 2)
    end

    local minArea = boomLen * 0.02
    if areaM2 and areaM2 > minArea then
        local areaHa = areaM2 / 10000
        local scale = sd.area / areaHa
        local vm = self.valueMaps
        -- [SF-2m] N, P, K and OM normally went to _nutrientPassStrip above and are 0
        -- here; these strip writes are reached only when PositionalPH is not loaded.
        if sd.dN  ~= 0 then vm:addPaintStrip("nitrogen",      sx, sz, wx, wz, hx, hz, sd.dN  * scale) end
        if sd.dP  ~= 0 then vm:addPaintStrip("phosphorus",    sx, sz, wx, wz, hx, hz, sd.dP  * scale) end
        if sd.dK  ~= 0 then vm:addPaintStrip("potassium",     sx, sz, wx, wz, hx, hz, sd.dK  * scale) end
        -- [SF-79, SF-1098] pH normally went to _phPassStrip above and is 0 here; this
        -- strip write is reached only when the positional writer is not loaded.
        if sd.dPH ~= 0 then
            vm:addPaintStrip("pH", sx, sz, wx, wz, hx, hz, sd.dPH * scale)
        end
        if sd.dOM ~= 0 then self:_addOMStripBanked(field, sx, sz, wx, wz, hx, hz, sd.dOM * scale) end

        -- Advance the anchor to the line this quad actually painted.
        field._vmLastBoomLine = { ax = ax, az = az, bx = bx, bz = bz }
        -- Mark a recent boom paint so the narrow-tool dot fallback defers (see applyFertilizer).
        field._vmBoomPaintTime = nowMs
        -- Consume so the second HookManager site in the same tick can't re-apply.
        sd.dN, sd.dP, sd.dK, sd.dPH, sd.dOM = 0, 0, 0, 0, 0
        local minimapLayer = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
        if minimapLayer then minimapLayer:markDirty() end
    end
end

-- Apply the field routine and its value-map and display effects as one attempt.
function SoilFertilitySystem:_applyDailyBatchField(fieldId, field, originalOwnership)
    if originalOwnership == nil then originalOwnership = dailyOwnership(self, fieldId) end
    local snap = self:_vmSnapshotField(field)
    for _ = 1, (self._dailyBatchRepeat or 1) do
        if dailyOwnership(self, fieldId) ~= originalOwnership then break end
        self:_processOneDailyField(fieldId, field)
    end
    local applied, reason = self:_vmApplySnapshotDeltas(fieldId, field, snap, originalOwnership)
    if applied == false then return false, reason end
    if self:vmAvailable() then self:_vmMirrorDisplayField(fieldId, field) end
    return true
end

function SoilFertilitySystem:_holdDailyBatch()
    self._pendingDailyUpdate = false
    self._dailyBatchFields, self._dailyBatchMembers = nil, nil
    pcall(self._finishDailyInputObservation, self, false)
end

function SoilFertilitySystem:_attemptDailyField(fieldId, field)
    if self._dailyFieldInFlight then return false end
    local mission, server = g_currentMission, g_server
    local previous = self._dailyFieldUnresolved
    local list, members = self._dailyBatchFields, self._dailyBatchMembers
    local cursor, batch = self._dailyBatchCursor, self._legacyDailyBatch
    local batchDay, batchRepeat = self._dailyBatchMonotonicDay, self._dailyBatchRepeat
    local lastDay = self._dailyBatchMonotonicDay or -1
    local firstDay = batch and batch.firstDay or lastDay
    if overlapsDailyFieldCheckpoint(previous, firstDay) then
        self:_holdDailyBatch()
        return false
    end
    local save = SoilFineGridSave
    local originalOwnership = dailyOwnership(self, fieldId)
    if save ~= nil and type(save.legacyDailyWaitingForScalar) == "function"
        and save.legacyDailyWaitingForScalar(mission, self) then return false end
    if dailyOwnership(self, fieldId) ~= originalOwnership then return false end

    local checkpoint = {
        firstDay = previous and previous.firstDay or firstDay,
        lastDay = lastDay,
        fieldId = previous and previous.fieldId or fieldId,
        nutrientEffects = previous and previous.nutrientEffects,
    }
    if previous ~= nil then
        if previous.lastDay == -1 or lastDay == -1 then checkpoint.lastDay = -1
        else checkpoint.lastDay = math.max(previous.lastDay, lastDay) end
        if checkpoint.lastDay == -1 then checkpoint.firstDay = -1 end
    end

    -- A save from inside any collaborator must see the unfinished attempt.
    self._dailyFieldUnresolved, self._dailyFieldInFlight = checkpoint, true
    local called, applied, reason = pcall(self._applyDailyBatchField, self, fieldId, field, originalOwnership)
    if called and applied ~= false and self._dailyFieldUnresolved == checkpoint and g_currentMission == mission and g_server == server
        and self._pendingDailyUpdate and self._dailyBatchFields == list and self._dailyBatchMembers == members
        and self._dailyBatchCursor == cursor and self._legacyDailyBatch == batch
        and self._dailyBatchMonotonicDay == batchDay and self._dailyBatchRepeat == batchRepeat
        and self:_queuedDailyField(fieldId) == field and dailyOwnership(self, fieldId) == originalOwnership then
        self._dailyFieldUnresolved = previous
        self._dailyFieldInFlight = nil
        return true
    end

    self._dailyFieldUnresolved = checkpoint
    self._legacyDailyNpkIncomplete = self._legacyDailyNpkIncomplete or checkpoint.firstDay
    self:_holdDailyBatch()
    self._dailyFieldInFlight = nil
    SoilLogger.warning("[Soil] Daily field %s interrupted. Batch held (%s)", tostring(fieldId),
        called and (reason or "field or save authority changed") or tostring(applied))
    return false
end

-- #1276: refresh one field's moisture bands for today's batch, just before its daily pass.
-- Server only (the daily pass is server-authoritative); neutral when Spatial Nutrients is absent.
-- A field sold while today's batch runs is still in the batch's list but no longer active: it
-- keeps the cleared bands.
function SoilFertilitySystem:_refreshFieldBandsForBatch(fieldId, field)
    if g_server ~= nil and SpatialNutrients and SpatialNutrients.ENABLED
       and self.activeFieldIds and self.activeFieldIds[fieldId] then
        SpatialNutrients:refreshFieldBands(self, fieldId, field)
    end
end

-- Finish the in-flight daily batch synchronously: process every field still past
-- the cursor with the batch's current repeat count, then close it out. Called when
-- a new day arrives before the async batch drained, so a field's daily pass is
-- never abandoned (the stranded-tail bug). [perf] The name stays, the work does not: it
-- is no longer one frame. update() calls it each frame while a new day waits behind the
-- batch, and a call runs by DAILY_DRAIN_BUDGET_MS (at least one field, at most
-- DAILY_BATCH_SIZE passes) and keeps its cursor. As one frame it measured 30 to 46 ms
-- for 91 fields at one repeat and 159 ms at ten.
function SoilFertilitySystem:_drainDailyBatchSync()
    local list = self._activeFieldList
    if not list then
        self._pendingDailyUpdate = false
        return
    end
    local n          = #list
    local cursor     = self._dailyBatchCursor or 0
    local repeatDays = self._dailyBatchRepeat or 1
    local clock      = SoilFertilitySystem._dailyClock()
    local deadline   = clock ~= nil and (clock() + self.DAILY_DRAIN_BUDGET_MS / 1000) or nil
    local maxUnits   = math.max(self.DAILY_BATCH_SIZE, repeatDays)
    local passes     = 0
    -- #1210: no point-grid host reads in a late day's drain (see _livingHostAt).
    self._hostNoGrid = true
    while cursor < n do
        cursor = cursor + 1
        self._dailyBatchCursor = cursor   -- kept before the pass: a pass that raises is not run again next frame
        local fid = list[cursor]
        local fd  = self.fieldData[fid]
        if fd then
            local vmSnap = self:_vmSnapshotField(fd)
            self:_refreshFieldBandsForBatch(fid, fd)   -- #1276: once, outside the repeat loop
            for _ = 1, repeatDays do
                self:_processOneDailyField(fid, fd)
            end
            self:_vmApplySnapshotDeltas(fid, fd, vmSnap)
            if self:vmAvailable() then
                self:_vmMirrorDisplayField(fid, fd)
            end
            passes = passes + repeatDays
            if passes >= maxUnits then break end
            if deadline ~= nil and clock() >= deadline then break end
        end
    end
    self._hostNoGrid = nil
    self._dailyBatchCursor = cursor
    if cursor >= n then
        self._pendingDailyUpdate = false
        self.lastSeason          = self._dailyBatchSeason
    end
end

-- The day markers advance at enqueue time. Neither the cursor nor waiting
-- days survive a reload, so finish even the last partial day before capture.
function SoilFertilitySystem:_flushDailyBacklog()
    if g_server == nil then return end
    local guard = 0
    while self._pendingDailyUpdate or self._dailyDeferred ~= nil do
        guard = guard + 1
        if guard > 1000000 then error("Daily work did not finish before save") end
        self:_tickDailyWork()
    end
end

-- [perf] The clock the daily batch budgets by: engine seconds, nil when there is none (the
-- per-call pass cap then bounds a frame). Replaced by the bench.
function SoilFertilitySystem._dailyClock()
    if type(getTimeSec) == "function" then return getTimeSec end
    return nil
end

-- [perf] Start the day that waited behind a late batch (the batch before it is done). It
-- starts with the day, season and repeat taken when it arrived, in the order it arrived.
function SoilFertilitySystem:_startDeferredDay()
    local q = self._dailyDeferred
    local nxt = table.remove(q, 1)
    if #q == 0 then self._dailyDeferred = nil end
    self:updateDailySoil(nxt.elapsed, nxt.day, nxt.season)
end

-- Daily soil update - PHASE 4: converted to batch scheduler.
-- Instead of processing every field synchronously on the day-rollover tick
-- (which can stall for hundreds of ms on large maps), we queue work and
-- drain it across multiple frames via the update(dt) batch loop.
--
-- dayOverride and seasonOverride are given only when a day that waited behind a late
-- batch starts (_startDeferredDay): the day and season it arrived with.
function SoilFertilitySystem:updateDailySoil(elapsedDays, dayOverride, seasonOverride)
    if not self.settings.enabled or not self.settings.nutrientCycles then return end
    self._hostNoGrid = nil   -- #1210: a drain that raised cannot leave the grid off

    local currentDay = dayOverride or (g_currentMission and g_currentMission.environment and
                        g_currentMission.environment.currentDay) or 0

    -- Guard: don't re-queue if already started a batch for today
    if self._pendingDailyUpdate and self._dailyBatchDay == currentDay then
        SoilLogger.debug("[PERF-P4] Day %d batch already queued, skipping duplicate trigger", currentDay)
        return
    end

    -- Skipped-day catch-up: how many days this pass stands in for. Each active
    -- field runs its daily logic this many times so missed days are applied
    -- rather than silently dropped.
    local repeatDays = math.max(1, math.floor(elapsedDays or 1))

    -- Stranding fix: if the PREVIOUS day's batch never finished draining before
    -- this new day arrived (rapid time advance), its remaining fields must still run,
    -- instead of resetting the cursor and freezing that unprocessed tail forever.
    -- [perf] They no longer run in this frame: this day waits (its day, season and
    -- repeat taken now, behind any day already waiting) and update() finishes the old
    -- batch by budget, then starts this one (_drainDailyBatchSync, _startDeferredDay).
    if dayOverride == nil and (self._pendingDailyUpdate or self._dailyDeferred ~= nil) then
        local q = self._dailyDeferred or {}
        if #q > 0 and q[#q].day == currentDay then
            SoilLogger.debug("[PERF-P4] Day %d already waiting behind the pending batch, skipping duplicate trigger", currentDay)
            return
        end
        q[#q + 1] = { elapsed = repeatDays, day = currentDay,
                      season = (g_currentMission and g_currentMission.environment and
                                g_currentMission.environment.currentSeason) or nil }
        self._dailyDeferred = q
        SoilLogger.debug("[PERF-P4] Day %d waits behind the pending day %s batch (cursor %s)",
            currentDay, tostring(self._dailyBatchDay), tostring(self._dailyBatchCursor))
        return
    end

    self._dailyBatchRepeat = repeatDays

    -- Snapshot current state for all per-field workers in this batch
    self._dailyBatchDay    = currentDay
    self._dailyBatchSeason = seasonOverride or (g_currentMission and g_currentMission.environment and
                              g_currentMission.environment.currentSeason) or nil
    self._batchLastSeason  = self.lastSeason  -- spring-transition check uses PREVIOUS season

    -- Rebuild ordered field list if ownership changed since last batch
    if self._activeListDirty then
        self:_rebuildActiveList()
    end

    self._pendingDailyUpdate = true
    self._dailyBatchCursor   = 0

    -- #1037: today's whole-field weed reads, one per cropped field, taken before its pass.
    self:_queueDailyWeedReads()

    -- #1210: today's host reads. The batch waits on a field while its read runs, and the
    -- pass uses only the read taken for this day.
    self:_queueDailyHostReads()

    -- [SF-23] SPATIAL NUTRIENTS: the cached moisture bands are refreshed field by field
    -- inside the batch (_refreshFieldBandsForBatch), not here in the day-rollover frame (#1276).

    -- [SF-21] NEIGHBOUR CROSSING: the crossing PRE-PASS runs once per day, before
    -- the mutation batches (the completion gate is LAW: no mutation before the
    -- snapshot). The transient snapshot lives on self for the batch's read; it is
    -- never saved or synced. Neutral when absent.
    if g_server ~= nil and NeighbourCrossing and NeighbourCrossing.ENABLED then
        local hookMgr = self.hookManager
        if hookMgr then
            self._neighbourSnapshot = NeighbourCrossing:runPrePass(hookMgr, self)
        end
    end

    SoilLogger.debug("[PERF-P4] Day %d: queued daily update for %d active field(s) (budget=%.1f ms/frame, cap %d passes)",
        currentDay, #self._activeFieldList, self.DAILY_BUDGET_MS, self.DAILY_BATCH_SIZE)
end

--- Process daily simulation for ONE field.
-- Extracted from the old synchronous updateDailySoil() loop body.
-- Called by the update(dt) batch dispatcher DAILY_BATCH_SIZE times per frame.
-- Uses snapshotted day/season values stored on self to avoid per-call lookups.
---@param fieldId number
---@param field table  fieldData entry (pre-validated non-nil by caller)
--- Meadow daily profile (FieldSentry Phase 3, #651). Grassland rules: gentle nutrient
--- regrowth toward a pasture equilibrium, a slow organic-matter creep, slow pH drift, and
--- none of the crop-rotation / seasonal-harvest penalties. Pressures shed gently so a
--- converted field settles. Opt-in per field, so normal crops are never touched. The
--- shared daily housekeeping (buffer/coverage/freeze reset, compaction decay) runs in
--- _processOneDailyField before this is called. Coefficients live in SoilConstants.MEADOW.
--- SF-56: read the engine's PLOW_LEVEL / STUBBLE_SHRED_LEVEL at (x,z) and
--- return the decomposition multiplier for that cell's tillage class.
--- plowed > 0: 1.0, stubble > 0 (plow not fresher): 0.8, neither: 0.6.
--- Returns 1.0 (the baseline identity) when the read fails or is unavailable.
---@param x number
---@param z number
---@return number multiplier
function SoilFertilitySystem:_tillageDecompMult(x, z)
    local fgs = g_currentMission and g_currentMission.fieldGroundSystem
    if not fgs or not FieldDensityMap then return 1.0 end
    local td = SoilConstants.OM_DYNAMICS and SoilConstants.OM_DYNAMICS.TILLAGE_DECOMPOSITION
    if not td then return 1.0 end
    local ok1, plow = pcall(fgs.getValueAtWorldPos, fgs, FieldDensityMap.PLOW_LEVEL, x, 0, z)
    local ok2, stub = pcall(fgs.getValueAtWorldPos, fgs, FieldDensityMap.STUBBLE_SHRED_LEVEL, x, 0, z)
    if not ok1 then plow = 0 end
    if not ok2 then stub = 0 end
    if (plow or 0) > 0 then return td.PLOWED or 1.0 end
    if (stub or 0) > 0 then return td.STUBBLE or 0.8 end
    return td.UNTILLED or 0.6
end

---@param fieldId number
---@param field table
---@param timeFactor number  1 / daysPerMonth (Issue #349 month normalization)
---@param limits table       SoilConstants.NUTRIENT_LIMITS
function SoilFertilitySystem:_applyMeadowProfile(fieldId, field, timeFactor, limits)
    local m = SoilConstants.MEADOW
    if not m then return end

    -- Gentle nutrient regrowth (root turnover + clover/legume fixation in the sward).
    field.nitrogen   = math.min(limits.MAX, (field.nitrogen   or 0) + m.REGROW_N * timeFactor)
    field.phosphorus = math.min(limits.MAX, (field.phosphorus or 0) + m.REGROW_P * timeFactor)
    field.potassium  = math.min(limits.MAX, (field.potassium  or 0) + m.REGROW_K * timeFactor)

    -- Stable structure: organic matter creeps up slightly, never depletes.
    field.organicMatter = math.min(limits.ORGANIC_MATTER_MAX,
        (field.organicMatter or 0) + m.OM_GAIN * timeFactor)

    -- Slow pH drift toward neutral, at a reduced rate vs cropland. [SF-79] routed
    -- through the positional writer; the scalar is republished from the report.
    local phRate = (SoilConstants.PH_NORMALIZATION.RATE or 0) * m.PH_DRIFT_FACTOR * timeFactor
    if type(self._phApplyField) == "function" then
        self:_phApplyField(fieldId, PositionalPH.OP_NORMALIZE, phRate,
            limits.PH_NEUTRAL_LOW, limits.PH_NEUTRAL_HIGH, 'meadow')
    else
        if field.pH < limits.PH_NEUTRAL_LOW then
            field.pH = math.min(limits.PH_NEUTRAL_LOW, field.pH + phRate)
        elseif field.pH > limits.PH_NEUTRAL_HIGH then
            field.pH = math.max(limits.PH_NEUTRAL_HIGH, field.pH - phRate)
        end
    end

    -- Grassland sheds accumulated weed/pest/disease pressure instead of building it.
    field.weedPressure    = math.max(0, (field.weedPressure    or 0) - m.PRESSURE_DECAY * timeFactor)
    field.pestPressure    = math.max(0, (field.pestPressure    or 0) - m.PRESSURE_DECAY * timeFactor)
    field.diseasePressure = math.max(0, (field.diseasePressure or 0) - m.PRESSURE_DECAY * timeFactor)
end

-- Weed-factor sample offsets (metres) relative to the field centre. FieldState:update
-- reads weed density at ONE point, so a single centre read misjudges a patchy field:
-- a clean centre on an otherwise weedy field reported 0% while the minimap overlay
-- (which reads the whole WeedSystem map) showed heavy weeds. Averaging
-- the centre plus two rings gives a field-representative value from the SAME source, so
-- withered-weed handling and the herbicide clamp below are unchanged.
local WEED_SAMPLE_OFFSETS = {
    { 0, 0 },
    -- inner ring ~12 m
    { 0, 12 }, { 8.5, 8.5 }, { 12, 0 }, { 8.5, -8.5 }, { 0, -12 }, { -8.5, -8.5 }, { -12, 0 }, { -8.5, 8.5 },
    -- outer ring ~30 m
    { 0, 30 }, { 21, 21 }, { 30, 0 }, { 21, -21 }, { 0, -30 }, { -21, -21 }, { -30, 0 }, { -21, 21 },
}

--- Herbicide-withered weed states (dead, brown). Vanilla still gives states 8/9 a harvest
--- factor (0.5 / 0.75 in maps_weed.xml) and they persist until tillage/harvest, so reading
--- weedFactor raw turned dead weeds into 50-75% weed pressure (#1030). Built once from the
--- map's own herbicide replacement targets (excluding targets that are themselves sources);
--- falls back to WITHERED_STATES from Constants.
---@return table set of withered weed state integers
function SoilFertilitySystem:_getWitheredWeedStates()
    if self._witheredWeedStates then return self._witheredWeedStates end
    local set = {}
    local weedSystem = g_currentMission and g_currentMission.weedSystem
    if weedSystem then
        local ok, repData = pcall(function() return weedSystem:getHerbicideReplacements() end)
        if ok and repData and repData.weed and repData.weed.replacements then
            -- A target that is also a source key is a living state some other state
            -- turns into (possible on custom maps), not a dead one: skip it.
            local reps = repData.weed.replacements
            for _, target in pairs(reps) do
                if type(target) == "number" and target ~= 0 and reps[target] == nil then
                    set[target] = true
                end
            end
        end
    end
    if next(set) == nil then
        for _, st in ipairs(SoilConstants.WEED_PRESSURE.WITHERED_STATES or {}) do set[st] = true end
    end
    self._witheredWeedStates = set
    return set
end

-- #1037: the daily weed read measures the WHOLE field. The rings above reach about 30 m
-- from one point, about 4% of a 6.6 ha field, so a field sprayed over most of its area,
-- centre included, read 0% for good while the unsprayed strip grew back. The whole-field
-- read counts the weed map's pixels inside the field's own polygon, value by value, the
-- way the engine's herbicide mission measures a field (HerbicideMission.lua:36-55), and
-- slices the polygon across frames the way FieldGetInfoTask reads a field
-- (FieldGetInfoTask.lua:38-85; DensityMapUpdateTask.lua:23, 30 m of Z a frame). Server
-- only, one slice per frame.
-- Each field's read is taken for its own daily pass, never carried to a later one: the
-- day's batch queues a read for every field with a crop at its centre (updateDailySoil),
-- the batch waits on a field while its read runs (update), and the pass uses only a read
-- taken for today. A read carried over could predate a cultivation or a sowing, and the
-- day after would report weeds the field no longer has. A read that cannot start, or
-- fails, never holds the batch: that field's pass keeps the ring average.
local WEED_READ_SLICE_M = 30

--- #1037: queue a whole-field weed read for the given batch day (a field already queued
--- is not queued twice; a queued read that has not started yet now serves this day).
--- Needs the engine field's density-map polygon (Field.lua:170).
---@param fieldId number
---@param fsField table   g_fieldManager field
---@param day number      the daily batch this read is for
function SoilFertilitySystem:_requestWeedFieldRead(fieldId, fsField, day)
    if g_server == nil then return end
    if not (fsField and type(fsField.getDensityMapPolygon) == "function") then return end
    self._weedReadQueue  = self._weedReadQueue or {}
    self._weedReadQueued = self._weedReadQueued or {}
    if self._weedReadQueued[fieldId] then
        for _, job in ipairs(self._weedReadQueue) do
            if job.fieldId == fieldId then job.day = day end
        end
        return
    end
    self._weedReadQueued[fieldId] = true
    table.insert(self._weedReadQueue, { fieldId = fieldId, fsField = fsField, day = day })
end

--- #1037: true while the field's whole-field weed read is queued or running.
function SoilFertilitySystem:_weedReadPending(fieldId)
    return self._weedReadQueued ~= nil and self._weedReadQueued[fieldId] == true
end

--- #1037: queue today's whole-field weed read for every active field whose daily pass
--- will sample weeds: the setting on, a field the sim has not put to sleep, not a meadow,
--- not grassland, and a managed crop at the centre (the same gates the daily pass
--- applies). Server only.
function SoilFertilitySystem:_queueDailyWeedReads()
    if g_server == nil then return end
    if not (self.settings.weedPressure and SoilConstants.WEED_PRESSURE) then return end
    local nonCrops = (SoilConstants.YIELD_SENSITIVITY and SoilConstants.YIELD_SENSITIVITY.NON_CROP_NAMES) or {}
    for _, fieldId in ipairs(self._activeFieldList or {}) do
        local field = self.fieldData[fieldId]
        local cropLower = field and field.lastCrop and string.lower(field.lastCrop) or nil
        -- The daily pass's FieldSentry gate (_processOneDailyField): a field put to sleep
        -- skips the pass, and a meadow returns before the weed block, so neither may queue
        -- a read or hold the batch for one. The pass calls refreshContract first; this
        -- queue does not, and accepts a one-day lag on a contract that starts or ends
        -- today. refreshContract asks every contract provider and the deco detector, and
        -- here that would run for every active field in the one frame the batch is queued.
        -- On the day of a flip the lag costs at most one unused read or one day on the
        -- ring average, never a stale value (the pass uses a read only for its own day).
        -- The meadow toggle has no lag: refreshContract never changes it.
        local asleep, meadow = false, false
        if FieldSentry_API ~= nil and type(FieldSentry_API.isFieldSimDisabled) == "function" then
            local disabled, _, isMeadow = FieldSentry_API.isFieldSimDisabled(fieldId)
            asleep = disabled == true
            meadow = isMeadow == true
        end
        if field and not asleep and not meadow and not (cropLower and nonCrops[cropLower]) then
            local fsField = self:_fsFieldFor(fieldId)
            if fsField and self:_weedCentreState(fsField, fieldId) then
                self:_requestWeedFieldRead(fieldId, fsField, self._dailyBatchDay)
            end
        end
    end
end

--- #1037: build one read. One pixel count for EVERY value the weed map can hold, so each
--- pixel of the polygon lands in exactly one count and their sum is the field's own pixel
--- total: the denominator is counted here, not taken from execute's return values. A live
--- state weighs its factor; 0, a withered state (#1032) and a value with no factor weigh 0.
---@return boolean started
function SoilFertilitySystem:_startWeedFieldRead(job)
    local weedSystem = g_currentMission and g_currentMission.weedSystem
    if weedSystem == nil or g_terrainNode == nil then return false end
    local mapId, firstChannel, numChannels = weedSystem:getDensityMapData()
    local factors = weedSystem:getFactors()
    local area = job.fsField:getDensityMapPolygon()
    if mapId == nil or type(numChannels) ~= "number" or type(factors) ~= "table" or area == nil then
        return false
    end

    local withered = self:_getWitheredWeedStates()
    local modifier = DensityMapModifier.new(mapId, firstChannel, numChannels, g_terrainNode)
    local multi = DensityMapMultiModifier.new()
    local values = 1
    for _ = 1, numChannels do values = values * 2 end
    job.weightOf = {}
    for value = 0, values - 1 do
        local filter = DensityMapFilter.new(modifier)
        filter:setValueCompareParams(DensityValueCompareType.EQUAL, value)
        local name = "weed" .. value
        multi:addExecuteGet(name, modifier, filter)
        local factor = factors[value]
        local live = type(factor) == "number" and factor > 0 and not withered[value]
        job.weightOf[name] = live and factor or 0
    end
    area:applyToModifier(multi)
    job.multi = multi
    job.minZ, job.maxZ = multi:getPolygonMinMaxZ()
    job.curZ = job.minZ
    job.weighted, job.pixels = 0, 0
    return true
end

--- #1037: read one slice of the running job; store the field's factor, tagged with the
--- day it was taken for, when the last slice is done. Each slice resets the stats and
--- counts into a fresh table, so the sum is right whether the engine reports a slice's
--- counts or its running total.
---@return boolean finished
function SoilFertilitySystem:_readWeedFieldSlice(job)
    local multi = job.multi
    if job.minZ ~= nil then
        local toZ = math.min(job.curZ + WEED_READ_SLICE_M, job.maxZ)
        multi:setPolygonClipRegion(job.curZ, toZ)
        job.curZ = toZ
    end
    multi:resetStats()
    local counts = {}
    multi:execute(nil, counts)
    for name, weight in pairs(job.weightOf) do
        local n = counts[name] or 0
        job.pixels   = job.pixels + n
        job.weighted = job.weighted + n * weight
    end
    if job.minZ ~= nil and job.curZ < job.maxZ then return false end

    if job.pixels > 0 then
        self._weedFieldReads = self._weedFieldReads or {}
        local factor = math.max(0, math.min(1, job.weighted / job.pixels))
        self._weedFieldReads[job.fieldId] = { day = job.day, factor = factor, pixels = job.pixels }
        SoilLogger.debug("[#1037] whole-field weed read: field=%d day=%s factor=%.3f pixels=%d",
            job.fieldId, tostring(job.day), factor, job.pixels)
    end
    return true
end

--- #1037: advance the whole-field weed read by one slice. Called every frame from
--- update(); server only.
function SoilFertilitySystem:_weedReadTick()
    if g_server == nil then return end
    local job = self._weedReadActive
    if job == nil then
        local queue = self._weedReadQueue
        if queue == nil or #queue == 0 then return end
        job = table.remove(queue, 1)
        local okS, started = pcall(self._startWeedFieldRead, self, job)
        if not (okS and started) then
            if not okS then
                SoilLogger.debug("[#1037] whole-field weed read could not start for field %d: %s",
                    job.fieldId, tostring(started))
            end
            self._weedReadQueued[job.fieldId] = nil
            return
        end
        self._weedReadActive = job
    end
    local okR, finished = pcall(self._readWeedFieldSlice, self, job)
    if not okR then
        SoilLogger.debug("[#1037] whole-field weed read failed for field %d: %s", job.fieldId, tostring(finished))
    end
    if not okR or finished then
        self._weedReadActive = nil
        self._weedReadQueued[job.fieldId] = nil
    end
end

--- #1037: the engine field for a Soil field id (the daily pass's own lookup).
---@param fieldId number
---@return table|nil g_fieldManager field
function SoilFertilitySystem:_fsFieldFor(fieldId)
    if not (g_fieldManager and g_fieldManager.fields) then return nil end
    local fsField = g_fieldManager.fields[fieldId]
    if fsField and fsField.farmland and fsField.farmland.id == fieldId then return fsField end
    for _, f in ipairs(g_fieldManager.fields) do
        if f and f.farmland and f.farmland.id == fieldId then return f end
    end
    return nil
end

--- The centre read gates the whole weed sample: only trust weed data when a managed
--- (non-forage) crop is actually present. Bare/UNKNOWN or grass/forage → nil.
---@return table|nil fs the field's FieldState, updated at the centre
---@return number|nil centreFruit
function SoilFertilitySystem:_weedCentreState(fsField, fieldId)
    if not (fsField and fsField.posX and fsField.posZ) then return nil end
    if not self._fieldStateCache then self._fieldStateCache = {} end
    if not self._fieldStateCache[fieldId] then
        local cok, cfs = pcall(FieldState.new)
        self._fieldStateCache[fieldId] = (cok and cfs) and cfs or false
    end
    local fs = self._fieldStateCache[fieldId]
    if not fs then return nil end

    local nonCrops = (SoilConstants.YIELD_SENSITIVITY and
        SoilConstants.YIELD_SENSITIVITY.NON_CROP_NAMES) or {}

    local ok = pcall(function() fs:update(fsField.posX, fsField.posZ) end)
    if not (ok and fs.isValid and fs.fruitTypeIndex ~= FruitType.UNKNOWN) then
        return nil
    end
    local centreFruit = fs.fruitTypeIndex
    local fruitDesc   = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(centreFruit)
    local fruitName   = (fruitDesc and fruitDesc.name and string.lower(fruitDesc.name)) or ""
    if nonCrops[fruitName] then return nil end
    return fs, centreFruit
end

--- The field's weed factor for the daily pass, in [0,1], or 0 when no managed crop is
--- present at the centre (bare/grass/forage skip exactly as before). #1037: the whole-field
--- read taken for today's pass (see _queueDailyWeedReads); without one, the average of the
--- centre and two rings. A ring point counts only if
--- it is valid, carries the SAME crop as the centre, and (when the engine reports it) sits
--- in this field's farmland, so roads and neighbouring parcels are rejected. On a small
--- field where every ring point is rejected this collapses to the old centre-only read.
---@param fsField table   g_fieldManager field (has posX/posZ, farmland)
---@param fieldId number
function SoilFertilitySystem:_sampleFieldWeedFactor(fsField, fieldId)
    local fs, centreFruit = self:_weedCentreState(fsField, fieldId)
    if not fs then return 0 end

    -- #1037: the whole field, from a read taken for this day's pass and no other.
    local read = self._weedFieldReads and self._weedFieldReads[fieldId]
    if read ~= nil and read.day == self._dailyBatchDay then return read.factor end

    -- Dead (herbicide-withered) weeds read as 0: vanilla already applies their harvest
    -- factor, and they neither compete nor draw nutrients (#1030).
    local withered = self:_getWitheredWeedStates()
    local function liveWeedFactor()
        if fs.weedState ~= nil and withered[fs.weedState] then return 0 end
        return fs.weedFactor or 0
    end

    local sum   = liveWeedFactor()
    local count = 1

    for i = 2, #WEED_SAMPLE_OFFSETS do
        local off    = WEED_SAMPLE_OFFSETS[i]
        local px, pz = fsField.posX + off[1], fsField.posZ + off[2]
        local pok = pcall(function() fs:update(px, pz) end)
        if pok and fs.isValid and fs.fruitTypeIndex == centreFruit then
            -- farmlandId is 0 until the engine populates it; treat 0/nil as "unknown,
            -- accept" and only reject on a definite different-farmland reading.
            local farmOk = (fs.farmlandId == nil) or (fs.farmlandId == 0) or (fs.farmlandId == fieldId)
            if farmOk then
                sum   = sum + liveWeedFactor()
                count = count + 1
            end
        end
    end

    return sum / count
end

function SoilFertilitySystem:_processOneDailyField(fieldId, field)
    -- FieldSentry gate (#651): a field the player has put to sleep (manual blacklist)
    -- - or that a later phase disables (deco/NPC/farmland) - skips the daily
    -- depletion/recovery/leaching/seasonal pass entirely, so its soil values freeze
    -- at whatever they were. Single O(1) check; no equation code below is touched.
    local isMeadow = false
    if FieldSentry_API then
        -- Phase 2 (#654): re-evaluate contract status on this same daily-batch seam so
        -- masking tracks active vanilla/NPC contracts without a parallel scheduler. Then
        -- gate. refreshContract is server-authoritative and a no-op on older builds.
        if FieldSentry_API.refreshContract then
            FieldSentry_API.refreshContract(fieldId)
        end
        local disabled, _, meadow = FieldSentry_API.isFieldSimDisabled(fieldId)
        if disabled then return end
        -- Phase 3 (#651): a meadow field still simulates, but on grassland rules.
        isMeadow = meadow == true
    end

    -- SF-18 ESTABLISHMENT FAILURE: the daily kill check is NOT driven per-field
    -- here. It is a Time Guard accrual on the simulation flow class (priority
    -- after the moisture store), with SF's own day tracking as the fallback when
    -- Time Guard is absent; both are pumped from update() via checkDayFallback.
    -- This per-field seam stays out so the sweep fires exactly once per day.

    local limits   = SoilConstants.NUTRIENT_LIMITS
    local recovery = SoilConstants.FALLOW_RECOVERY
    local seasonal = SoilConstants.SEASONAL_EFFECTS
    local phNorm   = SoilConstants.PH_NORMALIZATION
    -- Use snapshots captured at batch-queue time for consistency across all fields
    local currentDay = self._dailyBatchDay
    local season     = self._dailyBatchSeason

    -- Time scaling (Issue #349): normalize daily changes based on month length.
    -- All 'per day' rates are scaled by 1/daysPerMonth so that the total change
    -- per month remains constant regardless of the days-per-period setting.
    local daysPerMonth = self._dailyBatchDaysPerPeriod
        or (g_currentMission and g_currentMission.environment and g_currentMission.environment.daysPerPeriod) or 1
    local timeFactor = 1.0 / daysPerMonth

    -- ── Buffer / coverage reset ──────────────────────────────────────────────
    field.nutrientBuffer          = {}
    field.coveredCells            = {}
    field.coveredCellCount        = 0
    field.coveredAreaHa           = 0
    field.coverageFraction        = 0
    field.dailyCoverageCells      = {}
    field._covLastX               = nil
    field._covLastZ               = nil
    field._farmlandAreaConfirmed  = nil

    -- Session spray coverage (pass %) also resets on day change - stale coverage
    -- from a previous day must not suppress the next legitimate spraying run.
    field.sessionCoverageHa       = 0
    field.sessionCoverageFraction = 0
    field.sessionCoverageCells    = {}
    field.sessionOverlapOdo, field.sessionOverlapBy = nil, nil   -- MAINTENANCE row 234
    field.dailyOverlapCells       = nil   -- #1098: the 2 m daily cells, rebuilt lazily
    field.sessionLastProduct      = nil
    field._geometricCoverageOwner = nil  -- #753
    field.sprayTrailPts           = nil

    -- ── Compaction natural decay ─────────────────────────────────────────────
    if self.settings.compactionEnabled and SoilConstants.COMPACTION then
        local cp = SoilConstants.COMPACTION
        if (field.compaction or 0) > 0 then
            local tunComp = getTuningMult(self.settings, "tuningCompactionDecay", "ZERO_MULT")
            -- Route through _applyCompactionDecay so the recovery sticks: shaving
            -- field.compaction alone was wiped by the next per-cell rewrite.
            self:_applyCompactionDecay(field, cp.NATURAL_DECAY_PER_DAY * timeFactor * tunComp, fieldId)
        end
    end

    -- ── CD-9: Per-MOA resistance daily decay ────────────────────────────────
    -- Each unused month decays resistance scores by 15% (RESISTANCE_DECAY_MONTHLY).
    -- Calendar-normalized: the per-day multiplier is DECAY^(1/daysPerPeriod) so the
    -- monthly decay is identical on 1-day and 28-day months.
    if SoilConstants.RESISTANCE and field.resistance then
        local decayPerDay = SoilConstants.RESISTANCE.DECAY_MONTHLY ^ (1 / daysPerMonth)
        for mode, val in pairs(field.resistance) do
            if val > 0 then
                field.resistance[mode] = val * decayPerDay
                if field.resistance[mode] < 0.01 then field.resistance[mode] = 0 end
            end
        end
    end

    -- ── Meadow profile branch (FieldSentry Phase 3, #651) ────────────────────
    -- A field the player flagged as a meadow follows grassland rules instead of the
    -- crop-rotation logic below: gentle nutrient regrowth, slow pH drift, stable organic
    -- matter, and no rotation/seasonal-harvest penalties. FieldSentry only supplies the
    -- toggle; the profile itself lives here in S&F (locked decision, #651). The shared
    -- housekeeping above (buffer/coverage/freeze reset, compaction decay) already ran.
    if isMeadow then
        self:_applyMeadowProfile(fieldId, field, timeFactor, limits)
        return
    end

    -- ── Host step (#1210, src/carry/HostStep.lua) ───────────────────────────
    -- After the FieldSentry gate and the meadow return, outside the pest and disease
    -- setting gates, so a setting that is off loses no months and no host change. First
    -- the shared month clock of the carry records (field._carryMonths), then the host
    -- step: hostEvent = { ended, started, pendingEnd } for the pest and disease blocks.
    self:_carryElapsedMonths(field)
    self:_diseaseCarryDecay(field)   -- #1210 rule 1: records decay first, outside the gate
    -- The residue surface and the peak pressure of this crop, before a host start in this
    -- same pass resets them (a crop change: the ended crop's record keeps both).
    local tillSurfaceAtEnd = self:_tillSurface(field)
    local hostPeakAtEnd = field.hostPeak
    local hostEvent = self:_hostStep(fieldId, field)
    -- #1210 rules 2 and 3, outside the disease setting gate (the records are field state,
    -- like the decay): a host end turns the crop's peak pressure into an inoculum record and
    -- clears the field; a host start clears the last crop's harvest snapshot.
    if hostEvent.ended then
        self:_diseaseHostEnd(fieldId, field, hostEvent.ended, currentDay, tillSurfaceAtEnd, hostPeakAtEnd)
    end
    if hostEvent.started then self:_diseaseHostStart(field) end

    -- ── SF-56: tillage-class decomposition multiplier ──────────────────────
    local fsField = self:_findFieldObject(fieldId)
    local tillMult = 1.0
    if fsField and fsField.posX and fsField.posZ then
        tillMult = self:_tillageDecompMult(fsField.posX, fsField.posZ)
    end

    -- ── Passive organic-matter oxidation (#695) ──────────────────────────────
    -- Humus oxidizes continuously; without organic returns OM slowly declines. Fallow
    -- recovery (below) adds it back so an idle field still nets positive (+0.005/day),
    -- while a field under active cropping with no organic inputs loses ground over seasons.
    -- Floored so passive decay alone never grinds soil down to nothing. Meadows are exempt
    -- (the grassland profile above returned already, and only ever builds OM).
    local omDyn = SoilConstants.OM_DYNAMICS
    if omDyn and (omDyn.DAILY_DECAY or 0) > 0 then
        local om = field.organicMatter or SoilConstants.FIELD_DEFAULTS.organicMatter
        field.organicMatter = math.max(omDyn.DECAY_FLOOR or 0, om - omDyn.DAILY_DECAY * tillMult * timeFactor)
    end

    -- ── Fallow recovery ──────────────────────────────────────────────────────
    -- Fallow threshold also scales so it represents the same 'agricultural time' (months)
    local daysSinceFallow = currentDay - (field.lastHarvest or 0)
    if daysSinceFallow > SoilConstants.TIMING.FALLOW_THRESHOLD * daysPerMonth then
        local tunFallow = getTuningMult(self.settings, "tuningFallowRecovery", "ZERO_MULT")
        field.nitrogen      = math.min(limits.MAX, field.nitrogen      + recovery.nitrogen * timeFactor * tunFallow)
        field.phosphorus    = math.min(limits.MAX, field.phosphorus    + recovery.phosphorus * timeFactor * tunFallow)
        field.potassium     = math.min(limits.MAX, field.potassium     + recovery.potassium * timeFactor * tunFallow)
        field.organicMatter = math.min(limits.ORGANIC_MATTER_MAX,
                                       field.organicMatter + recovery.organicMatter * timeFactor * tunFallow)
    elseif field.noTillActive and omDyn and (omDyn.NO_TILL_DAILY_CREDIT or 0) > 0 then
        -- #738 no-till OM: an ACTIVE crop drilled into untilled residue accrues a small
        -- daily OM gain (the preserved residue mat humifying). Fenced against the fallow
        -- recovery above via this elseif, so the two can never stack; applies only while a
        -- crop grows (outside the fallow window). Smaller than the daily decay it offsets,
        -- so no-till still drifts down slightly day to day but skips the per-pass tillage
        -- oxidation entirely - the season-long reason no-till out-builds every tilled type.
        field.organicMatter = math.min(limits.ORGANIC_MATTER_MAX,
                                       (field.organicMatter or 0) + omDyn.NO_TILL_DAILY_CREDIT * timeFactor)
    end

    -- ── Seasonal nitrogen shift ──────────────────────────────────────────────
    if self.settings.seasonalEffects and season then
        local tunSeas = getTuningMult(self.settings, "tuningSeasonalStrength", "ZERO_MULT")
        if season == seasonal.SPRING_SEASON then
            field.nitrogen = math.min(limits.MAX, field.nitrogen + seasonal.SPRING_NITROGEN_BOOST * timeFactor * tunSeas)
        elseif season == seasonal.FALL_SEASON then
            field.nitrogen = math.max(limits.MIN, field.nitrogen - seasonal.FALL_NITROGEN_LOSS * timeFactor * tunSeas)
        end
    end

    -- ── Crop rotation spring bonus ───────────────────────────────────────────
    -- Legume N balance bookkeeping: with crop rotation off, a spring start settles an owed
    -- legume credit, so turning rotation on years later does not pay an old harvest.
    if not self.settings.cropRotation and season == seasonal.SPRING_SEASON
       and self._batchLastSeason ~= seasonal.SPRING_SEASON and self:_legumeCreditOwed(field) then
        field.legumeCreditHa = 0
    end
    if self.settings.cropRotation and season then
        -- The credit after a soybean, pea or bean harvest stands for the N its roots and
        -- residue leave. It is owed once per harvest (legumeCreditHa), whatever is grown
        -- before or after, so a fallow field, a reload in spring (lastSeason is not saved,
        -- so the first batch after a load looks like a spring transition) and a time skip
        -- longer than the window cannot arm it again. The rate per spring period is fixed when the
        -- window opens (legumeCreditRate), scaled by the legume share of the farmland record.
        -- Forage legumes keep the older rule: no stored rate, LEGUME_BONUS_N_PER_DAY.
        local cr = SoilConstants.CROP_ROTATION
        -- First day of spring transition: initialise bonus counter if eligible
        if season == seasonal.SPRING_SEASON and self._batchLastSeason ~= seasonal.SPRING_SEASON then
            local windowFree = (field.rotationBonusDaysLeft or 0) == 0
            if self:_legumeCreditOwed(field) then
                -- A running window with a stored rate (a load in spring) is not replaced:
                -- the harvest stays owed for the next spring start. A window with no stored
                -- rate (a forage window, or one an older version left open) gives way.
                if windowFree or field.legumeCreditRate == nil then
                    local lnb = SoilConstants.LEGUME_N_BALANCE
                    local area = (field.fieldArea and field.fieldArea > 0) and field.fieldArea or 1.0
                    local share = math.min(1.0, field.legumeCreditHa / area)
                    field.rotationBonusDaysLeft = cr.LEGUME_BONUS_DAYS * daysPerMonth
                    field.legumeCreditRate = lnb.BONUS_N_PER_DAY * share
                    field.legumeCreditHa = 0
                end
            elseif windowFree and field.lastCrop and field.lastCrop2 then
                local c1 = string.lower(field.lastCrop)
                local c2 = string.lower(field.lastCrop2)
                if self:_isForageLegume(c1) and not cr.LEGUMES[c2] then
                    -- Bonus duration also scales to match month length
                    field.rotationBonusDaysLeft = cr.LEGUME_BONUS_DAYS * daysPerMonth
                    field.legumeCreditRate = nil
                end
            end
        end
        -- Apply daily bonus while counter > 0 during spring
        if season == seasonal.SPRING_SEASON and (field.rotationBonusDaysLeft or 0) > 0 then
            -- A window with no stored rate is a forage window, or one that an older version
            -- opened: both pay LEGUME_BONUS_N_PER_DAY.
            local perDay = tonumber(field.legumeCreditRate) or cr.LEGUME_BONUS_N_PER_DAY
            field.nitrogen = math.min(limits.MAX, field.nitrogen + perDay * timeFactor)
            field.rotationBonusDaysLeft = field.rotationBonusDaysLeft - 1
            if field.rotationBonusDaysLeft <= 0 then field.legumeCreditRate = nil end
        end
    end
    -- Unpaid days of a window with a stored rate lapse when spring ends, also when crop
    -- rotation was turned off during the window.
    if season and season ~= seasonal.SPRING_SEASON and field.legumeCreditRate ~= nil then
        field.rotationBonusDaysLeft = 0
        field.legumeCreditRate = nil
    end

    -- ── Legume live nitrogen fixation while standing (#674) ──────────────────
    -- A growing legume fixes atmospheric nitrogen through its root nodules. Most of
    -- that nitrogen is consumed by the plant itself, so this live trickle is kept
    -- deliberately small; the real soil payoff still arrives as the post-crop rotation
    -- bonus above, when roots and residue break down. sownCrop is the currently-drilled
    -- crop (set on seeding, cleared on harvest) so the trickle runs only while the legume
    -- is actually in the ground, and pauses over winter dormancy. Reuses the cropRotation
    -- setting - nothing new to switch on. Meadow legumes (clover/luzerne) are handled by
    -- the meadow profile's sward fixation and returned earlier, so no double-counting.
    if self.settings.cropRotation and season ~= seasonal.WINTER_SEASON then
        local cr = SoilConstants.CROP_ROTATION
        local sown = field.sownCrop and string.lower(field.sownCrop) or nil
        if sown and cr.LEGUMES[sown] then
            field.nitrogen = math.min(limits.MAX, field.nitrogen + cr.LEGUME_GROWTH_N_PER_DAY * timeFactor)
        end
    end

    -- ── Taproot bio-drilling decompaction while standing (#687) ──────────────
    -- Deep-rooting crops (oilseed radish, and to a lesser extent canola) drive roots
    -- through compacted layers, easing compaction biologically as they grow. A slow,
    -- passive helper on top of natural decay - never a subsoiler replacement. Mirrors the
    -- daily natural-decay reduction (field-average), respects the same decay tuning, and
    -- pauses over winter dormancy. sownCrop keeps it running only while the crop stands.
    if self.settings.compactionEnabled and SoilConstants.COMPACTION
       and (field.compaction or 0) > 0 and season ~= seasonal.WINTER_SEASON then
        local cp   = SoilConstants.COMPACTION
        local sown = field.sownCrop and string.lower(field.sownCrop) or nil
        local taprootMult = sown and cp.TAPROOT_CROPS and cp.TAPROOT_CROPS[sown] or nil
        if taprootMult then
            local tunComp = getTuningMult(self.settings, "tuningCompactionDecay", "ZERO_MULT")
            -- Same persistence fix as natural decay: the bio-drilling gain must land on
            -- compactionSum/zoneData or the next subsoiler/wheel pass erases it.
            self:_applyCompactionDecay(field,
                cp.TAPROOT_DECOMPACT_PER_DAY * taprootMult * timeFactor * tunComp, fieldId)
        end
    end

    -- ── pH slow drift toward neutral ─────────────────────────────────────────
    -- [SF-79] routed through the positional writer; the scalar is republished
    -- from the derived report.
    if type(self._phApplyField) == "function" then
        self:_phApplyField(fieldId, PositionalPH.OP_NORMALIZE, phNorm.RATE * timeFactor,
            limits.PH_NEUTRAL_LOW, limits.PH_NEUTRAL_HIGH, 'daily')
    else
        if field.pH < limits.PH_NEUTRAL_LOW then
            field.pH = math.min(limits.PH_NEUTRAL_LOW, field.pH + phNorm.RATE * timeFactor)
        elseif field.pH > limits.PH_NEUTRAL_HIGH then
            field.pH = math.max(limits.PH_NEUTRAL_HIGH, field.pH - phNorm.RATE * timeFactor)
        end
    end

    -- ── Weed pressure - sourced from game's native weed density map ─────────
    -- weedPressure is now derived from FieldState.weedFactor (the game's weed
    -- density map) rather than a hand-rolled accumulation model. This means
    -- plant canopy closure, herbicide, cultivation and plowing all suppress
    -- weeds through the game's own systems; we just read the result each day.
    if self.settings.weedPressure and SoilConstants.WEED_PRESSURE then
        local cropLower = field.lastCrop and string.lower(field.lastCrop) or nil
        local isGrassland = cropLower and
            SoilConstants.YIELD_SENSITIVITY and
            SoilConstants.YIELD_SENSITIVITY.NON_CROP_NAMES and
            SoilConstants.YIELD_SENSITIVITY.NON_CROP_NAMES[cropLower]

        if not isGrassland then
            local wp = SoilConstants.WEED_PRESSURE

            -- Tick herbicideDaysLeft counter.
            -- When protection expires: reset session coverage so the next application
            -- requires a full field pass again rather than triggering on the first tick.
            -- Do NOT force WEED_STATE_CLEAR - state 7 (withered) transitions to 0
            -- naturally via the vanilla WeedSystem; forcing it here causes an abrupt
            -- "weeds vanish instantly" when time is fast-forwarded.
            if (field.herbicideDaysLeft or 0) > 0 then
                field.herbicideDaysLeft = field.herbicideDaysLeft - 1
                if field.herbicideDaysLeft == 0 then
                    field.sessionCoverageHa       = 0
                    field.sessionCoverageFraction = 0
                    field.sessionCoverageCells    = {}
                    field.sessionOverlapOdo, field.sessionOverlapBy = nil, nil   -- MAINTENANCE row 234
                    field.sessionLastProduct      = nil
                    field._geometricCoverageOwner = nil  -- #753
                    field.sprayTrailPts           = nil
                end
            end

            -- Sample FieldState.weedFactor from the game's weed density map.
            -- weedFactor: 0.0 = clean, 1.0 = fully weedy (matches FieldState default
            -- and getHarvestScaleMultiplier semantics - higher = more yield penalty).
            -- Sample the game's weed factor across the field (multi-point average).
            -- Grass/forage and bare fields skip inside the helper (returns 0), matching
            -- the old centre-only guard. See _sampleFieldWeedFactor.
            local gameWeedFactor = 0.0
            if g_fieldManager and g_fieldManager.fields then
                gameWeedFactor = self:_sampleFieldWeedFactor(self:_fsFieldFor(fieldId), fieldId)
            end
            -- When herbicide is active the game's density map still shows dying weeds for
            -- 1-2 days - reading it would overwrite the pressure reduction from onHerbicideApplied.
            -- Under protection, or when herbicide was applied today (even partial coverage), only
            -- allow pressure to decrease - never let the daily weedFactor read undo a reduction.
            -- herbicideAppliedDay is set by onHerbicideApplied (FERTILIZER_PROFILES path);
            -- herbicideDailyApplied is set by the direct-application path - check both.
            local herbicideAppliedToday =
                (self.herbicideDailyApplied and
                 self.herbicideDailyApplied[fieldId] and
                 self.herbicideDailyApplied[fieldId].day == currentDay)
                or (self.herbicideAppliedDay[fieldId] == currentDay)
            local target = math.max(0, math.min(100, gameWeedFactor * 100))
            if (field.herbicideDaysLeft or 0) > 0 or herbicideAppliedToday then
                -- Under herbicide protection: only allow pressure to decrease
                field.weedPressure = math.min(field.weedPressure or 0, target)
            else
                local current = field.weedPressure or 0
                if target > current then
                    -- Cap the daily increase to prevent reload/time-skip spikes (#536)
                    local maxIncrease = SoilConstants.WEED_PRESSURE.MAX_DAILY_INCREASE or 20
                    field.weedPressure = math.min(target, current + maxIncrease)
                else
                    field.weedPressure = target
                end
            end

            -- Sync zone cells so overlay map matches field-level weed pressure.
            -- Zone WP is only written during event-driven paths (spray/plow/cultivate),
            -- so without this propagation the overlay always shows stale 0 while the
            -- HUD shows the live FieldState-derived value.
            if field.zoneData then
                for _, cell in pairs(field.zoneData) do
                    cell.weedPressure = field.weedPressure
                end
            end

            -- Weeds consume nutrients
            if field.weedPressure > 0 then
                local pRatio = field.weedPressure / 100
                field.nitrogen   = math.max(limits.MIN, field.nitrogen   - (wp.NUTRIENT_DEPLETION_N or 0) * pRatio * timeFactor)
                field.phosphorus = math.max(limits.MIN, field.phosphorus - (wp.NUTRIENT_DEPLETION_P or 0) * pRatio * timeFactor)
                field.potassium  = math.max(limits.MIN, field.potassium  - (wp.NUTRIENT_DEPLETION_K or 0) * pRatio * timeFactor)
            end
        end
    end

    -- ── Pest pressure daily growth ───────────────────────────────────────────
    -- Skip pest growth for grassland / non-crop fields (grass, drygrass, clover, etc.)
    local _ys           = SoilConstants.YIELD_SENSITIVITY
    local _isGrassField = _ys and _ys.NON_CROP_NAMES and
        _ys.NON_CROP_NAMES[string.lower(field.lastCrop or "")]
    if self.settings.pestPressure and SoilConstants.PEST_PRESSURE and not _isGrassField then
        local pp = SoilConstants.PEST_PRESSURE

        if (field.insecticideDaysLeft or 0) > 0 then
            field.insecticideDaysLeft = field.insecticideDaysLeft - 1
        end

        if (field.insecticideDaysLeft or 0) <= 0 then
            local pressure = field.pestPressure or 0
            local baseRate
            if     pressure < pp.LOW    then baseRate = pp.GROWTH_RATE_LOW
            elseif pressure < pp.MEDIUM then baseRate = pp.GROWTH_RATE_MID
            elseif pressure < pp.HIGH   then baseRate = pp.GROWTH_RATE_HIGH
            else                             baseRate = pp.GROWTH_RATE_PEAK
            end

            local seasonMult = 1.0
            if season then
                if     season == 1 then seasonMult = pp.SEASONAL_SPRING
                elseif season == 2 then seasonMult = pp.SEASONAL_SUMMER
                elseif season == 3 then seasonMult = pp.SEASONAL_FALL
                elseif season == 4 then seasonMult = pp.SEASONAL_WINTER
                end
            end

            local cropMult = 1.0
            if field.lastCrop then
                cropMult = pp.CROP_SUSCEPTIBILITY[string.lower(field.lastCrop)] or 1.0
            end

            local rainBonus = 0
            do
                -- #740: real rain, topped up by the short-month climate fill on dry days.
                local rs = self:getEffectiveRainScale()
                if rs > SoilConstants.RAIN.MIN_RAIN_THRESHOLD then rainBonus = pp.RAIN_BONUS end
            end

            local tunPest = getTuningMult(self.settings, "tuningPestGrowth", "ZERO_MULT")
            field.pestPressure = math.min(100, pressure + ((baseRate * seasonMult * cropMult * tunPest) + rainBonus) * timeFactor)
        end
    end

    -- ── Disease pressure daily growth ────────────────────────────────────────
    if self.settings.diseasePressure and SoilConstants.DISEASE_PRESSURE then
        local dp = SoilConstants.DISEASE_PRESSURE
        local cm = SoilConstants.DISEASE_CLIMATE_MOISTURE[self.settings.diseaseMoisture or 2]
            or SoilConstants.DISEASE_CLIMATE_MOISTURE[2]

        -- #740: real rain, topped up by the short-month climate fill - drives the wet/dry-day
        -- cycle (dryDayCount) the disease model needs, which barely moves on short in-game months.
        local rs = self:getEffectiveRainScale()
        local isRaining = rs > SoilConstants.RAIN.MIN_RAIN_THRESHOLD

        if isRaining then
            field.dryDayCount = 0
        else
            field.dryDayCount = (field.dryDayCount or 0) + 1
        end

        if (field.fungicideDaysLeft or 0) > 0 then
            field.fungicideDaysLeft = field.fungicideDaysLeft - 1
        end

        -- #1210 rule 4 (src/carry/DiseaseCarry.lua): pressure on a field with no host
        -- becomes a record (the console, the admin page, a setting turned on again).
        self:_diseaseLevelRule(fieldId, field)

        local pressure = field.diseasePressure or 0
        -- #737 option D: two thresholds, not one. Past dryThreshold a dry day still
        -- grows disease, only damped (DRY_GROWTH_MULT). Outright decay waits for a
        -- genuine drought at droughtThreshold. Previously the decay branch was an
        -- `elseif` on dryThreshold, so any dry spell REPLACED growth rather than
        -- slowing it and disease could never establish.
        local dryThreshold     = cm.dryThreshold * daysPerMonth
        local droughtThreshold = dryThreshold * (dp.DROUGHT_THRESHOLD_MULT or 2.0)
        local dryDays          = field.dryDayCount or 0

        -- #1210 rule 5: disease grows only under a stored living host, and not while a
        -- combine cut defers the host end (the harvested field). With no host (or no read
        -- yet) nothing grows and there is no rain bonus.
        local growing = field.hostLive == true and not hostEvent.pendingEnd
        if not growing then
            -- no host: no growth
        elseif dryDays >= droughtThreshold then
            field.diseasePressure = math.max(0, pressure - dp.DRY_DECAY_RATE * cm.dryDecayMult * timeFactor)
        else
            local baseRate
            if     pressure < dp.LOW    then baseRate = dp.GROWTH_RATE_LOW
            elseif pressure < dp.MEDIUM then baseRate = dp.GROWTH_RATE_MID
            elseif pressure < dp.HIGH   then baseRate = dp.GROWTH_RATE_HIGH
            else                             baseRate = dp.GROWTH_RATE_PEAK
            end

            local seasonMult = 1.0
            if season then
                if     season == 1 then seasonMult = dp.SEASONAL_SPRING
                elseif season == 2 then seasonMult = dp.SEASONAL_SUMMER
                elseif season == 3 then seasonMult = dp.SEASONAL_FALL
                elseif season == 4 then seasonMult = dp.SEASONAL_WINTER
                end
            end

            -- #1210: the crop in the ground (the host), not the last harvest.
            local cropMult = dp.CROP_SUSCEPTIBILITY[field.hostCrop or ""] or 1.0

            -- Named-disease layer modifiers: difficulty and soil health. #1210 (D3): the
            -- crop rotation multiplier is gone; the inoculum records model rotation.
            local diff = SoilConstants.DISEASE_DIFFICULTY[self.settings.diseaseDifficulty or 2]
                or SoilConstants.DISEASE_DIFFICULTY[2]
            local diffMult = diff.pressureMult or 1.0
            local soilMult = SoilDiseaseSystem.soilHealthMult(field)

            local rainBonus = isRaining and (dp.RAIN_BONUS * cm.rainBonusMult) or 0
            local tunDis = getTuningMult(self.settings, "tuningDiseaseGrowth", "ZERO_MULT")
            -- Damp growth once the dry threshold is passed but before a real drought.
            -- Applied to the base rate only: rainBonus is already zero on a dry day.
            local dryMult = (dryDays >= dryThreshold) and (dp.DRY_GROWTH_MULT or 0.40) or 1.0
            -- Fungicide protection stops this growth term only.
            local growth = 0
            if (field.fungicideDaysLeft or 0) <= 0 then
                growth = (baseRate * cm.growthMult * seasonMult * cropMult * tunDis * diffMult * soilMult * dryMult) + rainBonus
            end
            -- #1210: the inoculum term. The largest effective record that infects the host
            -- adds S points a month per point, with the season and the dry damping. A
            -- fungicide does not stop it (the record is on the residue or in the soil).
            local inoculum = self:_diseaseInoculum(field, field.hostCrop)
            local inocTerm = SoilConstants.DISEASE_CARRY.S * inoculum * seasonMult * dryMult
            field.diseasePressure = math.min(100, pressure + (growth + inocTerm) * timeFactor)
        end

        -- #1210: the record a host end makes is the peak under the host; no treatment
        -- lowers it.
        if field.hostLive == true then
            field.hostPeak = math.max(field.hostPeak or 0, field.diseasePressure or 0)
        end

        -- Maintain the named active disease over the scalar pressure.
        self:_updateActiveDisease(fieldId, field, season, isRaining, currentDay)
    end

    -- [SF-21] NEIGHBOUR CROSSING: roll the conducive-gated disease boundary
    -- seeding before the pressure pass runs, so a fresh boundary origin gets
    -- spread the same day. Uses the day's transient snapshot (the pre-pass ran
    -- in updateDailySoil ahead of the batch). Protection fence is LAW inside.
    -- Neutral when absent / no snapshot / protected field.
    if g_server ~= nil and NeighbourCrossing and NeighbourCrossing.ENABLED
       and self._neighbourSnapshot and self._neighbourSnapshot[fieldId] then
        local hookMgr = self.hookManager
        if hookMgr then
            NeighbourCrossing:rollDiseaseCrossing(self, fieldId, field,
                self._neighbourSnapshot[fieldId], currentDay)
        end
    end

    -- [SF-19] VARIABLE PEST AND DISEASE PRESSURE: distribute the field-level
    -- pressure onto the per-cell store with ORIGIN and SPREAD. Server-only
    -- (the daily pass is server-authoritative), after the field aggregate is
    -- settled. The field-level model is untouched; this adds only WHERE the
    -- pressure lands and how it moves. Neutral when disabled or no cells.
    if g_server ~= nil and SpatialPressures and SpatialPressures.ENABLED then
        local poly = self:_getFieldPolyVerts(fieldId, field)
        SpatialPressures:run(self, fieldId, field, currentDay, poly,
            self._neighbourSnapshot and self._neighbourSnapshot[fieldId])
    end

    -- ── Burn warning countdown ───────────────────────────────────────────────
    if (field.burnDaysLeft or 0) > 0 then
        field.burnDaysLeft = field.burnDaysLeft - 1
    end

    -- ── Critical field alert (once per season per owned field) ───────────────
    if self.settings.showNotifications and season then
        local threshold = SoilConstants.CRITICAL_ALERT_THRESHOLD or 50
        if field.lastAlertSeason ~= season then
            local urgency = self:getFieldUrgency(fieldId)
            if urgency > threshold then
                local isOwned = false
                local farmId = g_localPlayer and g_localPlayer.farmId
                if farmId and farmId > 0 and g_farmlandManager then
                    local owner = g_farmlandManager:getFarmlandOwner(fieldId)
                    if owner == farmId then isOwned = true end
                end
                if isOwned then
                    self:showNotification(g_i18n:getText("sf_notify_critical_title"),
                        string.format(g_i18n:getText("sf_notify_critical_body"),
                            fieldId, math.floor(urgency)))
                    field.lastAlertSeason = season
                end
            end
        end
    end

    -- NOTE: weed pressure is NOT re-read from the weed density map here.
    -- An older AABB-based sync (readWeedCoverageForFarmland) used to overwrite
    -- field.weedPressure at this point, silently undoing the herbicide-protection
    -- clamp and the MAX_DAILY_INCREASE spike cap applied above (#536) - withered
    -- weeds still count as coverage in that sampler. The FieldState.weedFactor
    -- read above is the single authoritative source.
    local layerSys = self.layerSystem

    -- Refresh the field-uniform yield value painted into the soilYield layer.
    -- getFieldInfo returns the SAME field-average yield % shown on the Soil Monitor
    -- (our modifier, plus any upstream ecosystem cut it folds in - see SCS-002), so
    -- the map layer can never disagree with the monitor or with the grain you
    -- harvest. No managed crop (fallow/grass) → 0 (renders empty).
    do
        local yinfo = self:getFieldInfo(fieldId)
        field.yieldEfficiency = (yinfo and yinfo.yieldEfficiency) or 0
    end

    -- ── Sync all nutrient/pressure layers to density maps ───────────────────
    -- Paint non-perPixel layers (pest/disease/compaction/yield) with the daily average.
    -- N/P/K/pH/OM are skipped (skipPerPixel=true) so per-pixel spray history is
    -- preserved between daily updates.
    if layerSys and layerSys.available then
        local fsField = g_fieldManager and g_fieldManager.fields and g_fieldManager.fields[fieldId]
        if not fsField or not fsField.farmland or fsField.farmland.id ~= fieldId then
            fsField = nil
            if g_fieldManager and g_fieldManager.fields then
                for _, f in ipairs(g_fieldManager.fields) do
                    if f and f.farmland and f.farmland.id == fieldId then
                        fsField = f
                        break
                    end
                end
            end
        end
        if fsField then
            layerSys:writeFieldToLayers(fieldId, field, fsField, true)
        end
    end

    -- ── Broadcast to MP clients ──────────────────────────────────────────────
    if g_server and SoilFieldUpdateEvent then
        SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
    end
end


--- Potassium leach factor for a field's soil class (SoilConstants.RAIN.K_LEACH_BY_SOIL),
--- plus the class it used. Probe order mirrors HookManager:_seedRateSoilFactor
--- (getFieldSoilType, then getSoilType). Neutral 1.0 / nil when SCS is not installed, throws,
--- or returns a class the table does not list, so those fields leach as before. SCS
--- switched off in its settings still reports the class (as for seed rate and wetness).
--- Called per field on the leach path, so: no closures, and each method is checked
--- before it is called (SCS has no getSoilType today; calling nil through pcall would
--- raise and catch an error for every field on every rainy frame).
---@param fieldId number
---@return number factor
---@return string|nil soilClass
function SoilFertilitySystem:potassiumLeachSoilFactor(fieldId)
    local tbl = SoilConstants.RAIN and SoilConstants.RAIN.K_LEACH_BY_SOIL
    if not tbl then return 1.0, nil end
    local csMgr = g_currentMission and g_currentMission.cropStressManager
    if not csMgr then return 1.0, nil end
    local soilClass
    if type(csMgr.getFieldSoilType) == "function" then
        local ok, a = pcall(csMgr.getFieldSoilType, csMgr, fieldId)
        if ok and type(a) == "string" then soilClass = a end
    end
    if soilClass == nil and type(csMgr.getSoilType) == "function" then
        local ok2, b = pcall(csMgr.getSoilType, csMgr, fieldId)
        if ok2 and type(b) == "string" then soilClass = b end
    end
    if soilClass == nil then return 1.0, nil end
    soilClass = string.lower(soilClass)
    local f = tbl[soilClass]
    if type(f) ~= "number" or f < 0 then return 1.0, nil end
    return f, soilClass
end


-- Apply rain effects
-- PHASE 1: Only leach owned/active fields - unowned parcels don't need
-- per-frame nutrient calculations since no player is managing them.
-- NOTE: This function is called every frame during rain. The per-frame leach is
-- intentional and correctly physics-integrated via dt scaling, unlike the daily batch.
-- RWE active event id → leaching multiplier (applied to all nutrients during rain)
local RWE_LEACH_MULTIPLIERS = {
    fertilizer_penalty = 1.35,
    crop_yield_penalty = 1.20,
    fertilizer_bonus   = 0.80,
    crop_yield_bonus   = 0.85,
}

-- Nutrient leaching from sustained soil moisture. Driven by rain (rainScale > 0) and/or,
-- when SeasonalCropStress is present, irrigation (SCS-001): a field's SCS moisture reads
-- into the same leach factor, so watering is a trade-off rather than a free yield lever.
-- Firewall: SF is the sole writer of its N/P/K; it only READS SCS moisture, never writes it.
-- When SCS is absent (moisture nil) this is byte-identical to the original rain-only leach.
-- dt is LEACH time in ms: onEnvironmentUpdate converts the frame's real ms with
-- _leachTimeFactor.
function SoilFertilitySystem:applyRainEffects(dt, rainScale)
    if not self.settings.enabled or not self.settings.rainEffects then return end
    -- Server only (single player and a listen-server host have g_server): a multiplayer
    -- client holds a copy of fieldData that the server's sync events replace, so a local
    -- leach would change the copy between syncs and drift from the server.
    if g_server == nil then return end
    -- #1177: frozen ground takes in no water. Covers both callers (rain, SCS moisture).
    if self.frozenGround ~= nil and self.frozenGround:isFrozen() then return end
    rainScale = rainScale or 0

    local rain = SoilConstants.RAIN
    local limits = SoilConstants.NUTRIENT_LIMITS

    -- Scale leaching by active RWE event if present
    local rweMultiplier = 1.0
    local rwe = g_currentMission and g_currentMission.randomWorldEvents
    if rwe and rwe.EVENT_STATE then
        rweMultiplier = RWE_LEACH_MULTIPLIERS[rwe.EVENT_STATE.activeEvent] or 1.0
    end

    local tunRain = getTuningMult(self.settings, "tuningRainLeaching", "ZERO_MULT")
    local baseFactor = dt * rain.LEACH_BASE_FACTOR * rweMultiplier * tunRain

    -- SCS-001: bind the SCS moisture reader once. g_cropStressManager is per-mod scoped
    -- and NOT visible from here; the reliable cross-mod handle is the mission bridge
    -- g_currentMission.cropStressManager (mirrors our own mission.soilFertilityManager).
    local csMgr = g_currentMission and g_currentMission.cropStressManager
    local moistThreshold = rain.IRRIGATION_LEACH_THRESHOLD
    -- #740 per-day precedence (replaces the blanket preset guard): one precipitation
    -- authority per day. A FILLED-wet day is SF-supplied precipitation (the fill topped up
    -- a dry short-month sky), so SCS's rain-reflecting moisture LEVEL is NOT counted - part
    -- of it reflects the real weather SF is now standing in for, and counting both would
    -- double-count precipitation. Real IRRIGATION is still counted, read as the irrigation-
    -- only RATE (getIrrigationRate) so a pivot-watered field still leaches on a filled day.
    -- A REAL rain day (filledDay=false) keeps the full rain + SCS-moisture model unchanged,
    -- so this is byte-identical whenever the fill is not engaged (opt-out / long months).
    local filledDay = self._rainWasFilled == true
    local count = 0

    -- Iterate only owned fields (activeFieldIds set, Phase 1)
    for fieldId in pairs(self.activeFieldIds) do
        local field = self.fieldData[fieldId]
        if field then
            -- REAL day: per-field SCS moisture LEVEL (0-1), the blended rain+irrigation total.
            -- FILLED day: irrigation-only RATE (per-hour gain) instead, so rain moisture is
            -- not double-counted. Both pcall-wrapped, neutral when SCS absent/errors.
            local moisture = nil     -- SCS moisture level, used only on a REAL day
            local irrigRate = nil    -- SCS irrigation-only rate, used only on a FILLED day
            local fieldThreshold = moistThreshold  -- where the no-rain leach starts for this field
            if csMgr then
                if filledDay then
                    local ok, r = pcall(csMgr.getIrrigationRate, csMgr, fieldId)
                    if ok and type(r) == "number" then irrigRate = r end
                else
                    local ok, m = pcall(csMgr.getMoisture, csMgr, fieldId)
                    if ok and type(m) == "number" then moisture = m end
                    -- #1244: an SCS that publishes getFieldWater is on the millimetre scale (0 =
                    -- wilting point, field capacity 0.8, 1 = saturation, the detection #1245 uses).
                    -- Water at or below field capacity does not drain, so the no-rain leach starts
                    -- there. Presence alone decides the scale: a getFieldWater that raises or
                    -- answers nothing usable reads as SCS's own field capacity. An older SCS keeps 0.55.
                    if moisture ~= nil and type(csMgr.getFieldWater) == "function" then
                        fieldThreshold = rain.IRRIGATION_LEACH_FIELD_CAPACITY_DEFAULT
                        local okw, w = pcall(csMgr.getFieldWater, csMgr, fieldId)
                        if okw and type(w) == "table" and type(w.fieldCapacity) == "number"
                           and w.fieldCapacity > 0 and w.fieldCapacity < 1 then
                            fieldThreshold = w.fieldCapacity
                        end
                    end
                end
            end

            -- Effective wetness driver: rain (or the fill), plus a sustained-water term.
            -- On a REAL day that term is the SCS moisture level above the threshold (SCS-001);
            -- on a FILLED day it is real irrigation only, normalized to a 0-1 intensity so the
            -- units match. Irrigation is scaled gentler than rain (IRRIGATION_LEACH_SCALE).
            local drive = rainScale
            if not filledDay then
                if moisture and moisture > fieldThreshold then
                    local irrigDrive = ((moisture - fieldThreshold) / (1.0 - fieldThreshold)) * rain.IRRIGATION_LEACH_SCALE
                    if irrigDrive > drive then drive = irrigDrive end
                end
            else
                if irrigRate and irrigRate > 0 then
                    local irrigIntensity = irrigRate / (rain.IRRIGATION_RATE_LEACH_REF or 0.018)
                    if irrigIntensity > 1 then irrigIntensity = 1 end
                    local irrigDrive = irrigIntensity * rain.IRRIGATION_LEACH_SCALE
                    if irrigDrive > drive then drive = irrigDrive end
                end
            end

            if drive > 0 then
                -- Sustained moisture amplifies leaching; high organic matter buffers it (OM 0-10).
                -- Only on a REAL day: on a FILLED day SF is the precipitation authority, so the
                -- rain-reflecting moisture amplification is dropped (left at 1.0).
                local scsMoistureMult = 1.0
                if moisture and not filledDay then
                    local omBuffer = 1.0 - ((field.organicMatter or 0) / 10.0) * rain.OM_LEACH_DAMPEN
                    if omBuffer < 0 then omBuffer = 0 end
                    scsMoistureMult = 1.0 + moisture * rain.MOISTURE_LEACH_GAIN * omBuffer
                end

                local leachFactor = drive * baseFactor * scsMoistureMult
                if leachFactor > 0 then
                    -- N loses at the field's blended source rate
                    -- (anhydrous slow ... AN fast); 1.0 = upstream when no source recorded.
                    local nLeach = leachFactor * rain.NITROGEN_MULTIPLIER * (field.nLeachMult or 1.0)
                    -- K is held on clay exchange sites and washes through sand; scales K only.
                    local kLeach = leachFactor * rain.POTASSIUM_MULTIPLIER * self:potassiumLeachSoilFactor(fieldId)
                    field.nitrogen   = math.max(limits.MIN, field.nitrogen   - nLeach)
                    field.potassium  = math.max(limits.MIN, field.potassium  - kLeach)
                    field.phosphorus = math.max(limits.MIN, field.phosphorus - (leachFactor * rain.PHOSPHORUS_MULTIPLIER))
                    -- [SF-79] pH acidification goes through the positional writer.
                    if type(self._phApplyField) == "function" then
                        self:_phApplyField(fieldId, PositionalPH.OP_DELTA,
                            -(leachFactor * rain.PH_ACIDIFICATION), nil, nil, 'rain')
                    else
                        field.pH = math.max(limits.PH_MIN, field.pH - (leachFactor * rain.PH_ACIDIFICATION))
                    end
                    -- REFINED: mirror leaching onto the value maps. Per-tick amounts are
                    -- far below one raw map step, so they accumulate in field._vmPend and
                    -- flush as a uniform polygon shift once large enough.
                    if self:vmAvailable() then
                        -- [SF-23] SPATIAL NUTRIENTS: split the leach across the field's
                        -- cached moisture bands so the wet hollow loses more than the dry
                        -- knoll, normalised to the field-level loss. Phosphorus does NOT
                        -- go banded here: it binds, and the field-level 0.5 multiplier is
                        -- its only leach path (its spatial moves are application and crop
                        -- removal). One band (no SCS / no bands) is byte-identical to the
                        -- old uniform queue below.
                        if SpatialNutrients and SpatialNutrients.ENABLED
                           and field._snBands and #field._snBands > 1 then
                            SpatialNutrients:queueBandedDelta(self, fieldId, field,
                                "nitrogen",  -nLeach)
                            SpatialNutrients:queueBandedDelta(self, fieldId, field,
                                "potassium", -kLeach)
                            -- pH rides the same banded distribution downward.
                            SpatialNutrients:queueBandedDelta(self, fieldId, field,
                                "pH",        -(leachFactor * rain.PH_ACIDIFICATION))
                            SpatialNutrients:flushBands(self, fieldId, field)
                            -- Phosphorus: uniform, it binds.
                            self:_vmQueueFieldDelta(field, "phosphorus", -(leachFactor * rain.PHOSPHORUS_MULTIPLIER))
                            self:_vmFlushFieldDeltas(fieldId, field)
                        else
                            self:_vmQueueFieldDelta(field, "nitrogen",   -nLeach)
                            self:_vmQueueFieldDelta(field, "potassium",  -kLeach)
                            self:_vmQueueFieldDelta(field, "phosphorus", -(leachFactor * rain.PHOSPHORUS_MULTIPLIER))
                            self:_vmQueueFieldDelta(field, "pH",         -(leachFactor * rain.PH_ACIDIFICATION))
                            self:_vmFlushFieldDeltas(fieldId, field)
                        end
                    end
                    count = count + 1
                end
            end
        end
    end

    SoilLogger.debug("[PERF-P1] Leach: %d field(s), rainScale=%.3f baseFactor=%.9f%s",
        count, rainScale, baseFactor, csMgr and " (SCS moisture-aware)" or "")
end

--- Harvest removal rates for a lower-case crop name: CROP_EXTRACTION[name] or the default,
--- except that a legume in LEGUME_N_BALANCE.NET_N_FACTOR removes gross N x its factor.
--- Its gross N is the crop's own row, else (N only) the row of its SF73_CROP_ALIASES name
--- (FS25 PEA reads peas), else the default. P and K never change.
--- Returns a new table when it changes N, so CROP_EXTRACTION is never written.
---@param name string lower-case crop name
---@return table { N, P, K }
function SoilFertilitySystem:_harvestRates(name)
    local ce = SoilConstants.CROP_EXTRACTION
    local rates = ce[name] or SoilConstants.CROP_EXTRACTION_DEFAULT
    local lnb = SoilConstants.LEGUME_N_BALANCE
    local factor = lnb and lnb.NET_N_FACTOR and lnb.NET_N_FACTOR[name]
    if type(factor) ~= "number" then return rates end
    factor = math.max(0, math.min(1, factor))
    local grossN = rates.N or 0
    if ce[name] == nil then
        local alias = SoilConstants.SF73_CROP_ALIASES and SoilConstants.SF73_CROP_ALIASES[name]
        local ar = alias and ce[alias]
        if ar and type(ar.N) == "number" then grossN = ar.N end
    end
    return { N = grossN * factor, P = rates.P, K = rates.K }
end

--- Is this lower-case crop name a forage legume (alfalfa, clover, luzerne)? Those keep
--- the older rotation rule (CROP_ROTATION.LEGUME_BONUS_N_PER_DAY).
---@param name string|nil
---@return boolean
function SoilFertilitySystem:_isForageLegume(name)
    if not name then return false end
    local cr = SoilConstants.CROP_ROTATION
    local pf = SoilConstants.PERENNIAL_FORAGE_NAMES or {}
    return cr ~= nil and cr.LEGUMES ~= nil and cr.LEGUMES[name] == true and pf[name] == true
end

--- Is this lower-case crop name a legume whose harvest earns the spring credit of
--- LEGUME_N_BALANCE: a rotation legume that is not a forage legume?
---@param name string|nil
---@return boolean
function SoilFertilitySystem:_isCreditLegume(name)
    if not name then return false end
    local cr = SoilConstants.CROP_ROTATION
    return cr ~= nil and cr.LEGUMES ~= nil and cr.LEGUMES[name] == true
           and not self:_isForageLegume(name)
end

--- Is a legume credit still owed to this field? legumeCreditHa is the legume area
--- harvested since the last credit, each area times its CREDIT_WEIGHT. nil (a record from
--- an older version, before its next legume harvest) owes nothing: the older version may
--- already have paid its last harvest, and the first batch after a load can look like a
--- spring start, so paying it could pay twice.
---@param field table
---@return boolean
function SoilFertilitySystem:_legumeCreditOwed(field)
    local ha = field and field.legumeCreditHa
    return type(ha) == "number" and ha > 0
end

-- Update field nutrients after harvest
---@param fieldId number The field being harvested
---@param fruitTypeIndex number FS25 fruit type index
---@param harvestedLiters number 0/1 flag from addCutterArea (NOT actual grain volume - use area for depletion)
---@param strawRatio number 0.0-1.0 fraction of straw chopped back into the field (adds organic matter)
---@param area number Area harvested in pixels - always used for depletion; liters is unreliable
-- Deferred cuts are evidence only. They do not authorize replay of an uncertain write.
local function cutterCutValid(cut, fieldId)
    if type(cut) ~= "table" or cut.authority ~= "UNVERIFIED" then return false end
    for _, key in ipairs({"fieldId", "fruit", "area", "liters", "straw", "nitrogen", "phosphorus", "potassium", "slot", "farm"}) do
        local n = cut[key]
        if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then return false end
    end
    return cut.fieldId > 0 and cut.fieldId % 1 == 0 and (fieldId == nil or cut.fieldId == fieldId)
        and cut.area > 0 and cut.slot >= 0 and cut.farm >= 0 and type(cut.directory) == "string"
end

local function fenceCutterCuts(field, fieldId)
    local cuts = field._cutterDeferredCuts
    if cuts == nil then return end
    for _, cut in ipairs(cuts) do
        if not cutterCutValid(cut, fieldId) then cut.authority = "MALFORMED" end
    end
    if #cuts > 0 and not field._cutterNutrientHold then
        field._cutterNutrientHold = { outcome = "DEFERRED_UNVERIFIED" }
    end
end

local function copyCutterCuts(cuts)
    if cuts == nil then return nil end
    if type(cuts) ~= "table" then return {{ authority = "MALFORMED" }} end
    local result = {}
    local count = 0
    for k in pairs(cuts) do
        if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then return {{ authority = "MALFORMED" }} end
        count = count + 1
    end
    if count ~= #cuts then return {{ authority = "MALFORMED" }} end
    for i, cut in ipairs(cuts) do
        if type(cut) ~= "table" then return {{ authority = "MALFORMED" }} end
        local item = {}
        for k, v in pairs(cut) do item[k] = v end
        if not cutterCutValid(item) then
            item.authority = "MALFORMED"
        end
        result[i] = item
    end
    return result
end

function SoilFertilitySystem:updateFieldNutrients(fieldId, fruitTypeIndex, harvestedLiters, strawRatio, area)
    if not self.settings.enabled or not self.settings.nutrientCycles then return end

    local field = self:getOrCreateField(fieldId, true)
    if not field then
        self:warning("Cannot update nutrients - field %d not found", fieldId)
        return
    end

    local fruitDesc = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    if not fruitDesc then
        self:warning("Cannot update nutrients - fruit type %d not found", fruitTypeIndex)
        return
    end

    -- A cut with no area, or with no pixel scale, depletes nothing and returns before
    -- lastCrop and lastHarvest are written. Return before the history shift too: else
    -- the shift (and the cycle flag) runs with no record, and the next cut shifts again.
    if not area or not (area > 0) then return end   -- also stops a NaN area
    if not g_currentMission or type(g_currentMission.getFruitPixelsToSqm) ~= "function" then
        SoilLogger.debug("updateFieldNutrients: getFruitPixelsToSqm unavailable - skipping depletion for field %d", fieldId)
        return
    end

    -- Shift crop history ONCE per harvest event (lastCrop → lastCrop2 → lastCrop3).
    -- updateFieldNutrients fires many times during a single harvest (addCutterArea is
    -- per-cut, see Step 1), so an unguarded shift pushes the SAME crop into lastCrop2 and
    -- lastCrop3 within one harvest - faking a 3-season monoculture and a false rotation
    -- fatigue penalty (#638). The first guard was a day rule: shift when the crop differs
    -- from the last recorded crop, OR this harvest is on a later game day than the
    -- previous record.
    --
    -- The day rule alone shifted AGAIN on the first cut after midnight of one harvest,
    -- which put the standing crop in lastCrop2 (false Fatigue). historyShiftedThisCycle
    -- is set at the first cut and cleared (false) at sowing, so one sowing-to-harvest
    -- cycle shifts one time. The rules, in order:
    --   - a different crop from lastCrop always shifts, so a missed sowing of a new
    --     crop cannot freeze the history;
    --   - a perennial forage (PERENNIAL_FORAGE_NAMES) is cut again and again with no
    --     sowing between: a cut shifts when more than one period passed since the last
    --     cut. A cut that continues past midnight, or after a short pause for rain, is
    --     the same cut. Fatigue never applies to a perennial forage, so this rule only
    --     keeps its history display. Other crops that regrow use the rules below;
    --   - the flag is clear, but this cut is the rest of the old standing crop: no
    --     shift, and the flag stays clear for the new crop. That is so when the next
    --     crop sown is a different crop (historyCycleCrop) and half a year (6 periods)
    --     or less passed since the last cut. It is also so when 2 periods or less
    --     passed since the first sowing pass of the cycle (historyCycleSowDay): no
    --     crop can be ready that soon. The fastest crops (soybean, spinach) need 3
    --     period changes from sowing to harvest, so at least 2 periods and 1 day; in
    --     the DAILY growth mode, at least 3 days. Examples: the same crop drilled
    --     behind the combine, a seeder whose root is over this field, or a rain pause
    --     after such a sowing;
    --   - the flag is clear: shift (the first cut of the cycle);
    --   - the flag is set, or nil (an old save, or no sowing or harvest since this
    --     build): shift only when more than half a year (6 periods) passed since the
    --     last cut. That is a new crop that no sowing reached, for example a crop that
    --     the game planted on land that no farm owns (FieldManager NPC fields) and that
    --     a harvest mission cut, or a crop set with gsFieldSetState. A shorter gap is
    --     the same harvest, also when it continues past midnight or after a pause.
    local currentDay = (g_currentMission and g_currentMission.environment
                        and g_currentMission.environment.currentDay) or 0
    local shiftedThisCycle = field.historyShiftedThisCycle
    local daysSinceCut = currentDay - (field.lastHarvest or 0)
    local daysPerPeriod = (g_currentMission and g_currentMission.environment
                           and g_currentMission.environment.daysPerPeriod) or 1
    local halfYearDays = 6 * daysPerPeriod
    local growthMode = g_currentMission and g_currentMission.missionInfo
                       and g_currentMission.missionInfo.growthMode
    local noCropReadyDays = (GrowthMode ~= nil and growthMode == GrowthMode.DAILY) and 2
                            or 2 * daysPerPeriod
    local forageCut = SoilConstants.PERENNIAL_FORAGE_NAMES ~= nil
        and SoilConstants.PERENNIAL_FORAGE_NAMES[string.lower(fruitDesc.name or "")] == true
    local newHarvestEvent
    local markCycle = true
    if field.lastCrop ~= fruitDesc.name then
        newHarvestEvent = true
    elseif forageCut then
        newHarvestEvent = daysSinceCut > daysPerPeriod
    elseif shiftedThisCycle == false and field.historyCycleCrop ~= nil
           and field.historyCycleCrop ~= fruitDesc.name and daysSinceCut <= halfYearDays then
        newHarvestEvent = false
        markCycle = false
    elseif shiftedThisCycle == false and field.historyCycleSowDay ~= nil
           and (currentDay - field.historyCycleSowDay) <= noCropReadyDays then
        newHarvestEvent = false
        markCycle = false
    elseif shiftedThisCycle == false then
        newHarvestEvent = true
    else
        newHarvestEvent = daysSinceCut > halfYearDays
    end
    if newHarvestEvent then
        field.lastCrop3 = field.lastCrop2
        field.lastCrop2 = field.lastCrop
    end
    if markCycle then field.historyShiftedThisCycle = true end

    -- Look up crop-specific extraction rates (how much N/P/K this crop removes from soil)
    -- Different crops have different nutrient demands:
    -- - Wheat/Barley: High nitrogen demand (leafy growth)
    -- - Corn/Maize: Very high N/P demand (large biomass)
    -- - Soybeans: Low nitrogen (fixes own N), moderate P/K
    -- - Potatoes/Sugar beets: High potassium demand (root/tuber crops)
    local name = string.lower(fruitDesc.name or "unknown")
    -- A legume's N is the net soil N (see LEGUME_N_BALANCE).
    -- Every use below (field average, value maps, log) reads this one table.
    local rates = self:_harvestRates(name)

    -- Step 1: Calculate depletion factor from harvested area.
    -- addCutterArea fires many times per harvest; its liters parameter is a 0/1 flag
    -- (1 = crop present), NOT actual grain volume. Area is always the reliable value.
    -- factor = areaHa / fieldAreaHa  =>  proportional slice of field depleted this call.
    local fieldAreaHa = (field.fieldArea and field.fieldArea > 0) and field.fieldArea or 1.0
    -- (A cut with no area, or with no pixel scale, returned above.)
    local areaHa = MathUtil.areaToHa(area, g_currentMission:getFruitPixelsToSqm())
    local factor = (areaHa / fieldAreaHa) * SoilConstants.HARVEST_HA_FACTOR
    SoilLogger.debug("Harvest factor: area=%.0fpx areaHa=%.6f fieldHa=%.2f factor=%.6f", area, areaHa, fieldAreaHa, factor)

    -- Step 2: Apply difficulty multiplier
    -- Simple (0.7x): 30% less depletion, easier for new players
    -- Realistic (1.0x): Balanced depletion based on real agricultural rates
    -- Hardcore (1.5x): 50% more depletion, challenging management
    local diffMultiplier = SoilConstants.DIFFICULTY.MULTIPLIERS[self.settings.difficulty]
    if diffMultiplier then
        factor = factor * diffMultiplier
    end

    -- Step 2b: Compaction penalty - compacted soil reduces nutrient uptake efficiency,
    -- causing crops to deplete more of what's available to achieve the same yield.
    if self.settings.compactionEnabled and SoilConstants.COMPACTION then
        local cp = SoilConstants.COMPACTION
        local compaction = field.compaction or 0
        if compaction > 0 then
            local penalty = (compaction / 100) * cp.NUTRIENT_PENALTY_MAX
            factor = factor * (1 + penalty)
        end
    end

    -- Step 3a: Crop rotation fatigue - same crop two seasons running depletes more.
    -- Perennial forages (alfalfa, grass, ryegrass…) are cut several times per season and
    -- legitimately stay on the same field for years, so they must NOT trip monoculture
    -- fatigue - a 3rd cut is peak management, not a tired field (#694).
    local isPerennialForage = SoilConstants.PERENNIAL_FORAGE_NAMES
                              and SoilConstants.PERENNIAL_FORAGE_NAMES[name]
    if self.settings.cropRotation and not isPerennialForage
       and field.lastCrop2 and field.lastCrop2 == fruitDesc.name then
        factor = factor * SoilConstants.CROP_ROTATION.FATIGUE_MULTIPLIER
        self:log("Rotation fatigue on field %d (%s harvested twice) - factor ×%.2f",
            fieldId, fruitDesc.name, SoilConstants.CROP_ROTATION.FATIGUE_MULTIPLIER)
    end

    -- Step 3b: Deplete nutrients from field
    -- Formula: new_value = max(0, current_value - (extraction_rate × factor))
    -- Scale: 0-100 nutrient points
    -- Example: N=50, wheat extraction=0.20, factor=80
    --          → 50 - (0.20 × 80) = 50 - 16 = 34 nitrogen remaining (~32% depletion)
    -- Only N/P/K deplete from harvest; pH and organic matter change through other means
    local limits = SoilConstants.NUTRIENT_LIMITS
    local tunDepl = getTuningMult(self.settings, "tuningNutrientDepletion", "RATE_MULT")
    field.nitrogen   = math.max(limits.MIN, field.nitrogen   - rates.N * factor * tunDepl)
    field.phosphorus = math.max(limits.MIN, field.phosphorus - rates.P * factor * tunDepl)
    field.potassium  = math.max(limits.MIN, field.potassium  - rates.K * factor * tunDepl)

    -- REFINED: mirror the harvest extraction onto the per-pixel value maps as a
    -- uniform whole-field shift (engine-side polygon modifier op). Sub-step
    -- amounts accumulate in field._vmPend so per-cut extraction is never lost
    -- to the map's raw quantisation.
    if self:vmAvailable() then
        local tunD = getTuningMult(self.settings, "tuningNutrientDepletion", "RATE_MULT")
        -- [SF-23] SPATIAL NUTRIENTS: split the harvest removal across the field's
        -- cached moisture bands so the ground the machine actually worked (and the
        -- wetter ground that grew heavier) loses more. Phosphorus IS banded here:
        -- crop removal is one of its two spatial pathways (application is the
        -- other). One band = the old uniform queue.
        if SpatialNutrients and SpatialNutrients.ENABLED
           and field._snBands and #field._snBands > 1 then
            SpatialNutrients:queueBandedDelta(self, fieldId, field, "nitrogen",   -rates.N * factor * tunD)
            SpatialNutrients:queueBandedDelta(self, fieldId, field, "phosphorus", -rates.P * factor * tunD)
            SpatialNutrients:queueBandedDelta(self, fieldId, field, "potassium",  -rates.K * factor * tunD)
            SpatialNutrients:flushBands(self, fieldId, field)
            -- OM is not banded: chopped straw distributes with the swath, uniform
            -- (queued in Step 4 below, unchanged).
        else
            self:_vmQueueFieldDelta(field, "nitrogen",   -rates.N * factor * tunD)
            self:_vmQueueFieldDelta(field, "phosphorus", -rates.P * factor * tunD)
            self:_vmQueueFieldDelta(field, "potassium",  -rates.K * factor * tunD)
        end
    end

    -- Step 4: Chopped straw/chaff adds organic matter.
    -- OM is a concentration, so gain scales by fraction of field harvested this call,
    -- not by absolute area. A full harvest at sr=1.0 adds exactly OM_RATE to the field.
    local sr = strawRatio or 0
    if sr > 0 and areaHa > 0 then
        local omGain = (areaHa / fieldAreaHa) * sr * SoilConstants.CHOPPED_STRAW.OM_RATE
        field.organicMatter = math.min(limits.ORGANIC_MATTER_MAX, (field.organicMatter or 0) + omGain)
        self:_vmQueueFieldDelta(field, "organicMatter", omGain)
    end

    self:_vmFlushFieldDeltas(fieldId, field)

    -- Legume N balance: count the legume area harvested since the last credit, each area
    -- times its CREDIT_WEIGHT. The soil record is per farmland, so the credit is scaled by
    -- this sum over the record's area. Another crop's harvest or a mow does not take it
    -- away: the roots and residue stay in the ground. Kept also with crop rotation off
    -- (bookkeeping only); the next spring start settles it.
    if self:_isCreditLegume(name) then
        local lnb = SoilConstants.LEGUME_N_BALANCE
        local weight = lnb.CREDIT_WEIGHT[name] or 1.0
        field.legumeCreditHa = (tonumber(field.legumeCreditHa) or 0) + areaHa * weight
    end

    field.lastCrop = fruitDesc.name
    field.lastHarvest = currentDay

    self:log(
        "Harvest depletion field %d (%s): -N %.5f -P %.5f -K %.5f  straw sr=%.2f +OM %.5f",
        fieldId, fruitDesc.name,
        rates.N * factor,
        rates.P * factor,
        rates.K * factor,
        sr,
        (sr > 0 and areaHa > 0) and (areaHa / fieldAreaHa) * sr * SoilConstants.CHOPPED_STRAW.OM_RATE or 0
    )
end

--- Would applying a lime or organic amendment to this crop right now scorch it? (#437/#684)
--- True only once the crop has leaf area to burn: for perennial forage that means inside the
--- harvest window (tall sward); for annuals, past the early seedling stage (#681). Shared by
--- the actual burn gate (applyFertilizer) and the monitor's pre-emptive "burn risk" warning.
---@param fruitTypeIndex number|nil
---@param growthState number|nil
---@return boolean
function SoilFertilitySystem:isAmendmentBurnRisk(fruitTypeIndex, growthState)
    if not fruitTypeIndex then return false end
    local fruitDesc = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    if not fruitDesc then return false end
    local fruitName    = fruitDesc.name and string.lower(fruitDesc.name)
    local perennialSet = SoilConstants.PERENNIAL_FORAGE_NAMES
    local gs = growthState or 0
    local cutStates = fruitDesc.cutStates
    if cutStates and cutStates[gs] then return false end
    if fruitDesc.witheredState and gs == fruitDesc.witheredState then return false end
    -- Wheel-flattened foliage ("tire tracks") is not a canopy either, so a rut on a freshly-cut
    -- field must not take the amendment burn (#905, follow-up to #842). The engine parses
    -- isDestructedByWheel into a single wheelDestructionState (nil until set, one state per fruit),
    -- so this can never exempt a standing crop; on grass/meadow it lands on the cut state (no-op).
    if fruitDesc.wheelDestructionState and gs == fruitDesc.wheelDestructionState then return false end
    if fruitName and perennialSet and perennialSet[fruitName] then
        local minH = fruitDesc.minHarvestingGrowthState
        local maxH = fruitDesc.maxHarvestingGrowthState
        return (minH and minH > 0 and gs >= minH
            and (not maxH or maxH <= 0 or gs <= maxH)) or false
    end
    local minH = fruitDesc.minHarvestingGrowthState or 6
    local frac = (SoilConstants.AMEND_BURN and SoilConstants.AMEND_BURN.ANNUAL_SEEDLING_FRACTION) or 0.33
    local establishedState = math.max(2, math.ceil(minH * frac))
    return gs >= establishedState
end

--- Gradually build up the amendment burn instead of jumping to the cap (#688). Metered by
--- application time exactly like the over-application burn: each tick adds a slice of the cap
--- proportional to the elapsed time since the last application tick, so a brief brush or a
--- slide onto the field costs only a small fraction and you have time to shut the sprayer off.
--- Sibling boom sections in the same tick contribute dt == 0 (no double-count). A gap longer
--- than BURN_PASS_GAP_MS (boom lifted, headland turn) opens a fresh pass. The penalty never
--- decreases (an OM application won't lower an existing lime burn), and is cleared on harvest
--- (consumed) or on sow/tillage (#681).
--- RSF-F905: the increment is scaled by the share of this tick's covered cells that
--- carry a burnable crop (0-1). nil means "no measured share", which is today's
--- single-point verdict and accrues the full increment. A measured zero still runs
--- the clock (the pass stays open) but adds nothing.
---@param field table   Field data record
---@param maxPen number Cap this burn type builds up to (LIME_MAX / OM_MAX)
---@param share number|nil Covered-crop share for this tick; nil = full increment
---@return number penalty  The current accumulated amendment-burn penalty (0-1)
function SoilFertilitySystem:applyAmendmentBurnSlice(field, maxPen, share)
    local burnCfg = SoilConstants.SPRAYER_RATE
    local gapMs   = (burnCfg and burnCfg.BURN_PASS_GAP_MS) or 1500
    local fullMs  = (burnCfg and burnCfg.BURN_FULL_DAMAGE_MS) or 8000
    local now     = (g_currentMission and g_currentMission.time) or 0
    if share == nil then share = 1 end

    local last = field._amendBurnTickTime
    field._amendBurnTickTime = now
    local dt = (last and (now - last) <= gapMs) and (now - last) or 0

    -- A zero share advances the clock above but never touches the record, so a pass
    -- over exempt ground leaves the field exactly as absent as it was.
    if dt > 0 and fullMs > 0 and share > 0 then
        local inc    = maxPen * (dt / fullMs) * share
        local ramped = math.min(maxPen, (field.amendBurnPenalty or 0) + inc)
        field.amendBurnPenalty = math.max(field.amendBurnPenalty or 0, ramped)
    end
    return field.amendBurnPenalty or 0
end

--- RSF-F905: the share (0-1) of this tick's boom cells, inside this field's polygon,
--- that carry a crop the amendment burn can scorch. This is the covered-ground verdict
--- that replaces the single-point sample for the burn.
---
--- Returns nil for a MISSING read, which the caller must treat as "fall back to the
--- single-point verdict", never as "nothing burnable": no boom points (the sweep
--- returned nothing), no field polygon (an unavailable polygon must not become a
--- count-everything, which is fine for the hectare meter in markBoomCells but would
--- burn the farmer for headland overhang), no engine density read, or a read that
--- failed. Returns a real 0 when the set was obtained and holds no burnable cell,
--- including when the polygon rejected every cell.
---
--- The polygon is the COMPLETE parcel union for this farmland id (_getFarmlandPolygons,
--- SF-52), not the first-match _getFieldPolyVerts: a farmland can carry several engine
--- fields, and the first-match helper rejects every cell on the second parcel (its own
--- note at the hectare meter records that symptom). For a yield penalty that would
--- switch the burn off on every second parcel, which is F347 again by another road.
--- A cell belongs when its centre lies inside ANY parcel of the metered farmland.
---
--- Cells are floored and deduplicated exactly as markBoomCells does, the membership
--- test is the cell centre, and the crop is read at that same centre with the engine's
--- own per-cell get (as GrowthBlock, GrowthCredit and ZoneYield already do). The
--- verdict per cell is the unchanged isAmendmentBurnRisk. Sibling boom sections in
--- the same tick pass the same boomPoints table, so the result is cached on the
--- field record keyed by that table's identity; the cache lives only on this field,
--- so a section that meters a different field always uses its own polygon.
---@param fieldId    number
---@param field      table       self.fieldData[fieldId]
---@param boomPoints table|nil   This tick's boom points, captured BEFORE the application
---@return number|nil share      0-1, or nil for a missing read
function SoilFertilitySystem:computeCoveredBurnShare(fieldId, field, boomPoints)
    if not boomPoints or #boomPoints == 0 or not field then return nil end
    if field._amendBurnShareSrc == boomPoints then
        return field._amendBurnShare
    end
    field._amendBurnShareSrc = boomPoints
    field._amendBurnShare    = nil

    if FSDensityMapUtil == nil or type(FSDensityMapUtil.getFruitTypeIndexAtWorldPos) ~= "function" then
        return nil
    end
    local polygons = self:_getFarmlandPolygons(fieldId)
    if polygons == nil or #polygons == 0 then return nil end

    local cellSize = SoilConstants.ZONE.CELL_SIZE
    local seen = {}
    local sampled, burnable = 0, 0  -- sampled = in-polygon cells, crop or not
    for _, pt in ipairs(boomPoints) do
        local cx = math.floor(pt.x / cellSize)
        local cz = math.floor(pt.z / cellSize)
        local cellKey = cx * 10000 + cz
        if not seen[cellKey] then
            seen[cellKey] = true
            local cellCx = (cx + 0.5) * cellSize
            local cellCz = (cz + 0.5) * cellSize
            local inside = false
            for _, verts in ipairs(polygons) do
                if _isPointInPoly(cellCx, cellCz, verts) then inside = true; break end
            end
            if inside then
                local ok, fruitIndex, growthState = pcall(FSDensityMapUtil.getFruitTypeIndexAtWorldPos, cellCx, cellCz)
                if not ok then return nil end  -- a failed read is a missing read
                sampled = sampled + 1
                if fruitIndex ~= nil and self:isAmendmentBurnRisk(fruitIndex, growthState) then
                    burnable = burnable + 1
                end
            end
        end
    end

    local share = (sampled > 0) and (burnable / sampled) or 0
    field._amendBurnShare = share
    return share
end

-- Apply fertilizer
---@param boomPoints table|nil  RSF-F905: this tick's boom points, captured before the
--- application (see computeCoveredBurnShare). nil = no coverage read available.
function SoilFertilitySystem:applyFertilizer(fieldId, fillTypeIndex, liters, boomPoints)
    if not self.settings.enabled then return end

    -- [SF-73] A target cycle enters this path ONCE with its actual physical litres.
    -- Every independent physical consequence stays (nutrient buffer, the coarse
    -- field N/P/K/OM scalars, positional pH/OM, burn, organic input, coverage);
    -- only the legacy per-pixel N/P/K writes are replaced by the target's frozen
    -- polygon writer. The pass-coverage notice is shown, worded for the AUTO target
    -- rate (#1063 W2). The area hook names the field.
    local sf73 = self._sf73TargetField ~= nil and self._sf73TargetField == fieldId

    local field = self:getOrCreateField(fieldId, true)
    if not field then
        self:warning("Cannot apply fertilizer - field %d not found", fieldId)
        return
    end

    local fillType = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
    if not fillType then
        self:warning("Cannot apply fertilizer - fill type %d not found", fillTypeIndex)
        return
    end

    -- Look up fertilizer profile from constants (defines N/P/K/pH/OM values per type)
    local entry = SoilConstants.FERTILIZER_PROFILES[fillType.name]
    if not entry then
        self:log("Fertilizer type %s not recognized", fillType.name)
        return
    end

    -- Issue #437: pH/OM amendment burn on growing crops.
    -- LIME/LIQUIDLIME on growing crop → -80% yield. OM amendments → -20%.
    -- The NOTIFICATION is throttled to one per field per crop cycle via _amendBurnNotified.
    -- The burn itself is not (RSF-F905 / F347): that flag used to sit in this gate too, so
    -- the metered slice ran exactly once per cycle, on the first tick of the pass, where
    -- dt is always zero, and the penalty could never accrue past zero.
    local isLimeAmendment = entry.pH and entry.pH > 0  -- raises pH (LIME, LIQUIDLIME)
    local isOMAmendment   = entry.OM and not (entry.pH and entry.pH > 0)
    if isLimeAmendment or isOMAmendment then
        -- RSF-F905: the MEASURED covered-crop share of this tick's boom cells decides when
        -- it is available (#905: one boom point under stubble must not excuse, or one
        -- point under crop must not charge, a whole boom width). The slice then runs even
        -- at a share of zero so the pass clock keeps ticking, and the single-point verdict
        -- below is not consulted. A missing or failed read (nil) keeps today's single-point
        -- verdict at the last spray position: it is never treated as "nothing burnable".
        local share = self:computeCoveredBurnShare(fieldId, field, boomPoints)
        local runSlice = (share ~= nil)
        if share == nil then
            local spx, spz = self._lastSprayX, self._lastSprayZ
            if spx and spz and g_farmlandManager then
                local farmlandTmp = g_farmlandManager:getFarmlandAtWorldPosition(spx, spz)
                local fsField = farmlandTmp and g_fieldManager and g_fieldManager.farmlandIdFieldMapping and g_fieldManager.farmlandIdFieldMapping[farmlandTmp.id]
                -- Issue #532: use live FieldState query (fsField.fieldState is stale on freshly-plowed/fallow fields)
                local hasCrop = false
                local cropFruitIndex, cropGrowthState = nil, nil
                if fsField and fsField.posX and fsField.posZ then
                    local ok, fs = pcall(function()
                        local s = FieldState.new()
                        -- Sample at the boom point (#842), not the field's stored reference
                        -- point: on a part-harvested field the reference cell can read crop
                        -- while the boom is over stubble (or the reverse), firing the wrong
                        -- burn verdict. Read the ground actually under the applicator.
                        s:update(spx, spz)
                        return s
                    end)
                    if ok and fs and fs.fruitTypeIndex ~= nil and fs.fruitTypeIndex ~= FruitType.UNKNOWN then
                        hasCrop          = true
                        cropFruitIndex   = fs.fruitTypeIndex
                        cropGrowthState  = fs.growthState
                    end
                end
                -- A short/early crop must not take the amendment burn: a seedling annual or a
                -- short/cut perennial sward has no leaf canopy to scorch (#645/#646/#681). The
                -- shared helper decides whether the crop is established enough to actually burn.
                -- Liming or spreading organics on a short/cut sward is standard practice.
                local burnExempt = not hasCrop or not self:isAmendmentBurnRisk(cropFruitIndex, cropGrowthState)
                runSlice = hasCrop and not burnExempt
            end
        end

        if runSlice then
            local ab = SoilConstants.AMEND_BURN
            local cap
            if isLimeAmendment then
                -- #646/#681: established crops take the lime burn, built up over application
                -- time (#688) toward LIME_MAX instead of an instant -80%.
                cap = (ab and ab.LIME_MAX) or 0.80
            else
                -- #629/#645/#681: organic fertilizer (slurry/manure/digestate) on an established
                -- crop builds up over application time toward OM_MAX (#688). Finished compost
                -- scorches far more gently than fresh slurry/manure - stabilized humus carries
                -- no free salt/ammonia to burn the canopy - so it caps at the lower COMPOST_MAX
                -- (agronomic constant, Arissani 2026-07-24).
                cap = (fillType.name == "COMPOST" and ab and ab.COMPOST_MAX)
                   or (ab and ab.OM_MAX) or 0.20
            end
            self:applyAmendmentBurnSlice(field, cap, share)
            -- Notify once per field per crop cycle, and only for a tick that actually
            -- charges something: a measured zero share is the repair working, not a burn.
            if (share == nil or share > 0) and not field._amendBurnNotified then
                field._amendBurnNotified = true
                if isLimeAmendment then
                    self:showNotification(
                        g_i18n:getText("sf_notify_lime_crop_title"),
                        string.format(g_i18n:getText("sf_notify_lime_crop_body"), fieldId))
                else
                    self:showNotification(
                        g_i18n:getText("sf_notify_om_crop_title"),
                        string.format(g_i18n:getText("sf_notify_om_crop_body"), fieldId))
                end
            end
        end
    end

    local limits = SoilConstants.NUTRIENT_LIMITS

    -- AREA NORMALIZATION: Calculate hectares for this field.
    -- Confirm area on first spray of each session - prefer the actual crop polygon area (field.areaHa)
    -- because farmland.areaInHa includes roads/hedges (~2× crop area), which causes
    -- Pass% to cap at ~50% after a full field pass (issue #475/#476).
    -- Also re-confirm at the start of every new session so field-size changes (issue #507) take effect.
    local _isNewSession = not next(field.sessionCoverageCells or {})
    if not field._farmlandAreaConfirmed or _isNewSession then
        -- Prefer the arable crop-polygon area, not the whole farmland parcel (#719). The parcel
        -- includes roads/hedges/yard (~2x crop area) which skewed Pass%, per-ha rates, and the
        -- compaction average. Resolve straight off the farmland->field mapping (no spray position
        -- needed) so it works from the first pass and on dedicated servers.
        local cropArea = self:_resolveCropAreaHa(fieldId)
        if cropArea then
            -- Sanity floor (#726): a re-confirmation must never drop the field area below
            -- the hectares already covered this session. A bogus small resolve (e.g. a wrong
            -- farmland->field mapping on a multi-field parcel) would otherwise collapse the
            -- denominator and pin Pass% at 100%, and skew per-ha rates + the compaction average.
            -- No-op in the healthy path (session coverage <= true crop area).
            local resolvedArea = math.max(cropArea, field.sessionCoverageHa or 0)
            if resolvedArea ~= field.fieldArea then
                field.fieldArea = resolvedArea
                field.compactionTotalCells = nil  -- recompute the average denominator on the corrected area
            end
            field._farmlandAreaConfirmed = true
        elseif g_farmlandManager and (field.fieldArea or 0) <= 1.0 then
            -- Crop polygon not loaded yet and area still at the 1.0 default: seed from the parcel
            -- so per-ha math is not stuck at 1 ha, but stay unconfirmed so a later pass corrects it.
            local farmlandObj = g_farmlandManager:getFarmlandById(fieldId)
            if farmlandObj and (farmlandObj.areaInHa or 0) > 0 then
                field.fieldArea = farmlandObj.areaInHa
            end
        end
    end
    local areaInHa = field.fieldArea or 1.0
    if areaInHa <= 0 then areaInHa = 1.0 end

    -- FERTILIZER RESTORATION CALCULATION:
    -- V1.7 Realism Update: Incremental application.
    -- Nutrients and crop protection effects are applied every frame as you spray.
    -- This provides immediate feedback on the HUD and removes the "90% cliff" delay.
    
    if not field.nutrientBuffer then field.nutrientBuffer = {} end
    field.nutrientBuffer[fillTypeIndex] = (field.nutrientBuffer[fillTypeIndex] or 0) + liters

    -- 1. Route crop protection products (incremental reduction with daily cap)
    -- Daily cap prevents over-application from driving pressure to zero in a few
    -- frames when BASE_RATES targetRate is mismatched to real sprayer LPS.
    if entry.pestReduction then
        local targetRate = SoilConstants.SPRAYER_RATE.BASE_RATES[fillType.name] or SoilConstants.SPRAYER_RATE.BASE_RATES.INSECTICIDE
        local targetVol  = areaInHa * targetRate.value
        if targetVol > 0 then
            local baseRed = SoilConstants.PEST_PRESSURE.INSECTICIDE_PRESSURE_REDUCTION or 25
            local proposed = (liters / targetVol) * baseRed
            if not self.insecticideDailyApplied then self.insecticideDailyApplied = {} end
            local today = (g_currentMission and g_currentMission.environment and g_currentMission.environment.currentDay) or 0
            local e = self.insecticideDailyApplied[fieldId]
            if not e or e.day ~= today then e = { day = today, applied = 0 }; self.insecticideDailyApplied[fieldId] = e end
            local remaining = math.max(0, baseRed - e.applied)
            local clamped = math.min(proposed, remaining)
            e.applied = e.applied + clamped
            if clamped > 0 then self:onInsecticideAppliedIncremental(fieldId, clamped) end
        end
        -- #1030: the grant runs on every tick, whatever the day's cap left for `clamped`.
        -- This route's coverage is tracked by the hook after this call returns, so the grant
        -- reads the fraction the previous tick left.
        if self:_grantCropProtection(fieldId, field, "insecticide") then
            self:_broadcastProtectionUpdate(fieldId, field)
        end

    elseif entry.diseaseReduction then
        local targetRate = SoilConstants.SPRAYER_RATE.BASE_RATES[fillType.name] or SoilConstants.SPRAYER_RATE.BASE_RATES.FUNGICIDE
        local targetVol  = areaInHa * targetRate.value
        -- #1210: no crop, no fungicide effect (and no protection, _grantCropProtection).
        if targetVol > 0 and self:_diseaseHostAllowsTreatment(field) then
            local baseRed = SoilConstants.DISEASE_PRESSURE.FUNGICIDE_PRESSURE_REDUCTION or 20
            local proposed = (liters / targetVol) * baseRed
            if not self.fungicideDailyApplied then self.fungicideDailyApplied = {} end
            local today = (g_currentMission and g_currentMission.environment and g_currentMission.environment.currentDay) or 0
            local e = self.fungicideDailyApplied[fieldId]
            if not e or e.day ~= today then e = { day = today, applied = 0 }; self.fungicideDailyApplied[fieldId] = e end
            local remaining = math.max(0, baseRed - e.applied)
            local clamped = math.min(proposed, remaining)
            e.applied = e.applied + clamped
            if clamped > 0 then self:onFungicideAppliedIncremental(fieldId, clamped) end
        end
        -- #1030: as the insecticide route above.
        if self:_grantCropProtection(fieldId, field, "fungicide") then
            self:_broadcastProtectionUpdate(fieldId, field)
        end

    else
        -- 2. Apply standard nutrients (scaled by the liters applied this frame)
        local rrIdx  = self.settings.replenishmentRate or 3
        local rrMult = SoilConstants.DIFFICULTY.REPLENISHMENT_MULTIPLIERS[rrIdx] or 1.0
        -- RSF-F196 U3 (site 1 of 4): litres become mass-equivalent BEFORE the divide
        -- by area. A dry product's tank drains rate/density litres per hectare (C2),
        -- so each litre carries 1/density of the configured mass; converting back
        -- makes one full hectare at 1.0x deliver exactly the configured kg/ha and the
        -- same nutrient consequence a full pass had before the repair. Passthrough
        -- products (liquids, base-game FERTILIZER and LIME) convert by nothing.
        local factor = (massEquivalent(fillType, liters) / 1000) / areaInHa * rrMult

        -- Capture before-values for diagnostic logging (debug mode only).
        local dbgN0, dbgP0, dbgK0, dbgPH0 = field.nitrogen, field.phosphorus, field.potassium, field.pH

        -- #735: snapshot the field's pre-spray baseline ONCE per session, BEFORE the
        -- field-average update below mutates field.nitrogen. Lazily-created zoneData
        -- cells seed from this uniform baseline instead of the running average, so a
        -- uniform pass no longer paints a false low->high gradient across the field.
        -- Cleared on session reset (harvest/tillage/day change) so it re-snapshots.
        if field._zoneBaseline == nil then
            field._zoneBaseline = {
                N  = field.nitrogen,   P  = field.phosphorus,
                K  = field.potassium,  OM = field.organicMatter,
            }
        end

        local tunFert = getTuningMult(self.settings, "tuningFertilizerEfficiency", "RATE_MULT")
        -- blend the field's N-source leach multiplier toward this
        -- product, weighted by the N points actually added (after the 100 cap).
        local nBefore = field.nitrogen
        if entry.N then field.nitrogen   = math.min(limits.MAX, field.nitrogen   + entry.N * factor * tunFert) end
        do
            local nAdded = field.nitrogen - nBefore
            local srcMult = SoilConstants.N_SOURCE_LEACH and SoilConstants.N_SOURCE_LEACH[fillType.name]
            if nAdded > 0 and srcMult then
                local old = field.nLeachMult or 1.0
                field.nLeachMult = (nBefore * old + nAdded * srcMult) / (nBefore + nAdded)
            end
        end
        if entry.P then field.phosphorus = math.min(limits.MAX, field.phosphorus + entry.P * factor * tunFert) end
        if entry.K then field.potassium  = math.min(limits.MAX, field.potassium  + entry.K * factor * tunFert) end
        -- [SF-79] pH is NOT mutated as a field scalar here. The positional writer
        -- owns the map and the scalar is republished from the derived report after
        -- the boom strip / narrow-tool write below. A field-average repaint is the
        -- exact shortcut SF-79 retires.
        if entry.OM then field.organicMatter = math.max(0, math.min(limits.ORGANIC_MATTER_MAX, field.organicMatter + entry.OM * factor * tunFert)) end

        -- [SF-79 3.A] isTrueLime: does this pass also earn vanilla lime credit? That is
        -- the ENGINE's own axis, sprayType.isLime (SprayTypeManager.lua:62, true only for
        -- a spray type registered as LIME), the flag FSDensityMapUtil.updateSprayArea
        -- tests before it calls updateLimeArea (:1296-1297). It is NOT the pH-sign axis
        -- the #437 burn gate above and the VR section curve use: GYPSUM moves pH and earns
        -- no lime credit, and a product could raise pH without being registered as LIME.
        -- The two agree on today's profiles and are still separate facts. Diagnostic
        -- classification only: the writer never reads it, and nothing here grants or
        -- fabricates native credit. It rides the dose record below, which resets on a
        -- product change, so one record always means one product.
        local sprayType = g_sprayTypeManager ~= nil
            and type(g_sprayTypeManager.getSprayTypeByFillTypeIndex) == "function"
            and g_sprayTypeManager:getSprayTypeByFillTypeIndex(fillTypeIndex) or nil
        local isTrueLime = sprayType ~= nil and sprayType.isLime == true

        -- #735: stash THIS tick's field-average nutrient delta so markBoomCells can paint
        -- the boom's newly-covered cells with the correct LOCAL dose (each cell = its own
        -- pre-spray value + the local application rate) instead of the drifting field
        -- average. markBoomCells re-scales this per-field-average delta up to a per-cell
        -- delta by (fieldArea / area-covered-this-tick) - see the paint there. Deltas
        -- accumulate across VWW sections in the same tick (each calls applyFertilizer),
        -- and reset when the tick or product changes; sessionCoverageCells (the dedup) is
        -- itself reset on product change (#442) and session end, so a re-spray repaints.
        local now = (g_currentMission and g_currentMission.time) or 0
        if not field._sprayDose or field._sprayDose.time ~= now or field._sprayDose.product ~= fillType.name then
            field._sprayDose = { dN = 0, dP = 0, dK = 0, dPH = 0, dOM = 0,
                                 area = areaInHa, time = now, product = fillType.name,
                                 isTrueLime = isTrueLime }
        end
        local sd = field._sprayDose
        sd.area = areaInHa
        -- [SF-73] a target cycle's N/P/K reaches the map through its polygon writer,
        -- so the boom strip carries only this product's pH and OM
        if entry.N and not sf73 then sd.dN  = sd.dN  + entry.N  * factor * tunFert end
        if entry.P and not sf73 then sd.dP  = sd.dP  + entry.P  * factor * tunFert end
        if entry.K and not sf73 then sd.dK  = sd.dK  + entry.K  * factor * tunFert end
        if entry.pH then sd.dPH = sd.dPH + entry.pH * factor * tunFert end
        if entry.OM then sd.dOM = sd.dOM + entry.OM * factor * tunFert end

        -- REFINED: no pH bulk sync. Like PF's lime map, a boom tool's pH goes only onto
        -- the ground the boom has actually passed over (paintBoomStrip's pass writer);
        -- unsprayed areas keep their old value on the per-pixel map. A narrow tool has
        -- no boom line, so its pH dose is applied across the field instead (the dot
        -- below).
        -- The legacy zoneData bulk loop is gone with the zoneData nutrient path.

        -- Throttled per-field diagnostic (debug mode, lime types always logged; nutrients every 4 s).
        -- Validates that pH shift and nutrient deltas are agronomically sensible.
        -- For LIME/LIQUIDLIME: target ~0.40 pH over a full 1-ha pass at BASE_RATES volume.
        -- For nutrients: visible delta per frame should be tiny; cumulative over full pass = profile value.
        if entry.pH then
            -- pH types (LIME, LIQUIDLIME, GYPSUM): log once per ~1000 L milestone at info
            -- level so it appears in the log without requiring SoilDebug, making it easy to
            -- confirm the hook is firing and the per-frame delta is accumulating correctly.
            local phBuf = field.nutrientBuffer and field.nutrientBuffer[fillTypeIndex] or 0
            local phBufPrev = phBuf - liters
            if math.floor(phBuf / 1000) ~= math.floor(phBufPrev / 1000) then
                SoilLogger.info(
                    "FertApply pH field=%d type=%-12s buf=%.0fL factor=%.4f  pH %.3f -> %.3f (area=%.2fha) trueLime=%s",
                    fieldId, fillType.name, phBuf, factor, dbgPH0, field.pH, areaInHa, tostring(isTrueLime))
            end
            SoilLogger.debug(
                "FertApply pH field=%d type=%-12s liters=%.4f factor=%.6f  pH %.3f -> %.3f (delta=%.4f)",
                fieldId, fillType.name, liters, factor, dbgPH0, field.pH, field.pH - dbgPH0)
        else
            -- Nutrient types: only log once every ~4 s to avoid log spam.
            -- Uses the field buffer length as a crude frame counter (avoids a time lookup).
            local buf = field.nutrientBuffer and field.nutrientBuffer[fillTypeIndex] or 0
            -- Log when buffer crosses a 1000-L boundary (roughly once per ~large-step).
            local prevBuf = buf - liters
            if math.floor(buf / 1000) ~= math.floor(prevBuf / 1000) then
                SoilLogger.debug(
                    "FertApply NPK field=%d type=%-12s buf=%.0fL  N %.1f->%.1f  P %.1f->%.1f  K %.1f->%.1f",
                    fieldId, fillType.name, buf,
                    dbgN0, field.nitrogen, dbgP0, field.phosphorus, dbgK0, field.potassium)
            end
        end

        -- REFINED: per-pixel write at the sprayer position into the runtime value
        -- maps (~2 m/px). The full boom-width strip is painted per-cell by
        -- paintBoomStrip (#735/#762, correct local dose). This dot is the
        -- NARROW-TOOL fallback only: tools whose span is under one cell yield no
        -- boom points, so the strip never paints and this dot is their sole
        -- per-pixel write for N, P, K and OM. (pH is the exception: its dot carries the
        -- field-average dose and is applied at field scope, see the pH block below.)
        -- It DEFERS for as long as a boom pass stays open, that is while the last boom
        -- paint is at most PositionalPH.PASS_GAP_MS (1000 ms) old (a wide sprayer), so it
        -- can't repaint over the correct strip or count a tick the pass already writes.
        -- The defer flag is the PREVIOUS tick's, so every tool's first tick of a
        -- pass reaches this dot once before its strip.
        --
        -- The dot ADDS this tick's delta over a 5 m square through addPaintStrip,
        -- the additive primitive paintBoomStrip uses, on the parallelogram
        -- writeValueAtWorld builds for the same radius. It used to SET the field
        -- scalar there through writeValueAtWorld, which levelled every pixel in the
        -- square to the field average and erased the per-pixel record the strip had
        -- built: a narrow tool crossing a boom strip flattened it, and every tool's
        -- first tick stamped the average over the ground under the sprayer.
        -- The delta is the same expression as the pH dot below and the scalar
        -- update above: this tick's FIELD-AVERAGE delta, not a local dose (the strip
        -- rescales by its own area; the dot has no travel geometry to rescale by).
        -- The footprint is the 5 m square the stamp always used (25 m2). The part of a
        -- dose below one raw step waits in the
        -- field's bank (_nMapBank, _pMapBank, _kMapBank, never saved) and joins the
        -- next dot; whether the dose should be local rather than the field average
        -- is not decided here.
        -- Seeding: none, like the strip. N/P/K/OM are seeded over the field polygon
        -- at birth (vmSeedField) and addPaintStrip skips unrecorded pixels (raw 0),
        -- so ground the seeder never covered stays unrecorded under every tool
        -- instead of being invented at the field average by this one.
        local sprayX = self._lastSprayX
        local sprayZ = self._lastSprayZ
        -- Defer for as long as a boom pass stays open (PositionalPH.PASS_GAP_MS), not a
        -- fixed half second: a tick 500 to 1000 ms after the last boom paint still belongs
        -- to the open pass, which writes it, so a dot there would count it a second time.
        local passGapMs = (PositionalPH ~= nil and PositionalPH.PASS_GAP_MS) or 500
        local boomRecent = field._vmBoomPaintTime ~= nil
            and (now - field._vmBoomPaintTime) >= 0 and (now - field._vmBoomPaintTime) <= passGapMs
        if sprayX and sprayZ and self:vmAvailable() and not boomRecent then
            local vm = self.valueMaps
            local r = 2.5
            local sx, sz, wx, wz, hx, hz = sprayX - r, sprayZ - r, sprayX + r, sprayZ - r, sprayX - r, sprayZ + r
            -- [SF-73] no legacy N/P/K dot on a target cycle
            local dotN  = sf73 and 0 or (entry.N  or 0) * factor * tunFert
            local dotP  = sf73 and 0 or (entry.P  or 0) * factor * tunFert
            local dotK  = sf73 and 0 or (entry.K  or 0) * factor * tunFert
            local dotPH = (entry.pH or 0) * factor * tunFert
            local dotOM = (entry.OM or 0) * factor * tunFert
            -- [N/P/K dot bank] A dot below one raw step banks its remainder on the field, as OM does.
            if dotN ~= 0 then self:_addStripBanked(field, "nitrogen",   "_nMapBank", sx, sz, wx, wz, hx, hz, dotN) end
            if dotP ~= 0 then self:_addStripBanked(field, "phosphorus", "_pMapBank", sx, sz, wx, wz, hx, hz, dotP) end
            if dotK ~= 0 then self:_addStripBanked(field, "potassium",  "_kMapBank", sx, sz, wx, wz, hx, hz, dotK) end
            -- [SF-79] The narrow-tool pH dot carries this tick's FIELD-AVERAGE dose, the
            -- same expression the scalar update above uses for N, P and K. Written at one
            -- grain cell it moved the field's pH by cell area over field area of the dose,
            -- and it was dropped whenever it was below one raw step (a point write is
            -- never banked), so lime from a narrow tool did nothing to the reported pH.
            -- It now goes through the field-scope writer: the part below one raw step is
            -- banked per cause and kind (saved) and the rest is applied across the whole
            -- parcel, then the scalar is republished from the derived report.
            if entry.pH and dotPH ~= 0 and type(self._phApplyField) == "function" then
                self:_phApplyField(fieldId, PositionalPH.OP_DELTA, dotPH, nil, nil, 'application', isTrueLime)
            elseif dotPH ~= 0 then
                vm:addPaintStrip("pH", sx, sz, wx, wz, hx, hz, dotPH)
            end
            if dotOM ~= 0 then self:_addOMStripBanked(field, sx, sz, wx, wz, hx, hz, dotOM) end
            local minimapLayer = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
            if minimapLayer then minimapLayer:markDirty() end
        end

        -- Legacy map-shipped GRLE layers (kept for maps that declare them)
        if self.layerSystem and self.layerSystem.available then
            local x, z = self._lastSprayX, self._lastSprayZ
            if x and z then
                -- [SF-73] the legacy GRLE N/P/K point stamp is the dot's twin: not on a target cycle
                if entry.N and not sf73 then self.layerSystem:updatePixelForField("nitrogen",      x, z, field.nitrogen,      2.0) end
                if entry.P and not sf73 then self.layerSystem:updatePixelForField("phosphorus",    x, z, field.phosphorus,    2.0) end
                if entry.K and not sf73 then self.layerSystem:updatePixelForField("potassium",     x, z, field.potassium,     2.0) end
                if entry.pH then self.layerSystem:updatePixelForField("pH",           x, z, field.pH,            2.0) end
                if entry.OM then self.layerSystem:updatePixelForField("organicMatter",x, z, field.organicMatter, 2.0) end
            end
        end

        -- Per-cell pest/disease stamp (these pressures stay on the coarse zone
        -- grid - they are field-level agronomy, not per-pixel soil chemistry).
        if sprayX and sprayZ and (entry.pestReduction or entry.diseaseReduction) then
            local zone = SoilConstants.ZONE
            local cellKey = tostring(math.floor(sprayX / zone.CELL_SIZE) * 10000
                                   + math.floor(sprayZ / zone.CELL_SIZE))
            if field.fieldArea and field.fieldArea > 0 then areaInHa = field.fieldArea end
            if not field.zoneData then field.zoneData = {} end
            if not field.zoneData[cellKey] then
                local zdCount = 0
                for _ in pairs(field.zoneData) do zdCount = zdCount + 1 end
                if zdCount < MAX_ZONE_CELLS then
                    -- REFINED: this cell carries only biotic pressures + compaction now.
                    -- N/P/K/pH/OM live on the per-pixel value maps, not on zoneData, so
                    -- the #735 baseline nutrient seeding no longer applies here.
                    field.zoneData[cellKey] = {
                        weedPressure    = field.weedPressure,
                        pestPressure    = field.pestPressure,
                        diseasePressure = field.diseasePressure,
                        compaction      = field.compaction,
                    }
                end
            end
            local cell = field.zoneData[cellKey]
            if cell then
                local cellFactor = (liters / 1000.0) / areaInHa
                if entry.pestReduction    then cell.pestPressure    = math.max(0, (cell.pestPressure    or field.pestPressure    or 0) - entry.pestReduction    * cellFactor) end
                if entry.diseaseReduction then cell.diseasePressure = math.max(0, (cell.diseasePressure or field.diseasePressure or 0) - entry.diseaseReduction * cellFactor) end
                -- REFINED: mirror the local reduction onto the per-pixel display
                -- maps so the sprayed strip shows on the pest/disease overlays.
                if self:vmAvailable() then
                    local half = zone.CELL_SIZE * 0.5
                    if entry.pestReduction then
                        self.valueMaps:writeValueAtWorld("pestPressure", sprayX, sprayZ, cell.pestPressure, half)
                    end
                    if entry.diseaseReduction then
                        -- Discovery gate: a sprayed strip must not reveal
                        -- undiscovered disease; paint the UNKNOWN marker until scouted.
                        local shownDisease = SoilValueMaps.UNKNOWN_VALUE
                        if field.diseaseDiscovered then shownDisease = cell.diseasePressure or 0 end
                        self.valueMaps:writeValueAtWorld("diseasePressure", sprayX, sprayZ, shownDisease, half)
                    end
                end
            end
        end
    end

    field.fertilizerApplied = (field.fertilizerApplied or 0) + liters

    -- #1063 part 3 (W3): the pass-coverage notice (checkPassCoverageNotice below).
    -- Crop-protection products (INSECTICIDE, FUNGICIDE, HERBICIDE) share
    -- FERTILIZER_PROFILES entries for pest/disease reduction but are not fertilizers,
    -- so they get no notice. An SF-73 target cycle gets it too, since W2 counts its
    -- coverage as ground; its sentence names the AUTO target rate.
    local isCropProtection = (
        (SoilConstants.PEST_PRESSURE    and SoilConstants.PEST_PRESSURE.INSECTICIDE_TYPES    and SoilConstants.PEST_PRESSURE.INSECTICIDE_TYPES[fillType.name])    or
        (SoilConstants.DISEASE_PRESSURE and SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES   and SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES[fillType.name])    or
        (SoilConstants.WEED_PRESSURE    and SoilConstants.WEED_PRESSURE.HERBICIDE_TYPES      and SoilConstants.WEED_PRESSURE.HERBICIDE_TYPES[fillType.name])
    )
    if not isCropProtection then
        self:checkPassCoverageNotice(fieldId, field, fillType)
    end
end

--- #1063 part 3 (W3; Design's answer of 2026-10-02, section 2): the pass-coverage notice
--- that replaced "Field %d fully treated with %s".
---
--- It fires once per field, product and in-game day, when the CURRENT product's pass
--- coverage (sessionCoverageFraction, which the product-switch reset of #442 and #1145
--- keeps to one product) reaches FERTILIZER_COVERAGE_THRESHOLD, at whatever rate the
--- player chose. It states the coverage and the selected rate, and says "estimated" when
--- the coverage was worked out from litres rather than counted from boom cells (no
--- _geometricCoverageOwner). It no longer compares the product's litres with a 1.0x
--- BASE_RATES dose (RSF-F196 U3 site 2, retired for this notice only), so it never claims
--- that a full dose went down or that N/P/K needs were met.
---
--- The rate is the multiplier the sprayer hook read from the rate manager for this tick
--- (_passRateMult, set beside that lookup and cleared after the hook's pcall). With no
--- rate in reach the notice is not shown, rather than claim x1.00. An SF-73 target cycle
--- (_passRateTarget, set and cleared beside it) has no selected rate: its sentence says
--- the AUTO target rate instead (#1063 W2).
---@param fieldId  number
---@param field    table  self.fieldData[fieldId]
---@param fillType table  the credited product's fill type
function SoilFertilitySystem:checkPassCoverageNotice(fieldId, field, fillType)
    if type(field) ~= "table" or type(fillType) ~= "table" then return end
    if field.sessionLastProduct ~= fillType.name then return end
    local autoTarget = self._passRateTarget == true
    local rate = self._passRateMult
    if not autoTarget and (type(rate) ~= "number" or rate ~= rate or rate <= 0 or rate == math.huge) then return end
    local coverage = field.sessionCoverageFraction or 0
    local target = SoilConstants.SPRAYER_RATE.FERTILIZER_COVERAGE_THRESHOLD or 0.90
    if coverage < target then return end

    local today = (g_currentMission and g_currentMission.environment and
                   g_currentMission.environment.currentDay) or 0
    if type(self.fertNotifyShown) ~= "table" then self.fertNotifyShown = {} end
    local shown = self.fertNotifyShown[fieldId]
    if type(shown) ~= "table" or shown.day ~= today then
        shown = { day = today }
        self.fertNotifyShown[fieldId] = shown
    end
    if shown[fillType.name] then return end
    shown[fillType.name] = true

    local estimated = not field._geometricCoverageOwner
    local pct = math.floor(math.min(1.0, coverage) * 100 + 0.5)
    local name = fillType.title or fillType.name
    local body
    if autoTarget then
        local bodyKey = estimated and "sf_notify_pass_body_target_est" or "sf_notify_pass_body_target"
        body = string.format(g_i18n:getText(bodyKey), fieldId, name, pct)
    else
        local bodyKey = estimated and "sf_notify_pass_body_est" or "sf_notify_pass_body"
        body = string.format(g_i18n:getText(bodyKey), fieldId, name, pct, rate)
    end
    self:showNotification(g_i18n:getText("sf_notify_treated_title"), body)
end

-- =========================================================
-- [SF-73] target-accurate N/P/K: the soil system's side
-- =========================================================

--- The three factors applyFertilizer's credit uses for a product, so the target
--- inversion and the credit can never disagree: the declared kg/L mass equivalent
--- (1 for passthrough products), the replenishment multiplier and the fertilizer
--- tuning. Same expressions as the nutrient branch above.
---@return number unitFactor, number rr, number tuning
function SoilFertilitySystem:sf73CreditFactors(fillType)
    local unitFactor = massEquivalent(fillType, 1)
    local rrIdx  = self.settings.replenishmentRate or 3
    local rr = SoilConstants.DIFFICULTY.REPLENISHMENT_MULTIPLIERS[rrIdx] or 1.0
    local tuning = getTuningMult(self.settings, "tuningFertilizerEfficiency", "RATE_MULT")
    return unitFactor, rr, tuning
end

--- The baseline a save writes for a field. A field never touched by SF-73 has had
--- no SF-73 change, so its current scalars are still the legitimate pre-SF-73
--- values and are frozen here rather than lost; a field marked unavailable stays so.
---@return table|nil { N, P, K }
function SoilFertilitySystem:sf73BaselineForSave(field)
    if TargetApplication == nil or type(field) ~= "table" or field._sf73BaselineUnavailable then return nil end
    if not TargetApplication.validBaseline(field._sf73Baseline) then TargetApplication.freezeBaseline(field) end
    local b = field._sf73Baseline
    if not TargetApplication.validBaseline(b) then return nil end
    return b
end

--- Read contract 1 (SF-73 section 6): the machine-pass answer for a vehicle, a
--- copy, or nil when there is none. Never a zero success for a missing plan.
function SoilFertilitySystem:getApplicationTargetResult(vehicle)
    local ta = self.targetApplication
    if ta == nil then return nil end
    local ok, r = pcall(ta.getApplicationTargetResult, ta, vehicle)
    if ok then return r end
    return nil
end

--- Whether SF-73 target mode governs this vehicle's pass, for the HUD (one read on
--- every role; false when the module or the read is unavailable).
function SoilFertilitySystem:isTargetModeForDisplay(vehicle)
    local ta = self.targetApplication
    if ta == nil or type(ta.isTargetModeForDisplay) ~= "function" then return false end
    local ok, on = pcall(ta.isTargetModeForDisplay, ta, vehicle)
    return ok and on == true
end

--- [W1b] The field's last confirmed target footprint outcome (REACHED, a shortfall, or a
--- post-spend failure), a copy, for the PDA; nil when this peer has seen none since
--- load or join. Display only: one footprint's result, never a field claim.
function SoilFertilitySystem:getLastTargetPassForField(fieldId)
    local ta = self.targetApplication
    if ta == nil or type(ta.getLastOutcomeForField) ~= "function" then return nil end
    local ok, r = pcall(ta.getLastOutcomeForField, ta, fieldId)
    if ok then return r end
    return nil
end

--- [PDA pause] The field's last no-crop pause (an AUTO refusal for no growing crop on this
--- field), a copy carrying `notedAt` and the `fieldCrop` stamp it was noted under, for the PDA;
--- nil when this peer has seen none since load or join. Display only.
--- getLastTargetPassForField above stays outcomes only.
function SoilFertilitySystem:getLastTargetPauseForField(fieldId)
    local ta = self.targetApplication
    if ta == nil or type(ta.getLastPauseForField) ~= "function" then return nil end
    local ok, r = pcall(ta.getLastPauseForField, ta, fieldId)
    if ok then return r end
    return nil
end

--- [W1b] The refusal reason a player surface names for a target result (the one display
--- order the HUD and the PDA read, TargetNutrientCore.REASON_DISPLAY_ORDER), so another
--- mod's view (FarmTablet, W1c) names the same reason. nil for an
--- outcome, or for a result with no reason it knows.
function SoilFertilitySystem:getTargetPrimaryReason(result)
    if TargetNutrientCore == nil or type(TargetNutrientCore.primaryReason) ~= "function" then return nil end
    local ok, reason = pcall(TargetNutrientCore.primaryReason, result)
    if ok then return reason end
    return nil
end

--- Read contract 2 (SF-73 section 6): the crop-need answer. FIELD_REPORT from the
--- field scalars without coordinates; strict LOCAL map truth with them.
--- The readers (SeasonalCropStress, DairyCore) move to crop windows on this answer and
--- keep their complete legacy paths for a nil one (Design, on #1029).
function SoilFertilitySystem:getCropNutrientRelationship(fieldId, x, z)
    local ta = self.targetApplication
    if ta == nil then return nil end
    local ok, r = pcall(ta.getCropNutrientRelationship, ta, fieldId, x, z)
    if ok then return r end
    return nil
end

--- Incremental insecticide application (called every frame while spraying)
function SoilFertilitySystem:onInsecticideAppliedIncremental(fieldId, reduction)
    if not self.settings.pestPressure then return end
    local field = self:getOrCreateField(fieldId, false)
    if not field then return end

    local before = field.pestPressure or 0
    field.pestPressure = math.max(0, before - reduction)
    -- #1030: the protection grant is not here. Every caller runs this only when its
    -- capped reduction is positive, so a grant here never came once the day's cap was
    -- spent. The callers grant through _grantCropProtection on every tick instead.

    -- Update per-cell pest pressure for existing zoneData entries only.
    -- Do NOT create new entries here - doing so would stamp N/P/K/pH/OM field-average
    -- values onto cells the insecticide boom passes over, making those cells appear
    -- "treated with nutrients" on the soil map overlay (issue #517 root cause).
    local x, z = self._lastSprayX, self._lastSprayZ
    if x and z and field.zoneData then
        local zone = SoilConstants.ZONE
        local cellKey = tostring(math.floor(x / zone.CELL_SIZE) * 10000 + math.floor(z / zone.CELL_SIZE))
        local cell = field.zoneData[cellKey]
        if cell then
            cell.pestPressure = math.max(0, (cell.pestPressure or field.pestPressure or 0) - reduction)
        end
    end
end

--- Incremental fungicide application
function SoilFertilitySystem:onFungicideAppliedIncremental(fieldId, reduction)
    if not self.settings.diseasePressure then return end
    local field = self:getOrCreateField(fieldId, false)
    if not field then return end
    if not self:_diseaseHostAllowsTreatment(field) then return end   -- #1210: no crop

    local before = field.diseasePressure or 0
    field.diseasePressure = math.max(0, before - reduction)
    -- #1030: the protection grant is not here (see onInsecticideAppliedIncremental).

    -- Update per-cell disease pressure for existing zoneData entries only.
    -- Do NOT create new entries here - doing so would stamp N/P/K/pH/OM field-average
    -- values onto cells the fungicide boom passes over, making those cells appear
    -- "treated with nutrients" on the soil map overlay (issue #517 root cause).
    local x, z = self._lastSprayX, self._lastSprayZ
    if x and z and field.zoneData then
        local zone = SoilConstants.ZONE
        local cellKey = tostring(math.floor(x / zone.CELL_SIZE) * 10000 + math.floor(z / zone.CELL_SIZE))
        local cell = field.zoneData[cellKey]
        if cell then
            cell.diseasePressure = math.max(0, (cell.diseasePressure or field.diseasePressure or 0) - reduction)
        end
    end
end

-- =====================================================================
-- CROP-PROTECTION GRANT (#1030)
-- =====================================================================
-- The >= 80% coverage protection grant (COVERAGE.PROTECTION_THRESHOLD, #441) used to
-- sit inside each route's `reduction > 0` block: the herbicide direct path, and the
-- insecticide and fungicide incrementals, which the other four routes call only when
-- their capped reduction is positive. Once a field's daily reduction cap was spent, a
-- field that crossed 80% later that day was never protected. Every route now calls
-- this on every application tick, after its own coverage tracking where it has one,
-- whatever the reduction was. The threshold, the durations and the cap are unchanged.
local PROTECTION_KINDS = {
    herbicide   = { setting = "weedPressure",    days = "herbicideDaysLeft" },
    insecticide = { setting = "pestPressure",    days = "insecticideDaysLeft" },
    fungicide   = { setting = "diseasePressure", days = "fungicideDaysLeft" },
}

--- Grant (or refresh) a crop-protection window once the field's session coverage has
--- reached the threshold. Durations are in in-game DAYS (decremented 1/game-day, #639).
---@param kind string "herbicide" | "insecticide" | "fungicide"
---@return boolean newlyGranted true only when the field had no window of this kind before
function SoilFertilitySystem:_grantCropProtection(fieldId, field, kind)
    local k = PROTECTION_KINDS[kind]
    if not k or not field or not self.settings[k.setting] then return false end
    -- #1210: no fungicide protection on a field with no crop.
    if kind == "fungicide" and not self:_diseaseHostAllowsTreatment(field) then return false end
    local protThreshold = SoilConstants.COVERAGE and SoilConstants.COVERAGE.PROTECTION_THRESHOLD or 0.80
    if (field.sessionCoverageFraction or 0) < protThreshold then return false end

    local days
    if kind == "herbicide" then
        -- MAINTENANCE row 166: the grant writes no weed map. It used to call
        -- applyWeedMapState(WITHERED) on the first grant, which reads ONE weed state at the
        -- field's centre and writes its replacement to every pixel of the field polygon.
        -- Vanilla herbicide already withers the ground the pass sprays, and Soil only
        -- counts vanilla HERBICIDE (#839).
        days = SoilDuration.seasonScaled(SoilConstants.WEED_PRESSURE.HERBICIDE_DURATION_DAYS)
    elseif kind == "insecticide" then
        days = SoilDuration.seasonScaled(SoilConstants.PEST_PRESSURE.INSECTICIDE_DURATION_DAYS)
    else
        local cm = SoilConstants.DISEASE_CLIMATE_MOISTURE[self.settings.diseaseMoisture or 2]
            or SoilConstants.DISEASE_CLIMATE_MOISTURE[2]
        days = math.floor(SoilDuration.seasonScaled(SoilConstants.DISEASE_PRESSURE.FUNGICIDE_DURATION_DAYS)
            * (cm.fungicideMult or 1))
    end

    local wasProtected = (field[k.days] or 0) > 0
    field[k.days] = days
    return not wasProtected and days > 0
end

--- One field update to the clients (server, multiplayer only): the send the herbicide
--- path has made since #257. A route calls it for a newly granted window, so clients
--- see protection turn on without waiting for the next full sync.
function SoilFertilitySystem:_broadcastProtectionUpdate(fieldId, field)
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo
        and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent then
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
        end
    end
end

-- =====================================================================
-- DAILY REDUCTION CAP HELPERS
-- =====================================================================
-- The Direct-path functions below are invoked every frame by the sprayer hook
-- (~60x/sec). Each call computes a per-frame reduction from `liters`, but the
-- base sprayer LPS (~93.5 L/ha for liquid) is ~60× the "target rate" entries
-- in Constants (1.5 L/ha for HERBICIDE, similar for INSECTICIDE/FUNGICIDE).
-- Without a cap, a 40% weed pressure field drops to 0% in < 1 second (issue
-- #205 over-effectiveness bug).
--
-- Fix: cap total daily reduction at REDUCTION × effectiveness.  Progress is
-- still smooth per-frame (good HUD feel) but over-application is useless -
-- matching realism and the once-per-day model used by onHerbicideApplied.
---@return number currentDay
local function _soilGetCurrentDay()
    return (g_currentMission and g_currentMission.environment and
            g_currentMission.environment.currentDay) or 0
end

--- Apply capped daily reduction to a pressure field.
-- @param dailyTable    self.herbicideDailyApplied[fieldId] = { day = N, applied = X }
-- @param fieldId       field id
-- @param proposedRed   unclamped per-frame reduction
-- @param maxDailyRed   cap for today (REDUCTION × effectiveness)
-- @return clamped reduction to actually apply this frame
local function _soilApplyCappedReduction(dailyTable, fieldId, proposedRed, maxDailyRed)
    local today = _soilGetCurrentDay()
    local entry = dailyTable[fieldId]
    if not entry or entry.day ~= today then
        entry = { day = today, applied = 0 }
        dailyTable[fieldId] = entry
    end
    local remaining = math.max(0, maxDailyRed - entry.applied)
    local clamped = math.min(proposedRed, remaining)
    entry.applied = entry.applied + clamped
    return clamped
end

--- #1145: clear this field's overlap record (and session coverage) the moment a
--- product switch is detected, independent of whether a tick has sprayed anything
--- yet. The existing #442 reset below (inside trackSprayerCoverage) needs liters > 0
--- to fire, but Overlap Prevention can suppress every section before that ever
--- happens, once the previous product already finished covering the field - a
--- deadlock with no way out until day change or plowing. HookManager's overlap gate
--- calls this first, from the pending fill type alone, so the switch can never block
--- on its own stale coverage. sessionLastProduct is deliberately left untouched: the
--- #442 check below still needs to see the OLD name once liters > 0, so it reruns
--- this same reset (now a no-op) and then writes the new name itself, same as always.
---@param fieldId number
---@param fillTypeName string
function SoilFertilitySystem:clearOverlapOnProductChange(fieldId, fillTypeName)
    local field = self.fieldData[fieldId]
    if not field then return end
    if not fillTypeName or not field.sessionLastProduct or fillTypeName == field.sessionLastProduct then
        return
    end
    field.sessionCoverageHa       = 0
    field.sessionCoverageFraction = 0
    field.sessionCoverageCells    = {}
    field.sessionOverlapOdo, field.sessionOverlapBy = nil, nil
    field._geometricCoverageOwner = nil
    field.sprayTrailPts           = nil
end

--- Track sprayer coverage using liters consumed per tick as a proxy for area sprayed.
-- Replaces the old cell-based tracker that used only the rootNode position, which
-- severely under-reported coverage for wide-boom equipment: a 28 m sprayer covers
-- ~28 cells per pass but the rootNode only visits 1 cell, so a 95 % pass showed
-- only ~20 % coverage in the HUD.
--
-- Area-based approach: liters consumed per tick is proportional to
--   boom_width × speed × LPS_rate
-- Dividing by the litres per hectare the pass actually applied converts liters →
-- hectares covered. This is field-size and boom-size independent, and independent of
-- the rate the player chose: Soil's usage formula is the worked area times the native
-- rate times the start hook's multiplier, so dividing out both leaves the area (#1063).
--
-- Called from the sprayer hook with the liters it consumed (after the rate multiplier).
-- For fertilizer products, updateFractions should be false because markBoomCells
-- handles coverage via spatial cell deduplication (eliminates overlap inflation).
-- For crop protection direct paths (herbicide/insecticide/fungicide) where no
-- boomPoints are available, updateFractions remains true (liter-based fallback).
---@param fieldId        number
---@param liters         number   Liters consumed this tick (the rate multiplier included)
---@param fillTypeName   string|nil
---@param updateFractions boolean|nil  false = skip area update, only record product name
---@param litersPerHa    number|nil  the litres per hectare this pass applied: the product's
---                                  native rate times the multiplier applied
---                                  (HookManager.getNativeSprayRatePerHa, the start hook)
function SoilFertilitySystem:trackSprayerCoverage(fieldId, liters, fillTypeName, updateFractions, litersPerHa)
    -- MAINTENANCE row 169: while the sprayer hook replays a rig's secondary tanks, the pass's
    -- coverage belongs to the active tank. Return before the #442 reset, the name write and
    -- the area add, so a secondary neither wipes the session nor counts its ground twice.
    if self._multiTankCoverageHold then return end
    if not liters or liters <= 0 then return end
    local field = self.fieldData[fieldId]
    if not field then return end

    -- Reset session coverage when the product changes (issue #442)
    if fillTypeName and field.sessionLastProduct and fillTypeName ~= field.sessionLastProduct then
        field.sessionCoverageHa       = 0
        field.sessionCoverageFraction = 0
        field.sessionCoverageCells    = {}
        field.sessionOverlapOdo, field.sessionOverlapBy = nil, nil   -- MAINTENANCE row 234
        field._geometricCoverageOwner = nil  -- #753: re-detect geometric path for new product
        field.sprayTrailPts           = nil
    end

    if fillTypeName then field.sessionLastProduct = fillTypeName end

    -- Fertilizer products: coverage is handled by markBoomCells (cell dedup).
    if updateFractions == false then return end

    -- Liter-based coverage is a FALLBACK for applications with no boom position.
    -- If the geometric path (markBoomCells) is actively tracking coverage for this
    -- field (overlayOnly=false), defer to it: adding the liter estimate on top
    -- double-counts and pins Pass% at 100% (#726). Use _geometricCoverageOwner
    -- instead of sessionCoverageCells, because overlayOnly mode populates cells for
    -- spray trail dedup but does NOT update coverage fractions (#753).
    if field._geometricCoverageOwner then return end

    -- Crop protection fallback: liter-based area estimate (no boom position available).
    local areaInHa = (field.fieldArea and field.fieldArea > 0) and field.fieldArea or 1.0

    -- #1063: litres over the litres per hectare the pass applied, litres with litres.
    -- RSF-F196 U3 site 3 (the mass conversion before a kg/ha BASE_RATES divisor) is
    -- retired with that divisor: no litre meets a kg/ha number here any more. A caller
    -- with no rate counts no area, and the miss is counted, never silent.
    if type(litersPerHa) ~= "number" or not (litersPerHa > 0) or litersPerHa == math.huge then
        SoilFertilitySystem.coverageRateMissing = (SoilFertilitySystem.coverageRateMissing or 0) + 1
        return
    end
    local areaThisTick = liters / litersPerHa
    field.coveredAreaHa = (field.coveredAreaHa or 0) + areaThisTick

    local prevCoverage = field.coverageFraction or 0
    field.coverageFraction = math.min(1.0, field.coveredAreaHa / areaInHa)

    field.sessionCoverageHa       = math.min(areaInHa, (field.sessionCoverageHa or 0) + areaThisTick)
    field.sessionCoverageFraction = math.min(1.0, field.sessionCoverageHa / areaInHa)

    for _, m in ipairs(COVERAGE_MILESTONES) do
        if prevCoverage < m and field.coverageFraction >= m then
            SoilLogger.debug("Coverage field=%d  %.0f%% covered (%.3f/%.3f ha)  type=%s",
                fieldId, m * 100, field.coveredAreaHa, areaInHa, fillTypeName or "?")
            break
        end
    end
end

--- Resolve and cache the world-space crop-boundary polygon for a field.
--- Used to bound coverage + overlay stamping to the actual field polygon so that
--- wide-boom overhang past the headland and turn-row sweeps can't credit off-field
--- cells (which previously pushed pass% to 100% before the field was done).
--- Resolved once per field and cached on field._polyVerts:
---   • a verts array (>=3 points) when the polygon is available
---   • false when it is not (caller falls back to counting every cell)
--- Same resolution path as _prePopulateZoneData (g_fieldManager.fields → polygonPoints).
---@param fieldId number
---@param field   table   self.fieldData[fieldId]
---@return table|nil verts  Array of {x=, z=} world coords, or nil when unavailable
function SoilFertilitySystem:_getFieldPolyVerts(fieldId, field)
    -- Cached result: verts table = available, false = resolved-but-unavailable.
    if field._polyVerts ~= nil then
        return field._polyVerts or nil
    end

    local verts = nil
    if g_fieldManager and g_fieldManager.fields then
        for _, f in ipairs(g_fieldManager.fields) do
            if f and f.farmland and f.farmland.id == fieldId then
                local polyNodes = f.polygonPoints
                if polyNodes and #polyNodes > 0 then
                    verts = {}
                    for i = 1, #polyNodes do
                        local nodeId = polyNodes[i]
                        if nodeId and nodeId ~= 0 then
                            local ok, wx, _, wz = pcall(getWorldTranslation, nodeId)
                            if ok and wx then
                                table.insert(verts, {x = wx, z = wz})
                            end
                        end
                    end
                end
                break
            end
        end
    end

    if verts and #verts >= 3 then
        field._polyVerts = verts
        return verts
    end

    field._polyVerts = false  -- mark unavailable so we don't retry every spray tick
    return nil
end

--- [SF-52] The COMPLETE parcel-union polygon collection for a public farmland
--- id: EVERY current engine field polygon whose farmland.id matches, never the
--- first match. SF-52's point membership, region plan and area-weighted summary
--- use this so a second field on the same farmland no longer borrows the first
--- field's geometry (brief section 2; invariant 2). The single-polygon
--- _getFieldPolyVerts above keeps its first-match contract for its many other
--- consumers, which this does not touch.
---
--- Returns an array of vertex arrays ({ {x=, z=}, ... }), each with >= 3 points,
--- in field-manager order (the union fingerprint sorts, so order does not affect
--- identity); nil when the farmland has no resolvable polygon yet. Cached per
--- farmland id on self._farmlandPolygons and dropped on the same
--- ownership/geometry invalidation as the single-polygon cache and at the start
--- of each viability pass.
---@param farmlandId number
---@return table|nil polygons  { verts, verts, ... }
function SoilFertilitySystem:_getFarmlandPolygons(farmlandId)
    if farmlandId == nil then return nil end
    self._farmlandPolygons = self._farmlandPolygons or {}
    local cached = self._farmlandPolygons[farmlandId]
    if cached ~= nil then
        return cached or nil   -- false = resolved-but-unavailable
    end

    local polygons = {}
    if g_fieldManager and g_fieldManager.fields then
        for _, f in ipairs(g_fieldManager.fields) do
            if f and f.farmland and f.farmland.id == farmlandId then
                local polyNodes = f.polygonPoints
                if polyNodes and #polyNodes > 0 then
                    local verts = {}
                    for i = 1, #polyNodes do
                        local nodeId = polyNodes[i]
                        if nodeId and nodeId ~= 0 then
                            local ok, wx, _, wz = pcall(getWorldTranslation, nodeId)
                            if ok and wx then
                                verts[#verts + 1] = { x = wx, z = wz }
                            end
                        end
                    end
                    if #verts >= 3 then
                        polygons[#polygons + 1] = verts
                    end
                end
                -- NO break: collect every field polygon on this farmland.
            end
        end
    end

    if #polygons > 0 then
        self._farmlandPolygons[farmlandId] = polygons
        return polygons
    end
    self._farmlandPolygons[farmlandId] = false
    return nil
end

--- [SF-52] Drop the parcel-union cache. Called on ownership/geometry change and
--- at the start of each viability pass so the union re-resolves from the live
--- g_fieldManager rather than a stale collection.
function SoilFertilitySystem:_invalidateFarmlandPolygons()
    self._farmlandPolygons = nil
end

--- Stamp zone cells at every position in boomPoints and update cell-deduped coverage.
--- Coverage (session + daily) is incremented only for cells not previously visited,
--- eliminating overlap inflation from headland turns and second passes.
--- Cells whose centre falls outside the field polygon are rejected so coverage
--- stays consistent with the polygon-bounded overlay (see _prePopulateZoneData).
--- Also stamps visual overlay entries (zoneData) for the PDA map.
--- Called from HookManager after applySingle to fill in the full lateral sweep.
---
--- overlayOnly: when true, stamp the visual overlay (zoneData) and the spray trail
--- but DO NOT advance the session/daily coverage counters - the caller drives those
--- via the liter-based trackSprayerCoverage instead. Used for broadcast / dry
--- spreaders (no VariableWorkWidth): the per-field polygon test below rejects boom
--- cells that credit the wrong sub-field on multi-field farmlands, which froze the
--- pass% / session-ha counters for dry spreaders after #626 rerouted them off the
--- liter path (#650). The liter estimate has no such polygon dependency.
---@param fieldId   number
---@param boomPoints table  Array of {x=, z=} world positions
---@param overlayOnly boolean|nil  When true, stamp visuals only; skip coverage counters
---@param stampVehicle table|nil  The spraying vehicle. Recorded with its driven distance
---       (_sfOdoM) in each new session stamp so overlap prevention can tell this
---       vehicle's current pass from an earlier one (HookManager.isCellSprayedEarlier).
function SoilFertilitySystem:markBoomCells(fieldId, boomPoints, overlayOnly, stampVehicle)
    if not boomPoints or #boomPoints == 0 then return end
    local field = self.fieldData and self.fieldData[fieldId]
    if not field then return end

    local zone     = SoilConstants.ZONE
    local cellArea = zone.CELL_AREA_HA  -- 0.01 ha per 10×10 m cell
    local areaInHa = (field.fieldArea and field.fieldArea > 0) and field.fieldArea or 1.0

    -- Field polygon (nil = unavailable → count every cell, as before).
    local polyVerts = self:_getFieldPolyVerts(fieldId, field)

    if not field.sessionCoverageCells then field.sessionCoverageCells = {} end
    if not field.dailyCoverageCells   then field.dailyCoverageCells   = {} end
    if not field.zoneData             then field.zoneData             = {} end

    local seen = {}
    for _, pt in ipairs(boomPoints) do
        local cx = math.floor(pt.x / zone.CELL_SIZE)
        local cz = math.floor(pt.z / zone.CELL_SIZE)
        local cellKey = tostring(cx * 10000 + cz)
        if not seen[cellKey] then
            seen[cellKey] = true

            -- Cell centre - used both for the polygon membership test and the
            -- spray-trail point so they stay in lockstep.
            local cellCx = (cx + 0.5) * zone.CELL_SIZE
            local cellCz = (cz + 0.5) * zone.CELL_SIZE

            -- Reject boom cells whose centre falls outside the field polygon.
            -- Wide-boom overhang past the headland and turn-row sweeps would
            -- otherwise credit off-field cells, inflating pass% to 100% before
            -- the field interior is actually covered. This matches the overlay,
            -- which is already polygon-bounded in _prePopulateZoneData. When the
            -- polygon is unavailable (polyVerts == nil) fall back to counting all.
            if polyVerts == nil or _isPointInPoly(cellCx, cellCz, polyVerts) then

                -- ── Coverage deduplication ─────────────────────────────────────────
                -- The stamp records who stamped the cell and how far that vehicle had
                -- driven, so the overlap check can tell the pass that stamped the cell
                -- from an earlier one (HookManager.isCellSprayedEarlier).
                if not field.sessionCoverageCells[cellKey] then
                    field.sessionCoverageCells[cellKey] = {
                        ms  = (g_currentMission and g_currentMission.time) or 0,
                        odo = stampVehicle and stampVehicle._sfOdoM or nil,
                        by  = stampVehicle,
                    }
                    -- Coverage area is no longer added per 10 m cell here; markOverlapCells adds it per 2 m cell (#1098).
                    -- ── Spray trail (in-view overlay) ──────────────────────────────
                    -- Cache world-center + terrain height for SoilHUD:drawSprayTrail().
                    if not field.sprayTrailPts then field.sprayTrailPts = {} end
                    local twy = 0.3
                    if g_terrainNode then
                        local ok, h = pcall(getTerrainHeightAtWorldPos, g_terrainNode, cellCx, 0, cellCz)
                        if ok and h then twy = h + 0.3 end
                    end
                    table.insert(field.sprayTrailPts, {wx = cellCx, wy = twy, wz = cellCz})
                end
                if not overlayOnly and not field.dailyCoverageCells[cellKey] then
                    field.dailyCoverageCells[cellKey] = true
                end

                -- ── Pressure zone stamp (zoneData) ─────────────────────────────────
                -- REFINED: nutrient values now live on the per-pixel value maps
                -- (paintBoomStrip / applyFertilizer); zoneData cells only carry the
                -- pressure/compaction stamps used by See&Spray and the compaction
                -- rebuild. Cell cap unchanged.
                --
                -- SEED ON CREATE, WRITE NOTHING ON UPDATE. An existing cell holds real
                -- per-cell work this stamper knows nothing about, and re-stamping the
                -- field average destroyed all of it on the next boom pass:
                --   tillage reductions  - plough :1129-1135, cultivator :1281-1287,
                --                         secondary tillage :1466-1472
                --   treatment reductions- entry map :4926-4927, insecticide :5003,
                --                         fungicide :5035, herbicide :5445
                -- The treatment cases were the worst: the base-class sprayer hook calls
                -- markBoomCells in the SAME invocation that applied the product, so a
                -- per-cell reduction was erased before the pass finished.
                -- Compaction already followed this rule; the three pressures now match it.
                --
                -- The DAILY weed propagation (:4056-4064) is deliberately untouched and
                -- still re-syncs every cell to the field value once a day. That is
                -- correct and must stay: weed's ground truth is the base-game density
                -- map, so the cell is a mirror, and refreshing a mirror to match its
                -- source is not the same operation as flattening it mid-pass.
                local canWrite = true
                if field.zoneData[cellKey] == nil then
                    if (field.zoneDataSize or 0) >= MAX_ZONE_CELLS then canWrite = false end
                end
                if canWrite then
                    if field.zoneData[cellKey] == nil then
                        field.zoneDataSize = (field.zoneDataSize or 0) + 1
                        field.zoneData[cellKey] = {}
                    end
                    local zc = field.zoneData[cellKey]
                    if zc.weedPressure    == nil then zc.weedPressure    = field.weedPressure    or 0 end
                    if zc.pestPressure    == nil then zc.pestPressure    = field.pestPressure    or 0 end
                    if zc.diseasePressure == nil then zc.diseasePressure = field.diseasePressure or 0 end
                    if zc.compaction      == nil then zc.compaction      = field.compaction      or 0 end
                end
            end
        end
    end

    -- RSF-762: value-map painting no longer lives here. markBoomCells only marks
    -- coverage (session/daily cells, pass percent, spray trail, zoneData seed-on-create).
    -- The per-cell addValueAtWorld painter was moved out: it painted before the paint,
    -- orphaned whole rows when the dose guard failed, quantised to whole 10 m cells
    -- (staircasing on angled passes), and banded per tick. paintBoomStrip now owns the
    -- painting as a swept additive quad, self-healing a failed tick by spanning the gap.
    -- Coverage bookkeeping above is unchanged by design.

    -- Recompute fractions after all cells are processed.
    -- In overlayOnly mode the counters are owned by trackSprayerCoverage (liter-based);
    -- leave the fractions it set untouched so the pass% / ha display stays consistent.
    if not overlayOnly then
        -- Mark this field as geometrically tracked so trackSprayerCoverage's guard knows
        -- the cell-dedup path is actually updating coverage fractions (#753).
        --
        -- F61 (VWW half of #650): claim ownership ONLY once at least one cell has
        -- actually been accepted. Claiming unconditionally is what freezes coverage on a
        -- multi-field farmland: _getFieldPolyVerts resolves the FIRST field polygon on the
        -- farmland, so on the OTHER field every boom-cell centre fails _isPointInPoly and
        -- nothing accrues -- yet the flag was still set, and the guard at :5226 then locked
        -- out the liter fallback for the rest of the session. Coverage and Pass% sat at 0%
        -- and the 80% PROTECTION_THRESHOLD never opened, which is the reported symptom.
        --
        -- Gating on the cell set makes the degradation correct instead: no accepted cells
        -- means the geometric path is not tracking anything, so the liter fallback stays
        -- available exactly as it does for a non-VWW implement. When the polygon IS right
        -- the first accepted cell claims ownership on the same call as before, so the
        -- healthy path is unchanged and there is still no double-count.
        --
        -- next() is O(1) and sessionCoverageCells is already cleared at every site that
        -- clears _geometricCoverageOwner, so this needs no new state to keep in sync.
        if next(field.sessionCoverageCells) ~= nil then
            field._geometricCoverageOwner = true
        end
        field.coverageFraction        = math.min(1.0, (field.coveredAreaHa  or 0) / areaInHa)
        field.sessionCoverageFraction = math.min(1.0, (field.sessionCoverageHa or 0) / areaInHa)

        -- Issue #660 / #661 diagnostics: pass% is reported wrong on some implements - the
        -- fertilizing seeder over-counts (94% at half done), a wide dry-lime spreader on a
        -- 40 ha field under-counts (35% when nearly done). Log the raw inputs (unique session
        -- cells, session ha, field ha, fraction, boom-point count, cell ha) throttled once / 2 s
        -- per field so a single user log shows whether the FIELD AREA or the CELL COUNT is off.
        local _now = (g_currentMission and g_currentMission.time) or 0
        if (_now - (field._covDiagAt or 0)) > 2000 then
            field._covDiagAt = _now
            local nCells = 0
            for _ in pairs(field.sessionCoverageCells) do nCells = nCells + 1 end
            SoilLogger.debug("CoverageDiag field=%d cells=%d sessHa=%.3f fieldHa=%.3f frac=%.0f%% boomPts=%d cellHa=%.4f",
                fieldId, nCells, field.sessionCoverageHa or 0, areaInHa,
                (field.sessionCoverageFraction or 0) * 100, #boomPoints, cellArea)
        end
    end

    -- Full pass complete - clear trail so the overlay disappears as a visual reward.
    -- Match the 0.99 threshold used by overlap prevention so dots clear when the
    -- sprayer auto-shuts off rather than requiring the last fractional percent.
    if (field.sessionCoverageFraction or 0) >= 0.99 and field.sprayTrailPts then
        field.sprayTrailPts = nil
    end
end

--- MAINTENANCE row 234: overlap prevention's own finer record (HookManager's
--- getBoomOverlapPositions and isOverlapCellSprayedEarlier). Each point stamps its
--- ZONE.OVERLAP_CELL_SIZE cell once, with the stamping vehicle and its driven distance,
--- as markBoomCells stamps the 10 m session cells (false where either is unknown), and
--- only where the cell's centre is inside the field polygon, as there. Two plain maps,
--- not a table per cell. Session only and server only: never saved or sent, cleared
--- with the session cells. With countArea it also adds each newly covered 2 m cell to the
--- session and daily coverage area.
---@param fieldId number
---@param points table|nil  Array of {x=, z=} world positions
---@param stampVehicle table|nil
---@param countArea boolean|nil  true when this call owns the coverage area (#1098)
---@param wholeFieldCellsVerified boolean|nil  the spot receipt already verified every complete cell
function SoilFertilitySystem:markOverlapCells(fieldId, points, stampVehicle, countArea)
    if not points or #points == 0 then return end
    local field = self.fieldData and self.fieldData[fieldId]
    if not field then return end
    if HookManager == nil or type(HookManager.overlapCellKey) ~= "function" then return end
    local size = SoilConstants.ZONE.OVERLAP_CELL_SIZE
    local polyVerts = self:_getFieldPolyVerts(fieldId, field)
    local odoMap, byMap = field.sessionOverlapOdo, field.sessionOverlapBy
    if odoMap == nil or byMap == nil then
        odoMap, byMap = {}, {}
        field.sessionOverlapOdo, field.sessionOverlapBy = odoMap, byMap
    end
    local odo = stampVehicle and stampVehicle._sfOdoM or false
    local by = stampVehicle or false

    local cellHa = SoilConstants.ZONE.OVERLAP_CELL_AREA_HA
    local areaInHa = (field.fieldArea and field.fieldArea > 0) and field.fieldArea or 1.0
    local daily = nil
    if countArea then
        daily = field.dailyOverlapCells
        if daily == nil then daily = {}; field.dailyOverlapCells = daily end
    end

    for _, pt in ipairs(points) do
        local key = HookManager.overlapCellKey(pt.x, pt.z)
        local cx = (math.floor(pt.x / size) + 0.5) * size
        local cz = (math.floor(pt.z / size) + 0.5) * size
        local inPoly = polyVerts == nil or _isPointInPoly(cx, cz, polyVerts)

        if inPoly then
            if odoMap[key] == nil then
                odoMap[key] = odo
                byMap[key] = by
                if countArea then
                    field.sessionCoverageHa = math.min(areaInHa, (field.sessionCoverageHa or 0) + cellHa)
                end
            end
            if countArea and daily[key] == nil then
                daily[key] = true
                field.coveredAreaHa = math.min(areaInHa, (field.coveredAreaHa or 0) + cellHa)
            end
        end
    end

    if countArea then
        field.coverageFraction        = math.min(1.0, (field.coveredAreaHa  or 0) / areaInHa)
        field.sessionCoverageFraction = math.min(1.0, (field.sessionCoverageHa or 0) / areaInHa)
    end
end

--- Direct-path buffering for non-profile products (Herbicide/Insecticide/Fungicide)
-- NOTE: the formula (liters/targetVol)×REDUCTION depends on targetRate (from
-- Constants, a real-world L/ha figure ~1.5) matching the actual vanilla sprayer
-- LPS (~93.5 L/ha for liquid).  It does NOT - hence the daily cap below.
local function herbicideDose(area, litres, effectiveness)
    local targetVol = area * SoilConstants.SPRAYER_RATE.BASE_RATES.HERBICIDE.value
    if targetVol <= 0 then return nil end
    local strength = SoilConstants.WEED_PRESSURE.HERBICIDE_PRESSURE_REDUCTION or 30
    return (litres / targetVol) * strength * effectiveness, strength * effectiveness
end

-- Resolve the same area as the actual herbicide route, including its
-- new-session refresh and previously covered area floor.
local function resolveHerbicideArea(self, field, fieldId)
    local area = field.fieldArea
    if field._farmlandAreaConfirmed and next(field.sessionCoverageCells or {}) then return area, false end
    local cropArea = self:_resolveCropAreaHa(fieldId)
    if cropArea then return math.max(cropArea, field.sessionCoverageHa or 0), true end
    if g_farmlandManager and (area or 0) <= 1.0 then
        local parcel = g_farmlandManager:getFarmlandById(fieldId)
        if parcel and (parcel.areaInHa or 0) > 0 then return parcel.areaInHa, false end
    end
    return area, false
end

-- Plan one field's pressure accounting for the entire measured receipt. The
-- legacy route consumes this same daily budget. A preview reserves no capacity.
function SoilFertilitySystem:previewHerbicidePressure(fieldId, litres, effectiveness)
    local manager, mission, server = g_SoilFertilityManager, g_currentMission, g_server
    local settings, fields, daily = self.settings, self.fieldData, self.herbicideDailyApplied
    if mission == nil or server == nil or type(manager) ~= "table" or manager.soilSystem ~= self
        or type(settings) ~= "table" or not settings.weedPressure or type(fields) ~= "table"
        or (daily ~= nil and type(daily) ~= "table")
        or type(fieldId) ~= "number" or fieldId < 1 or fieldId % 1 ~= 0
        or type(litres) ~= "number" or not (litres > 0 and litres < math.huge)
        or type(effectiveness) ~= "number" or not (effectiveness > 0 and effectiveness < math.huge) then return nil end
    local field = fields[fieldId]
    if type(field) ~= "table" then return nil end
    local before, oldArea, wasConfirmed = field.weedPressure, field.fieldArea, field._farmlandAreaConfirmed
    local coverage, coveredArea = field.sessionCoverageCells, field.sessionCoverageHa
    if type(before) ~= "number" or not (before >= 0 and before <= 100)
        or (coverage ~= nil and type(coverage) ~= "table") then return nil end
    local hadCoverage = coverage ~= nil and next(coverage) ~= nil
    local day = _soilGetCurrentDay()
    if type(day) ~= "number" or day < 1 or day % 1 ~= 0 then return nil end
    local entry = daily and daily[fieldId]
    local lastDay, lastApplied, applied = nil, nil, 0
    if entry ~= nil then
        if type(entry) ~= "table" then return nil end
        lastDay, lastApplied = entry.day, entry.applied
        if type(lastDay) ~= "number" or lastDay > day or lastDay < 1 or lastDay % 1 ~= 0
            or type(lastApplied) ~= "number" or not (lastApplied >= 0 and lastApplied < math.huge) then return nil end
        if lastDay == day then applied = lastApplied end
    end
    local land, fieldManager, readArea = g_farmlandManager, g_fieldManager, self._resolveCropAreaHa
    local cropMap = fieldManager and fieldManager.farmlandIdFieldMapping
    local parcels = land and land.farmlands
    if (cropMap ~= nil and type(cropMap) ~= "table")
        or (parcels ~= nil and type(parcels) ~= "table") then return nil end
    local crop, parcel = cropMap and cropMap[fieldId], parcels and parcels[fieldId]
    if (crop ~= nil and type(crop) ~= "table") or (parcel ~= nil and type(parcel) ~= "table") then return nil end
    local cropArea = crop and crop.areaHa
    local parcelArea = parcel and parcel.areaInHa
    local constants = SoilConstants
    local rates, weed = constants.SPRAYER_RATE, constants.WEED_PRESSURE
    local baseRates, herbicide = rates.BASE_RATES, rates.BASE_RATES.HERBICIDE
    local rate, strength = herbicide.value, weed.HERBICIDE_PRESSURE_REDUCTION
    local function current()
        return g_SoilFertilityManager == manager and manager.soilSystem == self
            and g_currentMission == mission and g_server == server and self.settings == settings and settings.weedPressure
            and self.fieldData == fields and fields[fieldId] == field and field.weedPressure == before
            and field.fieldArea == oldArea and field._farmlandAreaConfirmed == wasConfirmed
            and field.sessionCoverageHa == coveredArea and field.sessionCoverageCells == coverage
            and (coverage ~= nil and next(coverage) ~= nil) == hadCoverage
            and self.herbicideDailyApplied == daily and (daily and daily[fieldId]) == entry
            and (entry == nil or entry.day == lastDay and entry.applied == lastApplied)
            and g_farmlandManager == land and g_fieldManager == fieldManager and self._resolveCropAreaHa == readArea
            and (fieldManager and fieldManager.farmlandIdFieldMapping) == cropMap
            and (cropMap and cropMap[fieldId]) == crop and (crop and crop.areaHa) == cropArea
            and (land and land.farmlands) == parcels and (parcels and parcels[fieldId]) == parcel
            and (parcel and parcel.areaInHa) == parcelArea and _soilGetCurrentDay() == day
            and SoilConstants == constants and constants.SPRAYER_RATE == rates and rates.BASE_RATES == baseRates
            and baseRates.HERBICIDE == herbicide and herbicide.value == rate
            and constants.WEED_PRESSURE == weed and weed.HERBICIDE_PRESSURE_REDUCTION == strength
    end
    local ok, area, confirms = pcall(resolveHerbicideArea, self, field, fieldId)
    if not ok or (not confirms and wasConfirmed ~= true) or type(area) ~= "number"
        or not (area > 0 and area < math.huge) or not current() then return nil end
    local proposed, maxReduction = herbicideDose(area, litres, effectiveness)
    if proposed == nil or not (proposed >= 0 and proposed < math.huge)
        or not (maxReduction > 0 and maxReduction < math.huge) then return nil end
    local reduction = math.min(proposed, math.max(0, maxReduction - applied))
    -- A grouped caller also needs a direct witness for the area basis.
    -- Older alternate resolver results remain usable as stand-alone previews.
    local witnessedArea = oldArea
    if not (wasConfirmed and hadCoverage) then
        if confirms then
            witnessedArea = type(cropArea) == "number" and math.max(cropArea, coveredArea or 0)
        elseif (oldArea or 0) <= 1 and type(parcelArea) == "number" and parcelArea > 0 then
            witnessedArea = parcelArea
        elseif (oldArea or 0) <= 1 and land ~= nil then
            witnessedArea = nil
        end
    end
    return { day = day, fieldId = fieldId, litres = litres, area = area,
        before = before, after = math.max(0, before - reduction),
        beforeDaily = applied, nextDaily = applied + reduction, reduction = reduction },
        witnessedArea == area and current or nil
end

-- Preview the command's dose once per field. The caller retains this
-- verifier before any stock spend, and must recheck it after other
-- callbacks. Neither preparing nor checking the quote consumes the cap.
function SoilFertilitySystem:previewSpotHerbicidePressure(litresByField)
    if type(litresByField) ~= "table" then return nil end
    local weed = SoilConstants.WEED_PRESSURE
    local products = weed and weed.HERBICIDE_TYPES
    local effectiveness = type(products) == "table" and products.HERBICIDE
    if type(effectiveness) ~= "number" or not (effectiveness > 0 and effectiveness < math.huge) then return nil end
    local ids, assigned = {}, {}
    for id, litres in pairs(litresByField) do
        if type(id) ~= "number" or id < 1 or id % 1 ~= 0 or #ids >= 1024
            or type(litres) ~= "number" or not (litres > 0 and litres < math.huge) then return nil end
        ids[#ids + 1], assigned[id] = id, litres
    end
    if #ids == 0 then return nil end
    table.sort(ids)
    local quotes, checks = {}, {}
    local preview = SoilFertilitySystem.previewHerbicidePressure
    for _, id in ipairs(ids) do
        local quote, current = preview(self, id, assigned[id], effectiveness)
        if quote == nil or current == nil then return nil end
        quotes[#quotes + 1], checks[#checks + 1] = quote, current
    end
    local function current()
        if SoilFertilitySystem.previewHerbicidePressure ~= preview or SoilConstants.WEED_PRESSURE ~= weed
            or weed.HERBICIDE_TYPES ~= products or products.HERBICIDE ~= effectiveness then return false end
        for _, check in ipairs(checks) do
            if not check() then return false end
        end
        return true
    end
    if current() then return quotes, current end
end

-- The server receipt supplies measured allocations for its verified native
-- cells. Prepare each field once and compare every field before writing any.
-- Coverage and protection are finalized by the receipt after publication.
function SoilFertilitySystem:prepareSpotHerbicideLedger(litresByField)
    local quotes, current = self:previewSpotHerbicidePressure(litresByField)
    if quotes == nil then return nil end
    local bufferKey, rows, seen = 99991, {}, {}
    local daily = self.herbicideDailyApplied or {}
    for _, quote in ipairs(quotes) do
        local field = self.fieldData[quote.fieldId]
        -- The receipt's coverage session is pinned to this area. Refuse
        -- before spend until area refresh and coverage can commit together.
        if field.fieldArea ~= quote.area then return nil end
        local buffer = field.nutrientBuffer
        if buffer ~= nil and type(buffer) ~= "table" then return nil end
        local priorEntry = rawget(daily, quote.fieldId)
        if seen[field] or buffer ~= nil and seen[buffer] or priorEntry ~= nil and seen[priorEntry] then return nil end
        seen[field] = true
        if buffer ~= nil then seen[buffer] = true end
        if priorEntry ~= nil then seen[priorEntry] = true end
        local previous = buffer and rawget(buffer, bufferKey)
        local total = (previous or 0)
        if type(total) ~= "number" or not (total >= 0 and total < math.huge)
            or total + quote.litres == math.huge then return nil end
        rows[#rows + 1] = { quote = quote, field = field, buffer = buffer,
            previous = previous, nextBuffer = total + quote.litres }
    end
    local used = false
    local function fieldsCurrent()
        if not current() then return false end
        for _, row in ipairs(rows) do
            if row.field.nutrientBuffer ~= row.buffer
                or (row.buffer and rawget(row.buffer, bufferKey)) ~= row.previous then return false end
        end
        return true
    end
    local function ready() return not used and fieldsCurrent() end
    local function publish(physicalAuthority)
        if used or type(physicalAuthority) ~= "function" then return false end
        used = true
        local ok, authorized = pcall(physicalAuthority)
        if not ok or authorized ~= true or not fieldsCurrent() then return false end
        rawset(self, "herbicideDailyApplied", daily)
        for _, row in ipairs(rows) do
            local q, field = row.quote, row.field
            local entry = rawget(daily, q.fieldId)
            if entry == nil or rawget(entry, "day") ~= q.day then
                rawset(daily, q.fieldId, { day = q.day, applied = q.nextDaily })
            else
                rawset(entry, "applied", q.nextDaily)
            end
            rawset(field, "weedPressure", q.after)
            local buffer = row.buffer or {}
            rawset(buffer, bufferKey, row.nextBuffer)
            rawset(field, "nutrientBuffer", buffer)
        end
        return true
    end
    if ready() then
        local forecast = {}
        for i, quote in ipairs(quotes) do
            forecast[i] = {}
            for key, value in pairs(quote) do forecast[i][key] = value end
        end
        return ready, publish, forecast
    end
end

--- Tell the organic certification an input was applied to a field (breach check).
--- A nil name is not reported (isApprovedInput reads nil as approved).
---@param fieldId number
---@param fillName string|nil upper-case fill type name or catalog id
function SoilFertilitySystem:_reportOrganicInput(fieldId, fillName)
    if fillName and g_SoilFertilityManager and g_SoilFertilityManager.organic then
        g_SoilFertilityManager.organic:onInputApplied(fieldId, fillName)
    end
end

--- Direct-path buffering for non-profile products (Herbicide/Insecticide/Fungicide)
-- NOTE: the formula (liters/targetVol)×REDUCTION depends on targetRate (from
-- Constants, a real-world L/ha figure ~1.5) matching the actual vanilla sprayer
-- LPS (~93.5 L/ha for liquid).  It does NOT - hence the daily cap below.
---@param fillName string|nil the pass's own fill type name (e.g. "HERBICIDE"), from the sprayer hook
function SoilFertilitySystem:onHerbicideAppliedDirect(fieldId, effectiveness, liters, fillName)
    -- Organic certification: a synthetic herbicide is a breach even with weed pressure off.
    self:_reportOrganicInput(fieldId, fillName)
    if not self.settings.weedPressure then return end
    local field = self:getOrCreateField(fieldId, true)
    if not field then return end

    -- Confirm field area from farmland on first herbicide application (mirrors applyFertilizer).
    -- Also re-check at the start of every new session so field-size changes (issue #507/#726) take effect.
    local _isNewSession = not next(field.sessionCoverageCells or {})
    if not field._farmlandAreaConfirmed or _isNewSession then
        -- Prefer the arable crop-polygon area over the parcel (#719); mirrors applyFertilizer.
        local cropArea = self:_resolveCropAreaHa(fieldId)
        if cropArea then
            -- Sanity floor (#726): mirrors applyFertilizer. Never let a re-confirm drop the
            -- field area below the hectares already covered this session (a bogus small resolve
            -- would collapse the denominator and pin Pass% at 100%). No-op in the healthy path.
            local resolvedArea = math.max(cropArea, field.sessionCoverageHa or 0)
            if resolvedArea ~= field.fieldArea then
                field.fieldArea = resolvedArea
                field.compactionTotalCells = nil
            end
            field._farmlandAreaConfirmed = true
        elseif g_farmlandManager and (field.fieldArea or 0) <= 1.0 then
            local farmlandObj = g_farmlandManager:getFarmlandById(fieldId)
            if farmlandObj and (farmlandObj.areaInHa or 0) > 0 then
                field.fieldArea = farmlandObj.areaInHa
            end
        end
    end

    local areaInHa = field.fieldArea or 1.0
    if areaInHa <= 0 then areaInHa = 1.0 end
    local targetRate = SoilConstants.SPRAYER_RATE.BASE_RATES.HERBICIDE.value
    local targetVol = areaInHa * targetRate
    if targetVol <= 0 then return end

    local effective = effectiveness or 1.0
    local maxReduction = (SoilConstants.WEED_PRESSURE.HERBICIDE_PRESSURE_REDUCTION or 30) * effective
    local proposed = (liters / targetVol) * (SoilConstants.WEED_PRESSURE.HERBICIDE_PRESSURE_REDUCTION or 30) * effective

    if not self.herbicideDailyApplied then self.herbicideDailyApplied = {} end
    local reduction = _soilApplyCappedReduction(self.herbicideDailyApplied, fieldId, proposed, maxReduction)

    if reduction > 0 then
        local before = field.weedPressure or 0
        field.weedPressure = math.max(0, before - reduction)

        -- Update per-cell weed pressure so the PDA cell-report shows changes immediately.
        -- onInsecticideAppliedIncremental does this for pest pressure; herbicide was missing it.
        local x, z = self._lastSprayX, self._lastSprayZ
        if x and z then
            local zone = SoilConstants.ZONE
            local cellKey = tostring(math.floor(x / zone.CELL_SIZE) * 10000 + math.floor(z / zone.CELL_SIZE))
            if not field.zoneData then field.zoneData = {} end
            if not field.zoneData[cellKey] then
                field.zoneData[cellKey] = {
                    N = field.nitrogen, P = field.phosphorus, K = field.potassium,
                    pH = field.pH, OM = field.organicMatter,
                    weedPressure = field.weedPressure, pestPressure = field.pestPressure,
                    diseasePressure = field.diseasePressure, compaction = field.compaction
                }
            end
            field.zoneData[cellKey].weedPressure = math.max(0,
                (field.zoneData[cellKey].weedPressure or field.weedPressure or 0) - reduction)
        end
    end

    if not field.nutrientBuffer then field.nutrientBuffer = {} end
    field.nutrientBuffer[99991] = (field.nutrientBuffer[99991] or 0) + liters
    self:trackSprayerCoverage(fieldId, liters, "HERBICIDE", false)

    -- #1030: the grant runs on every tick, whatever the day's cap left for `reduction`.
    -- One send per tick: the updated weed pressure (#257) and a newly granted window.
    local granted = self:_grantCropProtection(fieldId, field, "herbicide")
    if reduction > 0 or granted then
        self:_broadcastProtectionUpdate(fieldId, field)
    end
end

---@param fillName string|nil the pass's own fill type name (e.g. "PESTICIDE"), from the sprayer hook
function SoilFertilitySystem:onInsecticideAppliedDirect(fieldId, effectiveness, liters, fillName)
    -- Organic certification: an insecticide is a synthetic input.
    self:_reportOrganicInput(fieldId, fillName)
    if not self.settings.pestPressure then return end
    local field = self:getOrCreateField(fieldId, true)
    if not field then return end

    -- Confirm field area on first application (mirrors onHerbicideAppliedDirect / applyFertilizer)
    local _isNewSession = not next(field.sessionCoverageCells or {})
    if not field._farmlandAreaConfirmed or _isNewSession then
        local cropArea = self:_resolveCropAreaHa(fieldId)
        if cropArea then
            -- Sanity floor (#726): mirrors applyFertilizer / onHerbicideAppliedDirect. A re-confirm
            -- must never drop the field area below the hectares already covered this session, or a
            -- bogus small resolve would collapse the denominator and pin Pass% at 100%. No-op healthy.
            local resolvedArea = math.max(cropArea, field.sessionCoverageHa or 0)
            if resolvedArea ~= field.fieldArea then
                field.fieldArea = resolvedArea
                field.compactionTotalCells = nil
            end
            field._farmlandAreaConfirmed = true
        elseif g_farmlandManager and (field.fieldArea or 0) <= 1.0 then
            local farmlandObj = g_farmlandManager:getFarmlandById(fieldId)
            if farmlandObj and (farmlandObj.areaInHa or 0) > 0 then
                field.fieldArea = farmlandObj.areaInHa
            end
        end
    end

    local areaInHa = field.fieldArea or 1.0
    if areaInHa <= 0 then areaInHa = 1.0 end
    local targetRate = SoilConstants.SPRAYER_RATE.BASE_RATES.INSECTICIDE.value
    local targetVol = areaInHa * targetRate
    if targetVol <= 0 then return end

    local effective = effectiveness or 1.0
    local baseRed = SoilConstants.PEST_PRESSURE.INSECTICIDE_PRESSURE_REDUCTION or 25
    local maxReduction = baseRed * effective
    local proposed = (liters / targetVol) * baseRed * effective

    if not self.insecticideDailyApplied then self.insecticideDailyApplied = {} end
    local reduction = _soilApplyCappedReduction(self.insecticideDailyApplied, fieldId, proposed, maxReduction)

    if reduction > 0 then
        self:onInsecticideAppliedIncremental(fieldId, reduction)
    end

    if not field.nutrientBuffer then field.nutrientBuffer = {} end
    field.nutrientBuffer[99992] = (field.nutrientBuffer[99992] or 0) + liters
    -- MAINTENANCE row 168, the insecticide twin of the fungicide work-trail fix (8463752d):
    -- tag coverage with the REAL fill name, not the literal "INSECTICIDE". The sprayer hook
    -- already tracked this pass under fillType.name. The only name that reaches this route is
    -- PESTICIDE, the compatibility slot for a mod that registers a fill type by that name (no
    -- base-game, PF or known mod does; SF's own INSECTICIDE is a fertilizer profile and takes
    -- applyFertilizer). Tagging "INSECTICIDE" here made
    -- sessionLastProduct flip every tick, tripping the product-change reset (#442) that wipes
    -- the session's coverage, so such a field never built past one pass's litres.
    -- updateFractions=false: name-only, so this does not double-count the area already tracked.
    self:trackSprayerCoverage(fieldId, liters, fillName or "INSECTICIDE", false)

    -- #1030: the grant runs on every tick, whatever the day's cap left for `reduction`.
    if self:_grantCropProtection(fieldId, field, "insecticide") then
        self:_broadcastProtectionUpdate(fieldId, field)
    end
end

function SoilFertilitySystem:onFungicideAppliedDirect(fieldId, effectiveness, liters, chemId)
    -- Organic certification (OM-209): a synthetic fungicide on a transitioning or
    -- certified field is a breach (full reset to conventional); the approved organic
    -- pair (SULFUR / COPPER_HYDROXIDE, in ORGANIC.APPROVED_INPUTS) passes clean. This is
    -- the fungicide analogue of the onFertilizerApplied breach check. chemId is the
    -- upper-case fill type name, exactly what onInputApplied expects. It runs before the
    -- disease-sim guard below so organic rules hold even when disease pressure is off, and
    -- on the same server-authoritative apply path as the fertilizer breach.
    if g_SoilFertilityManager and g_SoilFertilityManager.organic and chemId then
        g_SoilFertilityManager.organic:onInputApplied(fieldId, chemId)
    end

    if not self.settings.diseasePressure then return end
    local field = self:getOrCreateField(fieldId, true)
    if not field then return end
    if not self:_diseaseHostAllowsTreatment(field) then return end   -- #1210: no crop

    -- Physical named fungicide (6-chemical kit): scale this generic pass by the chemical's
    -- control rate against the field's active disease (the catalog's per-disease matrix) and
    -- record which chemical was used, so a sprayed AZOXYSTROBIN behaves like its catalog entry.
    -- Generic FUNGICIDE never reaches here (it routes through the fertilizer path), so chemId
    -- is always one of the six; the guard keeps it safe regardless.
    local rateName = "FUNGICIDE"
    -- CD-12: is this a tank mix? NIL MEANS BEHAVE EXACTLY AS BEFORE -- every branch below
    -- collapses to the single-chemical path when it is.
    local blendPartners = SoilBlends.getPartners(chemId)
    -- #1261: set when the catalog gives this product (or every partner of this blend) base
    -- control 0 against the field's disease: such a pass grants no protection window.
    local catalogControlZero = false

    if blendPartners then
        -- The blend carries its own calibrated rate (the mean of its partners'), so the
        -- meter denominator below is the blend's pass and not generic FUNGICIDE's.
        rateName = chemId
        field.lastFungicide = chemId
        -- CONTROL: the MAX over partners, and it stays a SEPARATE STEP from the resistance
        -- factor further down -- do not fuse them. SoilDiseaseSystem.effectiveness keys on
        -- the disease's CATEGORY and returns 0 for a nil disease, and activeDisease is nil
        -- below onset, which is exactly when a careful farmer sprays. So this only applies
        -- when a disease is actually present.
        if field.activeDisease and SoilDiseaseSystem and SoilDiseaseSystem.effectiveness then
            local best = 0
            for _, partner in ipairs(blendPartners) do
                local control = SoilDiseaseSystem.effectiveness(partner, field.activeDisease) or 0
                if control > best then best = control end
            end
            -- CD-10 ruled control factor: against a HYBRID, a blend spanning two FRESH modes
            -- earns full control while one fresh mode earns half. Without it, max-over-partners
            -- composed with the hybrid's flat 0.25 category default means a two-chemical mix
            -- answers a hybrid no better than one jug. No-op on ordinary diseases.
            best = best * HybridStrains.freshModeFactor(field, field.activeDisease, blendPartners)
            catalogControlZero = best <= 0
            effectiveness = (effectiveness or 1.0) * best
        end
    elseif chemId and SoilConstants.FUNGICIDE_CATALOG[chemId] then
        rateName = chemId
        field.lastFungicide = chemId
        if field.activeDisease and SoilDiseaseSystem and SoilDiseaseSystem.effectiveness then
            local control = SoilDiseaseSystem.effectiveness(chemId, field.activeDisease) or 1.0
            -- CD-10: one jug spans one mode, so against a two-mode hybrid it earns half
            -- control at best. This is the asymmetry that makes mixing worth doing.
            control = control * HybridStrains.freshModeFactor(field, field.activeDisease, { chemId })
            catalogControlZero = control <= 0
            effectiveness = (effectiveness or 1.0) * control
        end
    end

    -- Confirm field area on first application (mirrors onInsecticideAppliedDirect / applyFertilizer)
    local _isNewSession = not next(field.sessionCoverageCells or {})
    if not field._farmlandAreaConfirmed or _isNewSession then
        local cropArea = self:_resolveCropAreaHa(fieldId)
        if cropArea then
            -- Sanity floor (#726): mirrors the other direct spray paths. A re-confirm must never
            -- drop the field area below the hectares already covered this session, or a bogus small
            -- resolve would collapse the denominator and pin Pass% at 100%. No-op in the healthy path.
            local resolvedArea = math.max(cropArea, field.sessionCoverageHa or 0)
            if resolvedArea ~= field.fieldArea then
                field.fieldArea = resolvedArea
                field.compactionTotalCells = nil
            end
            field._farmlandAreaConfirmed = true
        elseif g_farmlandManager and (field.fieldArea or 0) <= 1.0 then
            local farmlandObj = g_farmlandManager:getFarmlandById(fieldId)
            if farmlandObj and (farmlandObj.areaInHa or 0) > 0 then
                field.fieldArea = farmlandObj.areaInHa
            end
        end
    end

    local areaInHa = field.fieldArea or 1.0
    if areaInHa <= 0 then areaInHa = 1.0 end
    local targetRate = (SoilConstants.SPRAYER_RATE.BASE_RATES[rateName] or SoilConstants.SPRAYER_RATE.BASE_RATES.FUNGICIDE).value
    local targetVol = areaInHa * targetRate
    if targetVol <= 0 then return end

    -- CD-9: Per-MOA resistance build and effectiveness reduction.
    --
    -- METERED PER PASS, NOT PER CALL (F66). This runs off an appended function on
    -- Sprayer.onEndWorkAreaProcessing and is reached once per boom section per frame --
    -- the hook's own comment measures that at "1000+ times per spray pass". A bare
    -- increment therefore saturated a mode inside the first second of the first pass, and
    -- since the penalty below is (1 - score/maxRes), a fungicide the player had just
    -- bought dropped to zero effect partway through the pass he was spraying.
    --
    -- BUILD_PER_APPLICATION is a per-FULL-RATE-PASS figure (Constants.lua:1744), so it is
    -- scaled by this call's share of a full-rate pass, exactly as every other consequence
    -- in this function scales by liters / targetVol. One boom section contributes its own
    -- slice and the slices across a whole pass sum to one application. Capped at 1.0 so a
    -- single oversized call can never count as more than one pass. This restores the
    -- dose_factor term the ratified CD-9 design specified.
    --
    -- It sits BELOW the field-area confirm deliberately: targetVol is the meter's
    -- denominator, and before that confirm fieldArea can still be the 1.0 ha default,
    -- which would collapse the denominator and re-create the saturation this fixes.
    -- CD-12: the partners this pass builds on. A single chemical is the one-element case and
    -- collapses to exactly the arithmetic that shipped before blends existed.
    local resistParts = blendPartners or { chemId }
    local partnerCount = #resistParts

    local isOrganicField = field.organic ~= nil
        and (field.organic.state == SoilConstants.ORGANIC.STATE_TRANSITION
             or field.organic.state == SoilConstants.ORGANIC.STATE_CERTIFIED)
    local doseFactor = math.min(1.0, (liters or 0) / targetVol)
    local bestFactor = nil

    do
        for _, partner in ipairs(resistParts) do
            local mode = self.getModeForFillType(partner)
            if mode then
                local isNatural = self.isNaturalFungicide(partner)
                local maxRes = isNatural and SoilConstants.RESISTANCE.MAX_NATURAL or SoilConstants.RESISTANCE.MAX_SYNTHETIC
                -- THE ORGANIC GUARD IS EVALUATED PER PARTNER, never on the blend name:
                -- isNaturalFungicide("BLEND_COPPER_HYDROXIDE_SULFUR") is false, which would
                -- otherwise stop the all-organic blend building any resistance on an organic
                -- field -- a free pass that the two chemicals alone do not get.
                if not (isOrganicField and not isNatural) then
                    -- F68: the durability dial, and it belongs HERE on the build term. Putting it
                    -- on the ceiling does nothing -- the ceiling multiplies the build, divides
                    -- the penalty and scales the bands, so it cancels in all three. Multisite
                    -- naturals build a quarter as fast, which is the only place that difference
                    -- can actually land.
                    local buildRate = isNatural and SoilConstants.RESISTANCE.BUILD_RATE_NATURAL
                                      or SoilConstants.RESISTANCE.BUILD_RATE_SYNTHETIC
                    -- Split across partners: two modes each carry half the selection pressure,
                    -- which IS the mechanism this system exists for. The divisor is the partner
                    -- count, so a future three-partner blend inherits the rule with no new
                    -- constant. Still metered per pass (F66) -- doseFactor is this call's share
                    -- of a full-rate pass.
                    field.resistance[mode] = math.min(maxRes, (field.resistance[mode] or 0)
                        + SoilConstants.RESISTANCE.BUILD_PER_APPLICATION * maxRes * buildRate * doseFactor / partnerCount)
                end
                -- THE RESCUE, and it stays a SEPARATE STEP from the catalog control above: the
                -- MAX over partners of each mode's remaining potency. When one mode is burned
                -- out it contributes nothing and the other partner carries the pass.
                local factor = 1 - ((field.resistance[mode] or 0) / maxRes)
                if bestFactor == nil or factor > bestFactor then bestFactor = factor end
            end
        end

        if bestFactor ~= nil and bestFactor < 1 then
            effectiveness = (effectiveness or 1.0) * bestFactor
        end
    end

    local effective = effectiveness or 1.0
    local baseRed = SoilConstants.DISEASE_PRESSURE.FUNGICIDE_PRESSURE_REDUCTION or 20
    local maxReduction = baseRed * effective
    local proposed = (liters / targetVol) * baseRed * effective

    if not self.fungicideDailyApplied then self.fungicideDailyApplied = {} end
    local reduction = _soilApplyCappedReduction(self.fungicideDailyApplied, fieldId, proposed, maxReduction)

    if reduction > 0 then
        self:onFungicideAppliedIncremental(fieldId, reduction)
    end

    if not field.nutrientBuffer then field.nutrientBuffer = {} end
    field.nutrientBuffer[99993] = (field.nutrientBuffer[99993] or 0) + liters
    -- Work Trail fix: tag coverage with the REAL chemical name (chemId), not the literal
    -- "FUNGICIDE". The sprayer hook already tracked this pass under fillType.name
    -- (e.g. "SULFUR"/"PROPICONAZOLE") via trackSprayerCoverage. Tagging "FUNGICIDE" here made
    -- sessionLastProduct flip every tick, tripping the product-change reset (#442) that wipes
    -- sessionCoverageCells + sprayTrailPts, so the work-trail overlay vanished the instant it drew.
    -- Only the named physical fungicides hit this (generic FUNGICIDE's fill name IS "FUNGICIDE").
    -- updateFractions=false: name-only, so this does not double-count the area already tracked.
    self:trackSprayerCoverage(fieldId, liters, chemId or "FUNGICIDE", false)

    -- #1030: the grant runs on every tick, whatever the day's cap left for `reduction`.
    -- #1261: not for a pass at catalog control 0 (a cheap product must not freeze a disease it
    -- cannot touch). An existing window from another product is left as it is.
    if not catalogControlZero and self:_grantCropProtection(fieldId, field, "fungicide") then
        self:_broadcastProtectionUpdate(fieldId, field)
    end
end

--- Apply over-application burn penalty to a field.
--- Called by HookManager every tick (and once per boom section) while fertilizer
--- is applied at rate > BURN_RISK_THRESHOLD.
---
--- The burn is *metered by how long you over-apply*, not fired per tick: each tick
--- docks a slice of pH/N proportional to the elapsed over-spray time, capped per
--- pass at the BURN_*_CERTAIN/RISK magnitudes. A brief overlap costs a small slice;
--- BURN_FULL_DAMAGE_MS of continuous over-spray reaches the full magnitude. Sibling
--- boom sections in the same tick contribute dt == 0, so a wide boom never
--- multiplies the penalty. A spray gap longer than BURN_PASS_GAP_MS (boom lifted,
--- headland turn) starts a fresh pass.
---
--- Approach #1 from issue #649: the dock still lands on the whole-field pH/N scalar
--- (soil is tracked per field, not per zone, and yield is field-average by design),
--- but metering by duration makes the *magnitude* proportional to the over-applied
--- area for a given boom, so a small/brief overlap no longer craters the field.
--- Is there a burnable (established, uncut) crop under the sprayer?
--- Same verdict the lime/organic amendment burn uses (isAmendmentBurnRisk). Cached per
--- game tick because applyBurnEffect runs once per boom section. True when the ground
--- cannot be read, so a failed lookup never silently removes the upstream burn.
---@param field table
---@return boolean
function SoilFertilitySystem:_burnCropEstablishedAtSpray(field)
    local now = (g_currentMission and g_currentMission.time) or 0
    if field._burnCropCheckTime == now then return field._burnCropCheckResult end

    local result = true
    local spx, spz = self._lastSprayX, self._lastSprayZ
    if spx and spz and FieldState and FruitType then
        local ok, fs = pcall(function()
            local s = FieldState.new()
            s:update(spx, spz)
            return s
        end)
        if ok and fs then
            if fs.fruitTypeIndex ~= nil and fs.fruitTypeIndex ~= FruitType.UNKNOWN then
                result = self:isAmendmentBurnRisk(fs.fruitTypeIndex, fs.growthState)
            else
                result = false
            end
        end
    end
    field._burnCropCheckTime   = now
    field._burnCropCheckResult = result
    return result
end

---@param fieldId number
---@param rateMultiplier number The actual rate multiplier used (e.g. 1.5)
---@param fillTypeName string|nil product name, scales the N drain by the product's N content
function SoilFertilitySystem:applyBurnEffect(fieldId, rateMultiplier, fillTypeName)
    local field = self.fieldData[fieldId]
    if not field then return end

    -- A rate burn needs a leaf canopy to scorch. On bare, cut or
    -- seedling-stage ground a heavy P/K/N pass is just a build application, so it
    -- neither burns nor opens a burn pass. Unknown crop state keeps upstream behaviour.
    if not self:_burnCropEstablishedAtSpray(field) then
        field._lastBurnTickTime = nil
        return
    end

    local burnCfg = SoilConstants.SPRAYER_RATE
    local limits  = SoilConstants.NUTRIENT_LIMITS
    local now     = (g_currentMission and g_currentMission.time) or 0
    local gapMs   = burnCfg.BURN_PASS_GAP_MS or 1500
    local fullMs  = burnCfg.BURN_FULL_DAMAGE_MS or 8000

    -- ── Pass continuity & elapsed-time slice ─────────────────────────────────
    -- dt is the over-spray time since the previous tick. Sibling sections in the
    -- same tick see dt == 0 (the first one already advanced _lastBurnTickTime).
    local dt
    if field._lastBurnTickTime and (now - field._lastBurnTickTime) <= gapMs then
        dt = now - field._lastBurnTickTime
    else
        -- New pass: reset the per-pass accumulators, caps and one-shot flags.
        dt = 0
        field._burnPassPh       = 0
        field._burnPassN        = 0
        field._burnPassNotified = nil
    end
    field._lastBurnTickTime = now
    if dt <= 0 then return end   -- first tick of a pass, or a sibling section this tick

    -- ── Full-pass magnitude for the current rate (the per-pass cap) ───────────
    local fullPh, fullN
    if rateMultiplier >= burnCfg.BURN_GUARANTEED_THRESHOLD then
        fullPh, fullN = burnCfg.BURN_PH_DROP_CERTAIN, burnCfg.BURN_N_DRAIN_CERTAIN
    else
        -- Risk band: magnitude scales linearly with how far past the risk threshold.
        local excess = (rateMultiplier - burnCfg.BURN_RISK_THRESHOLD) /
                       (burnCfg.BURN_GUARANTEED_THRESHOLD - burnCfg.BURN_RISK_THRESHOLD)
        excess = math.max(0.0, math.min(1.0, excess))
        fullPh, fullN = burnCfg.BURN_PH_DROP_RISK * excess, burnCfg.BURN_N_DRAIN_RISK * excess
    end

    -- ── This tick's slice, clamped to the remaining per-pass budget ───────────
    -- N drain scales with the product's N content (potash/MAP ~ 0,
    -- urea/UAN/AN/anhydrous = full). pH drop is left as upstream.
    local prof = fillTypeName and SoilConstants.FERTILIZER_PROFILES[fillTypeName]
    if prof then
        -- burnN: a diluted liquid form keeps its dry form's burn (#1205)
        fullN = fullN * math.min(1.0, (prof.burnN or prof.N or 0) / (burnCfg.BURN_N_SCALE_REF or 100))
    end

    local frac   = math.min(1.0, dt / fullMs)
    local phDrop = math.min(fullPh * frac, math.max(0.0, fullPh - (field._burnPassPh or 0)))
    local nDrain = math.min(fullN  * frac, math.max(0.0, fullN  - (field._burnPassN  or 0)))
    if phDrop <= 0 and nDrain <= 0 then return end

    if type(self._phApplyField) == "function" then
        self:_phApplyField(fieldId, PositionalPH.OP_DELTA, -phDrop, nil, nil, 'burn')
    else
        field.pH = math.max(limits.PH_MIN, field.pH - phDrop)
    end
    field.nitrogen    = math.max(limits.MIN, field.nitrogen - nDrain)
    field._burnPassPh = (field._burnPassPh or 0) + phDrop
    field._burnPassN  = (field._burnPassN  or 0) + nDrain

    local daysPerMonth = (g_currentMission and g_currentMission.environment and g_currentMission.environment.daysPerPeriod) or 1
    field.burnDaysLeft = 3 * daysPerMonth   -- show burn warning in HUD (Issue #349 scaling)

    self:log("Burn slice field %d: pH -%.3f, N -%.2f (pass pH -%.2f, rate=%.0f%%)",
        fieldId, phDrop, nDrain, field._burnPassPh, rateMultiplier * 100)

    -- One notification per pass (the per-tick slices would otherwise spam it).
    if self.settings.showNotifications and not field._burnPassNotified then
        field._burnPassNotified = true
        self:showNotification(
            g_i18n:getText("sf_notify_burn_title"),
            string.format(g_i18n:getText("sf_notify_burn_body"), fieldId, field.pH)
        )
    end

    -- Broadcast in multiplayer, throttled to ~once per gap window so the per-tick
    -- slices don't flood the network. Clients converge via the next sync anyway.
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent and (not field._lastBurnBroadcast or (now - field._lastBurnBroadcast) >= gapMs) then
            field._lastBurnBroadcast = now
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
        end
    end
end

--- Heat scorch (CD-14): the correct dose on the wrong day. Spraying a
--- heat-sensitive product (SULFUR, COPPER_HYDROXIDE) when the air is hot
--- damages the SOIL under a standing established crop: pH down, nitrogen
--- drained - exactly the currency this mod trades in. The crop is not killed
--- and the chemical still works; the farmer who checks the forecast pays
--- nothing. Composes the rate burn's band-and-accumulator engine (on a
--- temperature scale) with the amendment burn's crop gate; invents no new
--- machinery class. Server-only by inheritance (it lives under the hook's
--- isServer gate), actor-blind (no getIsAIActive anywhere - an AI pass
--- scorches like a player's), and nil-honest (nil temperature or an absent
--- HEAT_SENSITIVITY entry means NO scorch and NO state change).
--- Called UNCONDITIONALLY from both spray closures, BESIDE the burn branch,
--- never inside the FERTILIZER_PROFILES N/P/K guard (SULFUR and COPPER_HYDROXIDE
--- take the fungicide branch and never reach the guarded lines). The sensitivity
--- probe here is the whole cost of that unconditional call.
---@param fieldId number
---@param fillTypeName string
function SoilFertilitySystem:applyScorchEffect(fieldId, fillTypeName)
    local field = self.fieldData[fieldId]
    if not field then return end

    -- Absent sensitivity entry: the unconditional closure call costs one probe.
    local s = SoilConstants.HEAT_SENSITIVITY[fillTypeName]
    if s == nil then return end

    -- Nil-honest: no WeatherGuard read means no scorch, no state change.
    local tempC = readSprayTemperature()
    if tempC == nil then return end

    local scorchCfg = SoilConstants.SPRAYER_RATE
    local limits    = SoilConstants.NUTRIENT_LIMITS
    local now       = (g_currentMission and g_currentMission.time) or 0
    local gapMs     = scorchCfg.BURN_PASS_GAP_MS or 1500
    local fullMs    = scorchCfg.BURN_FULL_DAMAGE_MS or 8000

    -- Risk band on the temperature scale: below riskT nothing, at/above certainT
    -- the full band caps every application, between them magnitude scales
    -- linearly with the excess (the rate burn's exact clamp shape).
    local riskT    = (scorchCfg.HEAT_RISK_BASE or 30) - (s.shift or 0)
    local certainT = riskT + (scorchCfg.HEAT_BAND_WIDTH or 6)
    if tempC < riskT then return end

    local fullPh, fullN
    if tempC >= certainT then
        fullPh = scorchCfg.SCORCH_PH_DROP_CERTAIN or 0.30
        fullN  = scorchCfg.SCORCH_N_DRAIN_CERTAIN or 12.0
    else
        local excess = (tempC - riskT) / (certainT - riskT)
        excess = math.max(0.0, math.min(1.0, excess))
        fullPh = (scorchCfg.SCORCH_PH_DROP_RISK or 0.15) * excess
        fullN  = (scorchCfg.SCORCH_N_DRAIN_RISK or 5.0) * excess
    end
    if fullPh <= 0 and fullN <= 0 then return end

    -- Crop gate (the #532 pattern, shared shape with applyFertilizer): resolve
    -- the crop the way applyFertilizer does - _lastSprayX/_lastSprayZ plus a
    -- live FieldState query - and require an established standing crop. Bare
    -- ground and seedlings cannot scorch.
    local hasCrop = false
    local cropFruitIndex, cropGrowthState = nil, nil
    local spx, spz = self._lastSprayX, self._lastSprayZ
    if spx and spz and g_farmlandManager then
        local farmlandTmp = g_farmlandManager:getFarmlandAtWorldPosition(spx, spz)
        local fsField = farmlandTmp and g_fieldManager and
                        g_fieldManager.farmlandIdFieldMapping and
                        g_fieldManager.farmlandIdFieldMapping[farmlandTmp.id]
        if fsField and fsField.posX and fsField.posZ then
            local ok, fs = pcall(function()
                local s2 = FieldState.new()
                -- Sample at the boom point (#842), not the field's stored reference
                -- point, so a part-harvested field reads the crop actually under the
                -- applicator (see the matching gate in applyFertilizer).
                s2:update(spx, spz)
                return s2
            end)
            if ok and fs and fs.fruitTypeIndex ~= nil and fs.fruitTypeIndex ~= FruitType.UNKNOWN then
                hasCrop          = true
                cropFruitIndex   = fs.fruitTypeIndex
                cropGrowthState  = fs.growthState
            end
        end
    end
    if not hasCrop or not self:isAmendmentBurnRisk(cropFruitIndex, cropGrowthState) then
        return
    end

    -- ── Scorch's OWN accumulator (mirrored on the rate burn) ──────────────────
    -- Pass continuity on the burn's gap/full clock, but with scorch's own fields
    -- so a pass tripping both scorch and the rate burn pays each cap once, and
    -- resetting one never resets the other.
    local dt
    if field._scorchTickTime and (now - field._scorchTickTime) <= gapMs then
        dt = now - field._scorchTickTime
    else
        -- New pass: reset the per-pass accumulators.
        dt = 0
        field._scorchPassPh = 0
        field._scorchPassN  = 0
    end
    field._scorchTickTime = now
    if dt <= 0 then return end   -- first tick of a pass, or a sibling section this tick

    -- ── Full-pass magnitude for the current band (the per-pass cap) ───────────
    local frac   = math.min(1.0, dt / fullMs)
    local phDrop = math.min(fullPh * frac, math.max(0.0, fullPh - (field._scorchPassPh or 0)))
    local nDrain = math.min(fullN  * frac, math.max(0.0, fullN  - (field._scorchPassN  or 0)))
    if phDrop <= 0 and nDrain <= 0 then return end

    if type(self._phApplyField) == "function" then
        self:_phApplyField(fieldId, PositionalPH.OP_DELTA, -phDrop, nil, nil, 'scorch')
    else
        field.pH = math.max(limits.PH_MIN, field.pH - phDrop)
    end
    field.nitrogen    = math.max(limits.MIN, field.nitrogen - nDrain)
    field._scorchPassPh = (field._scorchPassPh or 0) + phDrop
    field._scorchPassN  = (field._scorchPassN  or 0) + nDrain

    self:log("Scorch slice field %d: pH -%.3f, N -%.2f (%.1f C)",
        fieldId, phDrop, nDrain, tempC)

    -- Broadcast on the existing field event, throttled by scorch's OWN timestamp
    -- (never share _lastBurnBroadcast, so scorch and the rate burn each throttle
    -- independently).
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo and
       g_currentMission.missionDynamicInfo.isMultiplayer then
        if SoilFieldUpdateEvent and (not field._scorchBroadcast or (now - field._scorchBroadcast) >= gapMs) then
            field._scorchBroadcast = now
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
        end
    end
end

-- Crop rotation projection (shared by getFieldInfo + projectRotation)

--- Pure crop-rotation status for a (mostRecent, previous) crop pair: the history rule,
--- shared by getFieldInfo (current status) and projectRotation (hypothetical next crop).
--- Both then apply the soybean, pea and bean credit on top of it.
--- Returns "Bonus" / "OK" / "Fatigue", or nil when the pair is incomplete.
---@param crop1Name string|nil most-recent crop (raw FS25 fruit-type name)
---@param crop2Name string|nil the crop before it
---@return string|nil
function SoilFertilitySystem:_rotationStatusFor(crop1Name, crop2Name)
    local cr = SoilConstants.CROP_ROTATION
    if not cr or not crop1Name or not crop2Name then return nil end
    local crop1 = string.lower(crop1Name)
    local crop2 = string.lower(crop2Name)
    local pf    = SoilConstants.PERENNIAL_FORAGE_NAMES or {}
    if pf[crop1] then
        -- Multi-cut perennial forage standing across cuts is normal management, not
        -- monoculture fatigue (#694). Only a bonus when rotated INTO from a non-legume,
        -- non-forage crop.
        if cr.LEGUMES[crop1] and not cr.LEGUMES[crop2] and not pf[crop2] then
            return "Bonus"
        end
        return "OK"
    elseif cr.LEGUMES[crop1] and not cr.LEGUMES[crop2] then
        return "Bonus"
    elseif crop1 == crop2 then
        return "Fatigue"
    end
    return "OK"
end

--- Read-only rotation foresight: "if the player plants candidateCropName next on this
--- field, what rotation status and effects result?" A pure projection that writes no
--- soil state. It runs SoilFertilizer's OWN rotation logic with the candidate as the
--- hypothetical most-recent crop and the field's current crop as the previous, and the
--- disease direction from the inoculum records (#1210), so the preview matches the
--- outcome the player gets. A soybean, pea or bean candidate earns the spring credit
--- whatever it follows, so it projects "Bonus" unless it is Fatigue. A field with no
--- crop yet has no projection.
---@param fieldId number
---@param candidateCropName string raw/lowercase FS25 fruit-type name of the crop to preview
---@return table|nil { candidate, follows, status, fatigue, fatigueMultiplier, nitrogen, disease } or nil
function SoilFertilitySystem:projectRotation(fieldId, candidateCropName)
    if not fieldId or fieldId <= 0 then return nil end
    if not candidateCropName or candidateCropName == "" then return nil end

    local info = self:getFieldInfo(fieldId)
    if not info then return nil end

    -- The candidate follows whatever crop is in the ground now (getFieldInfo resolves the
    -- live crop, falling back to lastCrop). After the player harvests that crop and plants
    -- the candidate, the candidate becomes lastCrop and the current crop becomes lastCrop2,
    -- so the projected status is _rotationStatusFor(candidate, currentCrop).
    local currentCrop = info.lastCrop
    if not currentCrop or currentCrop == "" then
        -- Nothing to follow yet: projection is undefined until the field has grown a crop.
        return { candidate = candidateCropName, follows = nil, status = nil }
    end

    local status = self:_rotationStatusFor(candidateCropName, currentCrop)
    local cr = SoilConstants.CROP_ROTATION

    -- The credit needs crop rotation on, the same rule as getFieldInfo.
    local rotationOn = not (self.settings and not self.settings.cropRotation)
    if status == "OK" and cr and rotationOn
       and self:_isCreditLegume(string.lower(candidateCropName)) then
        status = "Bonus"
    end
    -- #1210 rule 9: "up" when an inoculum record that infects the candidate waits on the
    -- field, counting a record projected from the crop in the ground; else "neutral".
    local disease = self:_diseaseProjectRotation(fieldId, candidateCropName, currentCrop)

    return {
        candidate         = candidateCropName,
        follows           = currentCrop,
        status            = status,                              -- "Bonus" / "OK" / "Fatigue" / nil
        fatigue           = (status == "Fatigue"),               -- nutrients deplete faster (x FATIGUE_MULTIPLIER)
        fatigueMultiplier = (cr and cr.FATIGUE_MULTIPLIER) or 1.0,
        nitrogen          = (status == "Bonus") and "up" or "neutral", -- legume spring N bonus
        disease           = disease,
    }
end

--- Blessed crop-family lookup (#739). Public wrapper over SoilConstants.CROP_FAMILY
--- so the rotation planner (and any other reader) resolves families through a stable
--- contract instead of poking the internal table. Case-insensitive; returns the
--- family string ("grain"/"pulse"/"oilseed"/"forage"/"root"/"other") or nil for an
--- unknown crop.
---@param cropName string|nil Fruit name (any case)
---@return string|nil family
function SoilFertilitySystem:getCropFamily(cropName)
    if not cropName or cropName == "" then return nil end
    return SoilConstants.CROP_FAMILY[cropName:lower()]
end

--- Blessed rotation-planner candidate pool (#739). Returns the same curated pool
--- the field-detail dialog's Rotation Foresight uses, so the planner surface can
--- never disagree with it. Shape: { LEGUME = {..names..}, NEUTRAL = {..names..} }
--- (lowercase fruit names). The caller adds the same-crop "Fatigue" row itself.
---@return table pool
function SoilFertilitySystem:getRotationCandidatePool()
    return SoilConstants.ROTATION_CANDIDATE_POOL
end

--- The live crop at one world point, or nil when that point carries no fruit.
---
--- Fix 123 still applies: Field:getFieldState() does NOT exist in FS25. FieldState is a
--- standalone class that must be instantiated and then populated by :update(worldX, worldZ)
--- with a point inside the field. A point off the field, or on a headland or gateway,
--- reads FruitType.UNKNOWN, which is reported as nil so the caller can fall back.
function SoilFertilitySystem:_readFieldStateAt(wx, wz)
    if wx == nil or wz == nil then return nil end
    if FieldState == nil then return nil end
    local ok, fieldState = pcall(function()
        local fs = FieldState.new()
        fs:update(wx, wz)
        return fs
    end)
    if ok and fieldState ~= nil and fieldState.fruitTypeIndex ~= FruitType.UNKNOWN then
        return fieldState
    end
    return nil
end

--- The live crop under a world point, but only when that point really is on this field.
--- fieldId IS farmland.id (see the #99 note in getFieldInfo), so the farmland under the point
--- compares directly. At a boundary the point would otherwise report the neighbour's crop.
--- nil when the position is missing, off this farmland, or carries no fruit.
function SoilFertilitySystem:_fieldStateUnder(fieldId, x, z)
    if x == nil or z == nil or g_farmlandManager == nil
        or type(g_farmlandManager.getFarmlandIdAtWorldPosition) ~= "function" then
        return nil
    end
    local okId, hereId = pcall(g_farmlandManager.getFarmlandIdAtWorldPosition,
        g_farmlandManager, x, z)
    if not (okId and hereId == fieldId) then return nil end
    return self:_readFieldStateAt(x, z)
end

--- Would liming or manuring on the ground at (x, z) scorch the crop standing there?
--- getFieldInfo reports ONE answer for the whole field, read at the polygon centroid. On a
--- part-harvested field the centroid can still carry the standing crop while the player
--- stands on fresh stubble, so the warning showed over stubble (guide-shoot report). This
--- answers for the point itself. Returns nil when the point cannot speak for this field
--- (no position, another farmland, no fruit under it), so the caller keeps the field-level
--- answer instead of treating "unknown" as "safe".
---@param fieldId number
---@param x number|nil
---@param z number|nil
---@return boolean|nil
function SoilFertilitySystem:getAmendBurnRiskAt(fieldId, x, z)
    local fieldState = self:_fieldStateUnder(fieldId, x, z)
    if fieldState == nil then return nil end
    return self:isAmendmentBurnRisk(fieldState.fruitTypeIndex, fieldState.growthState)
end

--- The live crop at a field's centre: (fruitTypeIndex, growthState, fruitName), or
--- nil when no engine field matches or no fruit stands there. The read getFieldInfo
--- and isNitrogenExemptNow share for the field-wide nitrogen rule (#1192).
--- #99 fix: field.id / field.fieldId are nil in FS25; our fieldId is farmland.id.
--- g_fieldManager:getFieldById() searches by field.id which is always nil, so it
--- returns the wrong field or nil depending on list position.
--- Correct approach: iterate g_fieldManager.fields and match farmland.id.
---@param fieldId number
---@return number|nil fruitTypeIndex, number|nil growthState, string|nil fruitName
function SoilFertilitySystem:_readLiveCrop(fieldId)
    if not (g_fieldManager and g_fieldManager.fields) then return nil end
    local fsField = nil
    for _, f in ipairs(g_fieldManager.fields) do
        if f and f.farmland and f.farmland.id == fieldId then
            fsField = f
            break
        end
    end
    if not fsField then return nil end
    -- Fix #123: Field:getFieldState() does NOT exist in FS25.
    -- FieldState is a standalone class; it must be instantiated and then
    -- populated by calling :update(worldX, worldZ) with a point inside the field.
    -- fsField.posX / posZ are the polygon centroid, set by Field:load() via
    -- MathUtil.getPolygonLabel(). They are always valid after field initialization.
    local centerX = fsField.posX
    local centerZ = fsField.posZ
    if not (centerX and centerZ) then return nil end
    local ok, fieldState = pcall(function()
        local fs = FieldState.new()
        fs:update(centerX, centerZ)
        return fs
    end)
    if not (ok and fieldState and fieldState.fruitTypeIndex ~= FruitType.UNKNOWN) then return nil end
    local fruitDesc = g_fruitTypeManager and
        g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    local name = (fruitDesc and fruitDesc.name) or nil
    return fieldState.fruitTypeIndex, fieldState.growthState, name
end

--- [#1196] The crop that stands on a field, for the words that predict the yield cut:
--- the live fruit at the field centre while its growth state is above 0 and it is not
--- cut and not withered (the AUTO rule, TargetFootprint's `living`). With no live fruit
--- there, the just-sown crop (sownCrop, cleared at harvest). A cut or withered fruit
--- (stubble) is no crop, unless a new crop was drilled into it (see below): lastCrop is
--- never used, so potato stubble does not ask for potato K.
---@param fieldId number
---@param field table|nil  The field record (for sownCrop)
---@param live table|nil  { idx, state, name }: a _readLiveCrop the caller already made
---@return string|nil cropName
function SoilFertilitySystem:_standingCropName(fieldId, field, live)
    local idx, state, name
    if live ~= nil then idx, state, name = live.idx, live.state, live.name
    else idx, state, name = self:_readLiveCrop(fieldId) end
    if idx ~= nil then
        local desc = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(idx)
        if desc == nil or type(state) ~= "number" or state <= 0 then
            -- no living fruit there: as with no fruit at all, a just-sown crop stands
            local sown0 = field and field.sownCrop
            if type(sown0) == "string" and sown0 ~= "" then return sown0 end
            return nil
        end
        local cut = type(desc.getIsCut) == "function" and desc:getIsCut(state)
        local withered = type(desc.getIsWithered) == "function" and desc:getIsWithered(state)
        if not cut and not withered then return name end
        -- Stubble or a withered crop at the centre. A harvest clears sownCrop (#661), so
        -- a sownCrop over stubble is a new sowing that has not reached the centre yet, of
        -- any crop. Over a withered crop it is a new sowing only if it names another crop
        -- (the dead crop keeps its own sownCrop).
        local sown = field and field.sownCrop
        if type(sown) == "string" and sown ~= ""
            and (cut or string.lower(sown) ~= string.lower(name or "")) then
            return sown
        end
        return nil
    end
    local sown = field and field.sownCrop
    if type(sown) == "string" and sown ~= "" then return sown end
    return nil
end

--- [#1196] The levels below which a nutrient is advised, for every word and screen
--- that predicts the yield cut (status, needsFertilization, urgency, treatment rows).
--- A standing arable crop: its yieldThresholds, the point where its yield loss starts.
--- No crop: P and K against the default row's lower edge (what the #1185 pre-plant
--- build aims at) and N nil. Grass and other NON_CROP_NAMES: all nil. A nil level
--- means the reader keeps its own fixed rule for that nutrient.
---@param fieldId number
---@param field table|nil
---@param live table|nil  { idx, state, name }, as for _standingCropName
---@return table levels { N, P, K: number|nil; crop: string|nil; targets: the row the levels
---        come from (the crop's, or default with no crop), for sizing advice; nil for grass }
function SoilFertilitySystem:nutrientNeedLevels(fieldId, field, live)
    local crop = self:_standingCropName(fieldId, field, live)
    if crop ~= nil then
        if SoilConstants.YIELD_SENSITIVITY.NON_CROP_NAMES[string.lower(crop)] then
            return { crop = crop }
        end
        local th = SoilFertilitySystem.yieldThresholds(crop)
        return { N = th.N, P = th.P, K = th.K, crop = crop, targets = SoilFertilitySystem.cropTargetRow(crop) }
    end
    -- #1197: no crop stands and the player planned one: P and K judge that crop's row. N keeps
    -- the general level (part 2 of the item opens planned N). `planned` names the crop.
    local planKey = self:_plannedCropKey(fieldId)
    if planKey ~= nil then
        local th = SoilFertilitySystem.yieldThresholds(planKey)
        local row = SoilFertilitySystem.cropTargetRow(planKey)
        local def = SoilConstants.CROP_NUTRIENT_TARGETS.default
        return { P = th.P, K = th.K, planned = planKey,
                 targets = { N = def.N, P = row.P, K = row.K } }
    end
    local th = SoilFertilitySystem.yieldThresholds("default")
    return { P = th.P, K = th.K, targets = SoilConstants.CROP_NUTRIENT_TARGETS.default }
end

--- [#1197] The plan in force for a farmland: its crop key, or nil. On every peer; a plan of a
--- farm that no longer owns the land reads as none (PlannedCrop.read).
---@param fieldId number
---@return string|nil
function SoilFertilitySystem:_plannedCropKey(fieldId)
    if PlannedCrop == nil or type(self.fieldData) ~= "table" or fieldId == nil then return nil end
    return (PlannedCrop.read(self.fieldData[fieldId], fieldId))
end

--- [#1197] A copy of the plan in force for a farmland: { crop = <table key>, farmId = n }, or
--- nil. The one public read (FarmTablet and other mods read through it).
---@param fieldId number
---@return table|nil
function SoilFertilitySystem:getFieldPlan(fieldId)
    local key = self:_plannedCropKey(fieldId)
    if key == nil then return nil end
    return { crop = key, farmId = self.fieldData[fieldId].plannedByFarmId }
end

--- [#1192] Is N not needed for this live crop: soybean or pea standing (NExempt.isStanding).
--- Always a boolean.
---@param fruitTypeIndex number|nil
---@param growthState number|nil
---@return boolean
function SoilFertilitySystem:_nitrogenExemptFor(fruitTypeIndex, growthState)
    if NExempt == nil or fruitTypeIndex == nil then return false end
    local desc = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    return NExempt.isStanding(desc, growthState) == true
end

--- [#1192] getFieldInfo().nitrogenExempt without the rest of getFieldInfo: true while
--- soybean or pea stands at the field centre. For per-frame readers (the urgency layer).
---@param fieldId number
---@return boolean
function SoilFertilitySystem:isNitrogenExemptNow(fieldId)
    local fruitTypeIndex, growthState = self:_readLiveCrop(fieldId)
    return self:_nitrogenExemptFor(fruitTypeIndex, growthState)
end

--- Get field info for display (HUD, console, etc)
---@param fieldId number The field ID to query
---@param x number|nil Optional world X coordinate for local cell lookup
---@param z number|nil Optional world Z coordinate for local cell lookup
---@return table|nil Field info with nutrient values and status, or nil if not found
function SoilFertilitySystem:getFieldInfo(fieldId, x, z)
    if not fieldId or fieldId <= 0 then return nil end

    local field = self:getOrCreateField(fieldId, true)
    if not field then
        self:warning("Field %d not found in getFieldInfo", fieldId)
        return nil
    end

    -- Use local cell data if position is provided and cell exists
    local n  = field.nitrogen   or SoilConstants.FIELD_DEFAULTS.nitrogen
    local p  = field.phosphorus or SoilConstants.FIELD_DEFAULTS.phosphorus
    local k  = field.potassium  or SoilConstants.FIELD_DEFAULTS.potassium
    local ph = field.pH         or SoilConstants.FIELD_DEFAULTS.pH
    local om = field.organicMatter or SoilConstants.FIELD_DEFAULTS.organicMatter

    -- [SF-79] pH read contract. The map/report is the authority; pH is numeric only
    -- for LOCAL / FIELD_REPORT / APPROXIMATE. Stale or unavailable returns nil, with
    -- pHLastKnown carrying the frozen scalar separately. No unknown-to-7.0.
    local phStatus      = PositionalPH and PositionalPH.READ_FIELD or 'FIELD_REPORT'
    local phGrain       = nil
    local phRevision    = self._phMapRevision or 0
    local phLastKnown   = field.pH
    local phResolved    = false

    local fromZoneCell = false
    local posPest = nil
    local posDisease = nil
    local posCompaction = nil
    if x and z and self:vmAvailable() then
        -- REFINED: per-pixel reads from the runtime value maps (~2 m/px)
        local vm = self.valueMaps
        local vn  = vm:readValueAtWorld("nitrogen",      x, z)
        local vp  = vm:readValueAtWorld("phosphorus",    x, z)
        local vk  = vm:readValueAtWorld("potassium",     x, z)
        local vph = vm:readValueAtWorld("pH",            x, z)
        local vom = vm:readValueAtWorld("organicMatter", x, z)
        -- [SF-19 item 4] Tooltip parity: pest, disease and compaction are spatial
        -- on the display maps, so a positional read returns the per-cell truth the
        -- map paints instead of the field scalar. Disease honours the discovery
        -- gate below; here we only capture the raw positional value.
        local vpest = vm:readValueAtWorld("pestPressure",    x, z)
        local vdis  = vm:readValueAtWorld("diseasePressure", x, z)
        local vcomp = vm:readValueAtWorld("compaction",      x, z)
        if vn or vp or vk or vph or vom or vpest or vdis or vcomp then
            n  = vn  or n
            p  = vp  or p
            k  = vk  or k
            -- [SF-79] a positional pH read is LOCAL; a missing pixel leaves the
            -- positional request UNAVAILABLE below (RSF-F219): the field report
            -- only supplies pHLastKnown, never the current slot or a default.
            if type(vph) == 'number' then
                ph = vph
                phStatus = PositionalPH and PositionalPH.READ_LOCAL or 'LOCAL'
                if type(self._phGrainMetres) == 'function' then phGrain = self:_phGrainMetres() end
                phResolved = true
            end
            om = vom or om
            posPest = vpest
            posDisease = vdis
            posCompaction = vcomp
            fromZoneCell = true
        end
    elseif x and z and field.zoneData then
        local zone = SoilConstants.ZONE
        local cellKey = tostring(math.floor(x / zone.CELL_SIZE) * 10000 + math.floor(z / zone.CELL_SIZE))
        local cell = field.zoneData[cellKey]
        if cell and (cell.N or 0) > 0 then
            n  = cell.N  or n
            p  = cell.P  or p
            k  = cell.K  or k
            if type(cell.pH) == 'number' then
                ph = cell.pH
                phStatus = PositionalPH and PositionalPH.READ_APPROXIMATE or 'APPROXIMATE'
                phResolved = true
            end
            om = cell.OM or om
            fromZoneCell = true
        end
    end

    local thresholds = SoilConstants.STATUS_THRESHOLDS
    local fertThresholds = SoilConstants.FERTILIZATION_THRESHOLDS

    local function nutrientStatus(value, nutrient, ct, level, exempt)
        local t = thresholds[nutrient]
        if not t then return "Unknown" end
        -- [#1192] N on a field where soybean or pea stands is not a need: "Good",
        -- so every reader of the status word follows with no new value to parse.
        if exempt then return "Good" end
        -- [#1196] With a need level (nutrientNeedLevels): Good only at or above it, so a
        -- nutrient that costs the standing crop yield is never shown Good. The Poor limit
        -- is never above the level.
        if level ~= nil then
            if value < math.min(t.poor, level) then return "Poor" end
            if value < level then return "Fair" end
            return "Good"
        end
        if value < t.poor then return "Poor" end
        -- When a crop is growing, treat its opt target as the Good threshold if lower
        -- than the global threshold - so reaching the crop's blue tick always shows Good.
        local goodAt = t.fair
        if ct then
            local nutKey = nutrient == "nitrogen" and "N"
                        or nutrient == "phosphorus" and "P"
                        or "K"
            local entry = ct[nutKey]
            if entry and entry.opt and entry.opt < goodAt then goodAt = entry.opt end
        end
        if value < goodAt then return "Fair"
        else return "Good" end
    end

    local currentDay = (g_currentMission and g_currentMission.environment and g_currentMission.environment.currentDay) or 0

    -- Resolve current crop name: prefer the live growing fruit (what's actually in
    -- the ground right now) over lastCrop, which is only set on harvest and will be
    -- stale as soon as the next crop is sown (the read is _readLiveCrop).
    -- liveFruitTypeIndex: set when a live crop is detected; used to match the harvest freeze.
    -- liveGrowthState: growth state of the live crop, for the amendment-burn-risk check (#684).
    local liveFruitTypeIndex, liveGrowthState, cropName = self:_readLiveCrop(fieldId)
    -- The fruit at the centre is cut or withered: AUTO reads it as no crop (#1227).
    -- Stubble AUTO builds on: a supported arable crop, cut or withered. A cut
    -- perennial or unsupported crop is not buildable there, so it keeps its row.
    local onStubble = false
    if liveFruitTypeIndex ~= nil then
        local fruitDesc = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(liveFruitTypeIndex)
        onStubble = fruitDesc ~= nil and TargetFootprint ~= nil and TargetFootprint.isLivingCrop ~= nil
            and self.targetApplication ~= nil
            and self.targetApplication:cropKeyForDesc(fruitDesc) ~= nil
            and not TargetFootprint.isLivingCrop(fruitDesc, liveGrowthState)
    end
    -- Fall back to the just-seeded crop, then lastCrop, when no live fruit is detected.
    -- sownCrop bridges the window between drilling and the centroid actually carrying the
    -- crop, so a half-finished seeding pass shows the NEW crop instead of the previous one (#661).
    if not cropName or cropName == "" then
        cropName = field.sownCrop or field.lastCrop
    end

    -- [#1192] Is N not needed on this field now: soybean or pea standing at the field
    -- centre, the same live read as cropName above. sownCrop and lastCrop carry no
    -- growth state, so they never make a field exempt.
    local nitrogenExempt = self:_nitrogenExemptFor(liveFruitTypeIndex, liveGrowthState)

    -- Compute crop rotation status for external consumers (e.g. FarmTablet).
    -- Starts from the shared _rotationStatusFor helper (the history rule), which
    -- projectRotation() (the pre-plant foresight read) also uses.
    local rotationStatus = self:_rotationStatusFor(field.lastCrop, field.lastCrop2)
    -- Soybean, pea and beans: "Bonus" means the spring credit is owed or paying now, the
    -- same rule as the daily credit, whatever is grown before or after. Fatigue stays.
    -- Without a credit, a forage legume keeps the history status and a soybean, pea or bean
    -- history "Bonus" becomes "OK". legumeCreditHa is synced, so a client reads the same.
    if self.settings.cropRotation and rotationStatus ~= "Fatigue" then
        local lc = field.lastCrop and string.lower(field.lastCrop) or nil
        local forage = self:_isForageLegume(lc)
        if self:_legumeCreditOwed(field) or (not forage and (field.rotationBonusDaysLeft or 0) > 0) then
            rotationStatus = "Bonus"
        elseif not forage and rotationStatus == "Bonus" then
            rotationStatus = "OK"
        end
    end

    -- Resolve per-crop nutrient targets (nil when no crop planted). [#1196] Through the
    -- yield rule's own row lookup, so PEA and GREENBEAN show the peas and beans rows.
    local cropTargets = nil
    if cropName and cropName ~= "" and SoilConstants.CROP_NUTRIENT_TARGETS then
        cropTargets = SoilFertilitySystem.cropTargetRow(cropName)
    end
    -- On stubble show the window AUTO builds to (the default P and K row), not the harvested
    -- crop's row. AUTO reads cut or withered ground as no crop (TargetFootprint.isLivingCrop,
    -- called by the witness) and builds to SF73_BARE_BUILD.targets (TargetApplication.lua:660) (#1227).
    if onStubble and SoilConstants.SF73_BARE_BUILD then
        cropTargets = SoilConstants.SF73_BARE_BUILD.targets
    end

    -- [#1196] The levels the words below judge against: the standing crop's yield
    -- thresholds, or the bare-ground levels (nutrientNeedLevels). Same live read as above.
    local needLevels = self:nutrientNeedLevels(fieldId, field,
        { idx = liveFruitTypeIndex, state = liveGrowthState, name = liveFruitTypeIndex and cropName or nil })
    -- A crop drilled into stubble stands before it reaches the centre: name it everywhere
    -- (targets, forecast, lastCrop), not the stubble under it.
    if needLevels.crop ~= nil and string.lower(needLevels.crop) ~= string.lower(cropName or "") then
        cropName = needLevels.crop
        cropTargets = needLevels.targets or SoilFertilitySystem.cropTargetRow(cropName)
    end
    -- [#1197] No crop stands and a crop is planned: the monitor, the map and the treatment rows
    -- show the planned P and K targets, and name that crop.
    local plannedCrop = self:_plannedCropKey(fieldId)
    local plannedActive = false
    if plannedCrop ~= nil and needLevels.crop == nil and needLevels.planned ~= nil then
        cropTargets = needLevels.targets
        plannedActive = true
    end
    -- The status words use crop targets only while a crop stands: on stubble cropTargets is
    -- the bare-ground build row (#1227), which the words must not use (the HUD shows it).
    local wordTargets = needLevels.crop and cropTargets or nil

    -- Grass/forage crops return weedFactor=0 from FS25's density map regardless
    -- of actual weed state, producing a false 100% reading. Zero out weedPressure
    -- immediately in the info table so all displays are correct without waiting
    -- for the next daily update to rewrite the stored value.
    local nonCrops = SoilConstants.YIELD_SENSITIVITY and
        SoilConstants.YIELD_SENSITIVITY.NON_CROP_NAMES or {}
    local cropLowerInfo = cropName and string.lower(cropName) or ""
    local isNonCropField = nonCrops[cropLowerInfo]

    -- Yield efficiency forecast - MUST equal the grain the combine actually receives,
    -- which means OUR modifier AND any upstream reduction another ecosystem mod applies
    -- to the same grain (currently SeasonalCropStress; folded in below as SCS-002).
    -- The applied reduction (computeYieldModifier) is driven by FIELD-AVERAGE nutrients
    -- and frozen for the duration of a harvest pass, so this forecast does the same:
    --   * during an active harvest of this crop -> return the frozen applied value, so
    --     the % does NOT slide downward as the combine depletes nutrients mid-field
    --     (the "field was 100%, now it's 90%" report)
    --   * otherwise -> call the shared helper with field-average N/P/K (NOT the local
    --     zone-cell n/p/k used for the nutrient readouts above)
    -- Gated on the same conditions as the hopper hook (enabled + nutrientCycles) so the
    -- monitor reads "--" exactly when the game applies no reduction at all.
    -- nil when no managed crop is present (bare, grass, forage).
    local yieldEfficiency = nil
    if self.settings.enabled and self.settings.nutrientCycles
       and not isNonCropField and cropName and cropName ~= "" then
        local mod
        if field.frozenYieldModifier and liveFruitTypeIndex
           and field.frozenYieldFruitType == liveFruitTypeIndex then
            mod = field.frozenYieldModifier
        else
            local avgN = field.nitrogen   or SoilConstants.FIELD_DEFAULTS.nitrogen
            local avgP = field.phosphorus or SoilConstants.FIELD_DEFAULTS.phosphorus
            local avgK = field.potassium  or SoilConstants.FIELD_DEFAULTS.potassium
            mod = self:_yieldModifierFromNutrients(field, cropName, avgN, avgP, avgK, nil)
        end
        -- #1206: with a capture in force the harvest applies the limited value (0.70 to
        -- 1.15), so the forecast shows that value. The same call limits the cutter's
        -- field-average fallback. Without a capture both stay the plain field average.
        local zy = g_SoilFertilityManager and g_SoilFertilityManager.zoneYield
        if zy ~= nil and liveFruitTypeIndex ~= nil and type(zy.limitedScalar) == "function" then
            mod = zy:limitedScalar(fieldId, liveFruitTypeIndex, mod)
        end
        -- SCS-002: fold in SeasonalCropStress's own upstream drought cut so the number
        -- the player reads is the COMBINED reduction, not just our share of it. Applies
        -- to the frozen branch too - SCS's cut runs live during the pass regardless of
        -- our freeze. Exactly 1.0 (byte-identical to before) when SCS is absent.
        mod = mod * self:_scsYieldKeepFactor(fieldId)
        yieldEfficiency = math.floor(mod * 100 + 0.5)
    end

    -- FieldSentry (#651) status, surfaced so any readout (field detail dialog, HUD,
    -- map overlay) can show that a slept field's soil is frozen by intent, not broken.
    -- isFieldSimDisabled is allocation-free, so this stays cheap for per-frame callers.
    local fsDisabled, fsReason, fsReasonKey, fsMeadow = false, "active", nil, false
    if FieldSentry_API then
        local d, r, meadow = FieldSentry_API.isFieldSimDisabled(fieldId)
        fsDisabled = d
        fsReason   = FieldSentry_Core.reasonName(r)
        fsMeadow   = meadow == true   -- meadow fields still simulate; surfaced for the monitor (#697)
        if FieldSentry_Core.reasonL10nKey then fsReasonKey = FieldSentry_Core.reasonL10nKey(r) end
    end

    if not phResolved then
        if x ~= nil and z ~= nil then
            -- [RSF-F219] A positional request that resolved neither a LOCAL pixel
            -- nor an APPROXIMATE zone cell is UNAVAILABLE at that spot: nil pH,
            -- nil grain, no report or default substituted into the current slot.
            -- The miss is assigned outside the report-helper guard so a build
            -- without _ensurePHReport still returns no seed. A CURRENT report
            -- refreshes pHLastKnown only; _phRefreshScalar owns the field scalar.
            ph = nil
            phStatus = PositionalPH and PositionalPH.READ_UNAVAILABLE or 'UNAVAILABLE'
            phGrain = nil
            if type(self._ensurePHReport) == "function" then
                local rep = self:_ensurePHReport(fieldId)
                if rep ~= nil and PositionalPH ~= nil
                    and rep.status == PositionalPH.REPORT_CURRENT
                    and type(rep.value) == 'number' then
                    phLastKnown = rep.value
                end
            end
        elseif type(self._ensurePHReport) == "function" then
            -- [SF-79] Resolve the field-level pH from the derived report when the
            -- request was not a positional sample. A field with no current report
            -- is UNAVAILABLE: pH is nil, pHLastKnown carries the scalar, and no
            -- default is substituted.
            local rep = self:_ensurePHReport(fieldId)
            if rep ~= nil and rep.status == PositionalPH.REPORT_CURRENT and type(rep.value) == 'number' then
                ph = rep.value
                phStatus = PositionalPH.READ_FIELD
                phResolved = true
            else
                ph = nil
                phStatus = PositionalPH.READ_UNAVAILABLE
            end
        end
    end

    -- [SF-79] needsFertilization uses the same pH sample as its request. A known
    -- other deficiency stays true; otherwise unknown pH yields an unknown result.
    -- [#1196] Below a need level (nutrientNeedLevels) the nutrient is needed; a nil
    -- level keeps the fixed FERTILIZATION_THRESHOLDS value.
    local knownOtherNeed = (not nitrogenExempt and field.nitrogen < (needLevels.N or fertThresholds.nitrogen))
        or field.phosphorus < (needLevels.P or fertThresholds.phosphorus)
        or field.potassium < (needLevels.K or fertThresholds.potassium)
    local needsFert, needsFertKnown
    if ph ~= nil then
        needsFert = knownOtherNeed or (ph < fertThresholds.pH)
        needsFertKnown = true
    else
        needsFert = knownOtherNeed
        needsFertKnown = knownOtherNeed
    end

    return {
        fieldId = fieldId,
        fieldArea = field.fieldArea or 1.0,
        simDisabled          = fsDisabled,
        simDisabledReason    = fsReason,
        simDisabledReasonKey = fsReasonKey,
        isMeadow             = fsMeadow,
        -- [#1196] `exact`: the unrounded value, for comparisons with a need level (a
        -- level is not a whole number: wheat P 39.21, and AUTO fills to 39.61).
        nitrogen = { value = math.floor(n), exact = n, status = nutrientStatus(n, "nitrogen", wordTargets, needLevels.N, nitrogenExempt) },
        -- [#1192] true while soybean or pea stands at the field centre (growth state 2 to
        -- the last harvest-ready state): N is not a need, and the status, FERT flag and
        -- urgency above already say so. Always a boolean.
        nitrogenExempt = nitrogenExempt,
        phosphorus = { value = math.floor(p), exact = p, status = nutrientStatus(p, "phosphorus", wordTargets, needLevels.P) },
        potassium = { value = math.floor(k), exact = k, status = nutrientStatus(k, "potassium", wordTargets, needLevels.K) },
        cropTargets = cropTargets,
        -- [#1196] { N, P, K, crop }: the levels below which each nutrient is advised
        -- (nutrientNeedLevels). A nil level: the reader keeps its own fixed rule.
        needLevels = needLevels,
        organicMatter = om,
        pH = ph,
        pHStatus = phStatus,
        pHGrainMetres = phGrain,
        pHRevision = phRevision,
        pHLastKnown = phLastKnown,
        lastCrop = cropName,
        plannedCrop = plannedCrop,        -- #1197: the plan in force (nil = none), whatever stands
        plannedActive = plannedActive,    -- #1197: true while the plan sets the targets (no crop stands)
        lastCrop2 = field.lastCrop2,
        lastCrop3 = field.lastCrop3,  -- #739: third-back crop, already stored+synced, now published for the rotation planner
        rotationStatus = rotationStatus,
        rotationBonusDaysLeft = field.rotationBonusDaysLeft or 0,  -- #739: remaining legume-bonus days, for the planner's timeline
        daysSinceHarvest = field.lastHarvest > 0 and (currentDay - field.lastHarvest) or 0,
        fertilizerApplied = field.fertilizerApplied or 0,
        yieldEfficiency = yieldEfficiency,
        weedPressure = isNonCropField and 0 or (field.weedPressure or 0),
        herbicideActive = (field.herbicideDaysLeft or 0) > 0,
        pestPressure = posPest or (field.pestPressure or 0),
        insecticideActive = (field.insecticideDaysLeft or 0) > 0,
        diseasePressure = posDisease or (field.diseasePressure or 0),
        fungicideActive = (field.fungicideDaysLeft or 0) > 0,
        activeDisease = field.activeDisease,  -- DISEASE_DEFS id of the named infection, or nil
        diseaseDiscovered = field.diseaseDiscovered or false,  -- discovery gate: false = named infection not yet scouted (HUD shows "?")
        -- #1210: the largest effective inoculum record (points), its pathogen ("" when not
        -- scouted on the crop that left it) and its class ("R" residue, "S" soil, "").
        diseaseCarry = field.diseaseCarry or 0,
        diseaseCarryId = field.diseaseCarryId or "",
        diseaseCarryClass = field.diseaseCarryClass or "",
        -- Scouting-gated display value: nil = unscouted (UI shows "Unscouted"); a
        -- number once scouted. Disease-off shows the value (nothing to hide). The
        -- RAW diseasePressure above stays ungated for the NPC roll and scouting.
        -- The positional disease read, when present, is gated the same way so the
        -- tooltip never leaks an unscouted patch that the map hides.
        shownDiseasePressure = (field.diseaseDiscovered or not (self.settings and self.settings.diseasePressure))
            and (posDisease or (field.diseasePressure or 0)) or nil,
        lastFungicide = field.lastFungicide,
        burnDaysLeft = field.burnDaysLeft or 0,
        amendBurnPenalty = field.amendBurnPenalty or 0,  -- pending lime/OM-on-crop burn (0-1); explains a low yield
        -- RSF-F905: whether that number is authoritative. The owner test is the same
        -- one the sync bridge uses (pureClient = g_server == nil). The owner (server, including
        -- single player) always knows, so a never-limed or freshly-cleared field is a
        -- KNOWN zero. A client knows only once a payload delivered the pair; until
        -- then the surfaces must not assert "no burn" off a zero they never received.
        amendBurnKnown = (g_server ~= nil) or (field.amendBurnKnown == true),
        amendBurnRisk = self:isAmendmentBurnRisk(liveFruitTypeIndex, liveGrowthState),  -- (#684) true → liming/manuring NOW would scorch the crop
        -- [SF50-C1] Growth state of the live crop, additive for the harvester panel's
        -- yield estimate. nil when no live fruit is detected (bare/cut field), which the
        -- consumer must read as honest absence, never as a substituted state. Already
        -- computed above for amendBurnRisk; this only stops throwing it away.
        growthState = liveGrowthState,
        nutrientBuffer          = field.nutrientBuffer or {},
        coverageFraction        = field.coverageFraction or 0,
        sessionCoverageFraction = field.sessionCoverageFraction or 0,
        sessionLastProduct      = field.sessionLastProduct,
        -- #1063: true when the pass coverage above was worked out from litres rather than
        -- counted from boom cells, the test the pass-coverage notice uses for "estimated".
        -- The owner flag is server state, so this reads true on a client too, and before the
        -- first boom cell is counted, after a reload and after a product switch. Read it only
        -- together with a session coverage above 0 (the HUD's Pass line and the sprayer panel's
        -- cells both do). The batch and single-field sync events carry the session coverage and
        -- the owner flag, so a client reads the same pair as the server. One gap is
        -- known: on a sectioned rig the first metres of a pass are counted by the 2 m overlap
        -- cells before the first 10 m cell sets the owner, so in those first metres the flag reads
        -- true with a small coverage above 0 and the labels say estimated (owed, MAINTENANCE
        -- row of 2026-11-20).
        sessionCoverageEstimated = not field._geometricCoverageOwner,
        compaction = posCompaction or (field.compaction or 0),
        fromZoneCell = fromZoneCell,
        needsFertilization = needsFert,
        needsFertilizationKnown = needsFertKnown
    }
end

--- Calculate the urgency score (0-100) for a field
---@param fieldId number
---@return number
function SoilFertilitySystem:getFieldUrgency(fieldId)
    local info = self:getFieldInfo(fieldId)
    if not info then return 0 end

    local urgency = 0
    local thresh = SoilConstants.YIELD_SENSITIVITY and SoilConstants.YIELD_SENSITIVITY.OPTIMAL_THRESHOLD or 70
    -- [#1196] Each deficit against the field's need level (nutrientNeedLevels), else 50.
    -- [#1192] No N deficit while soybean or pea stands; the average stays over 7 terms.
    local lv = info.needLevels or {}
    local function def(v, level) level = level or thresh; return math.max(0, level - v) / level end

    local nDef = info.nitrogenExempt and 0 or def(info.nitrogen.exact or info.nitrogen.value, lv.N)
    local pDef = def(info.phosphorus.exact or info.phosphorus.value, lv.P)
    local kDef = def(info.potassium.exact or info.potassium.value, lv.K)

    local phOpt = 6.5  -- optimal pH target (mid-point of neutral band 6.5-7.0)
    local phMin = SoilConstants.NUTRIENT_LIMITS and SoilConstants.NUTRIENT_LIMITS.PH_MIN or 5.0
    -- [SF-79] unknown pH contributes no urgency (never a fabricated deficit).
    local phDef = (type(info.pH) == 'number')
        and math.max(0, phOpt - info.pH) / (phOpt - phMin) or 0

    local weedDef = (info.weedPressure or 0) / 100
    local pestDef = (info.pestPressure or 0) / 100
    -- Scouting-gated: unscouted disease (shownDiseasePressure nil) must not raise
    -- urgency or it would leak what the honest disease layer hides.
    local diseaseDef = (info.shownDiseasePressure or 0) / 100

    urgency = math.min(100, ((nDef + pDef + kDef + phDef + weedDef + pestDef + diseaseDef) / 7) * 100)
    return urgency
end

-- Get field count
function SoilFertilitySystem:getFieldCount()
    local count = 0
    for _ in pairs(self.fieldData) do
        count = count + 1
    end
    return count
end

-- Save to XML file
local function cutterHoldFromXML(xmlFile, fieldKey)
    local outcome = getXMLString(xmlFile, fieldKey .. "#cutterHoldOutcome")
    local layer = getXMLString(xmlFile, fieldKey .. "#cutterHoldLayer")
    local band = getXMLString(xmlFile, fieldKey .. "#cutterHoldBand")
    local requested = getXMLFloat(xmlFile, fieldKey .. "#cutterHoldRequested")
    local attempted = getXMLInt(xmlFile, fieldKey .. "#cutterHoldAttempted")
    local completed = getXMLInt(xmlFile, fieldKey .. "#cutterHoldCompleted")
    if outcome == nil and layer == nil and band == nil and requested == nil and attempted == nil and completed == nil then
        return nil
    end
    return { outcome = outcome or "MALFORMED", layer = layer, band = band, requested = requested,
        blocks = { attempted = attempted, completed = completed } }
end

local function cutterCutsFromXML(xmlFile, fieldKey)
    local count = getXMLInt(xmlFile, fieldKey .. "#cutterDeferredCount")
    local actual
    if type(getXMLNumOfElements) == "function" then
        local ok, value = pcall(getXMLNumOfElements, xmlFile, fieldKey .. ".cutterDeferred")
        if ok and type(value) == "number" and value >= 0 and value % 1 == 0 then actual = value end
    end
    if count == nil and actual == 0 then return nil end
    if count == nil and actual == nil then
        if type(hasXMLProperty) ~= "function" then return nil end
        local ok, exists = pcall(hasXMLProperty, xmlFile, fieldKey .. ".cutterDeferred(0)")
        if ok and not exists then return nil end
        return {{ authority = "MALFORMED" }}
    end
    local missingCount = count == nil
    if missingCount and actual and actual > 0 then count = 0 end
    if type(count) ~= "number" or count < 0 or count % 1 ~= 0 or count > 100000
        or actual == nil or actual > 100000 then return {{ authority = "MALFORMED" }} end
    local mismatch = missingCount or count ~= actual
    local cuts = {}
    -- A bounded look-ahead retains visible entries after a damaged/gapped count.
    -- Any mismatch stays held; the owning manager must not replace its original file.
    local limit = math.min(100000, math.max(count, actual) + 64)
    for i = 0, limit - 1 do
        local cutKey = string.format("%s.cutterDeferred(%d)", fieldKey, i)
        local item = { authority = getXMLString(xmlFile, cutKey .. "#authority") }
        for _, name in ipairs({"fieldId", "fruit", "slot", "farm"}) do item[name] = getXMLInt(xmlFile, cutKey .. "#" .. name) end
        for _, name in ipairs({"area", "liters", "straw", "nitrogen", "phosphorus", "potassium"}) do item[name] = getXMLFloat(xmlFile, cutKey .. "#" .. name) end
        item.directory = getXMLString(xmlFile, cutKey .. "#directory")
        local present = item.fieldId ~= nil or item.authority ~= nil or item.area ~= nil
        if i >= count and present then mismatch = true end
        if i < count or present then
            if mismatch or not cutterCutValid(item) then item.authority = "MALFORMED" end
            cuts[#cuts + 1] = item
        end
    end
    if mismatch then
        if #cuts == 0 then cuts[1] = { authority = "MALFORMED" } end
        for _, cut in ipairs(cuts) do cut.authority = "MALFORMED" end
    end
    return cuts
end

-- Daily chemical caps are field/day state, not session-only counters.
-- Invalid supplied state is held rather than being interpreted as an empty cap.
function SoilFertilitySystem:_chemicalDailyCapsValid()
    if self._chemicalDailyCapInvalid==true then return false end
    for _,name in ipairs({"insecticideDailyApplied","fungicideDailyApplied"}) do
        local entries=self[name]
        if entries~=nil then
            if type(entries)~="table" then return false end
            for fieldId,entry in pairs(entries) do
                if type(fieldId)~="number" or fieldId<=0 or fieldId%1~=0
                    or type(entry)~="table" or type(entry.day)~="number"
                    or entry.day~=entry.day or entry.day==math.huge or entry.day==-math.huge
                    or entry.day<0 or entry.day%1~=0
                    or type(entry.applied)~="number" or entry.applied~=entry.applied
                    or entry.applied==math.huge or entry.applied==-math.huge or entry.applied<0
                    or type(self.fieldData)~="table" or type(self.fieldData[fieldId])~="table" then
                    return false
                end
            end
        end
    end
    return true
end

function SoilFertilitySystem:_restoreChemicalDailyCap(fieldId, kind, day, applied, present)
    if not present then return true end
    if type(day)~="number" or day~=day or day==math.huge or day==-math.huge
        or day<0 or day%1~=0 or type(applied)~="number" or applied~=applied
        or applied==math.huge or applied==-math.huge or applied<0 then
        self._chemicalDailyCapInvalid=true
        return false
    end
    local name=kind=="insecticide" and "insecticideDailyApplied" or "fungicideDailyApplied"
    self[name]=self[name] or {}
    self[name][fieldId]={day=day,applied=applied}
    return true
end

function SoilFertilitySystem:saveToXMLFile(xmlFile, key)
    -- Legacy-only builds retain their original lifecycle when no fine owner is installed.
    if SoilFineGridSave == nil and self.fineGridRegistry == nil then
        do
    if not xmlFile then return end

    -- SAFETY: ensure fieldData is valid
    if not self or type(self) ~= "table" then
        SoilLogger.error("saveToXMLFile called with invalid self")
        return
    end

    -- [perf] days waiting behind a late daily batch are held in memory only: finish them first
    self:_flushDailyBacklog()

    if not self.fieldData or type(self.fieldData) ~= "table" then
        SoilLogger.warning("Cannot save - fieldData invalid (type: %s)", type(self.fieldData))
        return
    end

    local defaults = SoilConstants.FIELD_DEFAULTS
    local index = 0

    -- Persist the last day the daily update ran. Without this, lastUpdateDay reset to 0 on
    -- load and (currentDay ~= 0) always re-fired the daily pass on reload, which cleared the
    -- frozen yield modifier (so the expected-yield % recomputed lower from the now-depleted
    -- field-average nutrients) and applied a bonus day of fallow / nutrient drift every time
    -- you saved and reloaded (#665).
    setXMLInt(xmlFile, key .. "#lastUpdateDay", self.lastUpdateDay or 0)
    -- F66 relief marker. Its presence means this save has already had the one-time
    -- resistance reset, so the migration never runs twice. See _finalizeLoadedField.
    setXMLInt(xmlFile, key .. "#f66ResistanceReset", 1)
    -- [SF-79] Positional pH schema marker. Its presence records that this save has
    -- the positional pH contract; it never proves the pH carrier exists (a missing
    -- map is an explicit recovery at load).
    setXMLInt(xmlFile, key .. "#sf79PHSchema", 1)
    -- [SF-73] The unknown-N/P/K schema marker: this save carries the field-owned
    -- N/P/K baselines, so a missing one on load is unavailable, never re-frozen.
    setXMLInt(xmlFile, key .. "#sf73UnknownNPK", 1)
    if self.frozenGround ~= nil then self.frozenGround:saveXML(xmlFile, key) end  -- #1177

    -- OM-213 organic premium provenance ledger (farm-level; rides this file as the
    -- safety copy, the same one StateLedger's block mirrors).
    if g_SoilFertilityManager and g_SoilFertilityManager.organic then
        g_SoilFertilityManager.organic:saveFractionsXML(xmlFile, key)
    end

    for fieldId, field in pairs(self.fieldData) do
        if type(field) == "table" then
            local fieldKey = string.format("%s.field(%d)", key, index)

            setXMLInt(xmlFile, fieldKey .. "#id", fieldId)
            setXMLFloat(xmlFile, fieldKey .. "#fieldArea", field.fieldArea or 1.0)
            setXMLFloat(xmlFile, fieldKey .. "#nitrogen", field.nitrogen or defaults.nitrogen)
            setXMLFloat(xmlFile, fieldKey .. "#phosphorus", field.phosphorus or defaults.phosphorus)
            setXMLFloat(xmlFile, fieldKey .. "#potassium", field.potassium or defaults.potassium)
            setXMLFloat(xmlFile, fieldKey .. "#organicMatter", field.organicMatter or defaults.organicMatter)
            setXMLFloat(xmlFile, fieldKey .. "#pH", field.pH or defaults.pH)
            setXMLString(xmlFile, fieldKey .. "#lastCrop", field.lastCrop or "")
            setXMLString(xmlFile, fieldKey .. "#lastCrop2", field.lastCrop2 or "")
            setXMLString(xmlFile, fieldKey .. "#lastCrop3", field.lastCrop3 or "")
            -- Three states: absent (nil, old rule), 0 (false), 1 (true).
            if field.historyShiftedThisCycle ~= nil then
                setXMLInt(xmlFile, fieldKey .. "#historyShiftedThisCycle", field.historyShiftedThisCycle and 1 or 0)
            end
            if field.historyCycleCrop ~= nil then
                setXMLString(xmlFile, fieldKey .. "#historyCycleCrop", field.historyCycleCrop)
            end
            if field.historyCycleSowDay ~= nil then
                setXMLInt(xmlFile, fieldKey .. "#historyCycleSowDay", field.historyCycleSowDay)
            end
            -- Legume N balance: weighted legume area harvested since the last credit (absent
            -- = an old save), and the rate per spring period of an open credit window.
            if type(field.legumeCreditHa) == "number" then
                setXMLFloat(xmlFile, fieldKey .. "#legumeCreditHa", field.legumeCreditHa)
            end
            if type(field.legumeCreditRate) == "number" then
                setXMLFloat(xmlFile, fieldKey .. "#legumeCreditRate", field.legumeCreditRate)
            end
            setXMLString(xmlFile, fieldKey .. "#sownCrop", field.sownCrop or "")
            -- #1197: the planned crop and the farm that made it (absent = no plan)
            if field.plannedCrop ~= nil and field.plannedByFarmId ~= nil then
                setXMLString(xmlFile, fieldKey .. "#plannedCrop", field.plannedCrop)
                setXMLInt(xmlFile, fieldKey .. "#plannedByFarmId", field.plannedByFarmId)
            end
            setXMLInt(xmlFile, fieldKey .. "#rotationBonusDaysLeft", field.rotationBonusDaysLeft or 0)
            setXMLInt(xmlFile, fieldKey .. "#lastHarvest", field.lastHarvest or 0)
            setXMLInt(xmlFile, fieldKey .. "#tilledSinceHarvest", field.tilledSinceHarvest and 1 or 0)  -- #738
            setXMLInt(xmlFile, fieldKey .. "#noTillActive", field.noTillActive and 1 or 0)              -- #738
            setXMLFloat(xmlFile, fieldKey .. "#fertilizerApplied", field.fertilizerApplied or 0)
            setXMLFloat(xmlFile, fieldKey .. "#weedPressure", field.weedPressure or 0)
            setXMLInt(xmlFile, fieldKey .. "#herbicideDaysLeft", field.herbicideDaysLeft or 0)
            setXMLFloat(xmlFile, fieldKey .. "#pestPressure", field.pestPressure or 0)
            setXMLInt(xmlFile, fieldKey .. "#insecticideDaysLeft", field.insecticideDaysLeft or 0)
            setXMLFloat(xmlFile, fieldKey .. "#diseasePressure", field.diseasePressure or 0)
            setXMLInt(xmlFile, fieldKey .. "#fungicideDaysLeft", field.fungicideDaysLeft or 0)
            setXMLString(xmlFile, fieldKey .. "#activeDisease", field.activeDisease or "")
            setXMLInt(xmlFile, fieldKey .. "#diseaseDiscovered", field.diseaseDiscovered and 1 or 0)
            setXMLInt(xmlFile, fieldKey .. "#fieldEverScouted", field.fieldEverScouted and 1 or 0)  -- CD-11 durable scout bit
            setXMLString(xmlFile, fieldKey .. "#lastFungicide", field.lastFungicide or "")
            -- CD-10 re-onset cooldown. Persisted because a cooldown a save-and-reload
            -- defeats is not a cooldown -- it would silently do nothing. Server-side only;
            -- clients never compute onset, so it is deliberately not synced.
            if (field.hybridBlockedUntilDay or 0) > 0 then
                setXMLInt(xmlFile, fieldKey .. "#hybridBlockedUntilDay", field.hybridBlockedUntilDay)
            end
            -- blended N-source leach multiplier (server-side only, not synced)
            if field.nLeachMult and math.abs(field.nLeachMult - 1.0) > 0.001 then
                setXMLFloat(xmlFile, fieldKey .. "#nLeachMult", field.nLeachMult)
            end
            -- CD-9: Serialize per-MOA resistance as comma-separated mode:score pairs
            if field.resistance then
                local parts = {}
                for mode, val in pairs(field.resistance) do
                    if val > 0 then parts[#parts + 1] = mode .. ":" .. val end
                end
                if #parts > 0 then
                    setXMLString(xmlFile, fieldKey .. "#resistance", table.concat(parts, ","))
                end
            end
            setXMLInt(xmlFile, fieldKey .. "#dryDayCount", field.dryDayCount or 0)
            setXMLInt(xmlFile, fieldKey .. "#burnDaysLeft", field.burnDaysLeft or 0)
            setXMLInt(xmlFile, fieldKey .. "#lastAlertSeason", field.lastAlertSeason or 0)
            setXMLFloat(xmlFile, fieldKey .. "#coverageFraction", field.coverageFraction or 0)
            setXMLFloat(xmlFile, fieldKey .. "#compaction", field.compaction or 0)
            setXMLFloat(xmlFile, fieldKey .. "#amendBurnPenalty", field.amendBurnPenalty or 0)
            -- #1210: the shared host state (src/carry/HostStep.lua).
            self:_hostSaveXML(xmlFile, fieldKey, field)
            -- #1210: the disease records, the host peak and the harvest snapshot.
            self:_diseaseCarrySaveXML(xmlFile, fieldKey, field)

            -- Organic certification state (state / transition clock / breaches)
            if g_SoilFertilityManager and g_SoilFertilityManager.organic then
                g_SoilFertilityManager.organic:saveFieldState(xmlFile, fieldKey, field)
            end

            -- Persist the frozen yield modifier so an in-progress harvest keeps the exact
            -- same yield (and any amendment burn baked into it on the first cut) across a
            -- save/reload. Without this, reloading recomputed the modifier from the
            -- now-depleted field-average nutrients with the one-shot burn already consumed,
            -- so the yield figure silently changed after every reload and a save/reload
            -- erased an active burn penalty entirely (#656). Only written while a freeze is
            -- live; cleared on the next SOWING by onSowing (SF-14 owns the crop cycle).
            if field.frozenYieldModifier and field.frozenYieldFruitType then
                setXMLFloat(xmlFile, fieldKey .. "#frozenYieldModifier", field.frozenYieldModifier)
                setXMLInt(xmlFile, fieldKey .. "#frozenYieldFruitType", field.frozenYieldFruitType)
            end
            -- SF-14: persist the capture-ready marker so a fresh capture survives
            -- save/reload and an upgraded save (no marker) keeps using fallback until
            -- one fresh capture pass succeeds.
            if field.zoneYieldCaptureReady == true then
                setXMLBool(xmlFile, fieldKey .. "#zoneYieldCaptureReady", true)
            end
            -- The pest harvest reset of this crop cycle is done: written only while
            -- set, so a save in the middle of a harvest does not reset a second time.
            if field.pestHarvestResetDone == true then
                setXMLBool(xmlFile, fieldKey .. "#pestHarvestResetDone", true)
            end
            -- RSF-741 item 10: the harvest-underwrite record (seven attributes), written
            -- only while a valid armed record exists.
            if HarvestContractUnderwrite ~= nil and type(HarvestContractUnderwrite.saveRecordXML) == "function" then
                HarvestContractUnderwrite.saveRecordXML(xmlFile, fieldKey, field.harvestUnderwriteProvenance)
            end

            -- [SF-79] Positional pH metadata: frozen seed + sub-step remainders.
            if type(self._phSaveFieldXML) == "function" then
                self:_phSaveFieldXML(xmlFile, fieldKey, field)
            end
            -- [SF-73] The three frozen N/P/K baselines (only a valid set is written).
            local b73 = self:sf73BaselineForSave(field)
            if b73 ~= nil then
                setXMLFloat(xmlFile, fieldKey .. "#sf73BaseN", b73.N)
                setXMLFloat(xmlFile, fieldKey .. "#sf73BaseP", b73.P)
                setXMLFloat(xmlFile, fieldKey .. "#sf73BaseK", b73.K)
            end

            -- Save daily application throttles
            setXMLInt(xmlFile, fieldKey .. "#herbicideAppliedDay", self.herbicideAppliedDay[fieldId] or 0)
            setXMLInt(xmlFile, fieldKey .. "#insecticideAppliedDay", self.insecticideAppliedDay[fieldId] or 0)
            setXMLInt(xmlFile, fieldKey .. "#fungicideAppliedDay", self.fungicideAppliedDay[fieldId] or 0)

            -- Save per-cell compaction data
            local compIdx = 0
            if field.compactionCells then
                for cellKey, val in pairs(field.compactionCells) do
                    local ck = string.format("%s.compactionCell(%d)", fieldKey, compIdx)
                    setXMLString(xmlFile, ck .. "#key", cellKey)
                    setXMLFloat(xmlFile, ck .. "#v", val)
                    compIdx = compIdx + 1
                end
            end

            -- Save per-area zone cells for overlay coloring
            local zoneIdx = 0
            if field.zoneData then
                for cellKey, cell in pairs(field.zoneData) do
                    local zk = string.format("%s.zone(%d)", fieldKey, zoneIdx)
                    setXMLString(xmlFile, zk .. "#key", cellKey)
                    setXMLFloat(xmlFile, zk .. "#N",  cell.N  or 0)
                    setXMLFloat(xmlFile, zk .. "#P",  cell.P  or 0)
                    setXMLFloat(xmlFile, zk .. "#K",  cell.K  or 0)
                    setXMLFloat(xmlFile, zk .. "#pH", cell.pH or 6.0)
                    setXMLFloat(xmlFile, zk .. "#OM", cell.OM or 0)
                    setXMLFloat(xmlFile, zk .. "#WP", cell.weedPressure or 0)
                    setXMLFloat(xmlFile, zk .. "#PP", cell.pestPressure or 0)
                    setXMLFloat(xmlFile, zk .. "#DP", cell.diseasePressure or 0)
                    setXMLFloat(xmlFile, zk .. "#CP", cell.compaction or 0)
                    zoneIdx = zoneIdx + 1
                end
            end

            index = index + 1
        else
            SoilLogger.warning("Skipping corrupted field entry %s (type: %s)", tostring(fieldId), type(field))
        end
    end

    self:info("Saved data for %d fields", index)

        end
        return
    end
    if not xmlFile then return end

    -- SAFETY: ensure fieldData is valid
    if not self or type(self) ~= "table" then
        SoilLogger.error("saveToXMLFile called with invalid self")
        return
    end

    -- Direct XML callers also need a completed day.
    if self._pendingDailyUpdate or self._dailyDeferred ~= nil then self:_flushDailyBacklog() end

    if not self.fieldData or type(self.fieldData) ~= "table" then
        SoilLogger.warning("Cannot save - fieldData invalid (type: %s)", type(self.fieldData))
        return
    end

    local defaults = SoilConstants.FIELD_DEFAULTS
    local index = 0

    -- Persist the last day the daily update ran. Without this, lastUpdateDay reset to 0 on
    -- load and (currentDay ~= 0) always re-fired the daily pass on reload, which cleared the
    -- frozen yield modifier (so the expected-yield % recomputed lower from the now-depleted
    -- field-average nutrients) and applied a bonus day of fallow / nutrient drift every time
    -- you saved and reloaded (#665).
    setXMLInt(xmlFile, key .. "#lastUpdateDay", self.lastUpdateDay or 0)
    local lastMonotonicDay = knownDailyMonotonicDay(self.lastUpdateMonotonicDay)
    if lastMonotonicDay ~= nil then setXMLInt(xmlFile, key .. "#lastUpdateMonotonicDay", lastMonotonicDay) end
    local through = readLegacyDailyNpkFence(self._legacyDailyNpkThrough)
    if through ~= nil then setXMLInt(xmlFile, key .. "#legacyDailyNpkThrough", through) end
    local incomplete = readLegacyDailyNpkFence(self._legacyDailyNpkIncomplete)
    if incomplete ~= nil then setXMLInt(xmlFile, key .. "#legacyDailyNpkIncomplete", incomplete) end
    local missingFrom = knownDailyMonotonicDay(self._dailyCatchupMissingFrom)
    if missingFrom ~= nil then setXMLInt(xmlFile, key .. "#dailyCatchupMissingFrom", missingFrom) end
    local interrupted = writeDailyFieldCheckpoint(self._dailyFieldUnresolved)
    if interrupted ~= nil then setXMLString(xmlFile, key .. "#dailyFieldCheckpoint", interrupted) end
    if self._fineDailyNpkOwned == true then setXMLInt(xmlFile, key .. "#fineDailyNpkOwned", 1) end
    -- F66 relief marker. Its presence means this save has already had the one-time
    -- resistance reset, so the migration never runs twice. See _finalizeLoadedField.
    setXMLInt(xmlFile, key .. "#f66ResistanceReset", 1)
    -- [SF-79] Positional pH schema marker. Its presence records that this save has
    -- the positional pH contract; it never proves the pH carrier exists (a missing
    -- map is an explicit recovery at load).
    setXMLInt(xmlFile, key .. "#sf79PHSchema", 1)
    -- [SF-73] The unknown-N/P/K schema marker: this save carries the field-owned
    -- N/P/K baselines, so a missing one on load is unavailable, never re-frozen.
    setXMLInt(xmlFile, key .. "#sf73UnknownNPK", 1)
    if self.frozenGround ~= nil then self.frozenGround:saveXML(xmlFile, key) end  -- #1177

    -- OM-213 organic premium provenance ledger (farm-level; rides this file as the
    -- safety copy, the same one StateLedger's block mirrors).
    if g_SoilFertilityManager and g_SoilFertilityManager.organic then
        g_SoilFertilityManager.organic:saveFractionsXML(xmlFile, key)
    end

    for fieldId, field in pairs(self.fieldData) do
        if type(field) == "table" then
            local fieldKey = string.format("%s.field(%d)", key, index)

            setXMLInt(xmlFile, fieldKey .. "#id", fieldId)
            setXMLFloat(xmlFile, fieldKey .. "#fieldArea", field.fieldArea or 1.0)
            setXMLFloat(xmlFile, fieldKey .. "#nitrogen", field.nitrogen or defaults.nitrogen)
            setXMLFloat(xmlFile, fieldKey .. "#phosphorus", field.phosphorus or defaults.phosphorus)
            setXMLFloat(xmlFile, fieldKey .. "#potassium", field.potassium or defaults.potassium)
            setXMLFloat(xmlFile, fieldKey .. "#organicMatter", field.organicMatter or defaults.organicMatter)
            setXMLFloat(xmlFile, fieldKey .. "#pH", field.pH or defaults.pH)
            setXMLString(xmlFile, fieldKey .. "#lastCrop", field.lastCrop or "")
            if field._cutterNutrientHold then
                local hold = field._cutterNutrientHold
                setXMLString(xmlFile, fieldKey .. "#cutterHoldLayer", hold.layer or "")
                setXMLString(xmlFile, fieldKey .. "#cutterHoldBand", tostring(hold.band or ""))
                setXMLString(xmlFile, fieldKey .. "#cutterHoldOutcome", hold.outcome or "UNKNOWN")
                setXMLFloat(xmlFile, fieldKey .. "#cutterHoldRequested", hold.requested or 0)
                setXMLInt(xmlFile, fieldKey .. "#cutterHoldAttempted", hold.blocks and hold.blocks.attempted or 0)
                setXMLInt(xmlFile, fieldKey .. "#cutterHoldCompleted", hold.blocks and hold.blocks.completed or 0)
            end
            if field._cutterDeferredCuts then
                setXMLInt(xmlFile, fieldKey .. "#cutterDeferredCount", #field._cutterDeferredCuts)
                for cutIndex, cut in ipairs(field._cutterDeferredCuts) do
                    local cutKey = string.format("%s.cutterDeferred(%d)", fieldKey, cutIndex - 1)
                    for _, name in ipairs({"fieldId", "fruit", "slot", "farm"}) do
                        if cut[name] ~= nil then setXMLInt(xmlFile, cutKey .. "#" .. name, cut[name]) end
                    end
                    for _, name in ipairs({"area", "liters", "straw", "nitrogen", "phosphorus", "potassium"}) do
                        if cut[name] ~= nil then setXMLFloat(xmlFile, cutKey .. "#" .. name, cut[name]) end
                    end
                    setXMLString(xmlFile, cutKey .. "#directory", cut.directory or "")
                    setXMLString(xmlFile, cutKey .. "#authority", cut.authority or "MALFORMED")
                end
            end
            setXMLString(xmlFile, fieldKey .. "#lastCrop2", field.lastCrop2 or "")
            setXMLString(xmlFile, fieldKey .. "#lastCrop3", field.lastCrop3 or "")
            -- Three states: absent (nil, old rule), 0 (false), 1 (true).
            if field.historyShiftedThisCycle ~= nil then
                setXMLInt(xmlFile, fieldKey .. "#historyShiftedThisCycle", field.historyShiftedThisCycle and 1 or 0)
            end
            if field.historyCycleCrop ~= nil then
                setXMLString(xmlFile, fieldKey .. "#historyCycleCrop", field.historyCycleCrop)
            end
            if field.historyCycleSowDay ~= nil then
                setXMLInt(xmlFile, fieldKey .. "#historyCycleSowDay", field.historyCycleSowDay)
            end
            -- Legume N balance: weighted legume area harvested since the last credit (absent
            -- = an old save), and the rate per spring period of an open credit window.
            if type(field.legumeCreditHa) == "number" then
                setXMLFloat(xmlFile, fieldKey .. "#legumeCreditHa", field.legumeCreditHa)
            end
            if type(field.legumeCreditRate) == "number" then
                setXMLFloat(xmlFile, fieldKey .. "#legumeCreditRate", field.legumeCreditRate)
            end
            setXMLString(xmlFile, fieldKey .. "#sownCrop", field.sownCrop or "")
            -- #1197: the planned crop and the farm that made it (absent = no plan)
            if field.plannedCrop ~= nil and field.plannedByFarmId ~= nil then
                setXMLString(xmlFile, fieldKey .. "#plannedCrop", field.plannedCrop)
                setXMLInt(xmlFile, fieldKey .. "#plannedByFarmId", field.plannedByFarmId)
            end
            setXMLInt(xmlFile, fieldKey .. "#rotationBonusDaysLeft", field.rotationBonusDaysLeft or 0)
            setXMLInt(xmlFile, fieldKey .. "#lastHarvest", field.lastHarvest or 0)
            setXMLInt(xmlFile, fieldKey .. "#tilledSinceHarvest", field.tilledSinceHarvest and 1 or 0)  -- #738
            setXMLInt(xmlFile, fieldKey .. "#noTillActive", field.noTillActive and 1 or 0)              -- #738
            setXMLFloat(xmlFile, fieldKey .. "#fertilizerApplied", field.fertilizerApplied or 0)
            setXMLFloat(xmlFile, fieldKey .. "#weedPressure", field.weedPressure or 0)
            setXMLInt(xmlFile, fieldKey .. "#herbicideDaysLeft", field.herbicideDaysLeft or 0)
            for _,cap in ipairs({
                {name="insecticideDailyApplied",prefix="chemicalInsecticide"},
                {name="fungicideDailyApplied",prefix="chemicalFungicide"},
            }) do
                local entry=type(self[cap.name])=="table" and self[cap.name][fieldId] or nil
                if entry~=nil then
                    if type(entry)~="table" or type(entry.day)~="number" or entry.day~=entry.day
                        or entry.day==math.huge or entry.day==-math.huge or entry.day<0 or entry.day%1~=0
                        or type(entry.applied)~="number" or entry.applied~=entry.applied
                        or entry.applied==math.huge or entry.applied==-math.huge or entry.applied<0 then
                        error("invalid chemical daily cap")
                    end
                    setXMLInt(xmlFile,fieldKey.."#"..cap.prefix.."Day",entry.day)
                    setXMLFloat(xmlFile,fieldKey.."#"..cap.prefix.."Applied",entry.applied)
                end
            end
            setXMLFloat(xmlFile, fieldKey .. "#pestPressure", field.pestPressure or 0)
            setXMLInt(xmlFile, fieldKey .. "#insecticideDaysLeft", field.insecticideDaysLeft or 0)
            setXMLFloat(xmlFile, fieldKey .. "#diseasePressure", field.diseasePressure or 0)
            setXMLInt(xmlFile, fieldKey .. "#fungicideDaysLeft", field.fungicideDaysLeft or 0)
            setXMLString(xmlFile, fieldKey .. "#activeDisease", field.activeDisease or "")
            setXMLInt(xmlFile, fieldKey .. "#diseaseDiscovered", field.diseaseDiscovered and 1 or 0)
            setXMLInt(xmlFile, fieldKey .. "#fieldEverScouted", field.fieldEverScouted and 1 or 0)  -- CD-11 durable scout bit
            setXMLString(xmlFile, fieldKey .. "#lastFungicide", field.lastFungicide or "")
            -- CD-10 re-onset cooldown. Persisted because a cooldown a save-and-reload
            -- defeats is not a cooldown -- it would silently do nothing. Server-side only;
            -- clients never compute onset, so it is deliberately not synced.
            if (field.hybridBlockedUntilDay or 0) > 0 then
                setXMLInt(xmlFile, fieldKey .. "#hybridBlockedUntilDay", field.hybridBlockedUntilDay)
            end
            -- blended N-source leach multiplier (server-side only, not synced)
            if field.nLeachMult and math.abs(field.nLeachMult - 1.0) > 0.001 then
                setXMLFloat(xmlFile, fieldKey .. "#nLeachMult", field.nLeachMult)
            end
            -- CD-9: Serialize per-MOA resistance as comma-separated mode:score pairs
            if field.resistance then
                local parts = {}
                for mode, val in pairs(field.resistance) do
                    if val > 0 then parts[#parts + 1] = mode .. ":" .. val end
                end
                if #parts > 0 then
                    setXMLString(xmlFile, fieldKey .. "#resistance", table.concat(parts, ","))
                end
            end
            setXMLInt(xmlFile, fieldKey .. "#dryDayCount", field.dryDayCount or 0)
            setXMLInt(xmlFile, fieldKey .. "#burnDaysLeft", field.burnDaysLeft or 0)
            setXMLInt(xmlFile, fieldKey .. "#lastAlertSeason", field.lastAlertSeason or 0)
            setXMLFloat(xmlFile, fieldKey .. "#coverageFraction", field.coverageFraction or 0)
            setXMLFloat(xmlFile, fieldKey .. "#compaction", field.compaction or 0)
            setXMLFloat(xmlFile, fieldKey .. "#amendBurnPenalty", field.amendBurnPenalty or 0)
            -- #1210: the shared host state (src/carry/HostStep.lua).
            self:_hostSaveXML(xmlFile, fieldKey, field)
            -- #1210: the disease records, the host peak and the harvest snapshot.
            self:_diseaseCarrySaveXML(xmlFile, fieldKey, field)

            -- Organic certification state (state / transition clock / breaches)
            if g_SoilFertilityManager and g_SoilFertilityManager.organic then
                g_SoilFertilityManager.organic:saveFieldState(xmlFile, fieldKey, field)
            end

            -- Persist the frozen yield modifier so an in-progress harvest keeps the exact
            -- same yield (and any amendment burn baked into it on the first cut) across a
            -- save/reload. Without this, reloading recomputed the modifier from the
            -- now-depleted field-average nutrients with the one-shot burn already consumed,
            -- so the yield figure silently changed after every reload and a save/reload
            -- erased an active burn penalty entirely (#656). Only written while a freeze is
            -- live; cleared on the next SOWING by onSowing (SF-14 owns the crop cycle).
            if field.frozenYieldModifier and field.frozenYieldFruitType then
                setXMLFloat(xmlFile, fieldKey .. "#frozenYieldModifier", field.frozenYieldModifier)
                setXMLInt(xmlFile, fieldKey .. "#frozenYieldFruitType", field.frozenYieldFruitType)
            end
            -- SF-14: persist the capture-ready marker so a fresh capture survives
            -- save/reload and an upgraded save (no marker) keeps using fallback until
            -- one fresh capture pass succeeds.
            if field.zoneYieldCaptureReady == true then
                setXMLBool(xmlFile, fieldKey .. "#zoneYieldCaptureReady", true)
            end
            -- The pest harvest reset of this crop cycle is done: written only while
            -- set, so a save in the middle of a harvest does not reset a second time.
            if field.pestHarvestResetDone == true then
                setXMLBool(xmlFile, fieldKey .. "#pestHarvestResetDone", true)
            end
            -- RSF-741 item 10: the harvest-underwrite record (seven attributes), written
            -- only while a valid armed record exists.
            if HarvestContractUnderwrite ~= nil and type(HarvestContractUnderwrite.saveRecordXML) == "function" then
                HarvestContractUnderwrite.saveRecordXML(xmlFile, fieldKey, field.harvestUnderwriteProvenance)
            end

            -- [SF-79] Positional pH metadata: frozen seed + sub-step remainders.
            if type(self._phSaveFieldXML) == "function" then
                self:_phSaveFieldXML(xmlFile, fieldKey, field)
            end
            -- [SF-73] The three frozen N/P/K baselines (only a valid set is written).
            local b73 = self:sf73BaselineForSave(field)
            if b73 ~= nil then
                setXMLFloat(xmlFile, fieldKey .. "#sf73BaseN", b73.N)
                setXMLFloat(xmlFile, fieldKey .. "#sf73BaseP", b73.P)
                setXMLFloat(xmlFile, fieldKey .. "#sf73BaseK", b73.K)
            end

            -- Save daily application throttles
            setXMLInt(xmlFile, fieldKey .. "#herbicideAppliedDay", self.herbicideAppliedDay[fieldId] or 0)
            setXMLInt(xmlFile, fieldKey .. "#insecticideAppliedDay", self.insecticideAppliedDay[fieldId] or 0)
            setXMLInt(xmlFile, fieldKey .. "#fungicideAppliedDay", self.fungicideAppliedDay[fieldId] or 0)

            -- Save per-cell compaction data
            local compIdx = 0
            if field.compactionCells then
                for cellKey, val in pairs(field.compactionCells) do
                    local ck = string.format("%s.compactionCell(%d)", fieldKey, compIdx)
                    setXMLString(xmlFile, ck .. "#key", cellKey)
                    setXMLFloat(xmlFile, ck .. "#v", val)
                    compIdx = compIdx + 1
                end
            end

            -- Save per-area zone cells for overlay coloring
            local zoneIdx = 0
            if field.zoneData then
                for cellKey, cell in pairs(field.zoneData) do
                    local zk = string.format("%s.zone(%d)", fieldKey, zoneIdx)
                    setXMLString(xmlFile, zk .. "#key", cellKey)
                    setXMLFloat(xmlFile, zk .. "#N",  cell.N  or 0)
                    setXMLFloat(xmlFile, zk .. "#P",  cell.P  or 0)
                    setXMLFloat(xmlFile, zk .. "#K",  cell.K  or 0)
                    setXMLFloat(xmlFile, zk .. "#pH", cell.pH or 6.0)
                    setXMLFloat(xmlFile, zk .. "#OM", cell.OM or 0)
                    setXMLFloat(xmlFile, zk .. "#WP", cell.weedPressure or 0)
                    setXMLFloat(xmlFile, zk .. "#PP", cell.pestPressure or 0)
                    setXMLFloat(xmlFile, zk .. "#DP", cell.diseasePressure or 0)
                    setXMLFloat(xmlFile, zk .. "#CP", cell.compaction or 0)
                    zoneIdx = zoneIdx + 1
                end
            end

            index = index + 1
        else
            SoilLogger.warning("Skipping corrupted field entry %s (type: %s)", tostring(fieldId), type(field))
        end
    end

    self:info("Saved data for %d fields", index)
end

--- Read one field's zone(j) cells from soilData.xml into zoneData. The XML load and the ledger
--- fallback (#1275) both call it, so the two readers cannot drift apart.
---@return number cells read
function SoilFertilitySystem:_readZoneCellsXML(xmlFile, fieldKey, zoneData)
    local zi = 0
    while true do
        local zk = string.format("%s.zone(%d)", fieldKey, zi)
        local cellKey = getXMLString(xmlFile, zk .. "#key")
        if not cellKey then break end
        zoneData[cellKey] = {
            N  = getXMLFloat(xmlFile, zk .. "#N")  or 0,
            P  = getXMLFloat(xmlFile, zk .. "#P")  or 0,
            K  = getXMLFloat(xmlFile, zk .. "#K")  or 0,
            pH = getXMLFloat(xmlFile, zk .. "#pH") or 6.0,
            OM = getXMLFloat(xmlFile, zk .. "#OM") or 0,
            weedPressure = getXMLFloat(xmlFile, zk .. "#WP") or 0,
            pestPressure = getXMLFloat(xmlFile, zk .. "#PP") or 0,
            diseasePressure = getXMLFloat(xmlFile, zk .. "#DP") or 0,
            compaction = getXMLFloat(xmlFile, zk .. "#CP") or 0,
        }
        zi = zi + 1
    end
    return zi
end

-- Load from XML file
local function loadSoilXMLState(self, xmlFile, key, detached)
    -- loadXMLFile returns 0 when it cannot load the file, and 0 is true in Lua. A bad
    -- handle must not reach the reset below: it would erase every field in memory.
    if xmlFile == nil or xmlFile == 0 then return end

    local defaults = SoilConstants.FIELD_DEFAULTS
    local loadedFields, appliedRows = {}, {}
    self._chemicalDailyCapInvalid=false
    self.insecticideDailyApplied={}
    self.fungicideDailyApplied={}
    self.fieldData = loadedFields
    local index = 0
    local reachedRosterEnd = false

    -- Restore the daily-update day (see saveToXMLFile). Default to the CURRENT day when the
    -- attribute is absent (saves written before 2.4.3.0) so loading an older save does not
    -- fire one stray daily tick on the first load after updating (#665).
    local _curDay = (g_currentMission and g_currentMission.environment
                     and g_currentMission.environment.currentDay) or 0
    self.lastUpdateDay = getXMLInt(xmlFile, key .. "#lastUpdateDay") or _curDay
    self.lastUpdateMonotonicDay = knownDailyMonotonicDay(getXMLInt(xmlFile, key .. "#lastUpdateMonotonicDay")) or 0
    self._dailyFallbackDay = nil
    self._legacyDailyNpkThrough = readLegacyDailyNpkFence(getXMLInt(xmlFile, key .. "#legacyDailyNpkThrough"))
    self._legacyDailyNpkIncomplete = readLegacyDailyNpkFence(getXMLInt(xmlFile, key .. "#legacyDailyNpkIncomplete"))
    self._dailyCatchupMissingFrom = knownDailyMonotonicDay(getXMLInt(xmlFile, key .. "#dailyCatchupMissingFrom"))
    self._dailyFieldUnresolved = readDailyFieldCheckpoint(getXMLString(xmlFile, key .. "#dailyFieldCheckpoint"))
    self._legacyDailyBatch = nil
    self._fineDailyNpkOwned = getXMLInt(xmlFile, key .. "#fineDailyNpkOwned") == 1 or nil
    self:_beginF66ResistanceRelief((getXMLInt(xmlFile, key .. "#f66ResistanceReset") or 0) == 1)
    -- [SF-79] The positional pH schema marker, read once. Its one reader is the
    -- per-field seed freeze below (_phFreezeSeedFromLoad): an unmarked save proves
    -- its #pH predates the contract. It gates nothing else.
    local sf79Marked = (getXMLInt(xmlFile, key .. "#sf79PHSchema") or 0) == 1
    -- [SF-73] The unknown-N/P/K marker, with one reader: the per-field baseline
    -- rule below (TargetApplication.applyLoadedBaseline).
    local sf73Marked = (getXMLInt(xmlFile, key .. "#sf73UnknownNPK") or 0) == 1
    if self.frozenGround ~= nil then self.frozenGround:loadXML(xmlFile, key) end  -- #1177

    -- OM-213 organic premium provenance ledger (absent on older saves = empty).
    local organic = g_SoilFertilityManager and g_SoilFertilityManager.organic
    if detached then
        if OrganicCertification ~= nil then
            self.organicFractions = OrganicCertification.readFractionsXML(xmlFile, key)
        end
    elseif organic ~= nil then
        organic:loadFractionsXML(xmlFile, key)
    end

    while true do
        local fieldKey = string.format("%s.field(%d)", key, index)
        local fieldId = getXMLInt(xmlFile, fieldKey .. "#id")

        if not fieldId then
            -- A present but unreadable field is a truncated load, even if the
            -- prefix decoded successfully. The compatibility reader still ends
            -- here, while the writer and migration require a verified full list.
            if type(hasXMLProperty) == "function" then
                local inspected, nextExists = pcall(hasXMLProperty, xmlFile, fieldKey)
                reachedRosterEnd = inspected and nextExists == false
            end
            break
        end

        self.fieldData[fieldId] = {
            fieldArea = getXMLFloat(xmlFile, fieldKey .. "#fieldArea") or 1.0,
            nitrogen = math.max(0, math.min(100, getXMLFloat(xmlFile, fieldKey .. "#nitrogen") or defaults.nitrogen)),
            phosphorus = math.max(0, math.min(100, getXMLFloat(xmlFile, fieldKey .. "#phosphorus") or defaults.phosphorus)),
            potassium = math.max(0, math.min(100, getXMLFloat(xmlFile, fieldKey .. "#potassium") or defaults.potassium)),
            organicMatter = math.max(0, math.min(10, getXMLFloat(xmlFile, fieldKey .. "#organicMatter") or defaults.organicMatter)),
            pH = math.max(5.0, math.min(8.5, getXMLFloat(xmlFile, fieldKey .. "#pH") or defaults.pH)),
            lastCrop = getXMLString(xmlFile, fieldKey .. "#lastCrop"),
            _cutterNutrientHold = cutterHoldFromXML(xmlFile, fieldKey),
            _cutterDeferredCuts = cutterCutsFromXML(xmlFile, fieldKey),
            lastCrop2 = getXMLString(xmlFile, fieldKey .. "#lastCrop2"),
            lastCrop3 = getXMLString(xmlFile, fieldKey .. "#lastCrop3"),
            sownCrop = getXMLString(xmlFile, fieldKey .. "#sownCrop"),
            plannedCrop = getXMLString(xmlFile, fieldKey .. "#plannedCrop"),         -- #1197
            plannedByFarmId = getXMLInt(xmlFile, fieldKey .. "#plannedByFarmId"),    -- #1197
            rotationBonusDaysLeft = getXMLInt(xmlFile, fieldKey .. "#rotationBonusDaysLeft") or 0,
            lastHarvest = getXMLInt(xmlFile, fieldKey .. "#lastHarvest") or 0,
            tilledSinceHarvest = (getXMLInt(xmlFile, fieldKey .. "#tilledSinceHarvest") or 0) == 1,  -- #738
            noTillActive = (getXMLInt(xmlFile, fieldKey .. "#noTillActive") or 0) == 1,               -- #738
            fertilizerApplied = getXMLFloat(xmlFile, fieldKey .. "#fertilizerApplied") or 0,
            weedPressure = getXMLFloat(xmlFile, fieldKey .. "#weedPressure") or 0,
            herbicideDaysLeft = getXMLInt(xmlFile, fieldKey .. "#herbicideDaysLeft") or 0,
            pestPressure = getXMLFloat(xmlFile, fieldKey .. "#pestPressure") or 0,
            insecticideDaysLeft = getXMLInt(xmlFile, fieldKey .. "#insecticideDaysLeft") or 0,
            diseasePressure = getXMLFloat(xmlFile, fieldKey .. "#diseasePressure") or 0,
            fungicideDaysLeft = getXMLInt(xmlFile, fieldKey .. "#fungicideDaysLeft") or 0,
            activeDisease = getXMLString(xmlFile, fieldKey .. "#activeDisease"),
            activeDiseaseSeverity = 1.0,
            diseaseDiscovered = (getXMLInt(xmlFile, fieldKey .. "#diseaseDiscovered") or 0) == 1,
            -- CD-11 durable scout bit, three states on load. Present 1/0 is the truth as
            -- saved. ABSENT is a save from before the key existed: a field that was already
            -- scouted then (diseaseDiscovered saved as 1) seeds true so its resistance
            -- history does not go dark on upgrade; every other absence is false. This is
            -- deliberately NOT `or false`, which would collapse absent and false together
            -- and lose the seed.
            fieldEverScouted = (function()
                local v = getXMLInt(xmlFile, fieldKey .. "#fieldEverScouted")
                if v ~= nil then return v == 1 end
                return (getXMLInt(xmlFile, fieldKey .. "#diseaseDiscovered") or 0) == 1
            end)(),
            lastFungicide = getXMLString(xmlFile, fieldKey .. "#lastFungicide"),
            hybridBlockedUntilDay = getXMLInt(xmlFile, fieldKey .. "#hybridBlockedUntilDay"),
            nLeachMult = getXMLFloat(xmlFile, fieldKey .. "#nLeachMult"),   --
            -- CD-9: Deserialize per-MOA resistance from comma-separated mode:score pairs
            resistance = (function()
                local rt = {}
                local raw = getXMLString(xmlFile, fieldKey .. "#resistance")
                if raw then
                    for part in raw:gmatch("([^,]+)") do
                        local mode, score = part:match("^(.+):([%d.]+)$")
                        if mode and score then rt[mode] = tonumber(score) or 0 end
                    end
                end
                return rt
            end)(),
            dryDayCount = getXMLInt(xmlFile, fieldKey .. "#dryDayCount") or 0,
            burnDaysLeft = getXMLInt(xmlFile, fieldKey .. "#burnDaysLeft") or 0,
            amendBurnPenalty = getXMLFloat(xmlFile, fieldKey .. "#amendBurnPenalty") or nil,
            frozenYieldModifier  = getXMLFloat(xmlFile, fieldKey .. "#frozenYieldModifier") or nil,
            frozenYieldFruitType = getXMLInt(xmlFile, fieldKey .. "#frozenYieldFruitType") or nil,
            zoneYieldCaptureReady = (getXMLBool(xmlFile, fieldKey .. "#zoneYieldCaptureReady") == true) or nil,
            pestHarvestResetDone = (getXMLBool(xmlFile, fieldKey .. "#pestHarvestResetDone") == true) or nil,
            -- RSF-741 item 10: absent or invalid keys load as no record (vanilla).
            harvestUnderwriteProvenance = (HarvestContractUnderwrite ~= nil
                and type(HarvestContractUnderwrite.loadRecordXML) == "function")
                and HarvestContractUnderwrite.loadRecordXML(xmlFile, fieldKey) or nil,
            coverageFraction = getXMLFloat(xmlFile, fieldKey .. "#coverageFraction") or 0,
            lastAlertSeason = getXMLInt(xmlFile, fieldKey .. "#lastAlertSeason") or nil,
            compaction = 0,
            compactionSaved = getXMLFloat(xmlFile, fieldKey .. "#compaction"),
            compactionCells = {},
            compactionSum = 0,
            compactionTotalCells = 0,
            initialized = true,
            nutrientBuffer = {},
            zoneData = {},
            coveredAreaHa = 0,        -- restored below from coverageFraction × fieldArea
            dailyCoverageCells = {},
            sessionCoverageHa = 0,    -- restored below
            sessionCoverageFraction = 0,
            sessionCoverageCells = {},
            sessionLastProduct = nil,
        }
        fenceCutterCuts(self.fieldData[fieldId], fieldId)
        appliedRows[fieldId] = self.fieldData[fieldId]
        -- An old soilData.xml has no attribute: the flag stays nil.
        local historyShifted = getXMLInt(xmlFile, fieldKey .. "#historyShiftedThisCycle")
        if historyShifted ~= nil then
            self.fieldData[fieldId].historyShiftedThisCycle = (historyShifted == 1)
        end
        local historyCycleCrop = getXMLString(xmlFile, fieldKey .. "#historyCycleCrop")
        if historyCycleCrop ~= nil and historyCycleCrop ~= "" then
            self.fieldData[fieldId].historyCycleCrop = historyCycleCrop
        end
        local historyCycleSowDay = getXMLInt(xmlFile, fieldKey .. "#historyCycleSowDay")
        if historyCycleSowDay ~= nil then
            self.fieldData[fieldId].historyCycleSowDay = historyCycleSowDay
        end
        -- #1210: the shared host state (src/carry/HostStep.lua).
        self:_hostLoadXML(xmlFile, fieldKey, self.fieldData[fieldId])
        self:_diseaseCarryLoadXML(xmlFile, fieldKey, self.fieldData[fieldId])
        local legumeCreditHa = getXMLFloat(xmlFile, fieldKey .. "#legumeCreditHa")
        if legumeCreditHa ~= nil then
            self.fieldData[fieldId].legumeCreditHa = math.max(0, legumeCreditHa)
        end
        local legumeCreditRate = getXMLFloat(xmlFile, fieldKey .. "#legumeCreditRate")
        if legumeCreditRate ~= nil then
            self.fieldData[fieldId].legumeCreditRate = math.max(0, legumeCreditRate)
        end

        -- Organic certification state (leaves the field conventional if absent)
        if detached then
            if OrganicCertification ~= nil then
                self.fieldData[fieldId].organic = OrganicCertification.readFieldStateXML(xmlFile, fieldKey)
            end
        elseif organic ~= nil then
            organic:loadFieldState(xmlFile, fieldKey, self.fieldData[fieldId])
        end

        -- [SF-79] Restore the positional pH metadata (seed + remainders). The report
        -- stays absent until re-derived from the pH map, so a persisted placeholder
        -- can never present as current local soil.
        if type(self._phLoadFieldXML) == "function" then
            self:_phLoadFieldXML(xmlFile, fieldKey, self.fieldData[fieldId])
        end
        -- [SF-79 3.B] Freeze the pre-migration scalar from an UNMARKED save, once.
        if type(self._phFreezeSeedFromLoad) == "function" then
            self:_phFreezeSeedFromLoad(self.fieldData[fieldId], sf79Marked)
        end
        -- [SF-73] An unmarked save freezes its N/P/K baseline from these loaded
        -- scalars; a marked one keeps only a valid stored set.
        if TargetApplication then
            TargetApplication.applyLoadedBaseline(self.fieldData[fieldId], sf73Marked, {
                N = getXMLFloat(xmlFile, fieldKey .. "#sf73BaseN"),
                P = getXMLFloat(xmlFile, fieldKey .. "#sf73BaseP"),
                K = getXMLFloat(xmlFile, fieldKey .. "#sf73BaseK"),
            })
        end

        -- Load daily application throttles
        self.herbicideAppliedDay[fieldId] = getXMLInt(xmlFile, fieldKey .. "#herbicideAppliedDay") or 0
        self.insecticideAppliedDay[fieldId] = getXMLInt(xmlFile, fieldKey .. "#insecticideAppliedDay") or 0
        self.fungicideAppliedDay[fieldId] = getXMLInt(xmlFile, fieldKey .. "#fungicideAppliedDay") or 0

        -- Load per-area zone cells
        local zi = 0
        while true do
            local zk = string.format("%s.zone(%d)", fieldKey, zi)
            local cellKey = getXMLString(xmlFile, zk .. "#key")
            if not cellKey then break end
            self.fieldData[fieldId].zoneData[cellKey] = {
                N  = getXMLFloat(xmlFile, zk .. "#N")  or 0,
                P  = getXMLFloat(xmlFile, zk .. "#P")  or 0,
                K  = getXMLFloat(xmlFile, zk .. "#K")  or 0,
                pH = getXMLFloat(xmlFile, zk .. "#pH") or 6.0,
                OM = getXMLFloat(xmlFile, zk .. "#OM") or 0,
                weedPressure = getXMLFloat(xmlFile, zk .. "#WP") or 0,
                pestPressure = getXMLFloat(xmlFile, zk .. "#PP") or 0,
                diseasePressure = getXMLFloat(xmlFile, zk .. "#DP") or 0,
                compaction = getXMLFloat(xmlFile, zk .. "#CP") or 0,
            }
            zi = zi + 1
        end

        for _,cap in ipairs({
            {kind="insecticide",prefix="chemicalInsecticide"},
            {kind="fungicide",prefix="chemicalFungicide"},
        }) do
            local dayKey=fieldKey.."#"..cap.prefix.."Day"
            local amountKey=fieldKey.."#"..cap.prefix.."Applied"
            local day,amount=getXMLInt(xmlFile,dayKey),getXMLFloat(xmlFile,amountKey)
            local present=day~=nil or amount~=nil
            if type(hasXMLProperty)=="function" then
                local okDay,hasDay=pcall(hasXMLProperty,xmlFile,dayKey)
                local okAmount,hasAmount=pcall(hasXMLProperty,xmlFile,amountKey)
                if not okDay or not okAmount or type(hasDay)~="boolean" or type(hasAmount)~="boolean" then
                    self._chemicalDailyCapInvalid=true
                else present=present or hasDay==true or hasAmount==true end
            else
                self._chemicalDailyCapInvalid=true
            end
            self:_restoreChemicalDailyCap(fieldId,cap.kind,day,amount,present)
        end

        -- Shared post-read finalization: fieldArea refresh (#475/#476), daily
        -- coverage restore (#640/#608), empty->nil, disease severity, and the
        -- compaction-sum rebuild from per-cell zoneData (#656). Same helper the
        -- StateLedger table-load path uses, so the two loaders can never drift.
        self:_finalizeLoadedField(fieldId, self.fieldData[fieldId])

        index = index + 1
    end

    self:info("Loaded data for %d fields", index)
    self:_endF66ResistanceRelief()
    -- GRLE minimap heatmap is populated per-pixel by sprayer events (updatePixelForField).
    -- Bulk AABB seeding at load would paint field bounding boxes onto the terrain texture,
    -- creating rectangular blobs that ignore field polygon shapes.  The SoilLayerInstaller
    -- creates blank (all-zero) GRLE files; zero pixels are transparent in the DMV overlay,
    -- so the minimap correctly starts blank and fills in as the player actually sprays.

    -- Re-broadcast after load so clients that were connected during a
    -- save/load cycle get up-to-date values immediately.
    if not detached and self._fieldScanState ~= "WAITING_FOR_LOAD"
        and g_server and g_currentMission and g_currentMission.missionDynamicInfo
        and g_currentMission.missionDynamicInfo.isMultiplayer then
        self:broadcastAllFieldData()
    end
    local roster
    local save = SoilFineGridSave
    if reachedRosterEnd and save and save.captureLegacyRoster then
        -- New writers may include a cardinality witness. Older originals
        -- establish their end without it, using the indexed element probe.
        local countKey = key .. "#fieldCount"
        local checked, countPresent = pcall(hasXMLProperty, xmlFile, countKey)
        local read, declared = pcall(getXMLInt, xmlFile, countKey)
        if checked and read and (countPresent == false and declared == nil or countPresent == true and declared == index) then
            roster = save.captureLegacyRoster(loadedFields, appliedRows)
        end
    end
    return index, loadedFields, roster
end

function SoilFertilitySystem:loadFromXMLFile(xmlFile, key)
    -- Legacy-only builds retain their original lifecycle when no fine owner is installed.
    if SoilFineGridSave == nil and self.fineGridRegistry == nil then
        do
    -- loadXMLFile returns 0 when it cannot load the file, and 0 is true in Lua. A bad
    -- handle must not reach the reset below: it would erase every field in memory.
    if xmlFile == nil or xmlFile == 0 then return end

    local defaults = SoilConstants.FIELD_DEFAULTS
    self.fieldData = {}
    local index = 0

    -- Restore the daily-update day (see saveToXMLFile). Default to the CURRENT day when the
    -- attribute is absent (saves written before 2.4.3.0) so loading an older save does not
    -- fire one stray daily tick on the first load after updating (#665).
    local _curDay = (g_currentMission and g_currentMission.environment
                     and g_currentMission.environment.currentDay) or 0
    self.lastUpdateDay = getXMLInt(xmlFile, key .. "#lastUpdateDay") or _curDay
    self:_beginF66ResistanceRelief((getXMLInt(xmlFile, key .. "#f66ResistanceReset") or 0) == 1)
    -- [SF-79] The positional pH schema marker, read once. Its one reader is the
    -- per-field seed freeze below (_phFreezeSeedFromLoad): an unmarked save proves
    -- its #pH predates the contract. It gates nothing else.
    local sf79Marked = (getXMLInt(xmlFile, key .. "#sf79PHSchema") or 0) == 1
    -- [SF-73] The unknown-N/P/K marker, with one reader: the per-field baseline
    -- rule below (TargetApplication.applyLoadedBaseline).
    local sf73Marked = (getXMLInt(xmlFile, key .. "#sf73UnknownNPK") or 0) == 1
    if self.frozenGround ~= nil then self.frozenGround:loadXML(xmlFile, key) end  -- #1177

    -- OM-213 organic premium provenance ledger (absent on older saves = empty).
    if g_SoilFertilityManager and g_SoilFertilityManager.organic then
        g_SoilFertilityManager.organic:loadFractionsXML(xmlFile, key)
    end

    while true do
        local fieldKey = string.format("%s.field(%d)", key, index)
        local fieldId = getXMLInt(xmlFile, fieldKey .. "#id")

        if not fieldId then break end

        self.fieldData[fieldId] = {
            fieldArea = getXMLFloat(xmlFile, fieldKey .. "#fieldArea") or 1.0,
            nitrogen = math.max(0, math.min(100, getXMLFloat(xmlFile, fieldKey .. "#nitrogen") or defaults.nitrogen)),
            phosphorus = math.max(0, math.min(100, getXMLFloat(xmlFile, fieldKey .. "#phosphorus") or defaults.phosphorus)),
            potassium = math.max(0, math.min(100, getXMLFloat(xmlFile, fieldKey .. "#potassium") or defaults.potassium)),
            organicMatter = math.max(0, math.min(10, getXMLFloat(xmlFile, fieldKey .. "#organicMatter") or defaults.organicMatter)),
            pH = math.max(5.0, math.min(8.5, getXMLFloat(xmlFile, fieldKey .. "#pH") or defaults.pH)),
            lastCrop = getXMLString(xmlFile, fieldKey .. "#lastCrop"),
            lastCrop2 = getXMLString(xmlFile, fieldKey .. "#lastCrop2"),
            lastCrop3 = getXMLString(xmlFile, fieldKey .. "#lastCrop3"),
            sownCrop = getXMLString(xmlFile, fieldKey .. "#sownCrop"),
            plannedCrop = getXMLString(xmlFile, fieldKey .. "#plannedCrop"),         -- #1197
            plannedByFarmId = getXMLInt(xmlFile, fieldKey .. "#plannedByFarmId"),    -- #1197
            rotationBonusDaysLeft = getXMLInt(xmlFile, fieldKey .. "#rotationBonusDaysLeft") or 0,
            lastHarvest = getXMLInt(xmlFile, fieldKey .. "#lastHarvest") or 0,
            tilledSinceHarvest = (getXMLInt(xmlFile, fieldKey .. "#tilledSinceHarvest") or 0) == 1,  -- #738
            noTillActive = (getXMLInt(xmlFile, fieldKey .. "#noTillActive") or 0) == 1,               -- #738
            fertilizerApplied = getXMLFloat(xmlFile, fieldKey .. "#fertilizerApplied") or 0,
            weedPressure = getXMLFloat(xmlFile, fieldKey .. "#weedPressure") or 0,
            herbicideDaysLeft = getXMLInt(xmlFile, fieldKey .. "#herbicideDaysLeft") or 0,
            pestPressure = getXMLFloat(xmlFile, fieldKey .. "#pestPressure") or 0,
            insecticideDaysLeft = getXMLInt(xmlFile, fieldKey .. "#insecticideDaysLeft") or 0,
            diseasePressure = getXMLFloat(xmlFile, fieldKey .. "#diseasePressure") or 0,
            fungicideDaysLeft = getXMLInt(xmlFile, fieldKey .. "#fungicideDaysLeft") or 0,
            activeDisease = getXMLString(xmlFile, fieldKey .. "#activeDisease"),
            activeDiseaseSeverity = 1.0,
            diseaseDiscovered = (getXMLInt(xmlFile, fieldKey .. "#diseaseDiscovered") or 0) == 1,
            -- CD-11 durable scout bit, three states on load. Present 1/0 is the truth as
            -- saved. ABSENT is a save from before the key existed: a field that was already
            -- scouted then (diseaseDiscovered saved as 1) seeds true so its resistance
            -- history does not go dark on upgrade; every other absence is false. This is
            -- deliberately NOT `or false`, which would collapse absent and false together
            -- and lose the seed.
            fieldEverScouted = (function()
                local v = getXMLInt(xmlFile, fieldKey .. "#fieldEverScouted")
                if v ~= nil then return v == 1 end
                return (getXMLInt(xmlFile, fieldKey .. "#diseaseDiscovered") or 0) == 1
            end)(),
            lastFungicide = getXMLString(xmlFile, fieldKey .. "#lastFungicide"),
            hybridBlockedUntilDay = getXMLInt(xmlFile, fieldKey .. "#hybridBlockedUntilDay"),
            nLeachMult = getXMLFloat(xmlFile, fieldKey .. "#nLeachMult"),   --
            -- CD-9: Deserialize per-MOA resistance from comma-separated mode:score pairs
            resistance = (function()
                local rt = {}
                local raw = getXMLString(xmlFile, fieldKey .. "#resistance")
                if raw then
                    for part in raw:gmatch("([^,]+)") do
                        local mode, score = part:match("^(.+):([%d.]+)$")
                        if mode and score then rt[mode] = tonumber(score) or 0 end
                    end
                end
                return rt
            end)(),
            dryDayCount = getXMLInt(xmlFile, fieldKey .. "#dryDayCount") or 0,
            burnDaysLeft = getXMLInt(xmlFile, fieldKey .. "#burnDaysLeft") or 0,
            amendBurnPenalty = getXMLFloat(xmlFile, fieldKey .. "#amendBurnPenalty") or nil,
            frozenYieldModifier  = getXMLFloat(xmlFile, fieldKey .. "#frozenYieldModifier") or nil,
            frozenYieldFruitType = getXMLInt(xmlFile, fieldKey .. "#frozenYieldFruitType") or nil,
            zoneYieldCaptureReady = (getXMLBool(xmlFile, fieldKey .. "#zoneYieldCaptureReady") == true) or nil,
            pestHarvestResetDone = (getXMLBool(xmlFile, fieldKey .. "#pestHarvestResetDone") == true) or nil,
            -- RSF-741 item 10: absent or invalid keys load as no record (vanilla).
            harvestUnderwriteProvenance = (HarvestContractUnderwrite ~= nil
                and type(HarvestContractUnderwrite.loadRecordXML) == "function")
                and HarvestContractUnderwrite.loadRecordXML(xmlFile, fieldKey) or nil,
            coverageFraction = getXMLFloat(xmlFile, fieldKey .. "#coverageFraction") or 0,
            lastAlertSeason = getXMLInt(xmlFile, fieldKey .. "#lastAlertSeason") or nil,
            compaction = 0,
            compactionSaved = getXMLFloat(xmlFile, fieldKey .. "#compaction"),
            compactionCells = {},
            compactionSum = 0,
            compactionTotalCells = 0,
            initialized = true,
            nutrientBuffer = {},
            zoneData = {},
            coveredAreaHa = 0,        -- restored below from coverageFraction × fieldArea
            dailyCoverageCells = {},
            sessionCoverageHa = 0,    -- restored below
            sessionCoverageFraction = 0,
            sessionCoverageCells = {},
            sessionLastProduct = nil,
        }
        -- An old soilData.xml has no attribute: the flag stays nil.
        local historyShifted = getXMLInt(xmlFile, fieldKey .. "#historyShiftedThisCycle")
        if historyShifted ~= nil then
            self.fieldData[fieldId].historyShiftedThisCycle = (historyShifted == 1)
        end
        local historyCycleCrop = getXMLString(xmlFile, fieldKey .. "#historyCycleCrop")
        if historyCycleCrop ~= nil and historyCycleCrop ~= "" then
            self.fieldData[fieldId].historyCycleCrop = historyCycleCrop
        end
        local historyCycleSowDay = getXMLInt(xmlFile, fieldKey .. "#historyCycleSowDay")
        if historyCycleSowDay ~= nil then
            self.fieldData[fieldId].historyCycleSowDay = historyCycleSowDay
        end
        -- #1210: the shared host state (src/carry/HostStep.lua).
        self:_hostLoadXML(xmlFile, fieldKey, self.fieldData[fieldId])
        self:_diseaseCarryLoadXML(xmlFile, fieldKey, self.fieldData[fieldId])
        local legumeCreditHa = getXMLFloat(xmlFile, fieldKey .. "#legumeCreditHa")
        if legumeCreditHa ~= nil then
            self.fieldData[fieldId].legumeCreditHa = math.max(0, legumeCreditHa)
        end
        local legumeCreditRate = getXMLFloat(xmlFile, fieldKey .. "#legumeCreditRate")
        if legumeCreditRate ~= nil then
            self.fieldData[fieldId].legumeCreditRate = math.max(0, legumeCreditRate)
        end

        -- Organic certification state (leaves the field conventional if absent)
        if g_SoilFertilityManager and g_SoilFertilityManager.organic then
            g_SoilFertilityManager.organic:loadFieldState(xmlFile, fieldKey, self.fieldData[fieldId])
        end

        -- [SF-79] Restore the positional pH metadata (seed + remainders). The report
        -- stays absent until re-derived from the pH map, so a persisted placeholder
        -- can never present as current local soil.
        if type(self._phLoadFieldXML) == "function" then
            self:_phLoadFieldXML(xmlFile, fieldKey, self.fieldData[fieldId])
        end
        -- [SF-79 3.B] Freeze the pre-migration scalar from an UNMARKED save, once.
        if type(self._phFreezeSeedFromLoad) == "function" then
            self:_phFreezeSeedFromLoad(self.fieldData[fieldId], sf79Marked)
        end
        -- [SF-73] An unmarked save freezes its N/P/K baseline from these loaded
        -- scalars; a marked one keeps only a valid stored set.
        if TargetApplication then
            TargetApplication.applyLoadedBaseline(self.fieldData[fieldId], sf73Marked, {
                N = getXMLFloat(xmlFile, fieldKey .. "#sf73BaseN"),
                P = getXMLFloat(xmlFile, fieldKey .. "#sf73BaseP"),
                K = getXMLFloat(xmlFile, fieldKey .. "#sf73BaseK"),
            })
        end

        -- Load daily application throttles
        self.herbicideAppliedDay[fieldId] = getXMLInt(xmlFile, fieldKey .. "#herbicideAppliedDay") or 0
        self.insecticideAppliedDay[fieldId] = getXMLInt(xmlFile, fieldKey .. "#insecticideAppliedDay") or 0
        self.fungicideAppliedDay[fieldId] = getXMLInt(xmlFile, fieldKey .. "#fungicideAppliedDay") or 0

        -- Load per-area zone cells
        self:_readZoneCellsXML(xmlFile, fieldKey, self.fieldData[fieldId].zoneData)

        -- Shared post-read finalization: fieldArea refresh (#475/#476), daily
        -- coverage restore (#640/#608), empty->nil, disease severity, and the
        -- compaction-sum rebuild from per-cell zoneData (#656). Same helper the
        -- StateLedger table-load path uses, so the two loaders can never drift.
        self:_finalizeLoadedField(fieldId, self.fieldData[fieldId])

        index = index + 1
    end

    self:info("Loaded data for %d fields", index)
    self:_endF66ResistanceRelief()
    -- GRLE minimap heatmap is populated per-pixel by sprayer events (updatePixelForField).
    -- Bulk AABB seeding at load would paint field bounding boxes onto the terrain texture,
    -- creating rectangular blobs that ignore field polygon shapes.  The SoilLayerInstaller
    -- creates blank (all-zero) GRLE files; zero pixels are transparent in the DMV overlay,
    -- so the minimap correctly starts blank and fills in as the player actually sprays.

    -- Re-broadcast after load so clients that were connected during a
    -- save/load cycle get up-to-date values immediately.
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo
       and g_currentMission.missionDynamicInfo.isMultiplayer then
        self:broadcastAllFieldData()
    end

        end
        return
    end
    return loadSoilXMLState(self, xmlFile, key, false)
end

-- Decode only the authenticated standalone reader's private raw image.
-- The ordinary scalar path still applies immediately. This path constructs a
-- separate state table so an invalid roster or late refusal cannot publish
-- half a career or broadcast provisional field values to joined players.
function SoilFertilitySystem:decodeStandaloneScalarXML(xmlFile)
    local key, save = "soilData", SoilFineGridSave
    if not xmlFile or xmlFile == 0 or type(getXMLNumOfElements) ~= "function"
        or type(hasXMLProperty) ~= "function" or type(save) ~= "table"
        or type(save.isLegacyRosterCurrent) ~= "function" then return nil, "SCALAR_ROSTER_UNVERIFIED" end
    local declared = getXMLInt(xmlFile, key .. "#fieldCount")
    if type(declared) ~= "number" or declared < 0 or declared > 2147483647 or declared % 1 ~= 0
        or hasXMLProperty(xmlFile, key) ~= true
        or getXMLNumOfElements(xmlFile, key .. ".field") ~= declared then
        return nil, "SCALAR_ROSTER_UNVERIFIED"
    end
    local candidate = setmetatable({ fieldData = {}, valueMaps = self.valueMaps,
        herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
        frozenGround = self.frozenGround ~= nil and FrozenGround ~= nil and FrozenGround.new() or nil,
    }, SoilFertilitySystem_mt)
    local count, rows, roster = loadSoilXMLState(candidate, xmlFile, key, true)
    if count ~= declared or candidate.fieldData ~= rows
        or save ~= SoilFineGridSave or not save.isLegacyRosterCurrent(roster, rows, count) then
        return nil, "SCALAR_ROSTER_UNVERIFIED"
    end
    -- Read auxiliary metadata from the same private image. Live import can
    -- flush contract catch-up or classify/write map layers, so it belongs
    -- after career election and is never called by this decoder.
    candidate.fieldSentry = FieldSentry_API and FieldSentry_API.readStateXML(xmlFile, key .. ".fieldSentry")
    candidate.growthCredit = GrowthCredit and GrowthCredit.readStateXML(xmlFile, key .. ".growthCredit")
    candidate.growthBlock = GrowthBlock and GrowthBlock.readStateXML(xmlFile, key .. ".growthBlock")
    candidate.zoneYield = ZoneYield and ZoneYield.readStateXML(xmlFile, key .. ".zoneYield")
    candidate.cd15Disease = CD15Save and CD15Save.readHeaderXML(xmlFile, CD15Save.HEADER_KEY)
    candidate.lastSeenVersion = getXMLString(xmlFile, key .. "#lastSeenVersion") or ""
    candidate.valueMaps = nil
    if candidate.frozenGround ~= nil then candidate.frozenGround = candidate.frozenGround:toTable() end
    return setmetatable(candidate, nil)
end

-- =========================================================
-- StateLedger table round-trip (delegate-when-present, #bedrock)
-- =========================================================
-- SoilFertilizer ships standalone, so soilData.xml stays the fallback/safety
-- copy. When FS25_StateLedger is installed it becomes the load source of truth
-- via these plain-table serializers. Both load paths (soilData.xml and the
-- ledger table) funnel through _finalizeLoadedField so their post-read fixups
-- can never diverge.

-- Shared post-read finalization for one field, format-agnostic. Runs after the
-- raw scalars + zoneData are in place. Preserves the exact ordering the XML
-- loader always used: coverage restore uses the SAVED fieldArea, THEN fieldArea
-- is refreshed from the farmland, THEN compaction is rebuilt from that area.
--- F66 RELIEF: arm (or stand down) the one-time resistance reset for this load.
---
--- CD-9 shipped 2026-07-29 with a resistance build that counted every boom section as a
--- full application, so a mode saturated inside the first second of the first pass. The
--- meter landed 2026-08-01 (b60677f8), but the damage is PERSISTED -- fields sit pegged at
--- the ceiling, and at DECAY_MONTHLY that is roughly a year of game time to clear.
---
--- RULED (Arissani, 2026-08-01): the player never made that choice, the bug did, so the
--- fields should not stay burned. Shape ruled the same day: clear rather than
--- rescale. Rescaling sounds gentler but the inflation factor is UNKNOWABLE -- it depended
--- on boom width and framerate -- so any divisor would be invented. And only ~3 days
--- separate the two builds, in which honest accrual could reach at most a pass or two out
--- of ten. A wrong number is worse than a clean slate.
---
--- Runs from _finalizeLoadedField, which BOTH load paths funnel through, so the XML and
--- StateLedger saves cannot diverge. The marker is written on every save from here on, so
--- this can never fire twice on the same save.
---@param alreadyDone boolean   true when the save carries the marker
function SoilFertilitySystem:_beginF66ResistanceRelief(alreadyDone)
    self._f66ReliefPending = not alreadyDone
    self._f66ReliefCleared = 0
end

--- Log the outcome once, after a load has finished walking its fields.
function SoilFertilitySystem:_endF66ResistanceRelief()
    if not self._f66ReliefPending then return end
    self._f66ReliefPending = false
    if (self._f66ReliefCleared or 0) > 0 then
        self:info("F66 relief: cleared stored fungicide resistance on %d field(s). "
            .. "Those scores were inflated by the pre-2026-08-01 meter defect, not earned. "
            .. "Resistance now builds correctly at one application per full-rate pass.",
            self._f66ReliefCleared)
    end
end

function SoilFertilitySystem:_finalizeLoadedField(fieldId, f)
    if type(f) ~= "table" then return end

    -- F66 relief (see _beginF66ResistanceRelief). One-time, both load paths.
    -- RSF-F237: a relieved field also drops its durable scout bit. The classifier
    -- reads a revealed field with no score as WORKING, so zeroed scores behind an
    -- open gate would tell the farmer a burned mode is fine. Clearing the bit here,
    -- before any encode or broadcast, makes the field read UNKNOWN until it is
    -- scouted again. diseaseDiscovered is not touched: disease identity is a
    -- different question from resistance history.
    if self._f66ReliefPending and type(f.resistance) == "table" and next(f.resistance) ~= nil then
        f.resistance = {}
        f.fieldEverScouted = false
        self._f66ReliefCleared = (self._f66ReliefCleared or 0) + 1
    end

    -- Restore DAILY coverage area from the saved fraction (saved fieldArea,
    -- before the farmland refresh below). Session coverage stays 0 on purpose
    -- (#640/#608).
    f.coveredAreaHa = (f.coverageFraction or 0) * (f.fieldArea or 1.0)

    -- Refresh fieldArea - prefer the crop polygon area so Pass% uses the right
    -- denominator; fall back to farmland area (#475/#476).
    if g_farmlandManager then
        local farmlandObj = g_farmlandManager:getFarmlandById(fieldId)
        if farmlandObj and farmlandObj.areaInHa and farmlandObj.areaInHa > 0 then
            local bestArea = farmlandObj.areaInHa
            if g_fieldManager and g_fieldManager.fields then
                for _, fld in ipairs(g_fieldManager.fields) do
                    if fld and fld.farmland and fld.farmland.id == fieldId then
                        local ca = fld.areaHa
                        if ca and math.abs(ca - 1.0) > 0.05 and ca <= farmlandObj.areaInHa + 0.1 then
                            bestArea = ca
                            break
                        end
                    end
                end
            end
            f.fieldArea = bestArea
        end
    end

    -- Empty strings -> nil (a "" sownCrop would hide the real crop via the
    -- `sownCrop or lastCrop` fallback right after a reload).
    if f.lastCrop  == "" then f.lastCrop  = nil end
    if f.lastCrop2 == "" then f.lastCrop2 = nil end
    if f.lastCrop3 == "" then f.lastCrop3 = nil end
    if f.sownCrop  == "" then f.sownCrop  = nil end
    -- #1197: a stored plan must be a plannable crop of a real farm, else none (both load paths).
    -- The owner and the map are judged by the sweep at the first update.
    if PlannedCrop ~= nil then
        PlannedCrop.applyToField(f, f.plannedCrop, f.plannedByFarmId)
    else
        f.plannedCrop, f.plannedByFarmId = nil, nil
    end

    -- Named disease: empty -> nil, and rebuild the cached yield severity.
    if f.activeDisease == "" then f.activeDisease = nil end
    if f.lastFungicide == "" then f.lastFungicide = nil end
    if f.activeDisease and SoilDiseaseSystem then
        f.activeDiseaseSeverity = SoilDiseaseSystem.yieldSeverity(f.activeDisease)
    end

    -- #1210: a field with no carry clock (a save from before the host step) starts it now.
    self:_hostFinalizeLoaded(f)

    -- Compaction lives on the 2 m map; the saved field average is the scalar, and
    -- the running sum is rebuilt on the 2 m pixel total. A save without the average
    -- (older than the attribute) falls back to the 10 m zone cells (#656).
    local zone = SoilConstants.ZONE
    local maxC = (SoilConstants.COMPACTION and SoilConstants.COMPACTION.MAX_COMPACTION) or 100.0
    local avg = f.compactionSaved
    f.compactionSaved = nil
    if avg == nil then
        local compSum = 0
        if f.zoneData then
            for _, cell in pairs(f.zoneData) do
                compSum = compSum + (cell.compaction or 0)
            end
        end
        local cells10 = math.max(1, math.ceil((f.fieldArea or 1.0) / zone.CELL_AREA_HA))
        avg = compSum / cells10
    end
    f.compaction           = math.min(maxC, math.max(0, avg))
    f.compactionTotalCells = self:_compactionTotalPixels(f)
    f.compactionSum        = f.compaction * f.compactionTotalCells
end

-- #1275 (R-149): the zone cells of one field travel in the ledger block as ONE string, not as
-- one XML element per number (the ledger writes every key of a table as its own element, about
-- 110,000 elements per save on a full map). Cell: key then nine numbers, "," between values, and
-- every cell ends with ";" so a string that was cut short is told apart by its last character.
-- Numbers are written with %.17g so the round trip is exact; a non-finite
-- number is written as 0, the same rule StateLedgerXML applies. The count is stored beside the
-- string and checked on read. A key the string cannot carry (a ";", a ",", a control character,
-- a non-string, empty) makes packZoneCells return nil, and that field keeps the old zoneData shape.
SoilFertilitySystem.ZONE_PACK_FORMAT = 1

local function packZoneNumber(v, default)
    local n = tonumber(v)
    if n == nil then n = default end
    if n ~= n or n == math.huge or n == -math.huge then n = 0 end
    return string.format("%.17g", n)
end

---@param zoneData table cellKey -> cell
---@return string|nil packed, number|nil count   nil when a key cannot be carried
function SoilFertilitySystem.packZoneCells(zoneData)
    local parts, n = {}, 0
    for cellKey, cell in pairs(zoneData) do
        if type(cellKey) ~= "string" or cellKey == "" or type(cell) ~= "table"
           or string.find(cellKey, "[;,%c]") ~= nil then
            return nil, nil
        end
        n = n + 1
        parts[n] = cellKey
            .. "," .. packZoneNumber(cell.N, 0)
            .. "," .. packZoneNumber(cell.P, 0)
            .. "," .. packZoneNumber(cell.K, 0)
            .. "," .. packZoneNumber(cell.pH, 6.0)
            .. "," .. packZoneNumber(cell.OM, 0)
            .. "," .. packZoneNumber(cell.weedPressure, 0)
            .. "," .. packZoneNumber(cell.pestPressure, 0)
            .. "," .. packZoneNumber(cell.diseasePressure, 0)
            .. "," .. packZoneNumber(cell.compaction, 0)
    end
    if n == 0 then return "", 0 end
    return table.concat(parts, ";") .. ";", n
end

---@param packed any the zonePacked string of one field
---@param expectedCount any the zonePackedCount stored beside it
---@return table|nil cells, string|nil reason   nil plus a reason when the string cannot be trusted
function SoilFertilitySystem.unpackZoneCells(packed, expectedCount)
    if type(packed) ~= "string" then return nil, "not a string" end
    if type(expectedCount) ~= "number" or expectedCount ~= expectedCount
       or expectedCount < 0 or expectedCount ~= math.floor(expectedCount) then
        return nil, "no valid cell count"
    end
    -- Every written cell ends with ";", so a string cut anywhere, inside a number too, fails here.
    if packed ~= "" and string.sub(packed, -1) ~= ";" then return nil, "the string is cut short" end
    local cells, n = {}, 0
    for cellStr in string.gmatch(packed, "[^;]+") do
        local tok, nt = {}, 0
        for t in string.gmatch(cellStr, "[^,]+") do
            nt = nt + 1
            tok[nt] = t
        end
        if nt ~= 10 then return nil, "a cell has " .. nt .. " values, not 10" end
        local key = tok[1]
        if cells[key] ~= nil then return nil, "a cell key appears twice" end
        local v = {}
        for i = 2, 10 do
            local x = tonumber(tok[i])
            if x == nil or x ~= x or x == math.huge or x == -math.huge then
                return nil, "a value is not a finite number"
            end
            v[i] = x
        end
        cells[key] = {
            N = v[2], P = v[3], K = v[4], pH = v[5], OM = v[6],
            weedPressure = v[7], pestPressure = v[8], diseasePressure = v[9], compaction = v[10],
        }
        n = n + 1
    end
    if n ~= expectedCount then return nil, "read " .. n .. " cells, expected " .. tostring(expectedCount) end
    return cells
end

-- #738: both ledger paths write explicit booleans like the XML writer.
local function saveTillageFlags(e, field)
    e.tilledSinceHarvest = field.tilledSinceHarvest == true
    e.noTillActive       = field.noTillActive == true
end

-- Missing or malformed flags in older blocks stay unset.
local function loadTillageFlags(f, e)
    if type(e.tilledSinceHarvest) == "boolean" then f.tilledSinceHarvest = e.tilledSinceHarvest end
    if type(e.noTillActive) == "boolean" then f.noTillActive = e.noTillActive end
end

-- Build a plain Lua table snapshot of all persisted soil state. Mirrors exactly
-- the fields saveToXMLFile writes (same defaults, same "frozen-yield-only-when-
-- live" and "organic-only-when-present" rules), so a ledger save equals an XML
-- save. StateLedger's serializer round-trips arbitrary nested tables.
function SoilFertilitySystem:getSoilStateTable()
    -- Legacy-only builds retain their original lifecycle when no fine owner is installed.
    if SoilFineGridSave == nil and self.fineGridRegistry == nil then
        do
    local defaults = SoilConstants.FIELD_DEFAULTS
    -- [SF-79] sf79PHSchema mirrors the XML root marker, so a ledger restore makes
    -- the same seed-freeze decision an XML load makes.
    -- [SF-73] sf73UnknownNPK mirrors the XML root marker the same way.
    local out = { lastUpdateDay = self.lastUpdateDay or 0, f66ResistanceReset = 1, sf79PHSchema = 1,
                  sf73UnknownNPK = 1, fields = {} }
    if self.frozenGround ~= nil then out.frozenGround = self.frozenGround:toTable() end  -- #1177
    if type(self.fieldData) ~= "table" then return out end

    for fieldId, field in pairs(self.fieldData) do
        if type(field) == "table" then
            local e = {
                fieldArea             = field.fieldArea or 1.0,
                nitrogen              = field.nitrogen or defaults.nitrogen,
                phosphorus            = field.phosphorus or defaults.phosphorus,
                potassium             = field.potassium or defaults.potassium,
                organicMatter         = field.organicMatter or defaults.organicMatter,
                pH                    = field.pH or defaults.pH,
                lastCrop              = field.lastCrop or "",
                lastCrop2             = field.lastCrop2 or "",
                lastCrop3             = field.lastCrop3 or "",
                sownCrop              = field.sownCrop or "",
                plannedCrop           = field.plannedCrop or "",         -- #1197
                plannedByFarmId       = field.plannedByFarmId or 0,      -- #1197
                rotationBonusDaysLeft = field.rotationBonusDaysLeft or 0,
                lastHarvest           = field.lastHarvest or 0,
                fertilizerApplied     = field.fertilizerApplied or 0,
                weedPressure          = field.weedPressure or 0,
                herbicideDaysLeft     = field.herbicideDaysLeft or 0,
                pestPressure          = field.pestPressure or 0,
                insecticideDaysLeft   = field.insecticideDaysLeft or 0,
                diseasePressure       = field.diseasePressure or 0,
                fungicideDaysLeft     = field.fungicideDaysLeft or 0,
                activeDisease         = field.activeDisease or "",
                diseaseDiscovered     = field.diseaseDiscovered or false,
                fieldEverScouted      = field.fieldEverScouted == true,   -- CD-11 durable scout bit
                lastFungicide         = field.lastFungicide or "",
                hybridBlockedUntilDay = field.hybridBlockedUntilDay,   -- CD-10 re-onset cooldown
                dryDayCount           = field.dryDayCount or 0,
                burnDaysLeft          = field.burnDaysLeft or 0,
                lastAlertSeason       = field.lastAlertSeason or 0,
                coverageFraction      = field.coverageFraction or 0,
                compaction            = field.compaction or 0,
                amendBurnPenalty      = field.amendBurnPenalty or 0,
                herbicideAppliedDay   = self.herbicideAppliedDay[fieldId] or 0,
                insecticideAppliedDay = self.insecticideAppliedDay[fieldId] or 0,
                fungicideAppliedDay   = self.fungicideAppliedDay[fieldId] or 0,
            }
            -- CD-9: Per-MOA resistance scores (saved only when populated).
            if field.resistance and next(field.resistance) then
                local rt = {}
                for mode, val in pairs(field.resistance) do
                    if val > 0 then rt[mode] = val end
                end
                if next(rt) then e.resistance = rt end
            end
            saveTillageFlags(e, field)
            -- Frozen yield only while a freeze is live (matches XML save).
            if field.frozenYieldModifier and field.frozenYieldFruitType then
                e.frozenYieldModifier  = field.frozenYieldModifier
                e.frozenYieldFruitType = field.frozenYieldFruitType
            end
            -- SF-14 capture-ready marker (matches XML save).
            if field.zoneYieldCaptureReady == true then
                e.zoneYieldCaptureReady = true
            end
            -- Pest harvest reset of this crop cycle done (matches XML save).
            if field.pestHarvestResetDone == true then
                e.pestHarvestResetDone = true
            end
            -- RSF-741 item 10: the harvest-underwrite record (matches the XML save).
            if HarvestContractUnderwrite ~= nil and type(HarvestContractUnderwrite.recordToFlat) == "function" then
                HarvestContractUnderwrite.recordToFlat(field.harvestUnderwriteProvenance, e)
            end
            -- [SF-79] Positional pH metadata (matches XML save).
            if type(field._phSeedScalar) == "number" then
                e.sf79PHSeed = field._phSeedScalar
            end
            -- [SF-73] The frozen N/P/K baselines (matches XML save).
            local b73 = self:sf73BaselineForSave(field)
            if b73 ~= nil then
                e.sf73BaseN, e.sf73BaseP, e.sf73BaseK = b73.N, b73.P, b73.K
            end
            if field._phPending and #field._phPending > 0 then
                local pt = {}
                for i, p in ipairs(field._phPending) do
                    pt[i] = { cause = p.cause, kind = p.kind, amount = p.amount, domainKey = p.domainKey }
                end
                e.sf79PHPending = pt
            end
            -- The crop-cycle flag (matches XML save); nil is left out.
            if type(field.historyShiftedThisCycle) == "boolean" then
                e.historyShiftedThisCycle = field.historyShiftedThisCycle
            end
            if type(field.historyCycleCrop) == "string" then
                e.historyCycleCrop = field.historyCycleCrop
            end
            if type(field.legumeCreditHa) == "number" then
                e.legumeCreditHa = field.legumeCreditHa
            end
            if type(field.legumeCreditRate) == "number" then
                e.legumeCreditRate = field.legumeCreditRate
            end
            if type(field.historyCycleSowDay) == "number" then
                e.historyCycleSowDay = field.historyCycleSowDay
            end
            -- #1210: the shared host state (same keys as the XML save).
            self:_hostToTable(field, e)
            self:_diseaseCarryToTable(field, e)
            -- Organic certification sub-table (only when present).
            if field.organic then
                e.organic = {
                    state        = field.organic.state,
                    startDay     = field.organic.startDay or 0,
                    certifiedDay = field.organic.certifiedDay or 0,
                    breaches     = field.organic.breaches or 0,
                }
            end
            -- Per-area zone cells (#1275, R-149): one string per field in zonePacked. Only a
            -- field with a cell key the string cannot carry keeps the old zoneData table.
            if field.zoneData then
                local packed, packedCount = SoilFertilitySystem.packZoneCells(field.zoneData)
                if packed == nil then
                    local zt = {}
                    for cellKey, cell in pairs(field.zoneData) do
                        zt[cellKey] = {
                            N = cell.N or 0, P = cell.P or 0, K = cell.K or 0,
                            pH = cell.pH or 6.0, OM = cell.OM or 0,
                            weedPressure    = cell.weedPressure or 0,
                            pestPressure    = cell.pestPressure or 0,
                            diseasePressure = cell.diseasePressure or 0,
                            compaction      = cell.compaction or 0,
                        }
                    end
                    e.zoneData = zt
                elseif packedCount > 0 then
                    e.zonePacked       = packed
                    e.zonePackedCount  = packedCount
                    e.zonePackedFormat = SoilFertilitySystem.ZONE_PACK_FORMAT
                end
            end
            out.fields[fieldId] = e
        end
    end

    -- OM-213 organic premium provenance ledger (rides the same block StateLedger holds).
    if g_SoilFertilityManager and g_SoilFertilityManager.organic
       and g_SoilFertilityManager.organic.getFractionsTable then
        out.organicFractions = g_SoilFertilityManager.organic:getFractionsTable()
    end
    return out

        end
        return
    end
    local defaults = SoilConstants.FIELD_DEFAULTS
    -- [SF-79] sf79PHSchema mirrors the XML root marker, so a ledger restore makes
    -- the same seed-freeze decision an XML load makes.
    -- [SF-73] sf73UnknownNPK mirrors the XML root marker the same way.
    local out = { lastUpdateDay = self.lastUpdateDay or 0,
        lastUpdateMonotonicDay = knownDailyMonotonicDay(self.lastUpdateMonotonicDay),
        legacyDailyNpkThrough = readLegacyDailyNpkFence(self._legacyDailyNpkThrough),
        legacyDailyNpkIncomplete = readLegacyDailyNpkFence(self._legacyDailyNpkIncomplete),
        dailyCatchupMissingFrom = knownDailyMonotonicDay(self._dailyCatchupMissingFrom),
        dailyFieldCheckpoint = writeDailyFieldCheckpoint(self._dailyFieldUnresolved),
        fineDailyNpkOwned = self._fineDailyNpkOwned == true or nil,
        f66ResistanceReset = 1, sf79PHSchema = 1,
                  sf73UnknownNPK = 1, fields = {} }
    if self.frozenGround ~= nil then out.frozenGround = self.frozenGround:toTable() end  -- #1177
    if type(self.fieldData) ~= "table" then return out end

    for fieldId, field in pairs(self.fieldData) do
        if type(field) == "table" then
            local e = {
                fieldArea             = field.fieldArea or 1.0,
                nitrogen              = field.nitrogen or defaults.nitrogen,
                phosphorus            = field.phosphorus or defaults.phosphorus,
                potassium             = field.potassium or defaults.potassium,
                organicMatter         = field.organicMatter or defaults.organicMatter,
                pH                    = field.pH or defaults.pH,
                lastCrop              = field.lastCrop or "",
                cutterNutrientHold    = field._cutterNutrientHold,
                cutterDeferredCuts    = copyCutterCuts(field._cutterDeferredCuts),
                lastCrop2             = field.lastCrop2 or "",
                lastCrop3             = field.lastCrop3 or "",
                sownCrop              = field.sownCrop or "",
                plannedCrop           = field.plannedCrop or "",         -- #1197
                plannedByFarmId       = field.plannedByFarmId or 0,      -- #1197
                rotationBonusDaysLeft = field.rotationBonusDaysLeft or 0,
                lastHarvest           = field.lastHarvest or 0,
                fertilizerApplied     = field.fertilizerApplied or 0,
                weedPressure          = field.weedPressure or 0,
                herbicideDaysLeft     = field.herbicideDaysLeft or 0,
                pestPressure          = field.pestPressure or 0,
                insecticideDaysLeft   = field.insecticideDaysLeft or 0,
                diseasePressure       = field.diseasePressure or 0,
                fungicideDaysLeft     = field.fungicideDaysLeft or 0,
                activeDisease         = field.activeDisease or "",
                diseaseDiscovered     = field.diseaseDiscovered or false,
                fieldEverScouted      = field.fieldEverScouted == true,   -- CD-11 durable scout bit
                lastFungicide         = field.lastFungicide or "",
                hybridBlockedUntilDay = field.hybridBlockedUntilDay,   -- CD-10 re-onset cooldown
                dryDayCount           = field.dryDayCount or 0,
                burnDaysLeft          = field.burnDaysLeft or 0,
                lastAlertSeason       = field.lastAlertSeason or 0,
                coverageFraction      = field.coverageFraction or 0,
                compaction            = field.compaction or 0,
                amendBurnPenalty      = field.amendBurnPenalty or 0,
                herbicideAppliedDay   = self.herbicideAppliedDay[fieldId] or 0,
                insecticideAppliedDay = self.insecticideAppliedDay[fieldId] or 0,
                fungicideAppliedDay   = self.fungicideAppliedDay[fieldId] or 0,
            }
            if type(self.insecticideDailyApplied)=="table" and self.insecticideDailyApplied[fieldId] then
                local cap=self.insecticideDailyApplied[fieldId]
                e.chemicalInsecticide={day=cap.day,applied=cap.applied}
            end
            if type(self.fungicideDailyApplied)=="table" and self.fungicideDailyApplied[fieldId] then
                local cap=self.fungicideDailyApplied[fieldId]
                e.chemicalFungicide={day=cap.day,applied=cap.applied}
            end
            -- CD-9: Per-MOA resistance scores (saved only when populated).
            if field.resistance and next(field.resistance) then
                local rt = {}
                for mode, val in pairs(field.resistance) do
                    if val > 0 then rt[mode] = val end
                end
                if next(rt) then e.resistance = rt end
            end
            saveTillageFlags(e, field)
            -- Frozen yield only while a freeze is live (matches XML save).
            if field.frozenYieldModifier and field.frozenYieldFruitType then
                e.frozenYieldModifier  = field.frozenYieldModifier
                e.frozenYieldFruitType = field.frozenYieldFruitType
            end
            -- SF-14 capture-ready marker (matches XML save).
            if field.zoneYieldCaptureReady == true then
                e.zoneYieldCaptureReady = true
            end
            -- Pest harvest reset of this crop cycle done (matches XML save).
            if field.pestHarvestResetDone == true then
                e.pestHarvestResetDone = true
            end
            -- RSF-741 item 10: the harvest-underwrite record (matches the XML save).
            if HarvestContractUnderwrite ~= nil and type(HarvestContractUnderwrite.recordToFlat) == "function" then
                HarvestContractUnderwrite.recordToFlat(field.harvestUnderwriteProvenance, e)
            end
            -- [SF-79] Positional pH metadata (matches XML save).
            if type(field._phSeedScalar) == "number" then
                e.sf79PHSeed = field._phSeedScalar
            end
            -- [SF-73] The frozen N/P/K baselines (matches XML save).
            local b73 = self:sf73BaselineForSave(field)
            if b73 ~= nil then
                e.sf73BaseN, e.sf73BaseP, e.sf73BaseK = b73.N, b73.P, b73.K
            end
            if field._phPending and #field._phPending > 0 then
                local pt = {}
                for i, p in ipairs(field._phPending) do
                    pt[i] = { cause = p.cause, kind = p.kind, amount = p.amount, domainKey = p.domainKey }
                end
                e.sf79PHPending = pt
            end
            -- The crop-cycle flag (matches XML save); nil is left out.
            if type(field.historyShiftedThisCycle) == "boolean" then
                e.historyShiftedThisCycle = field.historyShiftedThisCycle
            end
            if type(field.historyCycleCrop) == "string" then
                e.historyCycleCrop = field.historyCycleCrop
            end
            if type(field.legumeCreditHa) == "number" then
                e.legumeCreditHa = field.legumeCreditHa
            end
            if type(field.legumeCreditRate) == "number" then
                e.legumeCreditRate = field.legumeCreditRate
            end
            if type(field.historyCycleSowDay) == "number" then
                e.historyCycleSowDay = field.historyCycleSowDay
            end
            -- #1210: the shared host state (same keys as the XML save).
            self:_hostToTable(field, e)
            self:_diseaseCarryToTable(field, e)
            -- Organic certification sub-table (only when present).
            if field.organic then
                e.organic = {
                    state        = field.organic.state,
                    startDay     = field.organic.startDay or 0,
                    certifiedDay = field.organic.certifiedDay or 0,
                    breaches     = field.organic.breaches or 0,
                }
            end
            -- Per-area zone cells.
            if field.zoneData then
                local zt = {}
                for cellKey, cell in pairs(field.zoneData) do
                    zt[cellKey] = {
                        N = cell.N or 0, P = cell.P or 0, K = cell.K or 0,
                        pH = cell.pH or 6.0, OM = cell.OM or 0,
                        weedPressure    = cell.weedPressure or 0,
                        pestPressure    = cell.pestPressure or 0,
                        diseasePressure = cell.diseasePressure or 0,
                        compaction      = cell.compaction or 0,
                    }
                end
                e.zoneData = zt
            end
            out.fields[fieldId] = e
        end
    end

    -- OM-213 organic premium provenance ledger (rides the same block StateLedger holds).
    if g_SoilFertilityManager and g_SoilFertilityManager.organic
       and g_SoilFertilityManager.organic.getFractionsTable then
        out.organicFractions = g_SoilFertilityManager.organic:getFractionsTable()
    end
    return out
end

-- Apply a plain-table snapshot (from getSoilStateTable / StateLedger) back into
-- fieldData. Mirrors loadFromXMLFile's raw read + clamps, then routes every
-- field through the shared _finalizeLoadedField. Returns the field count.
---@param data table the ledger snapshot (getSoilStateTable's shape)
---@param xmlRootMarked boolean|nil the root #sf79PHSchema of the soilData.xml
--- safety copy, read by the caller. See the marker read below.
function SoilFertilitySystem:applySoilStateTable(data, xmlRootMarked)
    -- Legacy-only builds retain their original lifecycle when no fine owner is installed.
    if SoilFineGridSave == nil and self.fineGridRegistry == nil then
        do
    local defaults = SoilConstants.FIELD_DEFAULTS
    self.fieldData = {}
    -- #1275: fields whose packed zone cells could not be read; the manager fills them from soilData.xml.
    self._zoneXmlFallback = nil
    local _curDay = (g_currentMission and g_currentMission.environment
                     and g_currentMission.environment.currentDay) or 0

    if type(data) ~= "table" then
        self.lastUpdateDay = _curDay
        if self.frozenGround ~= nil then self.frozenGround:fromTable(nil) end  -- #1177
        return 0
    end
    self.lastUpdateDay = data.lastUpdateDay or _curDay
    if self.frozenGround ~= nil then self.frozenGround:fromTable(data.frozenGround) end  -- #1177
    self:_beginF66ResistanceRelief((data.f66ResistanceReset or 0) == 1)
    -- [SF-79] The schema marker, with the same one reader as the XML load: the
    -- per-field seed freeze below. Two sources, either one marks:
    --   1. data.sf79PHSchema, mirrored into the snapshot by getSoilStateTable
    --      from #982 on;
    --   2. xmlRootMarked, the root #sf79PHSchema of the soilData.xml safety copy,
    --      read by loadSoilData's ledger branch.
    -- The second exists because EVERY ledger snapshot written before #982 lacks
    -- the key, dev and tester snapshots included, and with StateLedger delivering
    -- a block this function is the only loader that runs (SoilFertilityManager
    -- loadSoilData). On this path an absent key is not "unmarked": those builds
    -- wrote the marker into the safety copy and their field.pH may already be
    -- the later report, so freezing from the snapshot alone would persist a
    -- forbidden seed at the next save. A missing safety copy counts as unmarked
    -- (the caller passes false), which keeps the freeze for released players
    -- whose saves predate the marker entirely.
    local sf79Marked = (data.sf79PHSchema or 0) == 1 or xmlRootMarked == true
    -- [SF-73] The unknown-N/P/K marker from the snapshot alone. Unlike the pH
    -- marker of #982 there is no safety-copy fallback to carry: the XML marker and
    -- this key ship in the same build, so no snapshot exists that lacks the key
    -- while its save already had SF-73 baselines, and a snapshot without it is
    -- from a build before SF-73, whose scalars are the legitimate pre-SF-73 values.
    local sf73Marked = (data.sf73UnknownNPK or 0) == 1

    local count = 0
    local fields = data.fields or {}
    for fieldId, e in pairs(fields) do
        if type(e) == "table" then
            local f = {
                fieldArea             = e.fieldArea or 1.0,
                nitrogen              = math.max(0, math.min(100, e.nitrogen or defaults.nitrogen)),
                phosphorus            = math.max(0, math.min(100, e.phosphorus or defaults.phosphorus)),
                potassium             = math.max(0, math.min(100, e.potassium or defaults.potassium)),
                organicMatter         = math.max(0, math.min(10, e.organicMatter or defaults.organicMatter)),
                pH                    = math.max(5.0, math.min(8.5, e.pH or defaults.pH)),
                lastCrop              = e.lastCrop,
                lastCrop2             = e.lastCrop2,
                lastCrop3             = e.lastCrop3,
                sownCrop              = e.sownCrop,
                plannedCrop           = e.plannedCrop,                   -- #1197
                plannedByFarmId       = e.plannedByFarmId,               -- #1197
                rotationBonusDaysLeft = e.rotationBonusDaysLeft or 0,
                lastHarvest           = e.lastHarvest or 0,
                fertilizerApplied     = e.fertilizerApplied or 0,
                weedPressure          = e.weedPressure or 0,
                herbicideDaysLeft     = e.herbicideDaysLeft or 0,
                pestPressure          = e.pestPressure or 0,
                insecticideDaysLeft   = e.insecticideDaysLeft or 0,
                diseasePressure       = e.diseasePressure or 0,
                fungicideDaysLeft     = e.fungicideDaysLeft or 0,
                activeDisease         = e.activeDisease,
                activeDiseaseSeverity = 1.0,
                diseaseDiscovered     = e.diseaseDiscovered or false,
                -- CD-11 durable scout bit, three states (same rule as the XML route):
                -- present true/false is the truth; absent seeds from diseaseDiscovered.
                fieldEverScouted      = (function()
                    if e.fieldEverScouted ~= nil then return e.fieldEverScouted == true end
                    return e.diseaseDiscovered == true
                end)(),
                lastFungicide         = e.lastFungicide,
                hybridBlockedUntilDay = e.hybridBlockedUntilDay,   -- CD-10 re-onset cooldown
                resistance = (function() local rt = {}; if e.resistance and type(e.resistance) == "table" then for k, v in pairs(e.resistance) do rt[k] = v end end; return rt end)(),
                dryDayCount           = e.dryDayCount or 0,
                burnDaysLeft          = e.burnDaysLeft or 0,
                amendBurnPenalty      = e.amendBurnPenalty,
                frozenYieldModifier   = e.frozenYieldModifier,
                frozenYieldFruitType  = e.frozenYieldFruitType,
                zoneYieldCaptureReady = e.zoneYieldCaptureReady == true and true or nil,
                pestHarvestResetDone  = e.pestHarvestResetDone == true and true or nil,
                -- RSF-741 item 10: absent keys (an older snapshot) or an invalid set is no record.
                harvestUnderwriteProvenance = (HarvestContractUnderwrite ~= nil
                    and type(HarvestContractUnderwrite.recordFromFlat) == "function")
                    and HarvestContractUnderwrite.recordFromFlat(e) or nil,
                -- [SF-79] Positional pH metadata (matches the XML save).
                _phSeedScalar         = e.sf79PHSeed,
                coverageFraction      = e.coverageFraction or 0,
                lastAlertSeason       = e.lastAlertSeason,
                compaction            = 0,
                compactionSaved       = e.compaction,
                compactionCells       = {},
                compactionSum         = 0,
                compactionTotalCells  = 0,
                initialized           = true,
                nutrientBuffer        = {},
                zoneData              = {},
                coveredAreaHa         = 0,
                dailyCoverageCells    = {},
                sessionCoverageHa     = 0,
                sessionCoverageFraction = 0,
                sessionCoverageCells  = {},
                sessionLastProduct    = nil,
            }
            loadTillageFlags(f, e)
            -- An old snapshot has no key: the flag stays nil.
            if type(e.historyShiftedThisCycle) == "boolean" then
                f.historyShiftedThisCycle = e.historyShiftedThisCycle
            end
            if type(e.historyCycleCrop) == "string" and e.historyCycleCrop ~= "" then
                f.historyCycleCrop = e.historyCycleCrop
            end
            if type(e.legumeCreditHa) == "number" then
                f.legumeCreditHa = math.max(0, e.legumeCreditHa)
            end
            if type(e.legumeCreditRate) == "number" then
                f.legumeCreditRate = math.max(0, e.legumeCreditRate)
            end
            if type(e.historyCycleSowDay) == "number" then
                f.historyCycleSowDay = e.historyCycleSowDay
            end
            -- #1210: the shared host state (same rule as the XML route).
            self:_hostFromTable(e, f)
            self:_diseaseCarryFromTable(e, f)
            -- Organic certification (leaves the field conventional if absent).
            if e.organic and e.organic.state and e.organic.state ~= "" then
                f.organic = {
                    state        = e.organic.state,
                    startDay     = e.organic.startDay or 0,
                    certifiedDay = e.organic.certifiedDay or 0,
                    breaches     = e.organic.breaches or 0,
                }
            end
            -- Daily application throttles.
            self.herbicideAppliedDay[fieldId]   = e.herbicideAppliedDay or 0
            self.insecticideAppliedDay[fieldId] = e.insecticideAppliedDay or 0
            self.fungicideAppliedDay[fieldId]   = e.fungicideAppliedDay or 0
            -- [SF-79] Positional pH pending remainders (report re-derives on demand),
            -- kept only when they name their cause and kind (MAINTENANCE row 72).
            f._phPending = {}
            if type(self._phRestorePending) == "function" then
                self:_phRestorePending(fieldId, f, e.sf79PHPending, "ledger")
            end
            -- Per-area zone cells.
            if e.zoneData then
                for cellKey, cell in pairs(e.zoneData) do
                    f.zoneData[cellKey] = {
                        N = cell.N or 0, P = cell.P or 0, K = cell.K or 0,
                        pH = cell.pH or 6.0, OM = cell.OM or 0,
                        weedPressure    = cell.weedPressure or 0,
                        pestPressure    = cell.pestPressure or 0,
                        diseasePressure = cell.diseasePressure or 0,
                        compaction      = cell.compaction or 0,
                    }
                end
            end
            -- #1275 (R-149): the packed shape. The zoneData reader above stays for good, so a
            -- save written before this change loads as it always did. A string that cannot be
            -- trusted leaves this field's cells to the soilData.xml safety copy, never to field averages.
            if e.zonePacked ~= nil then
                local cells, why
                if e.zonePackedFormat == SoilFertilitySystem.ZONE_PACK_FORMAT then
                    cells, why = SoilFertilitySystem.unpackZoneCells(e.zonePacked, e.zonePackedCount)
                else
                    why = "unknown pack format " .. tostring(e.zonePackedFormat)
                end
                if cells ~= nil then
                    for cellKey, cell in pairs(cells) do f.zoneData[cellKey] = cell end
                else
                    SoilLogger.warning("Soil ledger block: zone cells of field %s are unreadable (%s); reading them from soilData.xml",
                        tostring(fieldId), tostring(why))
                    self._zoneXmlFallback = self._zoneXmlFallback or {}
                    self._zoneXmlFallback[fieldId] = why
                end
            end
            -- [SF-79 3.B] Freeze the pre-migration scalar from an UNMARKED snapshot,
            -- once, after the seed restore above so a carried seed is never re-frozen.
            if type(self._phFreezeSeedFromLoad) == "function" then
                self:_phFreezeSeedFromLoad(f, sf79Marked)
            end
            -- [SF-73] The same baseline rule as the XML load.
            if TargetApplication then
                TargetApplication.applyLoadedBaseline(f, sf73Marked,
                    { N = e.sf73BaseN, P = e.sf73BaseP, K = e.sf73BaseK })
            end
            self.fieldData[fieldId] = f
            self:_finalizeLoadedField(fieldId, f)
            count = count + 1
        end
    end
    self:_endF66ResistanceRelief()

    -- OM-213 organic premium provenance ledger (StateLedger block mirror).
    if g_SoilFertilityManager and g_SoilFertilityManager.organic
       and g_SoilFertilityManager.organic.applyFractionsTable then
        g_SoilFertilityManager.organic:applyFractionsTable(data.organicFractions)
    end
    return count

        end
        return
    end
    self._chemicalDailyCapInvalid=false
    self.insecticideDailyApplied={}
    self.fungicideDailyApplied={}
    -- #1275 (R-149): the per-field packed-zone fallback marks belong to THIS load.
    -- The legacy body clears them on entry; the elected body must too, or a mark
    -- left by an earlier load would send the manager to the safety copy for a field
    -- this block read perfectly well.
    self._zoneXmlFallback = nil
    local defaults = SoilConstants.FIELD_DEFAULTS
    local loadedFields, appliedRows = {}, {}
    self.fieldData = loadedFields
    local _curDay = (g_currentMission and g_currentMission.environment
                     and g_currentMission.environment.currentDay) or 0
    self._legacyDailyNpkThrough = type(data) == "table" and readLegacyDailyNpkFence(data.legacyDailyNpkThrough) or nil
    self._legacyDailyNpkIncomplete = type(data) == "table" and readLegacyDailyNpkFence(data.legacyDailyNpkIncomplete) or nil
    self._dailyCatchupMissingFrom = type(data) == "table" and knownDailyMonotonicDay(data.dailyCatchupMissingFrom) or nil
    local fieldCheckpoint
    if type(data) == "table" then fieldCheckpoint = rawget(data, "dailyFieldCheckpoint") end
    self._dailyFieldUnresolved = readDailyFieldCheckpoint(fieldCheckpoint)
    self._legacyDailyBatch = nil
    self._fineDailyNpkOwned = type(data) == "table" and data.fineDailyNpkOwned == true or nil
    self.lastUpdateMonotonicDay = (type(data) == "table" and knownDailyMonotonicDay(data.lastUpdateMonotonicDay)) or 0
    self._dailyFallbackDay = nil

    if type(data) ~= "table" then
        self.lastUpdateDay = _curDay
        if self.frozenGround ~= nil then self.frozenGround:fromTable(nil) end  -- #1177
        return 0
    end
    self.lastUpdateDay = data.lastUpdateDay or _curDay
    if self.frozenGround ~= nil then self.frozenGround:fromTable(data.frozenGround) end  -- #1177
    self:_beginF66ResistanceRelief((data.f66ResistanceReset or 0) == 1)
    -- [SF-79] The schema marker, with the same one reader as the XML load: the
    -- per-field seed freeze below. Two sources, either one marks:
    --   1. data.sf79PHSchema, mirrored into the snapshot by getSoilStateTable
    --      from #982 on;
    --   2. xmlRootMarked, the root #sf79PHSchema of the soilData.xml safety copy,
    --      read by loadSoilData's ledger branch.
    -- The second exists because EVERY ledger snapshot written before #982 lacks
    -- the key, dev and tester snapshots included, and with StateLedger delivering
    -- a block this function is the only loader that runs (SoilFertilityManager
    -- loadSoilData). On this path an absent key is not "unmarked": those builds
    -- wrote the marker into the safety copy and their field.pH may already be
    -- the later report, so freezing from the snapshot alone would persist a
    -- forbidden seed at the next save. A missing safety copy counts as unmarked
    -- (the caller passes false), which keeps the freeze for released players
    -- whose saves predate the marker entirely.
    local sf79Marked = (data.sf79PHSchema or 0) == 1 or xmlRootMarked == true
    -- [SF-73] The unknown-N/P/K marker from the snapshot alone. Unlike the pH
    -- marker of #982 there is no safety-copy fallback to carry: the XML marker and
    -- this key ship in the same build, so no snapshot exists that lacks the key
    -- while its save already had SF-73 baselines, and a snapshot without it is
    -- from a build before SF-73, whose scalars are the legitimate pre-SF-73 values.
    local sf73Marked = (data.sf73UnknownNPK or 0) == 1

    local count = 0
    local fields = data.fields or {}
    for fieldId, e in pairs(fields) do
        if type(e) == "table" then
            local f = {
                fieldArea             = e.fieldArea or 1.0,
                _cutterDeferredCuts   = copyCutterCuts(e.cutterDeferredCuts),
                _cutterNutrientHold   = e.cutterNutrientHold ~= nil
                    and (type(e.cutterNutrientHold) == "table" and e.cutterNutrientHold or { outcome = "MALFORMED" })
                    or nil,
                nitrogen              = math.max(0, math.min(100, e.nitrogen or defaults.nitrogen)),
                phosphorus            = math.max(0, math.min(100, e.phosphorus or defaults.phosphorus)),
                potassium             = math.max(0, math.min(100, e.potassium or defaults.potassium)),
                organicMatter         = math.max(0, math.min(10, e.organicMatter or defaults.organicMatter)),
                pH                    = math.max(5.0, math.min(8.5, e.pH or defaults.pH)),
                lastCrop              = e.lastCrop,
                lastCrop2             = e.lastCrop2,
                lastCrop3             = e.lastCrop3,
                sownCrop              = e.sownCrop,
                plannedCrop           = e.plannedCrop,                   -- #1197
                plannedByFarmId       = e.plannedByFarmId,               -- #1197
                rotationBonusDaysLeft = e.rotationBonusDaysLeft or 0,
                lastHarvest           = e.lastHarvest or 0,
                fertilizerApplied     = e.fertilizerApplied or 0,
                weedPressure          = e.weedPressure or 0,
                herbicideDaysLeft     = e.herbicideDaysLeft or 0,
                pestPressure          = e.pestPressure or 0,
                insecticideDaysLeft   = e.insecticideDaysLeft or 0,
                diseasePressure       = e.diseasePressure or 0,
                fungicideDaysLeft     = e.fungicideDaysLeft or 0,
                activeDisease         = e.activeDisease,
                activeDiseaseSeverity = 1.0,
                diseaseDiscovered     = e.diseaseDiscovered or false,
                -- CD-11 durable scout bit, three states (same rule as the XML route):
                -- present true/false is the truth; absent seeds from diseaseDiscovered.
                fieldEverScouted      = (function()
                    if e.fieldEverScouted ~= nil then return e.fieldEverScouted == true end
                    return e.diseaseDiscovered == true
                end)(),
                lastFungicide         = e.lastFungicide,
                hybridBlockedUntilDay = e.hybridBlockedUntilDay,   -- CD-10 re-onset cooldown
                resistance = (function() local rt = {}; if e.resistance and type(e.resistance) == "table" then for k, v in pairs(e.resistance) do rt[k] = v end end; return rt end)(),
                dryDayCount           = e.dryDayCount or 0,
                burnDaysLeft          = e.burnDaysLeft or 0,
                amendBurnPenalty      = e.amendBurnPenalty,
                frozenYieldModifier   = e.frozenYieldModifier,
                frozenYieldFruitType  = e.frozenYieldFruitType,
                zoneYieldCaptureReady = e.zoneYieldCaptureReady == true and true or nil,
                pestHarvestResetDone  = e.pestHarvestResetDone == true and true or nil,
                -- RSF-741 item 10: absent keys (an older snapshot) or an invalid set is no record.
                harvestUnderwriteProvenance = (HarvestContractUnderwrite ~= nil
                    and type(HarvestContractUnderwrite.recordFromFlat) == "function")
                    and HarvestContractUnderwrite.recordFromFlat(e) or nil,
                -- [SF-79] Positional pH metadata (matches the XML save).
                _phSeedScalar         = e.sf79PHSeed,
                coverageFraction      = e.coverageFraction or 0,
                lastAlertSeason       = e.lastAlertSeason,
                compaction            = 0,
                compactionSaved       = e.compaction,
                compactionCells       = {},
                compactionSum         = 0,
                compactionTotalCells  = 0,
                initialized           = true,
                nutrientBuffer        = {},
                zoneData              = {},
                coveredAreaHa         = 0,
                dailyCoverageCells    = {},
                sessionCoverageHa     = 0,
                sessionCoverageFraction = 0,
                sessionCoverageCells  = {},
                sessionLastProduct    = nil,
            }
            loadTillageFlags(f, e)
            -- An old snapshot has no key: the flag stays nil.
            if type(e.historyShiftedThisCycle) == "boolean" then
                f.historyShiftedThisCycle = e.historyShiftedThisCycle
            end
            if type(e.historyCycleCrop) == "string" and e.historyCycleCrop ~= "" then
                f.historyCycleCrop = e.historyCycleCrop
            end
            if type(e.legumeCreditHa) == "number" then
                f.legumeCreditHa = math.max(0, e.legumeCreditHa)
            end
            if type(e.legumeCreditRate) == "number" then
                f.legumeCreditRate = math.max(0, e.legumeCreditRate)
            end
            if type(e.historyCycleSowDay) == "number" then
                f.historyCycleSowDay = e.historyCycleSowDay
            end
            -- #1210: the shared host state (same rule as the XML route).
            self:_hostFromTable(e, f)
            self:_diseaseCarryFromTable(e, f)
            -- Organic certification (leaves the field conventional if absent).
            if e.organic and e.organic.state and e.organic.state ~= "" then
                f.organic = {
                    state        = e.organic.state,
                    startDay     = e.organic.startDay or 0,
                    certifiedDay = e.organic.certifiedDay or 0,
                    breaches     = e.organic.breaches or 0,
                }
            end
            -- Daily application throttles.
            self.herbicideAppliedDay[fieldId]   = e.herbicideAppliedDay or 0
            self.insecticideAppliedDay[fieldId] = e.insecticideAppliedDay or 0
            self.fungicideAppliedDay[fieldId]   = e.fungicideAppliedDay or 0
            -- [SF-79] Positional pH pending remainders (report re-derives on demand),
            -- kept only when they name their cause and kind (MAINTENANCE row 72).
            f._phPending = {}
            if type(self._phRestorePending) == "function" then
                self:_phRestorePending(fieldId, f, e.sf79PHPending, "ledger")
            end
            -- Per-area zone cells.
            if e.zoneData then
                for cellKey, cell in pairs(e.zoneData) do
                    f.zoneData[cellKey] = {
                        N = cell.N or 0, P = cell.P or 0, K = cell.K or 0,
                        pH = cell.pH or 6.0, OM = cell.OM or 0,
                        weedPressure    = cell.weedPressure or 0,
                        pestPressure    = cell.pestPressure or 0,
                        diseasePressure = cell.diseasePressure or 0,
                        compaction      = cell.compaction or 0,
                    }
                end
            end
            -- #1275 (R-149): the packed shape, decoded here exactly as the legacy body
            -- decodes it, through the one decoder. The unpacked reader above is untouched,
            -- so a block written before the pack still loads as it always did. A string
            -- this build cannot trust leaves the field's cells to the soilData.xml safety
            -- copy, which the elected loader rescues before it publishes its witness, and
            -- never to field averages.
            if e.zonePacked ~= nil then
                local cells, why
                if e.zonePackedFormat == SoilFertilitySystem.ZONE_PACK_FORMAT then
                    cells, why = SoilFertilitySystem.unpackZoneCells(e.zonePacked, e.zonePackedCount)
                else
                    why = "unknown pack format " .. tostring(e.zonePackedFormat)
                end
                if cells ~= nil then
                    for cellKey, cell in pairs(cells) do f.zoneData[cellKey] = cell end
                else
                    SoilLogger.warning("Soil ledger block: zone cells of field %s are unreadable (%s); reading them from soilData.xml",
                        tostring(fieldId), tostring(why))
                    self._zoneXmlFallback = self._zoneXmlFallback or {}
                    self._zoneXmlFallback[fieldId] = why
                end
            end
            -- [SF-79 3.B] Freeze the pre-migration scalar from an UNMARKED snapshot,
            -- once, after the seed restore above so a carried seed is never re-frozen.
            if type(self._phFreezeSeedFromLoad) == "function" then
                self:_phFreezeSeedFromLoad(f, sf79Marked)
            end
            -- [SF-73] The same baseline rule as the XML load.
            if TargetApplication then
                TargetApplication.applyLoadedBaseline(f, sf73Marked,
                    { N = e.sf73BaseN, P = e.sf73BaseP, K = e.sf73BaseK })
            end
            fenceCutterCuts(f, fieldId)
            self.fieldData[fieldId] = f
            for _,cap in ipairs({
                {kind="insecticide",value=e.chemicalInsecticide},
                {kind="fungicide",value=e.chemicalFungicide},
            }) do
                if cap.value~=nil then
                    if type(cap.value)~="table" then self._chemicalDailyCapInvalid=true
                    else self:_restoreChemicalDailyCap(fieldId,cap.kind,cap.value.day,cap.value.applied,true) end
                end
            end
            appliedRows[fieldId] = f
            self:_finalizeLoadedField(fieldId, f)
            count = count + 1
        end
    end
    self:_endF66ResistanceRelief()

    -- OM-213 organic premium provenance ledger (StateLedger block mirror).
    if g_SoilFertilityManager and g_SoilFertilityManager.organic
       and g_SoilFertilityManager.organic.applyFractionsTable then
        g_SoilFertilityManager.organic:applyFractionsTable(data.organicFractions)
    end
    local save = SoilFineGridSave
    local roster = save and save.captureLegacyRoster and save.captureLegacyRoster(loadedFields, appliedRows)
    return count, loadedFields, roster
end

-- Debug: List all fields
function SoilFertilitySystem:listAllFields()
    SoilLogger.info("=== Listing all fields ===")

    SoilLogger.info("Our tracked fields:")
    for fieldId, field in pairs(self.fieldData) do
        SoilLogger.info("  Field %d: N=%.1f, P=%.1f, K=%.1f, pH=%.1f, OM=%.2f%%",
            fieldId, field.nitrogen, field.phosphorus, field.potassium, field.pH, field.organicMatter)
    end

    if g_fieldManager and g_fieldManager.fields then
        SoilLogger.info("Fields in FieldManager:")
        for _, field in ipairs(g_fieldManager.fields) do
            -- NOTE: field.fieldId / field.id / field.index are all nil in FS25.
            -- The correct identifier is field.farmland.id (farmland-based ID system).
            local fieldIdStr = tostring(field.farmland and field.farmland.id or "?")
            local nameStr    = tostring(field.name or "Unknown")
            SoilLogger.info("  Field %s: Name=%s", fieldIdStr, nameStr)
        end
    end

    SoilLogger.info("=== End field list ===")
end

--- Pixels in the field's area on the value-map grain (the 2 m grid): the
--- denominator of the field-average compaction.
---@param field table
---@return number
function SoilFertilitySystem:_compactionTotalPixels(field)
    local vm = self.valueMaps
    local grain = (vm and type(vm.getGrainMetres) == "function" and vm:getGrainMetres())
        or SoilConstants.ZONE.OVERLAP_CELL_SIZE
    local areaInHa = (field and field.fieldArea) or 1.0
    return math.max(1, math.ceil(areaInHa * 10000 / (grain * grain)))
end

--- The mean compaction over the 2 m pixels whose centres lie in the square of
--- half-size `half` around (cx, cz), or nil when the value maps are unavailable.
--- For the 10 m zone-cell readers (SpatialPressures, EstablishmentFailure).
---@return number|nil
function SoilFertilitySystem:compactionMeanInSquare(cx, cz, half)
    if not self:vmAvailable() then return nil end
    local vm = self.valueMaps
    local grain = vm:getGrainMetres()
    if not grain then return nil end
    local quad = {
        { x = cx - half, z = cz - half }, { x = cx + half, z = cz - half },
        { x = cx + half, z = cz + half }, { x = cx - half, z = cz + half },
    }
    local sum, n = 0, 0
    for _, c in ipairs(PositionalPH.centresInQuad(quad, grain, vm.terrainSize)) do
        sum = sum + (vm:readValueAtWorld("compaction", c.x, c.z) or 0)
        n = n + 1
    end
    if n == 0 then return nil end
    return sum / n
end

-- =========================================================
-- COMPACTION API (P2-D)
-- =========================================================

--- Compact the strip a heavy vehicle drove over: the 2 m pixels whose centres lie
--- in the rectangle `width` wide from (x0, z0) to (x1, z1). Each pixel gains once
--- per game day. The per-pixel points are scaled to the strip width so the same
--- driving moves the field average as much as the 10 m cells did
--- (2026-10-14): a 10 m cell was credited about 10 m of width per step.
---@param x0 number  segment start (world)
---@param z0 number
---@param x1 number  segment end (world)
---@param z1 number
---@param width number|nil  vehicle width in metres
---@param points number|nil Raw ground-pressure points for this pass (surface+subsoil x
---       moisture, NOT yet rate-scaled). When nil, the legacy flat per-pass amount is
---       used. Either way the tuningCompactionRate multiplier is applied here, in one place.
---@return number pixels compacted
function SoilFertilitySystem:compactStrip(x0, z0, x1, z1, width, points)
    if not self.settings.compactionEnabled then return 0 end
    local cp = SoilConstants.COMPACTION
    if not cp then return 0 end
    if not self:vmAvailable() then return 0 end

    -- ZERO_MULT LUT: idx 1 = 0x (no build-up), 3 = 1x, 5 = 2x.
    local rateMult = getTuningMult(self.settings, "tuningCompactionRate", "ZERO_MULT")
    local base = (points ~= nil) and points or cp.COMPACTION_PER_PASS
    local added = base * rateMult
    if added <= 0 then return 0 end

    local dx, dz = x1 - x0, z1 - z0
    local len = math.sqrt(dx * dx + dz * dz)
    if len <= 0 then return 0 end

    local vm = self.valueMaps
    local grain = vm:getGrainMetres()
    if not grain then return 0 end
    local w = math.max(grain, width or cp.VEHICLE_WIDTH_FALLBACK_M or 3.0)
    local perPixel = math.min(cp.MAX_COMPACTION, added * (SoilConstants.ZONE.CELL_SIZE / w))

    -- The strip in perimeter order: the segment offset by half the width each side.
    local nx, nz = -dz / len * w * 0.5, dx / len * w * 0.5
    local quad = {
        { x = x0 + nx, z = z0 + nz }, { x = x1 + nx, z = z1 + nz },
        { x = x1 - nx, z = z1 - nz }, { x = x0 - nx, z = z0 - nz },
    }

    local currentDay = (g_currentMission and g_currentMission.environment and
                        g_currentMission.environment.currentDay) or 0
    local count = 0
    for _, c in ipairs(PositionalPH.centresInQuad(quad, grain, vm.terrainSize)) do
        count = count + self:_compactPixel(c.x, c.z, perPixel, currentDay, grain, cp)
    end
    if count > 0 then
        local minimapLayer = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
        if minimapLayer then minimapLayer:markDirty() end
    end
    SoilLogger.debug("Compaction strip: w=%.1f m  +%.1f pts/pixel  pixels=%d", w, perPixel, count)
    return count
end

--- One pixel of a compaction strip: the field under it, the real-field-ground gate,
--- once per pixel per game day, then a read-modify-write of that pixel alone.
---@return number 1 when the pixel was raised, else 0
function SoilFertilitySystem:_compactPixel(cx, cz, perPixel, currentDay, grain, cp)
    local hm = self.hookManager
    local fieldId = hm and hm:getFieldIdAtWorldPosition(cx, cz, false)
    if not fieldId or fieldId <= 0 then return 0 end

    -- Field-ground gate (Talia, Discord): compaction is keyed on the field, whose parcel
    -- also covers painted gravel / parking / decoration ground. Only pack soil where the
    -- engine reports real field ground at this point (the #672 overlay uses the same
    -- check). y is ignored by the lookup; pass 0 like Giants' own code. If the API is
    -- missing (older build) we proceed rather than silently disabling compaction.
    if FSDensityMapUtil and FSDensityMapUtil.getFieldDataAtWorldPosition then
        local ok, isOnField = pcall(FSDensityMapUtil.getFieldDataAtWorldPosition, cx, 0, cz)
        if ok and isOnField == false then return 0 end
    end

    local field = self:getOrCreateField(fieldId, false)
    if not field then return 0 end

    -- Once per pixel per game day: the set is per field and starts over each day.
    if field.compactionPixelDay ~= currentDay or field.compactionPixelsToday == nil then
        field.compactionPixelDay = currentDay
        field.compactionPixelsToday = {}
    end
    local key = math.floor(cx / grain) .. "," .. math.floor(cz / grain)
    if field.compactionPixelsToday[key] then return 0 end
    field.compactionPixelsToday[key] = true

    local vm = self.valueMaps
    local prev = vm:readValueAtWorld("compaction", cx, cz) or 0
    local newVal = math.min(cp.MAX_COMPACTION, prev + perPixel)
    if newVal <= prev then return 0 end
    -- A square a quarter pixel wide each side of the centre sets this pixel only.
    vm:writeValueAtWorld("compaction", cx, cz, newVal, grain * 0.25)
    -- Legacy map-shipped GRLE layer (kept for maps that declare it)
    if self.layerSystem and self.layerSystem.available then
        self.layerSystem:updatePixelForField("compaction", cx, cz, newVal, grain * 0.5)
    end

    field.compactionSum = (field.compactionSum or 0) + (newVal - prev)
    if (field.compactionTotalCells or 0) == 0 then
        field.compactionTotalCells = self:_compactionTotalPixels(field)
    end
    -- Clamp the field-AVERAGE to MAX_COMPACTION: the denominator comes from the
    -- crop-polygon fieldArea, while pixels are packed across the (larger) real field
    -- ground incl. headland, so the average can creep past the cap (#703).
    field.compaction = math.min(cp.MAX_COMPACTION, field.compactionSum / field.compactionTotalCells)
    return 1
end

--- Compaction relief under one work area of a subsoiler, a plow-action tool or a
--- grassland weeder: every 2 m pixel whose centre lies in `quad` goes to 0. A pass
--- cleared its 10 m cells before the move to 2 m, because the relief hooks run every
--- tick; on 2 m it clears the ground the tool really worked (2026-10-15). It
--- is idempotent, so the many ticks a work area spends over a pixel need no dedup.
---@param quad table  4 world vertices {x=,z=} in perimeter order
---@return number pixels relieved
function SoilFertilitySystem:relieveCompactionInQuad(quad)
    if not self.settings.compactionEnabled then return 0 end
    local cp = SoilConstants.COMPACTION
    if not cp then return 0 end
    if not self:vmAvailable() then return 0 end
    local vm = self.valueMaps
    local grain = vm:getGrainMetres()
    if not grain then return 0 end

    local hm = self.hookManager
    local count = 0
    for _, c in ipairs(PositionalPH.centresInQuad(quad, grain, vm.terrainSize)) do
        local prev = vm:readValueAtWorld("compaction", c.x, c.z)
        if prev and prev > 0 then
            -- skipNegativeCache=true: player-created fields are not in the cache yet
            local fieldId = hm and hm:getFieldIdAtWorldPosition(c.x, c.z, true)
            local field = (fieldId and fieldId > 0) and self:getOrCreateField(fieldId, false) or nil
            if field then
                vm:writeValueAtWorld("compaction", c.x, c.z, 0, grain * 0.25)
                if self.layerSystem and self.layerSystem.available then
                    self.layerSystem:updatePixelForField("compaction", c.x, c.z, 0, grain * 0.5)
                end
                field.compactionSum = math.max(0, (field.compactionSum or 0) - prev)
                local tc = field.compactionTotalCells or 0
                if tc == 0 then
                    tc = self:_compactionTotalPixels(field)
                    field.compactionTotalCells = tc
                end
                field.compaction = math.min(cp.MAX_COMPACTION, field.compactionSum / tc)
                count = count + 1
            end
        end
    end
    if count > 0 then
        local minimapLayer = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
        if minimapLayer then minimapLayer:markDirty() end
    end
    return count
end

--- Apply a field-average compaction reduction (natural decay, taproot bio-drilling).
--- The average is DERIVED as compactionSum / compactionTotalCells, so the sum is faded
--- by the same ratio as the average or a later pixel write would re-derive the old
--- average (the "decompaction reset on the next wheel pass" report, nemrod153). The
--- map fades each pixel by the same ratio (2026-10-14: proportional per
--- pixel), through banded passes once the pending fade reaches MAP_DECAY_STEP.
---@param field table  fieldData entry
---@param reductionPoints number  points to shave off the field-average compaction
---@param fieldId number|nil  the field's id, for its polygon; nil skips the map fade
---@return boolean changed
function SoilFertilitySystem:_applyCompactionDecay(field, reductionPoints, fieldId)
    if not field or not reductionPoints or reductionPoints <= 0 then return false end
    local oldAvg = field.compaction or 0
    if oldAvg <= 0 then return false end

    local newAvg = math.max(0, oldAvg - reductionPoints)
    local ratio  = newAvg / oldAvg   -- oldAvg > 0 guaranteed above

    field.compactionSum = (field.compactionSum or 0) * ratio
    field.compaction = newAvg

    -- The map fade is held until it reaches MAP_DECAY_STEP, so a pixel a few raw steps
    -- above zero still fades instead of rounding to no change every day. The pending
    -- ratio is not saved: a reload drops at most one held step from the map.
    local cp = SoilConstants.COMPACTION
    local step = (cp and cp.MAP_DECAY_STEP) or 0.95
    field._compactionMapRatio = (field._compactionMapRatio or 1.0) * ratio
    if fieldId ~= nil and field._compactionMapRatio <= step and self:vmAvailable() then
        if self:_compactionMapFade(fieldId, field, field._compactionMapRatio) then
            field._compactionMapRatio = 1.0
        end
    end
    return true
end

--- Fade every compaction pixel in the field polygon to `ratio` of its value. The
--- engine write is additive, so the fade is a banded pass: each band of raw values
--- drops by the fade of its middle value, lowest band first, so a pixel that drops
--- into a lower band is never faded twice (the drying curve's pattern, SF-49).
---@return boolean done
function SoilFertilitySystem:_compactionMapFade(fieldId, field, ratio)
    local vm = self.valueMaps
    if type(vm.applyRawDeltaToPolygonBand) ~= "function" then return false end
    local verts = self:_getFieldPolyVerts(fieldId, field)
    if not verts then return false end
    local RMIN, RMAX = SoilValueMaps.RAW_MIN, SoilValueMaps.RAW_MAX
    local span = RMAX - RMIN
    local f = 1 - math.max(0, ratio)   -- the fraction removed
    if f <= 0 then return true end
    if f >= 1 then
        -- A field average of 0: every pixel goes to 0 in one floored pass.
        return vm:applyRawDeltaToPolygonBand("compaction", verts, -span, RMIN + 1, RMAX,
            { floorTo = RMIN }) ~= nil
    end
    -- Band width: the drop varies by at most about one raw step inside a band, and
    -- never more than 32 bands.
    local width = math.max(math.ceil(span / 32), math.floor(1 / f))
    local lo = RMIN + 1   -- raw RMIN is a compaction of 0: nothing to fade
    while lo <= RMAX do
        local hi = math.min(RMAX, lo + width - 1)
        local drop = math.floor(((lo + hi) * 0.5 - RMIN) * f + 0.5)
        if drop > 0 then
            if vm:applyRawDeltaToPolygonBand("compaction", verts, -drop, lo, hi,
                    { floorTo = RMIN }) == nil then
                return false
            end
        end
        lo = hi + 1
    end
    return true
end

--- FieldSentry FR3 (#654): apply a one-shot, lightweight nutrient catch-up to a field's
--- average N/P/K. Used to reconcile a contract that harvested the field while FieldSentry
--- had it masked, so it does not sit frozen in stasis. Deliberately cheap - it only
--- touches the field-average scalars (no zone writes, no extraction model, no per-cell
--- work), so it never kicks off the heavy daily sim. FieldSentry computes the amounts
--- from its own static crop coefficients; this just applies and (in MP) broadcasts them.
---@param fieldId number
---@param dN number  nitrogen points to remove
---@param dP number  phosphorus points to remove
---@param dK number  potassium points to remove
---@return boolean applied
function SoilFertilitySystem:applyRetroactiveDrain(fieldId, dN, dP, dK, receiptCurrent)
    local field = self.fieldData and self.fieldData[fieldId]
    if not field then return false end

    local limits = SoilConstants.NUTRIENT_LIMITS
    local minV = (limits and limits.MIN) or 0
    local save, mission = SoilFineGridSave, g_currentMission
    if type(save) ~= "table" or type(save.canDrainLegacyField) ~= "function"
        or not save.canDrainLegacyField(mission, self, fieldId, field) then
        return false, "LEGACY_NUTRIENT_AUTHORITY_UNAVAILABLE"
    end
    local nitrogen = math.max(minV, (field.nitrogen or 0) - (dN or 0))
    local phosphorus = math.max(minV, (field.phosphorus or 0) - (dP or 0))
    local potassium = math.max(minV, (field.potassium or 0) - (dK or 0))
    if receiptCurrent ~= nil and not receiptCurrent() then return false, "RETRO_RECEIPT_CHANGED" end
    rawset(field, "nitrogen", nitrogen)
    rawset(field, "phosphorus", phosphorus)
    rawset(field, "potassium", potassium)
    return true, field
end

-- Called only after FieldSentry has recorded the corresponding receipt.
function SoilFertilitySystem:notifyRetroactiveDrain(fieldId, field)
    if self.fieldData == nil or self.fieldData[fieldId] ~= field then return end
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo
       and g_currentMission.missionDynamicInfo.isMultiplayer and SoilFieldUpdateEvent then
        SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
    end
end

--- Records one combine-pass cell for the harvest trail overlay.
--- Deduplicates by 10×10 m cell. Resets on a new game day (new harvest session).
--- Auto-clears when estimated full-field coverage is reached.
---@param fieldId number
---@param wx      number  World X (combine rootNode)
---@param wz      number  World Z (combine rootNode)
function SoilFertilitySystem:recordHarvestTrailPoint(fieldId, wx, wz)
    local field = self.fieldData and self.fieldData[fieldId]
    if not field then return end

    local zone = SoilConstants.ZONE
    if not zone then return end

    local currentDay = (g_currentMission and g_currentMission.environment and
                        g_currentMission.environment.currentDay) or 0

    -- New game day = new harvest session; wipe the previous trail
    if field.harvestSessionDay ~= currentDay then
        field.harvestSessionDay = currentDay
        field.harvestTrailPts   = nil
        field.harvestCells      = nil
    end

    -- Deduplicate by cell
    local cx = math.floor(wx / zone.CELL_SIZE)
    local cz = math.floor(wz / zone.CELL_SIZE)
    local cellKey = tostring(cx * 10000 + cz)

    -- Reject cells outside the field polygon so headland turns / off-field driving
    -- don't inflate the cell count and auto-clear the trail before the field is done.
    local polyVerts = self:_getFieldPolyVerts(fieldId, field)
    if polyVerts and not _isPointInPoly((cx + 0.5) * zone.CELL_SIZE, (cz + 0.5) * zone.CELL_SIZE, polyVerts) then
        return
    end

    if not field.harvestCells then field.harvestCells = {} end
    if field.harvestCells[cellKey] then return end
    field.harvestCells[cellKey] = true

    -- Record world-centre of cell with terrain height for 3-D projection
    if not field.harvestTrailPts then field.harvestTrailPts = {} end
    local twx = (cx + 0.5) * zone.CELL_SIZE
    local twz = (cz + 0.5) * zone.CELL_SIZE
    local twy = 0.3
    if g_terrainNode then
        local ok, h = pcall(getTerrainHeightAtWorldPos, g_terrainNode, twx, 0, twz)
        if ok and h then twy = h + 0.3 end
    end
    table.insert(field.harvestTrailPts, {wx = twx, wy = twy, wz = twz})

    -- Auto-clear once the full field area has been covered (visual reward)
    local cellArea = zone.CELL_AREA_HA
    local areaHa   = (field.fieldArea and field.fieldArea > 0) and field.fieldArea or 1.0
    local count    = 0
    for _ in pairs(field.harvestCells) do count = count + 1 end
    if count * cellArea >= areaHa then
        field.harvestTrailPts   = nil
        field.harvestCells      = nil
        field.harvestSessionDay = nil
    end
end

---@param fieldId number
---@param wx      number  World X (implement rootNode)
---@param wz      number  World Z (implement rootNode)
---@param isPlow  boolean true = plow (dark brown), false = cultivate (tan)
function SoilFertilitySystem:recordTillageTrailPoint(fieldId, wx, wz, isPlow)
    local field = self.fieldData and self.fieldData[fieldId]
    if not field then return end

    local zone = SoilConstants.ZONE
    if not zone then return end

    local currentDay = (g_currentMission and g_currentMission.environment and
                        g_currentMission.environment.currentDay) or 0

    if field.tillageSessionDay ~= currentDay then
        field.tillageSessionDay = currentDay
        field.tillageTrailPts   = nil
        field.tillageCells      = nil
    end

    local cx = math.floor(wx / zone.CELL_SIZE)
    local cz = math.floor(wz / zone.CELL_SIZE)
    local cellKey = tostring(cx * 10000 + cz)

    -- Reject cells outside the field polygon so headland turns / off-field driving
    -- don't inflate the cell count and auto-clear the trail before the field is done.
    local polyVerts = self:_getFieldPolyVerts(fieldId, field)
    if polyVerts and not _isPointInPoly((cx + 0.5) * zone.CELL_SIZE, (cz + 0.5) * zone.CELL_SIZE, polyVerts) then
        return
    end

    if not field.tillageCells then field.tillageCells = {} end
    if field.tillageCells[cellKey] then return end
    field.tillageCells[cellKey] = true

    if not field.tillageTrailPts then field.tillageTrailPts = {} end
    local twx = (cx + 0.5) * zone.CELL_SIZE
    local twz = (cz + 0.5) * zone.CELL_SIZE
    local twy = 0.3
    if g_terrainNode then
        local ok, h = pcall(getTerrainHeightAtWorldPos, g_terrainNode, twx, 0, twz)
        if ok and h then twy = h + 0.3 end
    end
    table.insert(field.tillageTrailPts, {wx = twx, wy = twy, wz = twz, isPlow = isPlow})

    local cellArea = zone.CELL_AREA_HA
    local areaHa   = (field.fieldArea and field.fieldArea > 0) and field.fieldArea or 1.0
    local count    = 0
    for _ in pairs(field.tillageCells) do count = count + 1 end
    if count * cellArea >= areaHa then
        field.tillageTrailPts   = nil
        field.tillageCells      = nil
        field.tillageSessionDay = nil
    end
end

-- ============================================================
-- SF-20 RELIEF CHECK (acceptance instrument)
--
-- The relief weight's acceptance is three in-game checks that were, until now,
-- "look at the map and judge". That is not a test anybody can pass or fail
-- honestly, and it is not something a second person can verify the same way.
-- This runs all three and reports numbers.
--
--   DIRECTION     low ground must read HIGHER organic matter than high ground
--   CONSERVATION  the field-level figure must not move while cells vary
--   MAGNITUDE     peak-to-peak spread should be about the amplitude, no more
--
-- Read-only. Samples terrain height and the organicMatter value map on the same
-- bounded grid the painter used, so it measures the thing that shipped rather
-- than recomputing what it thinks should be there.
-- ============================================================
function SoilFertilitySystem:reliefCheck(fieldId)
    if not self:vmAvailable() then return nil, "value maps unavailable" end
    local field = self.fieldData[fieldId]
    if field == nil then return nil, string.format("field %s not tracked", tostring(fieldId)) end
    local verts = self:_getFieldPolyVerts(fieldId, field)
    if verts == nil or #verts < 3 then return nil, "field has no usable polygon" end
    if g_terrainNode == nil or getTerrainHeightAtWorldPos == nil then
        return nil, "terrain unavailable"
    end

    local relief = SoilConstants.RELIEF or {}
    local step = relief.BLOCK_SIZE or 8
    local minX, maxX, minZ, maxZ = verts[1].x, verts[1].x, verts[1].z, verts[1].z
    for i = 2, #verts do
        local v = verts[i]
        if v.x < minX then minX = v.x end
        if v.x > maxX then maxX = v.x end
        if v.z < minZ then minZ = v.z end
        if v.z > maxZ then maxZ = v.z end
    end

    local vm = self.valueMaps
    local lo, hi = nil, nil        -- lowest / highest GROUND, with their OM
    local omMin, omMax = nil, nil  -- OM extremes regardless of height
    local n, omSum = 0, 0
    local x = minX + step * 0.5
    while x <= maxX and n < 4000 do
        local z = minZ + step * 0.5
        while z <= maxZ and n < 4000 do
            if _isPointInPoly(x, z, verts) then
                local okH, h = pcall(getTerrainHeightAtWorldPos, g_terrainNode, x, 0, z)
                local om = vm:readValueAtWorld("organicMatter", x, z)
                if okH and type(h) == "number" and type(om) == "number" then
                    n = n + 1
                    omSum = omSum + om
                    if lo == nil or h < lo.h then lo = { h = h, om = om, x = x, z = z } end
                    if hi == nil or h > hi.h then hi = { h = h, om = om, x = x, z = z } end
                    if omMin == nil or om < omMin then omMin = om end
                    if omMax == nil or om > omMax then omMax = om end
                end
            end
            z = z + step
        end
        x = x + step
    end

    if n < 2 then return nil, "not enough readable samples" end

    local reliefRange = hi.h - lo.h
    local flatGuard = relief.MIN_RANGE or 0
    local amplitude = (field.organicMatter or 0)
        * (relief.AMPLITUDE_FRACTION or 0) * (relief.AGRONOMY_SCALE or 1)

    return {
        samples      = n,
        reliefRange  = reliefRange,
        flatGuard    = flatGuard,
        isFlat       = reliefRange < flatGuard,
        lowGroundOM  = lo.om,
        highGroundOM = hi.om,
        omSpread     = (omMax or 0) - (omMin or 0),
        omSampledMean= omSum / n,
        fieldOM      = field.organicMatter or 0,
        amplitude    = amplitude,
    }
end
end
