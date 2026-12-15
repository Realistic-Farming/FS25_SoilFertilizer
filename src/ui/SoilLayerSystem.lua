-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Soil Layer System
-- =========================================================
-- Bridges the Lua-side fieldData tables to actual FS25
-- terrain density map layers (GRLE files).
--
-- ARCHITECTURE:
--   fieldData[id].nitrogen  ←→  infoLayer_soilN   (8-bit, channels 0-7)
--   fieldData[id].phosphorus ←→ infoLayer_soilP   (8-bit, channels 0-7)
--   fieldData[id].potassium  ←→ infoLayer_soilK   (8-bit, channels 0-7)
--   fieldData[id].pH         ←→ infoLayer_soilPH  (8-bit, channels 0-7, range 5.0-7.5 mapped to 0-255)
--   fieldData[id].organicMatter ←→ infoLayer_soilOM (8-bit, channels 0-7, range 0-10 mapped to 0-255)
--
-- WHY THIS IS NEEDED:
--   Without density map layers the mod stores one value per farmland ID.
--   That means every pixel of "Field 3" shares one N value - no per-pixel
--   variation, no real heatmap, no integration with FSDensityMapUtil or the
--   native MapOverlayGenerator. This file provides:
--     1.  Layer registration (getInfoLayerFromTerrain per nutrient).
--     2.  DensityMapModifier wrappers so other code can read/write pixels.
--     3.  Two-way sync: fieldData ↔ density map (per-farmland polygon average
--         on read; per-pixel write on fertilizer/harvest events).
--     4.  Graceful fallback - if a layer cannot be found on the terrain (map
--         doesn't ship the GRLE) the system falls back silently to the
--         fieldData-only path that was already working.
-- =========================================================
-- Author: TisonK
-- =========================================================

---@class SoilLayerSystem
SoilLayerSystem = SoilLayerSystem or {}
local SoilLayerSystem_mt = Class(SoilLayerSystem)

-- ─────────────────────────────────────────────────────────
-- Layer definitions: name, value range for encode/decode
-- ─────────────────────────────────────────────────────────
-- Each entry maps to one GRLE file declared in the map XML.
-- encode/decode convert between the 0-255 storage value and
-- the semantic float value used by the rest of the mod.
-- ─────────────────────────────────────────────────────────
local LAYER_DEFS = {
    -- ── Nutrients ────────────────────────────────────────────
    -- perPixel=true: written per-pixel by spray events (updatePixelForField).
    -- writeFieldToLayers skips these to preserve per-pixel precision.
    {
        name        = "soilN",          -- i3d short name; engine saves as infoLayer_soilN.grle
        field       = "nitrogen",       -- key in fieldData
        minVal      = 0,
        maxVal      = 100,
        numBits     = 8,                -- 256 steps over 0-100 → ~0.39 units per step
        numChannels = 8,
        perPixel    = true,
    },
    {
        name        = "soilP",
        field       = "phosphorus",
        minVal      = 0,
        maxVal      = 100,
        numBits     = 8,
        numChannels = 8,
        perPixel    = true,
    },
    {
        name        = "soilK",
        field       = "potassium",
        minVal      = 0,
        maxVal      = 100,
        numBits     = 8,
        numChannels = 8,
        perPixel    = true,
    },
    {
        name        = "soilPH",
        field       = "pH",
        minVal      = 5.0,
        maxVal      = 7.5,
        numBits     = 8,
        numChannels = 8,
        perPixel    = true,
    },
    {
        name        = "soilOM",
        field       = "organicMatter",
        minVal      = 0,
        maxVal      = 10,
        numBits     = 8,
        numChannels = 8,
        perPixel    = true,
    },
    -- ── Biotic / physical pressure ───────────────────────────
    -- pest/disease: perPixel=false - field-level pressures, daily update paints
    -- the field AABB uniformly. compaction: perPixel=true - written per-cell by
    -- heavy-vehicle passes, so the daily write must skip it (see its entry below).
    {
        name        = "soilPest",
        field       = "pestPressure",
        minVal      = 0,
        maxVal      = 100,
        numBits     = 8,
        numChannels = 8,
    },
    {
        name        = "soilDisease",
        field       = "diseasePressure",
        minVal      = 0,
        maxVal      = 100,
        numBits     = 8,
        numChannels = 8,
    },
    {
        name        = "soilCompaction",
        field       = "compaction",
        minVal      = 0,
        maxVal      = 100,
        numBits     = 8,
        numChannels = 8,
        -- perPixel: compaction is written per-pixel by onCompaction/onSubsoil
        -- (updatePixelForField). Mark it so the daily skipPerPixel write does NOT
        -- repaint the whole field with the near-zero field average, which would
        -- erase the per-cell compaction the vehicle just created (invisible layer).
        perPixel    = true,
    },
    -- ── Derived yield ────────────────────────────────────────
    -- Field-uniform yield potential (0-100%). perPixel=false so the daily write
    -- paints the whole field AABB with the single field-average value computed by
    -- SoilFertilitySystem:updateYieldEfficiency (via _yieldModifierFromNutrients).
    -- This keeps the yield layer in lockstep with the Soil Monitor and the grain
    -- the combine actually delivers (field-average, not per-cell).
    {
        name        = "soilYield",
        field       = "yieldEfficiency",
        minVal      = 0,
        maxVal      = 100,
        numBits     = 8,
        numChannels = 8,
    },
    -- Note: weed is NOT in LAYER_DEFS - it is read from the game's
    -- native WeedSystem foliage density map (see weed* fields below).
}

local MAX_ENCODED = 255  -- (2^8) - 1

-- ─────────────────────────────────────────────────────────
-- Construction
-- ─────────────────────────────────────────────────────────

function SoilLayerSystem.new()
    local self = setmetatable({}, SoilLayerSystem_mt)
    -- layerHandles[layerDef.name] = { handle, modifier, def }
    self.layerHandles    = {}
    self.initialized     = false
    self.available       = false   -- true when ≥1 layer successfully registered
    -- Weed layer (game-native foliage density map - read-only)
    self.hasWeedLayer    = false
    self.weedMapId       = nil     -- raw density map id from weedSystem:getDensityMapData()
    self.weedFirstCh     = nil
    self.weedNumCh       = nil
    return self
end

-- ─────────────────────────────────────────────────────────
-- Encode / Decode helpers
-- ─────────────────────────────────────────────────────────

---@param value number  Semantic value (e.g. 65 for nitrogen %)
---@param def   table   Layer definition entry
---@return number       Integer 0-255 for storage
local function encode(value, def)
    local clamped = math.max(def.minVal, math.min(def.maxVal, value or def.minVal))
    local fraction = (clamped - def.minVal) / (def.maxVal - def.minVal)
    return math.floor(fraction * MAX_ENCODED + 0.5)
end

---@param raw  number  Integer 0-255 read from GRLE
---@param def  table   Layer definition entry
---@return number      Semantic float value
local function decode(raw, def)
    local fraction = (raw or 0) / MAX_ENCODED
    return def.minVal + fraction * (def.maxVal - def.minVal)
end

-- ─────────────────────────────────────────────────────────
-- Initialization - call after g_terrainNode is valid
-- (inside SoilFertilitySystem:initialize or later)
-- ─────────────────────────────────────────────────────────

function SoilLayerSystem:initialize()
    if self.initialized then return end

    if not g_terrainNode or g_terrainNode == 0 then
        SoilLogger.warning("SoilLayerSystem: g_terrainNode not available - layer integration disabled")
        self.initialized = true
        return
    end

    local registered = 0
    local missing    = 0

    for _, def in ipairs(LAYER_DEFS) do
        local handle = getInfoLayerFromTerrain(g_terrainNode, def.name)
        if handle ~= nil and handle ~= 0 then
            -- Build a DensityMapModifier spanning all bits of this layer
            local modifier = DensityMapModifier.new(handle, 0, def.numBits, g_terrainNode)
            -- Cache a reusable DensityMapFilter so per-pixel reads don't allocate
            -- a new filter object per call (avoids GC pressure on 40k-point samples).
            local filter = DensityMapFilter.new(modifier)
            self.layerHandles[def.name] = {
                handle   = handle,
                modifier = modifier,
                filter   = filter,
                def      = def,
            }
            registered = registered + 1
            SoilLogger.info("[OK] Soil layer registered: %s (handle=%s)", def.name, tostring(handle))
        else
            missing = missing + 1
            SoilLogger.debug(
                "Soil layer not found on terrain: %s (per-pixel map unavailable, using fieldData)",
                def.name
            )
        end
    end

    self.available    = registered > 0
    self.initialized  = true

    if self.available then
        SoilLogger.info(
            "SoilLayerSystem: %d/%d layers registered (%d missing - falling back to fieldData for those)",
            registered, #LAYER_DEFS, missing
        )
    else
        SoilLogger.info("SoilLayerSystem: No terrain layers - using fieldData storage (normal for most maps)")
    end

    -- ── Weed layer (game-native, read-only) ───────────────────────────────────
    -- FS25 tracks weed presence via WeedSystem which owns a foliage density map.
    -- Exposed via getWeedMapData() for minimap/PDA overlay rendering; per-field
    -- weed pressure itself comes from FieldState.weedFactor in the daily update.
    local weedSystem = g_currentMission and g_currentMission.weedSystem
    if weedSystem ~= nil then
        local ok, mapId, firstCh, numCh = pcall(function()
            return weedSystem:getDensityMapData()
        end)
        if ok and mapId and mapId ~= 0 then
            self.hasWeedLayer = true
            self.weedMapId    = mapId
            self.weedFirstCh  = firstCh or 0
            self.weedNumCh    = numCh   or 4
            SoilLogger.info("[OK] Weed density map found (mapId=%s, ch=%d+%d)",
                tostring(mapId), self.weedFirstCh, self.weedNumCh)
        else
            SoilLogger.debug("SoilLayerSystem: WeedSystem present but getDensityMapData failed - weed pressure uses simulation")
        end
    else
        SoilLogger.debug("SoilLayerSystem: No WeedSystem - weed pressure uses simulation fallback")
    end
end

-- ─────────────────────────────────────────────────────────
-- Expose weed map data for minimap/PDA overlay rendering.
-- Returns (mapId, firstChannel, numChannels) or nil.
-- ─────────────────────────────────────────────────────────

function SoilLayerSystem:getWeedMapData()
    if not self.hasWeedLayer then return nil end
    return self.weedMapId, self.weedFirstCh, self.weedNumCh
end

-- ─────────────────────────────────────────────────────────
-- Write a single nutrient value at a world position
-- Called from applyFertilizer / onHarvest every frame
-- while the vehicle is moving across the field.
-- ─────────────────────────────────────────────────────────

---@param layerName string   e.g. "infoLayer_soilN"
---@param worldX    number   World X coordinate
---@param worldZ    number   World Z coordinate
---@param value     number   Semantic value to write (clamped by layer def)
---@param radius    number   Brush radius in metres (default 1.0)
function SoilLayerSystem:writeValueAtWorld(layerName, worldX, worldZ, value, radius)
    if not self.available then return end

    local entry = self.layerHandles[layerName]
    if not entry then return end

    local encoded = encode(value, entry.def)
    local r = radius or 1.0

    -- Modifier: set a circular area to the encoded integer
    local modifier  = entry.modifier
    local filter    = DensityMapFilter.new(modifier)
    -- No filter - write unconditionally to all pixels in radius
    modifier:setParallelogramWorldCoords(worldX - r, worldZ - r, worldX + r, worldZ - r, worldX - r, worldZ + r, DensityCoordType.POINT_POINT_POINT)
    modifier:executeSet(encoded, filter, nil)
end

-- ─────────────────────────────────────────────────────────
-- Read the decoded semantic value at a single world position.
-- Uses a cached DensityMapFilter (set during initialize) to avoid
-- per-call allocation when sampling 40k+ overlay points.
-- Returns nil if the layer is unavailable or the read fails.
-- ─────────────────────────────────────────────────────────

---@param layerName string  e.g. "infoLayer_soilN"
---@param worldX    number
---@param worldZ    number
---@return number|nil  Semantic float value, or nil on failure
function SoilLayerSystem:readValueAtWorld(layerName, worldX, worldZ)
    if not self.available then return nil end
    local entry = self.layerHandles[layerName]
    if not entry then return nil end

    local modifier = entry.modifier
    local filter   = entry.filter  -- reuse cached filter
    modifier:setParallelogramWorldCoords(
        worldX, worldZ,
        worldX + 0.1, worldZ,
        worldX, worldZ + 0.1,
        DensityCoordType.POINT_POINT_POINT
    )
    local val, _, _ = modifier:executeGet(filter, nil)
    if val == nil then return nil end
    return decode(val, entry.def)
end

-- ─────────────────────────────────────────────────────────
-- Derive the AABB (cx, cz, hw, hh) for a FS25 Field object.
-- FS25 Field objects have polygonPoints (scene node IDs) and
-- posX/posZ (centroid).  Farmland objects have NO geometry.
-- Returns cx, cz, hw, hh or nil on failure.
-- ─────────────────────────────────────────────────────────
local function getFieldAABB(fsField)
    if not fsField then return nil end

    -- Primary: derive AABB from polygon node world positions
    local polyNodes = fsField.polygonPoints
    if polyNodes and #polyNodes >= 3 then
        local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
        for i = 1, #polyNodes do
            local nodeId = polyNodes[i]
            if nodeId and nodeId ~= 0 then
                local ok, wx, _, wz = pcall(getWorldTranslation, nodeId)
                if ok and wx then
                    if wx < minX then minX = wx end
                    if wx > maxX then maxX = wx end
                    if wz < minZ then minZ = wz end
                    if wz > maxZ then maxZ = wz end
                end
            end
        end
        if minX ~= math.huge then
            return (minX + maxX) / 2, (minZ + maxZ) / 2,
                   (maxX - minX) / 2, (maxZ - minZ) / 2
        end
    end

    -- Fallback: use centroid + area-based half-extents
    local cx = fsField.posX
    local cz = fsField.posZ
    if cx and cz then
        local area   = fsField.areaHa or (fsField.farmland and fsField.farmland.areaInHa) or 1.0
        local halfSide = math.sqrt(area * 10000) / 2
        return cx, cz, halfSide, halfSide
    end

    return nil
end

-- ─────────────────────────────────────────────────────────
-- Look up the FS25 Field object for a given farmland ID.
-- Returns nil when g_fieldManager is unavailable.
-- ─────────────────────────────────────────────────────────
local function getFieldByFarmlandId(farmlandId)
    if not g_fieldManager or not g_fieldManager.fields then return nil end
    for _, f in ipairs(g_fieldManager.fields) do
        if f and f.farmland and f.farmland.id == farmlandId then
            return f
        end
    end
    return nil
end

-- ─────────────────────────────────────────────────────────
-- Read back the AVERAGE encoded value across a field polygon
-- and return the decoded semantic float.
-- Samples a grid of world points across the field AABB.
-- Used during scanFields to initialise fieldData from an
-- existing GRLE (e.g. a fresh savegame or a pre-seeded map).
-- fsField must be a FS25 Field object (has polygonPoints).
-- ─────────────────────────────────────────────────────────

---@param layerName string
---@param fsField   table    FS25 Field object (field.farmland.id is the key)
---@return number|nil  Semantic average, or nil if layer missing / no valid reads
function SoilLayerSystem:readAverageForFarmland(layerName, fsField, canSample)
    if not self.available then return nil end

    local entry = self.layerHandles[layerName]
    if not entry or canSample ~= nil and not canSample() then return nil end

    local cx, cz, hw, hh = getFieldAABB(fsField)
    if not cx or canSample ~= nil and not canSample() then return nil end

    -- Sample a 5×5 grid across the AABB
    local STEPS = 5
    local sum   = 0
    local count = 0
    local modifier = entry.modifier
    local filter   = DensityMapFilter.new(modifier)

    for xi = 0, STEPS - 1 do
        for zi = 0, STEPS - 1 do
            local wx = (cx - hw) + (xi / (STEPS - 1)) * (hw * 2)
            local wz = (cz - hh) + (zi / (STEPS - 1)) * (hh * 2)

            if canSample ~= nil and not canSample() then return nil end
            modifier:setParallelogramWorldCoords(wx, wz, wx + 0.1, wz, wx, wz + 0.1, DensityCoordType.POINT_POINT_POINT)
            if canSample ~= nil and not canSample() then return nil end
            local val, pixels, total = modifier:executeGet(filter, nil)
            if canSample ~= nil then
                if type(pixels) ~= "number" or pixels <= 0 or pixels >= math.huge
                    or pixels ~= math.floor(pixels) or total ~= pixels
                    or type(val) ~= "number" or not (val >= 0 and val <= MAX_ENCODED * pixels)
                    or val ~= math.floor(val) then return nil end
                val = val / pixels
            end
            if val ~= nil then
                sum   = sum + val
                count = count + 1
            end
        end
    end

    if count == 0 or canSample ~= nil and not canSample() then return nil end
    return decode(math.floor(sum / count + 0.5), entry.def), sum == 0
end

-- ─────────────────────────────────────────────────────────
-- Write ALL nutrients for a field to their layers.
-- Call this after loading XML save data (fieldData already
-- has the values - push them to the density maps so the
-- visual heatmap matches what's stored).
-- ─────────────────────────────────────────────────────────

---@param fieldId   number
---@param fieldData table   The fieldData[fieldId] table
---@param fsFieldOrFarmland table  FS25 Field object preferred; farmland ID used to look up Field if needed
function SoilLayerSystem:writeFieldToLayers(fieldId, fieldData, fsFieldOrFarmland, skipPerPixel, canWrite)
    local guarded = canWrite ~= nil
    if not self.available or not fieldData then return false end

    -- Resolve to a Field object (which has polygonPoints for polygon painting).
    local fsField = fsFieldOrFarmland
    if fsField and not fsField.polygonPoints and not fsField.posX then
        fsField = getFieldByFarmlandId(fieldId)
    end

    -- Gather polygon points from the Field object.
    -- Prefer field:getPolygonPoints() method; fall back to the .polygonPoints table.
    local polyNodes
    if fsField then
        if type(fsField.getPolygonPoints) == "function" then
            local ok, pts = pcall(function() return fsField:getPolygonPoints() end)
            if guarded and not ok then return false end
            if ok then polyNodes = pts end
        end
        if polyNodes == nil or not guarded and not polyNodes then polyNodes = fsField.polygonPoints end
    end

    local vertices
    if guarded and polyNodes ~= nil then
        if type(polyNodes) ~= "table" then return false end
        local count = 0
        for index in next, polyNodes do
            if type(index) ~= "number" or index < 1 or index ~= math.floor(index) then return false end
            count = count + 1
        end
        if count < 3 then return false end
        vertices = {}
        for index = 1, count do
            local nodeId = rawget(polyNodes, index)
            if nodeId == nil or nodeId == 0 or not canWrite() then return false end
            local ok, wx, _, wz = pcall(getWorldTranslation, nodeId)
            if not ok or type(wx) ~= "number" or not (math.abs(wx) < math.huge)
                or type(wz) ~= "number" or not (math.abs(wz) < math.huge) then return false end
            vertices[index] = { x = wx, z = wz }
        end
        -- A nonzero signed area needs at least three distinct points.
        -- Translate around the first vertex before multiplying coordinates.
        local origin, twiceArea = vertices[1], 0
        for index = 2, count - 1 do
            local a, b = vertices[index], vertices[index + 1]
            twiceArea = twiceArea + (a.x - origin.x) * (b.z - origin.z) - (a.z - origin.z) * (b.x - origin.x)
        end
        if not (math.abs(twiceArea) > 0 and math.abs(twiceArea) < math.huge) then return false end
    end

    -- A missing perimeter can use the map's field centroid and extent.
    -- A supplied but invalid perimeter does not grant a larger rectangle.
    local usePolygon = vertices ~= nil or polyNodes and #polyNodes >= 3

    -- AABB fallback for fields whose polygon data is unavailable.
    local cx, cz, hw, hh
    if not usePolygon then
        cx, cz, hw, hh = getFieldAABB(fsField)
        if not cx then
            SoilLogger.debug("SoilLayerSystem: writeFieldToLayers skipped field %d (no geometry)", fieldId)
            return false
        end
        if guarded and (not (math.abs(cx) < math.huge and math.abs(cz) < math.huge)
            or not (hw > 0 and hw < math.huge and hh > 0 and hh < math.huge)) then return false end
    end

    local function setRegion(modifier)
        if not usePolygon then
            modifier:setParallelogramWorldCoords(
                cx - hw, cz - hh,
                cx + hw, cz - hh,
                cx - hw, cz + hh,
                DensityCoordType.POINT_POINT_POINT
            )
        elseif vertices ~= nil then
            modifier:clearPolygonPoints()
            for _, vertex in ipairs(vertices) do
                modifier:addPolygonPointWorldCoords(vertex.x, vertex.z)
            end
        else
            modifier:clearPolygonPoints()
            for _, nodeId in ipairs(polyNodes) do
                if nodeId and nodeId ~= 0 then
                    local ok, wx, _, wz = pcall(getWorldTranslation, nodeId)
                    if ok and wx then modifier:addPolygonPointWorldCoords(wx, wz) end
                end
            end
        end
    end

    -- Paint the field polygon (or AABB fallback) for the appropriate layers.
    -- When skipPerPixel=true (daily update), N/P/K/pH/OM are skipped so that
    -- per-pixel spray history written by updatePixelForField is preserved.
    -- When skipPerPixel=false/nil (startup seed), all layers are written to
    -- initialize the GRLE from the loaded save data.
    local handles = self.layerHandles
    local pending = guarded and {} or nil
    for _, def in ipairs(LAYER_DEFS) do
        if guarded and (not canWrite() or not self.available or self.layerHandles ~= handles) then return false end
        if not (skipPerPixel and def.perPixel) then
        local entry = self.layerHandles[def.name]
        if entry and fieldData[def.field] ~= nil then
            -- Discovery gate (merge item 3, extended here during the item 4 review).
            -- These layers are a DISPLAY mirror, and this writer does not flow
            -- through _vmDisplayValues, so without its own gate an unscouted field
            -- paints its real disease onto the GRLE layer the PDA renders whenever
            -- the runtime value maps are unavailable. Undiscovered paints the
            -- HEALTHY value so unscouted ground reads identical to clean ground.
            local rawValue = fieldData[def.field]
            local encoded
            if def.field == "diseasePressure" then
                -- Unscouted Indicator: unscouted ground paints the reserved UNKNOWN
                -- state (raw 16-31), scouted disease floors to state 2+ so no live
                -- value falls into the reserved band. This GRLE encode has no
                -- rawFloor of its own, so the floor is applied here.
                local unknownRaw = (SoilValueMaps and SoilValueMaps.UNKNOWN_RAW) or 24
                if not fieldData.diseaseDiscovered then
                    encoded = unknownRaw
                else
                    encoded = math.max(32, encode(rawValue, def))
                end
            else
                encoded = encode(rawValue, def)
            end
            local modifier = entry.modifier
            if guarded then
                pending[#pending + 1] = {
                    name = def.name, entry = entry, modifier = modifier, encoded = encoded,
                    read = modifier.executeGet, write = modifier.executeSet,
                }
            else
                local filter = DensityMapFilter.new(modifier)
                setRegion(modifier)
                modifier:executeSet(encoded, filter, nil)
            end
        end
        end  -- if not (skipPerPixel and def.perPixel)
    end

    if guarded then
        if #pending == 0 then return false end
        local function current(job)
            return canWrite() and self.available and self.layerHandles == handles
                and rawequal(handles[job.name], job.entry) and rawequal(job.entry.modifier, job.modifier)
                and job.modifier.executeGet == job.read and job.modifier.executeSet == job.write
        end
        local function proveEmpty(job)
            if not current(job) or type(job.read) ~= "function" or type(job.write) ~= "function" then return end
            local modifier = job.modifier
            local filter = DensityMapFilter.new(modifier)
            if not current(job) then return end
            setRegion(modifier)
            if not current(job) then return end
            local sum, pixels, total = job.read(modifier, filter, nil)
            if sum == 0 and type(pixels) == "number" and pixels > 0 and pixels < math.huge
                and pixels == math.floor(pixels) and pixels == total and current(job) then return filter end
        end
        -- Sparse estimates cannot certify the area that a default write would
        -- replace. Check every destination first, then check each exact region
        -- again on its own modifier immediately before the write.
        for _, job in ipairs(pending) do
            if proveEmpty(job) == nil then return false end
        end
        for _, job in ipairs(pending) do
            local filter = proveEmpty(job)
            if filter == nil then return false end
            job.write(job.modifier, job.encoded, filter, nil)
        end
    end
    SoilLogger.debug("SoilLayerSystem: painted field %d to density layers", fieldId)
end

-- ─────────────────────────────────────────────────────────
-- Clear ALL nutrient layers for a field (write 0 to entire
-- AABB).  Call this for unowned fields so the unmasked DMV
-- only colours owned field areas.
-- ─────────────────────────────────────────────────────────

---@param fieldId          number
---@param fsFieldOrFarmland table|nil  Field or farmland object; nil → looks up by fieldId
function SoilLayerSystem:clearFieldFromLayers(fieldId, fsFieldOrFarmland)
    if not self.available then return end

    local fsField = fsFieldOrFarmland
    if fsField and not fsField.polygonPoints and not fsField.posX then
        fsField = getFieldByFarmlandId(fieldId)
    elseif not fsField then
        fsField = getFieldByFarmlandId(fieldId)
    end

    local polyNodes
    if fsField then
        if type(fsField.getPolygonPoints) == "function" then
            local ok, pts = pcall(function() return fsField:getPolygonPoints() end)
            if ok then polyNodes = pts end
        end
        if not polyNodes then polyNodes = fsField.polygonPoints end
    end

    local usePolygon = polyNodes and #polyNodes >= 3
    local cx, cz, hw, hh
    if not usePolygon then
        cx, cz, hw, hh = getFieldAABB(fsField)
        if not cx then return end
    end

    for _, def in ipairs(LAYER_DEFS) do
        local entry = self.layerHandles[def.name]
        if entry then
            local modifier = entry.modifier
            local filter   = DensityMapFilter.new(modifier)
            if usePolygon then
                modifier:clearPolygonPoints()
                for _, nodeId in ipairs(polyNodes) do
                    if nodeId and nodeId ~= 0 then
                        local ok, wx, _, wz = pcall(getWorldTranslation, nodeId)
                        if ok and wx then modifier:addPolygonPointWorldCoords(wx, wz) end
                    end
                end
            else
                modifier:setParallelogramWorldCoords(
                    cx - hw, cz - hh,
                    cx + hw, cz - hh,
                    cx - hw, cz + hh,
                    DensityCoordType.POINT_POINT_POINT
                )
            end
            modifier:executeSet(0, filter, nil)
        end
    end

    SoilLogger.debug("SoilLayerSystem: cleared GRLE for field %d", fieldId)
end

-- ─────────────────────────────────────────────────────────
-- Incremental write at a world position for a specific
-- nutrient layer.  Use this inside applyFertilizer /
-- onHarvest for per-pixel real-time updates.
-- ─────────────────────────────────────────────────────────

---@param fieldKey  string  e.g. "nitrogen"
---@param worldX    number
---@param worldZ    number
---@param newValue  number  Already-clamped semantic value from fieldData
---@param radius    number  Brush size metres (default 2.0)
function SoilLayerSystem:updatePixelForField(fieldKey, worldX, worldZ, newValue, radius)
    if not self.available then return end
    radius = radius or 2.0

    -- Find the layer def for this fieldKey
    local targetDef, targetEntry
    for _, def in ipairs(LAYER_DEFS) do
        if def.field == fieldKey then
            targetDef   = def
            targetEntry = self.layerHandles[def.name]
            break
        end
    end

    if not targetDef or not targetEntry then return end

    local encoded = encode(newValue, targetDef)
    local modifier = targetEntry.modifier
    local filter   = DensityMapFilter.new(modifier)
    modifier:setParallelogramWorldCoords(
        worldX - radius, worldZ - radius,
        worldX + radius, worldZ - radius,
        worldX - radius, worldZ + radius,
        DensityCoordType.POINT_POINT_POINT
    )
    modifier:executeSet(encoded, filter, nil)
end

-- ─────────────────────────────────────────────────────────
-- Initialise fieldData FROM existing density maps.
-- Called from scanFields() when the layers exist but
-- fieldData has no entry yet (e.g. first time on a map
-- that ships pre-seeded GRLE files).
-- Returns true if any layer value was read successfully.
-- ─────────────────────────────────────────────────────────

---@param fieldId  number
---@param fieldData table  The fieldData[fieldId] table (modified in-place)
---@param farmland  table  FS25 farmland object
---@return boolean
function SoilLayerSystem:readFieldFromLayers(fieldId, fieldData, fsField, canApply)
    local guarded = canApply ~= nil
    if not self.available or guarded and not canApply() then return false, false end
    local handles = self.layerHandles
    local sample = self.readAverageForFarmland

    -- Resolve to a Field object if a farmland was passed
    if fsField and not fsField.polygonPoints and not fsField.posX then
        fsField = getFieldByFarmlandId(fieldId)
    end
    if not fsField then return false, false end

    -- Read every layer average first so the whole set can be sanity-checked before applying.
    local reads = {}
    local anyRead = false
    local empty = true
    local pinned
    local function readCurrent()
        return canApply() and self.available and self.layerHandles == handles and self.readAverageForFarmland == sample
    end
    local function sameLayer(name)
        local witness, entry = pinned[name], handles[name]
        if not rawequal(witness.entry, entry) then return false end
        if entry == nil then return true end
        local modifier = entry.modifier
        return entry.handle == witness.handle and rawequal(entry.def, witness.def)
            and rawequal(modifier, witness.modifier) and modifier.executeGet == witness.execute
    end
    local function allCurrent()
        if not readCurrent() then return false end
        for _, def in ipairs(LAYER_DEFS) do
            if not sameLayer(def.name) then return false end
        end
        return true
    end
    if guarded then
        if not readCurrent() or type(handles) ~= "table" or handles.soilPH == nil then return false, false end
        pinned = {}
        for _, def in ipairs(LAYER_DEFS) do
            local entry = handles[def.name]
            local witness = { entry = entry }
            if entry ~= nil then
                local modifier = entry.modifier
                if modifier == nil or type(modifier.executeGet) ~= "function" then return false, false end
                witness.handle, witness.def, witness.modifier, witness.execute =
                    entry.handle, entry.def, modifier, modifier.executeGet
            end
            pinned[def.name] = witness
        end
    end
    for _, def in ipairs(LAYER_DEFS) do
        if guarded and not readCurrent() then return false, false end
        local entry = self.layerHandles[def.name]
        if entry then
            local name = def.name
            local function canSample()
                return readCurrent() and sameLayer(name)
            end
            local avg, zero = sample(self, name, fsField, guarded and canSample or nil)
            if guarded then
                if type(avg) ~= "number" or avg ~= avg or avg == math.huge or avg == -math.huge
                    or type(zero) ~= "boolean" then return false, false end
                empty = empty and zero
            end
            if avg ~= nil then
                reads[def.field] = avg
                anyRead = true
            end
        end
    end

    if guarded then
        if not allCurrent() then return false, false end
        -- Zero is a raw pixel observation. Decoding zero in the pH layer
        -- yields its minimum pH, which is not evidence of a populated layer.
        if empty then return false, true, allCurrent end
    end
    if not anyRead then return false end

    -- #685: on a mid-save install the density layers were never seeded, so every layer
    -- reads 0. A real field never has pH 0 - it is physically impossible - so a zero-pH read
    -- means "uninitialised layer". Applying it would clobber the field's freshly rolled
    -- starting defaults to 0/0/0/0 and force a manual admin recovery. Bail out and keep the
    -- defaults; scanFields() seeds the layers from them so the overlay still matches.
    if not guarded and (reads.pH or 0) <= 0 then
        SoilLogger.debug("SoilLayerSystem: field %d layers uninitialised (pH=0) - keeping rolled defaults", fieldId)
        return false
    end

    for key, value in pairs(reads) do
        fieldData[key] = value
    end
    SoilLogger.debug("SoilLayerSystem: seeded field %d from density layers", fieldId)
    return true
end

-- ─────────────────────────────────────────────────────────
-- Returns the layer entry (handle + modifier + def) for a
-- given nutrient field key, or nil if unavailable.
---@param fieldKey string  e.g. "nitrogen"
---@return table|nil
function SoilLayerSystem:getLayerEntryForField(fieldKey)
    if not self.available then return nil end
    for _, def in ipairs(LAYER_DEFS) do
        if def.field == fieldKey then
            return self.layerHandles[def.name]
        end
    end
    return nil
end

-- ─────────────────────────────────────────────────────────
-- Cleanup
-- ─────────────────────────────────────────────────────────

function SoilLayerSystem:delete()
    self.layerHandles = {}
    self.available    = false
    self.initialized  = false
end
