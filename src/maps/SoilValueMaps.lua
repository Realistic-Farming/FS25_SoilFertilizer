-- =========================================================
-- FS25 Realistic Soil & Fertilizer REFINED - Soil Value Maps
-- =========================================================
-- Engine-level per-pixel soil value storage, Precision-Farming
-- style. One runtime bit vector map per layer (N/P/K/pH/OM/
-- compaction) at ~2 m/pixel, created at runtime with
-- createBitVectorMap + loadBitVectorMapNew - no map preparation
-- or GRLE authoring required, works on every map.
--
-- Replaces the legacy 10-40 m Lua "zoneData" cell grid as the
-- per-pixel source of truth for the nutrient layers.
--
-- Storage encoding (8 bits per pixel):
--   raw 0       = "no data" (pixel never written - renders transparent)
--   raw 1..255  = semantic value linearly mapped over [minVal, maxVal]
--
-- Persistence: saveBitVectorMapToFile into the savegame folder
-- (sfSoilMap_<key>.grle), loadBitVectorMapFromFile on load.
--
-- API set used (confirmed FS25 GDN LUADOC / working in-mod code):
--   createBitVectorMap, loadBitVectorMapNew, loadBitVectorMapFromFile,
--   saveBitVectorMapToFile, getBitVectorMapSize, getBitVectorMapPoint,
--   DensityMapModifier (setParallelogramWorldCoords/executeSet/executeGet),
--   DensityMapFilter (setValueCompareParams), PerlinNoiseFilter.
-- =========================================================

---@class SoilValueMaps
SoilValueMaps = SoilValueMaps or {}
local SoilValueMaps_mt = Class(SoilValueMaps)

-- Unscouted-disease marker (Unscouted Indicator). The diseasePressure DISPLAY
-- layer reserves DMV colour state 1 (raw 16-31) for UNKNOWN by flooring its live
-- values to raw 32 (state 2+). A pixel painted at UNKNOWN_RAW lands in that
-- reserved band and colours as the neutral "unscouted" tone, never as clean
-- green. Producers signal unknown by passing UNKNOWN_VALUE (a sentinel below the
-- layer's minVal) into the paint path; encode() maps it to the def's unknownRaw.
-- Defined before LAYER_DEFS so the diseasePressure def can reference UNKNOWN_RAW.
SoilValueMaps.UNKNOWN_RAW   = 24    -- mid state-1 band (16-31)
SoilValueMaps.UNKNOWN_VALUE = -1    -- sentinel semantic value = "not scouted"

-- ─────────────────────────────────────────────────────────
-- Layer definitions
-- Keys match fieldData keys (same convention as SoilLayerSystem).
-- ─────────────────────────────────────────────────────────
-- rawFloor: display layers clamp their encoded minimum to raw 16 so a painted
-- pixel always lands in DMV colour state >= 1. State 0 must stay transparent
-- (raw 0 = off-field "no data"), so without the floor a zero-pressure field
-- would render invisible instead of green.
SoilValueMaps.LAYER_DEFS = {
    { key = "nitrogen",        file = "sfSoilMap_N.grle",   minVal = 0,   maxVal = 100 },
    { key = "phosphorus",      file = "sfSoilMap_P.grle",   minVal = 0,   maxVal = 100 },
    { key = "potassium",       file = "sfSoilMap_K.grle",   minVal = 0,   maxVal = 100 },
    { key = "pH",              file = "sfSoilMap_PH.grle",  minVal = 5.0, maxVal = 7.5 },
    { key = "organicMatter",   file = "sfSoilMap_OM.grle",  minVal = 0,   maxVal = 10  },
    { key = "compaction",      file = "sfSoilMap_CP.grle",  minVal = 0,   maxVal = 100 },
    -- REFINED display layers (field-level agronomy rendered per-pixel)
    { key = "weedPressure",    file = "sfSoilMap_WP.grle",  minVal = 0,   maxVal = 100, rawFloor = 16 },
    { key = "pestPressure",    file = "sfSoilMap_PP.grle",  minVal = 0,   maxVal = 100, rawFloor = 16 },
    -- diseasePressure floors to raw 32 (DMV state 2), reserving state 1 (raw
    -- 16-31) for the UNKNOWN/unscouted marker. unknownRaw is painted directly
    -- when a field is not yet scouted, so unscouted never reads as clean green.
    { key = "diseasePressure", file = "sfSoilMap_DP.grle",  minVal = 0,   maxVal = 100, rawFloor = 32, unknownRaw = SoilValueMaps.UNKNOWN_RAW },
    { key = "urgency",         file = "sfSoilMap_UR.grle",  minVal = 0,   maxVal = 100, rawFloor = 16 },
    -- yieldEfficiency (SF-14 repurpose): captured truth, not a display stamp.
    -- Stores the per-cell captured efficiency multiplier as a percentage
    -- (0.7 .. 1.15 -> 70 .. 115), so maxVal must reach the band ceiling 115,
    -- not today's display scale of 100. The DMV display migrates to show the
    -- captured truth (the display-only field-average stamp is retired).
    { key = "yieldEfficiency", file = "sfSoilMap_YE.grle",  minVal = 0,   maxVal = 115, rawFloor = 16 },
    -- Organic certification status: a categorical 3-state layer (0 conventional,
    -- 1 in-transition, 2 certified) backing the organic map display. EPHEMERAL (no
    -- file): it is a lossless projection of each field's persisted organic state, so
    -- it is rebuilt from that state on load instead of persisted separately. NO
    -- rawFloor: conventional encodes to raw 1, which shares DMV colour state 0 with
    -- the raw-0 no-data sentinel, so a conventional field stays untinted (deliberate).
    { key = "organicStatus",   ephemeral = true,            minVal = 0,   maxVal = 2 },
    -- MATERIAL DOWN (SF-43): how many days cut material has been lying at each
    -- pixel. minVal 0 / maxVal 254 makes unitsPerRaw EXACTLY 1, so one day is one
    -- raw step and no quantisation error can ever accumulate. No rawFloor (this
    -- layer never renders) and no unknownRaw (its refusal is the ceiling, not a
    -- reserved band):
    --   raw 0   = no record. Bare ground; never ages into a record.
    --   raw 1   = born today.
    --   raw 255 = AT OR PAST THE CEILING. A REFUSAL TO RULE, never a value.
    -- serverOnly couples asks 4 and 5 into ONE flag on purpose (SF-43 invariant 4:
    -- they are non-optionally coupled). A sync sentinel without the client-allocation
    -- opt-out leaves the client allocating, painting and drift-resyncing forever, and
    -- on THIS layer the resync path calls clearLayer - a whole-map unfiltered
    -- executeSet(0) - which is total data loss, not churn. One flag cannot be
    -- half-set, so the coupling is structural rather than a convention to remember.
    { key = "materialAge",     file = "sfSoilMap_MA.grle",  minVal = 0,   maxVal = 254, serverOnly = true },
    -- WHAT THE SKY DID (SF-49): material moisture, PERCENT WET BASIS, the condition
    -- half of the ground-material foundation. Appends onto the machinery the sibling
    -- built with no further contract change, exactly as its brief predicted.
    --
    -- Encoding is the ordinary linear one (60 pct -> raw 153, 40 pct -> raw 103).
    -- The REFUSAL state reuses the store's OWN shipped sentinel pattern rather than a
    -- parallel mechanism: unknownRaw lands in the reserved 16-31 band and rawFloor 32
    -- keeps every real reading above it, so nothing can decode a refusal as a value.
    -- Consequence worth knowing: readings below ~12.2 pct clamp to raw 32. Hay EMC
    -- floors sit around there anyway, and the drying pass never aims below its EMC
    -- ceiling, so the clamp is not reachable in practice - but it is real.
    --
    -- NAMING FENCE: this mod already ships advanceWetness driving COMPACTION from
    -- rain, and SCS owns SOIL moisture. Three wetness quantities now exist, so every
    -- key and getter here carries MATERIAL. advanceWetness is never touched.
    { key = "materialWetness", file = "sfSoilMap_MW.grle",  minVal = 0,   maxVal = 100,
      rawFloor = 32, unknownRaw = SoilValueMaps.UNKNOWN_RAW, serverOnly = true },
    -- SF-55 TRAFFIC ON WET GROUND (trafficDrag): how bruised a standing crop is by
    -- loaded wheels on wet ground. Bounded 0.0-0.3 AT THE WRITE; maxVal mirrors the
    -- constant when Constants is loaded (the real game and the value-map tests) and
    -- falls back to the same literal otherwise, so the def never blocks loading a
    -- test that stubs only this module. The binding bound is the write-time clamp in
    -- the traffic-drag write (accrue against TRAFFIC_DRAG.CAP); encode() here is the
    -- second net, and any drift toward a HIGHER def maxVal is harmless (the clamp
    -- still binds). serverOnly like materialAge/materialWetness: no client allocation,
    -- no sync surface, no display of its own (SF-54 owns any display). Composes
    -- read-only at SF-14's harvest read (effective = capturedEfficiency * (1 - trafficDrag)),
    -- never written into yieldEfficiency (the second-writer fence).
    { key = "trafficDrag", file = "sfSoilMap_TD.grle", minVal = 0,
      maxVal = (SoilConstants and SoilConstants.COMPACTION and SoilConstants.COMPACTION.TRAFFIC_DRAG
                and SoilConstants.COMPACTION.TRAFFIC_DRAG.CAP) or 0.3,
      serverOnly = true },
    -- [SF-53] GROWTH CREDIT bank. The two layers are one logical persistence unit
    -- (brief 3.1): a cell is only ever read/written as a pair. growthCreditDays
    -- holds the packed credit byte: low seven bits = bank days 0..84, high bit =
    -- appliedThisCrop witness. growthCreditFruit holds the fruit identity 1..63.
    -- minVal 0 / maxVal 254 makes unitsPerRaw exactly 1, so the semantic packed
    -- value round-trips raw without quantisation (the materialAge shape). The
    -- exact 0..254 linear encode maps semantic zero to raw one; "absent" is a
    -- never-written cell (raw zero), which decodes to nil on read, while a
    -- semantic zero-bank + applied bit (128) stays a valid crop record.
    { key = "growthCreditDays",  file = "sfSoilMap_GrowthCreditDays.grle",
      minVal = 0, maxVal = 254, serverOnly = true },
    { key = "growthCreditFruit", file = "sfSoilMap_GrowthCreditFruit.grle",
      minVal = 0, maxVal = 254, serverOnly = true },
    -- [SF-78] GROWTH BLOCK (hold) capture. Same one-logical-pair contract as the
    -- credit pair (brief 3.1): growthBlockState holds the captured pre-state
    -- 0..254; growthBlockFruit holds fruit 1..63 in the low six bits, ACTIVE in
    -- bit 6 (64) and HELD in bit 7 (128) (both flags invalid). minVal 0 / maxVal
    -- 254 gives unitsPerRaw 1 so the packed value round-trips without
    -- quantisation; raw zero is "absent" and presence is carried by the fruit
    -- byte's flag. Allocated only with the family enabled or prior pair files.
    { key = "growthBlockState",  file = "sfSoilMap_GrowthBlockState.grle",
      minVal = 0, maxVal = 254, serverOnly = true },
    { key = "growthBlockFruit",  file = "sfSoilMap_GrowthBlockFruit.grle",
      minVal = 0, maxVal = 254, serverOnly = true },
    -- [RSF-F213] GROUND MEMBERSHIP (GROUND-CONDITION-CONTRACT section 5, P-GROUND-3):
    -- a ONE-BIT companion index at the exact condition geometry saying which Soil
    -- cells the daily settle must consider, fields and yards alike. Derived, not a
    -- truth: native height state is occupancy truth and the two condition layers
    -- are the record; a bit here has no quantity meaning. Written and read only by
    -- GroundConditionCoordinator through its own modifier, never through the value
    -- helpers below (no encode, no radius, no polygon), so `channels = 1` is honest
    -- and costs one bit a cell. serverOnly for the same reasons as the two
    -- condition layers. Absent from an older save it is rebuilt at arm from the
    -- condition bytes and native occupancy (the coordinator), never assumed empty.
    { key = "groundMembership", file = "sfSoilMap_GMB.grle", channels = 1,
      minVal = 0, maxVal = 1, serverOnly = true },
}

local NUM_CHANNELS = 8      -- bits per pixel
local RAW_MIN      = 1      -- raw 0 is reserved as "no data"
local RAW_MAX      = 255
local RAW_SPAN     = RAW_MAX - RAW_MIN   -- 254 usable steps

-- Exposed for the MATERIAL DOWN system (SF-43), which reasons in raw day-steps and
-- must not re-declare these numbers next to a layer whose unitsPerRaw is exactly 1.
SoilValueMaps.RAW_MIN  = RAW_MIN
SoilValueMaps.RAW_MAX  = RAW_MAX
SoilValueMaps.RAW_SPAN = RAW_SPAN

-- Map resolution: half the terrain size (2 m/px on 2048-4096 m maps, same
-- as Precision Farming), capped at 4096 px so 16x maps stay at 4 m/px and
-- six layers cost at most 6 x 16 MB.
local MIN_RESOLUTION = 1024
local MAX_RESOLUTION = 4096

-- ─────────────────────────────────────────────────────────
-- Encode / decode
-- ─────────────────────────────────────────────────────────

local function encode(value, def)
    -- Unknown marker (unscouted disease): a sentinel value below minVal encodes to
    -- the reserved state-1 raw so the pixel reads as UNKNOWN, never as clean.
    if def.unknownRaw and type(value) == "number" and value < def.minVal then
        return def.unknownRaw
    end
    local clamped  = math.max(def.minVal, math.min(def.maxVal, value or def.minVal))
    local fraction = (clamped - def.minVal) / (def.maxVal - def.minVal)
    local raw = RAW_MIN + math.floor(fraction * RAW_SPAN + 0.5)
    -- Display layers: never drop below the first visible DMV colour state
    if def.rawFloor and raw < def.rawFloor then raw = def.rawFloor end
    return raw
end
SoilValueMaps._encode = encode   -- test seam

local function decode(raw, def)
    if raw == nil or raw <= 0 then return nil end
    local fraction = (raw - RAW_MIN) / RAW_SPAN
    return def.minVal + fraction * (def.maxVal - def.minVal)
end

-- Semantic units represented by one raw step (used for delta quantisation)
local function unitsPerRaw(def)
    return (def.maxVal - def.minVal) / RAW_SPAN
end

-- ─────────────────────────────────────────────────────────
-- Construction
-- ─────────────────────────────────────────────────────────

function SoilValueMaps.new()
    local self = setmetatable({}, SoilValueMaps_mt)
    self.initialized  = false
    self.available    = false
    self.loadedFromSave = false   -- true when ALL layers restored from savegame files
    self.resolution   = 0
    self.terrainSize  = 0
    -- layers[key] = { bvm, modifier, filter, def, loaded }
    self.layers       = {}
    -- Perlin noise masks for seeding variation (1-bit maps + filters)
    self.noiseA       = nil
    self.noiseB       = nil
    self.noiseFilterA = nil
    self.noiseFilterB = nil
    -- Capability flags probed at runtime
    self.hasExecuteAdd  = false
    self.hasPolygonOps  = false
    self._polygonProbed = false
    -- [SF-52] Growth-input revision family (server-owned, session-local,
    -- unpersisted). Coordinates are unavailable until establishGrowthInputRevisions
    -- runs after a coherent map load; a fresh instance carries none.
    self.growthInputInitialized      = false
    self.growthInputRevision         = nil
    self.growthInputUnscopedRevision = nil
    self.growthInputFarmlandRevision = {}
    self._suppressGrowthObserve      = false
    return self
end

-- ─────────────────────────────────────────────────────────
-- Initialization
-- savegameDir: optional path; when the persisted map files exist
-- there they are restored, otherwise blank maps are created.
-- ─────────────────────────────────────────────────────────

function SoilValueMaps:initialize(savegameDir)
    if self.initialized then return end
    self.initialized = true

    if not g_terrainNode or g_terrainNode == 0 then
        SoilLogger.warning("SoilValueMaps: g_terrainNode not available - per-pixel maps disabled")
        return
    end
    if createBitVectorMap == nil or loadBitVectorMapNew == nil then
        SoilLogger.warning("SoilValueMaps: bit vector map API not available - per-pixel maps disabled")
        return
    end

    self.terrainSize = getTerrainSize(g_terrainNode) or 0
    if self.terrainSize <= 0 then
        SoilLogger.warning("SoilValueMaps: getTerrainSize returned 0 - per-pixel maps disabled")
        return
    end

    self.resolution = math.max(MIN_RESOLUTION,
                     math.min(MAX_RESOLUTION, math.floor(self.terrainSize / 2)))

    local loadedCount = 0
    -- [SF-43] Resolution is adopted from the FIRST persisted layer that loads, not
    -- the last. See the guard below for why that distinction is load-bearing.
    local resolutionAdopted = false
    -- [SF-43 ask 5] CLIENT-ALLOCATION OPT-OUT. A serverOnly layer is never created
    -- on a client at all. Paired non-optionally with the sync opt-out (ask 4): a
    -- client that allocated this layer would paint it, drift from the server forever
    -- and request resync after resync, and the resync path calls clearLayer - a
    -- whole-map UNFILTERED executeSet(0). On an age layer that is not churn, it is
    -- total data loss. Not allocating is the only way the cycle cannot start.
    local isServer = (g_server ~= nil)
    for _, def in ipairs(SoilValueMaps.LAYER_DEFS) do
        local skipOnClient = (def.serverOnly == true) and not isServer
        -- [RSF-F213] a def may declare its own bit depth; the value layers keep the
        -- store's eight.
        local channels = def.channels or NUM_CHANNELS
        local bvm = nil
        if not skipOnClient then
            bvm = createBitVectorMap("SFVM_" .. def.key)
        end
        if bvm == nil or bvm == 0 then
            if not skipOnClient then
                SoilLogger.warning("SoilValueMaps: createBitVectorMap failed for %s", def.key)
            end
        else
            local loaded = false
            if savegameDir and fileExists ~= nil and def.file then
                local path = savegameDir .. "/" .. def.file
                if fileExists(path) then
                    local ok = loadBitVectorMapFromFile(bvm, path, channels)
                    if ok then
                        -- Adopt the persisted resolution (may differ if the cap changed).
                        -- [SF-43] FIRST loaded layer only. This was last-wins, which
                        -- quietly made whichever def sits LAST in LAYER_DEFS the
                        -- resolution authority for EVERY layer - so appending a new
                        -- persisted def (materialAge) would have silently reinterpreted
                        -- the six nutrient layers at whatever size the new file happened
                        -- to be. A later layer that disagrees is a real inconsistency, so
                        -- say so and keep the established size rather than adopt it.
                        local w, _ = getBitVectorMapSize(bvm)
                        if w and w > 0 then
                            if not resolutionAdopted then
                                self.resolution   = w
                                resolutionAdopted = true
                            elseif w ~= self.resolution then
                                SoilLogger.warning(
                                    "SoilValueMaps: %s is %dpx but the store is %dpx - keeping %dpx (that layer may misregister)",
                                    def.file, w, self.resolution, self.resolution)
                            end
                        end
                        loaded = true
                        loadedCount = loadedCount + 1
                    else
                        SoilLogger.warning("SoilValueMaps: failed to load %s - creating blank", path)
                    end
                end
            end
            if not loaded then
                loadBitVectorMapNew(bvm, self.resolution, self.resolution, channels, false)
            end

            -- World-coordinate modifier: passing g_terrainNode maps world XZ onto
            -- the full map extent (GDN FS25 weed-control sample pattern).
            local modifier = DensityMapModifier.new(bvm, 0, channels, g_terrainNode)
            local filter   = DensityMapFilter.new(modifier)
            self.layers[def.key] = {
                bvm      = bvm,
                modifier = modifier,
                filter   = filter,
                def      = def,
                loaded   = loaded,
                channels = channels,
            }
        end
    end

    local layerCount = 0
    for _ in pairs(self.layers) do layerCount = layerCount + 1 end
    if layerCount == 0 then
        SoilLogger.warning("SoilValueMaps: no layers created - per-pixel maps disabled")
        return
    end

    self.available      = true
    -- Ephemeral layers (no file) never load from save; count them out so a full
    -- restore of the persisted layers still short-circuits the reseed.
    -- [SF-43] Layers the client deliberately did not allocate are counted out too,
    -- or a client would never reach loadedFromSave and would reseed every join.
    local persistedCount = 0
    for _, d in ipairs(SoilValueMaps.LAYER_DEFS) do
        if d.file and not ((d.serverOnly == true) and not isServer) then
            persistedCount = persistedCount + 1
        end
    end
    self.loadedFromSave = (loadedCount == persistedCount)

    -- Probe executeAdd availability once (used for uniform field deltas)
    do
        local anyLayer
        for _, entry in pairs(self.layers) do anyLayer = entry break end
        self.hasExecuteAdd = anyLayer ~= nil and type(anyLayer.modifier.executeAdd) == "function"
    end

    self:_initNoiseMasks()

    local metersPerPx = self.terrainSize / self.resolution
    SoilLogger.info("[OK] SoilValueMaps: %d layers at %dx%d px (%.1f m/px)%s executeAdd=%s",
        layerCount, self.resolution, self.resolution, metersPerPx,
        self.loadedFromSave and " [restored from savegame]" or " [fresh]",
        tostring(self.hasExecuteAdd))
end

-- Two 1-bit Perlin masks used to decorate freshly-seeded fields with
-- within-field variation (GDN FS25 ExtendedWeedControl sample pattern).
function SoilValueMaps:_initNoiseMasks()
    if PerlinNoiseFilter == nil or PerlinNoiseFilter.new == nil then
        SoilLogger.debug("SoilValueMaps: PerlinNoiseFilter unavailable - seeding without noise")
        return
    end

    local ok, err = pcall(function()
        local res = self.resolution
        self.noiseA = createBitVectorMap("SFVM_noiseA")
        loadBitVectorMapNew(self.noiseA, res, res, 1, false)
        self.noiseB = createBitVectorMap("SFVM_noiseB")
        loadBitVectorMapNew(self.noiseB, res, res, 1, false)

        -- Deterministic seeds so SP/MP server reseeds identically per save
        local seedBase = 7349
        local perlinA1 = PerlinNoiseFilter.new(self.noiseA, 4, 3, 0.55, seedBase)
        local perlinA2 = PerlinNoiseFilter.new(self.noiseA, 6, 2, 0.50, seedBase + 11)
        local modA = DensityMapModifier.new(self.noiseA, 0, 1, g_terrainNode)
        modA:executeSet(1, perlinA1, perlinA2)

        local perlinB1 = PerlinNoiseFilter.new(self.noiseB, 3, 3, 0.60, seedBase + 101)
        local perlinB2 = PerlinNoiseFilter.new(self.noiseB, 5, 2, 0.45, seedBase + 211)
        local modB = DensityMapModifier.new(self.noiseB, 0, 1, g_terrainNode)
        modB:executeSet(1, perlinB1, perlinB2)

        -- Filters usable against the value-map modifiers (cross-map filtering,
        -- same pattern the base game uses for ground-type-filtered fruit ops)
        self.noiseFilterA = DensityMapFilter.new(self.noiseA, 0, 1)
        self.noiseFilterA:setValueCompareParams(DensityValueCompareType.EQUAL, 1)
        self.noiseFilterB = DensityMapFilter.new(self.noiseB, 0, 1)
        self.noiseFilterB:setValueCompareParams(DensityValueCompareType.EQUAL, 1)
    end)

    if not ok then
        SoilLogger.debug("SoilValueMaps: noise mask init failed (%s) - seeding without noise", tostring(err))
        self.noiseFilterA = nil
        self.noiseFilterB = nil
    end
end

function SoilValueMaps:delete()
    for _, entry in pairs(self.layers) do
        if entry.bvm and entry.bvm ~= 0 then delete(entry.bvm) end
    end
    self.layers = {}
    if self.noiseA and self.noiseA ~= 0 then delete(self.noiseA); self.noiseA = nil end
    if self.noiseB and self.noiseB ~= 0 then delete(self.noiseB); self.noiseB = nil end
    self.noiseFilterA = nil
    self.noiseFilterB = nil
    self.available   = false
    self.initialized = false
    -- [SF-52] discard the growth-input coordinates so no prior-session coordinate
    -- survives a same-process reload (brief 3.7; invariant 11).
    self:resetGrowthInputRevisions()
end

-- ─────────────────────────────────────────────────────────
-- Persistence
-- ─────────────────────────────────────────────────────────

--- [MAINTENANCE row 137] Returns how many layers saved and which: key -> true for each
--- layer whose save call completed. The engine's saveBitVectorMapToFile returns nothing
--- any caller reads (DensityMapHeightManager.lua:527, InfoLayer.lua:104), so a call that
--- did not throw is the only success there is to report.
---@return number saved, table savedByKey
function SoilValueMaps:saveToSavegame(savegameDir)
    local savedByKey = {}
    if not self.available or not savegameDir then return 0, savedByKey end
    if saveBitVectorMapToFile == nil then
        SoilLogger.warning("SoilValueMaps: saveBitVectorMapToFile unavailable - maps not persisted")
        return 0, savedByKey
    end
    local saved = 0
    for key, entry in pairs(self.layers) do
        if entry.def.file then   -- ephemeral layers (organicStatus) are rebuilt, not saved
            local path = savegameDir .. "/" .. entry.def.file
            local ok, err = pcall(saveBitVectorMapToFile, entry.bvm, path)
            if ok then
                saved = saved + 1
                savedByKey[key] = true
            else SoilLogger.warning("SoilValueMaps: save failed for %s: %s", path, tostring(err)) end
        end
    end
    SoilLogger.info("SoilValueMaps: %d layer maps saved to %s", saved, savegameDir)
    return saved, savedByKey
end

-- ─────────────────────────────────────────────────────────
-- Layer access helpers
-- ─────────────────────────────────────────────────────────

function SoilValueMaps:getLayerEntry(key)
    return self.layers[key]
end

--- Raw handle + display channel info for the DMV visualization overlay.
--- Reading the top 4 bits (firstChannel=4, numChannels=4) yields 16 colour
--- states; raw 0-15 (incl. the no-data sentinel) maps to state 0 = transparent.
function SoilValueMaps:getOverlayMapData(key)
    local entry = self.layers[key]
    if not entry then return nil end
    return entry.bvm, 4, 4, entry.def
end

local function worldToPixel(self, worldX, worldZ)
    local half = self.terrainSize * 0.5
    local res  = self.resolution
    local px = math.floor((worldX + half) / self.terrainSize * res)
    local pz = math.floor((worldZ + half) / self.terrainSize * res)
    px = math.max(0, math.min(res - 1, px))
    pz = math.max(0, math.min(res - 1, pz))
    return px, pz
end

-- ─────────────────────────────────────────────────────────
-- Point read / write
-- ─────────────────────────────────────────────────────────

--- Read the semantic value at a world position.
---@return number|nil value  nil when unavailable or pixel unwritten
function SoilValueMaps:readValueAtWorld(key, worldX, worldZ)
    if not self.available then return nil end
    local entry = self.layers[key]
    if not entry then return nil end
    local px, pz = worldToPixel(self, worldX, worldZ)
    local raw = getBitVectorMapPoint(entry.bvm, px, pz, 0, NUM_CHANNELS)
    return decode(raw, entry.def)
end

--- [SCS-041] Metres-per-pixel grain of the value maps. Every layer shares one
--- resolution, so this is the honest cell size a positional consumer needs to
--- size a per-cell budget (SeasonalCropStress irrigation absorption). Returns
--- nil when the maps are unavailable rather than a fabricated grain.
---@return number|nil grainMetres  terrainSize / resolution, or nil
function SoilValueMaps:getGrainMetres()
    if not self.available or self.resolution == nil or self.resolution <= 0 then return nil end
    return self.terrainSize / self.resolution
end

-- ─────────────────────────────────────────────────────────
-- [SF-52] Growth-input revision family
-- ─────────────────────────────────────────────────────────
-- One server-owned set of observation coordinates over the four growth
-- read-set layers (nitrogen, phosphorus, potassium, compaction). A growth
-- consumer reads these coordinates before and after it samples the ground;
-- equal coordinates prove the ground under its point or plan did not move
-- mid-read. Coordinates are session-local monotonic integers compared for
-- EQUALITY only - never for an exact +1 increment - and are never persisted
-- (SF-52 brief 3.1; invariants 7 and 11).
--
-- Three coordinates:
--   growthInputRevision          one global observation sequence
--   growthInputFarmlandRevision  one sequence per public farmland id
--   growthInputUnscopedRevision  one conservative invalidation sequence
--
-- A write whose domain names its farmlands advances the global sequence and
-- each named farmland. A write with no proven domain advances the global and
-- the unscoped sequence, so an unproven write conservatively invalidates every
-- field rather than falsely claiming currentness (invariant 7: harmless false
-- invalidation, never false currentness).

-- Only these four layers carry growth truth. A write to any OTHER layer (pH,
-- organicMatter, the pressure display layers, the material/traffic layers)
-- never advances the growth read-set.
local GROWTH_READ_KEYS = {
    nitrogen   = true,
    phosphorus = true,
    potassium  = true,
    compaction = true,
}

-- Private write-observation outcomes (SF-52 brief 3.1).
SoilValueMaps.GROWTH_WRITE_REFUSED  = "REFUSED"   -- invalid/unavailable/no-op: no advance
SoilValueMaps.GROWTH_WRITE_EXECUTED = "EXECUTED"  -- the engine write ran for a valid nonzero intent

--- Establish the first usable growth-input coordinates. Called ONCE, only after
--- map load, creation, migration and any seed work has produced coherent server
--- truth, so a bootstrap write can never expose a partial generation
--- (brief 3.1). Idempotent: a second call is ignored. Seeds a revision of 1 for
--- every currently known public farmland id so an owned farmland has a token
--- immediately; a farmland first seen later is minted on its first observed
--- write. Server-only; a client never establishes or mints these coordinates
--- (invariant 13).
---@param farmlandIds number[]|nil currently known public farmland ids
function SoilValueMaps:establishGrowthInputRevisions(farmlandIds)
    if g_server == nil then return end
    if not self.growthInputInitialized then
        self.growthInputInitialized      = true
        self.growthInputRevision         = 1
        self.growthInputUnscopedRevision = 1
        self.legacyNutrientRevision      = 1
        self.growthInputFarmlandRevision = {}
        self.legacyOrganicMatterEpoch    = {}
        self.legacyOrganicMatterRevision = 0
    end
    -- Seed a revision of 1 for every farmland not yet known (idempotent per id),
    -- so a farmland bought after the first generation gains a token here rather
    -- than only on its first observed write.
    if type(farmlandIds) == "table" then
        for _, id in ipairs(farmlandIds) do
            if self.growthInputFarmlandRevision[id] == nil then
                self.growthInputFarmlandRevision[id] = 1
            end
        end
    end
end

--- Discard every growth-input coordinate. Called on mission reload and teardown
--- so no prior-session coordinate survives (brief 3.7; invariant 11).
function SoilValueMaps:resetGrowthInputRevisions()
    self.growthInputInitialized      = false
    self.growthInputRevision         = nil
    self.growthInputUnscopedRevision = nil
    self.legacyNutrientRevision      = nil
    self.growthInputFarmlandRevision = {}
    self._suppressGrowthObserve      = false
    self.legacyOrganicMatterEpoch    = nil
    self.legacyOrganicMatterRevision = nil
end

--- Observe one public read-set write at the mutator boundary and advance the
--- coordinates it proves. The private heart of the family (brief 3.1).
---
--- No advance happens when: a nested public write already reported this outer
--- write (one requested public write = one outcome); the caller is not the
--- server; the coordinates are not yet established (bootstrap); the layer is
--- outside the growth read-set; or the outcome is REFUSED. An EXECUTED read-set
--- write advances the global sequence, then advances each proven farmland when a
--- domain is given, or the unscoped sequence when it is not.
---@param key string the layer written
---@param outcome string GROWTH_WRITE_EXECUTED | GROWTH_WRITE_REFUSED
---@param growthDomain table|nil { farmlandIds = { id, ... } }
function SoilValueMaps:_observeGrowthWrite(key, outcome, growthDomain)
    if self._suppressGrowthObserve then return end
    if g_server == nil then return end
    if not self.growthInputInitialized then return end
    if outcome ~= SoilValueMaps.GROWTH_WRITE_EXECUTED then return end
    if not GROWTH_READ_KEYS[key] then return end

    self.growthInputRevision = self.growthInputRevision + 1
    if key == "nitrogen" or key == "phosphorus" or key == "potassium" then
        self.legacyNutrientRevision = self.legacyNutrientRevision + 1
    end

    local farmlandIds = growthDomain and growthDomain.farmlandIds
    if type(farmlandIds) == "table" and #farmlandIds > 0 then
        for _, id in ipairs(farmlandIds) do
            self.growthInputFarmlandRevision[id] =
                (self.growthInputFarmlandRevision[id] or 1) + 1
        end
    else
        self.growthInputUnscopedRevision = self.growthInputUnscopedRevision + 1
    end
end

--- Global growth-input revision, or nil before coherent initialization or on a
--- non-authoritative client. Consumers compare equality (brief 3.2).
---@return number|nil
-- Mark the generation before each native mutation that can reach the legacy
-- OM bitmap. A clamp, earlier block, or even the throwing call may have written.
-- OM observations are independent of the NPK growth-input token.
local function beforeLegacyWrite(self, key)
    if key == "organicMatter" and g_server ~= nil and self.legacyOrganicMatterRevision ~= nil then
        self.legacyOrganicMatterRevision = self.legacyOrganicMatterRevision + 1
    end
end

local function growthInputRevision(self)
    if not self.growthInputInitialized then return nil end
    return self.growthInputRevision
end

function SoilValueMaps:getGrowthInputRevision()
    return growthInputRevision(self)
end

-- The migration read set is strictly N/P/K; compaction remains part of the
-- broader crop-growth witness but cannot stale these three source layers.
function SoilValueMaps:getLegacyNutrientRevision()
    if not self.growthInputInitialized then return nil end
    return self.legacyNutrientRevision
end

-- Read the exact stored fertility pixels from a previous career. Each chosen
-- carrier must match the centred 2 m coordinate system on both axes.
local function openLegacyRead(self, geom, includeNutrients, includeOrganicMatter, freshSeedCurrent)
    local mission, server = g_currentMission, g_server
    local size, channels, point = getBitVectorMapSize, getBitVectorMapNumChannels,
        getBitVectorMapPoint
    local nutrientRevisionReader = includeNutrients and self.getLegacyNutrientRevision or nil
    local revision, layers = nutrientRevisionReader ~= nil and nutrientRevisionReader(self) or nil, self.layers
    if mission == nil or server == nil or not self.available then
        return nil, "LEGACY_NUTRIENT_MAP_UNAVAILABLE"
    end
    if includeNutrients and revision == nil then
        return nil, "LEGACY_NUTRIENT_REVISION_UNINITIALIZED"
    end
    -- A fresh career has no restored density-map files: after the ordinary
    -- field seed completes, those newly-created maps are the only truthful
    -- NPK source available to the first fine-grid migration. Permit that
    -- source only when the save owner supplies its live, native-pinned NEW
    -- career witness. `loaded=false` alone is never migration authority.
    local freshSeeded = type(freshSeedCurrent) == "function"
    local function freshSeedIsCurrent()
        if not freshSeeded then return false end
        local ok, current = pcall(freshSeedCurrent)
        return ok and current == true and self.loadedFromSave == false
            and self.growthInputInitialized == true
    end
    if includeNutrients and freshSeeded and not freshSeedIsCurrent() then
        return nil, "LEGACY_NUTRIENT_FRESH_SOURCE_UNVERIFIED"
    end
    if type(geom) ~= "table" or geom.origin ~= "CENTRED" or geom.cellSize ~= 2
        or geom.terrainSize ~= self.terrainSize or mission.terrainSize ~= self.terrainSize
        or type(geom.dim) ~= "number" or geom.dim < 1 or geom.dim % 1 ~= 0
        or geom.dim ~= self.resolution or geom.dim * 2 ~= self.terrainSize then
        return nil, "LEGACY_NUTRIENT_GEOMETRY_UNAVAILABLE"
    end
    if type(size) ~= "function" or type(channels) ~= "function" or type(point) ~= "function" then
        return nil, "LEGACY_NUTRIENT_ENGINE_API_UNAVAILABLE"
    end
    local terrain, dim = self.terrainSize, self.resolution
    local carriers, handles = {}, {}
    local sourceLayers = includeNutrients and { { "nitrogen", 100 }, { "phosphorus", 100 }, { "potassium", 100 } } or {}
    local organicEpoch, organicRevision
    if includeOrganicMatter == true then
        organicEpoch, organicRevision = self.legacyOrganicMatterEpoch, self.legacyOrganicMatterRevision
        if organicEpoch == nil or organicRevision == nil then
            return nil, "LEGACY_ORGANIC_MATTER_REVISION_UNINITIALIZED"
        end
        sourceLayers[#sourceLayers + 1] = { "organicMatter", 10 }
    end
    for _, sourceLayer in ipairs(sourceLayers) do
        local key, maximum = sourceLayer[1], sourceLayer[2]
        local layer = layers[key]
        local def = type(layer) == "table" and layer.def
        local expectedLoaded = not freshSeeded
        if type(def) ~= "table" or def.key ~= key or layer.loaded ~= expectedLoaded
            or layer.channels ~= NUM_CHANNELS or type(layer.bvm) ~= "number"
            or layer.bvm < 1 or layer.bvm % 1 ~= 0
            or def.minVal ~= 0 or def.maxVal ~= maximum then
            return nil, "LEGACY_NUTRIENT_LAYER_SOURCE:" .. key
        end
        if handles[layer.bvm] then return nil, "LEGACY_NUTRIENT_ALIAS" end
        handles[layer.bvm] = true
        carriers[#carriers + 1] = { key = key, layer = layer, def = def, handle = layer.bvm, maximum = maximum }
    end
    local function organicSourceSeparate()
        if includeNutrients or not includeOrganicMatter then return true end
        local handle = carriers[1].handle
        for _, key in ipairs({ "nitrogen", "phosphorus", "potassium" }) do
            local entry = layers[key]
            if type(entry) == "table" and entry.bvm == handle then return false end
        end
        return true
    end
    if not organicSourceSeparate() then return nil, "LEGACY_NUTRIENT_ALIAS" end
    local function current()
        if g_currentMission ~= mission or g_server ~= server or not self.available
            or self.layers ~= layers or self.resolution ~= dim or self.terrainSize ~= terrain
            or geom.dim ~= dim or geom.terrainSize ~= terrain or geom.origin ~= "CENTRED"
            or geom.cellSize ~= 2
            or mission.terrainSize ~= terrain
            or includeNutrients and (self.getLegacyNutrientRevision ~= nutrientRevisionReader
                or nutrientRevisionReader(self) ~= revision)
            or includeNutrients and freshSeeded and not freshSeedIsCurrent()
            or not organicSourceSeparate() or getBitVectorMapSize ~= size or getBitVectorMapNumChannels ~= channels
            or getBitVectorMapPoint ~= point then return false end
        if includeOrganicMatter == true and (self.legacyOrganicMatterEpoch ~= organicEpoch
            or self.legacyOrganicMatterRevision ~= organicRevision) then return false end
        for _, row in ipairs(carriers) do
            local layer = layers[row.key]
            if layer ~= row.layer or layer.bvm ~= row.handle or layer.def ~= row.def
                or layer.loaded ~= (not freshSeeded) or layer.channels ~= NUM_CHANNELS
                or row.def.key ~= row.key or row.def.minVal ~= 0
                or row.def.maxVal ~= row.maximum then return false end
        end
        return true
    end
    local function verify()
        if not current() then return nil, "LEGACY_NUTRIENT_CHANGED" end
        for _, row in ipairs(carriers) do
            local ok, width, height = pcall(size, row.handle)
            local channelOk, bits = pcall(channels, row.handle)
            if not ok or not channelOk or width ~= dim or height ~= dim
                or bits ~= NUM_CHANNELS then return nil, "LEGACY_NUTRIENT_GRAIN" end
        end
        if not current() then return nil, "LEGACY_NUTRIENT_CHANGED" end
        return true
    end
    local ok, reason = verify()
    if not ok then return nil, reason end
    local function read(gx, gz)
        if type(gx) ~= "number" or gx < 0 or gx >= dim or gx % 1 ~= 0
            or type(gz) ~= "number" or gz < 0 or gz >= dim or gz % 1 ~= 0 then
            return nil, "LEGACY_NUTRIENT_CELLS"
        end
        local values = {}
        for _, row in ipairs(carriers) do
            local readable, raw = pcall(point, row.handle, gx, gz, 0, NUM_CHANNELS)
            if not readable or type(raw) ~= "number" or raw < 0 or raw > RAW_MAX
                or raw % 1 ~= 0 then return nil, "LEGACY_NUTRIENT_READ_FAILED" end
            if raw > 0 then values[row.key] = decode(raw, row.def) end
        end
        return values
    end
    return { read = read, verify = verify, isCurrent = current }
end

function SoilValueMaps:openLegacyNutrientRead(geom, includeOrganicMatter, freshSeedCurrent)
    return openLegacyRead(self, geom, true, includeOrganicMatter == true, freshSeedCurrent)
end

-- Existing fine NPK already owns its values. An organic upgrade must not read
-- those nutrients from the legacy map or overwrite newer work.
function SoilValueMaps:openLegacyOrganicMatterRead(geom)
    return openLegacyRead(self, geom, false, true)
end

--- The three-part observation token for a farmland, or nil before initialization
--- or for a farmland with no established coordinate (brief 3.2). Equality only.
---@param farmlandId number
---@return table|nil token { globalRevision, farmlandRevision, unscopedRevision }
function SoilValueMaps:getGrowthInputToken(farmlandId)
    if not self.growthInputInitialized then return nil end
    local farmlandRevision = self.growthInputFarmlandRevision[farmlandId]
    if farmlandRevision == nil then return nil end
    return {
        globalRevision   = self.growthInputRevision,
        farmlandRevision = farmlandRevision,
        unscopedRevision = self.growthInputUnscopedRevision,
    }
end

--- [SF-43] RAW (unencoded) value at a world position; nil when unavailable.
--- The age layer must not round-trip through decode(): raw 0 and raw 255 are
--- SENTINELS ("no record" and "the ceiling refusal"), not points on a semantic
--- scale, and decoding them would turn both into ordinary-looking day counts.
---@return number|nil raw  0..255, or nil when the layer does not exist here
function SoilValueMaps:readRawAtWorld(key, worldX, worldZ)
    if not self.available then return nil end
    local entry = self.layers[key]
    if not entry then return nil end
    local px, pz = worldToPixel(self, worldX, worldZ)
    return getBitVectorMapPoint(entry.bvm, px, pz, 0, NUM_CHANNELS)
end

--- Write a semantic value into a square of half-size `radius` (meters).
--- [SF-52] Optional trailing `growthDomain` = { farmlandIds = {...} } lets a
--- caller that owns the touched farmland(s) prove them; without it the write
--- advances the conservative unscoped coordinate.
function SoilValueMaps:writeValueAtWorld(key, worldX, worldZ, value, radius, growthDomain)
    if not self.available then return end
    local entry = self.layers[key]
    if not entry then return end
    local r = radius or 1.5
    local m = entry.modifier
    m:setParallelogramWorldCoords(
        worldX - r, worldZ - r,   -- start
        worldX + r, worldZ - r,   -- width point
        worldX - r, worldZ + r,   -- height point
        DensityCoordType.POINT_POINT_POINT)
    beforeLegacyWrite(self, key)
    m:executeSet(encode(value, entry.def))
    self:_markSyncDirtyZ(key, worldZ - r, worldZ + r)
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
end

--- Read-modify-write delta at a position: reads the pixel under (x,z),
--- adds `delta`, writes the result back over the radius square.
---
--- [SF-934] DO NOT USE THIS FOR INCREMENTAL FIELD WRITES. Despite the name this is
--- a SET over an area, not an add over an area: it samples ONE pixel, adds the
--- delta, then stamps that single result across the whole radius square, replacing
--- every other pixel in the square with whatever the sampled pixel held. Two passes
--- over the same ground therefore copy different neighbours and can move a value in
--- opposite directions from an unchanged delta (#934, tillage NPK flipping with
--- travel direction). `addPaintStrip` is the additive primitive; route per-pixel
--- work through that. This is kept only for a caller that genuinely wants one
--- sampled value levelled across a patch.
function SoilValueMaps:addValueAtWorld(key, worldX, worldZ, delta, radius, growthDomain)
    if not self.available then return end
    local entry = self.layers[key]
    if not entry then return end
    local current = self:readValueAtWorld(key, worldX, worldZ)
    if current == nil then return end   -- unseeded ground: nothing to modify
    -- [SF-52] One requested public write reports one outer outcome: suppress the
    -- nested writeValueAtWorld observation and report this add's own outcome. The
    -- pcall guarantees the suppress flag is cleared even if the engine write errors.
    self._suppressGrowthObserve = true
    local ok = pcall(self.writeValueAtWorld, self, key, worldX, worldZ, current + delta, radius)
    self._suppressGrowthObserve = false
    if ok then
        self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
    end
end

-- ─────────────────────────────────────────────────────────
-- Strip painting (sprayer boom / work areas)
-- ─────────────────────────────────────────────────────────

--- Paint the real work strip between two boom endpoints with a value.
--- ax/az..bx/bz span the boom laterally; halfThickness (meters) extends the
--- strip along the travel direction so consecutive frames form a continuous
--- painted band (PF-style strips instead of stamped cells).
function SoilValueMaps:paintStrip(key, ax, az, bx, bz, halfThickness, value, growthDomain)
    if not self.available then return end
    local entry = self.layers[key]
    if not entry then return end

    local dx, dz = bx - ax, bz - az
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.01 then
        -- [SF-52] degenerate strip falls back to the point writer; report once.
        self._suppressGrowthObserve = true
        local ok = pcall(self.writeValueAtWorld, self, key, ax, az, value, halfThickness)
        self._suppressGrowthObserve = false
        if ok then
            self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
        end
        return
    end
    -- Unit perpendicular (travel direction) of the boom line
    local ux, uz = -dz / len, dx / len
    local h = math.max(0.5, halfThickness or 1.5)

    local m = entry.modifier
    m:setParallelogramWorldCoords(
        ax - ux * h, az - uz * h,   -- start corner
        bx - ux * h, bz - uz * h,   -- width point  (along boom)
        ax + ux * h, az + uz * h,   -- height point (along travel)
        DensityCoordType.POINT_POINT_POINT)
    beforeLegacyWrite(self, key)
    m:executeSet(encode(value, entry.def))
    self:_markSyncDirtyZ(key, math.min(az - uz * h, bz - uz * h, az + uz * h, bz + uz * h),
                              math.max(az - uz * h, bz - uz * h, az + uz * h, bz + uz * h))
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
end

--- [RSF-762] Add a semantic delta to a parallelogram strip additively.
--- The shape is the parallelogram from (sx,sz) to (wx,wz) along the width and to
--- (hx,hz) along the height - the exact shape the swept-quad spray painter needs
--- (the previous boom line as the base, the current boom line as the travel edge,
--- so consecutive frames share no overlap), and the symmetric centered strip is
--- just this parallelogram with both travel corners offset by the same perpendicular.
---
--- Uses the proven additive pattern from applyDeltaToPolygon: semantic delta to raw
--- steps via unitsPerRaw, a BETWEEN filter guarding the sentinel wrap and the layer's
--- rawFloor, executeAdd under pcall. Kept intentionally as the single additive write
--- primitive: never falls back to a coarse read-shift-write, because a point-sampled
--- unfiltered block would birth records on bare ground (the SF-43 fabrication fence).
---@param sx,sz  start corner (meters)
---@param wx,wz  width corner (meters)
---@param hx,hz  height corner (meters)
---@param delta  semantic delta to add
---@return number semantic amount applied (0 when sub-step or the additive path is unavailable)
function SoilValueMaps:addPaintStrip(key, sx, sz, wx, wz, hx, hz, delta, growthDomain)
    if not self.available then return 0 end
    local entry = self.layers[key]
    if not entry then return 0 end
    local def = entry.def
    local upr = unitsPerRaw(def)
    local rawDelta = (delta >= 0) and math.floor(delta / upr) or -math.floor(-delta / upr)
    if rawDelta == 0 then return 0 end

    local m = entry.modifier
    m:setParallelogramWorldCoords(sx, sz, wx, wz, hx, hz, DensityCoordType.POINT_POINT_POINT)

    if not self.hasExecuteAdd then return 0 end
    local rawLow = def.rawFloor or RAW_MIN
    local filter = entry.filter

    -- Saturation band (commit c776536b; the old [SF-30] tag was a mislabel, SF-30 is the
    -- drilling-window advisory): clamp the pixels the add has to skip.
    --
    -- The add's filter below deliberately excludes any pixel that would overflow the
    -- raw range. That protects the no-data sentinel, but it means a LARGE dose
    -- silently does nothing to ground that is already moderately stocked, while
    -- addPaintStrip still returns the full semantic delta as if it had landed.
    -- A pixel that cannot take the whole delta should end up AT the ceiling, not
    -- refuse the paint. Same at the floor for a negative delta.
    --
    -- The clamp runs BEFORE the add (MAINTENANCE row 149; the order #1025 set in the
    -- two aimed-delta paths). After the add it also took the pixels the add had just
    -- carried into its window and parked them at the ceiling (or the floor), up to one
    -- step less one past the dose. Run first, a parked pixel sits outside the add's
    -- window and an added one lands inside the range, so no pixel is handled twice. If
    -- the add then fails, the parked pixels are where the dose would have taken them.
    if type(m.executeSet) == "function" then
        local sok, serr = pcall(function()
            if rawDelta > 0 then
                -- Everything from the add's ceiling upward saturates to RAW_MAX.
                filter:setValueCompareParams(DensityValueCompareType.BETWEEN,
                    math.max(rawLow, RAW_MAX - rawDelta + 1), RAW_MAX)
                beforeLegacyWrite(self, key)
                m:executeSet(RAW_MAX, filter)
            else
                -- Mirror at the bottom, never below the layer's own floor.
                filter:setValueCompareParams(DensityValueCompareType.BETWEEN,
                    rawLow, math.min(RAW_MAX, rawLow - rawDelta - 1))
                beforeLegacyWrite(self, key)
                m:executeSet(rawLow, filter)
            end
        end)
        if not sok then
            -- Non-fatal: the add below still lands; only the band's top-up is lost.
            SoilLogger.debug("SoilValueMaps: addPaintStrip saturation clamp failed (%s)", tostring(serr))
        end
    end

    if rawDelta > 0 then
        filter:setValueCompareParams(DensityValueCompareType.BETWEEN, rawLow, RAW_MAX - rawDelta)
    else
        filter:setValueCompareParams(DensityValueCompareType.BETWEEN, rawLow - rawDelta, RAW_MAX)
    end
    local ok, err = pcall(function()
        beforeLegacyWrite(self, key)
        m:executeAdd(rawDelta, filter)
    end)
    if not ok then
        SoilLogger.debug("SoilValueMaps: addPaintStrip executeAdd failed (%s) - disabling add path", tostring(err))
        self.hasExecuteAdd = false
        return 0
    end

    self:_markSyncDirtyZ(key, math.min(sz, wz, hz, wz + hz - sz), math.max(sz, wz, hz, wz + hz - sz))
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
    return rawDelta * upr
end

-- ─────────────────────────────────────────────────────────
-- Polygon / field-area operations
-- ─────────────────────────────────────────────────────────

-- Probe once whether the engine modifier supports polygon world coords
-- (clearPolygonPoints/addPolygonPointWorldCoords - the same API pair
-- SoilLayerSystem:writeFieldToLayers already uses in production).
local function probePolygonSupport(self, modifier)
    if self._polygonProbed then return self.hasPolygonOps end
    self._polygonProbed = true
    self.hasPolygonOps =
        type(modifier.clearPolygonPoints) == "function"
        and type(modifier.addPolygonPointWorldCoords) == "function"
    return self.hasPolygonOps
end

-- Apply a field polygon (array of {x=,z=}) as the modifier region.
-- Returns true on success, false when polygon ops are unsupported.
--
-- A MALFORMED POLYGON IS A CALLER BUG, NOT AN ENGINE CAPABILITY VERDICT, and keeping
-- those two apart is the whole point of the shape check below. This handler latches
-- hasPolygonOps=false, and probePolygonSupport never re-probes once _polygonProbed is
-- set, so anything that trips the latch takes EVERY aimed write in the mod down for
-- the rest of the session: the age layer, the wetness layer, the yard ladder's reads.
-- A caller passing a flat {x1,z1,...} array used to do exactly that, because indexing
-- a number raises inside the pcall and the failure was read as "the engine has no
-- polygon ops". Rubbish in, refuse the write, leave the capability alone.
local function setPolygonRegion(self, modifier, verts)
    if not probePolygonSupport(self, modifier) then return false end

    if type(verts) ~= "table" or #verts < 3 then return false end
    for i = 1, #verts do
        local v = verts[i]
        if type(v) ~= "table" or type(v.x) ~= "number" or type(v.z) ~= "number" then
            SoilLogger.warning(
                "SoilValueMaps: REFUSING a malformed polygon (vertex %d is not {x=,z=}). " ..
                "Engine polygon ops are left enabled; this is a caller bug, not a capability limit.", i)
            return false
        end
    end

    local ok = pcall(function()
        modifier:clearPolygonPoints()
        for _, v in ipairs(verts) do
            modifier:addPolygonPointWorldCoords(v.x, v.z)
        end
    end)
    if not ok then
        -- The shape was good and the engine still refused, so this one really is a
        -- capability verdict and the latch is correct.
        self.hasPolygonOps = false
        return false
    end
    return true
end

-- Point-in-polygon (ray casting) for the grid fallback path
local function isPointInPoly(px, pz, verts)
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

-- Iterate a polygon as grid blocks, invoking fn(cx, cz, halfStep) per block
-- centre inside the polygon. Used when engine polygon ops are unavailable
-- and for per-block value computation during seeding.
local MAX_SEED_BLOCKS = 20000
local function forEachPolyBlock(verts, step, fn)
    local minX, maxX = verts[1].x, verts[1].x
    local minZ, maxZ = verts[1].z, verts[1].z
    for i = 2, #verts do
        local v = verts[i]
        if v.x < minX then minX = v.x end
        if v.x > maxX then maxX = v.x end
        if v.z < minZ then minZ = v.z end
        if v.z > maxZ then maxZ = v.z end
    end
    -- Widen the step if the AABB would exceed the block budget
    local est = math.ceil((maxX - minX) / step) * math.ceil((maxZ - minZ) / step)
    if est > MAX_SEED_BLOCKS then
        step = step * math.ceil(math.sqrt(est / MAX_SEED_BLOCKS))
    end
    local half = step * 0.5
    local count = 0
    local x = minX + half
    while x <= maxX and count < MAX_SEED_BLOCKS do
        local z = minZ + half
        while z <= maxZ and count < MAX_SEED_BLOCKS do
            if isPointInPoly(x, z, verts) then
                fn(x, z, half)
                count = count + 1
            end
            z = z + step
        end
        x = x + step
    end
    return count
end

--- Paint an entire field polygon with a uniform semantic value.
function SoilValueMaps:paintPolygon(key, verts, value, growthDomain)
    if not self.available or not verts or #verts < 3 then return end
    local entry = self.layers[key]
    if not entry then return end
    local raw = encode(value, entry.def)
    local m = entry.modifier
    if setPolygonRegion(self, m, verts) then
        beforeLegacyWrite(self, key)
        m:executeSet(raw)
    else
        forEachPolyBlock(verts, 8, function(cx, cz, half)
            m:setParallelogramWorldCoords(
                cx - half, cz - half, cx + half, cz - half, cx - half, cz + half,
                DensityCoordType.POINT_POINT_POINT)
            beforeLegacyWrite(self, key)
            m:executeSet(raw)
        end)
    end
    self:_markSyncDirtyVerts(key, verts)
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
end

--- Seed a field polygon: paint the base value, then add +/- `spread`
--- (semantic units) of within-field variation so a fresh map looks like a
--- real PF soil map instead of a flat colour block.
--- With engine polygon ops + Perlin masks this is 3 modifier calls; the
--- fallback uses per-block deterministic hash noise.
function SoilValueMaps:seedPolygon(key, verts, baseValue, spread, growthDomain)
    if not self.available or not verts or #verts < 3 then return end
    local entry = self.layers[key]
    if not entry then return end
    local def = entry.def
    local m   = entry.modifier
    spread = spread or 0

    if spread > 0 and self.noiseFilterA and self.noiseFilterB
       and setPolygonRegion(self, m, verts) then
        beforeLegacyWrite(self, key)
        m:executeSet(encode(baseValue, def))
        beforeLegacyWrite(self, key)
        m:executeSet(encode(baseValue + spread, def), self.noiseFilterA)
        beforeLegacyWrite(self, key)
        m:executeSet(encode(baseValue - spread, def), self.noiseFilterB)
        self:_markSyncDirtyVerts(key, verts)
        self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
        return
    end

    -- Fallback: per-block hash noise (deterministic in world coords)
    forEachPolyBlock(verts, 8, function(cx, cz, half)
        local v = baseValue
        if spread > 0 then
            local h = math.sin(cx * 0.147 + cz * 0.211) * 43758.5453
            local n = (h - math.floor(h)) * 2.0 - 1.0   -- -1..1
            v = baseValue + n * spread
        end
        m:setParallelogramWorldCoords(
            cx - half, cz - half, cx + half, cz - half, cx - half, cz + half,
            DensityCoordType.POINT_POINT_POINT)
        beforeLegacyWrite(self, key)
        m:executeSet(encode(v, def))
    end)
    self:_markSyncDirtyVerts(key, verts)
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
end

--- SF-20 RELIEF WEIGHT: the pure maths, engine-free so the bench can prove it.
--- Each sample gets a weight from 0 to 1 by its position in the field's own
--- relief, LOWEST ground weighing 1 (water and material collect downhill). The
--- deviation is the amplitude times the signed difference between that sample's
--- weight and the field's mean weight.
---
--- Three properties hold BY CONSTRUCTION, for every possible field shape:
---   * the deviations sum to exactly zero, so the field-level figure cannot move;
---   * weights span exactly 0..1 (min and max are drawn from the sample set), so
---     the peak-to-peak spread is exactly `amplitude` and never more - this is
---     what the additive form buys, and it is why a narrow valley strip cannot
---     blow the bound the way a multiplicative form did;
---   * low ground reads richer than high ground.
---@param heights number[]  terrain height per sample
---@param amplitude number  peak-to-peak spread in semantic units
---@param minRange number|nil  flat-field guard, in metres of height range
---@return number[]|nil deviations  nil when the field is flatter than minRange
---@return number|nil meanWeight
---@return number|nil range
function SoilValueMaps.computeReliefDeviations(heights, amplitude, minRange)
    local n = heights and #heights or 0
    if n == 0 or not amplitude or amplitude <= 0 then return nil end

    local minH, maxH = heights[1], heights[1]
    for i = 2, n do
        local h = heights[i]
        if h < minH then minH = h end
        if h > maxH then maxH = h end
    end

    local range = maxH - minH
    -- Flat guard: no relief means no relief information. The caller falls back.
    if range < (minRange or 0) or range <= 0 then return nil end

    local weights, sum = {}, 0
    for i = 1, n do
        local w = (maxH - heights[i]) / range   -- lowest ground weighs 1
        weights[i] = w
        sum = sum + w
    end
    local meanWeight = sum / n

    local dev = {}
    for i = 1, n do
        dev[i] = amplitude * (weights[i] - meanWeight)
    end
    return dev, meanWeight, range
end

--- SF-20: seed a field polygon's layer from terrain relief instead of cosmetic
--- noise. Two passes over the SAME block set: sample height, then paint
--- base + deviation. Sharing the block set is what makes the zero-mean exact.
---
--- Returns false when relief cannot or should not drive this field (no terrain
--- node, no samples, a failed sample, or a field flatter than the guard). The
--- caller then seeds exactly as it does today - a flat field is unchanged.
function SoilValueMaps:seedPolygonByRelief(key, verts, baseValue, amplitude, growthDomain)
    if not self.available or not verts or #verts < 3 then return false end
    local entry = self.layers[key]
    if not entry then return false end
    if g_terrainNode == nil or g_terrainNode == 0 then return false end
    if getTerrainHeightAtWorldPos == nil then return false end

    local relief = SoilConstants and SoilConstants.RELIEF or nil
    local blockSize = (relief and relief.BLOCK_SIZE) or 8
    local minRange  = (relief and relief.MIN_RANGE) or 0

    -- Pass 1: sample terrain height at every in-polygon block centre.
    local xs, zs, halves, heights = {}, {}, {}, {}
    local n = 0
    local sampleFailed = false
    forEachPolyBlock(verts, blockSize, function(cx, cz, half)
        if sampleFailed then return end
        local ok, h = pcall(getTerrainHeightAtWorldPos, g_terrainNode, cx, 0, cz)
        if not ok or type(h) ~= "number" then
            sampleFailed = true
            return
        end
        n = n + 1
        xs[n], zs[n], halves[n], heights[n] = cx, cz, half, h
    end)
    if sampleFailed or n == 0 then return false end

    local dev = SoilValueMaps.computeReliefDeviations(heights, amplitude, minRange)
    if dev == nil then return false end

    -- BASE COAT FIRST, and it is not optional. The block loop below only paints
    -- blocks whose CENTRE falls inside the polygon (isPointInPoly), so pixels in
    -- the boundary blocks would be left untouched. The path this replaces used
    -- setPolygonRegion, which covers the polygon EXACTLY, so without this the
    -- organicMatter layer would lose its field edges on every machine where
    -- engine polygon ops work. paintPolygon takes the precise path when it can
    -- and the same block fallback when it cannot.
    -- [SF-52] the whole reseed reports one outcome: suppress the base-coat
    -- observation and report once at the end. pcall keeps the flag balanced.
    self._suppressGrowthObserve = true
    pcall(self.paintPolygon, self, key, verts, baseValue)
    self._suppressGrowthObserve = false

    -- Pass 2: overlay base + deviation over the same blocks. encode() clamps to
    -- the layer's range; on a decayed field sitting near its floor the clamp can
    -- absorb part of the deviation (the brief's measured "clamp residual").
    local def = entry.def
    local m   = entry.modifier
    for i = 1, n do
        local half = halves[i]
        m:setParallelogramWorldCoords(
            xs[i] - half, zs[i] - half, xs[i] + half, zs[i] - half, xs[i] - half, zs[i] + half,
            DensityCoordType.POINT_POINT_POINT)
        beforeLegacyWrite(self, key)
        m:executeSet(encode(baseValue + dev[i], def))
    end
    self:_markSyncDirtyVerts(key, verts)
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
    return true
end

--- Shift every written pixel of a field polygon by a semantic delta while
--- preserving spatial variation (daily processes, rain leaching, harvest
--- extraction). Deltas smaller than one raw step must be accumulated by the
--- caller (see SoilFertilitySystem field._mapPendingDelta) before calling.
--- Returns the nominal semantic shift, an outcome, and block counts on a guarded refusal.
--- An UNKNOWN write may already have touched pixels. A PARTIAL write stopped after completed blocks.
function SoilValueMaps:applyDeltaToPolygon(key, verts, delta, growthDomain, canWrite)
    if not self.available or not verts or #verts < 3 then return 0, "DEFERRED" end
    local entry = self.layers[key]
    if not entry then return 0, "DEFERRED" end
    local def = entry.def
    local upr = unitsPerRaw(def)
    local rawDelta = (delta >= 0) and math.floor(delta / upr) or -math.floor(-delta / upr)
    if rawDelta == 0 then return 0, "BELOW_STEP" end

    local m = entry.modifier
    local applied = rawDelta * upr
    local attempted, completed = 0, 0
    local function write(member, effect, filter, ...)
        if canWrite ~= nil and (canWrite() ~= true or self.layers[key] ~= entry
            or entry.modifier ~= m or m[member] ~= effect or filter ~= nil and entry.filter ~= filter) then
            return false
        end
        beforeLegacyWrite(self, key)
        attempted = attempted + 1
        local result = effect(m, ...)
        if canWrite ~= nil and result == false then return false end
        completed = completed + 1
        return true
    end
    local function refused()
        if canWrite ~= nil and attempted > 0 then pcall(self._markSyncDirtyVerts, self, key, verts) end
        local outcome = "REFUSED"
        if attempted > completed then outcome = "UNKNOWN"
        elseif completed > 0 then outcome = "PARTIAL" end
        return 0, outcome, { attempted = attempted, completed = completed }
    end
    local function setBlock(cx, cz, half)
        m:setParallelogramWorldCoords(
            cx - half, cz - half, cx + half, cz - half, cx - half, cz + half,
            DensityCoordType.POINT_POINT_POINT)
    end

    if self.hasExecuteAdd then
        -- Preserve the written range and its no-data sentinel.
        local rawLow = def.rawFloor or RAW_MIN
        local filter = entry.filter
        local function configure()
            if rawDelta > 0 then
                filter:setValueCompareParams(DensityValueCompareType.BETWEEN, rawLow, RAW_MAX - rawDelta)
            else
                filter:setValueCompareParams(DensityValueCompareType.BETWEEN, rawLow - rawDelta, RAW_MAX)
            end
        end
        if canWrite == nil then configure()
        elseif not pcall(configure) then return refused() end
        local function run()
            if entry.filter ~= filter then return false end
            return write("executeAdd", m.executeAdd, filter, rawDelta, filter)
        end
        local function guardedBlock(cx, cz, half)
            setBlock(cx, cz, half)
            return run()
        end
        if setPolygonRegion(self, m, verts) then
            local ok, wrote = pcall(run)
            if not ok then
                SoilLogger.debug("SoilValueMaps: executeAdd failed (%s) - disabling add path", tostring(wrote))
                self.hasExecuteAdd = false
                return refused()
            end
            if not wrote then return refused() end
        else
            local refusedBlock = false
            forEachPolyBlock(verts, 16, function(cx, cz, half)
                local ok, wrote
                if canWrite == nil then
                    setBlock(cx, cz, half)
                    ok, wrote = pcall(run)
                else
                    ok, wrote = pcall(guardedBlock, cx, cz, half)
                end
                if not ok and (canWrite == nil or attempted > completed) then self.hasExecuteAdd = false end
                if not ok or not wrote then
                    refusedBlock = true
                    return false
                end
            end, canWrite ~= nil)
            if refusedBlock then return refused() end
        end
    else
        -- A coarse read-shift-write still preserves variation between blocks.
        local function block(cx, cz, half)
            local current = self:readValueAtWorld(key, cx, cz)
            if current == nil then return true end
            setBlock(cx, cz, half)
            return write("executeSet", m.executeSet, nil, encode(current + applied, def))
        end
        if canWrite == nil then
            forEachPolyBlock(verts, 16, block)
        else
            local refusedBlock = false
            forEachPolyBlock(verts, 16, function(cx, cz, half)
                local ok, wrote = pcall(block, cx, cz, half)
                if not ok or not wrote then
                    refusedBlock = true
                    return false
                end
            end, true)
            if refusedBlock then return refused() end
        end
    end
    if canWrite ~= nil and attempted == 0 then return 0, "DEFERRED" end
    self:_markSyncDirtyVerts(key, verts)
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
    return applied, "APPLIED"
end

-- ─────────────────────────────────────────────────────────
-- Aimed raw-band operations (SF-43 asks 1 and 2)
-- ─────────────────────────────────────────────────────────
-- Everything above works in SEMANTIC units and derives its filter internally.
-- The two methods below work in RAW units and take the caller's own value band,
-- which is what a per-pixel day counter needs: it has to say "touch written
-- records but not bare ground, and not the ceiling either", and no existing
-- method can be aimed that way. applyDeltaToPolygon sets its filter from the
-- delta's SIGN purely as an overflow guard (:583/:585); that is not a band a
-- caller can choose.

-- Shared band arithmetic for the two aimed-delta methods below.
--
-- INVARIANT (SF-49 #6): the engine-safety window is INTERSECTED with the caller's
-- band, NEVER replaced. A caller band lying wholly outside the safe window is a
-- NO-OP on both sides - not a clamp, not a wrap. Silently widening a caller's band
-- back to the safe window would let a drying pass touch pixels the phase table
-- deliberately excluded.
--
-- Returns addLow, addHigh (nil = no add) and edgeLow, edgeHigh (nil = no edge
-- pass). The edge pass carries the pixels the add's guard had to exclude: they
-- saturate at the top for a positive delta and floor at the bottom for a negative
-- one, so a long step cannot leave a permanently frozen band at either end.
--
-- `floorRaw` (a negative delta only; RAW_MIN when nil) is where the edge pass parks a
-- pixel that cannot take the whole step (MAINTENANCE row 106). The add starts at
-- floorRaw + mag, so it never takes a pixel below the floor, and the edge pass takes
-- only pixels at or above the floor: a pixel the caller's band holds below it (the
-- reserved sentinel band) is left as it is, never raised to a value.
--
-- THE EDGE PASS RUNS BEFORE THE ADD, in both callers. Run after it, the edge window
-- also catches the pixels the add has just moved into it, and parks them at the
-- ceiling or the floor a second time: a wetting step over-wets, a catch-up over-ages
-- and a drying step over-dries by up to one step less one.
local function aimedWindows(rawDelta, rawLow, rawHigh, floorRaw)
    local addLow, addHigh, edgeLow, edgeHigh
    if rawDelta > 0 then
        addLow   = rawLow
        addHigh  = math.min(rawHigh, RAW_MAX - rawDelta)
        edgeLow  = math.max(rawLow,  RAW_MAX - rawDelta + 1)
        edgeHigh = rawHigh
    else
        local mag = -rawDelta
        floorRaw = floorRaw or RAW_MIN
        addLow   = math.max(rawLow, floorRaw + mag)
        addHigh  = rawHigh
        edgeLow  = math.max(rawLow, floorRaw)
        edgeHigh = math.min(rawHigh, floorRaw + mag - 1)
    end
    if addLow  > addHigh  then addLow,  addHigh  = nil, nil end
    if edgeLow > edgeHigh then edgeLow, edgeHigh = nil, nil end
    return addLow, addHigh, edgeLow, edgeHigh
end

--- [SF-43 ask 1] Add `rawDelta` to every pixel of a layer whose CURRENT raw value
--- lies inside the caller-aimed band [rawLow, rawHigh], then saturate the pixels
--- the add's guard window had to exclude.
---
--- THE FABRICATION FENCE (SF-43 invariant 2, the one non-negotiable): this method
--- NEVER falls through to the coarse block-walk that applyDeltaToPolygon uses when
--- executeAdd is missing. That fallback point-samples one block centre and
--- executeSets the whole 16 m block UNFILTERED, which births records on bare ground
--- and flattens the raster. On a layer whose whole meaning is "how long has this
--- exact spot had material on it", that is fabrication. If executeAdd is
--- unavailable we fail loudly and the caller stands the layer down. Honestly inert
--- beats quietly inventing.
---
---@return number|nil rawApplied  raw steps added; nil = REFUSED, stand the layer down
function SoilValueMaps:applyRawDeltaToLayer(key, rawDelta, rawLow, rawHigh, growthDomain)
    if not self.available then return nil end
    local entry = self.layers[key]
    if not entry then return nil end

    rawDelta = math.floor(tonumber(rawDelta) or 0)
    if rawDelta <= 0 then return 0 end
    -- A sleep longer than the raw span cannot be represented as an add; clamp it
    -- and let the saturating pass below carry everything the add cannot.
    if rawDelta > RAW_SPAN - 1 then rawDelta = RAW_SPAN - 1 end

    rawLow  = math.max(RAW_MIN, math.floor(tonumber(rawLow)  or RAW_MIN))
    rawHigh = math.min(RAW_MAX, math.floor(tonumber(rawHigh) or RAW_MAX))
    if rawLow > rawHigh then return 0 end

    if not self.hasExecuteAdd then
        SoilLogger.warning(
            "SoilValueMaps: executeAdd unavailable - REFUSING the aimed delta on '%s'. The block-walk " ..
            "fallback would invent records on bare ground, so this layer stands down instead.", key)
        return nil
    end

    local m      = entry.modifier
    local filter = entry.filter
    local half   = self.terrainSize * 0.5

    local function coverWholeMap()
        m:setParallelogramWorldCoords(
            -half, -half, half, -half, -half, half,
            DensityCoordType.POINT_POINT_POINT)
    end

    local addLow, addHigh, satLow, satHigh = aimedWindows(rawDelta, rawLow, rawHigh)

    -- Pass 1: the saturating pass. Pixels the add's guard window has to exclude but
    -- that rawDelta lived ticks WOULD have pushed to the ceiling are set there
    -- directly. Without this a long sleep leaves a permanently frozen band just
    -- below the ceiling: at rawDelta 30 a pixel sitting at 230 falls outside the add
    -- window on this tick and on every tick after it, forever.
    -- It runs FIRST (row 106): after the add it would also take the pixels the add
    -- had just carried into its window, and a catch-up of d days would age them by
    -- up to d - 1 days more than they lived.
    -- At rawDelta 1 (the ordinary daily tick) this window is empty by construction,
    -- so the normal path really is ONE engine call.
    if satLow then
        coverWholeMap()
        filter:setValueCompareParams(DensityValueCompareType.BETWEEN, satLow, satHigh)
        beforeLegacyWrite(self, key)
        local okSat, errSat = pcall(function() m:executeSet(RAW_MAX, filter) end)
        if not okSat then
            SoilLogger.warning("SoilValueMaps: saturating pass failed on '%s' (%s)", key, tostring(errSat))
        end
    end

    -- Pass 2: the add. Its window stops short of RAW_MAX - rawDelta so no pixel can
    -- overflow past the ceiling and wrap into the raw-0 no-data sentinel.
    if addLow then
        coverWholeMap()
        filter:setValueCompareParams(DensityValueCompareType.BETWEEN, addLow, addHigh)
        beforeLegacyWrite(self, key)
        local ok, err = pcall(function() m:executeAdd(rawDelta, filter) end)
        if not ok then
            self.hasExecuteAdd = false
            SoilLogger.warning("SoilValueMaps: executeAdd failed on '%s' (%s) - layer stands down",
                key, tostring(err))
            return nil
        end
    end

    self:markSyncLayerDirty(key)
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
    return rawDelta
end

--- [SF-49, the one new store ask] Apply `rawDelta` to the pixels of `verts` whose
--- CURRENT raw lies in the caller-aimed band [rawLow, rawHigh]. The polygon sibling
--- of applyRawDeltaToLayer, and the first method here that accepts a NEGATIVE delta
--- under a caller band - which is what a multiplicative drying curve needs, since
--- the engine write is additive and the curve is therefore a banded pass.
---
--- `opts.floorTo` / `opts.saturateTo` set where the edge pass parks the pixels the
--- add's guard had to exclude. The floor matters for a layer with a reserved
--- sentinel band: without it a drying step walks a low pixel straight down into the
--- sentinel, where it stops being a value and starts reading as a REFUSAL.
---
--- Same fabrication fence as its sibling: never falls back to the block-walk.
---@return number|nil rawApplied  nil = REFUSED, stand the layer down
function SoilValueMaps:applyRawDeltaToPolygonBand(key, verts, rawDelta, rawLow, rawHigh, opts, growthDomain)
    if not self.available or not verts or #verts < 3 then return nil end
    local entry = self.layers[key]
    if not entry then return nil end

    rawDelta = math.floor(tonumber(rawDelta) or 0)
    if rawDelta == 0 then return 0 end
    if rawDelta >  RAW_SPAN - 1 then rawDelta =  RAW_SPAN - 1 end
    if rawDelta < -(RAW_SPAN - 1) then rawDelta = -(RAW_SPAN - 1) end

    rawLow  = math.max(RAW_MIN, math.floor(tonumber(rawLow)  or RAW_MIN))
    rawHigh = math.min(RAW_MAX, math.floor(tonumber(rawHigh) or RAW_MAX))
    if rawLow > rawHigh then return 0 end

    if not self.hasExecuteAdd then
        SoilLogger.warning(
            "SoilValueMaps: executeAdd unavailable - REFUSING the banded delta on '%s'. The block-walk " ..
            "fallback would flatten the banded curve to a block average, so this layer stands down.", key)
        return nil
    end

    opts = opts or {}
    local edgeValue = (rawDelta > 0)
        and math.min(RAW_MAX, math.floor(tonumber(opts.saturateTo) or RAW_MAX))
        or  math.max(RAW_MIN, math.floor(tonumber(opts.floorTo)    or RAW_MIN))

    local m      = entry.modifier
    local filter = entry.filter
    local addLow, addHigh, edgeLow, edgeHigh =
        aimedWindows(rawDelta, rawLow, rawHigh, rawDelta < 0 and edgeValue or nil)

    -- A caller band wholly outside the safe window is a NO-OP on both sides.
    if addLow == nil and edgeLow == nil then return 0 end

    if not setPolygonRegion(self, m, verts) then
        SoilLogger.warning(
            "SoilValueMaps: polygon ops unavailable - REFUSING the banded delta on '%s'. The block-walk " ..
            "scales with area and degrades the banded curve to a block average.", key)
        return nil
    end

    -- The edge pass first (row 106): after the add it would also park the pixels the
    -- add had just carried into its window.
    if edgeLow then
        filter:setValueCompareParams(DensityValueCompareType.BETWEEN, edgeLow, edgeHigh)
        beforeLegacyWrite(self, key)
        local okEdge, errEdge = pcall(function() m:executeSet(edgeValue, filter) end)
        if not okEdge then
            SoilLogger.warning("SoilValueMaps: edge pass failed on '%s' (%s)", key, tostring(errEdge))
        end
    end

    if addLow then
        filter:setValueCompareParams(DensityValueCompareType.BETWEEN, addLow, addHigh)
        beforeLegacyWrite(self, key)
        local ok, err = pcall(function() m:executeAdd(rawDelta, filter) end)
        if not ok then
            self.hasExecuteAdd = false
            SoilLogger.warning("SoilValueMaps: executeAdd failed on '%s' (%s) - layer stands down",
                key, tostring(err))
            return nil
        end
    end

    self:_markSyncDirtyVerts(key, verts)
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
    return rawDelta
end

--- [SF-43 ask 2] Clear to raw 0 ("no record") ONLY the pixels inside `verts` whose
--- current raw lies in [rawLow, rawHigh]. The value filter is the entire point: a
--- record must be cleared where the material genuinely left, never wholesale.
---
--- Refuses (rather than approximating) when engine polygon ops are unavailable, for
--- the same reason ask 1 refuses: the block-walk would clear a 16 m block around
--- each sample, wiping neighbouring records. On this layer an over-broad clear is
--- not merely data loss - raw 0 lets BIRTH re-date the pixel as today, which
--- launders age in the one direction the design forbids.
---
---@return boolean cleared  false = REFUSED (nothing was written)
function SoilValueMaps:clearPolygonWhere(key, verts, rawLow, rawHigh, growthDomain)
    -- Clearing targets WRITTEN records, so the band floor is RAW_MIN here: raw 0 is
    -- already "no record" and there is nothing to clear.
    -- [SF-52] one write, one observation: setPolygonWhere reports the outcome; the
    -- domain rides through so this clear is attributed like a direct aimed write.
    rawLow = math.max(RAW_MIN, math.floor(tonumber(rawLow) or RAW_MIN))
    return self:setPolygonWhere(key, verts, 0, rawLow, rawHigh, growthDomain)
end

--- [SF-43] Set every pixel inside `verts` whose CURRENT raw lies in
--- [rawLow, rawHigh] to `rawValue`. The aimed-band sibling of paintPolygon.
---
--- The band floor may be 0 here, unlike the clear above, because "write only where
--- there is NO record yet" (band [0,0]) is precisely how BIRTH and MOVEMENT
--- INHERITANCE stay safe: a pixel that already carries an age is outside the band,
--- so arriving material can never lower an existing age. The merge rule is the
--- filter, not a read-compare-write the engine could race.
---
--- Refuses rather than approximating when polygon ops are unavailable, for the same
--- reason ask 1 refuses: the block-walk would paint whole 16 m blocks unfiltered,
--- inventing records on ground no machine touched.
---@return boolean written  false = REFUSED (nothing was written)
function SoilValueMaps:setPolygonWhere(key, verts, rawValue, rawLow, rawHigh, growthDomain, canWrite)
    if not self.available or not verts or #verts < 3 then return false end
    local entry = self.layers[key]
    if not entry then return false end

    rawValue = math.max(0, math.min(RAW_MAX, math.floor(tonumber(rawValue) or 0)))
    rawLow   = math.max(0,       math.floor(tonumber(rawLow)  or 0))
    rawHigh  = math.min(RAW_MAX, math.floor(tonumber(rawHigh) or RAW_MAX))
    if rawLow > rawHigh then return false end

    local m      = entry.modifier
    local filter = entry.filter
    if not setPolygonRegion(self, m, verts) then
        SoilLogger.warning(
            "SoilValueMaps: polygon ops unavailable - REFUSING the aimed write on '%s'. A block-walk " ..
            "would paint unfiltered 16 m blocks and invent records on untouched ground.", key)
        return false
    end

    filter:setValueCompareParams(DensityValueCompareType.BETWEEN, rawLow, rawHigh)
    if canWrite ~= nil and (not canWrite() or self.layers[key] ~= entry
        or entry.modifier ~= m or entry.filter ~= filter or m.executeSet ~= write) then return false end
    beforeLegacyWrite(self, key)
    local ok, err = pcall(function() m:executeSet(rawValue, filter) end)
    if not ok then
        SoilLogger.warning("SoilValueMaps: aimed write failed on '%s' (%s)", key, tostring(err))
        return false
    end
    self:_markSyncDirtyVerts(key, verts)
    self:_observeGrowthWrite(key, SoilValueMaps.GROWTH_WRITE_EXECUTED, growthDomain)
    return true
end

--- [SF-43] Highest raw value present inside `verts` within the band
--- [rawLow, rawHigh], or nil when the band holds no pixel there.
---
--- Used by the movement-inheritance probe, which walks bands DOWNWARD so a
--- destination inherits the OLDEST record found in the source work area. It exists
--- because readAverageOfPolygon must never be used for that question: an average
--- invents an age no pixel actually held.
---@return boolean|nil present  nil = refused (polygon ops unavailable)
function SoilValueMaps:hasAnyInBand(key, verts, rawLow, rawHigh)
    if not self.available or not verts or #verts < 3 then return false end
    local entry = self.layers[key]
    if not entry then return false end

    rawLow  = math.max(RAW_MIN, math.floor(tonumber(rawLow)  or RAW_MIN))
    rawHigh = math.min(RAW_MAX, math.floor(tonumber(rawHigh) or RAW_MAX))
    if rawLow > rawHigh then return false end

    local m      = entry.modifier
    local filter = entry.filter
    if not setPolygonRegion(self, m, verts) then return nil end

    filter:setValueCompareParams(DensityValueCompareType.BETWEEN, rawLow, rawHigh)
    local ok, _, pixels = pcall(function()
        local a, cnt, _ = m:executeGet(filter)
        return a, cnt
    end)
    if not ok then return nil end
    return (pixels or 0) > 0
end

--- [SF-49] Average RAW value over a polygon, counting ONLY pixels inside the
--- caller's band. The second use of the band parameter the aimed delta introduced.
---
--- This exists because readAverageOfPolygon below counts every WRITTEN pixel
--- (`BETWEEN(RAW_MIN, RAW_MAX)`), which on a layer with a reserved sentinel band
--- means the sentinel enters the sum as an ordinary number. On the wetness layer the
--- sentinel decodes to roughly nine percent - bone dry - so a single refusing cell
--- would quietly pull a mixed pickup toward FIT. The band lets the caller exclude it.
---
--- Returns the RAW mean, not a decoded value: the caller owns the meaning of raw on
--- a layer whose low band is a sentinel rather than a small number.
---@return number|nil rawAvg, number pixelCount
function SoilValueMaps:readAverageRawInBand(key, verts, rawLow, rawHigh)
    if not self.available or not verts or #verts < 3 then return nil, 0 end
    local entry = self.layers[key]
    if not entry then return nil, 0 end

    rawLow  = math.max(RAW_MIN, math.floor(tonumber(rawLow)  or RAW_MIN))
    rawHigh = math.min(RAW_MAX, math.floor(tonumber(rawHigh) or RAW_MAX))
    if rawLow > rawHigh then return nil, 0 end

    local m      = entry.modifier
    local filter = entry.filter
    filter:setValueCompareParams(DensityValueCompareType.BETWEEN, rawLow, rawHigh)

    local sum, pixels = 0, 0
    if setPolygonRegion(self, m, verts) then
        local ok, acc, n = pcall(function()
            local a, cnt, _ = m:executeGet(filter)
            return a, cnt
        end)
        if ok and n and n > 0 then sum, pixels = acc, n end
    else
        forEachPolyBlock(verts, 16, function(cx, cz, half)
            m:setParallelogramWorldCoords(
                cx - half, cz - half, cx + half, cz - half, cx - half, cz + half,
                DensityCoordType.POINT_POINT_POINT)
            local ok, acc, n = pcall(function()
                local a, cnt, _ = m:executeGet(filter)
                return a, cnt
            end)
            if ok and n and n > 0 then
                sum = sum + acc
                pixels = pixels + n
            end
        end)
    end

    if pixels <= 0 then return nil, 0 end
    return sum / pixels, pixels
end

--- Average semantic value over a field polygon via engine-side executeGet.
---@return number|nil avg, number pixelCount
--- Area-weighted mean of a layer over a polygon, counting only written pixels.
--- An optional external `DensityMapFilter` (e.g. a fruit-harvest-state filter built
--- by SF-14) is ANDed with the written-pixel filter on both the native polygon and
--- block-fallback branches, so the mean covers only pixels that are both written
--- and match the external mask. When the external filter is nil the call is
--- unchanged (one-filter executeGet). No new map, persistence file or allocator.
---@param key string
---@param verts table list of {x=, z=}
---@param externalFilter table|nil optional DensityMapFilter to AND with written pixels
---@return number|nil mean decoded value
---@return number pixels counted
function SoilValueMaps:readAverageOfPolygon(key, verts, externalFilter)
    if not self.available or not verts or #verts < 3 then return nil, 0 end
    local entry = self.layers[key]
    if not entry then return nil, 0 end
    local m = entry.modifier
    local filter = entry.filter
    -- Only count written pixels
    filter:setValueCompareParams(DensityValueCompareType.BETWEEN, RAW_MIN, RAW_MAX)

    local sum, pixels = 0, 0
    if setPolygonRegion(self, m, verts) then
        local ok, acc, n = pcall(function()
            local a, cnt, _ = m:executeGet(filter, externalFilter)
            return a, cnt
        end)
        if ok and n and n > 0 then sum, pixels = acc, n end
    else
        forEachPolyBlock(verts, 16, function(cx, cz, half)
            m:setParallelogramWorldCoords(
                cx - half, cz - half, cx + half, cz - half, cx - half, cz + half,
                DensityCoordType.POINT_POINT_POINT)
            local ok, acc, n = pcall(function()
                local a, cnt, _ = m:executeGet(filter, externalFilter)
                return a, cnt
            end)
            if ok and n and n > 0 then
                sum = sum + acc
                pixels = pixels + n
            end
        end)
    end

    if pixels <= 0 then return nil, 0 end
    return decode(sum / pixels, entry.def), pixels
end

--- [SF-73] The STRICT polygon read of one layer: the engine's own count of written
--- pixels against every pixel the polygon selects, on the exact polygon or not at
--- all. readAverageOfPolygon above falls back to coarse 16 m blocks when polygon
--- setup fails; a target dose must never be priced on that fallback, so this one
--- refuses (nil) instead. executeGet returns (sum, pixels matching, pixels total),
--- the order FSDensityMapUtil and DensityMapHeightUtil read (DensityMapHeightUtil.lua:107).
---@return number|nil rawSum, number|nil written, number|nil total
function SoilValueMaps:readPolygonStrict(key, verts)
    if not self.available or type(verts) ~= "table" or #verts < 3 then return nil end
    local entry = self.layers[key]
    if not entry then return nil end
    local m = entry.modifier
    local filter = entry.filter
    if not setPolygonRegion(self, m, verts) then return nil end
    filter:setValueCompareParams(DensityValueCompareType.BETWEEN, RAW_MIN, RAW_MAX)
    local ok, sum, written, total = pcall(function()
        local a, n, t = m:executeGet(filter)
        return a, n, t
    end)
    if not ok or type(written) ~= "number" or type(total) ~= "number" then return nil end
    return sum or 0, written, total
end

--- [SF-73] The raw a semantic value encodes to on a layer, and back.
---@return number|nil
function SoilValueMaps:encodeForLayer(key, value)
    local entry = self.layers[key]
    if not entry or type(value) ~= "number" then return nil end
    return encode(value, entry.def)
end

---@return number|nil
function SoilValueMaps:decodeForLayer(key, raw)
    local entry = self.layers[key]
    if not entry then return nil end
    return decode(raw, entry.def)
end

-- ─────────────────────────────────────────────────────────
-- Multiplayer sync support
-- Reads/writes coarse 4-bit state grids (top 4 bits) at a stride
-- so a join sync stays small; see NetworkEvents SoilValueMapChunkEvent.
--
-- [#995] SYNC BOOKKEEPING. A layer's checksum used to be a full walk of the sync
-- grid, getBitVectorMapPoint once per grid point: 512 x 512 = 262,144 engine calls
-- per layer, 3.1 million for twelve layers, in ONE tick, on the server at every
-- broadcast and on every client for every checksum event. And nothing carried a
-- write to the clients between broadcasts, so a drifted layer was re-sent whole.
-- Every engine write of a layer goes through this file (the writers above, the
-- seeders, and the client's own apply below), so each one marks the sync rows it
-- touched: DIRTY rows are what the clients are missing (NetworkEvents sends them as
-- PATCH chunks on the timer), STALE rows are what this side's cached per-row totals
-- no longer describe. The checksum is the sum of the cached row totals, refreshed
-- for stale rows only, a bounded number of rows per tick.
-- ─────────────────────────────────────────────────────────

SoilValueMaps.SYNC_GRID = 512   -- synced grid is at most SYNC_GRID x SYNC_GRID

function SoilValueMaps:getSyncStride()
    return math.max(1, math.floor(self.resolution / SoilValueMaps.SYNC_GRID))
end

--- Number of sync-grid rows (and columns) at this resolution.
function SoilValueMaps:getSyncRowCount()
    return math.floor(self.resolution / self:getSyncStride())
end

--- One layer's sync state, created on first use with every row stale (unread).
local function syncState(self, key)
    self._sync = self._sync or {}
    local st = self._sync[key]
    if st == nil then
        local n = self:getSyncRowCount()
        st = { rowSum = {}, rowNonZero = {}, sum = 0, nonZero = 0,
               stale = {}, staleCount = n, dirty = {}, dirtyCount = 0 }
        for gy = 0, n - 1 do st.stale[gy] = true end
        self._sync[key] = st
    end
    return st
end

--- Mark sync rows gy0..gy1 (0-based, clamped to the grid) of `key` as written:
--- dirty for the next patch round and stale for the next checksum.
function SoilValueMaps:markSyncRowsDirty(key, gy0, gy1)
    if self.layers[key] == nil then return end
    local n = self:getSyncRowCount()
    if n <= 0 then return end
    local a = math.max(0, math.floor(math.min(gy0, gy1)))
    local b = math.min(n - 1, math.floor(math.max(gy0, gy1)))
    if a > b then return end
    local st = syncState(self, key)
    for gy = a, b do
        if not st.dirty[gy] then st.dirty[gy] = true; st.dirtyCount = st.dirtyCount + 1 end
        if not st.stale[gy] then st.stale[gy] = true; st.staleCount = st.staleCount + 1 end
    end
end

--- Mark rows STALE only: this side's cached totals no longer describe them, but no
--- client is owed them (the receiving side's own apply of a chunk).
function SoilValueMaps:markSyncRowsStale(key, gy0, gy1)
    if self.layers[key] == nil then return end
    local n = self:getSyncRowCount()
    if n <= 0 then return end
    local a = math.max(0, math.floor(math.min(gy0, gy1)))
    local b = math.min(n - 1, math.floor(math.max(gy0, gy1)))
    if a > b then return end
    local st = syncState(self, key)
    for gy = a, b do
        if not st.stale[gy] then st.stale[gy] = true; st.staleCount = st.staleCount + 1 end
    end
end

--- Mark every sync row of `key` (a whole-layer write).
function SoilValueMaps:markSyncLayerDirty(key)
    self:markSyncRowsDirty(key, 0, self:getSyncRowCount() - 1)
end

--- A world z range touches the sync rows whose sampled pixel line pz = gy * stride
--- lies in the written pixel lines [pz0, pz1]: floor(pz0 / stride) .. floor(pz1 / stride),
--- with pz mapped as worldToPixel maps it.
function SoilValueMaps:_markSyncDirtyZ(key, z0, z1)
    -- No terrain yet (terrainSize is 0 from the constructor until the load at
    -- getTerrainSize): there are no pixels to mark, and nothing to sync.
    if type(self.terrainSize) ~= "number" or self.terrainSize <= 0 then return end
    if not self.available or self.layers[key] == nil then return end
    local half = self.terrainSize * 0.5
    local res  = self.resolution
    local lo, hi = math.min(z0, z1), math.max(z0, z1)
    local pz0 = math.max(0, math.min(res - 1, math.floor((lo + half) / self.terrainSize * res)))
    local pz1 = math.max(0, math.min(res - 1, math.floor((hi + half) / self.terrainSize * res)))
    local stride = self:getSyncStride()
    self:markSyncRowsDirty(key, math.floor(pz0 / stride), math.floor(pz1 / stride))
end

--- The z extent of a polygon's vertices.
function SoilValueMaps:_markSyncDirtyVerts(key, verts)
    if type(verts) ~= "table" then return end
    local lo, hi
    for _, v in ipairs(verts) do
        if type(v) == "table" and type(v.z) == "number" then
            if lo == nil or v.z < lo then lo = v.z end
            if hi == nil or v.z > hi then hi = v.z end
        end
    end
    if lo ~= nil then self:_markSyncDirtyZ(key, lo, hi) end
end

--- Re-read one sync row from the engine, fold it into the cached totals and clear
--- it from the stale set. Returns the row, or nil when the layer is absent.
function SoilValueMaps:refreshSyncRow(key, gy)
    local row = self:readSyncRow(key, gy)
    if row == nil then return nil end
    local st = syncState(self, key)
    local sum, nonZero = 0, 0
    for _, state in ipairs(row) do
        sum = sum + state
        if state > 0 then nonZero = nonZero + 1 end
    end
    if st.rowSum[gy] ~= nil then
        st.sum     = st.sum - st.rowSum[gy]
        st.nonZero = st.nonZero - st.rowNonZero[gy]
    end
    st.rowSum[gy], st.rowNonZero[gy] = sum, nonZero
    st.sum, st.nonZero = st.sum + sum, st.nonZero + nonZero
    if st.stale[gy] then st.stale[gy] = nil; st.staleCount = st.staleCount - 1 end
    return row
end

--- The rows whose cached totals cannot be trusted (never read, or written since),
--- ascending.
function SoilValueMaps:getSyncStaleRows(key)
    local out = {}
    if self.layers[key] == nil then return out end
    local st = syncState(self, key)
    for gy = 0, self:getSyncRowCount() - 1 do
        if st.stale[gy] then out[#out + 1] = gy end
    end
    return out
end

--- The rows written since the last take, ascending, left in place (a read for the
--- bench and the debug stats; production takes them).
function SoilValueMaps:getSyncDirtyRows(key)
    local out = {}
    if self.layers[key] == nil then return out end
    local st = syncState(self, key)
    for gy in pairs(st.dirty) do out[#out + 1] = gy end
    table.sort(out)
    return out
end

--- Whether row gy of `key` has been written since the last take: the live mark, read
--- in place (the round's refresh loop, judging a row on its list at its own refresh).
function SoilValueMaps:isSyncRowDirty(key, gy)
    if self.layers[key] == nil then return false end
    return syncState(self, key).dirty[gy] == true
end

--- Take (and clear) the rows written since the last take, ascending: what a patch
--- round sends. A write that lands after the take goes to the next round.
function SoilValueMaps:takeSyncDirtyRows(key)
    local out = {}
    if self.layers[key] == nil then return out end
    local st = syncState(self, key)
    for gy in pairs(st.dirty) do out[#out + 1] = gy end
    table.sort(out)
    st.dirty, st.dirtyCount = {}, 0
    return out
end

--- The cached checksum: the sum of states and the non-zero count over the cached
--- rows, and how many rows are stale (0 means the pair describes the map as last
--- read). A caller that needs the current map refreshes the stale rows first.
function SoilValueMaps:getSyncChecksum(key)
    if self.layers[key] == nil then return nil end
    local st = syncState(self, key)
    return st.sum, st.nonZero, st.staleCount
end

--- The full walk (the old sfComputeLayerChecksum): every grid point read once. The
--- reference the bench holds the cache against; production never calls it.
function SoilValueMaps:computeSyncChecksumFullWalk(key)
    local sum, nonZero = 0, 0
    for gy = 0, self:getSyncRowCount() - 1 do
        local row = self:readSyncRow(key, gy)
        if row then
            for _, state in ipairs(row) do
                sum = sum + state
                if state > 0 then nonZero = nonZero + 1 end
            end
        end
    end
    return sum, nonZero
end

--- Read one sync row (grid row `gy`, 0-based) as an array of 4-bit states.
function SoilValueMaps:readSyncRow(key, gy)
    local entry = self.layers[key]
    if not entry then return nil end
    local stride = self:getSyncStride()
    local n = math.floor(self.resolution / stride)
    local pz = math.min(self.resolution - 1, gy * stride)
    local row = {}
    for gx = 0, n - 1 do
        local px = math.min(self.resolution - 1, gx * stride)
        local raw = getBitVectorMapPoint(entry.bvm, px, pz, 0, NUM_CHANNELS) or 0
        row[gx + 1] = math.floor(raw / 16)   -- top 4 bits = display state
    end
    return row
end

--- Wipe an entire value-map layer to raw 0 ("no data"). Used before a layer
--- resync so residual local paint cannot survive a server stream that only
--- paints non-zero states into empty cells.
function SoilValueMaps:clearLayer(key)
    local entry = self.layers[key]
    if not entry or not entry.modifier then return end
    local m = entry.modifier
    local half = self.terrainSize * 0.5
    m:setParallelogramWorldCoords(
        -half, -half, half, -half, -half, half,
        DensityCoordType.POINT_POINT_POINT)
    beforeLegacyWrite(self, key)
    m:executeSet(0)
    self:markSyncLayerDirty(key)
end

--- Apply one received sync row: paints stride-sized blocks with the state's
--- mid-range semantic value. State 0 = no data and MUST clear residual paint
--- (executeSet 0); skipping zeros left stale pixels that made checksums diverge.
function SoilValueMaps:applySyncRow(key, gy, row)
    local entry = self.layers[key]
    if not entry then return end
    local m = entry.modifier
    local stride = self:getSyncStride()
    local mPerPx = self.terrainSize / self.resolution
    local blockM = stride * mPerPx
    local half = self.terrainSize * 0.5

    local wz = (gy * stride) * mPerPx - half
    local gx = 0
    local n = #row
    while gx < n do
        local state = row[gx + 1] or 0
        -- Run-length: extend over identical neighbouring states for fewer modifier calls
        local runStart = gx
        while gx + 1 < n and row[gx + 2] == state do gx = gx + 1 end
        local raw = 0
        if state > 0 then
            raw = math.min(RAW_MAX, state * 16 + 8)   -- mid of the 16-raw band
        end
        local x1 = (runStart * stride) * mPerPx - half
        local x2 = ((gx + 1) * stride) * mPerPx - half
        m:setParallelogramWorldCoords(
            x1, wz, x2, wz, x1, wz + blockM,
            DensityCoordType.POINT_POINT_POINT)
        beforeLegacyWrite(self, key)
        m:executeSet(raw)
        gx = gx + 1
    end
    -- The receiving side's cache no longer describes this row; it owes no client a patch.
    self:markSyncRowsStale(key, gy, gy)
end

-- ─────────────────────────────────────────────────────────
-- Debug / stats
-- ─────────────────────────────────────────────────────────

function SoilValueMaps:getDebugStats()
    if not self.available then return "SoilValueMaps: unavailable" end
    local lines = { string.format("SoilValueMaps: %dpx / %.0fm terrain (%.1f m/px), loadedFromSave=%s, executeAdd=%s, polygonOps=%s",
        self.resolution, self.terrainSize, self.terrainSize / self.resolution,
        tostring(self.loadedFromSave), tostring(self.hasExecuteAdd), tostring(self.hasPolygonOps)) }
    for _, def in ipairs(SoilValueMaps.LAYER_DEFS) do
        local entry = self.layers[def.key]
        if entry then
            local cx, cz = 0, 0
            local v = self:readValueAtWorld(def.key, cx, cz)
            lines[#lines + 1] = string.format("  %s: bvm=%s loaded=%s valueAt(0,0)=%s",
                def.key, tostring(entry.bvm), tostring(entry.loaded), tostring(v))
        end
    end
    return table.concat(lines, "\n")
end
