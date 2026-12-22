---@class SoilMapOverlay
SoilMapOverlay = SoilMapOverlay or {}
local SoilMapOverlay_mt = Class(SoilMapOverlay)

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

-- Word-wrap a string into lines that fit maxWidth at the given size. Uses the
-- engine's getTextWidth so measurement matches renderText exactly; keeps the
-- current bold state, so callers set setTextBold before this.
local function wrapText(text, size, maxWidth)
    if type(text) ~= "string" or text == "" then return { "" } end
    if getTextWidth == nil or maxWidth <= 0 then return { text } end
    local words = {}
    for w in text:gmatch("%S+") do
        words[#words + 1] = w
    end
    if #words == 0 then return { "" } end
    local lines, cur = {}, ""
    for _, w in ipairs(words) do
        local probe = cur == "" and w or (cur .. " " .. w)
        if cur ~= "" and getTextWidth(size, probe) > maxWidth then
            lines[#lines + 1] = cur
            cur = w
        else
            cur = probe
        end
    end
    if cur ~= "" then lines[#lines + 1] = cur end
    return lines
end

-- ── Constants ─────────────────────────────────────────────
SoilMapOverlay.LAYER_COUNT    = 12
SoilMapOverlay.ALPHA          = 0.72

-- Sampling constants
SoilMapOverlay.SAMPLE_UPDATE_INTERVAL_MS = 2000
SoilMapOverlay.POLYGON_STEP        = 10  -- world-unit grid spacing for polygon sampling (meters)
SoilMapOverlay.MINIMAP_POLYGON_STEP = 12  -- world-unit step for minimap polygon fill - denser for solid-fill look
SoilMapOverlay.MINIMAP_DOT_SIZE     = 4   -- screen pixels per fill point (overlapping dots = solid field fill)
-- Point budgets per density level (1=Low, 2=Medium, 3=High).
-- These are the BASE values for a standard 2048m map. At runtime the budget is
-- scaled up proportionally with terrain size so large maps (4x, 16x, 64x) get the
-- same visual coverage density without hitting the cap mid-field-list.
SoilMapOverlay.DENSITY_POINTS   = {8000, 20000, 40000}

-- Field-expansion sampling: Field.polygonPoints is static and never grows when a
-- player plows to enlarge a field, so the polygon alone misses the new area (#672).
-- The fill scan widens the polygon bounding box by this many cells on every side,
-- unions in the farmland bounding box when available, and accepts off-polygon cells
-- that the engine reports as live field ground belonging to the same farmland.
SoilMapOverlay.EXPANSION_MARGIN_CELLS = 8     -- widen polygon AABB by N cells/side
SoilMapOverlay.MAX_SCAN_CELLS         = 12000 -- per-farmland guard against a bogus bbox

-- Status colors kept for colorblind fallback and any legacy uses
SoilMapOverlay.C_POOR = {0.88, 0.25, 0.25}
SoilMapOverlay.C_FAIR = {0.90, 0.82, 0.18}
SoilMapOverlay.C_GOOD = {0.25, 0.85, 0.25}
-- Okabe-Ito colorblind-safe palette (orange / yellow / blue)
SoilMapOverlay.CB_POOR = {0.90, 0.37, 0.00}
SoilMapOverlay.CB_FAIR = {0.94, 0.86, 0.00}
SoilMapOverlay.CB_GOOD = {0.00, 0.45, 0.70}

-- Unscouted-disease tone: neutral, desaturated, brightness-distinct from the
-- pressure ramp in both palettes so colourblind players can tell it apart.
SoilMapOverlay.C_UNKNOWN  = {0.55, 0.57, 0.60}
SoilMapOverlay.CB_UNKNOWN = {0.38, 0.40, 0.43}

-- ── Gradient helpers ──────────────────────────────────────
-- Shared red→amber→green gradient.  t=0 is worst (red), t=1 is best (green).
-- These are the same three stop-colors used in drawHealthGradientBar.
-- [SF-50] pH-only 4-stop gradient (George CLOSED DESIGN 19:12; Wizard wants
-- deeper multi-stage colour on the pH layer specifically). Stops: deep red ->
-- amber -> bright green -> deep green, linearly interpolated. Every other
-- layer stays on healthGradient below. Over-limed (>7.0) reaches this with
-- t=0 from layerValueToT and lands on the deep-red stop, as before.
local PH_STOPS = {
    { 0.00, 0.88, 0.10, 0.10 },  -- deep red
    { 0.33, 0.90, 0.70, 0.10 },  -- amber
    { 0.66, 0.30, 0.90, 0.30 },  -- bright green
    { 1.00, 0.10, 0.50, 0.10 },  -- deep green
}
local function pHGradient(t)
    t = math.max(0, math.min(1, t))
    for i = 1, #PH_STOPS - 1 do
        local s0, s1 = PH_STOPS[i], PH_STOPS[i + 1]
        if t <= s1[1] then
            local a = (t - s0[1]) / (s1[1] - s0[1])
            return s0[2] + (s1[2] - s0[2]) * a,
                   s0[3] + (s1[3] - s0[3]) * a,
                   s0[4] + (s1[4] - s0[4]) * a
        end
    end
    local last = PH_STOPS[#PH_STOPS]
    return last[2], last[3], last[4]
end

local function healthGradient(t)
    t = math.max(0, math.min(1, t))
    local r, g, b
    if t <= 0.5 then
        local a = t / 0.5
        r = 0.88 + (0.90 - 0.88) * a
        g = 0.25 + (0.82 - 0.25) * a
        b = 0.25 + (0.18 - 0.25) * a
    else
        local a = (t - 0.5) / 0.5
        r = 0.90 + (0.25 - 0.90) * a
        g = 0.82 + (0.85 - 0.82) * a
        b = 0.18 + (0.25 - 0.18) * a
    end
    return r, g, b
end

-- Normalises a raw per-layer value to a 0-1 health fraction (0=worst, 1=best).
-- layerIdx: 1=N, 2=P, 3=K, 4=pH, 5=OM, 6=Urgency, 7=Weed, 8=Pest, 9=Disease, 10=Compaction
local function layerValueToT(layerIdx, val)
    if     layerIdx == 1 then return math.max(0, math.min(1, val / 100))        -- N   0-100
    elseif layerIdx == 2 then return math.max(0, math.min(1, val / 100))        -- P   0-100
    elseif layerIdx == 3 then return math.max(0, math.min(1, val / 100))        -- K   0-100
    elseif layerIdx == 4 then
        -- [SF-49] Continuous pH ramp (George CLOSED DESIGN 16:08). The old
        -- discrete 0.5/1.0 bands rendered mid-pass 6.29 and overlap 6.60 as
        -- similar tints even though the painted VALUES were right - TEST 15:54
        -- failed on legend alone. Ramping 5.5->6.5 across fair (0..0.5) and
        -- 6.5->7.0 across optimal (0.5..1.0) makes 6.29 read amber (~0.395)
        -- and 6.60 read greener (~0.60). Over-limed >7.0 stays poor (0.0).
        local pH = val or 7.0
        if pH >= 6.5 and pH <= 7.0 then
            return 0.5 + (pH - 6.5) / (7.0 - 6.5) * 0.5
        elseif pH > 7.0 then
            return 0.0
        elseif pH >= 5.5 then
            return (pH - 5.5) / (6.5 - 5.5) * 0.5
        else
            return 0.0
        end
    elseif layerIdx == 5 then return math.max(0, math.min(1, val / 4.0))        -- OM  0-10, green at 4+
    elseif layerIdx == 10 then                                                   -- Compaction: steep ramp so a
        -- single heavy pass (~8%) already reads as a warning tint, not "good" green.
        -- 0% = green, ~40%+ = full red (rather than the gentle 0-100 ramp below).
        return math.max(0, math.min(1, 1 - val / 40))
    elseif layerIdx == 11 then return math.max(0, math.min(1, val / 100))       -- Yield 0-100, high = good (not inverted)
    else   return math.max(0, math.min(1, 1 - val / 100)) end                   -- pressure/urgency layers: inverted
end

-- Per-layer accent color
SoilMapOverlay.LAYER_ACCENT = {
    [0] = {0.45, 0.45, 0.45},  -- Off:     grey
    [1] = {0.20, 0.55, 1.00},  -- N:       blue
    [2] = {1.00, 0.55, 0.10},  -- P:       orange
    [3] = {0.65, 0.25, 0.90},  -- K:       purple
    [4] = {0.10, 0.78, 0.75},  -- pH:      teal
    [5] = {0.60, 0.35, 0.10},  -- OM:      brown
    [6] = {0.95, 0.25, 0.25},  -- Urgency: red
    [7] = {0.20, 0.70, 0.20},  -- Weed:    dark green
    [8] = {0.85, 0.75, 0.10},  -- Pest:    amber
    [9] = {0.80, 0.10, 0.80},  -- Disease: magenta
    [10] = {0.55, 0.30, 0.10}, -- Compaction: dark brown/orange
    [11] = {0.35, 0.85, 0.45}, -- Yield: green (high = good)
    [12] = {0.28, 0.78, 0.38}, -- Organic status: certified green
}

-- Organic status map (layer 12): ruled colour family. Conventional is untinted
-- (collapses with no-data). Transition = amber; certified = green. Categories,
-- never a quality ramp.
SoilMapOverlay.C_ORG_TRANS  = {1.00, 0.72, 0.18}
SoilMapOverlay.C_ORG_CERT   = {0.28, 0.78, 0.38}
SoilMapOverlay.CB_ORG_TRANS = {0.90, 0.60, 0.00}
SoilMapOverlay.CB_ORG_CERT  = {0.00, 0.70, 0.45}

-- i18n key per layer index (0 = Off)
SoilMapOverlay.LAYER_KEYS = {
    [0] = "sf_map_layer_off",
    [1] = "sf_map_layer_n",
    [2] = "sf_map_layer_p",
    [3] = "sf_map_layer_k",
    [4] = "sf_map_layer_ph",
    [5] = "sf_map_layer_om",
    [6] = "sf_map_layer_urgency",
    [7] = "sf_map_layer_weed",
    [8] = "sf_map_layer_pest",
    [9] = "sf_map_layer_disease",
    [10] = "sf_map_layer_compaction",
    [11] = "sf_map_layer_yield",
    [12] = "sf_map_layer_organic_status",
}

-- i18n key per layer description, shown in the info box under the health
-- summary when that layer is selected (mirrors LAYER_KEYS indices).
SoilMapOverlay.LAYER_DESC_KEYS = {
    [1]  = "sf_map_layer_desc_n",
    [2]  = "sf_map_layer_desc_p",
    [3]  = "sf_map_layer_desc_k",
    [4]  = "sf_map_layer_desc_ph",
    [5]  = "sf_map_layer_desc_om",
    [6]  = "sf_map_layer_desc_urgency",
    [7]  = "sf_map_layer_desc_weed",
    [8]  = "sf_map_layer_desc_pest",
    [9]  = "sf_map_layer_desc_disease",
    [10] = "sf_map_layer_desc_compaction",
    [11] = "sf_map_layer_desc_yield",
    [12] = "sf_map_layer_desc_organic_status",
}

-- English fallback so the info box still reads if a translation is missing.
SoilMapOverlay.LAYER_DESC_FALLBACK = {
    [1]  = "Nitrogen. Depletes fast, every harvest. Apply UAN, urea or manure.",
    [2]  = "Phosphorus. Slow depletion, root crops. Apply MAP or DAP.",
    [3]  = "Potassium. Root crops deplete this heavily. Apply Potash.",
    [4]  = "Soil acidity. Target range: 6.5 - 7.0.",
    [5]  = "Organic matter. Builds slowly over many seasons.",
    [6]  = "Fields that need treatment soonest, highest first.",
    [7]  = "Weed pressure per field.",
    [8]  = "Pest pressure per field.",
    [9]  = "Disease pressure per field. Unscouted ground reads unknown.",
    [10] = "Soil compaction from heavy machinery.",
    [11] = "Expected yield level from current soil.",
    [12] = "Organic certification: conventional, transition or certified.",
}

-- Inverted layers: high value = bad (urgency / pressures). Yield (11) is NOT here:
-- high yield = good, so it uses the normal low→red / high→green ramp.
SoilMapOverlay.INVERTED_LAYERS = {[6]=true,[7]=true,[8]=true,[9]=true,[10]=true}

-- Minimap zoom: class-level so layout hooks (which have no self) can read it.
-- Levels: 1=default, 2=2× zoom in, 4=4× zoom in.
SoilMapOverlay.minimapZoomLevels   = {1, 2, 4}
SoilMapOverlay.minimapZoomFactor   = 1   -- target zoom level
SoilMapOverlay.minimapZoomSmoothed = 1   -- smooth-interpolated value

-- ── Constructor ───────────────────────────────────────────

---@param soilSystem SoilFertilitySystem
---@param settings Settings
---@return SoilMapOverlay
function SoilMapOverlay.new(soilSystem, settings)
    local self = setmetatable({}, SoilMapOverlay_mt)
    self.soilSystem    = soilSystem
    self.settings      = settings

    self.samplePoints = {}
    self.displayValues = nil
    self.nextSampleUpdateTime = 0
    self.isMapOpen = false
    self.isReady = false

    -- Cache of polygon fill points per field: fieldId → array of {x, z} world coords.
    -- Populated lazily in getFarmlandFillPoints; cleared on requestRefresh.
    self.fieldPolyCache = {}

    -- Minimap overlay: one centroid dot per field (updated on same cadence as samplePoints)
    self.minimapCentroids = {}
    self.nextMinimapUpdateTime = 0

    -- Manual Button Rects for click detection
    self.buttonRects = {}

    -- Cell inspection tooltip: set by onMapClick, cleared on layer change or re-click
    self.selectedCell = nil   -- { worldX, worldZ, farmlandId, info }
    self.fineGridMapPoints = {}
    self.fineGridMapField = nil
    self.nextFineGridWindowTime = 0

    -- PDA DMV double-buffer overlay (async density-map visualization)
    self._pdaDMVAvailable  = false
    self._pdaOverlays      = {nil, nil}
    self._pdaShowIdx       = 1
    self._pdaBuildIdx      = 2
    self._pdaBuildInFlight = false
    self._pdaBuildHandle   = nil
    self._pdaHasShownOnce  = false
    self._pdaUsingDMV      = false
    self._pdaActiveLayer   = -1
    self._pdaNextBuildMs   = 0

    return self
end

-- ── Initialize ────────────────────────────────────────────

function SoilMapOverlay:initialize()
    SoilLogger.info("SoilMapOverlay: initialized (DMF Heatmap Mode)")
    self:installMinimapZoomHooks()

    if createDensityMapVisualizationOverlay and not g_dedicatedServer then
        local resX, resY = 1024, 1024
        local mog = g_currentMission and g_currentMission.mapOverlayGenerator
        if mog and MapOverlayGenerator and MapOverlayGenerator.OVERLAY_RESOLUTION then
            local fsRes = MapOverlayGenerator.OVERLAY_RESOLUTION.FOLIAGE_STATE
            if fsRes and fsRes[1] and fsRes[2] then resX, resY = fsRes[1], fsRes[2] end
        end
        self._pdaOverlays[1] = createDensityMapVisualizationOverlay("SF_PDAHeatmapA", resX, resY)
        self._pdaOverlays[2] = createDensityMapVisualizationOverlay("SF_PDAHeatmapB", resX, resY)
        self._pdaDMVAvailable = (self._pdaOverlays[1] ~= nil and self._pdaOverlays[2] ~= nil)
        if self._pdaDMVAvailable then
            SoilLogger.info("[OK] SoilMapOverlay PDA DMV overlays created (%dx%d)", resX, resY)
        else
            SoilLogger.warning("SoilMapOverlay: PDA DMV overlay creation failed - polygon fallback active")
        end
    end
end

-- ── Delete ────────────────────────────────────────────────

function SoilMapOverlay:delete()
    -- Cancel the in-flight build FIRST. _pdaBuildHandle aliases one of the
    -- overlays freed below, and nothing may look at it after the native object
    -- is gone.
    self._pdaBuildInFlight = false
    self._pdaBuildHandle   = nil

    -- RESET, THEN DELETE, which is the order the base game's own
    -- MapOverlayGenerator:delete uses (MapOverlayGenerator.lua:33-38). Reset
    -- detaches the density maps the overlay still references; dropping the Lua
    -- reference alone (which is what stood here) left the native object alive
    -- and still pointing at soilSystem.valueMaps, so when SoilFertilityManager
    -- went on to delete soilSystem the engine found the dangling reference and
    -- warned. Deleting without resetting would leave the same window open.
    local overlays = self._pdaOverlays
    if overlays ~= nil then
        for i = 1, 2 do
            local ov = overlays[i]
            if ov ~= nil and ov ~= 0 then
                if resetDensityMapVisualizationOverlay ~= nil then
                    resetDensityMapVisualizationOverlay(ov)
                end
                if delete ~= nil then delete(ov) end
            end
        end
    end

    -- Emptied rather than left holding freed handles, so a second delete is a
    -- no-op and a fresh initialize starts clean.
    self._pdaOverlays      = {}
    self._pdaDMVAvailable  = false
    self.samplePoints      = {}
    SoilLogger.info("SoilMapOverlay: deleted")
end

-- ── PDA Integration ───────────────────────────────────────

function SoilMapOverlay:getDisplayValues()
    -- Return empty table to keep native code happy, but we draw manually
    return {}
end

function SoilMapOverlay:getAverageHealth()
    if not self.soilSystem or not self.soilSystem.fieldData then return 0.75 end
    
    local sum = 0
    local count = 0
    for farmlandId, _ in pairs(self.soilSystem.fieldData) do
        sum = sum + self.soilSystem:getFieldUrgency(farmlandId)
        count = count + 1
    end
    
    if count == 0 then return 1.0 end
    
    local avgUrgency = sum / count
    return math.clamp(1.0 - (avgUrgency / 100), 0, 1)
end

function SoilMapOverlay:getDefaultFilterState()
    return {}
end

function SoilMapOverlay:getSelectedFilterCount(filterStates)
    return 0
end

function SoilMapOverlay:requestRefresh()
    self.nextSampleUpdateTime  = 0
    self.nextMinimapUpdateTime = 0
    self.fieldPolyCache        = {}
    self._pdaNextBuildMs       = 0
    self._pdaActiveLayer       = -1   -- force DMV rebuild on next draw
    -- Growth inspect re-reads on the next tooltip draw (page OPEN / REFRESH),
    -- one frame later than whatever asked, never inside a boundary message.
    self._growthReread         = true
end

-- ── Layer selection ───────────────────────────────────────

function SoilMapOverlay:setLayer(layerIdx)
    if self.settings.activeMapLayer == layerIdx then return end
    self.settings.activeMapLayer = layerIdx
    self.selectedCell = nil  -- dismiss tooltip on layer switch
    self:requestRefresh()
    SoilLogger.debug("SoilMapOverlay: layer set to %d (%s)", layerIdx, g_i18n:getText(SoilMapOverlay.LAYER_KEYS[layerIdx] or "unknown"))
end

function SoilMapOverlay:cycleLayer()
    -- 0 is the off state and the cycle must reach it: (active % LAYER_COUNT) + 1 can only
    -- produce 1..LAYER_COUNT, so once a player pressed the key they could never turn the
    -- overlay off again (R7, 2026-11-18 shoot, SHOT LOG row R7). Lap 0,1,...,COUNT,0.
    local active = self.settings.activeMapLayer or 0
    local next = active + 1
    if active < 0 or next > SoilMapOverlay.LAYER_COUNT then next = 0 end
    self:setLayer(next)
end

-- Alias used by SoilMapFrame; equivalent to requestRefresh
function SoilMapOverlay:requestGenerate()
    self:requestRefresh()
end

-- ── PDA DMV overlay (density-map visualization) ───────────

-- Maps SoilMapOverlay layer index → SoilLayerSystem field key for GRLE layers.
-- Layer 6 (urgency) is computed and has no GRLE; layer 7 (weed) uses WeedSystem.
local PDA_LAYER_GRLE = {
    [1]  = "nitrogen",
    [2]  = "phosphorus",
    [3]  = "potassium",
    [4]  = "pH",
    [5]  = "organicMatter",
    [8]  = "pestPressure",
    [9]  = "diseasePressure",
    [10] = "compaction",
}

-- REFINED: layer index → SoilValueMaps key. These runtime bit vector maps exist
-- on EVERY map (no GRLE authoring needed), so the engine DMV overlay - the same
-- pipeline Precision Farming uses - becomes the primary PDA render path.
-- Layer 7 (weed) prefers the game-native weed foliage map when the terrain has
-- one (handled first in _pdaKickBuild); this entry is its universal fallback.
local PDA_LAYER_VM = {
    [1]  = "nitrogen",
    [2]  = "phosphorus",
    [3]  = "potassium",
    [4]  = "pH",
    [5]  = "organicMatter",
    [6]  = "urgency",
    [7]  = "weedPressure",
    [8]  = "pestPressure",
    [9]  = "diseasePressure",
    [10] = "compaction",
    [11] = "yieldEfficiency",
    [12] = "organicStatus",
}

function SoilMapOverlay:_pdaPollBuildFinished()
    if not self._pdaBuildInFlight or not self._pdaBuildHandle then return end
    if not getIsDensityMapVisualizationOverlayReady then return end
    if getIsDensityMapVisualizationOverlayReady(self._pdaBuildHandle) then
        self._pdaShowIdx, self._pdaBuildIdx = self._pdaBuildIdx, self._pdaShowIdx
        self._pdaBuildInFlight = false
        self._pdaBuildHandle   = nil
        self._pdaHasShownOnce  = true
    end
end

function SoilMapOverlay:_pdaKickBuild(layerIdx)
    local ov = self._pdaOverlays[self._pdaBuildIdx]
    if not ov then return end

    -- Recomputed below; cleared first so a stale true can't survive a switch
    -- to a layer that has no DMV backing on this engine/terrain.
    self._pdaUsingDMV = false

    if resetDensityMapVisualizationOverlay then
        resetDensityMapVisualizationOverlay(ov)
    end

    local layerSystem = self.soilSystem and self.soilSystem.layerSystem

    -- Weed layer: game-native foliage density map
    if layerIdx == 7 and layerSystem and layerSystem.hasWeedLayer then
        local mapId, firstCh, numCh = layerSystem:getWeedMapData()
        if mapId then
            local weedColors = {
                {0.95, 0.85, 0.20}, {0.95, 0.70, 0.10}, {0.90, 0.55, 0.05},
                {0.85, 0.35, 0.05}, {0.80, 0.20, 0.05},
            }
            local maxState = math.max(1, (2 ^ (numCh or 4)) - 1)
            for state = 1, maxState do
                local ci = math.min(state, #weedColors)
                local r, g, b = weedColors[ci][1], weedColors[ci][2], weedColors[ci][3]
                -- Signature: (overlay, mapId, maskMapId, fieldMask, firstChannel, numChannels, state, r, g, b, a)
                setDensityMapVisualizationOverlayStateColor(ov, mapId, 0, 0, firstCh or 0, numCh or 4, state, r, g, b, 0.85)
            end
            self._pdaUsingDMV = true
            generateDensityMapVisualizationOverlay(ov)
            self._pdaBuildHandle   = ov
            self._pdaBuildInFlight = true
            return
        end
    end

    -- REFINED primary path: runtime per-pixel value maps (SoilValueMaps).
    -- Available on every map, ~2 m/px - crisp PF-quality colouring with no
    -- GRLE authoring. Raw 0 (no data) falls into state 0 = transparent.
    local vmKey = PDA_LAYER_VM[layerIdx]
    local soilSys = self.soilSystem
    if vmKey and soilSys and soilSys.vmAvailable and soilSys:vmAvailable() then
        local bvm, firstCh, numCh, def = soilSys.valueMaps:getOverlayMapData(vmKey)
        if bvm then
            -- State 0 = raw 0-15 (no-data sentinel + lowest band) → transparent
            setDensityMapVisualizationOverlayStateColor(ov, bvm, 0, 0, firstCh, numCh, 0, 0, 0, 0, 0)
            for i = 1, 15 do
                local r, g, b, a = 0, 0, 0, 0
                if layerIdx == 12 then
                    -- Categorical: only DMV states that the backing paints
                    -- (raw 128 → state 8 transition; raw 255 → state 15 certified).
                    -- All other states stay transparent (conventional = state 0).
                    if i == 8 then
                        r, g, b = self:organicTransitionColor()
                        a = 1.0
                    elseif i == 15 then
                        r, g, b = self:organicCertifiedColor()
                        a = 1.0
                    end
                else
                    local semanticVal
                    if layerIdx == 9 and i == 1 then
                        semanticVal = (SoilValueMaps and SoilValueMaps.UNKNOWN_VALUE) or -1
                    else
                        semanticVal = def.minVal + (i / 15.0) * (def.maxVal - def.minVal)
                    end
                    r, g, b = self:valueToLayerColor(layerIdx, semanticVal)
                    a = 1.0
                end
                setDensityMapVisualizationOverlayStateColor(ov, bvm, 0, 0, firstCh, numCh, i, r, g, b, a)
            end
            self._pdaUsingDMV = true
            generateDensityMapVisualizationOverlay(ov)
            self._pdaBuildHandle   = ov
            self._pdaBuildInFlight = true
            return
        end
    end

    -- GRLE-backed layers (N/P/K/pH/OM/Pest/Disease/Compaction)
    -- State 0 (unwritten GRLE pixels) is mapped to transparent, so generating the
    -- overlay early is safe - unpopulated areas stay invisible until data is written.
    local fieldKey = PDA_LAYER_GRLE[layerIdx]
    if fieldKey and layerSystem and layerSystem.available then
        local entry = layerSystem:getLayerEntryForField(fieldKey)
        if entry then
            local handle = entry.handle
            local def    = entry.def
            -- Engine limit: 16 state color sets. Read top 4 bits of the 8-bit value.
            -- Signature: (overlay, mapId, maskMapId, fieldMask, firstChannel, numChannels, state, r, g, b, a)
            -- maskMapId=0, fieldMask=0 (no mask), firstChannel=4 reads bits 4-7 → 16 states.
            -- State 0 = raw 0-15 (unwritten/near-zero) → transparent.
            setDensityMapVisualizationOverlayStateColor(ov, handle, 0, 0, 4, 4, 0, 0, 0, 0, 0)
            for i = 1, 15 do
                local semanticVal
                if layerIdx == 9 and i == 1 then
                    semanticVal = (SoilValueMaps and SoilValueMaps.UNKNOWN_VALUE) or -1   -- disease state 1 = reserved UNKNOWN tone
                else
                    semanticVal = def.minVal + (i / 15.0) * (def.maxVal - def.minVal)
                end
                local r, g, b = self:valueToLayerColor(layerIdx, semanticVal)
                setDensityMapVisualizationOverlayStateColor(ov, handle, 0, 0, 4, 4, i, r, g, b, 1.0)
            end
            self._pdaUsingDMV = true
            generateDensityMapVisualizationOverlay(ov)
            self._pdaBuildHandle   = ov
            self._pdaBuildInFlight = true
            return
        end
    end

    -- No DMV for this layer. Reachable when the value maps are unavailable AND the
    -- layer has no GRLE backing either: urgency (6), weed (7) without a native
    -- foliage map, and yield (11). Falls through to the legacy sample-point path,
    -- where per-cell truth exists only for the biotic + compaction stamps.
    self._pdaUsingDMV = false
end

--- REFINED: draw the engine DMV overlay stretched over the terrain rect of the
--- PDA map (same render technique as SoilMinimapLayer:draw, which is proven on
--- the HUD minimap). Returns true when the DMV overlay was drawn - the caller
--- then skips the legacy dot rendering entirely.
function SoilMapOverlay:_pdaDrawDMV(ingameMap, mapX, mapY, mapWidth, mapHeight, layerIdx)
    if not self._pdaDMVAvailable then return false end

    local now = (g_currentMission and g_currentMission.time) or g_time or 0

    self:_pdaPollBuildFinished()

    -- Kick a (re)build when the layer changed or the refresh timer elapsed
    if layerIdx ~= self._pdaActiveLayer then
        self._pdaActiveLayer  = layerIdx
        self._pdaHasShownOnce = false     -- don't show the previous layer's pixels
        self._pdaBuildInFlight = false
        self:_pdaKickBuild(layerIdx)
        self._pdaNextBuildMs = now + 3000
    elseif not self._pdaBuildInFlight and now >= self._pdaNextBuildMs then
        self:_pdaKickBuild(layerIdx)
        self._pdaNextBuildMs = now + 3000
    end

    if not self._pdaUsingDMV then return false end
    if not self._pdaHasShownOnce then return false end   -- dots until first build lands

    local ov = self._pdaOverlays[self._pdaShowIdx]
    if not ov then return false end

    -- Terrain rect in screen space via the shared world→screen affine
    local half = ((g_currentMission and g_currentMission.terrainSize) or 2048) * 0.5
    local ax, ay = self:worldToScreenPosition(ingameMap, -half, -half)
    local bx, by = self:worldToScreenPosition(ingameMap, half, half)
    if not ax or not bx then return false end

    local x1, x2 = math.min(ax, bx), math.max(ax, bx)
    local y1, y2 = math.min(ay, by), math.max(ay, by)
    if x1 == x2 or y1 == y2 then return false end

    -- Clip to the visible map area and pick the matching UV slice
    local rx1 = math.max(x1, mapX);              local ry1 = math.max(y1, mapY)
    local rx2 = math.min(x2, mapX + mapWidth);   local ry2 = math.min(y2, mapY + mapHeight)
    if (rx2 - rx1) <= 0 or (ry2 - ry1) <= 0 then return false end

    local uL = (rx1 - x1) / (x2 - x1); local vT = (ry1 - y1) / (y2 - y1)
    local uR = (rx2 - x1) / (x2 - x1); local vB = (ry2 - y1) / (y2 - y1)

    setOverlayUVs(ov, uL, vT, uL, vB, uR, vT, uR, vB)
    setOverlayColor(ov, 1, 1, 1, SoilMapOverlay.ALPHA)
    renderOverlay(ov, rx1, ry1, rx2 - rx1, ry2 - ry1)

    if Overlay ~= nil and Overlay.DEFAULT_UVS ~= nil then
        setOverlayUVs(ov, unpack(Overlay.DEFAULT_UVS))
    end
    return true
end

-- ── Sidebar Clicks ────────────────────────────────────────

function SoilMapOverlay:onSideBarClick(posX, posY)
    for _, rect in ipairs(self.buttonRects) do
        if posX >= rect.x1 and posX <= rect.x2 and posY >= rect.y1 and posY <= rect.y2 then
            if rect.action == "disable" then
                self:setLayer(0)
                return true
            elseif rect.action == "help" then
                if SoilOverlayHelpDialog then SoilOverlayHelpDialog.show() end
                return true
            elseif rect.index then
                -- Toggle: re-clicking the active layer turns the overlay off
                local newIdx = (self.settings.activeMapLayer == rect.index) and 0 or rect.index
                self:setLayer(newIdx)
                return true
            end
        end
    end
    return false
end

-- ── Polygon Fill Helpers ──────────────────────────────────

-- Ray-casting point-in-polygon test (2D, XZ plane).
-- verts is an array of {x, z} tables.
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

--- Return an array of world {x, z} sample points that fill every field on a
--- farmland - including player-plowed expansion that lies outside the static
--- field polygons (#672). Cells inside any predefined polygon are always kept;
--- cells outside are kept only when the engine reports live field ground that
--- belongs to this farmland, which is exactly what a plowed extension is.
--- Results are cached in self.fieldPolyCache keyed by farmlandId + step.
---
--- Keyed and scanned per farmland (not per field) so that a multi-field farmland
--- is filled once: a single call gathers all sibling polygons and the shared
--- expansion area. Callers must dedupe by farmlandId to avoid re-scanning.
---@param farmlandId number  The farmland id (the key fieldData uses)
---@param step       number  World-unit grid spacing in meters (caller-computed)
---@return table Array of {x, z}
function SoilMapOverlay:getFarmlandFillPoints(farmlandId, step)
    step = step or SoilMapOverlay.POLYGON_STEP
    local cacheKey = tostring(farmlandId) .. "@" .. step
    if self.fieldPolyCache[cacheKey] then
        return self.fieldPolyCache[cacheKey]
    end

    local pts = {}

    -- 1. Gather every predefined field polygon on this farmland and the tight
    --    union bounding box of their vertices.
    local polys = {}             -- array of vert arrays ({x=, z=})
    local fallbackX, fallbackZ   -- a field centroid for the data-less fallback
    local pMinX, pMaxX, pMinZ, pMaxZ
    local fields = g_fieldManager and g_fieldManager.fields
    if fields then
        for _, f in ipairs(fields) do
            if f and f.farmland and f.farmland.id == farmlandId then
                local polyNodes = f.polygonPoints
                local verts = {}
                if polyNodes and #polyNodes > 0 then
                    for i = 1, #polyNodes do
                        local nodeId = polyNodes[i]
                        if nodeId and nodeId ~= 0 then
                            local ok, wx, _, wz = pcall(getWorldTranslation, nodeId)
                            if ok and wx then
                                verts[#verts + 1] = {x = wx, z = wz}
                                if not pMinX or wx < pMinX then pMinX = wx end
                                if not pMaxX or wx > pMaxX then pMaxX = wx end
                                if not pMinZ or wz < pMinZ then pMinZ = wz end
                                if not pMaxZ or wz > pMaxZ then pMaxZ = wz end
                            end
                        end
                    end
                end
                if #verts >= 3 then polys[#polys + 1] = verts end
                if not fallbackX and f.posX then fallbackX, fallbackZ = f.posX, f.posZ end
            end
        end
    end

    -- 2. Build the scan window: the polygon AABB widened by a margin, unioned
    --    with the farmland bounding box when the engine exposes one. The widened
    --    window is what lets us reach plowed expansion that the static polygon
    --    can never describe.
    local minX, maxX, minZ, maxZ = pMinX, pMaxX, pMinZ, pMaxZ
    if minX then
        local margin = SoilMapOverlay.EXPANSION_MARGIN_CELLS * step
        minX, maxX = minX - margin, maxX + margin
        minZ, maxZ = minZ - margin, maxZ + margin
    end

    local farmland = g_farmlandManager and g_farmlandManager.getFarmlandById
        and g_farmlandManager:getFarmlandById(farmlandId)
    local bb = farmland and farmland.boundingBox
    if type(bb) == "table" and type(bb.minX) == "number" and type(bb.maxX) == "number"
       and type(bb.minZ) == "number" and type(bb.maxZ) == "number"
       and bb.maxX > bb.minX and bb.maxZ > bb.minZ then
        minX = minX and math.min(minX, bb.minX) or bb.minX
        maxX = maxX and math.max(maxX, bb.maxX) or bb.maxX
        minZ = minZ and math.min(minZ, bb.minZ) or bb.minZ
        maxZ = maxZ and math.max(maxZ, bb.maxZ) or bb.maxZ
    end

    -- No geometry resolved at all → single centroid fallback.
    if not minX then
        if fallbackX then pts[1] = {x = fallbackX, z = fallbackZ} end
        self.fieldPolyCache[cacheKey] = pts
        return pts
    end

    -- Clamp to terrain bounds so a bogus bounding box can't trigger a giant scan.
    local half = ((g_currentMission and g_currentMission.terrainSize) or 2048) * 0.5
    minX = math.max(minX, -half); maxX = math.min(maxX, half)
    minZ = math.max(minZ, -half); maxZ = math.min(maxZ, half)

    -- Final guard: if the window is still pathologically large, drop back to the
    -- tight polygon AABB (old polygon-only behaviour) rather than risk a hitch.
    -- With no polygon to bound the scan, fall back to the centroid instead.
    local nx = math.floor((maxX - minX) / step) + 1
    local nz = math.floor((maxZ - minZ) / step) + 1
    if nx * nz > SoilMapOverlay.MAX_SCAN_CELLS then
        if pMinX then
            minX, maxX, minZ, maxZ = pMinX, pMaxX, pMinZ, pMaxZ
        else
            if fallbackX then pts[1] = {x = fallbackX, z = fallbackZ} end
            self.fieldPolyCache[cacheKey] = pts
            return pts
        end
    end

    -- 3. Grid-sample. Inside any polygon → always fill (predefined field, no
    --    density read). Outside → fill only when the engine reports field ground
    --    on this farmland (the plowed expansion). y is ignored by the field-ground
    --    lookup, so pass 0 (matches Giants' own PF code).
    local hasFieldGroundApi = (FSDensityMapUtil ~= nil
        and FSDensityMapUtil.getFieldDataAtWorldPosition ~= nil)
    local startX = minX + step * 0.5
    local startZ = minZ + step * 0.5
    local x = startX
    while x <= maxX do
        local z = startZ
        while z <= maxZ do
            local inField = false
            for pi = 1, #polys do
                if isPointInPoly(x, z, polys[pi]) then inField = true; break end
            end
            if not inField and hasFieldGroundApi then
                local ok, onField = pcall(FSDensityMapUtil.getFieldDataAtWorldPosition, x, 0, z)
                if ok and onField then
                    local fid = g_farmlandManager and g_farmlandManager:getFarmlandIdAtWorldPosition(x, z)
                    if type(fid) == "table" then fid = fid.id end
                    if fid == farmlandId then inField = true end
                end
            end
            if inField then pts[#pts + 1] = {x = x, z = z} end
            z = z + step
        end
        x = x + step
    end

    -- Ensure at least the centroid if the grid produced nothing
    -- (can happen for very small or narrow fields).
    if #pts == 0 and fallbackX then
        pts[1] = {x = fallbackX, z = fallbackZ}
    end

    self.fieldPolyCache[cacheKey] = pts
    return pts
end

-- ── Point Sampling (DMF Pattern) ─────────────────────────

-- Maps overlay layer index → SoilLayerSystem layer name.
-- Must be declared here (before updateSamplePoints) to be in scope as an upvalue.
-- Layers 6-9 are computed values with no GRLE layer.
local LAYER_GRLE_NAME = {
    [1] = "soilN",
    [2] = "soilP",
    [3] = "soilK",
    [4] = "soilPH",
    [5] = "soilOM",
}

-- Extract the per-cell value for a given overlay layer index (1-5 only).
-- Must be defined before updateSamplePoints to be in scope as an upvalue.
-- Per-cell value for the LEGACY zoneData render path (used only when neither the
-- runtime value maps nor GRLE info layers are available on this terrain).
--
-- REFINED: zoneData cells carry ONLY the biotic + compaction stamps that
-- markBoomCells writes; N/P/K/pH/OM now live on the per-pixel value maps and are
-- never written to a cell. Layers 1-6 therefore have no per-cell truth here and
-- MUST return nil so the caller falls back to the field average. That fallback is
-- also the correct answer for urgency, because getLayerColor computes it from
-- getFieldUrgency rather than approximating it from nutrients the cell lacks.
--
-- Returning a fabricated value for those layers is not a cosmetic issue: the
-- caller treats "non-nil" as the measured flag and draws the cell at full opacity.
---@param cell table zoneData cell
---@param layerIdx number active map layer
---@param fieldEntry table|nil owning fieldData entry, required to gate disease
---@param compose table|nil optional { scouting, farmId, day, x, z } for the SF-26
---        walked-mask compose (B2). When present and the field is undiscovered,
---        a fresh walked cell in THIS farm's mask paints its sampled truth
---        instead of the UNKNOWN marker; every other cell keeps the gate's value.
---        x/z are the CELL CENTRE world coords (never decoded from the key).
local function getCellLayerValue(cell, layerIdx, fieldEntry, compose)
    if layerIdx == 7 then return cell.weedPressure
    elseif layerIdx == 8 then return cell.pestPressure
    elseif layerIdx == 9 then
        -- Discovery gate (merge item 3): this path does not flow through
        -- _vmDisplayValues, so it needs its own gate or an unscouted field leaks
        -- its disease here. Undiscovered paints the UNKNOWN marker, exactly as
        -- the value-map producer does, so unscouted reads identical to clean.
        if fieldEntry and not fieldEntry.diseaseDiscovered then
            local base = (SoilValueMaps and SoilValueMaps.UNKNOWN_VALUE) or -1
            -- [SF-26] B2 compose: the walked mask adds sampled truth inside
            -- fresh walked cells of the local farm. Shared mirrors stay
            -- untouched; each client composes from the synced payload (LAW 3).
            if compose and compose.scouting and compose.farmId and compose.day
               and compose.x ~= nil and compose.z ~= nil then
                return compose.scouting:composeAtWorld(
                    compose.farmId, compose.fieldId,
                    compose.x, compose.z, compose.day, base, false)
            end
            return base
        end
        return cell.diseasePressure
    elseif layerIdx == 10 then return cell.compaction
    end
    return nil
end

-- Exported for the self-test suite; call sites keep using the local upvalue.
SoilMapOverlay._getCellLayerValue = getCellLayerValue

function SoilMapOverlay:updateSamplePoints(force)
    local now = (g_currentMission and g_currentMission.time) or g_time or 0
    if not force and now < self.nextSampleUpdateTime then
        return
    end

    self.nextSampleUpdateTime = now + SoilMapOverlay.SAMPLE_UPDATE_INTERVAL_MS

    self.samplePoints = {}

    local layerIdx = self.settings.activeMapLayer or 0
    if layerIdx <= 0 then
        SoilLogger.debug("SoilMapOverlay: No active layer selected")
        return
    end

    if g_currentMission == nil or g_fieldManager == nil then
        SoilLogger.debug("SoilMapOverlay: Sampling aborted - mission or fieldManager nil")
        return
    end

    -- Fill each owned farmland with a grid of coloured sample points.
    -- We match cells to our soil data via farmland.id (the key fieldData uses).
    -- getFarmlandFillPoints() handles the grid sampling and caching; it covers the
    -- predefined field polygons plus any plowed expansion (live field ground), and
    -- falls back to a single centroid point when polygon data is absent.
    -- Only owned fields are sampled - activeFieldIds is maintained by the ownership
    -- hook and already represents the correct set for both SP and MP.
    local fields = g_fieldManager.fields
    if fields == nil then
        SoilLogger.debug("SoilMapOverlay: g_fieldManager.fields is nil")
        return
    end
    local activeFieldIds = self.soilSystem and self.soilSystem.activeFieldIds or {}

    -- Sample step = zone cell size so every cell is sampled exactly once.
    -- POLYGON_STEP * mapScale was wrong for large maps: on a 4096m map it gave
    -- 20m step while CELL_SIZE stayed 10m, so every other row/column of zone
    -- cells was skipped and each visible tile was 4× the actual data resolution.
    local cellSz    = SoilConstants.ZONE.CELL_SIZE  -- 10m on 2048-4096m maps, scales on larger maps
    local scaledStep = cellSz

    -- Point budget: base × (mapArea / baseArea) so coverage density is consistent
    -- regardless of map size. CELL_SIZE already scales with map so the ratio stays right.
    local terrainSize = (g_currentMission and g_currentMission.terrainSize) or 2048
    local mapScale    = math.max(1.0, terrainSize / 2048.0)
    local densityLevel = (self.settings and self.settings.overlayDensity) or 2
    local basePoints   = SoilMapOverlay.DENSITY_POINTS[densityLevel] or SoilMapOverlay.DENSITY_POINTS[2]
    local maxPoints    = math.floor(basePoints * mapScale * mapScale)

    local totalPoints = 0
    local seenFarmland = {}  -- fill points are gathered per farmland, so visit each once
    for _, fsField in ipairs(fields) do
        if fsField and fsField.farmland then
            local farmlandId = fsField.farmland.id
            if farmlandId and farmlandId > 0 and activeFieldIds[farmlandId]
               and not seenFarmland[farmlandId] then
                seenFarmland[farmlandId] = true
                local info = self.soilSystem:getFieldInfo(farmlandId)
                if info then
                    local polyPts = self:getFarmlandFillPoints(farmlandId, scaledStep)
                    -- Per-pixel path: when GRLE density map layers are available (layers 1-5),
                    -- read the soil value at each sample point directly from the layer so that
                    -- sprayed sub-areas show different colours from unsprayed areas.
                    -- Falls back to per-field average for layers 6-9 or when layers are absent.
                    local layerSystem = self.soilSystem and self.soilSystem.layerSystem
                    local grleLayerName = layerSystem and layerSystem.available and LAYER_GRLE_NAME[layerIdx]
                    if grleLayerName then
                        -- GRLE per-pixel path: maps that ship custom density-map info layers
                        for _, pt in ipairs(polyPts) do
                            if totalPoints < maxPoints then
                                local val = layerSystem:readValueAtWorld(grleLayerName, pt.x, pt.z)
                                local r, g, b
                                if val ~= nil then
                                    r, g, b = self:valueToLayerColor(layerIdx, val)
                                else
                                    r, g, b = self:getLayerColor(layerIdx, info, farmlandId)
                                end
                                table.insert(self.samplePoints, {x = pt.x, z = pt.z, r = r, g = g, b = b})
                                totalPoints = totalPoints + 1
                            end
                        end
                    elseif layerIdx >= 1 and layerIdx <= 10 then
                        -- zoneData per-cell path: standard maps, layers 1-10.
                        -- Cells with real per-cell data (the weed/pest/disease/compaction
                        -- stamps) show it at full opacity. Everything else, including every
                        -- nutrient layer and urgency, falls back to the field-level average
                        -- at half opacity, so the map stays fully coloured but players can
                        -- tell measured zones from estimated ones.
                        local fieldEntry = self.soilSystem.fieldData and self.soilSystem.fieldData[farmlandId]
                        local zoneData = fieldEntry and fieldEntry.zoneData
                        local zone = SoilConstants.ZONE
                        -- [SF-26] B2 compose context: the walked mask of the farm
                        -- that owns this field. Resolved once per field. The mask
                        -- itself is the synced payload on a client (LAW 3); a
                        -- different farm's client has no entries for this farmId.
                        local scouting = self.soilSystem and self.soilSystem.spatialScouting
                        local compose = nil
                        if scouting and scouting:isArmed() then
                            -- [SF-22] Compose ONLY from the local VIEWING farm's own
                            -- walked mask, never the land owner. A client holds only
                            -- its own farm's mask bytes (another farm receives zero),
                            -- so keying by owner would paint nothing for a contractor
                            -- and risk leaking across farms on a listen host. A
                            -- non-ordinary or unresolved viewer yields no compose
                            -- object, so the cell stays UNKNOWN.
                            local viewingFarm = g_localPlayer and g_localPlayer.farmId
                            local day = g_currentMission and g_currentMission.environment
                                and g_currentMission.environment.currentDay
                            if SpatialScouting.isOrdinaryFarmId(viewingFarm) and day then
                                compose = {
                                    scouting = scouting,
                                    farmId   = viewingFarm,
                                    fieldId  = farmlandId,
                                    day      = day,
                                }
                            end
                        end
                        for _, pt in ipairs(polyPts) do
                            if totalPoints < maxPoints then
                                local r, g, b, a
                                -- Draw position: use cell centre so the dot on-screen
                                -- aligns exactly with the zone cell the tooltip reads.
                                local dotX, dotZ = pt.x, pt.z
                                if zoneData then
                                    local cx = math.floor(pt.x / zone.CELL_SIZE)
                                    local cz = math.floor(pt.z / zone.CELL_SIZE)
                                    local cellKey = tostring(cx * 10000 + cz)
                                    local cell = zoneData[cellKey]
                                    if cell then
                                        local cellCx = cx * zone.CELL_SIZE + zone.CELL_SIZE * 0.5
                                        local cellCz = cz * zone.CELL_SIZE + zone.CELL_SIZE * 0.5
                                        if compose then compose.x, compose.z = cellCx, cellCz end
                                        local val = getCellLayerValue(cell, layerIdx, fieldEntry, compose)
                                        if val then
                                            r, g, b = self:valueToLayerColor(layerIdx, val)
                                            a = 1.0   -- measured: full opacity
                                            -- Anchor dot at cell centre so it matches tooltip lookup
                                            dotX = cellCx
                                            dotZ = cellCz
                                        end
                                    end
                                end
                                if not r then
                                    r, g, b = self:getLayerColor(layerIdx, info, farmlandId)
                                    a = 0.45  -- estimated (field average): dimmed
                                end
                                table.insert(self.samplePoints, {x = dotX, z = dotZ, r = r, g = g, b = b, a = a})
                                totalPoints = totalPoints + 1
                            end
                        end
                    else
                        -- Fallback for any other layers (usually 0/off or future)
                        local r, g, b = self:getLayerColor(layerIdx, info, farmlandId)
                        for _, pt in ipairs(polyPts) do
                            if totalPoints < maxPoints then
                                table.insert(self.samplePoints, {x = pt.x, z = pt.z, r = r, g = g, b = b})
                                totalPoints = totalPoints + 1
                            end
                        end
                    end
                end
            end
        end
    end

    if totalPoints > 0 then
        SoilLogger.debug("SoilMapOverlay: Sampled %d polygon fill points for layer %d (fields: %d)",
                        totalPoints, layerIdx, #fields)
    else
        SoilLogger.debug("SoilMapOverlay: No fields found to sample (fields count: %d)", #fields)
    end
end

-- ── Draw (called by hook) ────────────────────────────────

-- Point observations never establish permission for the surrounding zone.
function SoilMapOverlay:visitVisiblePestPoints(visitor)
    if g_server~=nil then
        local farm=g_localPlayer and g_localPlayer.farmId
        local all=self.soilSystem and self.soilSystem._pestObservations
        local groups=type(all)=="table" and all[farm]
        if type(groups)~="table" or type(SoilNetworkEvents_ReadPestPoint)~="function" then return end
        for field,group in pairs(groups) do
            for _,point in pairs(group.rows or {}) do
                local value=SoilNetworkEvents_ReadPestPoint(field,point.x,point.z)
                if value~=nil then visitor(field,point.x,point.z,value) end
            end
        end
        return
    end
    local cache=self.soilSystem and self.soilSystem._pestPointCache
    if type(cache)~="table" or type(cache.rows)~="table"
        or type(SoilNetworkEvents_ReadPestPoint)~="function" then return end
    for field,points in pairs(cache.rows) do
        for _,point in pairs(points) do
            local value=SoilNetworkEvents_ReadPestPoint(field,point.x,point.z)
            if value~=nil then visitor(field,point.x,point.z,value) end
        end
    end
end

function SoilMapOverlay:drawPestObservations(map,mapX,mapY,mapWidth,mapHeight)
    if (self.settings.activeMapLayer or 0)~=8 then return end
    local width,height=getNormalizedScreenValues(6,6)
    self:visitVisiblePestPoints(function(_,x,z,value)
        local sx,sy=self:worldToScreenPosition(map,x,z)
        if sx and sy and sx>=mapX and sx<=mapX+mapWidth and sy>=mapY and sy<=mapY+mapHeight then
            local r,g,b=self:valueToLayerColor(8,value)
            drawFilledRect(sx-width/2,sy-height/2,width,height,r,g,b,SoilMapOverlay.ALPHA)
        end
    end)
end

function SoilMapOverlay:onDraw(frame, mapElement, ingameMap, pageIndex)
    local layerIdx = self.settings.activeMapLayer or 0
    if layerIdx <= 0 then
        self:updateFineGridMapWindow(nil, nil, nil, nil, nil)
        return
    end

    local mapX, mapY, mapWidth, mapHeight = self:getMapRenderBounds(frame, ingameMap)
    if mapX == nil or mapWidth == nil or mapHeight == nil then
        self:updateFineGridMapWindow(nil, nil, nil, nil, nil)
        return
    end
    self:updateFineGridMapWindow(ingameMap, mapX, mapY, mapWidth, mapHeight, mapElement)

    -- REFINED primary path: engine density-map visualization overlay backed by
    -- the per-pixel value maps (PF-quality). All 11 layers are DMV-backed.
    if self:_pdaDrawDMV(ingameMap, mapX, mapY, mapWidth, mapHeight, layerIdx) then
        self:drawFineGridMapWindow(ingameMap, mapX, mapY, mapWidth, mapHeight)
        self:drawPestObservations(ingameMap,mapX,mapY,mapWidth,mapHeight)
        self:drawCellTooltip(ingameMap, mapX, mapY, mapWidth, mapHeight)
        return
    end

    -- REFINED: when the DMV pipeline is driving this layer, NEVER fall through
    -- to the legacy 10 m tiles - drawing them while the async overlay build is
    -- pending was the "old grid flashes before the map appears" artifact
    -- (Precision Farming shows nothing while its overlay generates, then the
    -- finished per-pixel image). _pdaUsingDMV is set by the kick that
    -- _pdaDrawDMV just performed, so this correctly covers first-open and
    -- layer-switch frames.
    if self._pdaUsingDMV then
        self:drawFineGridMapWindow(ingameMap, mapX, mapY, mapWidth, mapHeight)
        self:drawPestObservations(ingameMap,mapX,mapY,mapWidth,mapHeight)
        self:drawCellTooltip(ingameMap, mapX, mapY, mapWidth, mapHeight)
        return
    end

    -- Legacy fallback: polygon tiles. Only reachable when the engine has no
    -- DMV support or a layer has no per-pixel backing map on this terrain.
    self:updateSamplePoints(false)

    if #self.samplePoints > 0 then
        local mapMaxX = mapX + mapWidth
        local mapMaxY = mapY + mapHeight

        local drawStep = SoilConstants.ZONE.CELL_SIZE
        local ax, ay = self:worldToScreenPosition(ingameMap, 0, 0)
        local bx, by = self:worldToScreenPosition(ingameMap, drawStep, 0)
        local cx, cy = self:worldToScreenPosition(ingameMap, 0, drawStep)
        local sizeX, sizeY
        if ax and bx and cx then
            sizeX = math.max(math.abs(bx - ax) * 1.15, 0.0005)
            sizeY = math.max(math.abs(cy - ay) * 1.15, 0.0005)
        else
            sizeX, sizeY = getNormalizedScreenValues(10, 10)
        end
        local halfX, halfY = sizeX * 0.5, sizeY * 0.5

        local scaleXX = (bx - ax) / drawStep
        local scaleYX = (by - ay) / drawStep
        local scaleXZ = (cx - ax) / drawStep
        local scaleYZ = (cy - ay) / drawStep

        for _, point in ipairs(self.samplePoints) do
            local screenX = ax + point.x * scaleXX + point.z * scaleXZ
            local screenY = ay + point.x * scaleYX + point.z * scaleYZ
            if screenX >= mapX and screenX <= mapMaxX
               and screenY >= mapY and screenY <= mapMaxY then
                drawFilledRect(screenX - halfX, screenY - halfY, sizeX, sizeY,
                               point.r, point.g, point.b, (point.a or 1.0) * SoilMapOverlay.ALPHA)
            end
        end
    end

    self:drawFineGridMapWindow(ingameMap, mapX, mapY, mapWidth, mapHeight)
    -- Draw the cell inspection tooltip on top of the overlay
    self:drawPestObservations(ingameMap,mapX,mapY,mapWidth,mapHeight)
    self:drawCellTooltip(ingameMap, mapX, mapY, mapWidth, mapHeight)
end

function SoilMapOverlay:worldToScreenPosition(ingameMap, worldX, worldZ)
    if ingameMap == nil then return nil, nil end
    -- Use fullScreenLayout when available (matches getMapRenderBounds), fall back to active layout
    local layout = ingameMap.fullScreenLayout or ingameMap.layout
    if layout == nil or layout.getMapObjectPosition == nil then return nil, nil end

    local worldSizeX = ingameMap.worldSizeX or g_currentMission.terrainSize or 2048
    local worldSizeZ = ingameMap.worldSizeZ or g_currentMission.terrainSize or 2048

    if worldSizeX == 0 or worldSizeZ == 0 then return nil, nil end

    -- DFF pattern: use worldCenterOffsetX/Z directly (0 for centered maps)
    local objectX = (worldX + (ingameMap.worldCenterOffsetX or 0)) / worldSizeX
    local objectZ = (worldZ + (ingameMap.worldCenterOffsetZ or 0)) / worldSizeZ

    objectX = objectX * (ingameMap.mapExtensionScaleFactor or 1) + (ingameMap.mapExtensionOffsetX or 0)
    objectZ = objectZ * (ingameMap.mapExtensionScaleFactor or 1) + (ingameMap.mapExtensionOffsetZ or 0)

    return layout:getMapObjectPosition(objectX, objectZ, 0, 0)
end

-- The P2E view is a read-only overlay on the existing nutrient/pH PDA map.
-- It enumerates only exact 2 m cell centres inside the selected viewport; it
-- never scans or requests the whole field. Wide views retain the existing map.
function SoilMapOverlay:updateFineGridMapWindow(ingameMap, mapX, mapY, mapWidth, mapHeight, mapElement)
    local layer = self.settings and self.settings.activeMapLayer or 0
    local client, owner = g_client, SoilFineGridViewOwner
    local selected = self.selectedCell
    local field = selected and selected.farmlandId
    local function diagnose(key, message, ...)
        if self.fineGridMapDiagnosticKey == key then return end
        self.fineGridMapDiagnosticKey = key
        if type(SoilLogger) == "table" and type(SoilLogger.info) == "function" then
            SoilLogger.info(message, ...)
        end
    end
    local function closeCurrent(reason, columns, rows, zoom, zoomMax)
        self.fineGridMapClippedDiagnosticKey = nil
        if self.fineGridMapField ~= nil and type(owner) == "table"
            and type(owner.requestWindow) == "function" then
            owner.requestWindow(self.fineGridMapField, nil)
        end
        self.fineGridMapField, self.fineGridMapPoints = nil, {}
        self.fineGridMapWindowSignature = nil
        if reason ~= nil then
            local key = string.format("%s:%s:%s:%s:%s", tostring(reason), tostring(field or "?"),
                tostring(columns or "?"), tostring(rows or "?"), tostring(zoom or "?"))
            diagnose(key, "SF2M_MAP_WINDOW status=%s field=%s viewport=%sx%s zoom=%s zoomMax=%s cap=%s",
                tostring(reason), tostring(field or "?"), tostring(columns or "?"),
                tostring(rows or "?"), tostring(zoom or "?"), tostring(zoomMax or "?"),
                tostring(type(owner) == "table" and owner.MAX_WINDOW or 2048))
        end
    end
    if client == nil or g_server ~= nil or layer < 1 or layer > 4
        or type(owner) ~= "table" or type(owner.requestWindow) ~= "function"
        or type(SoilFineGrid) ~= "table" or ingameMap == nil
        or type(mapX) ~= "number" or type(mapY) ~= "number"
        or type(mapWidth) ~= "number" or type(mapHeight) ~= "number" then
        closeCurrent("UNAVAILABLE")
        return false
    end
    local land, player = g_farmlandManager, g_localPlayer
    local mapping = land and land.farmlandMapping
    if type(field) ~= "number" or field % 1 ~= 0 or type(player) ~= "table"
        or type(mapping) ~= "table" or rawget(mapping, field) ~= player.farmId then
        closeCurrent("NOT_OWNED")
        return false
    end
    if self.fineGridMapField ~= nil and self.fineGridMapField ~= field then
        closeCurrent()
        self.nextFineGridWindowTime = 0
    end
    local now = g_currentMission and g_currentMission.time or 0
    if now < (self.nextFineGridWindowTime or 0) then return true end
    self.nextFineGridWindowTime = now + 500

    local geom = SoilFineGrid.resolveGeometry(g_currentMission and g_currentMission.terrainSize)
    if type(geom) ~= "table" then closeCurrent("GEOMETRY_UNAVAILABLE"); return false end
    local corners = {
        { mapX, mapY }, { mapX + mapWidth, mapY },
        { mapX, mapY + mapHeight }, { mapX + mapWidth, mapY + mapHeight },
    }
    local minX, maxX, minZ, maxZ
    for _, corner in ipairs(corners) do
        local worldX, worldZ = self:screenToWorldPosition(ingameMap, corner[1], corner[2])
        if worldX == nil or worldZ == nil then closeCurrent("VIEWPORT_UNAVAILABLE"); return false end
        minX, maxX = minX and math.min(minX, worldX) or worldX, maxX and math.max(maxX, worldX) or worldX
        minZ, maxZ = minZ and math.min(minZ, worldZ) or worldZ, maxZ and math.max(maxZ, worldZ) or worldZ
    end
    local half = geom.terrainSize * 0.5
    local firstGX = math.max(0, math.floor((minX + half) / geom.cellSize))
    local lastGX = math.min(geom.dim - 1, math.floor((maxX + half) / geom.cellSize))
    local firstGZ = math.max(0, math.floor((minZ + half) / geom.cellSize))
    local lastGZ = math.min(geom.dim - 1, math.floor((maxZ + half) / geom.cellSize))
    local columns, rows = lastGX - firstGX + 1, lastGZ - firstGZ + 1
    local maxWindow = owner.MAX_WINDOW or 2048
    if columns <= 0 or rows <= 0 then
        closeCurrent("OUTSIDE_GRID", columns, rows)
        return false
    end
    local zoom = type(mapElement) == "table" and tonumber(mapElement.mapZoom) or nil
    local zoomMin = type(mapElement) == "table" and tonumber(mapElement.zoomMin) or nil
    local zoomMax = type(mapElement) == "table" and tonumber(mapElement.zoomMax) or nil
    if columns * rows > maxWindow then
        -- At close zoom, retain a bounded detail window around the selected
        -- owned patch. The server still filters every requested cell against
        -- current field membership. Broad views remain on the coarse layer.
        local closeZoom = zoom ~= nil and zoomMax ~= nil and zoomMax > 0
            and zoom >= ((zoomMin or 0) + (zoomMax - (zoomMin or 0)) * 0.75)
        local anchor = self.selectedCell
        local anchorX, anchorZ = anchor and tonumber(anchor.worldX), anchor and tonumber(anchor.worldZ)
        if not closeZoom then
            closeCurrent("BROAD_VIEW", columns, rows, zoom, zoomMax)
            return false
        end
        if anchorX == nil or anchorZ == nil then
            closeCurrent("SELECTION_UNAVAILABLE", columns, rows, zoom, zoomMax)
            return false
        end
        local anchorSX, anchorSY = self:worldToScreenPosition(ingameMap, anchorX, anchorZ)
        if anchorSX == nil or anchorSY == nil or anchorSX < mapX or anchorSX > mapX + mapWidth
            or anchorSY < mapY or anchorSY > mapY + mapHeight then
            closeCurrent("SELECTION_OUTSIDE_VIEW", columns, rows, zoom, zoomMax)
            return false
        end
        local targetColumns = math.min(columns, maxWindow,
            math.max(1, math.floor(math.sqrt(maxWindow * columns / rows))))
        local targetRows = math.min(rows, math.max(1, math.floor(maxWindow / targetColumns)))
        while targetColumns * targetRows > maxWindow do targetRows = targetRows - 1 end
        local anchorGX = math.floor((anchorX + half) / geom.cellSize)
        local anchorGZ = math.floor((anchorZ + half) / geom.cellSize)
        local clippedFirstGX = math.max(firstGX, math.min(anchorGX - math.floor(targetColumns / 2),
            lastGX - targetColumns + 1))
        local clippedFirstGZ = math.max(firstGZ, math.min(anchorGZ - math.floor(targetRows / 2),
            lastGZ - targetRows + 1))
        firstGX, lastGX = clippedFirstGX, clippedFirstGX + targetColumns - 1
        firstGZ, lastGZ = clippedFirstGZ, clippedFirstGZ + targetRows - 1
        local clippedKey = string.format("%d:%d:%d:%d:%d:%d:%d:%s", field, firstGX, firstGZ,
            columns, rows, targetColumns, targetRows, tostring(zoom))
        if self.fineGridMapClippedDiagnosticKey ~= clippedKey then
            self.fineGridMapClippedDiagnosticKey = clippedKey
            if type(SoilLogger) == "table" and type(SoilLogger.info) == "function" then
                SoilLogger.info("SF2M_MAP_WINDOW status=CLIPPED field=%d viewport=%dx%d window=%dx%d cells<=%d zoom=%.3f zoomMax=%.3f",
                    field, columns, rows, targetColumns, targetRows, maxWindow, zoom, zoomMax)
            end
        end
    else
        self.fineGridMapClippedDiagnosticKey = nil
    end
    local visible = {}
    for gz = firstGZ, lastGZ do
        for gx = firstGX, lastGX do
            local worldX, worldZ = SoilFineGrid.cellCentre(geom, gx, gz)
            local sx, sy = self:worldToScreenPosition(ingameMap, worldX, worldZ)
            if sx ~= nil and sy ~= nil and sx >= mapX and sx <= mapX + mapWidth
                and sy >= mapY and sy <= mapY + mapHeight then
                visible[#visible + 1] = { gx = gx, gz = gz, x = worldX, z = worldZ }
            end
        end
    end
    if #visible == 0 then closeCurrent("NO_VISIBLE_CELLS", columns, rows, zoom, zoomMax); return false end
    local request = {}
    for i, point in ipairs(visible) do request[i] = { gx = point.gx, gz = point.gz } end
    local sent, requestStatus = owner.requestWindow(field, request)
    if sent then
        self.fineGridMapField, self.fineGridMapPoints = field, visible
        local last = visible[#visible]
        self.fineGridMapWindowSignature = string.format("%d:%d:%d:%d:%d:%d:%d", field,
            visible[1].gx, visible[1].gz, last.gx, last.gz, #visible, layer)
        diagnose("REQUEST:" .. self.fineGridMapWindowSignature,
            "SF2M_MAP_WINDOW status=REQUESTED field=%d layer=%d viewport=%dx%d cells=%d cap=%d zoom=%s state=%s",
            field, layer, columns, rows, #visible, maxWindow, tostring(zoom or "?"), tostring(requestStatus or "SENT"))
        return true
    end
    closeCurrent("REQUEST_REFUSED", columns, rows, zoom, zoomMax)
    return false
end

function SoilMapOverlay:drawFineGridMapWindow(ingameMap, mapX, mapY, mapWidth, mapHeight)
    if self.fineGridMapField == nil or type(SoilFineGridViewOwner) ~= "table"
        or type(SoilFineGridViewOwner.sample) ~= "function" or type(drawFilledRect) ~= "function" then return end
    local layer = self.settings and self.settings.activeMapLayer or 0
    local channel = ({ [1] = "N", [2] = "P", [3] = "K", [4] = "pH" })[layer]
    if channel == nil then return end
    local step = SoilFineGrid.CELL_SIZE
    local ax, ay = self:worldToScreenPosition(ingameMap, 0, 0)
    local bx, by = self:worldToScreenPosition(ingameMap, step, 0)
    local cx, cy = self:worldToScreenPosition(ingameMap, 0, step)
    if ax == nil or bx == nil or cx == nil then return end
    local sizeX = math.abs(bx - ax)
    local sizeY = math.abs(cy - ay)
    if sizeX <= 0 or sizeY <= 0 then return end
    local drawn = 0
    for _, point in ipairs(self.fineGridMapPoints) do
        local sx, sy = self:worldToScreenPosition(ingameMap, point.x, point.z)
        if sx ~= nil and sy ~= nil and sx >= mapX and sx <= mapX + mapWidth
            and sy >= mapY and sy <= mapY + mapHeight then
            local sample = SoilFineGridViewOwner.sample(self.fineGridMapField, point.gx, point.gz)
            local value = sample ~= nil and sample[channel] or nil
            if value ~= nil then
                local r, g, b = self:valueToLayerColor(layer, value)
                drawFilledRect(sx - sizeX * 0.5, sy - sizeY * 0.5, sizeX, sizeY,
                    r, g, b, SoilMapOverlay.ALPHA)
                drawn = drawn + 1
            end
        end
    end
    if drawn > 0 and self.fineGridMapWindowSignature ~= nil then
        local signature = "DRAW:" .. self.fineGridMapWindowSignature
        if self.fineGridMapDrawDiagnosticKey ~= signature then
            self.fineGridMapDrawDiagnosticKey = signature
            if type(SoilLogger) == "table" and type(SoilLogger.info) == "function" then
                SoilLogger.info("SF2M_MAP_DRAW field=%d layer=%d cellSize=%.1f drawn=%d requested=%d",
                    self.fineGridMapField, layer, step, drawn, #self.fineGridMapPoints)
            end
        end
    end
end

--- Invert worldToScreenPosition: convert a screen coordinate back to world XZ.
--- Uses the same 3-probe affine method as onDraw so the result is exact.
---@param ingameMap table
---@param screenX   number  Normalized screen X
---@param screenY   number  Normalized screen Y
---@return number|nil worldX
---@return number|nil worldZ
function SoilMapOverlay:screenToWorldPosition(ingameMap, screenX, screenY)
    local terrainSz = (g_currentMission and g_currentMission.terrainSize) or 2048
    local drawStep  = SoilMapOverlay.POLYGON_STEP * math.max(1.0, terrainSz / 2048.0)

    local ax, ay = self:worldToScreenPosition(ingameMap, 0, 0)
    local bx, by = self:worldToScreenPosition(ingameMap, drawStep, 0)
    local cx, cy = self:worldToScreenPosition(ingameMap, 0, drawStep)
    if not ax then return nil, nil end

    -- Affine matrix: screen = A * world  →  world = A^-1 * screen
    local mxx = (bx - ax) / drawStep
    local myx = (by - ay) / drawStep
    local mxz = (cx - ax) / drawStep
    local myz = (cy - ay) / drawStep

    -- Solve 2x2: [mxx mxz; myx myz] * [X; Z] = [screenX-ax; screenY-ay]
    local det = mxx * myz - mxz * myx
    if math.abs(det) < 1e-12 then return nil, nil end

    local dx = screenX - ax
    local dy = screenY - ay
    local worldX =  (myz * dx - mxz * dy) / det
    local worldZ = (-myx * dx + mxx * dy) / det
    return worldX, worldZ
end

-- ── Growth inspect (BUILD 09:40, Stage 7 v1) ─────────────
-- The cell tooltip answers why a patch is behind or ahead. It reads the
-- growth family's published getter LIVE at the click (and once more after a
-- requestRefresh, deferred to the next tooltip draw), never from a stored
-- mirror and never from a day-boundary subscriber.
--
-- Gates, in order, and what each one yields:
--   family not live (Soil disabled or stood down by Precision Farming,
--   growth_modulation not opted in, viability absent)  -> no section at all
--   cell unscouted (field undiscovered AND not a fresh walked cell of the
--   VIEWING farm's own mask)                             -> UNKNOWN, getter
--                                                          never called
--   getter nil (off-field, layer unreadable)             -> no section
--   otherwise                                            -> the reading
--
-- What v1 shows: blocked or not, nitrogen and compaction as NAMED causes, the
-- growth credit in days as of the field's last settle day, EXCELLENT / NORMAL
-- for ground that is not blocked. A block with no named cause is reported as
-- real with the cause not yet reported: the family may grow causes later and
-- this surface must not pretend to a closed list. Moisture, water and the
-- captured harvest score are never rendered here.

--- The mod's own discovery gate, the same one the disease layer paints by.
--- The field's discovered flag reveals the whole field; otherwise only a
--- fresh walked cell of the local viewing farm's mask counts as scouted.
---@return boolean
function SoilMapOverlay:_isCellScouted(farmlandId, worldX, worldZ)
    local soilSystem = self.soilSystem
    local fieldEntry = soilSystem and soilSystem.fieldData and soilSystem.fieldData[farmlandId]
    if fieldEntry ~= nil and fieldEntry.diseaseDiscovered then return true end
    local scouting = soilSystem and soilSystem.spatialScouting
    if scouting == nil or type(scouting.isArmed) ~= "function" or not scouting:isArmed() then
        return false
    end
    if SpatialScouting == nil or type(SpatialScouting.cellKey) ~= "function"
       or type(SpatialScouting.isOrdinaryFarmId) ~= "function"
       or type(scouting.isFresh) ~= "function" then
        return false
    end
    local viewingFarm = g_localPlayer and g_localPlayer.farmId
    local day = g_currentMission and g_currentMission.environment
        and g_currentMission.environment.currentDay
    if not SpatialScouting.isOrdinaryFarmId(viewingFarm) or day == nil then return false end
    local ok, fresh = pcall(function()
        return scouting:isFresh(viewingFarm, farmlandId, SpatialScouting.cellKey(worldX, worldZ), day)
    end)
    return ok and fresh == true
end

--- Read the growth judgement for a selected cell. Returns a small record the
--- tooltip renders from; never nil, so "unread" (nil on the cell) stays
--- distinct from "read and nothing to show".
---   { state = "off" }                       family not live, or getter nil
---   { state = "unknown" }                   unscouted
---   { state = "read", info = <getter>, settledDay = <day|nil> }
---@param sel table the selectedCell record
---@return table
function SoilMapOverlay:_readCellGrowth(sel)
    local OFF = { state = "off" }
    if sel == nil or sel.farmlandId == nil then return OFF end
    local sfm = g_currentMission and g_currentMission.soilFertilityManager
    if sfm == nil or type(sfm.getCellGrowthInfo) ~= "function" then return OFF end
    -- Ride Soil's own stand-down: settings off, or Precision Farming present.
    if (sfm.settings ~= nil and sfm.settings.enabled == false) or sfm._disabledByPF then return OFF end
    if not self:_isCellScouted(sel.farmlandId, sel.worldX, sel.worldZ) then
        return { state = "unknown" }
    end
    local info = sfm:getCellGrowthInfo(sel.farmlandId, sel.worldX, sel.worldZ)
    if type(info) ~= "table" then return OFF end
    -- As-of day: the field summary's settle day. The published summary getter
    -- does not carry it, so this same-mod read looks at the mask's own record
    -- and treats absence as "not settled yet".
    local settledDay = nil
    local v = sfm.viability
    local summaries = v and v._summaries
    local s = summaries and summaries[sel.farmlandId]
    if type(s) == "table" and type(s.day) == "number" then settledDay = s.day end
    return { state = "read", info = info, settledDay = settledDay }
end

--- Called from SoilMapHooks.onMouseEvent when the soil page is active and the
--- user clicks the map area. Finds which soil cell was clicked and stores it
--- as self.selectedCell for drawing the tooltip in onDraw.
---@param ingameMap table   The IngameMap object
---@param screenX   number  Normalized screen X of click
---@param screenY   number  Normalized screen Y of click
function SoilMapOverlay:onMapClick(ingameMap, screenX, screenY)
    local worldX, worldZ = self:screenToWorldPosition(ingameMap, screenX, screenY)
    if not worldX then
        self.selectedCell = nil
        return
    end

    -- Snap to cell grid
    local zone     = SoilConstants.ZONE
    local cellSize = zone.CELL_SIZE
    local cellCX   = math.floor(worldX / cellSize)
    local cellCZ   = math.floor(worldZ / cellSize)

    -- If user clicked the already-selected cell, deselect (toggle)
    if self.selectedCell
       and self.selectedCell.cellCX == cellCX
       and self.selectedCell.cellCZ == cellCZ then
        self.selectedCell = nil
        return
    end

    local farmlandId = g_farmlandManager and g_farmlandManager:getFarmlandAtWorldPosition(worldX, worldZ)
    if type(farmlandId) == "table" then farmlandId = farmlandId.id end
    if not farmlandId or farmlandId <= 0 then
        self.selectedCell = nil
        return
    end

    -- Cell centre
    local cellWorldX = cellCX * cellSize + cellSize * 0.5
    local cellWorldZ = cellCZ * cellSize + cellSize * 0.5

    local info = self.soilSystem and self.soilSystem:getFieldInfo(farmlandId, cellWorldX, cellWorldZ)
    if not info then
        self.selectedCell = nil
        return
    end

    self.selectedCell = {
        cellCX       = cellCX,
        cellCZ       = cellCZ,
        worldX       = cellWorldX,
        worldZ       = cellWorldZ,
        farmlandId   = farmlandId,
        info         = info,
        fromZoneCell = info.fromZoneCell or false,
    }
    -- Growth read at the click: the explicit read the window allows.
    self.selectedCell.growth = self:_readCellGrowth(self.selectedCell)
    -- Force overlay refresh so tile colors match the freshly-read tooltip data
    self.nextSampleUpdateTime = 0
    SoilLogger.debug("SoilMapOverlay: cell selected field=%s cell=[%d,%d]",
        tostring(farmlandId), cellCX, cellCZ)
end

--- Draw the cell-inspection tooltip over the selected cell on the PDA map.
--- Content is layer-specific: only data relevant to the active layer is shown.
---@param ingameMap table
---@param mapX      number  Left edge of map render area (normalized)
---@param mapY      number  Bottom edge of map render area (normalized)
---@param mapWidth  number
---@param mapHeight number
function SoilMapOverlay:drawCellTooltip(ingameMap, mapX, mapY, mapWidth, mapHeight)
    local sel = self.selectedCell
    if not sel then return end

    local sx, sy = self:worldToScreenPosition(ingameMap, sel.worldX, sel.worldZ)
    if not sx then return end

    sx = math.max(mapX, math.min(mapX + mapWidth,  sx))
    sy = math.max(mapY, math.min(mapY + mapHeight, sy))

    local info     = sel.info
    local layerIdx = self.settings.activeMapLayer or 1
    local est      = not sel.fromZoneCell
    local ppm      = SoilConstants.PPM_DISPLAY or { N = 1, P = 1, K = 1 }

    local ttPOOR, ttFAIR, ttGOOD = self:statusColors()
    local DIM = { 0.55, 0.55, 0.62 }
    local NEU = { 0.85, 0.85, 0.90 }
    local ppmUnit = g_i18n:getText("sf_hud_unit_ppm")

    local function fmtV(s) return est and (s .. "~") or s end
    local function clrStatus(status)
        if status == "Good" then return ttGOOD[1], ttGOOD[2], ttGOOD[3]
        elseif status == "Fair" then return ttFAIR[1], ttFAIR[2], ttFAIR[3]
        else return ttPOOR[1], ttPOOR[2], ttPOOR[3] end
    end
    local function clrPct(pct, low, med)
        if pct < low then return ttGOOD[1], ttGOOD[2], ttGOOD[3]
        elseif pct < med then return ttFAIR[1], ttFAIR[2], ttFAIR[3]
        else return ttPOOR[1], ttPOOR[2], ttPOOR[3] end
    end
    -- Localized crop name (#635) - see SoilUtils.getCropDisplayName.
    local function cropTitle(name)
        return SoilUtils.getCropDisplayName(name)
    end

    -- Build layer-specific row list: each entry { label, value, r, g, b }
    local rows = {}
    local function addRow(lbl, val, r, g, b)
        rows[#rows + 1] = { label = lbl, value = val, r = r, g = g, b = b }
    end

    if layerIdx >= 1 and layerIdx <= 3 then
        -- ── Nutrient layer (N / P / K) ──────────────────────────
        local nInfo, ppmMul, lbl
        if     layerIdx == 1 then nInfo = info.nitrogen;   ppmMul = ppm.N; lbl = tr("sf_map_layer_n", "Nitrogen (N)")
        elseif layerIdx == 2 then nInfo = info.phosphorus; ppmMul = ppm.P; lbl = tr("sf_map_layer_p", "Phosphorus (P)")
        else                       nInfo = info.potassium;  ppmMul = ppm.K; lbl = tr("sf_map_layer_k", "Potassium (K)") end

        local val = (nInfo.value or 0) * ppmMul
        addRow(lbl, fmtV(string.format("%d %s", math.floor(val + 0.5), ppmUnit)), clrStatus(nInfo.status))

        local targKey = (layerIdx == 1) and "N" or (layerIdx == 2) and "P" or "K"
        local ct = info.cropTargets
        local targetLabel = tr("sf_map_target", "Target")
        local gapLabel = tr("sf_map_gap", "Gap")
        if ct and ct[targKey] then
                local target = ct[targKey].opt * ppmMul
                local gap    = val - target
                -- #1197: while the plan sets the targets, name the planned crop
                local crop   = cropTitle(info.plannedActive and info.plannedCrop or info.lastCrop) or tr("sf_hud_fallow", "Crop")
                if layerIdx == 1 and info.nitrogenExempt then
                    -- [#1192] soybean or pea standing: no N target and no gap, one neutral row
                    addRow(gapLabel, tr("sf_n_fixed_by_crop", "Fixed"), NEU[1], NEU[2], NEU[3])
                else
                addRow(targetLabel .. " (" .. crop .. ")", string.format("%d %s", math.floor(target + 0.5), ppmUnit), NEU[1], NEU[2], NEU[3])
                if gap >= 0 then
                    addRow(gapLabel, string.format("+%d %s", math.floor(gap + 0.5), ppmUnit), ttGOOD[1], ttGOOD[2], ttGOOD[3])
                else
                    -- RSF-F345: pattern key so a translator can reorder figure and unit; a
                    -- malformed translation falls back to the English pattern instead of
                    -- throwing out of the tooltip draw.
                    local needN = math.floor(-gap + 0.5)
                    local okNeed, needStr = pcall(string.format, tr("sf_map_gap_needed", "%d %s needed"), needN, ppmUnit)
                    if not okNeed then needStr = string.format("%d %s needed", needN, ppmUnit) end
                    addRow(gapLabel, needStr, ttPOOR[1], ttPOOR[2], ttPOOR[3])
                end
                end
            else
                local crop = cropTitle(info.lastCrop)
                addRow(targetLabel, crop and (tr("sf_map_target_no_data", "No data") .. ": " .. crop) or tr("sf_map_target_none", "No crop planted"), DIM[1], DIM[2], DIM[3])
            end

    elseif layerIdx == 4 then
        -- ── pH layer ────────────────────────────────────────────
        local pH = info.pH and (math.floor((info.pH * 10) + 0.5) / 10) or nil
        local condLabel, actionLabel, condR, condG, condB
        if pH == nil then
            condLabel = tr("sf_map_target_no_data", "No data"); actionLabel = ""
            condR, condG, condB = DIM[1], DIM[2], DIM[3]
        elseif pH >= 6.5 and pH <= 7.0 then
            condLabel = tr("sf_map_ph_optimal", "Optimal");              actionLabel = tr("sf_map_ph_none_needed", "None needed")
            condR, condG, condB = ttGOOD[1], ttGOOD[2], ttGOOD[3]
        elseif pH > 7.0 and pH <= 7.5 then
            condLabel = tr("sf_map_ph_over_limed", "Over-limed");           actionLabel = tr("sf_map_ph_normalize", "Allow to normalize")
            condR, condG, condB = ttPOOR[1], ttPOOR[2], ttPOOR[3]
        elseif pH > 7.5 then
            condLabel = tr("sf_map_ph_severely_over_limed", "Severely over-limed");  actionLabel = tr("sf_map_ph_apply_sulfur", "Apply sulfur")
            condR, condG, condB = ttPOOR[1], ttPOOR[2], ttPOOR[3]
        elseif pH >= 5.5 then
            condLabel = tr("sf_map_ph_slightly_acidic", "Slightly acidic");      actionLabel = tr("sf_map_ph_apply_lime", "Apply lime")
            condR, condG, condB = ttFAIR[1], ttFAIR[2], ttFAIR[3]
        else
            condLabel = tr("sf_map_ph_very_acidic", "Very acidic");          actionLabel = tr("sf_map_ph_apply_lime_urgent", "Apply lime urgently")
            condR, condG, condB = ttPOOR[1], ttPOOR[2], ttPOOR[3]
        end
        -- [RSF-F219] Guarded at the format call: the click stored the whole info
        -- table and the layer is chosen here, so a cell clicked on another layer
        -- and switched to pH through the settings panel reaches this branch with
        -- a positional miss (info.pH == nil). No numeric row, no formatter call,
        -- and pHLastKnown is never shown as the current pH. The No data
        -- condition row above stays.
        if pH ~= nil then
            addRow("pH",    fmtV(string.format("%.1f", pH)), condR, condG, condB)
        end
        addRow(tr("sf_map_condition", "Condition"), condLabel,   condR, condG, condB)
        addRow(tr("sf_map_treatment", "Treatment"), actionLabel, NEU[1], NEU[2], NEU[3])

    elseif layerIdx == 5 then
        -- ── Organic Matter ──────────────────────────────────────
        local om = math.floor(((info.organicMatter or 0) * 10) + 0.5) / 10
        local rc = SoilConstants.REPORT_COLORS
        local omR, omG, omB, hint
        if om >= (rc and rc.OM_GOOD or 4.0) then
            omR, omG, omB = ttGOOD[1], ttGOOD[2], ttGOOD[3]
            hint = tr("sf_map_om_healthy", "Healthy - maintain with straw")
        elseif om >= (rc and rc.OM_FAIR or 2.5) then
            omR, omG, omB = ttFAIR[1], ttFAIR[2], ttFAIR[3]
            hint = tr("sf_map_om_fair", "Incorporate straw / manure")
        else
            omR, omG, omB = ttPOOR[1], ttPOOR[2], ttPOOR[3]
            hint = tr("sf_map_om_low", "Low - add manure or digestate")
        end
        addRow(tr("sf_map_layer_om", "Organic Matter"), fmtV(string.format("%.1f%%", om)), omR, omG, omB)
        addRow(tr("sf_map_tip", "Tip"), hint, NEU[1], NEU[2], NEU[3])

    elseif layerIdx == 6 then
        -- ── Field Urgency ───────────────────────────────────────
        local urgency = self.soilSystem and self.soilSystem:getFieldUrgency(sel.farmlandId) or 0
        local uR, uG, uB
        if urgency > 66 then uR, uG, uB = ttPOOR[1], ttPOOR[2], ttPOOR[3]
        elseif urgency > 33 then uR, uG, uB = ttFAIR[1], ttFAIR[2], ttFAIR[3]
        else uR, uG, uB = ttGOOD[1], ttGOOD[2], ttGOOD[3] end
        addRow(tr("sf_map_layer_urgency", "Urgency"), string.format("%d / 100", math.floor(urgency + 0.5)), uR, uG, uB)

        local T = SoilConstants.STATUS_THRESHOLDS
        local limLabel = tr("sf_map_balanced", "Balanced")
        local limR, limG, limB = ttGOOD[1], ttGOOD[2], ttGOOD[3]
        local worst = 0
        local function checkNutrient(val, thresh, name)
            if val < thresh then
                local def = thresh - val
                if def > worst then
                    worst = def; limLabel = name
                    limR, limG, limB = ttPOOR[1], ttPOOR[2], ttPOOR[3]
                end
            end
        end
        -- [#1196] Each against the field's need level (getFieldInfo.needLevels), else fair
        local lv = info.needLevels or {}
        if not info.nitrogenExempt then   -- #1192: N is never limiting while soybean or pea stands
            checkNutrient(info.nitrogen.exact   or info.nitrogen.value   or 0, lv.N or (T.nitrogen   and T.nitrogen.fair)   or 50, tr("sf_map_layer_n", "Nitrogen (N)"))
        end
        checkNutrient(info.phosphorus.exact or info.phosphorus.value or 0, lv.P or (T.phosphorus and T.phosphorus.fair) or 30, tr("sf_map_layer_p", "Phosphorus (P)"))
        checkNutrient(info.potassium.exact  or info.potassium.value  or 0, lv.K or (T.potassium  and T.potassium.fair)  or 80, tr("sf_map_layer_k", "Potassium (K)"))
        addRow(tr("sf_map_limiting", "Limiting"), limLabel, limR, limG, limB)

        local crop = cropTitle(info.lastCrop) or tr("sf_hud_fallow", "Fallow")
        addRow(tr("sf_map_crop", "Crop"), crop, NEU[1], NEU[2], NEU[3])

    elseif layerIdx == 7 then
        -- ── Weed Pressure ───────────────────────────────────────
        local wp     = math.floor((info.weedPressure or 0) + 0.5)
        local wConst = SoilConstants.WEED_PRESSURE or {}
        local wLow, wMed = wConst.LOW or 20, wConst.MEDIUM or 50
        addRow(tr("sf_map_weed_pressure", "Weed Pressure"), string.format("%d%%", wp), clrPct(wp, wLow, wMed))
        if info.herbicideActive then
            addRow(tr("sf_map_herbicide", "Herbicide"), tr("sf_map_active", "Active"), ttGOOD[1], ttGOOD[2], ttGOOD[3])
        elseif wp >= wLow then
            addRow(tr("sf_map_herbicide", "Herbicide"), tr("sf_map_not_applied", "Not applied"), ttFAIR[1], ttFAIR[2], ttFAIR[3])
        else
            addRow(tr("sf_map_herbicide", "Herbicide"), tr("sf_map_not_needed", "Not needed"), NEU[1], NEU[2], NEU[3])
        end

    elseif layerIdx == 8 then
        -- ── Pest Pressure ───────────────────────────────────────
        local pp = math.floor((info.pestPressure or 0) + 0.5)
        addRow(tr("sf_map_pest_pressure", "Pest Pressure"), string.format("%d%%", pp), clrPct(pp, 20, 50))
        if info.insecticideActive then
            addRow(tr("sf_map_insecticide", "Insecticide"), tr("sf_map_active", "Active"), ttGOOD[1], ttGOOD[2], ttGOOD[3])
        elseif pp >= 20 then
            addRow(tr("sf_map_insecticide", "Insecticide"), tr("sf_map_not_applied", "Not applied"), ttFAIR[1], ttFAIR[2], ttFAIR[3])
        else
            addRow(tr("sf_map_insecticide", "Insecticide"), tr("sf_map_not_needed", "Not needed"), NEU[1], NEU[2], NEU[3])
        end

    elseif layerIdx == 9 then
        -- ── Disease Pressure ────────────────────────────────────
        if info.shownDiseasePressure == nil then
            -- Unscouted: no percentage, no fungicide hint (would leak the disease).
            addRow(tr("sf_map_disease_pressure", "Disease Pressure"), g_i18n:getText("sf_unscouted"), NEU[1], NEU[2], NEU[3])
        else
            local dp = math.floor((info.shownDiseasePressure or 0) + 0.5)
            addRow(tr("sf_map_disease_pressure", "Disease Pressure"), string.format("%d%%", dp), clrPct(dp, 20, 50))
            if info.fungicideActive then
                addRow(tr("sf_map_fungicide", "Fungicide"), tr("sf_map_active", "Active"), ttGOOD[1], ttGOOD[2], ttGOOD[3])
            elseif dp >= 20 then
                addRow(tr("sf_map_fungicide", "Fungicide"), tr("sf_map_not_applied", "Not applied"), ttFAIR[1], ttFAIR[2], ttFAIR[3])
            else
                addRow(tr("sf_map_fungicide", "Fungicide"), tr("sf_map_not_needed", "Not needed"), NEU[1], NEU[2], NEU[3])
            end
        end

    elseif layerIdx == 12 then
        -- ── Organic certification standing ──────────────────────
        local farmlandId = sel.farmlandId
        local org = self:_organicStateForField(farmlandId)
        local state = org and org.state
        local CONV = SoilConstants.ORGANIC and SoilConstants.ORGANIC.STATE_CONVENTIONAL
        local TRANS = SoilConstants.ORGANIC and SoilConstants.ORGANIC.STATE_TRANSITION
        local CERT = SoilConstants.ORGANIC and SoilConstants.ORGANIC.STATE_CERTIFIED
        if state == CERT then
            local cr, cg, cb = self:organicCertifiedColor()
            addRow(tr("sf_org_legend_certified", "Certified"),
                tr("sf_org_tt_certified", "Organic certified"), cr, cg, cb)
        elseif state == TRANS then
            local trC, tgC, tbC = self:organicTransitionColor()
            local needed = (org and org.transitionDaysNeeded) or 0
            local accrued = (org and org.daysAccrued) or 0
            local pct = (needed > 0) and math.floor(100 * math.min(1, accrued / needed) + 0.5) or 0
            addRow(tr("sf_org_legend_transition", "Transitioning"),
                string.format(tr("sf_org_tt_progress", "%d%% · %d / %d days"), pct, accrued, needed),
                trC, tgC, tbC)
        else
            addRow(tr("sf_org_legend_conventional", "Conventional"),
                tr("sf_org_tt_conventional", "Not in organic conversion"), NEU[1], NEU[2], NEU[3])
        end

    elseif layerIdx == 10 then
        -- ── Compaction ──────────────────────────────────────────
        local comp = math.floor((info.compaction or 0) + 0.5)
        local cR, cG, cB, action
        if comp < 25 then
            cR, cG, cB = ttGOOD[1], ttGOOD[2], ttGOOD[3]; action = tr("sf_map_compaction_ok", "No action needed")
        elseif comp < 60 then
            cR, cG, cB = ttFAIR[1], ttFAIR[2], ttFAIR[3]; action = tr("sf_map_compaction_recommended", "Subsoiling recommended")
        else
            cR, cG, cB = ttPOOR[1], ttPOOR[2], ttPOOR[3]; action = tr("sf_map_compaction_urgent", "Subsoiling urgent")
        end
        addRow(tr("sf_map_layer_compaction", "Compaction"), string.format("%d%%", comp), cR, cG, cB)
        addRow(tr("sf_map_treatment", "Treatment"),  action, cR, cG, cB)

    elseif layerIdx == 11 then
        -- ── Yield potential (field-average) ──────────────────────
        if info.yieldEfficiency == nil then
            addRow(tr("sf_map_layer_yield", "Yield"), "n/a", NEU[1], NEU[2], NEU[3])
        else
            local y = math.floor(info.yieldEfficiency + 0.5)
            local yR, yG, yB
            if y >= 80 then     yR, yG, yB = ttGOOD[1], ttGOOD[2], ttGOOD[3]
            elseif y >= 55 then yR, yG, yB = ttFAIR[1], ttFAIR[2], ttFAIR[3]
            else                yR, yG, yB = ttPOOR[1], ttPOOR[2], ttPOOR[3] end
            addRow(tr("sf_map_layer_yield", "Yield"), string.format("%d%%", y), yR, yG, yB)
        end
    else
        return
    end

    -- ── Growth inspect rows (every layer) ─────────────────────
    if sel.growth == nil or self._growthReread then
        self._growthReread = false
        sel.growth = self:_readCellGrowth(sel)
    end
    local growth = sel.growth
    local growthLabel = tr("sf_growth_label", "Growth")
    if growth.state == "unknown" then
        addRow(growthLabel, tr("sf_growth_unknown", "Unknown, unscouted"), DIM[1], DIM[2], DIM[3])
    elseif growth.state == "read" and type(growth.info) == "table" then
        local gi = growth.info
        local by = (type(gi.blockedBy) == "table") and gi.blockedBy or {}
        local bands = (type(gi.bands) == "table") and gi.bands or {}
        local EXC = (ViabilityMask and ViabilityMask.BAND_EXCELLENT) or "excellent"
        local NRM = (ViabilityMask and ViabilityMask.BAND_NORMAL) or "normal"
        local function bandText(b)
            if b == EXC then return tr("sf_growth_excellent", "Excellent"), ttGOOD[1], ttGOOD[2], ttGOOD[3] end
            return tr("sf_growth_normal", "Normal"), NEU[1], NEU[2], NEU[3]
        end
        if gi.blocked then
            addRow(growthLabel, tr("sf_growth_blocked", "Blocked"), ttPOOR[1], ttPOOR[2], ttPOOR[3])
            local named = false
            if by.n then
                addRow(tr("sf_map_layer_n", "Nitrogen (N)"), tr("sf_growth_blocked", "Blocked"), ttPOOR[1], ttPOOR[2], ttPOOR[3])
                named = true
            end
            if by.compaction then
                addRow(tr("sf_map_layer_compaction", "Compaction"), tr("sf_growth_blocked", "Blocked"), ttPOOR[1], ttPOOR[2], ttPOOR[3])
                named = true
            end
            if not named then
                -- The block is real; the family has not named a cause this
                -- surface knows how to show. Say so rather than guess.
                addRow(tr("sf_growth_cause", "Cause"), tr("sf_growth_cause_unreported", "Not yet reported"), ttFAIR[1], ttFAIR[2], ttFAIR[3])
            end
        else
            -- Ahead or level: only nitrogen and compaction vote here.
            local overall = NRM
            if bands.n == EXC or bands.compaction == EXC then overall = EXC end
            local oTxt, oR, oG, oB = bandText(overall)
            addRow(growthLabel, oTxt, oR, oG, oB)
            if bands.n ~= nil then
                local t, r, g, b = bandText(bands.n)
                addRow(tr("sf_map_layer_n", "Nitrogen (N)"), t, r, g, b)
            end
            if bands.compaction ~= nil then
                local t, r, g, b = bandText(bands.compaction)
                addRow(tr("sf_map_layer_compaction", "Compaction"), t, r, g, b)
            end
        end
        -- Growth credit in days. nil is the family's neutral reading and is
        -- shown as none, never as zero.
        if type(gi.credit) == "number" then
            local days = math.floor(gi.credit + 0.5)
            local cR, cG, cB = NEU[1], NEU[2], NEU[3]
            if days > 0 then cR, cG, cB = ttGOOD[1], ttGOOD[2], ttGOOD[3] end
            addRow(tr("sf_growth_credit", "Growth credit"), string.format(tr("sf_growth_credit_days", "%d days"), days), cR, cG, cB)
        else
            addRow(tr("sf_growth_credit", "Growth credit"), tr("sf_growth_credit_none", "None"), DIM[1], DIM[2], DIM[3])
        end
        -- As of the field's last settle day, when the summary carries one.
        local today = g_currentMission and g_currentMission.environment
            and g_currentMission.environment.currentMonotonicDay
        if type(growth.settledDay) == "number" and type(today) == "number" then
            local ago = math.max(0, math.floor(today - growth.settledDay + 0.5))
            local agoTxt
            if ago == 0 then agoTxt = tr("sf_growth_settled_today", "Today")
            elseif ago == 1 then agoTxt = tr("sf_growth_settled_day_ago", "1 day ago")
            else agoTxt = string.format(tr("sf_growth_settled_days_ago", "%d days ago"), ago) end
            addRow(tr("sf_growth_settled", "Settled"), agoTxt, DIM[1], DIM[2], DIM[3])
        end
    end

    if #rows == 0 then return end

    -- ── Box sizing: height grows with row count ───────────────
    local nRows   = #rows
    local boxW, _ = getNormalizedScreenValues(200, 0)
    local padX, _ = getNormalizedScreenValues(10,  0)
    local _, lineH  = getNormalizedScreenValues(0, 15)
    local _, titleH = getNormalizedScreenValues(0, 22)
    local _, textSz = getNormalizedScreenValues(0, 11)
    local _, titSz  = getNormalizedScreenValues(0, 13)
    local _, bdrT   = getNormalizedScreenValues(0,  1)
    local dotSz, _  = getNormalizedScreenValues(5,  0)
    local boxH = titleH + lineH * nRows + lineH * 0.9

    -- ── Box position ─────────────────────────────────────────
    local gapX = getNormalizedScreenValues(16, 0)
    local bx = sx + gapX
    if bx + boxW > mapX + mapWidth then bx = sx - boxW - gapX end
    local by = sy - boxH * 0.5
    by = math.max(mapY, math.min(mapY + mapHeight - boxH, by))

    -- ── Highlight dot + connector ─────────────────────────────
    drawFilledRect(sx - dotSz * 0.5, sy - dotSz * 0.5, dotSz, dotSz, 1, 1, 1, 0.95)
    local lineEndX = (bx > sx) and bx or (bx + boxW)
    local _, lineH1 = getNormalizedScreenValues(0, 1)
    drawFilledRect(math.min(sx, lineEndX), sy - lineH1 * 0.5,
                   math.abs(lineEndX - sx), lineH1, 0.6, 0.7, 0.9, 0.5)

    -- ── Background + borders ──────────────────────────────────
    drawFilledRect(bx, by, boxW, boxH, 0.04, 0.04, 0.07, 0.93)
    drawFilledRect(bx,               by + boxH - bdrT, boxW, bdrT, 0.4, 0.65, 1.0, 0.8)
    drawFilledRect(bx,               by,               boxW, bdrT, 0.4, 0.65, 1.0, 0.4)
    drawFilledRect(bx,               by,               bdrT, boxH, 0.4, 0.65, 1.0, 0.4)
    drawFilledRect(bx + boxW - bdrT, by,               bdrT, boxH, 0.4, 0.65, 1.0, 0.4)

    -- ── Title bar ─────────────────────────────────────────────
    local titleY = by + boxH - titleH
    setTextBold(true)
    setTextColor(0.65, 0.85, 1.0, 1.0)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextVerticalAlignment(RenderText.VERTICAL_ALIGN_MIDDLE)
    local fieldTitle = string.format(g_i18n:getText("sf_hud_field"), sel.farmlandId)
    renderText(bx + padX, titleY + titleH * 0.5, titSz,
               fieldTitle .. string.format("  [%d, %d]", sel.cellCX, sel.cellCZ))
    setTextBold(false)
    drawFilledRect(bx + padX, titleY - bdrT, boxW - padX * 2, bdrT, 0.4, 0.65, 1.0, 0.3)

    -- ── Data rows ─────────────────────────────────────────────
    local rowY = titleY - lineH * 1.1
    for _, r in ipairs(rows) do
        local midY = rowY + lineH * 0.5
        setTextColor(DIM[1], DIM[2], DIM[3], 1.0)
        setTextAlignment(RenderText.ALIGN_LEFT)
        renderText(bx + padX, midY, textSz, r.label)
        setTextColor(r.r, r.g, r.b, 1.0)
        setTextAlignment(RenderText.ALIGN_RIGHT)
        renderText(bx + boxW - padX, midY, textSz, r.value)
        rowY = rowY - lineH
    end

    setTextBold(false)
    setTextColor(1, 1, 1, 1)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextVerticalAlignment(RenderText.VERTICAL_ALIGN_BASELINE)
end

-- ── Sidebar Rendering ─────────────────────────────────────

function SoilMapOverlay:getSidebarBounds(frame)
    local minW, _ = getNormalizedScreenValues(230, 0)
    local marginX, marginY = getNormalizedScreenValues(8, 8)
    local safeX, safeY = getNormalizedScreenValues(6, 6)
    
    local panelX = safeX + marginX
    local panelWidth = minW

    if frame.filterList then
        panelX = frame.filterList.absPosition[1]
        panelWidth = frame.filterList.absSize[1]
    end

    -- Top Y starts below the selector - added extra margin to avoid dots clipping
    local topY = 0.82 
    if frame.mapOverviewSelector then
        local _, extraMargin = getNormalizedScreenValues(0, 45) -- Push buttons down
        topY = frame.mapOverviewSelector.absPosition[2] - extraMargin
    end

    return panelX, topY, panelWidth
end

function SoilMapOverlay:onDrawHud(frame)
    self.buttonRects = {}
    
    local panelX, topY, panelWidth = self:getSidebarBounds(frame)
    local _, buttonH = getNormalizedScreenValues(0, 38)
    local _, marginY = getNormalizedScreenValues(0, 4)
    local _, textSize = getNormalizedScreenValues(0, 15)
    local padX, _ = getNormalizedScreenValues(10, 0)
    local accentW, _ = getNormalizedScreenValues(4, 0)

    local activeIdx = self.settings.activeMapLayer or 0

    -- 1. Draw 9 Nutrient Buttons (from top down)
    local currentY = topY - buttonH
    for i = 1, SoilMapOverlay.LAYER_COUNT do
        local isActive = (i == activeIdx)
        
        local bgR, bgG, bgB = 0.05, 0.05, 0.05
        if isActive then bgR, bgG, bgB = 0.12, 0.12, 0.12 end
        drawFilledRect(panelX, currentY, panelWidth, buttonH, bgR, bgG, bgB, 0.85)
        
        local color = SoilMapOverlay.LAYER_ACCENT[i]
        drawFilledRect(panelX, currentY, accentW, buttonH, color[1], color[2], color[3], 1.0)
        
        if isActive then
            self:drawThinBorder(panelX, currentY, panelWidth, buttonH, 0.8, 0.8, 0.8, 0.5)
        end

        local key = SoilMapOverlay.LAYER_KEYS[i]
        local name = SoilL10n.tr(key, key)
        
        setTextBold(isActive)
        setTextColor(isActive and 1 or 0.8, isActive and 1 or 0.8, isActive and 1 or 0.8, 1)
        setTextAlignment(RenderText.ALIGN_LEFT)
        renderText(panelX + padX + accentW, currentY + buttonH * 0.3, textSize, name)
        
        table.insert(self.buttonRects, {
            x1 = panelX, y1 = currentY, 
            x2 = panelX + panelWidth, y2 = currentY + buttonH,
            index = i
        })

        currentY = currentY - buttonH - marginY
    end

    -- 2. Separator line
    local _, sepH    = getNormalizedScreenValues(0, 1)
    local _, sepGap  = getNormalizedScreenValues(0, 6)
    currentY = currentY - sepGap
    drawFilledRect(panelX, currentY, panelWidth, sepH, 0.45, 0.45, 0.45, 0.45)
    currentY = currentY - sepH - sepGap

    -- 3. Action buttons
    local _, actionH      = getNormalizedScreenValues(0, 30)
    local _, actionMargin = getNormalizedScreenValues(0, 3)

    local actionButtons = {
        { key = "sf_map_btn_disable",   label = "Disable Overlay", action = "disable"   },
        { key = "sf_map_btn_help",      label = "Help",            action = "help"      },
    }

    for _, btn in ipairs(actionButtons) do
        drawFilledRect(panelX, currentY, panelWidth, actionH, 0.07, 0.07, 0.13, 0.88)
        drawFilledRect(panelX, currentY, accentW, actionH, 0.55, 0.55, 0.78, 1.0)
        self:drawThinBorder(panelX, currentY, panelWidth, actionH, 0.4, 0.4, 0.6, 0.55)

        setTextBold(false)
        setTextColor(0.80, 0.80, 1.0, 1)
        setTextAlignment(RenderText.ALIGN_LEFT)
        renderText(panelX + padX + accentW, currentY + actionH * 0.28, textSize,
                   tr(btn.key, btn.label))

        table.insert(self.buttonRects, {
            x1 = panelX, y1 = currentY,
            x2 = panelX + panelWidth, y2 = currentY + actionH,
            action = btn.action,
        })

        currentY = currentY - actionH - actionMargin
    end

    -- 5. Health Summary + 6. Layer info box, in a FIXED slot below the column.
    --    The legend slot is always reserved (sepGap + legendH), so toggling a
    --    layer on or off never moves the summary or the info box.
    local _, legendH    = getNormalizedScreenValues(0, 24)
    local _, summaryH   = getNormalizedScreenValues(0, 74)
    local _, summaryGap = getNormalizedScreenValues(0, 16)

    local summaryY = currentY - sepGap - legendH - summaryGap - summaryH

    -- Legend goes into the reserved slot above the summary when a layer is on.
    if activeIdx > 0 then
        self:drawLegend(panelX, currentY - sepGap, panelWidth)
    end

    self:drawSummaryAt(frame, panelX, summaryY, panelWidth, summaryH)

    -- Info box: fixed below the summary, drawn only when a layer is selected.
    if activeIdx > 0 then
        local _, infoGap = getNormalizedScreenValues(0, 10)
        self:drawLayerInfoBox(panelX, summaryY - infoGap, panelWidth, activeIdx)
    end
end

function SoilMapOverlay:drawSummaryAt(frame, panelX, panelY, panelWidth, panelHeight)
    local padX, padY = getNormalizedScreenValues(11, 9)
    local _, titleSize = getNormalizedScreenValues(0, 16)
    local _, statusSize = getNormalizedScreenValues(0, 13)
    local _, barHeight = getNormalizedScreenValues(0, 11)
    local _, rowGap = getNormalizedScreenValues(0, 8)
    local indicatorWidth, indicatorHeightPad = getNormalizedScreenValues(2, 2)

    local health = self:getAverageHealth()
    local healthPercent = math.floor(health * 100 + 0.5)
    
    local barX = panelX + padX
    local barY = panelY + padY + statusSize + rowGap
    local barWidth = panelWidth - padX * 2
    local headerY = barY + barHeight + rowGap
    local statusY = panelY + padY

    drawFilledRect(panelX, panelY, panelWidth, panelHeight, 0.03, 0.03, 0.03, 0.86)
    self:drawThinBorder(panelX, panelY, panelWidth, panelHeight, 0.62, 0.62, 0.62, 0.78)

    drawFilledRect(barX, barY, barWidth, barHeight, 0.12, 0.12, 0.12, 0.94)
    self:drawHealthGradientBar(barX, barY, barWidth, barHeight)
    self:drawThinBorder(barX, barY, barWidth, barHeight, 0.82, 0.82, 0.82, 0.76)

    local markerX = barX + barWidth * health
    drawFilledRect(markerX - indicatorWidth * 0.5, barY - indicatorHeightPad, indicatorWidth, barHeight + indicatorHeightPad * 2, 1, 1, 1, 0.94)

    setTextBold(true)
    setTextColor(0.93, 0.93, 0.93, 1)
    setTextAlignment(RenderText.ALIGN_LEFT)
    renderText(barX, headerY, titleSize, SoilL10n.tr("sf_map_health_overall", "Average Soil Health"))

    setTextAlignment(RenderText.ALIGN_RIGHT)
    renderText(barX + barWidth, headerY, titleSize, string.format("%d%%", healthPercent))

    local statusText = "Growth Conditions: Optimal"
    if health < 0.4 then statusText = "Growth Conditions: Poor"
    elseif health < 0.7 then statusText = "Growth Conditions: Fair" end

    setTextBold(false)
    setTextColor(0.80, 0.80, 0.80, 0.95)
    setTextAlignment(RenderText.ALIGN_LEFT)
    renderText(barX, statusY, statusSize, statusText)
    
    setTextColor(1, 1, 1, 1)
end

--- Draw a small black info box (Wizard's RF_InfoBoxBg style: blank.png tinted
--- 0 0 0 0.35) explaining the selected layer. Panel Y is the TOP edge; the box
--- grows downward, so it never climbs over the summary panel above it.
function SoilMapOverlay:drawLayerInfoBox(panelX, panelTopY, panelWidth, layerIdx)
    local nameKey = SoilMapOverlay.LAYER_KEYS[layerIdx]
    local descKey = SoilMapOverlay.LAYER_DESC_KEYS[layerIdx]
    if nameKey == nil or descKey == nil then return 0 end

    local padX, padY = getNormalizedScreenValues(10, 5)
    local _, titleSize = getNormalizedScreenValues(0, 13)
    local _, bodySize  = getNormalizedScreenValues(0, 11)
    local _, lineGap   = getNormalizedScreenValues(0, 3)

    local name = tr(nameKey, "Layer")
    local desc = tr(descKey, SoilMapOverlay.LAYER_DESC_FALLBACK[layerIdx] or "")

    -- Wrap the description to the panel width (bold off for the body measure).
    setTextBold(false)
    local maxTextW = panelWidth - padX * 2
    local lines = wrapText(desc, bodySize, maxTextW)
    local bodyH = #lines * (bodySize + lineGap)
    local titleH = titleSize + lineGap
    local boxH = padY * 2 + titleH + bodyH

    -- Wizard's black info box: blank.png tinted 0 0 0 0.35, thin border.
    local boxY = panelTopY - boxH
    drawFilledRect(panelX, boxY, panelWidth, boxH, 0, 0, 0, 0.35)
    self:drawThinBorder(panelX, boxY, panelWidth, boxH, 0.62, 0.62, 0.62, 0.5)

    -- Title: the layer name, bold, near the top of the box.
    setTextBold(true)
    setTextColor(0.93, 0.93, 0.93, 1)
    setTextAlignment(RenderText.ALIGN_LEFT)
    renderText(panelX + padX, panelTopY - padY - titleSize, titleSize, name)

    -- Body: the wrapped description, below the title.
    setTextBold(false)
    setTextColor(0.80, 0.80, 0.80, 1)
    local lineY = panelTopY - padY - titleSize - lineGap - bodySize
    for _, line in ipairs(lines) do
        renderText(panelX + padX, lineY, bodySize, line)
        lineY = lineY - (bodySize + lineGap)
    end

    setTextBold(false)
    setTextColor(1, 1, 1, 1)
    setTextAlignment(RenderText.ALIGN_LEFT)
    return boxH
end

-- ── Color Legend ─────────────────────────────────────────

function SoilMapOverlay:drawLegend(panelX, bottomY, panelWidth)
    local _, legendH = getNormalizedScreenValues(0, 24)
    local padX, _    = getNormalizedScreenValues(10, 0)
    local _, barH    = getNormalizedScreenValues(0, 7)
    local _, textSz  = getNormalizedScreenValues(0, 11)

    local legendY  = bottomY - legendH
    local barY     = legendY + (legendH - barH) * 0.5
    local barX     = panelX + padX
    local barW     = panelWidth - padX * 2

    drawFilledRect(panelX, legendY, panelWidth, legendH, 0.04, 0.04, 0.04, 0.80)
    self:drawThinBorder(panelX, legendY, panelWidth, legendH, 0.35, 0.35, 0.35, 0.5)

    if self.settings and self.settings.colorblindMode then
        -- Colorblind: keep 3 discrete swatches
        local POOR, FAIR, GOOD = self:statusColors()
        local _, dotSz = getNormalizedScreenValues(0, 9)
        local dotGapX, _ = getNormalizedScreenValues(4, 0)
        local items = {
            { c = POOR, key = "sf_pda_map_legend_poor", label = "Poor" },
            { c = FAIR, key = "sf_pda_map_legend_fair", label = "Fair" },
            { c = GOOD, key = "sf_pda_map_legend_good", label = "Good" },
        }
        -- Disease layer: unscouted ground has its own reserved "Unscouted" state.
        if (self.settings and self.settings.activeMapLayer) == 9 then
            local ur, ug, ub = self:unknownColor()
            table.insert(items, { c = { ur, ug, ub }, key = "sf_unscouted", label = "Unscouted" })
        end
        -- Organic status: kinds, not a quality ramp.
        if (self.settings and self.settings.activeMapLayer) == 12 then
            local tr, tg, tb = self:organicTransitionColor()
            local cr, cg, cb = self:organicCertifiedColor()
            items = {
                { c = { 0.45, 0.45, 0.45 }, key = "sf_org_legend_conventional", label = "Conventional" },
                { c = { tr, tg, tb }, key = "sf_org_legend_transition", label = "Transitioning" },
                { c = { cr, cg, cb }, key = "sf_org_legend_certified", label = "Certified" },
            }
        end
        local colW   = barW / #items
        local dotCY  = legendY + (legendH - dotSz) * 0.5
        for i, item in ipairs(items) do
            local ix = barX + (i - 1) * colW
            drawFilledRect(ix, dotCY, dotSz, dotSz, item.c[1], item.c[2], item.c[3], 0.92)
            self:drawThinBorder(ix, dotCY, dotSz, dotSz, 0, 0, 0, 0.5)
            setTextBold(false)
            setTextColor(0.72, 0.72, 0.72, 1)
            setTextAlignment(RenderText.ALIGN_LEFT)
            renderText(ix + dotSz + dotGapX, dotCY, textSz, tr(item.key, item.label))
        end
    else
        -- REFINED: PF-style quantized class bar - 15 discrete swatches matching
        -- the exact colour states the DMV map overlay renders, with the layer's
        -- real value range as end labels (e.g. pH 5.0 → 7.5).
        local layerIdx = self.settings and self.settings.activeMapLayer or 0

        -- Organic status: discrete category chips (not a Poor→Good ramp).
        if layerIdx == 12 then
            local trC, tgC, tbC = self:organicTransitionColor()
            local crC, cgC, cbC = self:organicCertifiedColor()
            local items = {
                { c = { 0.45, 0.45, 0.45 }, key = "sf_org_legend_conventional", label = "Conventional" },
                { c = { trC, tgC, tbC }, key = "sf_org_legend_transition", label = "Transitioning" },
                { c = { crC, cgC, cbC }, key = "sf_org_legend_certified", label = "Certified" },
            }
            local _, dotSz = getNormalizedScreenValues(0, 9)
            local dotGapX, _ = getNormalizedScreenValues(4, 0)
            local colW = barW / #items
            local dotCY = legendY + (legendH - (dotSz or 0.01)) * 0.5
            for i, item in ipairs(items) do
                local ix = barX + (i - 1) * colW
                drawFilledRect(ix, dotCY, dotSz, dotSz, item.c[1], item.c[2], item.c[3], 0.92)
                self:drawThinBorder(ix, dotCY, dotSz, dotSz, 0, 0, 0, 0.5)
                setTextBold(false)
                setTextColor(0.72, 0.72, 0.72, 1)
                setTextAlignment(RenderText.ALIGN_LEFT)
                renderText(ix + dotSz + dotGapX, dotCY, textSz, tr(item.key, item.label))
            end
            return
        end

        local vmDef
        local soilSys = self.soilSystem
        if soilSys and soilSys.valueMaps then
            local vmKeys = { [1]="nitrogen", [2]="phosphorus", [3]="potassium",
                             [4]="pH", [5]="organicMatter", [6]="urgency",
                             [7]="weedPressure", [8]="pestPressure",
                             [9]="diseasePressure", [10]="compaction",
                             [11]="yieldEfficiency", [12]="organicStatus" }
            local key = vmKeys[layerIdx]
            if key then
                local entry = soilSys.valueMaps:getLayerEntry(key)
                vmDef = entry and entry.def
            end
        end

        local steps = vmDef and 15 or 40
        local stepW = barW / steps
        local gapW  = vmDef and math.min(stepW * 0.12, 0.0012) or 0
        for i = 0, steps - 1 do
            local r, g, b
            if vmDef then
                local semanticVal = vmDef.minVal + ((i + 1) / 15.0) * (vmDef.maxVal - vmDef.minVal)
                r, g, b = self:valueToLayerColor(layerIdx, semanticVal)
            else
                r, g, b = healthGradient(i / (steps - 1))
            end
            drawFilledRect(barX + i * stepW, barY, stepW - gapW + 0.00001, barH, r, g, b, 0.92)
        end
        self:drawThinBorder(barX, barY, barW, barH, 0.25, 0.25, 0.25, 0.5)

        local labelY = legendY + (legendH - barH) * 0.5 - textSz * 1.1
        setTextBold(false)
        setTextColor(0.72, 0.72, 0.72, 1)
        if vmDef then
            local fmt = (layerIdx == 4 or layerIdx == 5) and "%.1f" or "%d"
            setTextAlignment(RenderText.ALIGN_LEFT)
            renderText(barX, labelY, textSz, string.format(fmt, vmDef.minVal))
            setTextAlignment(RenderText.ALIGN_RIGHT)
            renderText(barX + barW, labelY, textSz, string.format(fmt, vmDef.maxVal))
        else
            setTextAlignment(RenderText.ALIGN_LEFT)
            renderText(barX, labelY, textSz, tr("sf_pda_map_legend_poor", "Poor"))
            setTextAlignment(RenderText.ALIGN_RIGHT)
            renderText(barX + barW, labelY, textSz, tr("sf_pda_map_legend_good", "Good"))
        end
    end

    setTextColor(1, 1, 1, 1)
    setTextAlignment(RenderText.ALIGN_LEFT)
end

function SoilMapOverlay:drawThinBorder(x, y, width, height, r, g, b, a)
    local borderX, borderY = getNormalizedScreenValues(1, 1)
    drawFilledRect(x - borderX, y - borderY, width + borderX * 2, borderY, r, g, b, a)
    drawFilledRect(x - borderX, y + height, width + borderX * 2, borderY, r, g, b, a)
    drawFilledRect(x - borderX, y, borderX, height, r, g, b, a)
    drawFilledRect(x + width, y, borderX, height, r, g, b, a)
end

function SoilMapOverlay:drawHealthGradientBar(x, y, width, height)
    local steps = 34
    local stepWidth = width / steps
    for i = 0, steps - 1 do
        local r, g, b = healthGradient((i + 0.5) / steps)
        drawFilledRect(x + i * stepWidth, y, stepWidth + 0.00001, height, r, g, b, 0.94)
    end
end

function SoilMapOverlay:getMapRenderBounds(frame, ingameMap)
    local layout = nil
    if frame ~= nil and frame.ingameMapBase ~= nil and frame.ingameMapBase.fullScreenLayout ~= nil then
        layout = frame.ingameMapBase.fullScreenLayout
    elseif ingameMap ~= nil and ingameMap.fullScreenLayout ~= nil then
        layout = ingameMap.fullScreenLayout
    end

    if layout == nil or layout.getMapSize == nil or layout.getMapPosition == nil then
        return nil, nil, nil, nil
    end

    local mapX, mapY = layout:getMapPosition()
    local mapW, mapH = layout:getMapSize()
    return mapX, mapY, mapW, mapH
end

-- Returns poor, fair, good color tables based on colorblind setting.
function SoilMapOverlay:statusColors()
    if self.settings and self.settings.colorblindMode then
        return SoilMapOverlay.CB_POOR, SoilMapOverlay.CB_FAIR, SoilMapOverlay.CB_GOOD
    end
    return SoilMapOverlay.C_POOR, SoilMapOverlay.C_FAIR, SoilMapOverlay.C_GOOD
end

-- Neutral "unscouted" tone for the disease layer's reserved UNKNOWN state.
function SoilMapOverlay:unknownColor()
    if self.settings and self.settings.colorblindMode then
        return SoilMapOverlay.CB_UNKNOWN[1], SoilMapOverlay.CB_UNKNOWN[2], SoilMapOverlay.CB_UNKNOWN[3]
    end
    return SoilMapOverlay.C_UNKNOWN[1], SoilMapOverlay.C_UNKNOWN[2], SoilMapOverlay.C_UNKNOWN[3]
end

function SoilMapOverlay:organicTransitionColor()
    if self.settings and self.settings.colorblindMode then
        return SoilMapOverlay.CB_ORG_TRANS[1], SoilMapOverlay.CB_ORG_TRANS[2], SoilMapOverlay.CB_ORG_TRANS[3]
    end
    return SoilMapOverlay.C_ORG_TRANS[1], SoilMapOverlay.C_ORG_TRANS[2], SoilMapOverlay.C_ORG_TRANS[3]
end

function SoilMapOverlay:organicCertifiedColor()
    if self.settings and self.settings.colorblindMode then
        return SoilMapOverlay.CB_ORG_CERT[1], SoilMapOverlay.CB_ORG_CERT[2], SoilMapOverlay.CB_ORG_CERT[3]
    end
    return SoilMapOverlay.C_ORG_CERT[1], SoilMapOverlay.C_ORG_CERT[2], SoilMapOverlay.C_ORG_CERT[3]
end

--- Map organic semantic 0/1/2 (or interpolated DMV probe) to RGB. Conventional
--- returns near-black; callers that need "untinted" should treat val < 0.5 as skip.
function SoilMapOverlay:organicColorForValue(val)
    val = tonumber(val) or 0
    if val < 0.5 then
        return 0.20, 0.20, 0.20
    elseif val < 1.5 then
        return self:organicTransitionColor()
    end
    return self:organicCertifiedColor()
end

-- Convert a raw decoded value (from the density map layer) to a gradient colour.
---@param layerIdx integer
---@param val      number
function SoilMapOverlay:valueToLayerColor(layerIdx, val)
    -- Unscouted disease marker: a negative sentinel colours as the neutral unknown
    -- tone in either palette, never the pressure ramp.
    if layerIdx == 9 and (val or 0) < 0 then
        return self:unknownColor()
    end
    if layerIdx == 12 then
        return self:organicColorForValue(val)
    end
    if self.settings and self.settings.colorblindMode then
        local POOR, FAIR, GOOD = self:statusColors()
        local T = SoilConstants.STATUS_THRESHOLDS
        if layerIdx == 1 then
            if val < T.nitrogen.poor     then return POOR[1], POOR[2], POOR[3]
            elseif val < T.nitrogen.fair then return FAIR[1], FAIR[2], FAIR[3]
            else                              return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 2 then
            if val < T.phosphorus.poor     then return POOR[1], POOR[2], POOR[3]
            elseif val < T.phosphorus.fair then return FAIR[1], FAIR[2], FAIR[3]
            else                                return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 3 then
            if val < T.potassium.poor     then return POOR[1], POOR[2], POOR[3]
            elseif val < T.potassium.fair then return FAIR[1], FAIR[2], FAIR[3]
            else                               return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 4 then
            -- Match SoilHUD:pHColor (over-limed >7.0-7.5 is POOR, not FAIR).
            local pH = math.floor((val * 10) + 0.5) / 10
            if pH >= 6.5 and pH <= 7.0 then return GOOD[1], GOOD[2], GOOD[3]
            elseif pH > 7.0 and pH <= 7.5 then return POOR[1], POOR[2], POOR[3]
            elseif pH >= 5.5           then return FAIR[1], FAIR[2], FAIR[3]
            else                            return POOR[1], POOR[2], POOR[3] end
        elseif layerIdx == 5 then
            if val >= 4.0     then return GOOD[1], GOOD[2], GOOD[3]
            elseif val >= 2.5 then return FAIR[1], FAIR[2], FAIR[3]
            else                   return POOR[1], POOR[2], POOR[3] end
        elseif layerIdx == 6 then                      -- urgency: high = bad
            if val > 66     then return POOR[1], POOR[2], POOR[3]
            elseif val > 33 then return FAIR[1], FAIR[2], FAIR[3]
            else                 return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx >= 7 and layerIdx <= 9 then    -- pressures: high = bad
            if val > 50     then return POOR[1], POOR[2], POOR[3]
            elseif val > 20 then return FAIR[1], FAIR[2], FAIR[3]
            else                 return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 10 then                     -- compaction: high = bad
            if val > 60     then return POOR[1], POOR[2], POOR[3]
            elseif val > 20 then return FAIR[1], FAIR[2], FAIR[3]
            else                 return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 11 then                     -- yield: high = good
            if val < 55     then return POOR[1], POOR[2], POOR[3]
            elseif val < 80 then return FAIR[1], FAIR[2], FAIR[3]
            else                 return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 12 then
            return self:organicColorForValue(val)
        end
        return GOOD[1], GOOD[2], GOOD[3]
    end
    -- [SF-50] pH takes the 4-stop gradient; every other layer keeps the
    -- 3-stop health ramp. Same t from layerValueToT either way, so the
    -- over-limed>7.0 -> t=0 rule is shared.
    if layerIdx == 4 then
        return pHGradient(layerValueToT(layerIdx, val))
    end
    return healthGradient(layerValueToT(layerIdx, val))
end

-- ── Layer color logic ─────────────────────────────────────

function SoilMapOverlay:getLayerColor(layerIdx, info, farmlandId)
    -- Colorblind mode: keep 3-step discrete palette
    if self.settings and self.settings.colorblindMode then
        local POOR, FAIR, GOOD = self:statusColors()
        local T = SoilConstants.STATUS_THRESHOLDS
        if layerIdx == 1 then
            local v = info.nitrogen and info.nitrogen.value or 0
            if v < T.nitrogen.poor     then return POOR[1], POOR[2], POOR[3]
            elseif v < T.nitrogen.fair then return FAIR[1], FAIR[2], FAIR[3]
            else                            return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 2 then
            local v = info.phosphorus and info.phosphorus.value or 0
            if v < T.phosphorus.poor     then return POOR[1], POOR[2], POOR[3]
            elseif v < T.phosphorus.fair then return FAIR[1], FAIR[2], FAIR[3]
            else                              return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 3 then
            local v = info.potassium and info.potassium.value or 0
            if v < T.potassium.poor     then return POOR[1], POOR[2], POOR[3]
            elseif v < T.potassium.fair then return FAIR[1], FAIR[2], FAIR[3]
            else                             return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 4 then
            -- Match SoilHUD:pHColor (over-limed >7.0-7.5 is POOR, not FAIR).
            local pH = info.pH and (math.floor((info.pH * 10) + 0.5) / 10) or nil
            if pH == nil then                  return 0.5, 0.5, 0.5
            elseif pH >= 6.5 and pH <= 7.0 then    return GOOD[1], GOOD[2], GOOD[3]
            elseif pH > 7.0 and pH <= 7.5 then return POOR[1], POOR[2], POOR[3]
            elseif pH >= 5.5           then    return FAIR[1], FAIR[2], FAIR[3]
            else                               return POOR[1], POOR[2], POOR[3] end
        elseif layerIdx == 5 then
            local om = info.organicMatter or 0
            if om >= 4.0     then return GOOD[1], GOOD[2], GOOD[3]
            elseif om >= 2.5 then return FAIR[1], FAIR[2], FAIR[3]
            else                  return POOR[1], POOR[2], POOR[3] end
        elseif layerIdx == 6 then
            local u = self.soilSystem:getFieldUrgency(farmlandId)
            if u > 66     then return POOR[1], POOR[2], POOR[3]
            elseif u > 33 then return FAIR[1], FAIR[2], FAIR[3]
            else               return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 7 then
            local v = info.weedPressure or 0
            if v > 50 then return POOR[1], POOR[2], POOR[3]
            elseif v > 20 then return FAIR[1], FAIR[2], FAIR[3]
            else return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 8 then
            local v = info.pestPressure or 0
            if v > 50 then return POOR[1], POOR[2], POOR[3]
            elseif v > 20 then return FAIR[1], FAIR[2], FAIR[3]
            else return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 9 then
            if info.shownDiseasePressure == nil then return self:unknownColor() end
            local v = info.shownDiseasePressure or 0
            if v > 50 then return POOR[1], POOR[2], POOR[3]
            elseif v > 20 then return FAIR[1], FAIR[2], FAIR[3]
            else return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 10 then
            local v = info.compaction or 0
            if v > 60 then return POOR[1], POOR[2], POOR[3]
            elseif v > 20 then return FAIR[1], FAIR[2], FAIR[3]
            else return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 11 then
            local v = info.yieldEfficiency or 0
            if v < 55 then return POOR[1], POOR[2], POOR[3]
            elseif v < 80 then return FAIR[1], FAIR[2], FAIR[3]
            else return GOOD[1], GOOD[2], GOOD[3] end
        elseif layerIdx == 12 then
            local org = self:_organicStateForField(farmlandId)
            if org == nil or org.state == nil
                or org.state == (SoilConstants.ORGANIC and SoilConstants.ORGANIC.STATE_CONVENTIONAL) then
                return 0.35, 0.35, 0.35
            elseif org.state == SoilConstants.ORGANIC.STATE_TRANSITION then
                return self:organicTransitionColor()
            else
                return self:organicCertifiedColor()
            end
        end
        return GOOD[1], GOOD[2], GOOD[3]
    end

    -- Gradient mode: map field-level value to continuous color
    local val
    if     layerIdx == 1 then val = info.nitrogen     and info.nitrogen.value     or 0
    elseif layerIdx == 2 then val = info.phosphorus   and info.phosphorus.value   or 0
    elseif layerIdx == 3 then val = info.potassium    and info.potassium.value    or 0
    elseif layerIdx == 4 then val = info.pH
    elseif layerIdx == 5 then val = info.organicMatter or 0
    elseif layerIdx == 6 then val = self.soilSystem:getFieldUrgency(farmlandId)
    elseif layerIdx == 7 then val = info.weedPressure  or 0
    elseif layerIdx == 8 then val = info.pestPressure  or 0
    elseif layerIdx == 9 then val = info.shownDiseasePressure or 0
    elseif layerIdx == 10 then val = info.compaction   or 0
    elseif layerIdx == 11 then val = info.yieldEfficiency or 0
    elseif layerIdx == 12 then
        local org = self:_organicStateForField(farmlandId)
        if org == nil or org.state == nil
            or org.state == (SoilConstants.ORGANIC and SoilConstants.ORGANIC.STATE_CONVENTIONAL) then
            return 0.35, 0.35, 0.35
        elseif org.state == SoilConstants.ORGANIC.STATE_TRANSITION then
            return self:organicTransitionColor()
        else
            return self:organicCertifiedColor()
        end
    else   val = 100 end

    -- [SF-79] unknown pH paints the neutral unknown tone, never a substituted 7.0.
    if layerIdx == 4 and val == nil then
        return self:unknownColor()
    end

    -- Unscouted disease shows the neutral unknown tone, never the pressure ramp.
    if layerIdx == 9 and info.shownDiseasePressure == nil then
        return self:unknownColor()
    end
    -- [SF-50] pH takes the 4-stop gradient; every other layer keeps the
    -- 3-stop health ramp. Same t from layerValueToT either way, so the
    -- over-limed>7.0 -> t=0 rule is shared.
    if layerIdx == 4 then
        return pHGradient(layerValueToT(layerIdx, val))
    end
    return healthGradient(layerValueToT(layerIdx, val))
end

function SoilMapOverlay:_organicStateForField(fieldId)
    local mgr = g_SoilFertilityManager or (g_currentMission and g_currentMission.soilFertilityManager)
    local org = mgr and mgr.organic
    if org == nil or org.getFieldOrganicState == nil or fieldId == nil then return nil end
    local ok, st = pcall(function() return org:getFieldOrganicState(fieldId) end)
    if ok then return st end
    return nil
end

-- ── Minimap Overlay ───────────────────────────────────────
-- Builds one {x, z, r, g, b} centroid entry per field using field.posX/posZ.
-- Called on a 4.5-second throttle (same cadence as the PDA sample points).
-- requestRefresh() resets nextMinimapUpdateTime so a layer change takes effect
-- immediately instead of waiting for the next tick.

function SoilMapOverlay:updateMinimapCentroids(force)
    local now = (g_currentMission and g_currentMission.time) or g_time or 0
    if not force and now < self.nextMinimapUpdateTime then return end
    self.nextMinimapUpdateTime = now + SoilMapOverlay.SAMPLE_UPDATE_INTERVAL_MS

    self.minimapCentroids = {}

    local layerIdx = self.settings.activeMapLayer or 0
    if layerIdx <= 0 then return end

    if not g_currentMission or not g_fieldManager then return end
    local fields = g_fieldManager.fields
    if not fields then return end

    local activeFieldIds = self.soilSystem and self.soilSystem.activeFieldIds or {}
    local zone = SoilConstants.ZONE
    local mmStep = zone.CELL_SIZE  -- match zone data resolution exactly

    local seenFarmland = {}  -- fill points are gathered per farmland, so visit each once
    for _, fsField in ipairs(fields) do
        if fsField and fsField.farmland then
            local farmlandId = fsField.farmland.id
            if farmlandId and farmlandId > 0 and activeFieldIds[farmlandId]
               and not seenFarmland[farmlandId] then
                seenFarmland[farmlandId] = true
                local info = self.soilSystem:getFieldInfo(farmlandId)
                if info then
                    -- Field-average color: fallback for polygon points with no zone data
                    local avgR, avgG, avgB = self:getLayerColor(layerIdx, info, farmlandId)

                    -- Per-cell zone data (nil when field has never been worked)
                    local fieldEntry = self.soilSystem.fieldData and self.soilSystem.fieldData[farmlandId]
                    local zoneData   = fieldEntry and fieldEntry.zoneData

                    -- Single pass: for each polygon fill point look up its zone cell.
                    -- If zone data exists there, show the cell's individual value so
                    -- sprayed vs unsprayed areas paint different colors. Otherwise fall
                    -- back to the field average. Eliminates the old two-pass approach
                    -- (polygon fill + separate zone overlay) which suffered from a 10m
                    -- vs 12m grid mismatch and 3px vs 4px dot-size bleed-through.
                    local fillPoints = self:getFarmlandFillPoints(farmlandId, mmStep)
                    if #fillPoints > 0 then
                        for _, pt in ipairs(fillPoints) do
                            local pr, pg, pb = avgR, avgG, avgB
                            if zoneData then
                                local cx   = math.floor(pt.x / zone.CELL_SIZE)
                                local cz   = math.floor(pt.z / zone.CELL_SIZE)
                                local cell = zoneData[tostring(cx * 10000 + cz)]
                                if cell then
                                    local val = getCellLayerValue(cell, layerIdx, fieldEntry)
                                    if val then
                                        pr, pg, pb = self:valueToLayerColor(layerIdx, val)
                                    end
                                end
                            end
                            table.insert(self.minimapCentroids, {x = pt.x, z = pt.z, r = pr, g = pg, b = pb})
                        end
                    else
                        local x = fsField.posX or 0
                        local z = fsField.posZ or 0
                        table.insert(self.minimapCentroids, {x = x, z = z, r = avgR, g = avgG, b = avgB})
                    end
                end
            end
        end
    end
end

-- Renders the active soil layer as coloured centroid dots on the HUD minimap.
-- Guards: skips when PDA is open (fullscreen), minimap is hidden (state ≤ 1), the HUD is hidden,
-- no layer is selected, or running on a dedicated server (no HUD).
-- Uses ingameMap.layout:getMapObjectPosition() for world→screen projection;
-- the layout handles clipping automatically (circle clips to circle, etc.).

function SoilMapOverlay:onDrawMinimap(ingameMap)
    if ingameMap == nil then return end
    if ingameMap.isFullscreen then return end
    if ingameMap.state == nil or ingameMap.state <= 1 then return end
    -- Suppress minimap dots when any full-screen GUI is open (pause menu, dialogs, etc.)
    if g_gui ~= nil and g_gui:getIsGuiVisible() then return end
    -- The engine draws the minimap only with the base HUD (HUD:drawBaseHUD, called while
    -- hud:getIsVisible() is true), so with the HUD hidden there is no minimap to draw on.
    local hud = g_currentMission ~= nil and g_currentMission.hud or nil
    if hud ~= nil and type(hud.getIsVisible) == "function" and not hud:getIsVisible() then return end

    local layerIdx = self.settings.activeMapLayer or 0
    if layerIdx <= 0 then return end

    if g_client == nil then return end  -- server-only mode has no HUD

    -- When the GRLE heatmap overlay (SoilMinimapLayer) is active and rendering
    -- per-pixel NPK data, skip centroid dots - the overlay already paints the minimap.
    local sml = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
    if sml and sml._initialized and sml._usingDensityLayers then
        return
    end

    self:updateMinimapCentroids()
    if #self.minimapCentroids == 0 then return end

    local layout = ingameMap.layout
    if layout == nil or layout.getMapObjectPosition == nil then return end

    local alpha = SoilMapOverlay.ALPHA * 0.80
    local wSizeX = ingameMap.worldSizeX or 2048
    local wSizeZ = ingameMap.worldSizeZ or 2048
    local offX   = ingameMap.worldCenterOffsetX or (wSizeX * 0.5)
    local offZ   = ingameMap.worldCenterOffsetZ or (wSizeZ * 0.5)
    local scale  = ingameMap.mapExtensionScaleFactor or 0.5
    local extX   = ingameMap.mapExtensionOffsetX or 0.25
    local extZ   = ingameMap.mapExtensionOffsetZ or 0.25

    for _, centroid in ipairs(self.minimapCentroids) do
        local objectX = (centroid.x + offX) / wSizeX * scale + extX
        local objectZ = (centroid.z + offZ) / wSizeZ * scale + extZ
        local ok, screenX, screenY, _, visible = pcall(layout.getMapObjectPosition, layout, objectX, objectZ, 0, 0, 0, false)
        if ok and visible and screenX and screenY then
            local dotSz  = getNormalizedScreenValues(SoilMapOverlay.MINIMAP_DOT_SIZE * SoilMapOverlay.minimapZoomSmoothed, SoilMapOverlay.MINIMAP_DOT_SIZE * SoilMapOverlay.minimapZoomSmoothed)
            local halfDot = dotSz * 0.5
            drawFilledRect(screenX - halfDot, screenY - halfDot, dotSz, dotSz,
                           centroid.r, centroid.g, centroid.b, alpha)
        end
    end

    -- Phase 2: Live Graphical Report next to minimap
end

-- (drawMiniReport removed - per-cell data shown via PDA map overlay tiles)

-- ── Minimap Zoom ──────────────────────────────────────────

-- Hooks IngameMapLayoutCircle and IngameMapLayoutSquare at the class level.
-- Called once from initialize(). Guards against double-hooking on level reload.
function SoilMapOverlay:installMinimapZoomHooks()
    local function hookLayout(layoutClass, name)
        if not layoutClass or layoutClass._sfZoomHooked then return end

        local origSet = layoutClass.setWorldSize
        layoutClass.setWorldSize = function(layout, ...)
            if origSet then origSet(layout, ...) end
            layout._sfOrigWorldSizeFactor = layout.worldSizeFactor
        end

        local origUpdate = layoutClass.updateScreenValues
        layoutClass.updateScreenValues = function(layout, ...)
            if layout._sfOrigWorldSizeFactor ~= nil then
                layout.worldSizeFactor = layout._sfOrigWorldSizeFactor * SoilMapOverlay.minimapZoomSmoothed
            end
            if origUpdate then origUpdate(layout, ...) end
        end

        layoutClass._sfZoomHooked = true
        SoilLogger.info("SoilMapOverlay: minimap zoom hooks installed (%s)", name)
    end

    hookLayout(IngameMapLayoutCircle, "Circle")
    hookLayout(IngameMapLayoutSquare, "Square")
    hookLayout(IngameMapLayoutSquareLarge, "SquareLarge")
end

-- Cycles through minimapZoomLevels: 1x → 2x → 4x → 1x → …
function SoilMapOverlay:cycleMinimapZoom()
    local levels = SoilMapOverlay.minimapZoomLevels
    for i, level in ipairs(levels) do
        if level == SoilMapOverlay.minimapZoomFactor then
            SoilMapOverlay.minimapZoomFactor = levels[i % #levels + 1]
            return
        end
    end
    SoilMapOverlay.minimapZoomFactor = levels[1]
end

-- Smoothly interpolates minimapZoomSmoothed toward minimapZoomFactor and
-- calls layout:updateScreenValues() when a change is in progress.
function SoilMapOverlay:updateMinimapZoom(dt)
    local target  = SoilMapOverlay.minimapZoomFactor
    local current = SoilMapOverlay.minimapZoomSmoothed
    if current == target then return end

    local speed = 0.005 * math.abs(target - current)
    if current < target then
        SoilMapOverlay.minimapZoomSmoothed = math.min(current + speed * dt, target)
    else
        SoilMapOverlay.minimapZoomSmoothed = math.max(current - speed * dt, target)
    end

    local hud = g_currentMission and g_currentMission.hud
    local ingameMap = hud and hud.ingameMap
    if ingameMap and ingameMap.layout and ingameMap.layout.updateScreenValues then
        ingameMap.layout:updateScreenValues()
    end
end

SoilLogger.info("SoilMapOverlay loaded")