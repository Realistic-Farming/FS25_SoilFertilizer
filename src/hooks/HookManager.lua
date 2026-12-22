-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Hook Manager
-- =========================================================
-- Manages installation and cleanup of game engine hooks
-- =========================================================
-- Author: TisonK
-- =========================================================

---@class HookManager
HookManager = HookManager or {}
local HookManager_mt = Class(HookManager)

--- [SF-19 item 5] Resolve the per-section pest/disease pressure for See & Spray.
--- Preference order: the synced per-pixel display maps (readValueAtWorld, nil on
--- unwritten pixels) -> the zoneData cell -> the field scalar. On a client the
--- zoneData cell is the flattened copy, so the value maps carry the real per-cell
--- truth the map paints, which is exactly the fidelity this re-point exists to add.
---@param soilSys table|nil  the SoilFertilitySystem (for valueMaps)
---@param fd table|nil       the fieldData entry
---@param cell table|nil     the zoneData cell (may be nil)
---@param sx number          world X of the section tip
---@param sz number          world Z of the section tip
---@return number pest, number disease
function HookManager.resolveCellPressure(soilSys, fd, cell, sx, sz)
    local pest, disease
    local vm = nil
    if soilSys and soilSys.valueMaps and soilSys.vmAvailable and soilSys:vmAvailable() then
        vm = soilSys.valueMaps
    end
    if vm then
        pest    = vm:readValueAtWorld("pestPressure",    sx, sz)
        disease = vm:readValueAtWorld("diseasePressure", sx, sz)
    end
    if pest    == nil then pest    = (cell and cell.pestPressure)    or (fd and fd.pestPressure    or 0) end
    if disease == nil then disease = (cell and cell.diseasePressure) or (fd and fd.diseasePressure or 0) end
    return pest, disease
end

--- True once the player or an admin switched the whole mod off (SoilDisable, the Enable Mod
--- setting): settings.enabled is an explicit false. The per-frame update and the day hook
--- already stop on it; the sprayer hooks below read it so a disabled mod no longer scales a
--- rate, suppresses sections or writes a variable rate. Only an explicit false counts, so a
--- bench or a load-order moment with no manager is not a disable.
function HookManager.modSwitchedOff()
    local sfm = g_SoilFertilityManager
    return sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled == false
end

function HookManager.new()
    local self = setmetatable({}, HookManager_mt)
    self.hooks = {}
    self.installed = false
    self._sectionScratch = {}   -- reused scratch table for sprayer section loops
    -- RSF-F196 R1a: two product-level maps with different jobs, both keyed by fill
    -- type index and neither keyed by price.
    --   customProductIndices  identity only. Membership of the one fixed name
    --                         population, rebuilt whenever indices become available.
    --   refusedProducts       a property of the PRODUCT, not of any machine, work
    --                         area or pass. Written only by the registration path.
    -- Neither is saved or transmitted; each peer reaches the same verdict from its
    -- own loaded descriptors.
    self.customProductIndices = {}
    self.refusedProducts = {}
    return self
end

-- =========================================================
-- RSF-F196: custom-product identity, kept apart from price
-- =========================================================

--- The one custom-product name population (V12b).
--- Returned fresh each call because SoilBlends.appendNames APPENDS: handing out a
--- shared table would grow it by the blend list on every rebuild.
---@return string[]
function HookManager.buildCustomNamePopulation()
    local names = {
        -- Liquid
        "UAN32", "UAN28", "ANHYDROUS", "STARTER", "LIQUIDLIME",
        "INSECTICIDE", "FUNGICIDE", "PROPICONAZOLE", "AZOXYSTROBIN", "BOSCALID", "MANCOZEB", "METALAXYL", "TEBUCONAZOLE", "SULFUR", "COPPER_HYDROXIDE",
        "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH",
        -- Solid
        "UREA", "AN", "AMS", "MAP", "DAP", "POTASH", "POLIFOSKA",
        "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE", "GYPSUM",
    }
    if SoilBlends and SoilBlends.appendNames then
        SoilBlends.appendNames(names)   -- CD-12
    end
    return names
end

--- A fill type's density in KILOGRAMS PER LITRE, or nil when it has none usable.
---
--- The engine stores this in TONNES per litre, not kilograms. FillTypeDesc.lua:71
--- reads `physics#massPerLiter` (documented in kilograms at :290) and multiplies by
--- 0.001, over a default of 0.001 set at :13. FillTypeManager.MASS_SCALE is 1.
--- Anything comparing the stored number against a kg/ha rate without this scale is
--- out by a thousand, which is the unit error U2 exists to prevent.
---
--- WHAT THIS CANNOT DETECT, stated because the gap is in the engine and not here:
--- a fill type that declares NO density is stored as 0.001 t/L, exactly 1 kg/L, and
--- is indistinguishable from one that declares massPerLiter="1.0". "Absent" is not
--- reachable through the loader, so refusal covers nonsense (nil or non-positive)
--- and does not pretend to cover absence.
---@param fillType table|nil
---@return number|nil  kg per litre, or nil when unusable
function HookManager.densityOf(fillType)
    if fillType == nil then return nil end
    local stored = fillType.massPerLiter
    if type(stored) ~= "number" or stored <= 0 then return nil end
    local kgPerLitre = stored * 1000
    if kgPerLitre ~= kgPerLitre then return nil end   -- NaN survives the > 0 test
    return kgPerLitre
end

--- The twelve dry products (R7). A subset of the population above, named here once
--- so the Drain Vehicle recovery and the density refusal cannot drift apart.
HookManager.DRY_PRODUCT_NAMES = {
    "UREA", "AN", "AMS", "MAP", "DAP", "POTASH", "POLIFOSKA",
    "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE", "GYPSUM",
}
local DRY_PRODUCT_SET = {}
for _, dryName in ipairs(HookManager.DRY_PRODUCT_NAMES) do DRY_PRODUCT_SET[dryName] = true end

---@param name string|nil
---@return boolean
function HookManager.isDryProductName(name)
    return name ~= nil and DRY_PRODUCT_SET[name] == true
end

--- RSF-F196 U2: THE conversion, in one place. A dry product's public rate is
--- kilograms per hectare, while every stored, drained, billed and transmitted
--- quantity is engine litres (U1). So wherever litres meet a kg/ha number, the
--- litres are multiplied by the product's density first. That is the whole
--- conversion; it happens at the point of use and stores nothing. Only the
--- twelve dry products convert. Everything else is passthrough (U4): liquids,
--- base-game FERTILIZER and LIME (dry in the public table, but not F196's), and
--- the crop-protection buffer keys keep their exact arithmetic.
---@param fillType table|nil  a fill-type descriptor (name, massPerLiter)
---@return number|nil  kg per litre for one of the twelve, nil = passthrough
function HookManager.rateKgPerLiter(fillType)
    if fillType == nil or not HookManager.isDryProductName(fillType.name) then return nil end
    return HookManager.densityOf(fillType)
end

--- Litres expressed as the mass a kg/ha rate can be compared with (U2/U3). The
--- four interpretation sites (the nutrient factor, the fully-treated comparison,
--- the litre-fallback coverage and the HUD ghost bar) all call this, so the bar
--- and the threshold can never disagree. A dry product whose density is unusable
--- never reaches these sites: it is refused at registration and applies nothing.
---@param fillType table|nil
---@param liters number
---@return number
function HookManager.massEquivalent(fillType, liters)
    local kgPerLiter = HookManager.rateKgPerLiter(fillType)
    if kgPerLiter == nil then return liters end
    return liters * kgPerLiter
end

--- Rebuild the identity catalogue from the one name population (V12).
--- Membership records identity ONLY. Price is not consulted here and must not be:
--- a product whose price arrives late is still the same product, and V12b exists
--- because identity that disappears when price is late is how a helper decision
--- silently falls back to a price-keyed path.
---@return number  how many names resolved to an index
function HookManager:rebuildCustomProductCatalogue()
    self:ensureProductTables()
    self.customProductIndices = {}
    if not g_fillTypeManager then return 0 end
    local resolved = 0
    for _, name in ipairs(HookManager.buildCustomNamePopulation()) do
        local ok, idx = pcall(function() return g_fillTypeManager:getFillTypeIndexByName(name) end)
        if ok and idx and idx > 0 and idx ~= FillType.UNKNOWN then
            self.customProductIndices[idx] = true
            resolved = resolved + 1
        end
    end
    return resolved
end

--- RSF-F196 X1 / V12a: the ONE price source, by name. Overrides from Constants
--- (PURCHASABLE_SINGLE_NUTRIENT pricePerLiter) win, else the fillTypes.xml economy
--- fallback. Lifted verbatim from installPurchaseRefillHook so the install-time
--- wrapper and the per-attempt rebuild below read one table, never two copies
--- that can drift. A name with no entry here (every blend) has NO price and is
--- not eligible for the completeness predicate; billing such a product is
--- native's path, not ours (V17).
local FALLBACK_PRICES = {
    UAN32 = 2.23, UAN28 = 1.85, ANHYDROUS = 1.78, STARTER = 1.70,
    LIQUIDLIME = 1.20, INSECTICIDE = 1.20, FUNGICIDE = 1.30,
    -- Physical named fungicides (6-chemical kit): premium anchors, balance pass owns finals
    PROPICONAZOLE = 1.40, AZOXYSTROBIN = 1.60, BOSCALID = 1.85,
    MANCOZEB = 0.90, METALAXYL = 1.45, TEBUCONAZOLE = 1.55,
    -- Organic-approved preventatives (OM-209): cheap, priced below the synthetic six
    SULFUR = 0.40, COPPER_HYDROXIDE = 0.55,
    LIQUID_UREA = 1.02, LIQUID_AMS = 0.70, LIQUID_MAP = 2.00, LIQUID_DAP = 1.80, LIQUID_POTASH = 1.85,
    UREA = 1.65, AN = 1.55, AMS = 1.40, MAP = 1.95, DAP = 1.75, POTASH = 1.80, POLIFOSKA = 1.35,
    COMPOST = 0.60, BIOSOLIDS = 0.55, CHICKEN_MANURE = 0.50,
    PELLETIZED_MANURE = 0.70, GYPSUM = 0.35,  -- reduced: amendment, not plant food ($525/ha vs $1200)
}
---@param name string|nil
---@return number|nil pricePerLiter, nil when the name has no price entry
function HookManager.customPriceFor(name)
    if type(name) ~= "string" then return nil end
    local pcs = SoilConstants and SoilConstants.PURCHASABLE_SINGLE_NUTRIENT
    if pcs then
        for entryName, data in pairs(pcs) do
            if string.upper(entryName) == name and data.pricePerLiter ~= nil then
                return data.pricePerLiter
            end
        end
    end
    return FALLBACK_PRICES[name]
end

--- RSF-F196 X1 / V12a: rebuild the price map on EVERY registration attempt, the
--- dedi retry included, beside the identity catalogue. Until this existed the map
--- had exactly one writer, installPurchaseRefillHook, which runs once from
--- installAll and never on a retry: a product whose descriptor arrived late
--- (#431) resolved into the catalogue and never got a price, so helper buying
--- refused it for the whole session while the completion flag still went true.
---
--- Builds a COMPLETE replacement for every resolved, non-refused population index
--- whose name has a price, then assigns it in ONE step, so no partial map is ever
--- observable by the two call-time readers (getExternalFill's charge and the
--- backup refill). Returns whether the map is complete: every such eligible index
--- carries a finite, nonnegative price. Eligibility is "the name has a price
--- entry"; blends have none and must never count as missing, or every load would
--- time out. The purchase wrapper's captured install-time copy is untouched here
--- (V12a's wrapper half, with V12c).
---@return boolean complete
function HookManager:rebuildCustomPriceMap()
    self:ensureProductTables()
    local fm = g_fillTypeManager
    local map, complete = {}, true
    if fm ~= nil then
        for _, name in ipairs(HookManager.buildCustomNamePopulation()) do
            local price = HookManager.customPriceFor(name)
            if price ~= nil then
                local ok, idx = pcall(function() return fm:getFillTypeIndexByName(name) end)
                if ok and idx and idx > 0 and self.refusedProducts[idx] == nil then
                    if type(price) == "number" and price == price and price >= 0 and price < math.huge then
                        map[idx] = price
                    else
                        complete = false
                    end
                end
            end
        end
    end
    self.customFillTypePrices = map
    return complete
end

--- Make sure the two product tables exist on this instance.
--- HookManager.new() creates them, but registerCustomSprayTypes is reachable on an
--- object built straight from the metatable (the F187 bar does exactly that), and a
--- registration path that indexes a nil table would fail for a reason that has
--- nothing to do with registration.
function HookManager:ensureProductTables()
    if self.customProductIndices == nil then self.customProductIndices = {} end
    if self.refusedProducts == nil then self.refusedProducts = {} end
end

---@param index number|nil
---@return boolean
function HookManager:isCustomProduct(index)
    self:ensureProductTables()
    return index ~= nil and self.customProductIndices[index] == true
end

---@param index number|nil
---@return boolean
function HookManager:isRefusedProduct(index)
    self:ensureProductTables()
    return index ~= nil and self.refusedProducts[index] ~= nil
end

--- R1b, the ONE product-intent resolver. Every refusal and helper-buy consumer
--- calls this and no consumer invents another membership or price-keyed path.
---
--- Candidate priority, and the order is the argument:
---   1. a direct non-UNKNOWN fill type supplied by the caller, including the final
---      post-native workAreaParameters.sprayFillType. That covers an attached nurse
---      tank, which would otherwise disappear behind a local empty unit.
---   2. the current physical fill type of the local unit getSprayerFillUnitIndex()
---      names. Current outranks last-valid so an actual product switch wins at once.
---   3. that unit's native getFillUnitLastValidFillType (FillUnit.lua:699). This is
---      the empty-tank and late-join answer: the engine retains it when the level
---      reaches zero and syncs it in its own stream (FillUnit.lua:482 initial, :541
---      update), so a client joining after the tank emptied reaches the same product
---      without a new event or any transmitted verdict.
---
--- A candidate is accepted only when it is a catalogue member. A fresh empty unit
--- with no last-valid custom product has NO custom intent and stays eligible for
--- ordinary native behaviour; this does not guess one.
---@param sprayer table|nil
---@param directFillType number|nil
---@return number|nil  a catalogue member index, or nil for no custom intent
function HookManager:resolveCustomProductIntent(sprayer, directFillType)
    if directFillType ~= nil and directFillType ~= FillType.UNKNOWN
        and self:isCustomProduct(directFillType) then
        return directFillType
    end

    if sprayer == nil or sprayer.getSprayerFillUnitIndex == nil then return nil end
    local okFui, fuIdx = pcall(function() return sprayer:getSprayerFillUnitIndex() end)
    if not okFui or fuIdx == nil then return nil end

    if sprayer.getFillUnitFillType ~= nil then
        local okFt, current = pcall(function() return sprayer:getFillUnitFillType(fuIdx) end)
        if okFt and current ~= nil and current ~= FillType.UNKNOWN and self:isCustomProduct(current) then
            return current
        end
    end

    if sprayer.getFillUnitLastValidFillType ~= nil then
        local okLast, lastValid = pcall(function() return sprayer:getFillUnitLastValidFillType(fuIdx) end)
        if okLast and lastValid ~= nil and lastValid ~= FillType.UNKNOWN and self:isCustomProduct(lastValid) then
            return lastValid
        end
    end

    return nil
end

-- =========================================================
-- Material birth geometry helpers
-- =========================================================
-- [SF-43/SF-44] These build polygon vertices from vehicle work areas for the
-- birth observation hook. Called from the mower and combine hooks below.

--- Build a bounding-box polygon from a vehicle's typed work areas. The polygon
--- is the axis-aligned bounding rectangle of ALL work areas of the given type.
--- Overestimates slightly (may include non-cut area at swath edges), but the
--- RAW_NO_RECORD filter in setPolygonWhere makes it safe: unrecorded pixels
--- get born, already-recorded pixels are untouched.
--- THE VERTEX SHAPE IS THE CONTRACT, and it is {x=,z=} objects, NOT a flat array.
--- Everything downstream reads `v.x` and `v.z`: setPolygonRegion at
--- SoilValueMaps.lua:527, isPointInPoly, and the field polygons
--- SoilFertilitySystem:_getFieldPolyVerts builds. A flat {x1,z1,...} array does not
--- merely fail to write, it INDEXES A NUMBER inside setPolygonRegion's pcall, and
--- that handler treats any failure as "the engine has no polygon ops" and latches
--- hasPolygonOps=false on the SHARED store for the rest of the session. One mown
--- verge would have taken the age layer, the wetness layer and the yard ladder down
--- together, with a single warning line to show for it.
---@param vehicle table  the vehicle (Mower, Combine, etc.)
---@param areaType number  WorkAreaType constant (e.g. WorkAreaType.MOWER)
---@return table|nil  vertex array {{x=,z=}, ...} or nil
local function buildWorkAreaPolygon(vehicle, areaType)
    local ok, workAreas = pcall(function()
        return vehicle:getTypedWorkAreas(areaType)
    end)
    if not ok or not workAreas or #workAreas == 0 then return nil end

    local minX, maxX, minZ, maxZ
    for _, wa in ipairs(workAreas) do
        if wa.start and wa.width and wa.height then
            local xs, _, zs = getWorldTranslation(wa.start)
            local xw, _, zw = getWorldTranslation(wa.width)
            local xh, _, zh = getWorldTranslation(wa.height)
            if xs and xw and xh then
                -- Fourth corner of the parallelogram: width + height - start
                local x4 = xw + xh - xs
                local z4 = zw + zh - zs
                for _, xv in ipairs({ xs, xw, xh, x4 }) do
                    if minX == nil or xv < minX then minX = xv end
                    if maxX == nil or xv > maxX then maxX = xv end
                end
                for _, zv in ipairs({ zs, zw, zh, z4 }) do
                    if minZ == nil or zv < minZ then minZ = zv end
                    if maxZ == nil or zv > maxZ then maxZ = zv end
                end
            end
        end
    end
    if minX == nil then return nil end
    return {
        { x = minX, z = minZ },
        { x = maxX, z = minZ },
        { x = maxX, z = maxZ },
        { x = minX, z = maxZ },
    }
end

--- Bounding box of ONE work area, as {x=,z=} vertices.
---
--- Same contract as buildWorkAreaPolygon above and for the same reasons; the
--- difference is only that this takes a work area the engine already handed us rather
--- than asking a vehicle for its typed set. Used by the tedder hook and the combine
--- swath hook, both of which receive their work area as an argument.
---@param workArea table
---@return table|nil  {{x=,z=}, ...} or nil
local function buildSingleWorkAreaPolygon(workArea)
    if not workArea or not workArea.start or not workArea.width or not workArea.height then
        return nil
    end
    local xs, _, zs = getWorldTranslation(workArea.start)
    local xw, _, zw = getWorldTranslation(workArea.width)
    local xh, _, zh = getWorldTranslation(workArea.height)
    if not xs or not xw or not xh then return nil end

    -- Fourth corner of the parallelogram: width + height - start.
    local x4, z4 = xw + xh - xs, zw + zh - zs
    local minX = math.min(xs, xw, xh, x4)
    local maxX = math.max(xs, xw, xh, x4)
    local minZ = math.min(zs, zw, zh, z4)
    local maxZ = math.max(zs, zw, zh, z4)
    return {
        { x = minX, z = minZ },
        { x = maxX, z = minZ },
        { x = maxX, z = maxZ },
        { x = minX, z = maxZ },
    }
end

--- Resolve the windrow fill type name from a fruit type index.
--- FS25 windrow fill types follow the pattern FRUITNAME_WINDROW.
---@param fruitTypeIndex number
---@return string|nil
local function fruitTypeToWindrowName(fruitTypeIndex)
    local ft = g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    if not ft or not ft.name then return nil end
    return tostring(ft.name):upper() .. "_WINDROW"
end

--- Helper to get field ID from world coordinates
---@param x number World X coordinate
---@param z number World Z coordinate
---@return number|nil fieldId
function HookManager:getFieldIdAtWorldPosition(x, z, skipNegativeCache)
    -- Initialize the native MapDataGrid cache on first use (requires map to be loaded)
    if not self.fieldIdCache then
        local mapSize = g_currentMission and g_currentMission.terrainSize or 2048
        -- PHASE 5: Scale block size with map size.
        -- A fixed 2m block on a 16x map (16384m) creates a 8192×8192 grid - 64M cells.
        -- Doubling block size per doubling of map keeps the cell count constant (~4M).
        --   4x  (4096m):  blockSize=2m  → 2048×2048 grid
        --   8x  (8192m):  blockSize=4m  → 2048×2048 grid
        --   16x (16384m): blockSize=8m  → 2048×2048 grid
        local BASE_MAP   = 4096
        local BASE_BLOCK = 2
        local blockSize  = math.max(BASE_BLOCK, math.floor(BASE_BLOCK * (mapSize / BASE_MAP)))
        SoilLogger.debug("[PERF-P5] MapDataGrid: map=%.0fm  blockSize=%dm", mapSize, blockSize)
        local ok, result = pcall(MapDataGrid.createFromBlockSize, mapSize, blockSize)
        if ok and result then
            self.fieldIdCache = result
        else
            SoilLogger.warning("[PERF-P5] MapDataGrid.createFromBlockSize failed (%s) - cache disabled", tostring(result))
            self.fieldIdCache = false  -- false = permanently disabled, avoids retry spam
        end
    end

    -- Fast path: Check the native C++ backed spatial grid cache
    if self.fieldIdCache then
        local cachedId = self.fieldIdCache:getValueAtWorldPos(x, z)
        if cachedId ~= nil then
            if cachedId == -1 then
                -- Known-empty at map load. Skip the fast-path return when the caller
                -- is a tillage hook (skipNegativeCache=true): player-created fields won't
                -- exist in the cache yet and need a live slow-path re-query.
                if not skipNegativeCache then return nil end
                -- Fall through to slow path below
            else
                return cachedId
            end
        end
    end

    -- Slow path: Direct field polygon lookup (computationally expensive)
    local fieldId = nil
    if g_fieldManager and type(g_fieldManager.getFieldAtWorldPosition) == "function" then
        local field = g_fieldManager:getFieldAtWorldPosition(x, z)
        if field and field.farmland and field.farmland.id then
            fieldId = field.farmland.id
        end
    end

    -- Fallback to farmland detection
    if not fieldId and g_farmlandManager and type(g_farmlandManager.getFarmlandAtWorldPosition) == "function" then
        local farmland = g_farmlandManager:getFarmlandAtWorldPosition(x, z)
        if farmland and farmland.id then
            fieldId = farmland.id
        end
    end

    if not fieldId then
        SoilLogger.debug("[FieldResolve] Miss at (%.1f,%.1f) - fieldMgr=%s/%s farmMgr=%s/%s",
            x, z,
            tostring(g_fieldManager ~= nil),
            tostring(g_fieldManager and type(g_fieldManager.getFieldAtWorldPosition) == "function"),
            tostring(g_farmlandManager ~= nil),
            tostring(g_farmlandManager and type(g_farmlandManager.getFarmlandAtWorldPosition) == "function"))
    end

    -- Cache the result (-1 marks known-empty to prevent repeated slow-path lookups)
    if self.fieldIdCache then
        self.fieldIdCache:setValueAtWorldPos(x, z, fieldId or -1)
    end

    return fieldId
end

--- Helper to get field ID from work area coordinates
---@param sx number Start X
---@param sz number Start Z
---@param wx number Width X
---@param wz number Width Z
---@param hx number Height X
---@param hz number Height Z
---@return number|nil fieldId
function HookManager:getFieldIdFromArea(sx, sz, wx, wz, hx, hz)
    -- Calculate center point of the parallelogram work area
    local centerX = (wx + hx) / 2
    local centerZ = (wz + hz) / 2
    return self:getFieldIdAtWorldPosition(centerX, centerZ)
end

--- Install all game hooks for the soil system
--- Installs hooks for harvest, fertilizer (all sprayer/spreader types), plowing, ownership, and weather
--- Stores references for proper cleanup on uninstall
---@param soilSystem SoilFertilitySystem The soil system instance to connect hooks to
function HookManager:installAll(soilSystem)
    if self.installed then
        SoilLogger.warning("Hooks already installed, skipping re-installation")
        return
    end

    local successCount = 0
    local failCount = 0

    SoilLogger.info("Installing event hooks...")
    -- [SF-73] the system this manager serves, for the target controller's handle
    self._soilSystemRef = soilSystem

    -- AI fruit requirement guard: must run before any vehicle loads, because a
    -- mismatched custom density map aborts the process on the first AI field job.
    local aiGuardOk = self:installAIFruitRequirementGuard()
    if aiGuardOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Harvest hook: direct-cut combines and forage harvesters (Cutter spec)
    local harvestOk = self:installHarvestHook()
    self._harvestHookOk = harvestOk == true   -- RSF-741 item 9: the token rides this wrapper
    if harvestOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Later-vehicle routes (RSF-F226 item 2, MAINTENANCE row 172): the ONE
    -- VehicleSystem.addVehicle class wrap through which every hook below reaches a
    -- vehicle bought after install. Right after harvest, before any hook registers a
    -- route on it. It needs VehicleSystem only, never a specialization.
    local routesOk = self:installVehicleRoutes()
    if routesOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Sprayer overlap gate (RSF-F226 item 3): the present sprayers, and one route on
    -- the wrap above for sprayers bought later.
    local overlapGateOk = self:installSprayerOverlapGate()
    if overlapGateOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Zone yield cutter hook (SF-14): scales the newly-added Cutter
    -- multiplier-area delta by the pre-cut spatial scalar (or the frozen
    -- field-average scalar) on the live cutter work-area pointer. Replaces
    -- the old FillUnit hopper yield-modifier wrapper.
    local zoneYieldOk = self:installZoneYieldCutterHook()
    self._zoneYieldHookOk = zoneYieldOk == true   -- RSF-741 item 9: standing capture rides this wrapper
    if zoneYieldOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Harvest contract underwrite (#741 / SF-29): wraps HarvestMission.getCompletion so a
    -- base-game harvest contract on a degraded neighbour field tops up to the vanilla-
    -- expected completion at delivery (divides out the same yield modifier the cutter hook
    -- above applied). Server-side, fail-safe, no soil write, no farm-money move. Must run
    -- after installZoneYieldCutterHook so the modifier it inverts is the one in force.
    -- RSF-741: the underwrite is live only when every capture surface is (item 9); see
    -- installHarvestUnderwrite. A failure leaves the underwrite vanilla passthrough.
    if HarvestContractUnderwrite and HarvestContractUnderwrite.install then
        local underwriteOk = self:installHarvestUnderwrite()
        if underwriteOk then successCount = successCount + 1 else failCount = failCount + 1 end
    end

    -- Mower hook: forage crops cut to windrow (grass, alfalfa, clover, mowed triticale…)
    local mowerOk = self:installMowerHook()
    if mowerOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Mower yield hook (#696): windrow output scales with soil nutrients via conversionFactor
    local mowerYieldOk = self:installMowerYieldHook()
    if mowerYieldOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Tedder hook (SF-44 "THE HAY BET"): hay drying acceleration + corrective queue
    local tedderOk = self:installTedderHook()
    if tedderOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Windrower hook (RSF-F208 section 3): ground condition follows the windrowed material
    local windrowerOk = self:installWindrowerHook()
    if windrowerOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Mower carrier (RSF-F208 section 3): ground condition follows the mown windrow
    local mowerCarrierOk = self:installMowerCarrierHook()
    if mowerCarrierOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Combine swath hook (SF-43/SF-45): straw birth on the age layer
    local swathOk = self:installCombineSwathHook()
    if swathOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Indoor mask lifecycle (RSF-F213 section 5): a roof painted or removed
    -- invalidates the shelter read over the cells it touches
    local indoorOk = self:installIndoorMaskHook()
    if indoorOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Bale birth and death hooks (SF-46 "THE YARD LADDER"): per-bale condition rows
    local baleBirthOk = self:installBaleBirthHook()
    if baleBirthOk then successCount = successCount + 1 else failCount = failCount + 1 end

    local baleDeleteOk = self:installBaleDeleteHook()
    if baleDeleteOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- [RSF-F215] A bale deleted into an object storage keeps its row (STORED)
    local baleStorageOk = self:installBaleStorageFrame()
    if baleStorageOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Birth sample (RULED 2026-07-31): litres-weighted swath wetness at the pickup
    local balePickupOk = self:installBalerPickupHook()
    local forageWagonOk = self:installForageWagonCollectionHook()
    if balePickupOk then successCount = successCount + 1 else failCount = failCount + 1 end
    if forageWagonOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Fertilizer application hook (covers ALL sprayers + spreaders via Sprayer specialization)
    local sprayerAreaOk = self:installSprayerAreaHook()
    if sprayerAreaOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Organic AT-RISK advisory warning (OM-219): must install after the hook above so
    -- it stacks on top of the already-wrapped Sprayer.onEndWorkAreaProcessing.
    local organicAtRiskOk = self:installOrganicAtRiskWarningHook()
    if organicAtRiskOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Field ownership changes
    local ownershipOk = self:installOwnershipHook()
    if ownershipOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Native FIELD INFO injection: appends soil grade/yield/N-P-K/etc rows directly into
    -- the base game's own FIELD INFO panel (PlayerHUDUpdater.fieldAddFarmland), instead of
    -- a separate floating panel. Client-only; no-ops server-side / when PlayerHUDUpdater
    -- isn't available.
    local nativeFieldInfoOk = self:installNativeFieldInfoHook()
    if nativeFieldInfoOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Weather/environment effects
    local weatherOk = self:installWeatherHook()
    if weatherOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Plowing benefits (cultivators + deep-tillage via Cultivator spec)
    local plowingOk = self:installPlowingHook()
    if plowingOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Dedicated plow implements (Plow.onEndWorkAreaProcessing)
    local dedicatedPlowOk = self:installDedicatedPlowHook()
    if dedicatedPlowOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- #674: crop-biomass probe - samples the standing crop at the work position in
    -- onStartWorkAreaProcessing (BEFORE the tool clears the fruit) and stashes a 0..1
    -- biomass factor on the vehicle, which the plow/cultivator end hooks consume to award
    -- a green-manure OM boost. Installed for both Cultivator and Plow specs.
    if self:installCropBiomassProbe(Cultivator, "Cultivator") then successCount = successCount + 1 else failCount = failCount + 1 end
    if self:installCropBiomassProbe(Plow, "Plow") then successCount = successCount + 1 else failCount = failCount + 1 end
    -- #778: cover-crop / green-manure termination by DIRECT DRILL. A seeder that sows into a
    -- standing or dead crop (e.g. an over-wintered oilseed radish) works the biomass through the
    -- opener slot. Sample it pre-clear here and consume it in onSowing, exactly like the tillage path.
    if self:installCropBiomassProbe(SowingMachine, "SowingMachine") then successCount = successCount + 1 else failCount = failCount + 1 end
    -- #1211: residue count - the harvest stubble in the active work areas at the start of
    -- each tool tick, counted again at the end; the end hooks pay the difference, once.
    if self:installResidueCountHook(Cultivator, "Cultivator") then successCount = successCount + 1 else failCount = failCount + 1 end
    if self:installResidueCountHook(Plow, "Plow") then successCount = successCount + 1 else failCount = failCount + 1 end
    if self:installResidueCountHook(SowingMachine, "SowingMachine") then successCount = successCount + 1 else failCount = failCount + 1 end

    -- #674: mulcher hook - chopping crop/stubble returns surface biomass to the soil as OM
    local mulcherOk = self:installMulcherHook()
    if mulcherOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Mechanical weed removal (Weeder.onEndWorkAreaProcessing - weeders, inter-row hoes)
    local weedControlOk = self:installWeederHook()
    if weedControlOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Strip-till / ridge tiller (RidgeTiller.processRidgeTillerArea - Orthman-style implements)
    local ridgeTillerOk = self:installRidgeTillerHook()
    if ridgeTillerOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Patch vanilla fill units to accept custom fertilizer types
    local fillUnitOk = self:installFillUnitHook()
    if fillUnitOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Allow "BUY" refill mode to work with custom fill types (issue #125)
    local purchaseRefillOk = self:installPurchaseRefillHook()
    if purchaseRefillOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Fix AI external fill: prevent empty-tank fallback to vanilla FERTILIZER for our types
    local extFillOk = self:installExternalFillHook()
    if extFillOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- RSF-F196 V12c: SpecializationUtil.copyTypeFunctionsInto copies function refs
    -- onto vehicle instances at load time, so a class-table patch alone never reaches
    -- a loaded vehicle (issue #205). The owned layer inside installExternalFillHook
    -- now wraps the class, every sprayer type and every live instance itself, with
    -- records and one cleanup; the old propagate pass, which assigned the CLASS
    -- wrapper over any type-level predecessor, is gone.

    -- Rate multiplier → wap.usage + wap.usagePerMin (event listener, reliable class-table dispatch).
    -- Must run before installSprayerUsageHook so the chain is: vanilla sets wap.usage → this hook
    -- scales it → onEndWorkAreaProcessing reads the already-scaled value.
    local sprayStartOk = self:installSprayerStartHook()
    if sprayStartOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Speed-based area-normalized consumption (tank-drain path).
    -- Replaces vanilla getSprayerUsage's speedLimit with actual lastSpeed so product
    -- consumption scales correctly with area covered at the vehicle's real speed.
    local sprayUsageOk = self:installSprayerUsageHook()
    if sprayUsageOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- [SF-73] Target-accurate N/P/K: the cycle-start prepend and the owned OUTER
    -- layer on getSprayerUsage, installed after the actual-speed replacement above so
    -- that replacement is the captured predecessor every non-target quote delegates
    -- to and every target plan measures its capacity with.
    local targetOk = self:installTargetApplicationHooks()
    if targetOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Opt custom fill types into the vanilla "external fill" skip-depletion path.
    -- This is the canonical BUY-mode fix (issue #205): by telling the base engine that
    -- our tank is externally filled when BUY mode is active, Sprayer:onStartWorkAreaProcessing
    -- clears sprayVehicle/sprayFillUnit to nil and onEndWorkAreaProcessing NEVER calls
    -- addFillUnitFillLevel - no tank drain, no race, no refill, no FillUnit hook needed.
    local buyOptInOk = self:installExternalFillOptInHook()
    if buyOptInOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Fix fill plane and fill volume texture for custom fill types
    local fillMatOk = self:installFillTypeMaterialHook()
    if fillMatOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Sowing / planting events (Fix Issue #4)
    local sowingOk = self:installSowingHook()
    if sowingOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Client connection sync (Fix Issue #2)
    local clientJoinOk = self:installClientJoinHook()
    if clientJoinOk then successCount = successCount + 1 else failCount = failCount + 1 end

    -- Bulk/silo storage support (#605): ensure the onLoad hook is installed (no-op if the
    -- early install already ran) and retroactively patch any silos already in the world.
    local siloOk = self:installSiloFillTypeHook()
    if siloOk then successCount = successCount + 1 else failCount = failCount + 1 end
    self:patchExistingSilos()

    SoilLogger.info("Hook installation complete: %d/%d successful, %d failed",
        successCount, successCount + failCount, failCount)

    if failCount > 0 then
        SoilLogger.warning("Some hooks failed to install - mod functionality may be limited")
    end

    -- Register custom fill types in SprayTypeManager so they get correct tank
    -- drain rates and visual spray effects. Must run after hooks (g_sprayTypeManager
    -- is populated from map XML before loadMission00Finished fires).
    self:registerCustomSprayTypes()

    -- Remap custom fill types to vanilla visual equivalents for all effect classes
    -- (FertilizerMotionPathEffect, ShaderPlaneEffect, etc.). Two-layer approach:
    -- primary hook on g_effectManager:setEffectTypeInfo intercepts before storage;
    -- backup hook on g_motionPathEffectManager:getSharedMotionPathEffect catches any
    -- indices that bypass setEffectTypeInfo. Must run in both full and viewer-mode paths.
    self:installEffectTypeHook()

    -- Inject custom fill type names into each vehicle's sprayType.fillTypes arrays so
    -- that Sprayer:getIsSprayTypeActive returns true for our custom types, triggering
    -- the correct sprayType.effects visual. Also hooks Sprayer.onLoad so newly bought
    -- or spawned vehicles receive the same injection.
    self:installSprayTypeEffectsHook()

    -- Force-refresh sprayer/spreader effects on all vehicles already in memory.
    -- Must run AFTER installSprayTypeEffectsHook so the fill type arrays are patched
    -- before updateSprayerEffects re-evaluates getActiveSprayType.
    self:refreshAllSprayerEffects()

    -- Remap wap.sprayType to vanilla index inside processSprayerArea so that the
    -- native C++ FSDensityMapUtil.updateSprayArea receives a known spray type index
    -- and actually writes the ground density map (fertilizer/herbicide visual overlay).
    -- Must run AFTER registerCustomSprayTypes so our custom spray type indices exist.
    self:installDensityMapSprayHook()

    -- Direct client-side visual effect management for custom fill types.
    -- Bypasses the getActiveSprayType/setEffectTypeInfo chain that silently fails for
    -- FertilizerMotionPathEffect when the fill type has no registered motion path data.
    -- Hooks onUpdateTick (event listener, dynamic dispatch) so it reaches all vehicles.
    self:installSprayerVisualEffectHook()

    -- Smart Soil Sensor: per-section spray suppression based on SF soil data.
    -- Appended AFTER installDensityMapSprayHook so cleanup unwinds correctly.
    self:installSectionControlHook()

    -- System 2: See & Spray - per-cell spot-spray suppression (appended after Smart Sensor).
    self:installSeeAndSprayHook()

    -- System 3: Variable Rate - per-section rate pre-computation (appended after See & Spray).
    self:installVariableRateHook()
    -- RSF-F196 R2: MUST be the last append on Sprayer.onStartWorkAreaProcessing,
    -- after the five above (rate multiplier, density-map remap, section sensor,
    -- see-and-spray, variable rate). It runs after native's final assignment and
    -- after everything the mod already installs, so nothing later can re-arm a
    -- dose it zeroed. The overlap hook below is a PREPEND and is not in the way.
    --
    -- FILE ORDER ARGUES THE OPPOSITE, AND FILE ORDER IS WRONG. The body of
    -- installSprayerStartHook (the rate multiplier append) sits near the END of
    -- this file, textually far below installDensityRefusalHook, so a reader walking
    -- the file top to bottom concludes the rate multiplier is appended later. What
    -- settles append order is the CALL order in this function: the start hook is
    -- installed above as System 1, this call comes after every other append, and
    -- the only installs that follow it are prepends. The #974 cold review re-derived
    -- this; it lives here so nobody has to again.
    self:installDensityRefusalHook()
    -- [SF-73] The target cycle's enforcement is appended AFTER R2, which makes it the
    -- last start append: nothing later can re-arm a target cycle it zeroed or move a
    -- target quantity it fixed. R2 still owns every refused product; a refused
    -- product never becomes a target plan, so the two never act on one cycle.
    self:installTargetStartEnforcement()

    -- System 4: Overlap Prevention - density-map SPRAY_LEVEL nozzle shutoff on already-sprayed ground.
    -- Runs after VariableRate so the rate computation still sees the original isActive states.
    self:installOverlapPreventionHook()

    -- Section state preserver: saves VWW section.isActive before suppression hooks run and
    -- restores it after work areas are processed. Installed LAST so the prepend executes FIRST,
    -- and cleanup unwinds FIRST in reverse order. Without this, SmartSensor/SeeAndSpray set
    -- section.isActive=false permanently (VWW only resets it via setSectionsActive/CTRL+Z),
    -- causing the boom to lock at minimum width until the player manually cycles the width.
    self:installSectionStatePreserver()

    -- RSF-F196 V13: the drain token, installed LAST so its prepend is the outermost
    -- wrapper on Sprayer.onEndWorkAreaProcessing and stores exactly the usage native
    -- reads (every usage writer sits inside it).
    self:installDrainTokenHook()

    self.installed = true
end

--- Uninstall all hooks and restore original functions
--- Called on mod unload to prevent hook accumulation
-- =========================================================
-- AI FRUIT REQUIREMENT GUARD: mismatched custom density maps
-- =========================================================
-- AIImplement:createFieldCropsQuery builds its query on the ground-type map and
-- then calls addRequiredDensityMapValue for every fruit requirement carrying a
-- map of its own. The engine rejects any such map whose resolution differs from
-- the ground-type map ("Density map must match the size of the ground terrain
-- detail") and takes the process down with it, so one mismatched map turns every
-- AI field job on that map into a hard crash.
--
-- Three base specializations pass a custom map: Weeder and Sprayer pass the weed
-- map, StonePicker passes the stone map. Whether a map ships those at the
-- ground-type resolution is map data, not something any script controls.
--
-- The requirement cannot be intercepted where it is added. Vehicle.lua copies
-- every spec function onto the instance at creation (copyTypeFunctionsInto), so
-- wrapping AIImplement.addAIFruitRequirement afterwards never reaches the copies
-- the vehicles actually call. AIVehicleUtil.getAIAreaOfVehicle is a plain module
-- function resolved at call time and is the only caller of getFieldCropsQuery,
-- so the offending entries are stripped there, immediately before the query is
-- built. The job then runs without that filter (the implement works the whole
-- field rather than only weedy or stony cells) instead of killing the game.
-- Entries whose resolution cannot be measured are left exactly as they are.
---@return boolean true when the guard was installed
function HookManager:installAIFruitRequirementGuard()
    if not AIVehicleUtil or type(AIVehicleUtil.getAIAreaOfVehicle) ~= "function" then
        SoilLogger.warning("[AIGuard] AIVehicleUtil.getAIAreaOfVehicle not found - skipping")
        return false
    end
    if getDensityMapSize == nil then
        SoilLogger.warning("[AIGuard] getDensityMapSize unavailable - skipping")
        return false
    end

    local sizeCache = {}   -- [densityMapId] = resolution in px, or false once the engine has rejected it
    local reported  = {}   -- [densityMapId] = true once measured and logged
    local groundSize       -- ground-type resolution, measured once

    -- A mapId the engine rejects (invalid type for getDensityMapSize) logs its own
    -- "invalid type" error on every call, pcall or not: pcall only stops the Lua
    -- side from propagating, it does not stop the engine's own log line. Caching the
    -- failure (false, distinct from "never probed") stops this function from calling
    -- getDensityMapSize again for that mapId, which is the only way to stop the log.
    local function measure(mapId)
        local cached = sizeCache[mapId]
        if cached ~= nil then
            if cached == false then return nil end
            return cached
        end
        local ok, size = pcall(getDensityMapSize, mapId)
        if not ok or size == nil then
            sizeCache[mapId] = false
            return nil
        end
        sizeCache[mapId] = size
        return size
    end

    local function getGroundSize()
        if groundSize ~= nil then return groundSize end
        local groundSystem = g_currentMission and g_currentMission.fieldGroundSystem
        if groundSystem == nil then return nil end
        local ok, mapId = pcall(function()
            return groundSystem:getDensityMapData(FieldDensityMap.GROUND_TYPE)
        end)
        if not ok or mapId == nil then return nil end
        groundSize = measure(mapId)
        return groundSize
    end

    -- Removes entries the engine would reject. Returns true when the list changed.
    local function stripMismatched(list, label)
        if list == nil then return false end
        local removed = false

        for i = #list, 1, -1 do
            local mapId = list[i].customMapId
            if mapId ~= nil then
                local customSize = measure(mapId)
                local gSize = getGroundSize()

                if customSize ~= nil and gSize ~= nil then
                    if not reported[mapId] then
                        reported[mapId] = true
                        SoilLogger.info("[AIGuard] AI %s density map %s is %s px, ground-type map is %s px",
                            label, tostring(mapId), tostring(customSize), tostring(gSize))
                    end

                    if customSize ~= gSize then
                        table.remove(list, i)
                        removed = true
                        SoilLogger.warning("[AIGuard] Dropped the AI %s requirement on density map %s: the engine aborts the process on this mismatch",
                            label, tostring(mapId))
                    end
                elseif not reported[mapId] then
                    reported[mapId] = true
                    SoilLogger.warning("[AIGuard] Could not measure AI %s density map %s (custom=%s, ground=%s) - leaving it in place",
                        label, tostring(mapId), tostring(customSize), tostring(gSize))
                end
            end
        end

        return removed
    end

    local original = AIVehicleUtil.getAIAreaOfVehicle

    AIVehicleUtil.getAIAreaOfVehicle = function(vehicle, ...)
        local spec = vehicle ~= nil and vehicle.spec_aiImplement or nil
        if spec ~= nil then
            local strippedRequired   = stripMismatched(spec.requiredFruitTypes,   "required")
            local strippedProhibited = stripMismatched(spec.prohibitedFruitTypes, "prohibited")

            -- Only an already-built query needs rebuilding; an unbuilt one picks
            -- up the cleaned list on its first use.
            if (strippedRequired or strippedProhibited)
                and spec.fieldCropyQuery ~= nil
                and vehicle.updateFieldCropsQuery ~= nil then
                vehicle:updateFieldCropsQuery()
            end
        end

        return original(vehicle, ...)
    end

    self:register(AIVehicleUtil, "getAIAreaOfVehicle", original, "AIFruitRequirementGuard")
    SoilLogger.info("[AIGuard] AI fruit requirement guard installed on AIVehicleUtil.getAIAreaOfVehicle")
    return true
end

function HookManager:uninstallAll()
    -- No early return on `installed`: it turns true only when installAll finishes, but
    -- hooks register earlier (installFillUnitHookEarly, installSiloFillTypeHook, and every
    -- installer before an installAll that stopped midway). Those rows must still unwind.
    if not self.installed and #self.hooks == 0 and self._clientJoinListener == nil then return end

    for i = #self.hooks, 1, -1 do
        local hook = self.hooks[i]
        if hook.cleanup then
            -- One failing cleanup must not leave the rows below it wrapped.
            local okC, errC = pcall(hook.cleanup)
            if okC then
                SoilLogger.debug("Cleaned up: %s", hook.name or "?")
            else
                SoilLogger.warning("Cleanup failed for %s: %s", tostring(hook.name or "?"), tostring(errC))
            end
        elseif hook.target and hook.key and hook.original then
            hook.target[hook.key] = hook.original
            SoilLogger.debug("Restored original: %s", hook.name or hook.key)
        end
    end

    -- Remove the addModEventListener client-join listener
    if self._clientJoinListener then
        removeModEventListener(self._clientJoinListener)
        self._clientJoinListener = nil
    end
    self.hooks = {}
    self.installed = false
    SoilLogger.info("All hooks uninstalled")
end

--- Register a hook for later cleanup.
---@param target table The object containing the function
---@param key string The function key on the target
---@param original function The original function reference before hooking
---@param name string A human-readable name for logging
function HookManager:register(target, key, original, name)
    table.insert(self.hooks, {
        target = target,
        key = key,
        original = original,
        name = name or key
    })
end

-- =========================================================
-- SPRAY TYPE REGISTRATION: custom fill types
-- =========================================================
-- FS25 determines tank drain rate and visual spray effects (terrain overlay,
-- nozzle particles) from g_sprayTypeManager entries. Base-game types
-- (FERTILIZER, LIQUIDFERTILIZER, MANURE, LIME, etc.) are registered by the
-- map XML. Our custom types are NOT in any map XML, so FS25 falls back to
-- litersPerSecond=1 - ~300-400x higher than vanilla. This empties tanks
-- instantly and suppresses all spray visuals (FSDensityMapUtil.updateSprayArea
-- is a no-op with a nil spray type).
--
-- Fix: inherit litersPerSecond and sprayGroundType from the closest vanilla
-- equivalent, then call g_sprayTypeManager:addSprayType() for each custom type.
---@return nil
function HookManager:registerCustomSprayTypes()
    if not g_sprayTypeManager then
        if not self._loggedSprayNoSprayTypeManager then
            self._loggedSprayNoSprayTypeManager = true
            SoilLogger.warning("registerCustomSprayTypes: g_sprayTypeManager not available - skipping")
        end
        return
    end
    if not g_fillTypeManager then
        if not self._loggedSprayNoFillTypeManager then
            self._loggedSprayNoFillTypeManager = true
            SoilLogger.warning("registerCustomSprayTypes: g_fillTypeManager not available - skipping")
        end
        return
    end

    -- Borrow sprayGroundType from the vanilla base types (purely for visual ground marking).
    -- litersPerSecond is NOT borrowed from vanilla - we compute it directly from BASE_RATES.
    local liqType  = g_sprayTypeManager:getSprayTypeByName("LIQUIDFERTILIZER")
    local dryType  = g_sprayTypeManager:getSprayTypeByName("FERTILIZER")
    local limeType = g_sprayTypeManager:getSprayTypeByName("LIME")

    if not liqType and not dryType then
        if not self._loggedSprayNoVanillaTypes then
            self._loggedSprayNoVanillaTypes = true
            SoilLogger.warning("registerCustomSprayTypes: vanilla spray types not found - skipping")
        end
        return
    end

    local liquidLPS         = liqType and liqType.litersPerSecond or 0.0081  -- stored for info log only
    local liquidGroundType  = liqType and liqType.sprayGroundType or 1
    local solidLPS          = dryType and dryType.litersPerSecond or 0.0060  -- stored for info log only
    local solidGroundType   = dryType and dryType.sprayGroundType or 1
    -- LIQUIDLIME must use LIME's ground type so FSDensityMapUtil.updateSprayArea writes the
    -- "limed" state to the density map. Using LIQUIDFERTILIZER's ground type marks the field
    -- as "fertilized" only, leaving it unlimed from vanilla's perspective and reducing yield.
    local limeGroundType    = limeType and limeType.sprayGroundType or solidGroundType
    -- CD-12: the crop-protection ground state, borrowed from generic FUNGICIDE (which DOES
    -- have a vanilla entry). Blends must be given this explicitly -- see the branch below.
    local fungicideType     = g_sprayTypeManager:getSprayTypeByName("FUNGICIDE")
    local fungicideGroundType = (fungicideType and fungicideType.sprayGroundType) or liquidGroundType

    -- Direct rate-to-LPS conversion:  customLPS = customRate_L_ha / 36000
    --
    -- Derivation: effective L/ha = LPS × dt_s / (spd_m_s × w_m × dt_s / 10000)
    --                             = LPS × 10000 / (spd_m_s × w_m)
    -- Converting speed to km/h gives: eff_L_ha = LPS × 36000.
    -- Invert: LPS = eff_L_ha / 36000.
    --
    -- WHY NOT the old proportional formula?
    -- Old:   customLPS = liquidLPS × (customRate / liqBase)   where liqBase = 93.5 L/ha
    -- Bug:   vanilla liquidLPS=0.0081 actually drains at 0.0081×36000 = 291.6 L/ha,
    --        NOT 93.5 L/ha (that was a UI display number, not the real drain rate).
    -- Error: 291.6 / 93.5 = 3.12× - all custom types were consuming 3.12× too fast.
    -- Fix:   bypass vanilla's ratio entirely; compute LPS straight from the target rate.
    local baseRates = SoilConstants.SPRAYER_RATE.BASE_RATES
    local liqBase   = baseRates.LIQUIDFERTILIZER.value  -- used as fallback default only

    -- Liquid nitrogen / starter types → inherit visual from LIQUIDFERTILIZER
    -- NOTE: HERBICIDE must be here so it gets a custom LPS of 100/36000 L/s, matching
    -- INSECTICIDE and FUNGICIDE. Without it, vanilla's native HERBICIDE spray type is
    -- used (~291 L/ha effective rate vs the intended 100 L/ha), causing weed pressure
    -- to drain far too fast even with the daily cap in onHerbicideAppliedDirect (the
    -- cap drains its full budget in the very first metre of a pass, then repeats on
    -- subsequent game-day passes - issue #276 follow-up bug).
    -- LIQUIDMANURE, MANURE, DIGESTATE were previously omitted from this list, causing them to fall
    -- through to whatever vanilla spray type LPS the game uses (often very low or undefined).
    -- The result: wap.usage was tiny → nutrient gain and coverage nearly zero (issue #311).
    -- Fix: register all three with customLPS = BASE_RATE / 36000 so they drain at the calibrated rate.
    local liquidNames = { "UAN32", "UAN28", "ANHYDROUS", "STARTER", "LIQUIDLIME", "HERBICIDE", "INSECTICIDE", "FUNGICIDE", "PROPICONAZOLE", "AZOXYSTROBIN", "BOSCALID", "MANCOZEB", "METALAXYL", "TEBUCONAZOLE", "SULFUR", "COPPER_HYDROXIDE",
                          "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH",
                          "LIQUIDMANURE", "MANURE", "DIGESTATE" }
    SoilBlends.appendNames(liquidNames)   -- CD-12: the 28 tank mixes are liquids too
    -- Granular/solid types → inherit visual from FERTILIZER
    local solidNames  = { "UREA", "AMS", "AN", "MAP", "DAP", "POTASH", "POLIFOSKA",
                          "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE", "GYPSUM" }

    local registered = 0
    local skipped    = 0

    for _, name in ipairs(liquidNames) do
        if g_fillTypeManager:getFillTypeByName(name) then
            local customRate  = baseRates[name] and baseRates[name].value or liqBase
            local customLPS   = customRate / 36000   -- exact: LPS = target_L_ha / 36000
            local displayType = (name == "LIQUIDLIME") and "LIME" or "FERTILIZER"
            -- Preserve the native sprayGroundType for types that already have a vanilla entry
            -- (e.g. HERBICIDE, INSECTICIDE, FUNGICIDE). Overriding with liquidGroundType would
            -- replace the herbicide/insecticide ground state with the fertilizer ground state,
            -- breaking vanilla field-state tracking for any system that reads ground type.
            -- New custom types (UAN32, ANHYDROUS, etc.) have no existing entry → use liquidGroundType.
            -- LIQUIDLIME always uses limeGroundType to write the correct lime density-map state.
            local groundType
            if name == "LIQUIDLIME" then
                groundType = limeGroundType
            elseif SoilBlends.isBlend(name) then
                -- CD-12: PASSED EXPLICITLY, never left to the lookup below. A blend has no
                -- vanilla spray type, so it would fall through to liquidGroundType -- the
                -- FERTILISER ground state -- and spraying a tank mix would mark the field
                -- as fertilised in vanilla's density map.
                groundType = fungicideGroundType
            else
                local existingST = g_sprayTypeManager:getSprayTypeByName(name)
                groundType = (existingST and existingST.sprayGroundType) or liquidGroundType
            end
            SoilLogger.debug("SprayType [LIQ] %-20s  LPS=%.6f  rate=%.1f L/ha", name, customLPS, customRate)

            -- addSprayType is idempotent: if already registered it updates the entry
            g_sprayTypeManager:addSprayType(name, customLPS, displayType, groundType, false)
            registered = registered + 1
        else
            skipped = skipped + 1
        end
    end

    self:ensureProductTables()
    for _, name in ipairs(solidNames) do
        local ft = g_fillTypeManager:getFillTypeByName(name)
        if ft then
            -- RSF-F196 R1: a dry product's rate is stated in kg/ha, so it can only be
            -- interpreted through the product's density. A product whose density is
            -- unusable is RESOLVED BUT NOT REGISTERED, and its index is recorded in
            -- the refused table. Refusal is then a first-class fact read by name, not
            -- inferred from a zero: AI-1's entry condition is both dose fields being
            -- zero or nil, so a numeric refusal would be indistinguishable from an
            -- empty tank a helper should refill.
            -- Refuse only on a density that is PRESENT and nonsense. A nil or
            -- non-number massPerLiter is not a product defect: FillTypeDesc.lua:13
            -- and :71 mean the engine's loader always writes a number, over a
            -- schema default of 1 kg at :290, so nil is unreachable from real
            -- product data and only appears on an object that did not come through
            -- the loader. Refusing it would fire the gate on fixtures rather than
            -- on products, which is the same mistake as encoding an i18n shape the
            -- engine cannot produce.
            local declared = ft.massPerLiter
            local invalid = type(declared) == "number" and HookManager.densityOf(ft) == nil
            if invalid then
                self.refusedProducts[ft.index or -1] = "density"
                if not self._loggedRefusedDensity then self._loggedRefusedDensity = {} end
                if not self._loggedRefusedDensity[name] then
                    self._loggedRefusedDensity[name] = true
                    SoilLogger.warning(
                        "SprayType [DRY] %-20s REFUSED: no usable density (massPerLiter=%s)",
                        name, tostring(ft.massPerLiter))
                end
                skipped = skipped + 1
            else
                -- R1a/R6: a retry that finds a previously refused product now valid
                -- removes the refusal atomically, before registering it.
                if ft.index ~= nil then self.refusedProducts[ft.index] = nil end

                -- RSF-F196 C2: the public rate is KILOGRAMS per hectare and the engine
                -- drains LITRES, so the registered litres-per-second is the mass rate
                -- divided by the product's density. A hectare at 1.0x then drains
                -- exactly the configured mass (COMPOST at 0.60 kg/L draws 8,333 L/ha
                -- where it used to draw 5,000). The tank, the wire and the bill stay in
                -- litres; the four interpretation sites in SoilFertilitySystem and the
                -- HUD convert litres back to mass through HookManager.massEquivalent,
                -- so a full correct pass has the same agronomic consequence as before.
                -- densityOf is nil only on an object that never went through the loader
                -- (see the refusal above); that registers at factor 1, passthrough.
                local customRate = baseRates[name] and baseRates[name].value or (solidLPS * 36000)
                local kgPerLiter = HookManager.densityOf(ft) or 1
                local customLPS  = (customRate / kgPerLiter) / 36000
                SoilLogger.debug("SprayType [DRY] %-20s  LPS=%.6f  rate=%.1f kg/ha  density=%.3f kg/L  (%.0f L/ha)",
                    name, customLPS, customRate, kgPerLiter, customRate / kgPerLiter)

                g_sprayTypeManager:addSprayType(name, customLPS, "FERTILIZER", solidGroundType, false)
                registered = registered + 1
            end
        else
            skipped = skipped + 1
        end
    end

    -- LIQUIDLIME: fillTypes.xml uses sprayTypeStr="LIQUIDFERTILIZER" as a safe XML-load-time fallback,
    -- but that sets fillType.sprayTypeIndex to LIQUIDFERTILIZER's index (291.6 L/ha).
    -- Override it now so the vanilla sprayer uses our calibrated LIQUIDLIME spray type (374 L/ha,
    -- LIME ground state). addSprayType already wrote fillTypeIndexToSprayType[LIQUIDLIME] = ours,
    -- but the drain uses fillType.sprayTypeIndex, so we must patch that field too.
    local llFT = g_fillTypeManager:getFillTypeByName("LIQUIDLIME")
    local llST = g_sprayTypeManager:getSprayTypeByName("LIQUIDLIME")
    if llFT and llST then
        llFT.sprayTypeIndex = llST.index
        SoilLogger.debug("LIQUIDLIME: overrode sprayTypeIndex → %d (LPS=%.5f, ~%.0f L/ha)",
            llST.index, llST.litersPerSecond or 0, (llST.litersPerSecond or 0) * 36000)
    else
        if not self._loggedLiquidLimeOverrideFailed then
            self._loggedLiquidLimeOverrideFailed = true
            SoilLogger.warning("LIQUIDLIME spray type override failed: ft=%s st=%s", tostring(llFT), tostring(llST))
        end
    end

    if not self._loggedSprayTypeSummary then
        self._loggedSprayTypeSummary = true
        SoilLogger.info(
            "[OK] Custom spray types registered: %d types (direct LPS: vanilla ref liq=%.5f dry=%.5f, %d skipped)",
            registered, liquidLPS, solidLPS, skipped
        )
        SoilLogger.info("     Enable SoilDebug to see per-type LPS and rate values")
    end
    -- RSF-F196 V12/V12a: rebuild the identity catalogue on EVERY registration
    -- attempt, the dedi retry included (SoilFertilityManager calls this function
    -- again until it completes), so a fill type that resolved late is a product
    -- from the moment it exists. THIS IS THE ONLY PRODUCTION CALLER. Without it
    -- the catalogue stays empty and every custom product resolves as "not
    -- custom" at the external-fill charge, the purchase intercept and the backup
    -- refill, which is the regression #974 shipped: its benches all supplied the
    -- catalogue themselves, so none of them noticed that production never did.
    local catalogued = self:rebuildCustomProductCatalogue()
    SoilLogger.debug("[F196] identity catalogue: %d custom products resolved to an index", catalogued)
    -- RSF-F196 X1 / V12a: the price map is rebuilt on the same cadence as the
    -- catalogue, so a product that resolved late has its price the moment it
    -- exists (see rebuildCustomPriceMap). Completion is now honest about price:
    -- every name resolved AND every eligible resolved product priced. The brief's
    -- `_sprayTypesExhausted` is the mission-time timeout in _updateDeferredInit
    -- (#970), which warns once, keeps refusals and leaves this false; no flag.
    local priceComplete = self:rebuildCustomPriceMap()

    -- One-shot: the deferred loop calls this every tick until complete (see reapplyFillUnitPatch).
    -- Track whether all expected custom types registered (nil on dedi if fill types loaded late)
    self._sprayTypesComplete = (skipped == 0) and priceComplete
    if not self._sprayTypesComplete then
        if skipped > 0 then
            if not self._loggedSprayRetryNilTypes then
                self._loggedSprayRetryNilTypes = true
                SoilLogger.warning("[DeferredInit] %d fill types were nil - scheduling retry for dedi server timing", skipped)
            end
        else
            if not self._loggedSprayRetryPrice then
                self._loggedSprayRetryPrice = true
                SoilLogger.warning("[DeferredInit] every fill type resolved but a priced product carries an unusable price - scheduling retry")
            end
        end
    end
end

-- =========================================================
-- EFFECT TYPE REMAP: custom fill types → vanilla visuals
-- =========================================================
-- FS25 effect classes (FertilizerMotionPathEffect, ShaderPlaneEffect, etc.)
-- only have visual configurations for vanilla fill types that were present
-- when the vehicle or map XML was authored. Custom fill types (UREA, UAN32,
-- ANHYDROUS, etc.) have no such configuration, so the game logs "Could not
-- find motion path effect for settings" and shows no visual at all.
--
-- Root cause for sprayers: g_effectManager:setEffectTypeInfo stores the
-- custom fill type index on each effect object. Downstream lookups
-- (getSharedMotionPathEffect, shader parameter tables, etc.) find no entry
-- for the custom type and fail silently - effects never start.
--
-- Fix (two-layer):
--   PRIMARY: Wrap g_effectManager:setEffectTypeInfo to substitute custom
--   fill type indices with their vanilla visual equivalents before the index
--   is stored on any effect object. Every downstream system then sees only
--   vanilla types and works normally. Purely cosmetic - nutrient tracking
--   uses the real fill type index from the sprayer hook, not the effect.
--
--   BACKUP: Wrap g_motionPathEffectManager:getSharedMotionPathEffect so
--   that if a custom index somehow reaches it (e.g. set through a code path
--   that bypasses setEffectTypeInfo), we remap and retry before returning nil.
---@return boolean success
function HookManager:installEffectTypeHook()
    if not g_fillTypeManager then
        SoilLogger.warning("Effect type hook: g_fillTypeManager not available - skipping")
        return false
    end

    local fm = g_fillTypeManager
    local fertIdx = fm:getFillTypeIndexByName("FERTILIZER")
    local liqIdx  = fm:getFillTypeIndexByName("LIQUIDFERTILIZER")

    -- Store name lists so reapplyEffectTypeRemap() can populate missing entries after dedi retry.
    self._effectSolidNames  = { "UREA", "AMS", "AN", "MAP", "DAP", "POTASH", "POLIFOSKA",
                                "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE", "GYPSUM" }
    self._effectLiquidNames = { "UAN32", "UAN28", "ANHYDROUS", "STARTER", "LIQUIDLIME",
                                "HERBICIDE", "INSECTICIDE", "FUNGICIDE", "PROPICONAZOLE", "AZOXYSTROBIN", "BOSCALID", "MANCOZEB", "METALAXYL", "TEBUCONAZOLE", "SULFUR", "COPPER_HYDROXIDE",
                                "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH" }
    SoilBlends.appendNames(self._effectLiquidNames)   -- CD-12
    self._effectFertIdx = fertIdx
    self._effectLiqIdx  = liqIdx

    -- Build remap: customFillTypeIndex → vanillaFillTypeIndex
    -- Stored on self so reapplyEffectTypeRemap() can add entries to the same table
    -- that the closures below capture - no hook reinstall needed.
    local remap = {}
    self._effectTypeRemap = remap
    if fertIdx then
        for _, name in ipairs(self._effectSolidNames) do
            local idx = fm:getFillTypeIndexByName(name)
            if idx then remap[idx] = fertIdx end
        end
    end
    if liqIdx then
        for _, name in ipairs(self._effectLiquidNames) do
            local idx = fm:getFillTypeIndexByName(name)
            if idx then remap[idx] = liqIdx end
        end
    end

    if not next(remap) then
        SoilLogger.warning("Effect type hook: no custom fill types found - skipping")
        return false
    end

    local count = 0
    for _ in pairs(remap) do count = count + 1 end

    -- PRIMARY: hook g_effectManager:setEffectTypeInfo
    -- This fires before the fill type index is stored on the effect object,
    -- so all downstream lookups (FertilizerMotionPathEffect shared effect,
    -- ShaderPlaneEffect shader tables, etc.) only ever see vanilla types.
    if g_effectManager and type(g_effectManager.setEffectTypeInfo) == "function" then
        local origSetTypeInfo = g_effectManager.setEffectTypeInfo
        g_effectManager.setEffectTypeInfo = function(mgr, effects, fillType, ...)
            local mapped = (fillType ~= nil and remap[fillType]) or fillType
            return origSetTypeInfo(mgr, effects, mapped, ...)
        end
        self:registerCleanup("g_effectManager.setEffectTypeInfo", function()
            g_effectManager.setEffectTypeInfo = origSetTypeInfo
        end)
        SoilLogger.info("[OK] Effect type hook installed on g_effectManager.setEffectTypeInfo - %d custom fill types remapped", count)
    else
        SoilLogger.warning("Effect type hook: g_effectManager.setEffectTypeInfo not available - sprayer visuals may not show")
    end

    -- BACKUP: hook g_motionPathEffectManager:getSharedMotionPathEffect
    -- Handles any custom fill type index that bypasses setEffectTypeInfo and
    -- reaches the motion path lookup directly (e.g. via direct field writes).
    if g_motionPathEffectManager and
       type(g_motionPathEffectManager.getSharedMotionPathEffect) == "function" then
        local FILL_TYPE_FIELDS = { "fillTypeIndex", "fillType", "sprayTypeIndex", "currentFillType" }
        local origGetShared = g_motionPathEffectManager.getSharedMotionPathEffect
        g_motionPathEffectManager.getSharedMotionPathEffect = function(mgr, effectObj)
            local result = origGetShared(mgr, effectObj)
            if result ~= nil then return result end

            local fieldName, customIdx
            for _, fname in ipairs(FILL_TYPE_FIELDS) do
                local val = effectObj[fname]
                if val ~= nil and remap[val] then
                    fieldName = fname
                    customIdx = val
                    break
                end
            end
            if fieldName == nil then return nil end

            -- An error in the retry must not leave the vanilla index on the effect
            -- object: put the custom index back first, then raise the same error.
            local vanillaIdx = remap[customIdx]
            effectObj[fieldName] = vanillaIdx
            local ok, retried = pcall(origGetShared, mgr, effectObj)
            effectObj[fieldName] = customIdx
            if not ok then error(retried, 0) end
            return retried
        end
        self:registerCleanup("g_motionPathEffectManager.getSharedMotionPathEffect", function()
            g_motionPathEffectManager.getSharedMotionPathEffect = origGetShared
        end)
        SoilLogger.info("[OK] Effect type hook backup installed on g_motionPathEffectManager - %d custom fill types remapped", count)
    end

    -- RUNTIME CONSTANT REMAP: wrap Sprayer.onEndWorkAreaProcessing
    -- Pattern from THPFConfigurator: temporarily swap FillType and SprayType globals
    -- so that FillType.LIQUIDFERTILIZER == our custom fill type index for the duration
    -- of the call. Every vanilla runtime check inside (getIsSprayTypeActive,
    -- if fillType == FillType.LIQUIDFERTILIZER, etc.) transparently passes for our types.
    -- Restore originals immediately after. No persistent global state change.
    --
    -- Build inverseRemap: customFillTypeIndex → vanilla constant name (e.g. "LIQUIDFERTILIZER")
    local inverseRemap = {}
    for customIdx, vanillaIdx in pairs(remap) do
        local vanillaFT = fm:getFillTypeByIndex(vanillaIdx)
        if vanillaFT and vanillaFT.name then
            inverseRemap[customIdx] = vanillaFT.name
        end
    end

    local globalEnv = getfenv(0)

    if Sprayer and type(Sprayer.onEndWorkAreaProcessing) == "function" then
        local origOnEnd = Sprayer.onEndWorkAreaProcessing
        Sprayer.onEndWorkAreaProcessing = function(self, ...)
            local spec    = self.spec_sprayer
            local wap     = spec and spec.workAreaParameters
            local sprayFT = wap and wap.sprayFillType
            local vName   = sprayFT and inverseRemap[sprayFT]

            if not vName then
                return origOnEnd(self, ...)
            end

            -- Build both swapped tables before either global changes, so an error
            -- here cannot leave one global swapped.
            -- FillType copy: FillType.LIQUIDFERTILIZER → our custom index
            local origFT = globalEnv.FillType
            local newFT  = {}
            for k, v in pairs(origFT) do newFT[k] = v end
            newFT[vName] = sprayFT

            -- SprayType copy: SprayType.LIQUIDFERTILIZER → our custom spray type index
            local origST    = globalEnv.SprayType
            local customSTD = g_sprayTypeManager and g_sprayTypeManager:getSprayTypeByFillTypeIndex(sprayFT)
            local newST     = nil
            if customSTD then
                newST = {}
                for k, v in pairs(origST) do newST[k] = v end
                newST[vName] = customSTD.index
            end

            globalEnv.FillType = newFT
            if newST then globalEnv.SprayType = newST end

            -- An error in the original must not leave the globals swapped for the
            -- session: restore both, then raise the same error for the caller.
            local ok, err = pcall(origOnEnd, self, ...)

            globalEnv.FillType = origFT
            if newST then globalEnv.SprayType = origST end
            if not ok then error(err, 0) end
        end
        self:registerCleanup("Sprayer.onEndWorkAreaProcessing (constant remap)", function()
            Sprayer.onEndWorkAreaProcessing = origOnEnd
        end)
        SoilLogger.info("[OK] Sprayer.onEndWorkAreaProcessing wrapped with runtime constant remap")
    end

    return true
end

-- =========================================================
-- SPRAY TYPE EFFECTS INJECTION: custom fill types → sprayType.fillTypes
-- =========================================================
-- Sprayer:getIsSprayTypeActive(sprayType) checks whether the vehicle's current
-- fill type matches any name in sprayType.fillTypes (the list from the vehicle XML,
-- e.g. {"FERTILIZER"} or {"LIQUIDFERTILIZER"}). Only when it matches does FS25 call
-- g_effectManager:setEffectTypeInfo(sprayType.effects, fillType) and startEffects -
-- giving the spreading/spraying visual for that sprayType slot.
--
-- Because no vanilla or mod vehicle XML lists our custom fill type names (UREA, UAN32,
-- etc.), getIsSprayTypeActive always returns false for them → getActiveSprayType()
-- returns nil → sprayType.effects never starts → NO visual, even though the base
-- spec.effects fallback is usually empty on modern FS25 vehicles.
--
-- Fix (two-part):
--   1. Retroactively patch every loaded vehicle: for each sprayType entry whose
--      fillTypes list contains "FERTILIZER", also add our solid custom names;
--      likewise for "LIQUIDFERTILIZER" and our liquid names.
--   2. Hook Sprayer.onLoad (fires when any vehicle is loaded) to apply the same
--      injection to newly bought/spawned vehicles going forward.
---@return boolean success
function HookManager:installSprayTypeEffectsHook()
    -- Solid custom types visually match FERTILIZER spreading
    local solidNames  = { "UREA", "AMS", "AN", "MAP", "DAP", "POTASH", "POLIFOSKA",
                          "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE", "GYPSUM" }
    -- Liquid custom types visually match LIQUIDFERTILIZER spraying.
    -- HERBICIDE, INSECTICIDE, FUNGICIDE are included so they get injected into LIQUIDFERTILIZER
    -- slots (Pass 1), giving full-boom coverage on fertilizer sprayers. They are preserved in
    -- vanillaNames so Pass 2 does NOT strip them from their dedicated crop-protection slots.
    -- Their visual effects are managed by vanilla updateSprayerEffects (not our custom path).
    -- NOTE: LIQUIDMANURE / MANURE / DIGESTATE are intentionally absent here. They spread via
    -- the game's native slurry/manure systems, not the sprayer effect path - registerCustomSprayTypes
    -- only calibrates their drain rate (issue #311). Do not add them to this effects list.
    local liquidNames = { "UAN32", "UAN28", "ANHYDROUS", "STARTER", "LIQUIDLIME",
                          "HERBICIDE", "INSECTICIDE", "FUNGICIDE", "PROPICONAZOLE", "AZOXYSTROBIN", "BOSCALID", "MANCOZEB", "METALAXYL", "TEBUCONAZOLE", "SULFUR", "COPPER_HYDROXIDE",
                          "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH" }
    SoilBlends.appendNames(liquidNames)   -- CD-12

    -- Build name-lookup sets for fast membership tests
    local liquidNameSet = {}
    local solidNameSet  = {}
    for _, n in ipairs(liquidNames) do liquidNameSet[string.upper(n)] = true end
    for _, n in ipairs(solidNames)  do solidNameSet[string.upper(n)]  = true end

    -- Pass 2 must NOT strip these names from a slot of their own.
    -- HERBICIDE is a base-game spray type. INSECTICIDE and FUNGICIDE are Soil's own fill
    -- types (fillTypes.xml), not base-game ones, so only a mod sprayer can give them a slot of
    -- their own. Stripping a name empties its slot → getActiveSprayType()
    -- returns nil → vanilla starts no slot effects → no spray visual.
    local vanillaNames = { HERBICIDE = true, INSECTICIDE = true, FUNGICIDE = true }

    -- Shared helper: walk a vehicle's sprayType entries and inject our names.
    --
    -- getIsSprayTypeActive is name-based (iterates sprayType.fillTypes, compares by
    -- getFillTypeIndexByName). getActiveSprayType returns the FIRST matching slot.
    -- For vanilla fill types like HERBICIDE that have their own dedicated slot
    -- (center-nozzle-only), that slot is found before the LIQUIDFERTILIZER slot →
    -- only center nozzle sprays.
    --
    -- Fix (two passes):
    --   Pass 1 - add custom names to LIQUIDFERTILIZER / FERTILIZER slots (existing logic).
    --   Pass 2 - remove those same names from any slot that does NOT have LIQUIDFERTILIZER
    --            or FERTILIZER as its base. This leaves only the full-boom slot as a
    --            valid match, so getActiveSprayType finds the correct slot first.
    -- Fill types the game's FERTILIZER / LIQUIDFERTILIZER categories list right now, as
    -- upper-case names. The name lists above are only the floor: a fill type that another
    -- mod (or fillTypes.xml) puts in a category, and that no list names, still needs a
    -- spray type, or getActiveSprayType() returns nil for it and nothing is applied.
    -- Resolved on every call, so a type registered late is seen. MANURE, LIQUIDMANURE,
    -- DIGESTATE and LIME keep their own spreaders and spray types and are never injected.
    local neverInject = { MANURE = true, LIQUIDMANURE = true, DIGESTATE = true, LIME = true }
    local function categoryNames(categoryName)
        local out = {}
        local fm = g_fillTypeManager
        if not fm then return out end
        local ok, names = pcall(fm.getFillTypeNamesByCategoryNamesList, fm, { categoryName })
        if not ok or type(names) ~= "table" then return out end
        for _, name in ipairs(names) do
            local upper = string.upper(tostring(name))
            if not neverInject[upper] then out[#out + 1] = upper end
        end
        return out
    end

    local function patchVehicleSprayTypes(vehicle)
        local spec = vehicle.spec_sprayer
        if not spec or not spec.sprayTypes then return end
        local catSolid  = categoryNames("FERTILIZER")
        local catLiquid = categoryNames("LIQUIDFERTILIZER")
        -- A category type this vehicle lists in a slot of its own (no FERTILIZER or
        -- LIQUIDFERTILIZER base) keeps that slot: injecting it into the boom slot as well
        -- would let slot order pick the nozzle layout (the Pass 2 problem).
        local ownSlot = {}
        for _, st in ipairs(spec.sprayTypes) do
            if st.fillTypes then
                local base = false
                for _, name in ipairs(st.fillTypes) do
                    local upper = string.upper(name)
                    if upper == "FERTILIZER" or upper == "LIQUIDFERTILIZER" then base = true end
                end
                if not base then
                    for _, name in ipairs(st.fillTypes) do ownSlot[string.upper(name)] = true end
                end
            end
        end

        -- Pass 1: inject our custom names into the base fertilizer slots
        for _, st in ipairs(spec.sprayTypes) do
            if st.fillTypes then
                local hasFert    = false
                local hasLiqFert = false

                for _, name in ipairs(st.fillTypes) do
                    local upper = string.upper(name)
                    if upper == "FERTILIZER"        then hasFert    = true end
                    if upper == "LIQUIDFERTILIZER"  then hasLiqFert = true end
                end

                local existing = {}
                for _, name in ipairs(st.fillTypes) do
                    existing[string.upper(name)] = true
                end

                if hasFert then
                    for _, list in ipairs({ solidNames, catSolid }) do
                        for _, name in ipairs(list) do
                            if not existing[name] and not (list == catSolid and ownSlot[name]) then
                                table.insert(st.fillTypes, name)
                                existing[name] = true
                            end
                        end
                    end
                end

                if hasLiqFert then
                    for _, list in ipairs({ liquidNames, catLiquid }) do
                        for _, name in ipairs(list) do
                            if not existing[name] and not (list == catLiquid and ownSlot[name]) then
                                table.insert(st.fillTypes, name)
                                existing[name] = true
                            end
                        end
                    end
                end
            end
        end

        -- Pass 2: strip our names from any slot that lacks a base fertilizer type.
        -- Without this, a HERBICIDE slot (center-only nozzle config), or a mod sprayer's own
        -- INSECTICIDE/FUNGICIDE slot, is found first by getActiveSprayType and overrides the
        -- full-boom LIQUIDFERTILIZER slot we patched in Pass 1.
        for _, st in ipairs(spec.sprayTypes) do
            if st.fillTypes then
                local hasFert    = false
                local hasLiqFert = false
                for _, name in ipairs(st.fillTypes) do
                    local upper = string.upper(name)
                    if upper == "FERTILIZER"       then hasFert    = true end
                    if upper == "LIQUIDFERTILIZER" then hasLiqFert = true end
                end
                if not hasFert and not hasLiqFert then
                    for i = #st.fillTypes, 1, -1 do
                        local upper = string.upper(st.fillTypes[i])
                        -- Don't strip vanilla fill type names - only strip our custom injected names
                        if not vanillaNames[upper] and (liquidNameSet[upper] or solidNameSet[upper]) then
                            table.remove(st.fillTypes, i)
                        end
                    end
                end
            end
        end
    end

    -- Part 1: retroactively patch all vehicles already in memory
    local function patchLoadedVehicles()
        local vehicleSystem = g_currentMission and g_currentMission.vehicleSystem
        local count = 0
        if vehicleSystem and vehicleSystem.vehicles then
            for _, vehicle in pairs(vehicleSystem.vehicles) do
                patchVehicleSprayTypes(vehicle)
                count = count + 1
            end
        end
        return count
    end
    local patched = patchLoadedVehicles()

    -- Part 1b: a fill type put into the FERTILIZER or LIQUIDFERTILIZER category after this
    -- hook ran (a late-loading mod) reaches the vehicles already loaded.
    if FillTypeManager and type(FillTypeManager.addFillTypeToCategory) == "function" then
        local origAdd = FillTypeManager.addFillTypeToCategory
        -- Not Utils.appendedFunction: the engine reads the return value (FillTypeManager.lua:158,
        -- `if self:addFillTypeToCategory(...) then`), so it must come through.
        FillTypeManager.addFillTypeToCategory = function(fmSelf, fillTypeIndex, categoryIndex, ...)
            local result = origAdd(fmSelf, fillTypeIndex, categoryIndex, ...)
            local cat = fmSelf and fmSelf.categories and fmSelf.categories[categoryIndex]
            if result and (cat == "FERTILIZER" or cat == "LIQUIDFERTILIZER") then
                local ok, err = pcall(patchLoadedVehicles)
                if not ok then
                    SoilLogger.warning("SprayTypeEffects: late category patch failed: %s", tostring(err))
                end
            end
            return result
        end
        self:register(FillTypeManager, "addFillTypeToCategory", origAdd, "FillTypeManager.addFillTypeToCategory (sprayType effects)")
    end

    -- Part 2: hook Sprayer.onLoad so future vehicles get the same treatment.
    -- onLoad fires after the vehicle XML is fully parsed but before the vehicle
    -- enters the world, so sprayType.fillTypes is already populated at this point.
    if not Sprayer or type(Sprayer.onLoad) ~= "function" then
        SoilLogger.warning("SprayTypeEffects hook: Sprayer.onLoad not available - new vehicles won't be patched")
    else
        local original = Sprayer.onLoad
        Sprayer.onLoad = Utils.appendedFunction(original, function(sprayerSelf, savegame)
            patchVehicleSprayTypes(sprayerSelf)
        end)
        self:register(Sprayer, "onLoad", original, "Sprayer.onLoad (sprayType effects)")
    end

    SoilLogger.info("[OK] SprayType effects hook installed - %d vehicles patched retroactively", patched)
    return true
end

-- =========================================================
-- POST-INSTALL: Force-refresh sprayer effects on loaded vehicles
-- =========================================================
-- After our deferred hooks install, vehicles that were loaded before
-- registerCustomSprayTypes ran will have workAreaParameters.sprayType = nil
-- (because getSprayTypeIndexByFillTypeIndex returned nil at vehicle-load time
-- before our custom types were registered). Their effects also have a stale
-- lastEffectsState that prevents re-evaluation.
--
-- Fix: iterate all loaded vehicles, reset lastEffectsState to nil so the
-- next updateSprayerEffects call sees a state change, then call it with
-- force=true to immediately re-resolve the sprayType and restart effects.
-- This is purely cosmetic and safe to call at any time post-load.
---@return nil
function HookManager:refreshAllSprayerEffects()
    local vehicleSystem = g_currentMission and g_currentMission.vehicleSystem
    if not vehicleSystem or not vehicleSystem.vehicles then
        SoilLogger.debug("refreshAllSprayerEffects: vehicleSystem not available, skipping")
        return
    end

    local refreshed = 0
    for _, vehicle in pairs(vehicleSystem.vehicles) do
        local spec = vehicle.spec_sprayer
        if spec then
            -- Re-resolve sprayType from the current fillType now that our custom
            -- types are registered in SprayTypeManager.
            local wap = spec.workAreaParameters
            if wap and wap.sprayFillType and wap.sprayFillType > 0 then
                wap.sprayType = g_sprayTypeManager:getSprayTypeIndexByFillTypeIndex(wap.sprayFillType)
            end

            -- Reset lastEffectsState so updateSprayerEffects sees a change and
            -- re-calls setEffectTypeInfo with the now-remapped fill type.
            spec.lastEffectsState = nil

            -- Call updateSprayerEffects(force=true) if the method exists on this vehicle.
            if type(vehicle.updateSprayerEffects) == "function" then
                local ok, err = pcall(vehicle.updateSprayerEffects, vehicle, true)
                if not ok then
                    SoilLogger.debug("refreshAllSprayerEffects: updateSprayerEffects failed on vehicle %s: %s",
                        tostring(vehicle.configFileName or "?"), tostring(err))
                end
            end

            refreshed = refreshed + 1
        end
    end

    if refreshed > 0 then
        SoilLogger.info("[OK] Refreshed sprayer effects on %d loaded vehicle(s)", refreshed)
    end
end

-- =========================================================
-- DENSITY MAP SPRAY HOOK: remap custom spray type indices
-- =========================================================
-- FSDensityMapUtil.updateSprayArea is a native C++ function. It has its own
-- internal spray type table loaded at map init from maps_sprayTypes.xml and
-- only recognises the vanilla indices (FERTILIZER=1, HERBICIDE=2, LIME=3,
-- etc.). When wap.sprayType is one of our custom Lua-registered indices
-- (8, 9, 10 ...) the C++ call silently writes nothing to the density map -
-- no ground colour change after application (fertilizer/herbicide visual).
--
-- Root cause: Sprayer.processSprayerArea is registered via
-- SpecializationUtil.registerFunction, which COPIES the function reference
-- into each vehicle type at registration time. Class-level replacement of
-- Sprayer.processSprayerArea after vehicles are loaded never reaches existing
-- vehicle instances - they already have the old reference baked in.
--
-- Fix: hook Sprayer.onStartWorkAreaProcessing instead. This is registered via
-- SpecializationUtil.registerEventListener, which looks up the function on the
-- Sprayer class dynamically at each event fire. Our Utils.appendedFunction
-- replacement therefore reaches ALL vehicles (existing and newly spawned).
-- After the original sets wap.sprayType to our custom index, we remap it to
-- the vanilla equivalent. processSprayerArea then calls updateSprayArea with a
-- known C++ spray type index → ground density map writes correctly.
-- wap.sprayFillType (real fill type used by our nutrient hooks) is never touched.
---@return boolean success
function HookManager:installDensityMapSprayHook()
    if not Sprayer or type(Sprayer.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("DensityMap spray hook: Sprayer.onStartWorkAreaProcessing not available - skipping")
        return false
    end
    if not g_sprayTypeManager or not g_fillTypeManager then
        SoilLogger.warning("DensityMap spray hook: managers not available - skipping")
        return false
    end

    local liqST  = g_sprayTypeManager:getSprayTypeByName("LIQUIDFERTILIZER")
    local dryST  = g_sprayTypeManager:getSprayTypeByName("FERTILIZER")
    local limeST = g_sprayTypeManager:getSprayTypeByName("LIME")

    if not liqST and not dryST then
        SoilLogger.warning("DensityMap spray hook: vanilla spray types not found - skipping")
        return false
    end

    local liqIdx  = liqST  and liqST.index
    local dryIdx  = dryST  and dryST.index
    local limeIdx = limeST and limeST.index

    -- Build remap: customSprayTypeIndex → vanillaSprayTypeIndex
    -- LIQUIDLIME is excluded from liquidNames here - it must remap to LIME (not LIQUIDFERTILIZER)
    -- so FSDensityMapUtil.updateSprayArea writes the lime ground state, not the fertilizer state.
    -- HERBICIDE is excluded - it must keep its native HERBICIDE spray type for weed density map.
    local liquidNames = { "UAN32", "UAN28", "ANHYDROUS", "STARTER",
                          "INSECTICIDE", "FUNGICIDE", "PROPICONAZOLE", "AZOXYSTROBIN", "BOSCALID", "MANCOZEB", "METALAXYL", "TEBUCONAZOLE", "SULFUR", "COPPER_HYDROXIDE",
                          "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH" }
    -- CD-12: THE DENSITY-MAP SPRAY-TYPE REMAP. Omitting a name here means updateSprayArea
    -- gets an unrecognised index, writes nothing, and changedArea stays 0 -- the blend
    -- would spray, drain and cost money while never touching ground state.
    SoilBlends.appendNames(liquidNames)
    local solidNames  = { "UREA", "AMS", "AN", "MAP", "DAP", "POTASH", "POLIFOSKA",
                          "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE", "GYPSUM" }
    -- LIQUIDLIME must remap to LIME so FSDensityMapUtil writes the lime ground state
    local limeNames   = { "LIQUIDLIME" }

    local remap = {}
    if liqIdx then
        for _, name in ipairs(liquidNames) do
            local st = g_sprayTypeManager:getSprayTypeByName(name)
            if st then remap[st.index] = liqIdx end
        end
    end
    if dryIdx then
        for _, name in ipairs(solidNames) do
            local st = g_sprayTypeManager:getSprayTypeByName(name)
            if st then remap[st.index] = dryIdx end
        end
    end
    if limeIdx then
        for _, name in ipairs(limeNames) do
            local st = g_sprayTypeManager:getSprayTypeByName(name)
            if st then remap[st.index] = limeIdx end
        end
    end

    if not next(remap) then
        SoilLogger.warning("DensityMap spray hook: no custom spray types found after registration - skipping")
        return false
    end

    local count = 0
    for _ in pairs(remap) do count = count + 1 end

    -- MUST use appendedFunction (not prependedFunction) - fix for issue #415 (section control).
    --
    -- WHY APPEND:
    --   onStartWorkAreaProcessing (original) sets wap.sprayType = getSprayTypeIndexByFillTypeIndex(fillType).
    --   A prepended hook runs BEFORE the original, so the original's assignment overwrites the remap every
    --   frame. processSprayerArea then calls FSDensityMapUtil.updateSprayArea with our custom index, which
    --   C++ doesn't recognise → silently writes nothing → returns changedArea=0 always → PF's inside-field
    --   section control (which reads changedArea to detect already-treated areas) gets no signal → sections
    --   stay open over fertilised soil while moving.
    --
    --   With APPEND the remap runs AFTER the original sets wap.sprayType. processSprayerArea receives the
    --   vanilla index → updateSprayArea writes the density map correctly → changedArea reflects actual soil
    --   state → overlap-prevention section control works while moving (fix for Tomi89's Discord report).
    --
    -- WHY THIS IS SAFE FOR TANK DRAIN:
    --   getSprayerUsage(fillType, dt) uses the fill type (not wap.sprayType) to look up LPS from
    --   g_sprayTypeManager. Our custom fill types are registered there with their correct application
    --   rates, so tank drain is unaffected by what wap.sprayType contains.
    local original = Sprayer.onStartWorkAreaProcessing
    Sprayer.onStartWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(sprayerSelf, dt)
            local spec = sprayerSelf.spec_sprayer
            local wap  = spec and spec.workAreaParameters
            if not wap then return end

            if wap.sprayType then
                local vanillaIdx = remap[wap.sprayType]
                if vanillaIdx then
                    wap.sprayType = vanillaIdx
                end
            end
        end
    )
    self:register(Sprayer, "onStartWorkAreaProcessing", original,
        "Sprayer.onStartWorkAreaProcessing (density map sprayType remap)")

    SoilLogger.info("[OK] DensityMap spray hook installed on onStartWorkAreaProcessing (APPEND) - %d custom spray types remapped to vanilla for C++ density map call; section control overlap fix active", count)
    return true
end

--- [#1192] True when soybean or pea stands at this world point: NExempt.isStanding on the
--- fruit and growth state the engine reads there (FSDensityMapUtil.getFruitTypeIndexAtWorldPos
--- returns both). Smart Sensor, variable rate and See and Spray's nutrient pass call it at
--- their own point (a section's centre, a nozzle's read point), never at the field centre,
--- so a boom across two crops or a half-cut field is judged point by point. Bare ground,
--- an unknown fruit or a failed read is false: the tool keeps its normal rule.
---@param x number world x
---@param z number world z
---@return boolean
function HookManager.nExemptAtWorld(x, z)
    if type(x) ~= "number" or type(z) ~= "number" or NExempt == nil then return false end
    if FSDensityMapUtil == nil or type(FSDensityMapUtil.getFruitTypeIndexAtWorldPos) ~= "function"
        or g_fruitTypeManager == nil or type(g_fruitTypeManager.getFruitTypeByIndex) ~= "function" then
        return false
    end
    local ok, fruitIndex, growthState = pcall(FSDensityMapUtil.getFruitTypeIndexAtWorldPos, x, z)
    if not ok or fruitIndex == nil then return false end
    return NExempt.isStanding(g_fruitTypeManager:getFruitTypeByIndex(fruitIndex), growthState)
end

-- =========================================================
-- SMART SOIL SENSOR: per-section spray suppression
-- =========================================================
-- Appended to Sprayer.onStartWorkAreaProcessing (after the density map remap).
-- For each VWW section that VWW marked active, checks SF soil data at that
-- section's world position. If the product loaded is not needed at that spot
-- (pest=0, disease=0, K≥target, or P≥target) the section is temporarily set
-- to isActive=false. VWW resets it on the next tick - no persistent corruption.
--
function HookManager:installSectionControlHook()
    if not Sprayer or type(Sprayer.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("[SectionSensor] Sprayer.onStartWorkAreaProcessing not found - skipping")
        return false
    end

    -- Build fill-type lookup tables from Constants at install time.
    -- These are constant for the session, so we pre-compute once.
    local pestFillTypes    = {}   -- ftName → true  (insecticides)
    local diseaseFillTypes = {}   -- ftName → true  (fungicides)
    local kOnlyFillTypes   = {}   -- ftName → true  (K dominant, P=0)
    local pDomFillTypes    = {}   -- ftName → true  (P dominant, K=0)
    local nDomFillTypes    = {}   -- ftName → true  (N only, P=0 K=0)

    local pp = SoilConstants.PEST_PRESSURE
    if pp and pp.INSECTICIDE_TYPES then
        for name, _ in pairs(pp.INSECTICIDE_TYPES) do pestFillTypes[name] = true end
    end
    local dp = SoilConstants.DISEASE_PRESSURE
    if dp and dp.FUNGICIDE_TYPES then
        for name, _ in pairs(dp.FUNGICIDE_TYPES) do diseaseFillTypes[name] = true end
    end
    local profs = SoilConstants.FERTILIZER_PROFILES
    if profs then
        for name, prof in pairs(profs) do
            local n = prof.N or 0
            local p = prof.P or 0
            local k = prof.K or 0
            if k > 0 and p == 0 then kOnlyFillTypes[name] = true end
            if p > 0 and k == 0 then pDomFillTypes[name]  = true end
            if n > 0 and p == 0 and k == 0 then nDomFillTypes[name] = true end
        end
    end

    local NUTRIENT_TARGET = SoilSensorManager and SoilSensorManager.NUTRIENT_TARGET or 70
    local hookMgrRef = self

    local origStart = Sprayer.onStartWorkAreaProcessing
    Sprayer.onStartWorkAreaProcessing = Utils.appendedFunction(
        Sprayer.onStartWorkAreaProcessing,
        function(sprayerSelf, dt)
            -- Gate 1: SF must be initialised
            local sfm = g_SoilFertilityManager
            if not sfm or not sfm.sensorManager or not sfm.soilSystem then return end
            if HookManager.modSwitchedOff() then return end
            -- [SF-73] one physical rate serves a target cycle's whole accepted width:
            -- no late section shut-off may change the result after the plan is fixed
            local sf73TA = hookMgrRef:getTargetApplication()
            if sf73TA ~= nil and sf73TA:isTargetCycle(sprayerSelf) then return end

            -- Field Boundary Enforcement + Overlap Prevention:
            -- (1) Suppress boom sections whose outer tip extends outside the current field.
            -- (2) Suppress boom sections whose outer tip (or the boom-line centre for the
            --     center section) is in a cell sprayed on an earlier pass - same rule as
            --     overlap prevention (HookManager.isCellSprayedEarlier), so the current
            --     pass does not switch off its own sections.
            -- Independent of Smart Sensor - applies to every fill type when enabled.
            if sfm.settings and sfm.settings.fieldBoundaryControl then
                local vwwBE = sprayerSelf.spec_variableWorkWidth
                if vwwBE and vwwBE.sections and #vwwBE.sections > 0 then
                    -- Use preserver-cached root position (avoids redundant getWorldTranslation)
                    local rx = sprayerSelf._sfRootX
                    local rz = sprayerSelf._sfRootZ
                    if rx then
                        local vehicleFieldId = hookMgrRef:getFieldIdAtWorldPosition(rx, rz)
                        local tips = sprayerSelf._sfSectionTip

                        -- Pre-fetch overlap state for this field
                        local soilSysRef   = sfm.soilSystem
                        local fieldDataRef = soilSysRef and soilSysRef.fieldData
                        local fieldEntry   = (fieldDataRef and vehicleFieldId and vehicleFieldId > 0)
                                            and fieldDataRef[vehicleFieldId] or nil

                        -- #1145: a product switch must clear this field's stale overlap
                        -- record before the suppression loop below reads it. The ordinary
                        -- product-change reset (SoilFertilitySystem's #442 clear, inside
                        -- trackSprayerCoverage) only fires once a tick actually sprays
                        -- (liters > 0) - but once the previous product finished covering
                        -- the field, the suppression loop below blocks every section on
                        -- the new product's very first tick too, so liters stays 0 and
                        -- that reset never gets the chance to fire: a deadlock with no way
                        -- out until day change or plowing. Running the same clear here,
                        -- keyed on the pending fill type alone, breaks it. wap is already
                        -- populated at this point - this hook runs appended AFTER the
                        -- vanilla onStartWorkAreaProcessing (Utils.appendedFunction runs
                        -- oldFunc then newFunc), the same assumption Gate 4 below relies on.
                        if soilSysRef and fieldEntry
                           and type(soilSysRef.clearOverlapOnProductChange) == "function" then
                            local specEarly  = sprayerSelf.spec_sprayer
                            local wapEarly   = specEarly and specEarly.workAreaParameters
                            local ftIdxEarly = wapEarly and wapEarly.sprayFillType
                            local ftEarly    = ftIdxEarly and ftIdxEarly > 0 and g_fillTypeManager
                                               and g_fillTypeManager:getFillTypeByIndex(ftIdxEarly)
                            if ftEarly then
                                soilSysRef:clearOverlapOnProductChange(vehicleFieldId, ftEarly.name)
                            end
                        end

                        -- MAINTENANCE row 234: the overlap record, not the 10 m cells.
                        local overlapRecord = fieldEntry and fieldEntry.sessionOverlapOdo or nil
                        local graceM       = sprayerSelf._sfOverlapGraceM
                                             or (SoilConstants.ZONE and SoilConstants.ZONE.OVERLAP_GRACE_M or 15)

                        for i, section in ipairs(vwwBE.sections) do
                            if section.isActive then
                                -- Determine position to check:
                                -- Non-center sections use the cached outer tip.
                                -- Center section uses the boom-line centre (no tip node);
                                -- the root sits ahead of the boom.
                                local sx, sz
                                if section.isCenter then
                                    sx = sprayerSelf._sfBoomCentreX or rx
                                    sz = sprayerSelf._sfBoomCentreZ or rz
                                else
                                    local tip = tips and tips[i]
                                    if tip then
                                        sx = tip[1]
                                        sz = tip[2]
                                    end
                                end

                                if sx then
                                    -- (1) Boundary: non-center tip must be in the same field.
                                    --     Center section is always on the vehicle root - skip.
                                    if not section.isCenter then
                                        local fid = hookMgrRef:getFieldIdAtWorldPosition(sx, sz)
                                        if not fid or fid <= 0 or
                                           (vehicleFieldId and vehicleFieldId > 0 and fid ~= vehicleFieldId) then
                                            section.isActive = false
                                            if not sprayerSelf._sfSuppressedSections then sprayerSelf._sfSuppressedSections = {} end
                                            sprayerSelf._sfSuppressedSections[i] = true
                                        end
                                    end

                                    -- (2) Overlap: ground sprayed on an earlier pass.
                                    if section.isActive and overlapRecord then
                                        if HookManager.isOverlapCellSprayedEarlier(fieldEntry, sx, sz, sprayerSelf, graceM) then
                                            section.isActive = false
                                            if not sprayerSelf._sfSuppressedSections then sprayerSelf._sfSuppressedSections = {} end
                                            sprayerSelf._sfSuppressedSections[i] = true
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end

            -- Gate 2: skip if admin has disabled Smart Sensor globally
            if sfm.settings and sfm.settings.smartSensorEnabled == false then return end

            local sensorMgr = sfm.sensorManager

            -- Gate 3: vehicle must have VWW sections
            local vww = sprayerSelf.spec_variableWorkWidth
            if not vww or not vww.sections or #vww.sections == 0 then return end

            -- Gate 4: read fill type from wap (set by the original onStartWorkAreaProcessing)
            local spec = sprayerSelf.spec_sprayer
            local wap  = spec and spec.workAreaParameters
            if not wap then return end

            local fillTypeIndex = wap.sprayFillType
            if not fillTypeIndex or fillTypeIndex == 0 then return end

            local ft = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
            if not ft then return end

            local vehicleId = sprayerSelf.id

            -- Classify the fill type
            local isPest    = pestFillTypes[ft.name]    == true
            local isDisease = diseaseFillTypes[ft.name] == true
            local isKOnly   = kOnlyFillTypes[ft.name]   == true
            local isPDom    = pDomFillTypes[ft.name]    == true
            local isNDom    = nDomFillTypes[ft.name]    == true

            if not isPest and not isDisease and not isKOnly and not isPDom and not isNDom then return end

            -- Check which sensors are active for this vehicle
            local pestOn     = isPest                          and sensorMgr:isPestEnabled(vehicleId)
            local diseaseOn  = isDisease                       and sensorMgr:isDiseaseEnabled(vehicleId)
            local nutrientOn = (isKOnly or isPDom or isNDom)  and sensorMgr:isNutrientEnabled(vehicleId)

            if not pestOn and not diseaseOn and not nutrientOn then return end

            -- Use preserver-cached root position (computed once before all hooks)
            local rootX = sprayerSelf._sfRootX
            local rootZ = sprayerSelf._sfRootZ
            if not rootX then return end

            local soilSys = sfm.soilSystem
            -- MAINTENANCE row 232: the ground under each section, not halfway to its tip.
            local samples = hookMgrRef:sectionSamplePoints(sprayerSelf)

            for i, section in ipairs(vww.sections) do
                -- Center sections CAN be suppressed: getIsWorkAreaActive() checks workArea.sectionIndex
                -- → section.isActive for all sections including center.
                -- installSectionStatePreserver() restores isActive for all sections after work areas process.
                if section.isActive then
                    -- "That section's world position": the section's own centre on the boom
                    -- line (the boom-line centre for a section with no known ground).
                    local here = samples[i][1]
                    local sx, sz = here.x, here.z

                    local fieldId = hookMgrRef:getFieldIdAtWorldPosition(sx, sz)
                    if fieldId and fieldId > 0 then
                        local fd = soilSys.fieldData[fieldId]
                        if fd then
                            local skip = false
                            if pestOn    then skip = skip or ((fd.pestPressure    or 0) <= 0) end
                            if diseaseOn then skip = skip or ((fd.diseasePressure or 0) <= 0) end
                            if nutrientOn and isNDom then
                                -- [#1192] N counts as met where soybean or pea stands at this
                                -- section's point. Read only when the section would otherwise spray.
                                skip = skip or ((fd.nitrogen   or 0) >= NUTRIENT_TARGET)
                                    or HookManager.nExemptAtWorld(sx, sz)
                            end
                            if nutrientOn and isKOnly then
                                skip = skip or ((fd.potassium  or 0) >= NUTRIENT_TARGET)
                            end
                            if nutrientOn and isPDom then
                                skip = skip or ((fd.phosphorus or 0) >= NUTRIENT_TARGET)
                            end
                            if skip then
                                section.isActive = false
                                if not sprayerSelf._sfSuppressedSections then sprayerSelf._sfSuppressedSections = {} end
                                sprayerSelf._sfSuppressedSections[i] = true
                            end
                        end
                    end
                end
            end
        end
    )

    self:register(Sprayer, "onStartWorkAreaProcessing", origStart,
        "Sprayer.onStartWorkAreaProcessing (SF section sensor)")

    SoilLogger.info("[OK] SF Smart Sensor hook installed - pest/disease/nutrient N+K+P section control active")
    return true
end

-- =========================================================
-- SEE & SPRAY: per-cell spot-spray suppression (System 2)
-- =========================================================
-- Appended AFTER the Smart Sensor hook.  Reads field.zoneData[cellKey] for the
-- exact soil cell under each boom section.  Sections are suppressed when the
-- cell's pest/disease/weed pressure is below the configured threshold.
-- Falls back to field average when no cell entry exists (unvisited cell).
function HookManager:installSeeAndSprayHook()
    if not Sprayer or type(Sprayer.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("[SeeAndSpray] Sprayer.onStartWorkAreaProcessing not found - skipping")
        return false
    end

    -- Fill-type lookup tables built once at install time
    local pestFTs    = {}
    local diseaseFTs = {}
    local weedFTs    = {}

    local pp = SoilConstants.PEST_PRESSURE
    if pp and pp.INSECTICIDE_TYPES then
        for name in pairs(pp.INSECTICIDE_TYPES) do pestFTs[name] = true end
    end
    local dp = SoilConstants.DISEASE_PRESSURE
    if dp and dp.FUNGICIDE_TYPES then
        for name in pairs(dp.FUNGICIDE_TYPES) do diseaseFTs[name] = true end
    end
    local wp = SoilConstants.WEED_PRESSURE
    if wp and wp.HERBICIDE_TYPES then
        for name in pairs(wp.HERBICIDE_TYPES) do weedFTs[name] = true end
    end

    local hookMgrRef = self

    -- Cache of fieldId → reusable FieldState object (or false if unavailable).
    -- Each call site calls fs:update(x, z) before reading fs.weedState.
    local weedFieldStates = {}
    local function getWeedFieldState(fieldId)
        if weedFieldStates[fieldId] == nil then
            local fsField = nil
            if g_fieldManager and g_fieldManager.fields then
                for _, f in ipairs(g_fieldManager.fields) do
                    if f and f.farmland and f.farmland.id == fieldId then
                        fsField = f
                        break
                    end
                end
            end
            if fsField and fsField.posX then
                local fok, fs = pcall(function()
                    local state = FieldState.new()
                    state:update(fsField.posX, fsField.posZ)
                    return state
                end)
                weedFieldStates[fieldId] = (fok and fs) and fs or false
            else
                weedFieldStates[fieldId] = false
            end
        end
        return weedFieldStates[fieldId] or nil
    end

    local origStart = Sprayer.onStartWorkAreaProcessing
    Sprayer.onStartWorkAreaProcessing = Utils.appendedFunction(
        Sprayer.onStartWorkAreaProcessing,
        function(sprayerSelf, dt)
            local sfm = g_SoilFertilityManager
            if not sfm or not sfm.soilSystem then return end
            if HookManager.modSwitchedOff() then return end

            -- [SF-73] never on a target cycle (see the section sensor above)
            local sf73TA = hookMgrRef:getTargetApplication()
            if sf73TA ~= nil and sf73TA:isTargetCycle(sprayerSelf) then return end

            -- See & Spray is a purchased vehicle feature - read from SFNozzleEffects spec.
            local sfSpec = SFNozzleEffects and sprayerSelf[SFNozzleEffects.SPEC_TABLE_NAME]
            if not sfSpec then return end

            local vww = sprayerSelf.spec_variableWorkWidth
            if not vww or not vww.sections or #vww.sections == 0 then return end

            local spec = sprayerSelf.spec_sprayer
            local wap  = spec and spec.workAreaParameters
            if not wap then return end

            local fillTypeIndex = wap.sprayFillType
            if not fillTypeIndex or fillTypeIndex == 0 then return end
            local ft = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
            if not ft then return end

            local isPest    = pestFTs[ft.name]    == true
            local isDisease = diseaseFTs[ft.name] == true
            local isWeed    = weedFTs[ft.name]    == true
            if not isPest and not isDisease and not isWeed then return end

            local pestSS    = isPest    and sfSpec.seeSprayPest    == true
            local diseaseSS = isDisease and sfSpec.seeSprayDisease == true
            local weedSS    = isWeed    and sfSpec.seeSprayWeed    == true
            if not pestSS and not diseaseSS and not weedSS then return end

            -- Use preserver-cached root position (computed once before all hooks)
            local rootX = sprayerSelf._sfRootX
            local rootZ = sprayerSelf._sfRootZ
            if not rootX then return end

            local soilSys = sfm.soilSystem
            local ssCfg   = SoilConstants.SEE_AND_SPRAY
            local zone    = SoilConstants.ZONE

            -- #678: when per-vehicle Variable Rate is on, See & Spray runs graduated -
            -- each non-skipped section gets a rate from its cell's pest/disease/weed
            -- pressure instead of hard on/off. The Variable Rate hook (which runs next)
            -- is taught to leave these rates alone for See & Spray products. When Variable
            -- Rate is off, behaviour is unchanged (pure on/off section suppression).
            local sensorMgr  = sfm.sensorManager
            local vehicleId  = sprayerSelf.id
            local variableOn = sensorMgr ~= nil and vehicleId ~= nil
                and (sfm.settings == nil or sfm.settings.variableRateEnabled ~= false)
                and sensorMgr:isVariableRateEnabled(vehicleId)
            local vrCfg = SoilConstants.VARIABLE_RATE
            -- The rates this hook stored for this product, kept before the clear: the graduated
            -- rate blends from them.
            local prevRates = nil
            if variableOn then
                prevRates = sensorMgr:clearSectionRates(vehicleId, fillTypeIndex)
            elseif sensorMgr ~= nil and vehicleId ~= nil then
                -- graduated rate off: no rates kept under this id (on a trailed sprayer the
                -- Variable Rate hook clears another id, the root vehicle's)
                sensorMgr:clearSectionRates(vehicleId)
            end

            -- MAINTENANCE row 232: one point's reading. nil when the point is on no field
            -- with soil data; else whether the product is not needed there and, with the
            -- graduated rate on, the share of it the point needs.
            local function readPoint(sx, sz)
                local fieldId = hookMgrRef:getFieldIdAtWorldPosition(sx, sz)
                if not fieldId or fieldId <= 0 then return nil end
                local fd = soilSys.fieldData[fieldId]
                if not fd then return nil end
                local cellKey = tostring(
                    math.floor(sx / zone.CELL_SIZE) * 10000 +
                    math.floor(sz / zone.CELL_SIZE))
                local cell = fd.zoneData and fd.zoneData[cellKey]

                -- [SF-19 item 5] Client fidelity: prefer the synced
                -- per-pixel display maps, then the cell, then the field
                -- scalar. See resolveCellPressure for the contract.
                local cellPest, cellDisease = HookManager.resolveCellPressure(soilSys, fd, cell, sx, sz)
                -- Weed stays on the cell/field path: the brief leaves weed to
                -- the game-native weed density map (queried below), so it is
                -- not part of the pressure re-point.
                local cellWeed    = (cell and cell.weedPressure)    or (fd.weedPressure    or 0)

                local skip = false
                if pestSS    then skip = skip or (cellPest    < ssCfg.PEST_THRESHOLD)    end
                if diseaseSS then skip = skip or (cellDisease < ssCfg.DISEASE_THRESHOLD) end
                if weedSS    then
                    local weedsGone = false
                    local groundTruth = false
                    local fs = getWeedFieldState(fieldId)
                    if fs then
                        local uok = pcall(function() fs:update(sx, sz) end)
                        if uok then
                            local ws = fs.weedState or -1
                            if ws >= 0 then
                                groundTruth = true
                                weedsGone = (ws == 0 or ws >= ssCfg.WEED_STATE_WITHERED_FROM)
                            end
                        end
                    end
                    if not groundTruth then
                        weedsGone = (fd.herbicideDaysLeft or 0) > 0
                            or (cellWeed < ssCfg.WEED_THRESHOLD)
                    end
                    skip = skip or weedsGone
                end
                if skip then return true, nil end
                if not variableOn then return false, nil end

                -- #678: graduated rate from the active target's pressure.
                -- Maps [threshold .. FULL_RATE_PRESSURE] → [MIN_RATE .. MAX_RATE];
                -- the section then eases toward it (same 0.6/0.4 blend the NPK hook uses).
                local pressure, thr
                if pestSS then
                    pressure, thr = cellPest, ssCfg.PEST_THRESHOLD
                elseif diseaseSS then
                    pressure, thr = cellDisease, ssCfg.DISEASE_THRESHOLD
                else
                    pressure, thr = cellWeed, ssCfg.WEED_THRESHOLD
                end
                local full = ssCfg.FULL_RATE_PRESSURE or 50
                local frac = (full > thr) and ((pressure - thr) / (full - thr)) or 1
                -- Weeds pass a ground-truth check but cellWeed can be stale/0;
                -- never under-treat a section the check said needs spraying.
                if weedSS and (pressure or 0) <= 0 then frac = 1 end
                if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
                return false, frac
            end

            -- The points across each section's own width (MAINTENANCE row 232). A section is
            -- skipped only when every point that can be read says its product is not
            -- needed, so a weed or a pressure anywhere under it keeps it spraying; the
            -- graduated rate takes the highest share any point needs (never under-treat).
            local samples = hookMgrRef:sectionSamplePoints(sprayerSelf)
            for i, section in ipairs(vww.sections) do
                if section.isActive then
                    local readable, allSkip, frac = 0, true, nil
                    for _, pt in ipairs(samples[i]) do
                        local skipHere, fracHere = readPoint(pt.x, pt.z)
                        if skipHere ~= nil then
                            readable = readable + 1
                            if not skipHere then
                                allSkip = false
                                if fracHere ~= nil and (frac == nil or fracHere > frac) then frac = fracHere end
                            end
                        end
                    end
                    if readable > 0 and allSkip then
                        section.isActive = false
                        if not sprayerSelf._sfSuppressedSections then sprayerSelf._sfSuppressedSections = {} end
                        sprayerSelf._sfSuppressedSections[i] = true
                    elseif readable > 0 and frac ~= nil then
                        local rate = vrCfg.MIN_RATE + frac * (vrCfg.MAX_RATE - vrCfg.MIN_RATE)
                        local prev = (prevRates and prevRates[section]) or rate
                        rate = prev * 0.6 + rate * 0.4
                        sensorMgr:setSectionRate(vehicleId, section, rate)
                    end
                end
            end
        end
    )

    self:register(Sprayer, "onStartWorkAreaProcessing", origStart,
        "Sprayer.onStartWorkAreaProcessing (SF see-and-spray)")
    SoilLogger.info("[OK] SF See & Spray hook installed - per-cell pest/disease/weed section control active")
    return true
end

-- =========================================================
-- VARIABLE RATE APPLICATION: per-section rate (System 3)
-- =========================================================
-- Appended to onStartWorkAreaProcessing.  Computes a per-section rate multiplier
-- from the nutrient deficit at the cell directly under each boom section and
-- stores it in sensorMgr.sectionRates[vehicleId].
-- The existing VWW section loop in onEndWorkAreaProcessing reads these rates
-- and scales litersPerSection accordingly.
-- Only active for NPK fertilizers; no-ops for pest/disease/weed products.
function HookManager:installVariableRateHook()
    if not Sprayer or type(Sprayer.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("[VariableRate] Sprayer.onStartWorkAreaProcessing not found - skipping")
        return false
    end

    -- Classify fill types at install time
    local nFerts   = {}   -- N-dominant (UAN, liquid urea, etc.)
    local pFerts   = {}   -- P-dominant (MAP, DAP, etc.)
    local kFerts   = {}   -- K-only (POTASH, etc.)
    local npkFerts = {}   -- multi-nutrient (all N/P/K fertilizers)
    local omFerts  = {}   -- OM-primary (compost, manure, digestate - target organic matter)
    local limeFerts = {}  -- pH-raising products (LIME, LIQUIDLIME)

    local profs = SoilConstants.FERTILIZER_PROFILES
    local omPrimarySet = SoilConstants.SPRAYER_RATE and SoilConstants.SPRAYER_RATE.OM_PRIMARY_PRODUCTS
    if profs then
        for name, prof in pairs(profs) do
            local n = prof.N or 0
            local p = prof.P or 0
            local k = prof.K or 0
            if n > 0 or p > 0 or k > 0 then
                npkFerts[name] = true
                if n > 0 and p == 0 and k == 0 then nFerts[name] = true end
                if p > 0 and k == 0             then pFerts[name] = true end
                if k > 0 and p == 0             then kFerts[name] = true end
            end
            if omPrimarySet and omPrimarySet[name] then
                omFerts[name] = true
            end
            if prof.pH and prof.pH > 0 then
                limeFerts[name] = true
            end
        end
    end

    -- #678: See & Spray products (pest/disease/weed) are owned by the See & Spray hook,
    -- which runs before this one and sets per-section rates from pest/disease/weed
    -- pressure. Build the name set so this hook leaves those rates untouched.
    local ssNames = {}
    local ppC = SoilConstants.PEST_PRESSURE
    if ppC and ppC.INSECTICIDE_TYPES then for n in pairs(ppC.INSECTICIDE_TYPES) do ssNames[n] = true end end
    local dpC = SoilConstants.DISEASE_PRESSURE
    if dpC and dpC.FUNGICIDE_TYPES then for n in pairs(dpC.FUNGICIDE_TYPES) do ssNames[n] = true end end
    local wpC = SoilConstants.WEED_PRESSURE
    if wpC and wpC.HERBICIDE_TYPES then for n in pairs(wpC.HERBICIDE_TYPES) do ssNames[n] = true end end

    local hookMgrRef = self

    local origStart = Sprayer.onStartWorkAreaProcessing
    Sprayer.onStartWorkAreaProcessing = Utils.appendedFunction(
        Sprayer.onStartWorkAreaProcessing,
        function(sprayerSelf, dt)
            local sfm = g_SoilFertilityManager
            if not sfm or not sfm.sensorManager or not sfm.soilSystem then return end
            if HookManager.modSwitchedOff() then return end

            -- [SF-73] never on a target cycle (see the section sensor above)
            local sf73TA = hookMgrRef:getTargetApplication()
            if sf73TA ~= nil and sf73TA:isTargetCycle(sprayerSelf) then return end

            local sensorMgr = sfm.sensorManager
            -- Resolve vehicleId via rootVehicle for rate consistency (#754).
            local _vrRoot = sprayerSelf.rootVehicle
            local vehicleId = (_vrRoot and _vrRoot ~= sprayerSelf) and (_vrRoot.id or 0) or sprayerSelf.id

            -- Off (the setting or this vehicle's switch): no rates are kept under this id. (The
            -- area hook also takes only rates stored this tick for its product, so rates left
            -- under another id, as on a trailed sprayer, share nothing.)
            if (sfm.settings and sfm.settings.variableRateEnabled == false)
               or not sensorMgr:isVariableRateEnabled(vehicleId) then
                sensorMgr:clearSectionRates(vehicleId)
                return
            end

            local vww = sprayerSelf.spec_variableWorkWidth
            if not vww or not vww.sections or #vww.sections == 0 then return end

            local spec = sprayerSelf.spec_sprayer
            local wap  = spec and spec.workAreaParameters
            if not wap then return end

            local fillTypeIndex = wap.sprayFillType
            if not fillTypeIndex or fillTypeIndex == 0 then
                sensorMgr:clearSectionRates(vehicleId)
                return
            end
            local ft = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
            -- #678: leave See & Spray rates intact - the See & Spray hook already set them
            -- this tick from pest/disease/weed pressure. Clearing here would wipe them.
            if ft and ssNames[ft.name] then
                -- ... but rates another product left (See & Spray did not run its graduated
                -- path this tick) must not share this product's credit
                if sensorMgr:getSectionRateSource(vehicleId) ~= fillTypeIndex then sensorMgr:clearSectionRates(vehicleId) end
                return
            end
            if not ft or (not npkFerts[ft.name] and not omFerts[ft.name] and not limeFerts[ft.name]) then
                sensorMgr:clearSectionRates(vehicleId)
                return
            end

            local isN    = nFerts[ft.name]   == true
            local isP    = pFerts[ft.name]   == true
            local isK    = kFerts[ft.name]   == true
            local isOM   = omFerts[ft.name]  == true
            local isLime = limeFerts[ft.name] == true

            -- Manual rate ceiling
            local rm = sfm.sprayerRateManager
            local manualMult = rm and rm:getMultiplier(vehicleId) or 1.0

            -- Use preserver-cached root position (computed once before all hooks)
            local rootX = sprayerSelf._sfRootX
            local rootZ = sprayerSelf._sfRootZ
            if not rootX then return end

            local soilSys = sfm.soilSystem
            local vrCfg   = SoilConstants.VARIABLE_RATE
            local target  = vrCfg.NUTRIENT_TARGET
            local zone    = SoilConstants.ZONE
            local samples = hookMgrRef:sectionSamplePoints(sprayerSelf)

            -- The rates stored for this product, kept before the clear: the blend below starts
            -- from them. (Read after the clear, every section would read getSectionRate's 1.0.)
            local prevRates = sensorMgr:clearSectionRates(vehicleId, fillTypeIndex)

            for i, section in ipairs(vww.sections) do
                if section.isActive and not section.isCenter then
                    -- MAINTENANCE row 232: "the cell directly under each boom section", the
                    -- section's own centre on the boom line, not halfway to its tip.
                    local here = samples[i][1]
                    local sx, sz = here.x, here.z

                    local fieldId = hookMgrRef:getFieldIdAtWorldPosition(sx, sz)
                    local rate = vrCfg.MIN_RATE + (vrCfg.MAX_RATE - vrCfg.MIN_RATE) * 0.5  -- default mid
                    if fieldId and fieldId > 0 then
                        local fd = soilSys.fieldData[fieldId]
                        if fd then
                            -- REFINED: per-pixel reads from the value maps (~2 m/px);
                            -- fall back to field averages when a pixel is unwritten.
                            local vm = (soilSys.vmAvailable and soilSys:vmAvailable()) and soilSys.valueMaps or nil
                            local function readAt(key)
                                if vm then return vm:readValueAtWorld(key, sx, sz) end
                                return nil
                            end

                            local nutrientVal
                            local effTarget = target
                            if isOM then
                                -- OM-primary products (compost, manure, digestate): target organic matter
                                local omTarget = SoilConstants.SPRAYER_RATE and
                                    SoilConstants.SPRAYER_RATE.AUTO_RATE_TARGETS and
                                    SoilConstants.SPRAYER_RATE.AUTO_RATE_TARGETS.OM or 5.0
                                nutrientVal = readAt("organicMatter") or fd.organicMatter or omTarget
                                effTarget   = omTarget
                            elseif isN then
                                nutrientVal = readAt("nitrogen") or fd.nitrogen or target
                                -- [#1192] N counts as met where soybean or pea stands at this
                                -- section's point: no deficit, so MIN_RATE.
                                if nutrientVal < effTarget and HookManager.nExemptAtWorld(sx, sz) then
                                    nutrientVal = effTarget
                                end
                            elseif isP then
                                nutrientVal = readAt("phosphorus") or fd.phosphorus or target
                            elseif isK then
                                nutrientVal = readAt("potassium") or fd.potassium or target
                            elseif isLime then
                                local cellPH = readAt("pH") or fd.pH
                                local deficit = math.max(0, vrCfg.PH_OPTIMAL - cellPH) / (vrCfg.PH_OPTIMAL - vrCfg.PH_CURVE_FLOOR)
                                if deficit > 1 then deficit = 1 end
                                rate = vrCfg.MIN_RATE + deficit * (vrCfg.MAX_RATE - vrCfg.MIN_RATE)
                            else
                                -- Complex NPK: use worst (lowest) of the three
                                local n = readAt("nitrogen")   or fd.nitrogen   or target
                                local p = readAt("phosphorus") or fd.phosphorus or target
                                local k = readAt("potassium")  or fd.potassium  or target
                                -- [#1192] N counts as met where soybean or pea stands at this
                                -- section's point: N reads as the target, so only P and K can make
                                -- a deficit and the rate follows min(P, K).
                                if n < target and HookManager.nExemptAtWorld(sx, sz) then n = target end
                                nutrientVal = math.min(n, p, k)
                            end

                            if not isLime then
                                local deficit = math.max(0, effTarget - nutrientVal) / effTarget
                                rate = vrCfg.MIN_RATE + deficit * (vrCfg.MAX_RATE - vrCfg.MIN_RATE)
                            end
                        end
                    end

                    -- Smooth rate to prevent tick-to-tick flickering as the boom crosses
                    -- zone boundaries (#479): 40% of the way toward the new rate per tick,
                    -- so less than 1% of a step change is left after 10 ticks. A section
                    -- with no stored rate for this product takes the new rate.
                    local prevRate = (prevRates and prevRates[section]) or rate
                    rate = prevRate * 0.6 + rate * 0.4
                    -- VR rates are redistribution weights; do NOT cap at manualMult.
                    -- The manual rate budget is already applied to wap.usage by
                    -- installSprayerStartHook. Capping here caused double-reduction (#555).
                    sensorMgr:setSectionRate(vehicleId, section, rate)
                end
            end
        end
    )

    self:register(Sprayer, "onStartWorkAreaProcessing", origStart,
        "Sprayer.onStartWorkAreaProcessing (SF variable rate)")
    SoilLogger.info("[OK] SF Variable Rate hook installed - per-section NPK rate control active")
    return true
end

-- =========================================================
-- OVERLAP PREVENTION: "sprayed earlier" rule shared by the overlap hook and the
-- fieldBoundaryControl overlap check (installSectionControlHook)
-- =========================================================
-- markBoomCells stamps each cell ONCE, on first visit, with the stamping vehicle and
-- its driven distance (vehicle._sfOdoM, accumulated by installSectionStatePreserver).
-- The stamp points are a world-axis sweep through the vehicle ROOT plus the root cell
-- (getBoomCellPositions), not the boom line, so a section can reach a cell its own
-- pass stamped up to (half-width + boom offset behind the root) metres of travel
-- before or after the stamp, and then stays in it for up to one cell diagonal.
-- That sum is the grace. It replaces a time grace (10 s) that aged while standing
-- still and a no-grace "centre cell" rule that assumed the root cell is always
-- unstamped ahead of the boom - false on every sprayer (booms sit 0.5-4.8 m behind
-- the root), so the centre and inner sections switched off on a never-sprayed field.
-- Limits: the bound holds for straight passes and gentle curves. The distance is the
-- root's, and in a tight corner taken with the boom on (root radius below ~1.75x the
-- half-width) the inner tip moves slower than the root, so an inner-side section can
-- still drop out for a few metres. Counting the slowest boom point instead would stop
-- a pivot-tight headland U-turn from ageing the previous lane at all. Reversing back
-- over this pass's own fresh track (and driving forward over that stretch again)
-- looks like the current pass until the distance since the stamp passes the grace,
-- about 8-13 m of reversing on a 24 m boom, so those sections keep spraying.

--- Boom geometry from the cached section tips: the boom-line centre (where a section
--- with no tip node is checked) and the grace distance in metres.
---@param tips table|nil  sprayer._sfSectionTip: [sectionIndex] = {x, z} (may have holes)
---@param rx number  root world X
---@param rz number  root world Z
---@param baseM number  SoilConstants.ZONE.OVERLAP_GRACE_M
---@return number|nil centreX, number|nil centreZ, number graceM
function HookManager.computeOverlapBoomGeometry(tips, rx, rz, baseM)
    -- Two ends of the boom: the tip furthest from the root, then the tip furthest
    -- from that one.
    local ax, az, best = nil, nil, -1
    for _, t in pairs(tips or {}) do
        local dx, dz = t[1] - rx, t[2] - rz
        local d2 = dx * dx + dz * dz
        if d2 > best then best, ax, az = d2, t[1], t[2] end
    end
    if not ax then return nil, nil, baseM end
    local bx, bz = ax, az
    best = -1
    for _, t in pairs(tips) do
        local dx, dz = t[1] - ax, t[2] - az
        local d2 = dx * dx + dz * dz
        if d2 > best then best, bx, bz = d2, t[1], t[2] end
    end
    local len = math.sqrt(best)
    if len < 0.5 then
        -- One usable tip: no boom direction. Its distance bounds both terms.
        return nil, nil, baseM + 2 * math.sqrt((ax - rx) ^ 2 + (az - rz) ^ 2)
    end
    -- u = along the boom, n = across it (travel direction). Half-width and offset are
    -- measured from the ROOT, because that is where the stamp sweep runs.
    local ux, uz = (bx - ax) / len, (bz - az) / len
    local nx, nz = -uz, ux
    local halfW, offset = 0, 0
    for _, t in pairs(tips) do
        local dx, dz = t[1] - rx, t[2] - rz
        halfW  = math.max(halfW,  math.abs(dx * ux + dz * uz))
        offset = math.max(offset, math.abs(dx * nx + dz * nz))
    end
    return (ax + bx) * 0.5, (az + bz) * 0.5, baseM + halfW + offset
end

--- True when a session coverage stamp means "sprayed on an earlier pass".
---@param stamp any  sessionCoverageCells[cellKey]: nil, or {ms, odo, by} from markBoomCells
---@param sprayer table  the vehicle deciding
---@param graceM number  from computeOverlapBoomGeometry
---@return boolean
function HookManager.isCellSprayedEarlier(stamp, sprayer, graceM)
    if stamp == nil then return false end
    -- Another vehicle's stamp, or one with no distance on it: an earlier pass.
    if type(stamp) ~= "table" or stamp.by ~= sprayer or stamp.odo == nil then return true end
    return ((sprayer._sfOdoM or 0) - stamp.odo) > graceM
end

-- =========================================================
-- MAINTENANCE row 234: overlap prevention's own finer record
-- =========================================================
-- Both overlap checks used to read the 10 m session cells, which are stamped whole
-- when any part of a boom sweep touches them. So when the next row's section tip
-- landed in a cell the previous row only grazed, that whole section switched off over
-- ground nobody sprayed (aussieyoda, SF-1032). The checks now read a finer record:
-- field.sessionOverlapOdo / sessionOverlapBy, a ZONE.OVERLAP_CELL_SIZE grid (2 m)
-- stamped from the same boom nodes beside every markBoomCells call, server only, never
-- saved, cleared where the session cells are cleared. The 10 m cells, and everything
-- that reads them (the green square, pass %, the protection grants), are unchanged.

--- The overlap record's key for a world point: one per OVERLAP_CELL_SIZE cell.
function HookManager.overlapCellKey(x, z)
    local size = SoilConstants.ZONE.OVERLAP_CELL_SIZE
    return math.floor(x / size) * 100000 + math.floor(z / size)
end

local overlapStamp = {}   -- reused: the record keeps two plain maps, not a table per cell

--- HookManager.isCellSprayedEarlier's rule on the overlap record, at a world point.
function HookManager.isOverlapCellSprayedEarlier(field, x, z, sprayer, graceM)
    local odoMap = field and field.sessionOverlapOdo
    if odoMap == nil then return false end
    local key = HookManager.overlapCellKey(x, z)
    local odo = odoMap[key]
    if odo == nil then return false end
    overlapStamp.odo = odo or nil
    overlapStamp.by = field.sessionOverlapBy and field.sessionOverlapBy[key] or nil
    return HookManager.isCellSprayedEarlier(overlapStamp, sprayer, graceM)
end

--- The overlap record's sweep: the OVERLAP_CELL_SIZE cells along the boom's own line,
--- laid in the sprayer's own frame (components[1].node, local X across the boom, as
--- getBoomLineEndpoints uses), from the same nodes as the 10 m sweep. A cell is stamped
--- when its centre lies across the boom's span (between the outer nodes) and within half
--- a cell of the boom line (the mean of the nodes along the travel), so a cell the boom
--- only grazes, past its end or ahead of it, is not; at any heading. A cell whose centre
--- only switched-off sections cover is left out. Returns the cells' centres. With fewer
--- than two nodes it spans the implement's working width across the frame's origin (as
--- getBoomCellPositions does); nil with neither, or no frame.
function HookManager:getBoomOverlapPositions(vehicle)
    local size = SoilConstants.ZONE.OVERLAP_CELL_SIZE
    local frame = vehicle.components and vehicle.components[1] and vehicle.components[1].node or vehicle.rootNode
    if frame == nil then return nil end
    local n, lo, hi, fwdSum = 0, nil, nil, 0
    for _, node in ipairs(self:_collectBoomNodes(vehicle)) do
        local ok, x, _, z = pcall(localToLocal, node, frame, 0, 0, 0)
        if ok and type(x) == "number" and type(z) == "number" then
            n = n + 1
            if lo == nil or x < lo then lo = x end
            if hi == nil or x > hi then hi = x end
            fwdSum = fwdSum + z
        end
    end
    if n < 2 or hi <= lo then
        -- #1098: no usable boom nodes. Span the implement's working width across the
        -- frame's origin, as getBoomCellPositions falls back for the 10 m sweep, so the
        -- coverage this record now carries never stops counting.
        local implWW = self:_implWorkingWidth(vehicle)
        if type(implWW) ~= "number" or implWW <= 0 then return nil end
        lo, hi, fwdSum, n = -implWW * 0.5, implWW * 0.5, 0, 1
    end
    local fwd = fwdSum / n
    -- The frame's origin and axes in world space; everything below is arithmetic.
    local okO, ox, _, oz = pcall(localToWorld, frame, 0, 0, 0)
    local okU, ux, _, uz = pcall(localToWorld, frame, 1, 0, 0)
    local okV, vx, _, vz = pcall(localToWorld, frame, 0, 0, 1)
    if not (okO and okU and okV and type(ox) == "number" and type(ux) == "number" and type(vx) == "number") then
        return nil
    end
    ux, uz, vx, vz = ux - ox, uz - oz, vx - ox, vz - oz
    local lu, lv = math.sqrt(ux * ux + uz * uz), math.sqrt(vx * vx + vz * vz)
    if lu <= 0 or lv <= 0 then return nil end
    ux, uz, vx, vz = ux / lu, uz / lu, vx / lv, vz / lv
    local grounds = self:_switchedOffGrounds(vehicle)
    local pts, seen = {}, {}
    local function consider(lat)
        local wx, wz = ox + lat * ux + fwd * vx, oz + lat * uz + fwd * vz
        local key = HookManager.overlapCellKey(wx, wz)
        if seen[key] then return end
        seen[key] = true
        local cx = (math.floor(wx / size) + 0.5) * size
        local cz = (math.floor(wz / size) + 0.5) * size
        local dx, dz = cx - ox, cz - oz
        local clat, cfwd = dx * ux + dz * uz, dx * vx + dz * vz
        if clat < lo or clat > hi or math.abs(cfwd - fwd) > size * 0.5 then return end
        if grounds ~= nil and HookManager._onlySwitchedOffAt(grounds, cx, cz) then return end
        pts[#pts + 1] = { x = cx, z = cz }
    end
    local step = size * 0.25
    local lat = lo
    while lat < hi do
        consider(lat)
        lat = lat + step
    end
    consider(hi)
    return pts
end

--- True when the world point lies only on ground switched-off sections cover, for every
--- object whose sections govern the pass (grounds from _switchedOffGrounds).
function HookManager._onlySwitchedOffAt(grounds, x, z)
    for _, g in ipairs(grounds) do
        local ok, lat = pcall(worldToLocal, g.frame, x, g.y, z)
        if not (ok and type(lat) == "number") then return false end
        local inOff = false
        for _, piece in ipairs(g.off) do
            if lat >= piece[1] and lat <= piece[2] then inOff = true; break end
        end
        if not inOff then return false end
    end
    return true
end

--- Stamp this tick's overlap record beside a markBoomCells call.
---@param countArea boolean|nil  true when this call owns the coverage area (#1098)
function HookManager:markOverlapRecord(soilSys, fieldId, vehicle, countArea)
    if soilSys == nil or type(soilSys.markOverlapCells) ~= "function" then return end
    local pts = self:getBoomOverlapPositions(vehicle)
    if pts == nil then return end
    soilSys:markOverlapCells(fieldId, pts, vehicle, countArea)
end

-- =========================================================
-- OVERLAP PREVENTION: session-cell-based nozzle shutoff
-- =========================================================
-- Prepended to onStartWorkAreaProcessing (before VWW processes work areas).
-- For each VWW section, checks whether the 10×10 m cell under the section tip
-- (or, for a section with no tip node, under the boom-line centre) was already
-- sprayed this session (sessionCoverageCells). See HookManager.isCellSprayedEarlier:
-- a cell stamped by another vehicle counts at once; a cell this sprayer stamped
-- counts once it has driven the grace distance past the stamp, so its own current
-- pass does not switch its sections off, standing still and reversing included (see
-- the limits noted above isCellSprayedEarlier).
--
-- Uses session coverage cells rather than the SPRAY_LEVEL density map.
-- The density-map approach (EQUAL lvlMax) was unreliable because:
--   • getMaxValue() returns the maximum that CAN be stored (e.g. 2 for a 2-bit
--     field), which equals the game's "fully fertilised" state - so any field
--     that was fertilised to completion in a previous season or earlier in the
--     same game-day reads as "already done" and suppresses all wing sections
--     the moment the sprayer enters, regardless of whether the player has
--     sprayed anything this pass (#600 persisted after the EQUAL fix).
-- Session cells are reset on harvest, product change, and game load, so they
-- only ever reflect what this sprayer session has actually applied.
-- StatePreserver restores section.isActive after work areas process - no permanent lock.
-- No-ops when the overlapPrevention setting is disabled.
-- =========================================================
-- RSF-F196 R2: the density refusal, last append on Sprayer.onStartWorkAreaProcessing
-- =========================================================
-- Native onStartWorkAreaProcessing ends by writing the frame's dose into
-- workAreaParameters (Sprayer.lua:926-931 in our tree): sprayFillType, sprayFillLevel,
-- usage, usagePerMin, sprayVehicle, sprayVehicleFillUnitIndex. Everything downstream
-- reads those fields as permission: processSprayerArea paints only while
-- sprayFillLevel > 0 (:320) and onEndWorkAreaProcessing drains by usage (:942).
--
-- So refusing a product is zeroing the three dose fields AFTER native and after every
-- append the mod already installs, and leaving sprayVehicle, the fill units and the
-- real tank levels alone. Nothing is painted, credited, advanced, drained or charged
-- for that frame, on any peer.
--
-- NOT SERVER-ONLY, and this is the clause that was easy to get wrong: the rate
-- multiplier append returns at once when not the server, and a refusal folded into
-- it would inherit that return. processSprayerArea runs on CLIENTS (Sprayer.lua:314)
-- while the mod's end hook is server-only, so a server-only refusal leaves every
-- nearby client painting a product the server refused. This append runs on both,
-- and each peer reaches the same verdict from its own loaded descriptors: no
-- refusal state is transmitted, and none needs to be.

--- Log the technical reason once per vehicle at the existing 3 s throttle, and tell
--- the farmer once per product for the loaded mission (V18). Respects
--- showNotifications through showNotification itself.
---@param vehicle table
---@param fillTypeIndex number
function HookManager:_noteRefusedPass(vehicle, fillTypeIndex)
    local now = (g_currentMission and g_currentMission.time) or 0
    local ft = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
    local name = (ft and ft.name) or tostring(fillTypeIndex)
    if not vehicle._sfRefusalLogAt or (now - vehicle._sfRefusalLogAt) > 3000 then
        vehicle._sfRefusalLogAt = now
        SoilLogger.warning("[F196] pass refused: %s has no usable density (reason=%s), veh=%s; nothing painted, drained or charged",
            name, tostring(self.refusedProducts[fillTypeIndex]), tostring(vehicle.id))
    end
    self._refusalNotified = self._refusalNotified or {}
    if self._refusalNotified[fillTypeIndex] then return end
    self._refusalNotified[fillTypeIndex] = true
    local soilSys = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    if not soilSys or type(soilSys.showNotification) ~= "function" then return end
    local title = HookManager._text("sf_notify_treated_title", "Soil Update")
    local body  = HookManager._text("sf_notify_density_refused",
        "%s has no usable density and was skipped. Use Drain Vehicle before refilling.")
    local display = (ft and ft.title) or name
    local okFmt, msg = pcall(string.format, body, display)
    soilSys:showNotification(title, okFmt and msg or (display .. ": " .. body))
end

--- Localised text the #973 way: hasText is the gate, the return is opaque past it.
---@param key string
---@param fallback string
---@return string
function HookManager._text(key, fallback)
    local i18n = g_i18n
    if i18n == nil or type(i18n.hasText) ~= "function" or type(i18n.getText) ~= "function" then
        return fallback
    end
    local okHas, has = pcall(i18n.hasText, i18n, key)
    if not okHas or has ~= true then return fallback end
    local ok, text = pcall(i18n.getText, i18n, key)
    if not ok or type(text) ~= "string" or text == "" then return fallback end
    return text
end

---@return boolean success
function HookManager:installDensityRefusalHook()
    if not Sprayer or type(Sprayer.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("[F196] Sprayer.onStartWorkAreaProcessing not available - density refusal not installed")
        return false
    end
    local hookMgrRef = self
    local original = Sprayer.onStartWorkAreaProcessing
    Sprayer.onStartWorkAreaProcessing = Utils.appendedFunction(original, function(self, dt)
        -- The same stand-down as the end hook: when SoilFertilizer has stood down,
        -- including its Precision Farming stand-down, this does nothing and does not
        -- become a new partial compatibility path.
        if not g_SoilFertilityManager or not g_SoilFertilityManager.soilSystem
           or not g_SoilFertilityManager.settings or not g_SoilFertilityManager.settings.enabled then
            return
        end
        local spec = self.spec_sprayer
        local wap = spec and spec.workAreaParameters
        if not wap then return end
        -- The direct candidate is native's FINAL sprayFillType, which is the local,
        -- attached-source or external-fill product native actually selected, so an
        -- attached nurse tank does not disappear behind a local empty unit.
        local intent = hookMgrRef:resolveCustomProductIntent(self, wap.sprayFillType)
        if intent == nil or not hookMgrRef:isRefusedProduct(intent) then return end
        wap.sprayFillLevel = 0
        wap.usage          = 0
        wap.usagePerMin    = 0
        hookMgrRef:_noteRefusedPass(self, intent)
    end)
    self:register(Sprayer, "onStartWorkAreaProcessing", original,
        "Sprayer.onStartWorkAreaProcessing (F196 density refusal, last append)")
    SoilLogger.info("[OK] F196 density refusal installed as the last append on onStartWorkAreaProcessing (server and client)")
    return true
end

function HookManager:installOverlapPreventionHook()
    if not Sprayer or type(Sprayer.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("[OverlapPrev] Sprayer.onStartWorkAreaProcessing not found - skipping")
        return false
    end

    -- NOTHING HERE OWES A RESTORE (RSF-F226 item 3). The tank block is the permanent
    -- gate on the captured processSprayerArea slot (installSprayerOverlapGate), which
    -- reads _sfOverlapBlockedPass on every call. The flag is set in the prepend below
    -- and cleared at the start of every window, so no end-event half has to exist for
    -- a block to come off, and the end append further down only re-stops effects.

    local hookMgrRef = self

    -- Build fill-type lookup table at install time.
    -- We cannot rely on stDesc.isFertilizer for SF custom types - Lua-registered
    -- spray types via addSprayType() do not inherit the isFertilizer flag from the
    -- display type.  Use explicit name lists instead (same approach as SmartSensor).
    -- Lime is included: we track lime application via session cells the same way.
    local trackableFillTypes = {}  -- fillTypeIndex → true

    local function addFTByName(name)
        local ft = g_fillTypeManager and g_fillTypeManager:getFillTypeByName(name)
        if ft then trackableFillTypes[ft.index] = true end
    end

    -- Vanilla fertilizer fill types
    for _, name in ipairs({ "FERTILIZER", "LIQUIDFERTILIZER", "MANURE", "LIQUIDMANURE", "DIGESTATE" }) do
        addFTByName(name)
    end
    -- SF custom liquid fertilizers (excludes INSECTICIDE/FUNGICIDE)
    for _, name in ipairs({ "UAN32", "UAN28", "ANHYDROUS", "STARTER",
                             "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH" }) do
        addFTByName(name)
    end
    -- SF custom solid fertilizers
    for _, name in ipairs({ "UREA", "AMS", "AN", "MAP", "DAP", "POTASH", "POLIFOSKA",
                             "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE", "GYPSUM" }) do
        addFTByName(name)
    end
    -- Lime fill types
    for _, name in ipairs({ "LIME", "LIQUIDLIME" }) do
        addFTByName(name)
    end

    -- Throttle for debug diagnostic logging: log once per ~2 s per sprayer
    local dbgLogThrottle = {}

    local origStart = Sprayer.onStartWorkAreaProcessing
    -- PREPEND so sections are suppressed before VWW's original processes work areas;
    -- APPEND would let VWW activate visual effects before we can suppress them.
    Sprayer.onStartWorkAreaProcessing = Utils.prependedFunction(
        Sprayer.onStartWorkAreaProcessing,
        function(sprayerSelf, dt)
            -- RSF-F226d: one flag per pass, cleared HERE at the start of every pass
            -- so a blocked pass can never colour a later one. The permanent gate
            -- reads it on every processor call; the nutrient hook, billing and
            -- SF-73 read it through HookManager.isOverlapBlockedPass.
            --
            -- CLEARING IT HERE IS WHAT ENDS A BLOCK. The start event is raised
            -- unconditionally (WorkArea.lua:126); the end event is not (a processor
            -- error skips :206). A block that came off in the end event could
            -- outlive its window; this one cannot.
            sprayerSelf._sfOverlapBlockedPass = nil

            local sfm = g_SoilFertilityManager
            if not sfm then return end
            if HookManager.modSwitchedOff() then return end
            if sfm.settings and sfm.settings.overlapPrevention == false then return end

            local vww = sprayerSelf.spec_variableWorkWidth
            if not vww or not vww.sections or #vww.sections == 0 then return end

            local spec = sprayerSelf.spec_sprayer
            local wap  = spec and spec.workAreaParameters
            if not wap then return end

            local fillTypeIndex = wap.sprayFillType
            if not fillTypeIndex or fillTypeIndex == 0 then return end

            if not trackableFillTypes[fillTypeIndex] then
                -- Clear any stale suppression left over from a prior fertilizer fill type.
                -- Without this, switching from LIQUIDFERTILIZER to FUNGICIDE/HERBICIDE leaves
                -- _sfOverlapSuppressedSections populated, which blocks section state restoration
                -- and causes wing nozzles to show no visual effects.
                if sprayerSelf._sfOverlapSuppressedSections then
                    sprayerSelf._sfOverlapSuppressedSections = {}
                end
                return
            end

            local rootX = sprayerSelf._sfRootX
            local rootZ = sprayerSelf._sfRootZ
            if not rootX then return end

            -- Get this session's coverage cells for the current field.
            -- These are stamped by markBoomCells() inside onStartWorkAreaProcessing
            -- (the frame AFTER spray), so they represent ground sprayed in prior frames.
            -- When the vehicle root is on the headland / just outside the field boundary,
            -- fall back to the last known field ID so the 99% gate still fires.
            local vehicleFieldId = hookMgrRef:getFieldIdAtWorldPosition(rootX, rootZ)
            if not vehicleFieldId or vehicleFieldId <= 0 then
                vehicleFieldId = sprayerSelf._sfLastKnownFieldId
            end
            if not vehicleFieldId or vehicleFieldId <= 0 then return end

            local soilSys   = sfm.soilSystem
            local fieldData = soilSys and soilSys.fieldData
            local fieldEntry = fieldData and fieldData[vehicleFieldId]

            -- Keep the last known field ID fresh for headland fallback.
            if fieldEntry then sprayerSelf._sfLastKnownFieldId = vehicleFieldId end

            -- #1145: this is the gate the report's own log matched ("[OverlapPrev]
            -- suppressed 12 sections"). A product switch must clear this field's
            -- stale coverage/overlap state before coveredCells/coverage below read
            -- it, for the same reason as HookManager's other overlap gate
            -- (installSectionControlHook): the ordinary product-change reset
            -- (SoilFertilitySystem's #442 clear, inside trackSprayerCoverage) needs
            -- liters > 0 to fire, but once the previous product finished covering the
            -- field, this gate suppresses every section on the new product's very
            -- first tick too (coverageComplete below reads true from the OLD
            -- product's sessionCoverageFraction), so liters stays 0 and that reset
            -- never gets the chance to fire - a deadlock with no way out until day
            -- change or plowing.
            if soilSys and fieldEntry and type(soilSys.clearOverlapOnProductChange) == "function" then
                local ftEarly = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
                if ftEarly then
                    soilSys:clearOverlapOnProductChange(vehicleFieldId, ftEarly.name)
                end
            end

            local coveredCells = fieldEntry and fieldEntry.sessionCoverageCells
            -- If no cells have been stamped yet this session, nothing to suppress.
            -- Clear any stale suppression so sections don't stay locked.
            if not coveredCells or not next(coveredCells) then
                if sprayerSelf._sfOverlapSuppressedSections then
                    sprayerSelf._sfOverlapSuppressedSections = {}
                end
                return
            end

            local zone    = SoilConstants.ZONE
            local graceM   = sprayerSelf._sfOverlapGraceM or (zone and zone.OVERLAP_GRACE_M or 15)
            local nowMs    = g_currentMission and g_currentMission.time or 0

            local tips = sprayerSelf._sfSectionTip
            -- A section with no tip node (e.g. an isCenter section) is checked on the
            -- boom line, not at the root: the root is ahead of the boom.
            local centreX = sprayerSelf._sfBoomCentreX or rootX
            local centreZ = sprayerSelf._sfBoomCentreZ or rootZ

            -- Debug diagnostic: throttled to once per ~2s per sprayer instance
            local debugEnabled = sfm.settings and sfm.settings.debugMode
            local vid = tostring(sprayerSelf)
            local doLog = debugEnabled and (not dbgLogThrottle[vid] or (nowMs - dbgLogThrottle[vid]) > 2000)
            if doLog then
                dbgLogThrottle[vid] = nowMs
                SoilLogger.debug("[OverlapPrev] ft=%d fieldId=%d rootX=%.1f rootZ=%.1f odo=%.1f graceM=%.1f",
                    fillTypeIndex, vehicleFieldId, rootX, rootZ, sprayerSelf._sfOdoM or 0, graceM)
            end

            -- Transition-based effect management:
            -- prevSuppressed = sections suppressed last frame (persists via _sfOverlapSuppressedSections)
            -- currSuppressed = sections suppressed this frame (built below, stored at end)
            -- Stop effects when newly suppressed; start effects when transitioning back to clear.
            -- The APPEND re-stops currSuppressed after updateSprayerEffects may restart everything.
            local prevSuppressed = sprayerSelf._sfOverlapSuppressedSections or {}
            local currSuppressed = {}

            -- At >=99% field coverage every section is guaranteed to be on
            -- already-sprayed ground - suppress everything without a grace period,
            -- including cells this pass stamped less than graceM metres ago.
            local coverage = fieldEntry and fieldEntry.sessionCoverageFraction or 0
            local coverageComplete = coverage >= 0.99

            local suppressCount = 0
            for i, section in ipairs(vww.sections) do
                local tip = tips and tips[i]
                local alreadySprayed = coverageComplete  -- global gate at 99%+

                if not alreadySprayed then
                    -- Tip-based cell check (#562: sample at the tip, so a section whose
                    -- outer edge is on fresh ground keeps spraying). Sections with no
                    -- tip node use the boom-line centre. One rule for every section:
                    -- HookManager.isCellSprayedEarlier (own stamps need graceM metres
                    -- of driving, other vehicles' stamps count at once), on the overlap
                    -- record's cell under the tip (MAINTENANCE row 234).
                    local tx = tip and tip[1] or centreX
                    local tz = tip and tip[2] or centreZ
                    alreadySprayed = HookManager.isOverlapCellSprayedEarlier(fieldEntry, tx, tz, sprayerSelf, graceM)

                    if doLog and i <= 4 then
                        SoilLogger.debug("[OverlapPrev]   sec%d tip=%.1f,%.1f stampOdo=%s sprayedEarlier=%s",
                            i, tx, tz, tostring(fieldEntry.sessionOverlapOdo and fieldEntry.sessionOverlapOdo[HookManager.overlapCellKey(tx, tz)]),
                            tostring(alreadySprayed))
                    end
                end

                if alreadySprayed then
                    section.isActive = false
                    suppressCount = suppressCount + 1
                    currSuppressed[i] = section

                    if section.effects and #section.effects > 0 then
                        g_effectManager:stopEffects(section.effects)
                    end

                    local eseSpec = sprayerSelf.spec_extendedSprayerEffects
                    if eseSpec and eseSpec.sprayerEffectsBySection then
                        local sectionEffects = eseSpec.sprayerEffectsBySection[i]
                        if sectionEffects then
                            for _, ed in ipairs(sectionEffects) do
                                if ed.effectNode and ed.fadeCur then
                                    setShaderParameter(ed.effectNode, "fadeProgress", 1, -1, 0, 0, false)
                                end
                            end
                        end
                    end
                elseif prevSuppressed[i] then
                    local prevSection = prevSuppressed[i]
                    if section.isActive and prevSection.effects and #prevSection.effects > 0 then
                        g_effectManager:startEffects(prevSection.effects)
                    end
                end
            end

            sprayerSelf._sfOverlapSuppressedSections = currSuppressed

            if doLog and suppressCount > 0 then
                SoilLogger.debug("[OverlapPrev] suppressed %d sections", suppressCount)
            end

            -- When all sections are overlap-suppressed, also block the sprayer's
            -- work-area processing so the non-VWW centre work area cannot drain the
            -- tank. The block is the permanent gate on the captured slot
            -- (installSprayerOverlapGate); this line only arms it for this window.
            --
            -- THE BLOCK ONCE NEVER TOOK EFFECT (RSF-F226, the sprayer case). It
            -- assigned sprayerSelf.processSprayerArea, the instance copy WorkArea:onLoad
            -- had already read from at WorkArea.lua:266, so the engine went on calling
            -- its own captured pointer. This file already explained the trap for this
            -- exact function (the "Root cause" note above installDensityMapSprayHook).
            -- A later repair swapped the captured
            -- pointer per window; the gate replaced that swap, see the note above
            -- makeSprayerGate.
            --
            -- THE FLAG MEANS "THE GATE REFUSED THIS PASS", so it is set only where a
            -- gate exists to refuse it. A Sprayer-spec vehicle that drains through
            -- another processor (a fertilizing seeder or cultivator) has no
            -- processSprayerArea gate: nothing refuses its pass, it drains, and it must
            -- be credited. Server only: session coverage exists only there.
            --
            -- RSF-F226d: this is the one case where consumption and application are
            -- guaranteed to disagree, because WE are the reason nothing reached the
            -- ground. Partial suppression leaves coverageComplete false, does not
            -- block, and must still credit the ground it did cover.
            if coverageComplete and sprayerSelf.isServer
               and HookManager.hasActiveSprayerGate(sprayerSelf) then
                sprayerSelf._sfOverlapBlockedPass = true
            end
        end
    )

    self:register(Sprayer, "onStartWorkAreaProcessing", origStart,
        "Sprayer.onStartWorkAreaProcessing (SF overlap prevention)")
    SoilLogger.info("[OK] SF Overlap Prevention hook installed - session-cell overlap detection active")

    -- Re-suppress section effects after the original onEndWorkAreaProcessing runs.
    -- Sprayer:updateSprayerEffects() (called from onEndWorkAreaProcessing) may call
    -- g_effectManager:startEffects(spec.effects) on a state-change tick (e.g. sprayer
    -- just turned on after braking), restarting effects we suppressed in the PREPEND.
    -- This APPEND re-stops them so the boom stays visually correct.
    --
    -- It never touches processingFunction or the instance field: the tank block is
    -- the permanent gate, and nothing here owes it a restore.
    if type(Sprayer.onEndWorkAreaProcessing) == "function" then
        local origEnd = Sprayer.onEndWorkAreaProcessing
        Sprayer.onEndWorkAreaProcessing = Utils.appendedFunction(
            Sprayer.onEndWorkAreaProcessing,
            function(sprayerSelf, dt, hasProcessed)
                local suppressed = sprayerSelf._sfOverlapSuppressedSections
                if suppressed and next(suppressed) then
                    for _, section in pairs(suppressed) do
                        if section.effects and #section.effects > 0 then
                            g_effectManager:stopEffects(section.effects)
                        end
                    end
                    -- If all VWW sections are suppressed, stop global effects too
                    local vww = sprayerSelf.spec_variableWorkWidth
                    if vww and vww.sections and #vww.sections > 0 then
                        local allSuppressed = true
                        for i = 1, #vww.sections do
                            if not suppressed[i] then allSuppressed = false; break end
                        end
                        if allSuppressed then
                            local spec = sprayerSelf.spec_sprayer
                            if spec then
                                g_effectManager:stopEffects(spec.effects)
                                for _, st in ipairs(spec.sprayTypes or {}) do
                                    g_effectManager:stopEffects(st.effects)
                                end
                            end
                        end
                    end
                end
            end
        )
        self:register(Sprayer, "onEndWorkAreaProcessing", origEnd,
            "Sprayer.onEndWorkAreaProcessing (SF overlap section.effects re-suppress)")
    end

    SoilLogger.info("[OK] SF Overlap Prevention - transition-based visual suppression active (stopEffects/startEffects on section state change)")
    return true
end

-- =========================================================
-- SECTION STATE PRESERVER: save/restore VWW section states
-- =========================================================
-- Fixes the "boom locks at minimum width" bug caused by SmartSensor
-- and SeeAndSpray hooks setting section.isActive=false without ever
-- restoring it. VWW only resets isActive via setSectionsActive()
-- (CTRL+Z), so the suppression was permanent until the player manually
-- cycled width.
--
-- This function:
--   PREPENDS to onStartWorkAreaProcessing - saves VWW section states
--     before any suppression hook runs (prependedFunction executes first
--     even though this hook is installed last).
--   APPENDS to onEndWorkAreaProcessing - restores saved states after
--     work areas are processed, so VWW width control is unaffected.
function HookManager:installSectionStatePreserver()
    if not Sprayer or type(Sprayer.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("[SectionPreserver] Sprayer.onStartWorkAreaProcessing not found - skipping")
        return false
    end

    -- PREPEND: save section states before suppression hooks modify them.
    -- prependedFunction guarantees this runs BEFORE the existing chain
    -- (which includes the appended SmartSensor/SeeAndSpray/VariableRate hooks).
    local origStart = Sprayer.onStartWorkAreaProcessing
    Sprayer.onStartWorkAreaProcessing = Utils.prependedFunction(
        Sprayer.onStartWorkAreaProcessing,
        function(sprayerSelf, dt)
            local vww = sprayerSelf.spec_variableWorkWidth
            if not vww or not vww.sections or #vww.sections == 0 then return end

            -- Clear suppression tracking from the previous work-area pass.
            -- Each appended hook writes to _sfSuppressedSections directly when it
            -- suppresses a section. Clearing here (before the original + our hooks run)
            -- ensures only THIS tick's suppression is visible to the visual effects hook.
            -- Do NOT infer suppression by comparing before/after states - that would
            -- falsely capture VWW's own section management as "suppressed by us".
            local sfSup = sprayerSelf._sfSuppressedSections
            if sfSup then
                for k in pairs(sfSup) do sfSup[k] = nil end
            end

            -- Reuse existing table to avoid per-tick allocation
            local saved = sprayerSelf._sfSavedSectionStates
            if not saved then
                saved = {}
                sprayerSelf._sfSavedSectionStates = saved
            end

            -- Cache root world position once; the three appended hooks read this
            -- cache instead of calling getWorldTranslation independently.
            local rx, _, rz = getWorldTranslation(sprayerSelf.rootNode)
            -- Distance driven, for overlap prevention's own-stamp grace
            -- (HookManager.isCellSprayedEarlier). Accumulated here because this prepend
            -- runs every tick, spraying or not (WorkArea:onUpdateTick raises the event
            -- unconditionally), so a headland turn with the boom off still counts.
            local prevX, prevZ = sprayerSelf._sfRootX, sprayerSelf._sfRootZ
            local step = 0
            if rx and prevX then
                local ddx, ddz = rx - prevX, rz - prevZ
                step = math.sqrt(ddx * ddx + ddz * ddz)
            end
            sprayerSelf._sfOdoM = (sprayerSelf._sfOdoM or 0) + step
            sprayerSelf._sfRootX = rx
            sprayerSelf._sfRootZ = rz

            -- Overlap-suppressed sections have isActive=false from the previous frame.
            -- Saving that false means the preserver would restore false when overlap clears,
            -- permanently locking the section. Treat any overlap-suppressed section as
            -- "would be active" so it can recover once its tip leaves sprayed ground.
            local prevOverlapSup = sprayerSelf._sfOverlapSuppressedSections

            -- Cache each section's tip node world position so all hooks can
            -- reuse it without redundant pcall(getWorldTranslation) calls.
            if rx then
                local tips = sprayerSelf._sfSectionTip
                if not tips then
                    tips = {}
                    sprayerSelf._sfSectionTip = tips
                end
                for i, section in ipairs(vww.sections) do
                    saved[i] = (prevOverlapSup and prevOverlapSup[i] ~= nil) and true or section.isActive
                    -- Choose the node that is FURTHEST from the vehicle root as the tip.
                    -- The outer boom edge is always further from the root than any inner node,
                    -- so distance is a reliable discriminator across all sprayer configurations:
                    --   • JD R700i/R975i: maxWidthNode marks inner transitions; workArea.width
                    --     is further and correctly reaches the outer tip.
                    --   • Vanilla / other sprayers: maxWidthNode is at the outer tip; it is
                    --     further than the workArea.width node, so it wins.
                    --   • Sprayers with no maxWidthNode (e.g. Condor): workArea.width is the
                    --     only candidate and is used directly.
                    local bestDistSq = -1
                    local bestX, bestZ = nil, nil

                    local function tryNode(node)
                        if not node then return end
                        local ok, wx, _, wz = pcall(getWorldTranslation, node)
                        if not ok or not wx then return end
                        local dx = wx - rx
                        local dz = wz - rz
                        local d2 = dx * dx + dz * dz
                        if d2 > bestDistSq then
                            bestDistSq = d2
                            bestX = wx
                            bestZ = wz
                        end
                    end

                    tryNode(section.maxWidthNode)
                    local waSpec = sprayerSelf.spec_workArea
                    if waSpec and waSpec.workAreas then
                        for _, wa in ipairs(waSpec.workAreas) do
                            if wa.sectionIndex == i then
                                tryNode(wa.width)
                            end
                        end
                    end

                    if bestX then
                        local t = tips[i]
                        if not t then t = {}; tips[i] = t end
                        t[1] = bestX; t[2] = bestZ
                    else
                        tips[i] = nil
                    end
                end

                -- Boom-line centre and own-stamp grace for overlap prevention and
                -- the fieldBoundaryControl overlap check.
                local zone = SoilConstants.ZONE
                sprayerSelf._sfBoomCentreX, sprayerSelf._sfBoomCentreZ, sprayerSelf._sfOverlapGraceM =
                    HookManager.computeOverlapBoomGeometry(tips, rx, rz, zone and zone.OVERLAP_GRACE_M or 15)
            else
                for i, section in ipairs(vww.sections) do
                    saved[i] = (prevOverlapSup and prevOverlapSup[i] ~= nil) and true or section.isActive
                end
            end
        end
    )
    self:register(Sprayer, "onStartWorkAreaProcessing", origStart,
        "Sprayer.onStartWorkAreaProcessing (SF section state saver)")

    -- APPEND to onEndWorkAreaProcessing: restore section states after
    -- work areas have been processed for this tick.
    if type(Sprayer.onEndWorkAreaProcessing) == "function" then
        local origEnd = Sprayer.onEndWorkAreaProcessing
        Sprayer.onEndWorkAreaProcessing = Utils.appendedFunction(
            Sprayer.onEndWorkAreaProcessing,
            function(sprayerSelf, dt, hasProcessed)
                local saved = sprayerSelf._sfSavedSectionStates
                if not saved then return end
                local vww = sprayerSelf.spec_variableWorkWidth
                if vww and vww.sections then
                    -- Don't restore sections suppressed by overlap prevention -
                    -- they must stay isActive=false so SFNozzleEffects fades them out.
                    local overlapSup = sprayerSelf._sfOverlapSuppressedSections
                    for i, section in ipairs(vww.sections) do
                        if saved[i] ~= nil and (not overlapSup or not overlapSup[i]) then
                            section.isActive = saved[i]
                        end
                    end
                end
                sprayerSelf._sfSavedSectionStates = nil
            end
        )
        self:register(Sprayer, "onEndWorkAreaProcessing", origEnd,
            "Sprayer.onEndWorkAreaProcessing (SF section state restorer)")
    else
        SoilLogger.warning("[SectionPreserver] Sprayer.onEndWorkAreaProcessing not found - restore hook skipped")
    end

    SoilLogger.info("[OK] SF section state preserver installed - VWW width control (CTRL+Z) protected from suppression hooks")
    return true
end

--- Register a cleanup-only hook (e.g. message center subscriptions).
---@param name string A human-readable name for logging
---@param cleanupFn function Called during uninstallAll() to undo the hook
function HookManager:registerCleanup(name, cleanupFn)
    table.insert(self.hooks, {
        name = name,
        cleanup = cleanupFn
    })
end

-- =========================================================
-- RSF-F196 V12c: the OWNED registered-function layer
-- =========================================================
-- A registered specialization function (SpecializationUtil.registerFunction,
-- SpecializationUtil.lua:38) is COPIED: finalizeTypes reads the class function
-- into every vehicle type's `functions` table at game boot (TypeManager.lua:185-
-- 199; FillUnit.lua:197, Sprayer.lua:81-82), and Vehicle:load copies the type
-- table onto each instance (SpecializationUtil.copyTypeFunctionsInto :141-145,
-- from Vehicle.lua:486). This mod installs from installAll at mission load, long
-- after both copies, so a class-level patch reaches NO loaded vehicle. That is
-- how the purchase-refill FillUnit hook shipped for weeks without ever firing:
-- "BUY SUCCESS (FillUnit hook)" could not happen in production.
--
-- One installer, three surfaces, ONE owner record per reference:
--   (i)   the class slot, wrapped from its current value (a composed chain such as
--         Utils.overwrittenFunction(FillUnit, SowingMachine) is wrapped, never
--         bypassed);
--   (ii)  every vehicle type carrying the relevant specialization whose functions
--         table holds the slot, wrapping the function ACTUALLY present there;
--   (iii) every live instance holding a raw copy of the slot (rawget), reusing the
--         type wrapper when the raw pointer equals a type predecessor so one type
--         gets one wrapper, not one per vehicle.
-- The installer refuses to wrap a slot already holding one of its own wrappers,
-- so a retry cannot stack layers. Late vehicles get exactly one wrapper through
-- ensureOwnedLayers, called from the FillUnit onPostLoad prepend (raised at
-- Vehicle.lua:905, after the copy at :486). ONE cleanup restores a slot only if
-- it still holds the recorded wrapper, so a later owner's replacement is left.
-- Written as a reusable method taking (class, funcName, factory) on purpose:
-- RSF-741 item 9 tags the same shape once per surface and reuses this.

--- Install one owned layer on a registered function.
---@param class table        the specialization class (FillUnit, Sprayer)
---@param funcName string    the registered function's name
---@param makeWrapper fun(predecessor:function):function  the factory
---@param specName string    the specialization a type must carry ("fillUnit", "sprayer")
---@param label string|nil   for the cleanup entry
---@return table record      the layer record (also kept on self._f196Layers)
function HookManager:installOwnedRegisteredFunctionLayer(class, funcName, makeWrapper, specName, label)
    self._f196Layers = self._f196Layers or {}
    local existing = self._f196Layers[funcName]
    if existing ~= nil then return existing end

    local layer = {
        owner = "F196", class = class, funcName = funcName, specName = specName,
        makeWrapper = makeWrapper,
        refs = {},          -- { slot, predecessor, wrapper } per reference wrapped
        wrappers = {},      -- wrapper -> true, the set of this layer's own closures
        typeWrappers = {},  -- predecessor -> wrapper, shared between a type and its instances
    }
    local function wrapSlot(slot, predecessor, reuse)
        if type(predecessor) ~= "function" or layer.wrappers[predecessor] then return nil end
        local wrapper = reuse and layer.typeWrappers[predecessor] or nil
        if wrapper == nil then
            wrapper = makeWrapper(predecessor)
            layer.wrappers[wrapper] = true
            if reuse then layer.typeWrappers[predecessor] = wrapper end
        end
        slot[funcName] = wrapper
        layer.refs[#layer.refs + 1] = { slot = slot, predecessor = predecessor, wrapper = wrapper }
        return wrapper
    end
    layer.wrapSlot = wrapSlot

    -- (i) the class
    if type(class) == "table" then
        wrapSlot(class, rawget(class, funcName), false)
    end
    -- (ii) every type carrying the specialization; the function present there is
    -- the predecessor, whatever chain it already is.
    local types = g_vehicleTypeManager and g_vehicleTypeManager.types
    if type(types) == "table" then
        for _, typeDef in pairs(types) do
            local carries = typeDef and typeDef.specializationsByName and typeDef.specializationsByName[specName]
            if carries and typeDef.functions and typeDef.functions[funcName] ~= nil then
                wrapSlot(typeDef.functions, typeDef.functions[funcName], true)
            end
        end
    end
    -- (iii) every live instance holding a raw copy
    local vList = (g_currentMission and g_currentMission.vehicleSystem and g_currentMission.vehicleSystem.vehicles)
        or (g_currentMission and g_currentMission.vehicles) or {}
    for _, vehicle in pairs(vList) do
        if type(vehicle) == "table" and rawget(vehicle, funcName) ~= nil then
            wrapSlot(vehicle, rawget(vehicle, funcName), true)
        end
    end

    self._f196Layers[funcName] = layer
    self:registerCleanup(label or (funcName .. " (F196 owned layer)"), function()
        for _, ref in ipairs(layer.refs) do
            if ref.slot[funcName] == ref.wrapper then
                ref.slot[funcName] = ref.predecessor
            end
        end
        if self._f196Layers then self._f196Layers[funcName] = nil end
    end)
    SoilLogger.debug("[F196] owned layer on %s: %d reference(s) wrapped", funcName, #layer.refs)
    return layer
end

--- Give a late vehicle exactly one wrapper per installed layer. A vehicle whose
--- slot already holds a layer wrapper (its type was patched before it loaded, so
--- the copy at Vehicle.lua:486 brought the wrapper) gets nothing.
---@param vehicle table
---@return number wrapped
function HookManager:ensureOwnedLayers(vehicle)
    local layers = self._f196Layers
    if type(layers) ~= "table" or type(vehicle) ~= "table" then return 0 end
    local wrapped = 0
    for funcName, layer in pairs(layers) do
        local raw = rawget(vehicle, funcName)
        if raw ~= nil and layer.wrapSlot(vehicle, raw, true) ~= nil then
            wrapped = wrapped + 1
        end
    end
    return wrapped
end

--- Re-sweep the live vehicle list through ensureOwnedLayers. Kept for callers
--- of the old propagation pass (it used to assign the CLASS wrapper over every
--- type and instance); the layers now wrap at install and this only catches a
--- vehicle listed since. Idempotent.
---@return number wrapped
function HookManager:propagateExternalFillHookToLiveVehicles()
    local vList = (g_currentMission and g_currentMission.vehicleSystem and g_currentMission.vehicleSystem.vehicles)
        or (g_currentMission and g_currentMission.vehicles) or {}
    local wrapped = 0
    for _, vehicle in pairs(vList) do
        wrapped = wrapped + self:ensureOwnedLayers(vehicle)
    end
    return wrapped
end

--- True when a function is one of this manager's F196 layer wrappers.
function HookManager:isOwnedLayerWrapper(fn)
    local layers = self._f196Layers
    if type(layers) ~= "table" or fn == nil then return false end
    for _, layer in pairs(layers) do
        if layer.wrappers[fn] then return true end
    end
    return false
end

-- =========================================================
-- RSF-F196 V13: the native-drain token
-- =========================================================
-- Native drains the spray vehicle from Sprayer:onEndWorkAreaProcessing
-- (Sprayer.lua:938-957): if self.isServer and wap.isActive and wap.sprayVehicle
-- ~= nil, it calls sprayVehicle:addFillUnitFillLevel(ownerFarmId,
-- wap.sprayVehicleFillUnitIndex, -usage, wap.sprayFillType, ToolType.UNDEFINED,
-- unloadInfo) (:950). The receiver is the SPRAY VEHICLE, not always self. A
-- prepend here stores a token on that vehicle holding exactly the call native
-- will make: {fuIdx, delta, fillType}. The FillUnit layer below consumes a token
-- only on the exact match; every UNTOKENED delta (-math.huge, emptyAllFillUnits,
-- the settings drain, the residual snap, stream sync, SoilDrainVehicle) delegates
-- to its predecessor. An append clears any token native did not consume, the
-- guard for a propagation miss. Installed LAST in installAll so this prepend is
-- the outermost wrapper and sees the FINAL wap.usage: the writers (R2, the rate
-- multiplier, AI-1) all sit inside it.
function HookManager:installDrainTokenHook()
    if not Sprayer or type(Sprayer.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("[F196] V13 drain token: Sprayer.onEndWorkAreaProcessing not available - skipping")
        return false
    end
    local hookMgrRef = self
    local original = Sprayer.onEndWorkAreaProcessing
    local function tokenFor(sprayerSelf)
        local spec = sprayerSelf and sprayerSelf.spec_sprayer
        local wap = spec and spec.workAreaParameters
        if wap == nil or not sprayerSelf.isServer or wap.isActive ~= true then return nil, nil end
        local target = wap.sprayVehicle
        local usage = wap.usage
        if target == nil or type(usage) ~= "number" or usage ~= usage or usage <= 0 or usage == math.huge then
            return nil, nil
        end
        return target, { fuIdx = wap.sprayVehicleFillUnitIndex, delta = -usage, fillType = wap.sprayFillType }
    end
    local withPrepend = Utils.prependedFunction(original, function(sprayerSelf)
        local target, token = tokenFor(sprayerSelf)
        if target ~= nil then
            -- [SF-73] a target dose cycle rides the token, so the applied delta FillUnit
            -- returns for exactly native's call lands on the cycle's record
            local ta = hookMgrRef:getTargetApplication()
            if ta ~= nil then token.sf73Cycle = ta:tokenCycle(sprayerSelf) end
            target._sfF196DrainToken = token
        end
    end)
    Sprayer.onEndWorkAreaProcessing = Utils.appendedFunction(withPrepend, function(sprayerSelf)
        local spec = sprayerSelf and sprayerSelf.spec_sprayer
        local target = spec and spec.workAreaParameters and spec.workAreaParameters.sprayVehicle
        if type(target) == "table" and target._sfF196DrainToken ~= nil then
            target._sfF196DrainToken = nil
        end
        -- #1154: after native and every other hook, take out of the tank the litres the credit
        -- applied this tick when the game did not drain them.
        local okDrain, errDrain = pcall(HookManager.drainCreditedLitres, sprayerSelf)
        if not okDrain and not hookMgrRef._sf1154DrainErrLogged then
            hookMgrRef._sf1154DrainErrLogged = true
            SoilLogger.warning("[#1154] credited-litres drain failed: %s", tostring(errDrain))
        end
    end)
    self:register(Sprayer, "onEndWorkAreaProcessing", original, "Sprayer.onEndWorkAreaProcessing (F196 V13 drain token)")
    SoilLogger.info("[OK] F196 V13 drain token installed on Sprayer.onEndWorkAreaProcessing")
    return true
end

--- #1154: the game drains the spray vehicle only when the sprayer's wap.isActive is true
--- (Sprayer.lua onEndWorkAreaProcessing), but Soil credits the soil on every tick it sees product
--- used, active or not (the area hook must not gate on isActive: #764). A tick on which isActive is
--- false therefore credited nutrients for product that never left the tank. This is the one place
--- that closes that gap: the litres the credit applied this tick (HookManager's area hook, counted in
--- applySingle) leave the spray vehicle through the same call native makes, and only when native did
--- not make it. Server only. Nothing is drained for external fill (buy mode: wap.sprayVehicle is nil),
--- for a pass the overlap gate refused (it credits nothing), or for a target dose (its litres are
--- physical already, and the mark is never set for one).
---@param sprayerSelf table the sprayer whose onEndWorkAreaProcessing just ran
---@return boolean drained true when litres were taken out
function HookManager.drainCreditedLitres(sprayerSelf)
    if type(sprayerSelf) ~= "table" then return false end
    local credited = sprayerSelf._sfCreditedLitersThisTick
    if credited == nil then return false end
    sprayerSelf._sfCreditedLitersThisTick = nil   -- a mark never outlives its tick
    if type(credited) ~= "number" or credited ~= credited or credited <= 0 or credited == math.huge then
        return false
    end
    local spec = sprayerSelf.spec_sprayer
    local wap = spec and spec.workAreaParameters
    if wap == nil or not sprayerSelf.isServer or wap.isActive == true then
        return false   -- native drained this tick, or this is a client
    end
    local target = wap.sprayVehicle
    local fuIdx = wap.sprayVehicleFillUnitIndex
    if type(target) ~= "table" or fuIdx == nil then
        return false   -- external fill (buy mode) or no tank: nothing to take out
    end
    -- The product that is physically in that tank: wap.sprayFillType can name another type on a
    -- multi-tank machine (#708), and a removal must name the unit's own type.
    local fillType = wap.sprayFillType
    local okType, tankType = pcall(target.getFillUnitFillType, target, fuIdx)
    if okType and tankType ~= nil and tankType ~= FillType.UNKNOWN then
        fillType = tankType
    end
    if fillType == nil or fillType == FillType.UNKNOWN then
        return false
    end
    -- The arguments native passes (Sprayer.lua onEndWorkAreaProcessing).
    local unloadInfo = nil
    if type(sprayerSelf.getFillVolumeUnloadInfo) == "function" then
        local unloadInfoIndex = spec.unloadInfoIndex
        local okSpray, sprayType = pcall(sprayerSelf.getActiveSprayType, sprayerSelf)
        if okSpray and sprayType ~= nil then
            unloadInfoIndex = sprayType.unloadInfoIndex
        end
        local okInfo, info = pcall(sprayerSelf.getFillVolumeUnloadInfo, sprayerSelf, unloadInfoIndex)
        if okInfo then unloadInfo = info end
    end
    local farmId = nil
    if type(sprayerSelf.getOwnerFarmId) == "function" then
        farmId = sprayerSelf:getOwnerFarmId()
    end
    if farmId == nil then farmId = target.ownerFarmId end
    pcall(HookManager.logInactiveWorkAreasOnce, sprayerSelf, fillType, credited)
    local okDrain, err = pcall(target.addFillUnitFillLevel, target, farmId, fuIdx, -credited, fillType, ToolType.UNDEFINED, unloadInfo)
    if not okDrain then
        SoilLogger.debug("[#1154] drain of %.4f L failed: %s", credited, tostring(err))
        return false
    end
    return true
end

--- #1154 diagnostic: the first time a sprayer model reaches the drain above (the game counted
--- its pass inactive while Soil credited product), write ONE log line naming, for each of its
--- spray work areas, the spray-type slot it is bound to, which fill types that slot lists, and
--- whether the slot and the work area count as active. From game 1.25 a work area asks its OWN
--- slot, so a work area bound to a slot that does not list the tank's product stays inactive; one
--- log.txt from an affected player then names the cause without needing the vehicle files. At
--- most DRAIN_DIAG_MAX lines per session, each sprayer model once. The model is named by the last
--- two parts of its config path (no player folder). Reads only; never raises into the caller.
HookManager.DRAIN_DIAG_MAX = 3
---@param sprayerSelf table the sprayer whose pass was inactive
---@param tankFillType number the fill type index in the tank
---@param credited number the litres credited this tick
---@return boolean logged true when a line was written
function HookManager.logInactiveWorkAreasOnce(sprayerSelf, tankFillType, credited)
    local seen = HookManager._sf1154DiagSeen
    if seen == nil then
        seen = { count = 0, keys = {} }
        HookManager._sf1154DiagSeen = seen
    end
    if seen.count >= HookManager.DRAIN_DIAG_MAX then return false end
    local cfg = tostring(sprayerSelf.configFileName or "?")
    local key = cfg:match("([^/\\]+[/\\][^/\\]+)$") or cfg:match("([^/\\]+)$") or cfg
    if seen.keys[key] then return false end
    seen.keys[key] = true
    seen.count = seen.count + 1

    -- The sprayer's own name (brand and model), so the line reads as a machine and not only a path.
    local fullName = nil
    if type(sprayerSelf.getFullName) == "function" then
        local okName, resName = pcall(sprayerSelf.getFullName, sprayerSelf)
        if okName and type(resName) == "string" and resName ~= "" then fullName = resName end
    end
    local ftDef = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(tankFillType)
    local ftName = ftDef and ftDef.name or tostring(tankFillType)
    local spec = sprayerSelf.spec_sprayer
    local slots = spec and spec.sprayTypes
    local parts = {}
    local waSpec = sprayerSelf.spec_workArea
    if type(waSpec) == "table" and type(waSpec.workAreas) == "table" then
        for i, wa in ipairs(waSpec.workAreas) do
            if type(wa) == "table" and wa.functionName == "processSprayerArea" and #parts < 6 then
                local slot = (type(wa.sprayType) == "number" and type(slots) == "table") and slots[wa.sprayType] or nil
                local names, slotActive = "no slot", "na"
                if type(slot) == "table" then
                    names = type(slot.fillTypes) == "table" and table.concat(slot.fillTypes, ",") or "any product"
                    local okSlot, resSlot = pcall(sprayerSelf.getIsSprayTypeActive, sprayerSelf, slot)
                    if okSlot then slotActive = tostring(resSlot) end
                end
                local areaActive = "na"
                local okArea, resArea = pcall(sprayerSelf.getIsWorkAreaActive, sprayerSelf, wa)
                if okArea then areaActive = tostring(resArea) end
                parts[#parts + 1] = string.format("wa%d slot=%s {%s} slotActive=%s areaActive=%s",
                    i, tostring(wa.sprayType), names, slotActive, areaActive)
            end
        end
    end
    SoilLogger.info("[#1154 diag] %s (%s): tank holds %s, %.4f L credited while the game counted the pass inactive; slots=%s; work areas: %s",
        key, fullName or "unnamed", ftName, tonumber(credited) or 0, type(slots) == "table" and tostring(#slots) or "na",
        #parts > 0 and table.concat(parts, "; ") or "none")
    return true
end

--- True when a FillUnit call matches the token native was about to make.
---@return boolean
function HookManager.drainTokenMatches(token, fillUnitIndex, fillLevelDelta, fillTypeIndex)
    if type(token) ~= "table" or type(fillLevelDelta) ~= "number" then return false end
    if fillLevelDelta ~= fillLevelDelta or fillLevelDelta >= 0 or fillLevelDelta == -math.huge then return false end
    return token.fuIdx == fillUnitIndex and token.delta == fillLevelDelta and token.fillType == fillTypeIndex
end

-- =========================================================
-- HOOK 1: Harvest events (Cutter.onEndWorkAreaProcessing)
-- =========================================================
-- Combine.addCutterArea is an ordinary copied method (RSF-F226 item 5): it is
-- registered on the vehicle type (Combine.lua:109), copied onto each vehicle at
-- load (SpecializationUtil.lua:141-145) and called on the vehicle as
-- combineVehicle:addCutterArea(...) (Cutter.lua:801). WorkArea never captures it.
-- A class-level wrap alone misses the copy each vehicle holds, which is why this
-- hook patches the vehicle instances and reaches later ones through its
-- VehicleSystem.addVehicle late patch.
-- Cutter.onEndWorkAreaProcessing IS an event listener (dynamic dispatch).
-- It runs AFTER processCutterArea accumulates workAreaParameters this tick,
-- and AFTER calling combineVehicle:addCutterArea internally, so all harvest
-- data (area, liters, fruitType, strawRatio) is valid and accessible.
--
-- COMPATIBILITY NOTE (RealisticHarvesting / issue #284):
-- RealisticHarvesting uses SpecializationUtil.registerOverwrittenFunction for
-- addCutterArea, giving it a superFunc chain.  If SF wraps Combine.addCutterArea
-- at the class level AFTER RHM registers, SF's wrapper becomes RHM's superFunc.
-- RHM calls superFunc(self, area, realArea, inputFruitType, ...) where the 3rd
-- argument is realArea (pixel count, e.g. ~1500), NOT liters.  The old SF code
-- read arg 3 as "liters", multiplied by yieldModifier, and returned the result -
-- so RHM received a garbage retLiters value and its HUD showed 0 for yield,
-- crop loss, and engine load.
--
-- Fix: addCutterArea is now used ONLY for soil nutrient tracking (field detection
-- + onHarvest).  The yield modifier is applied in a separate per-cutter
-- processCutterArea delta wrapper (see installZoneYieldCutterHook below) which
-- scales the newly-added multiplier-area delta on the live work-area pointer.
---@return boolean success True if hook installed successfully
function HookManager:installHarvestHook()
    if not Cutter or type(Cutter.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("Could not install harvest hook - Cutter.onEndWorkAreaProcessing not available")
        return false
    end
    if not Combine or type(Combine.addCutterArea) ~= "function" then
        SoilLogger.warning("Could not install harvest hook - Combine.addCutterArea not available")
        return false
    end

    local original = Combine.addCutterArea
    -- NOTE: We CANNOT use Utils.appendedFunction here because it discards the
    -- original's return value, returning whatever the appended function returns
    -- (nil). Cutter.lua:1085 does `if appliedDelta > 0` on that return value,
    -- which causes "attempt to compare number < nil". We use a manual wrapper
    -- that captures and forwards the original's return value instead.
    --
    -- The wrapper no longer modifies the liters argument - yield reduction is
    -- handled by installZoneYieldCutterHook (the processCutterArea delta wrapper).
    -- This makes the hook argument-order-agnostic and safe regardless of what
    -- other mods pass as the 3rd positional argument.
    --
    -- COMPATIBILITY (issue #284): instance patching wraps the existing vehicle
    -- function rather than replacing it, preserving any other mod's specialization
    -- chain (e.g. RealisticHarvesting's registerOverwrittenFunction for addCutterArea).
    local function makeHarvestWrapper(chainFn)
        return function(combineSelf, area, liters, inputFruitType, outputFillType, strawRatio, farmId, cutterLoad)
            SoilLogger.debug("Harvest hook entered: isServer=%s area=%.1f liters=%.0f fruit=%s",
                tostring(combineSelf.isServer), area or 0, liters or 0, tostring(inputFruitType))

            -- RSF-741 items 7 and 8: consume the cutter-end token for THIS combine before the
            -- original runs (the additive branch is judged on the tank as it stands). The live
            -- arguments are the truth; a missing token is a no-op.
            local uwPrepared = nil
            local HCU = HarvestContractUnderwrite
            if combineSelf.isServer and HCU ~= nil and HCU._token ~= nil and HCU.takeToken ~= nil then
                local okTok, prep = pcall(HCU.takeToken, combineSelf, liters, inputFruitType, outputFillType)
                if okTok then uwPrepared = prep end
            end

            -- Detect field for nutrient depletion tracking (onHarvest).
            -- Yield modifier is NO LONGER applied here - see installZoneYieldCutterHook.
            local detectedFieldId = nil
            local detectedX, detectedZ = nil, nil

            -- NOTE: liters=0 is normal in swath/windrow mode (isSwathActive=true on the combine).
            -- The crop is deposited on the ground rather than collected in the hopper.
            -- We still deplete nutrients (the soil grew the biomass regardless of collection method);
            -- updateFieldNutrients handles the liters=0 case via area-based estimation.
            -- Field detection for nutrient depletion + straw birth.
            -- NOTE: straw birth does NOT gate on nutrientCycles: a player who turns
            -- nutrient cycling off should still get straw that remembers when it was
            -- cut (Arissani ruling 2026-07-30). The birth uses the same detection.
            if combineSelf.isServer
                and g_SoilFertilityManager
                and g_SoilFertilityManager.soilSystem
                and g_SoilFertilityManager.settings.enabled
                and inputFruitType and inputFruitType > 0
                and area and area > 0
            then
                local ok, errMsg = pcall(function()
                    local x, _, z = getWorldTranslation(combineSelf.rootNode)
                    if not x then
                        SoilLogger.debug("Harvest hook: skipped (rootNode translation failed)")
                        return
                    end

                    local fieldId = nil
                    if g_fieldManager and type(g_fieldManager.getFieldAtWorldPosition) == "function" then
                        local field = g_fieldManager:getFieldAtWorldPosition(x, z)
                        if field and field.farmland then
                            fieldId = field.farmland.id
                        end
                    end
                    if not fieldId and g_farmlandManager then
                        local farmland = g_farmlandManager:getFarmlandAtWorldPosition(x, z)
                        if farmland then fieldId = farmland.id end
                    end
                    -- Fallback: combine rootNode (mid-rear body) can exit the field polygon
                    -- on large headers. Try attached cutter/header positions instead.
                    if not fieldId or fieldId <= 0 then
                        local attachedImpls = combineSelf.spec_attacherJoints and combineSelf.spec_attacherJoints.attachedImplements
                        if attachedImpls then
                            for _, impl in ipairs(attachedImpls) do
                                local obj = impl and impl.object
                                if obj then
                                    local ix, _, iz = getWorldTranslation(obj.rootNode)
                                    if ix then
                                        if g_fieldManager and type(g_fieldManager.getFieldAtWorldPosition) == "function" then
                                            local f = g_fieldManager:getFieldAtWorldPosition(ix, iz)
                                            if f and f.farmland then fieldId = f.farmland.id end
                                        end
                                        if not fieldId and g_farmlandManager then
                                            local fl = g_farmlandManager:getFarmlandAtWorldPosition(ix, iz)
                                            if fl then fieldId = fl.id end
                                        end
                                    end
                                    if (not fieldId or fieldId <= 0) and obj.spec_workArea and obj.spec_workArea.workAreas then
                                        for _, wa in ipairs(obj.spec_workArea.workAreas) do
                                            if wa.start then
                                                local sx, _, sz = getWorldTranslation(wa.start)
                                                if sx then
                                                    if g_fieldManager and type(g_fieldManager.getFieldAtWorldPosition) == "function" then
                                                        local f = g_fieldManager:getFieldAtWorldPosition(sx, sz)
                                                        if f and f.farmland then fieldId = f.farmland.id end
                                                    end
                                                    if not fieldId and g_farmlandManager then
                                                        local fl = g_farmlandManager:getFarmlandAtWorldPosition(sx, sz)
                                                        if fl then fieldId = fl.id end
                                                    end
                                                end
                                            end
                                            if fieldId and fieldId > 0 then break end
                                        end
                                    end
                                end
                                if fieldId and fieldId > 0 then break end
                            end
                        end
                    end
                    if not fieldId or fieldId <= 0 then
                        SoilLogger.debug("Harvest hook: skipped (no field at pos x=%.1f z=%.1f)", x, z)
                        return
                    end

                    detectedFieldId = fieldId
                    detectedX, detectedZ = x, z
                    SoilLogger.debug("Harvest hook: Field %d, Crop %d, area=%.1fm2 (yield modifier applied at the cutter)",
                        fieldId, inputFruitType, area)
                end)

                -- STRAW BIRTH DOES NOT LIVE HERE ANY MORE. It used to, and it could
                -- never have fired, for two independent reasons:
                --
                --   1. It gated on `combineSelf:getIsSwathActive()`. THAT METHOD DOES
                --      NOT EXIST, in the LUADOC, in lua-scripting, or in AI-reference.
                --      The `if combineSelf.getIsSwathActive` guard around it was
                --      therefore always false, the flag stayed false, and the block
                --      returned every single time whatever the player had set.
                --   2. It asked the COMBINE for `WorkAreaType.CUTTER` work areas. Those
                --      belong to the cutter, a separate attached vehicle
                --      (Cutter.md:483); a combine owns COMBINESWATH and COMBINECHOPPER
                --      (Combine.md:1407). So the polygon would have been nil anyway.
                --
                -- Confirmed dead by a live harvest: the hook logged its field line
                -- hundreds of times over a full wheat field and produced zero births.
                -- See installCombineSwathHook for where this belongs.

                if not ok then
                    SoilLogger.error("Harvest hook (field detection) failed: %s", tostring(errMsg))
                end
            else
                SoilLogger.debug("Harvest hook: skipped (isServer=%s enabled=%s fruit=%s area=%s)",
                    tostring(combineSelf.isServer),
                    tostring(g_SoilFertilityManager and g_SoilFertilityManager.settings.enabled),
                    tostring(inputFruitType), tostring(area))
            end

            -- Pass arguments completely untouched - we no longer modify liters here.
            local r1, r2, r3, r4, r5
            if uwPrepared ~= nil then
                -- Only a tokened call runs under pcall: an error faults the named record and
                -- then travels on unchanged.
                local res = { pcall(chainFn, combineSelf, area, liters, inputFruitType, outputFillType, strawRatio, farmId, cutterLoad) }
                if not res[1] then
                    pcall(HCU.faultPrepared, uwPrepared, "Combine.addCutterArea raised")
                    error(res[2], 0)
                end
                r1, r2, r3, r4, r5 = res[2], res[3], res[4], res[5], res[6]
                pcall(HCU.recordApplied, uwPrepared, r1)
            else
                r1, r2, r3, r4, r5 = chainFn(combineSelf, area, liters, inputFruitType, outputFillType, strawRatio, farmId, cutterLoad)
            end

            -- Nutrient depletion uses original (biological) liters - the soil depleted what
            -- the crop grew regardless of the yield modifier applied to the hopper.
            if detectedFieldId then
                local ok, errMsg = pcall(function()
                    g_SoilFertilityManager.soilSystem:onHarvest(detectedFieldId, inputFruitType, liters, strawRatio, area)
                end)
                if not ok then
                    SoilLogger.error("Harvest hook (nutrient update) failed: %s", tostring(errMsg))
                end

                -- POSITIONAL HARVEST CAPTURE: accumulate the area-weighted
                -- contamination tally on the vehicle. Server-side only. Inert
                -- when the module is absent (the handoff rides the
                -- feed-provenance build). Never touches the yield path.
                if combineSelf.isServer and PositionalCapture and PositionalCapture.ENABLED
                   and detectedX and detectedZ and area and area > 0 then
                    local okPc = pcall(function()
                        local soil = g_SoilFertilityManager.soilSystem
                        local field = soil and soil.fieldData and soil.fieldData[detectedFieldId]
                        PositionalCapture:accumulate(combineSelf, detectedFieldId, field, soil,
                            detectedX, detectedZ, area)
                    end)
                    if not okPc then
                        SoilLogger.debug("Harvest hook (positional capture) skipped: %s", tostring(errMsg))
                    end
                end

                -- OM-213 organic premium provenance: fold this harvest pass into the
                -- owning farm's organic fraction for the harvested fill type. The farmId
                -- is the engine-passed argument (dedi-safe; never the local-player read),
                -- and the field's certification state decides whether it counts as organic.
                if combineSelf.isServer
                    and farmId and farmId > 0
                    and outputFillType and outputFillType > 0
                    and g_SoilFertilityManager and g_SoilFertilityManager.organic then
                    local okOrg, errOrg = pcall(function()
                        g_SoilFertilityManager.organic:recordHarvest(detectedFieldId, farmId, outputFillType, liters)
                    end)
                    if not okOrg then
                        SoilLogger.error("Harvest hook (organic provenance) failed: %s", tostring(errOrg))
                    end
                end
            end

            -- Harvest trail: record combine position for in-world + minimap overlay
            if detectedFieldId and detectedX then
                pcall(function()
                    g_SoilFertilityManager.soilSystem:recordHarvestTrailPoint(detectedFieldId, detectedX, detectedZ)
                end)
            end

            -- Compaction from a harvester is laid by the traffic check
            -- (SoilFertilityManager:_checkVehicleCompaction), which visits every heavy
            -- vehicle including the combine and, since the move to 2 m pixels, lays its
            -- strip at any speed. The per-tick call from here went with that move.

            -- Forward original return values so Cutter.lua gets appliedDelta intact
            return r1, r2, r3, r4, r5
        end
    end

    Combine.addCutterArea = makeHarvestWrapper(original)
    self:register(Combine, "addCutterArea", original, "Combine.addCutterArea")

    -- FS25 specialization functions are copied to vehicle instances at spawn time,
    -- so vehicles already in memory have a stale reference to the pre-hook original.
    -- Wrap the existing instance function (not replace) to preserve other mods'
    -- specialization chains (e.g. RealisticHarvesting's addCutterArea overwrite).
    local patched = 0
    local vehicleSystem = g_currentMission and g_currentMission.vehicleSystem
    if vehicleSystem and vehicleSystem.vehicles then
        for _, vehicle in pairs(vehicleSystem.vehicles) do
            if vehicle.spec_combine and type(vehicle.addCutterArea) == "function" then
                vehicle.addCutterArea = makeHarvestWrapper(vehicle.addCutterArea)
                patched = patched + 1
            end
        end
    end

    -- Late-patch combines spawned AFTER hook installation.
    -- FS25's specialization system captures the Combine.addCutterArea reference at
    -- vehicle-type registration time (before our hook). New vehicles of combine types
    -- use that captured original as their instance method, bypassing the class-level
    -- replacement. Hooking VehicleSystem:addVehicle ensures every combine - including
    -- mod vehicles bought from the shop mid-session - gets the wrapper on first spawn.
    if type(VehicleSystem) == "table" and type(VehicleSystem.addVehicle) == "function" then
        local origAddVehicle = VehicleSystem.addVehicle
        VehicleSystem.addVehicle = function(vsSelf, vehicle)
            local r = origAddVehicle(vsSelf, vehicle)
            if vehicle and vehicle.spec_combine and type(vehicle.addCutterArea) == "function" then
                if vehicle.addCutterArea ~= Combine.addCutterArea then
                    vehicle.addCutterArea = makeHarvestWrapper(vehicle.addCutterArea)
                    SoilLogger.debug("[HarvestHook] Late-patched new combine: %s",
                        tostring(vehicle.configFileName or vehicle.typeName or "?"))
                end
            end
            return r
        end
        self:register(VehicleSystem, "addVehicle", origAddVehicle, "VehicleSystem.addVehicle (harvest late-patch)")
    end

    SoilLogger.info("[OK] Harvest hook installed (Combine.addCutterArea) - %d existing combines patched", patched)
    return true
end

-- =========================================================
-- HOOK 1b: Zone yield applied via the live Cutter pointer
-- =========================================================
-- Applies the SF-14 zone-yield scalar by wrapping Cutter.processCutterArea on
-- the surfaces the engine actually calls. The engine invokes
-- `workArea.processingFunction(self, workArea, dt)` (WorkArea.lua:178-183),
-- and that pointer is COPIED from `self[functionName]` at vehicle load
-- (WorkArea.lua:257-266), so a class-only hook is a failed install. We wrap
-- all four surfaces (class, registered type, live instance, live work-area
-- stored pointer) with one factory, retain every exact original, and register
-- cleanup for all four layers. The factory itself has no identity guard (RSF-F226
-- item 6): it wraps whatever it is handed. Stacking is prevented at the slot, where
-- a slot already holding one of its tagged wrappers is skipped (RSF-741 item 9,
-- HookManager._zoneYieldWrappers below).
--
-- The wrapper scales ONLY the newly-added multiplier-area delta
-- (`lastMultiplierArea` after minus before) by the pre-cut spatial scalar (or
-- the frozen field-average scalar), leaving the base Cutter chain to run
-- exactly once with unchanged arguments. An SCS multiplier already in the
-- stored chain stays inside the call and composes.
---@return boolean success True if hook installed successfully
function HookManager:installZoneYieldCutterHook()
    -- SF-14 ZONE YIELD CUTTER HOOK. Moves the yield quantity to the LIVE CUTTER
    -- pointer: the engine calls `workArea.processingFunction(self, workArea, dt)`
    -- (WorkArea.lua:178-183), and that pointer is COPIED from `self[functionName]`
    -- at vehicle load (WorkArea.lua:257-266). A class-only hook is therefore a
    -- FAILED install. We wrap all four surfaces the engine actually uses:
    --   1. Cutter.processCutterArea class (future registration);
    --   2. every registered cutter type's functions.processCutterArea;
    --   3. every live cutter instance's processCutterArea;
    --   4. every live CUTTER work area's stored processingFunction where
    --      functionName == "processCutterArea".
    -- The wrapper scales ONLY the newly-added multiplier-area delta by the
    -- pre-cut spatial scalar (or the frozen field-average scalar), leaving the
    -- base Cutter chain to run exactly once with unchanged arguments. An SCS
    -- multiplier already in the stored chain stays inside the call.
    if not Cutter or type(Cutter.processCutterArea) ~= "function" then
        SoilLogger.warning("Zone yield cutter hook: Cutter.processCutterArea not available -- skipped")
        return false
    end

    local hookMgrRef = self
    -- RSF-741 item 9: one tagged wrapper per callable. A slot already holding one of these
    -- is skipped, so a re-run cannot stack a second scaling (or a second capture) layer.
    HookManager._zoneYieldWrappers = HookManager._zoneYieldWrappers or setmetatable({}, { __mode = "k" })
    local zyTags = HookManager._zoneYieldWrappers

    -- One factory so the same delta-scaling logic wraps any chainFn.
    local function makeCutterWrapper(chainFn)
        local wrapper
        wrapper = function(cutterSelf, workArea, dt)
            -- Prepare the pre-cut context BEFORE the destructive base call so we
            -- snapshot lastMultiplierArea and resolve the scalar first.
            local context = nil
            local zoneYield = g_SoilFertilityManager and g_SoilFertilityManager.zoneYield
            if zoneYield ~= nil and type(zoneYield.preparePreCutContext) == "function"
               and cutterSelf.isServer
               and g_SoilFertilityManager
               and g_SoilFertilityManager.soilSystem
               and g_SoilFertilityManager.settings.enabled
            then
                local ok, ctx = pcall(function()
                    return zoneYield:preparePreCutContext(cutterSelf, workArea)
                end)
                if ok then context = ctx end
            end

            local spec = cutterSelf.spec_cutter
            local before = spec and spec.workAreaParameters and spec.workAreaParameters.lastMultiplierArea or 0

            -- Call the chain once; capture its return values unchanged.
            local r1, r2, r3, r4, r5 = chainFn(cutterSelf, workArea, dt)

            -- The native delta, before any SF scaling (RSF-741 item 5 reads it below).
            local added = 0
            if spec ~= nil and spec.workAreaParameters ~= nil then
                added = (spec.workAreaParameters.lastMultiplierArea or 0) - before
            end

            -- Scale only when we have a valid context (fruit + field resolved).
            if context ~= nil and spec ~= nil and spec.workAreaParameters ~= nil then
                if added > 0
                   and spec.workAreaParameters.lastFruitType == context.fruitTypeIndex
                   and context.fieldId and context.fieldId > 0
                then
                    local ok, errMsg = pcall(function()
                        -- The spatial scalar when SF-14 gave one (it also establishes the
                        -- persisted crop freeze once, as SF-14 built it). Every other path
                        -- (fallback, contract) is the baseline field-average scalar, which,
                        -- like the hopper hook it replaced, applies only with nutrient cycles
                        -- on (MAINTENANCE row 210).
                        local soilSystem = g_SoilFertilityManager.soilSystem
                        local scalar = 1.0
                        if context.path == "spatial" and type(context.scalar) == "number" then
                            soilSystem:computeYieldModifier(context.fieldId, context.fruitTypeIndex)
                            scalar = context.scalar
                        elseif g_SoilFertilityManager.settings.nutrientCycles then
                            scalar = soilSystem:computeYieldModifier(context.fieldId, context.fruitTypeIndex)
                            -- #1206: a field with a capture in force applies the limited
                            -- value on a cut that falls back to the field average too, so
                            -- the harvest and the monitor forecast name one number.
                            if zoneYield and type(zoneYield.limitedScalar) == "function" then
                                scalar = zoneYield:limitedScalar(context.fieldId, context.fruitTypeIndex, scalar)
                            end
                        end
                        -- SF-A3: the season's pest loss, frozen on this first positive
                        -- cut, on the spatial and the fallback path (1 on the contract
                        -- path and with nutrient cycles off).
                        if type(soilSystem.pestKeepAtCut) == "function" then
                            scalar = scalar * soilSystem:pestKeepAtCut(context)
                        end
                        if scalar ~= 1.0 then
                            spec.workAreaParameters.lastMultiplierArea = before + added * scalar
                        end
                        -- [SF-14 One Ground] Freeze the exact spatial or fallback
                        -- receipt on this first positive matching cut.
                        if zoneYield and type(zoneYield.onFirstCut) == "function" then
                            zoneYield:onFirstCut(context)
                        end
                        SoilLogger.debug("SF14_CUT field=%d fruit=%d path=%s base=%.3f sf=%.3f added=%.3f final=%.3f drag=%s",
                            context.fieldId, context.fruitTypeIndex, context.path or "none",
                            before, scalar, added, spec.workAreaParameters.lastMultiplierArea,
                            tostring(context.drag))
                    end)
                    if not ok then
                        SoilLogger.error("Zone yield cutter hook failed: %s", tostring(errMsg))
                    end
                end
            end

            -- RSF-741 item 5: the standing pair for the harvest underwrite. Healthy is the
            -- native delta, actual is what stands after SF scaling (equal when SF-14 had no
            -- context, a 1.0 scalar or a fruit mismatch). Server only; clients never capture.
            if cutterSelf.isServer and added > 0 and spec ~= nil and spec.workAreaParameters ~= nil
                and HarvestContractUnderwrite ~= nil and HarvestContractUnderwrite.onStandingArea ~= nil then
                local actual = (spec.workAreaParameters.lastMultiplierArea or 0) - before
                local okUw, errUw = pcall(HarvestContractUnderwrite.onStandingArea, cutterSelf, workArea, added, actual)
                if not okUw then
                    SoilLogger.debug("Harvest underwrite standing capture skipped: %s", tostring(errUw))
                end
            end

            return r1, r2, r3, r4, r5
        end
        zyTags[wrapper] = true
        return wrapper
    end

    -- Layer 1: Cutter class (future registration).
    local classOriginal = Cutter.processCutterArea
    if not zyTags[classOriginal] then
        Cutter.processCutterArea = makeCutterWrapper(classOriginal)
        hookMgrRef:register(Cutter, "processCutterArea", classOriginal, "Cutter.processCutterArea (zone yield)")
    end

    -- Layer 2: every registered cutter type's functions.processCutterArea.
    local typesPatched = 0
    local typeManager = g_vehicleTypeManager
    if typeManager and typeManager.types then
        for _, typeDef in pairs(typeManager.types) do
            local hasCutter = false
            if typeDef.specializationsByName and typeDef.specializationsByName.cutter then
                hasCutter = true
            elseif typeDef.specializations then
                for _, spec in ipairs(typeDef.specializations) do
                    if spec == Cutter or (spec and spec.specName == "cutter") then
                        hasCutter = true
                        break
                    end
                end
            end
            if hasCutter and typeDef.functions and typeDef.functions.processCutterArea
                and not zyTags[typeDef.functions.processCutterArea] then
                local origTypeFn = typeDef.functions.processCutterArea
                typeDef.functions.processCutterArea = makeCutterWrapper(origTypeFn)
                hookMgrRef:register(typeDef.functions, "processCutterArea", origTypeFn, "type.processCutterArea (zone yield)")
                typesPatched = typesPatched + 1
            end
        end
    end

    -- Layer 3: every live cutter instance's processCutterArea.
    local instancesPatched = 0
    if g_currentMission and g_currentMission.vehicleSystem and g_currentMission.vehicleSystem.vehicles then
        for _, vehicle in pairs(g_currentMission.vehicleSystem.vehicles) do
            if vehicle.spec_cutter and type(vehicle.processCutterArea) == "function"
                and not zyTags[vehicle.processCutterArea] then
                local origInst = vehicle.processCutterArea
                vehicle.processCutterArea = makeCutterWrapper(origInst)
                hookMgrRef:register(vehicle, "processCutterArea", origInst, "instance.processCutterArea (zone yield)")
                instancesPatched = instancesPatched + 1
            end
        end
    end

    -- Layer 4: every live CUTTER work area's stored processingFunction where
    -- functionName == "processCutterArea". This is the surface the engine calls.
    local workAreasPatched = 0
    if g_currentMission and g_currentMission.vehicleSystem and g_currentMission.vehicleSystem.vehicles then
        for _, vehicle in pairs(g_currentMission.vehicleSystem.vehicles) do
            if vehicle.spec_cutter and vehicle.spec_workArea and vehicle.spec_workArea.workAreas then
                for _, wa in ipairs(vehicle.spec_workArea.workAreas) do
                    if wa.functionName == "processCutterArea" and type(wa.processingFunction) == "function"
                        and not zyTags[wa.processingFunction] then
                        local origWa = wa.processingFunction
                        wa.processingFunction = makeCutterWrapper(origWa)
                        hookMgrRef:register(wa, "processingFunction", origWa, "workArea.processingFunction (zone yield)")
                        workAreasPatched = workAreasPatched + 1
                    end
                end
            end
        end
    end

    SoilLogger.info("SF14_HOOK_INSTALL class=1 types=%d instances=%d workAreas=%d",
        typesPatched, instancesPatched, workAreasPatched)
    return true
end

-- =========================================================
-- HOOK 1c: Mower / Swather (forage crops cut to windrow)
-- =========================================================
-- Hooks Mower.onEndWorkAreaProcessing to capture nutrient depletion for crops
-- that are CUT but not direct-threshed: grass, alfalfa, clover, mowed triticale, etc.
--
-- Why not the Cutter hook?
--   Cutter.processCutterArea only reads the STANDING-CROP density map - it returns
--   0 area for windrow-pickup passes, so Cutter.onEndWorkAreaProcessing never fires
--   for mowed-crop scenarios.
--
-- Area source:
--   spec_mower.workAreaParameters.lastChangedArea - density-map pixels where grass was
--     ACTUALLY cut this tick (not lastStatsArea, which is the TOTAL scanned footprint and,
--     with limitToField=false on manual mowing, includes already-cut ground and off-field
--     grass past the field polygon - that over-reports worked hectares and floors N/P/K in
--     one mowing session; #730, #706). changedArea naturally drops to 0 on repeat passes.
--   MathUtil.areaToHa(pixels, g_currentMission:getFruitPixelsToSqm()) converts to hectares.
--
-- Depletion is area-based (not liter-based) via SoilFertilitySystem:onMow().
-- SoilConstants.MOWER_HA_FACTOR calibrates per-ha depletion relative to grain crops.
---@return boolean success True if hook installed successfully
-- =========================================================
-- RSF-741 items 5, 6 and 9: the rest of the underwrite capture surface
-- =========================================================
-- The standing half rides installZoneYieldCutterHook and the Combine half rides
-- installHarvestHook. What remains is the pickup work-area function (a registered
-- function, COPIED into every vehicle type and instance and captured again as each work
-- area's processingFunction at load, WorkArea.lua loadWorkAreaFromXML) and the Cutter
-- start/end event listeners (dispatched through the Cutter class table at call time,
-- SpecializationUtil.raiseEvent, so one class wrapper reaches every cutter).

--- Install the pickup layer and the Cutter start/end wrappers. True only when all are live.
---@return boolean
function HookManager:installUnderwriteCaptureHooks()
    local HCU = HarvestContractUnderwrite
    if HCU == nil or Cutter == nil then return false end
    HookManager._underwriteWrappers = HookManager._underwriteWrappers or setmetatable({}, { __mode = "k" })
    local tags = HookManager._underwriteWrappers
    local refs = {}

    local function makePickupWrapper(chainFn)
        local wrapper = function(cutterSelf, workArea, dt)
            local r1, r2, r3, r4, r5 = chainFn(cutterSelf, workArea, dt)
            -- Server pickup positivity: the engine returns 1 only when pickedUpLiters > 0
            -- wrote lastLiters on the server (Cutter.lua processPickupCutterArea).
            if cutterSelf.isServer and type(r1) == "number" and r1 > 0 and HCU.onPickup ~= nil then
                local okUw, errUw = pcall(HCU.onPickup, cutterSelf, workArea)
                if not okUw then SoilLogger.debug("Harvest underwrite pickup capture skipped: %s", tostring(errUw)) end
            end
            return r1, r2, r3, r4, r5
        end
        tags[wrapper] = true
        return wrapper
    end
    local function wrapSlot(slot, key, fn, maker)
        if type(fn) ~= "function" or tags[fn] then return false end
        local wrapper = maker(fn)
        slot[key] = wrapper
        refs[#refs + 1] = { slot = slot, key = key, predecessor = fn, wrapper = wrapper }
        return true
    end

    -- (a) pickup: class, every cutter type, every live instance, every live pickup work area
    local pickupOk = type(Cutter.processPickupCutterArea) == "function"
    if pickupOk then
        wrapSlot(Cutter, "processPickupCutterArea", Cutter.processPickupCutterArea, makePickupWrapper)
        local types = g_vehicleTypeManager and g_vehicleTypeManager.types
        if type(types) == "table" then
            for _, typeDef in pairs(types) do
                local carries = typeDef and typeDef.specializationsByName and typeDef.specializationsByName.cutter
                if carries and typeDef.functions then
                    wrapSlot(typeDef.functions, "processPickupCutterArea", typeDef.functions.processPickupCutterArea, makePickupWrapper)
                end
            end
        end
        local vList = (g_currentMission and g_currentMission.vehicleSystem and g_currentMission.vehicleSystem.vehicles) or {}
        for _, vehicle in pairs(vList) do
            if type(vehicle) == "table" and vehicle.spec_cutter then
                wrapSlot(vehicle, "processPickupCutterArea", rawget(vehicle, "processPickupCutterArea"), makePickupWrapper)
                local areas = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
                if type(areas) == "table" then
                    for _, wa in ipairs(areas) do
                        if wa.functionName == "processPickupCutterArea" then
                            wrapSlot(wa, "processingFunction", wa.processingFunction, makePickupWrapper)
                        end
                    end
                end
            end
        end
    else
        SoilLogger.warning("Harvest underwrite: Cutter.processPickupCutterArea not available")
    end

    -- (b) Cutter start and end
    local startEndOk = type(Cutter.onStartWorkAreaProcessing) == "function"
        and type(Cutter.onEndWorkAreaProcessing) == "function"
    if startEndOk then
        wrapSlot(Cutter, "onStartWorkAreaProcessing", Cutter.onStartWorkAreaProcessing, function(orig)
            local wrapper = function(cutterSelf, ...)
                -- Item 6: start clears the pending material and binding.
                if cutterSelf.isServer then pcall(HCU.beginTick, cutterSelf) end
                return orig(cutterSelf, ...)
            end
            tags[wrapper] = true
            return wrapper
        end)
        wrapSlot(Cutter, "onEndWorkAreaProcessing", Cutter.onEndWorkAreaProcessing, function(orig)
            local wrapper = function(cutterSelf, ...)
                -- Item 6: end performs no spatial lookup; one unanimous mission gets a token,
                -- the base end runs (and calls the Combine, which consumes it), and the token
                -- and the pending tick are cleared after it returns, Combine called or not.
                local token = nil
                if cutterSelf.isServer then
                    local okT, tk = pcall(HCU.makeToken, cutterSelf)
                    if okT then token = tk end
                end
                HCU._token = token
                local okE, errE = pcall(orig, cutterSelf, ...)
                HCU._token = nil
                local spec = cutterSelf.spec_cutter
                if spec ~= nil then spec._sf741 = nil end
                if not okE then error(errE, 0) end
            end
            tags[wrapper] = true
            return wrapper
        end)
    else
        SoilLogger.warning("Harvest underwrite: Cutter start/end work-area events not available")
    end

    self:registerCleanup("Harvest underwrite capture (pickup layer, Cutter start/end)", function()
        for i = #refs, 1, -1 do
            local ref = refs[i]
            if ref.slot[ref.key] == ref.wrapper then ref.slot[ref.key] = ref.predecessor end
        end
        HCU._token = nil
    end)
    return pickupOk and startEndOk
end

--- The harvest underwrite, whole (RSF-741): the capture surface above plus the Combine and
--- standing halves (installHarvestHook, installZoneYieldCutterHook, which installAll runs
--- first), then the completion wrapper. Provenance is READY only when every one of them is
--- live; otherwise the underwrite stays vanilla passthrough (item 9).
---@return boolean ready
function HookManager:installHarvestUnderwrite()
    local HCU = HarvestContractUnderwrite
    if HCU == nil or type(HCU.install) ~= "function" then return false end
    HCU.setCaptureReady(false)
    local captureOk = self:installUnderwriteCaptureHooks()
    local pairOk = HCU.install(self) == true
    local ready = self._harvestHookOk == true and self._zoneYieldHookOk == true and captureOk and pairOk
    HCU.setCaptureReady(ready)
    self:registerCleanup("Harvest underwrite readiness", function() HCU.setCaptureReady(false) end)
    if ready then
        SoilLogger.info("[OK] Harvest underwrite capture ready (combine, standing, pickup, cutter start/end, completion)")
    else
        SoilLogger.warning("Harvest underwrite NOT ready (combine=%s standing=%s capture=%s completion=%s): contracts stay vanilla",
            tostring(self._harvestHookOk), tostring(self._zoneYieldHookOk), tostring(captureOk), tostring(pairOk))
    end
    return ready
end

function HookManager:installMowerHook()
    if not Mower or type(Mower.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("[MowerHook] Mower.onEndWorkAreaProcessing not available - forage crop tracking skipped")
        return false
    end

    local hookMgrRef = self
    local original   = Mower.onEndWorkAreaProcessing
    Mower.onEndWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(mowerSelf, dt, hasProcessed)
            if not mowerSelf.isServer then return end
            if not g_SoilFertilityManager
               or not g_SoilFertilityManager.soilSystem
               or not g_SoilFertilityManager.settings.enabled then
                return
            end

            local spec = mowerSelf.spec_mower
            if not spec or not spec.workAreaParameters then return end

            -- lastChangedArea: pixels where grass was actually cut this tick (same unit as
            -- Cutter's lastArea). NOT lastStatsArea (= total scanned footprint) - that counts
            -- overlap and off-field grass and over-depletes meadows (#730, #706).
            local area = spec.workAreaParameters.lastChangedArea or 0
            if area <= 0 then return end

            local fruitType = spec.workAreaParameters.lastInputFruitType
            if not fruitType or fruitType <= 0 then return end

            -- [MATERIAL DOWN BIRTH] Record cut grass on the age layer. Runs regardless
            -- of nutrientCycles: a player who turns nutrient cycling off should still
            -- get hay that remembers when it was cut (Arissani ruling 2026-07-30).
            -- The TRACKED_MATERIALS gate filters non-tracked crops automatically.
            --
            -- RSF-F212 (contract section 4): NOT while the ground-condition carrier
            -- owns this mower's deposits this frame (GroundMovementCarrier.stampHandled,
            -- set by the cut and drop frames' begin, and by a begin a StockGuard lease
            -- then owned). The carrier projected the fresh material where it landed,
            -- with its starting profile, or marked what it could not vouch for; this
            -- generic no-record birth over the cut strip would invent material on bare
            -- ground beside it. While the ground family is not armed it runs as it
            -- always has.
            do
                local md = g_SoilFertilityManager.soilSystem.materialDown
                local carried = GroundMovementCarrier ~= nil and type(GroundMovementCarrier.handledThisFrame) == "function"
                    and GroundMovementCarrier.handledThisFrame(mowerSelf)
                if md and md:isArmed() and not carried then
                    local waPoly = buildWorkAreaPolygon(mowerSelf, WorkAreaType.MOWER)
                    if waPoly then
                        -- Polygon centre for field lookup (avoids header-vs-tractor offset)
                        local cx, cz = 0, 0
                        for _, v in ipairs(waPoly) do
                            cx = cx + v.x
                            cz = cz + v.z
                        end
                        local n = #waPoly
                        cx, cz = cx / n, cz / n

                        local fieldId = hookMgrRef:getFieldIdAtWorldPosition(cx, cz)
                        if fieldId and fieldId > 0 then
                            local fillTypeName = fruitTypeToWindrowName(fruitType)
                            if fillTypeName then
                                -- REPORT THE RESULT, NOT THE PCALL STATUS. pcall returns
                                -- true whenever the call RAN, so the old line announced
                                -- "material birth" for materials noteMaterialAt had just
                                -- refused. Mowing a meadow printed a birth per work area
                                -- per frame for a material that is not in the tracked set
                                -- and was never recorded. A diagnostic that cannot say no
                                -- is worse than none, because it is trusted.
                                local ok, recorded = pcall(md.noteMaterialAt, md, waPoly, fieldId, fillTypeName)
                                if not ok then
                                    SoilLogger.warning("[MowerHook] material birth raised: field %d, %s",
                                        fieldId, fillTypeName)
                                elseif recorded then
                                    SoilLogger.debug("[MowerHook] material birth: field %d, %s",
                                        fieldId, fillTypeName)
                                else
                                    SoilLogger.debug("[MowerHook] no record (not a tracked material): field %d, %s",
                                        fieldId, fillTypeName)
                                end
                            end
                        end
                    end
                end
            end

            -- [NUTRIENT CYCLES] Existing nutrient depletion - gated on setting
            if not g_SoilFertilityManager.settings.nutrientCycles then return end

            local success, errorMsg = pcall(function()
                local x, _, z = getWorldTranslation(mowerSelf.rootNode)
                if not x then return end

                local fieldId = hookMgrRef:getFieldIdAtWorldPosition(x, z)
                if not fieldId or fieldId <= 0 then return end

                -- Convert density-map pixels → hectares.
                -- getFruitPixelsToSqm() is a method on g_currentMission, NOT a global.
                -- Mower.lua itself calls g_currentMission:getFruitPixelsToSqm() internally.
                if not g_currentMission or type(g_currentMission.getFruitPixelsToSqm) ~= "function" then return end
                local areaHa = MathUtil.areaToHa(area, g_currentMission:getFruitPixelsToSqm())
                if areaHa <= 0 then return end

                SoilLogger.debug("[MowerHook] Field %d, Crop %d, area=%.1f px (%.5f ha)",
                    fieldId, fruitType, area, areaHa)
                g_SoilFertilityManager.soilSystem:onMow(fieldId, fruitType, areaHa)
            end)

            if not success then
                SoilLogger.error("[MowerHook] failed: %s", tostring(errorMsg))
            end
        end
    )

    self:register(Mower, "onEndWorkAreaProcessing", original, "Mower.onEndWorkAreaProcessing")
    SoilLogger.info("[OK] Mower hook installed (Mower.onEndWorkAreaProcessing) - forage crop + material birth active")
    return true
end

-- =========================================================
-- HOOK 1d: Mower yield scaling (#696)
-- =========================================================
-- Windrow-drop mowers (disc/drum mowers, swathers) bypass the combine hopper yield hook -
-- they never call addFillUnitFillLevel with spec_combine set. Inside processMowerArea the
-- windrow volume is:  litersToDrop = areaLiters × harvestMultiplier × converterData.conversionFactor
-- (verified against the Mower LUADOC). pickupFillScale is loaded but NEVER read on that path,
-- so the only lever that scales windrow output is conversionFactor on each fruitTypeConverter.
--
-- Approach: in onStartWorkAreaProcessing (before processMowerArea runs) multiply each
-- converter's conversionFactor by the field's forage nutrient modifier; restore it in
-- onEndWorkAreaProcessing. A pristine base (_sfBaseCF) is captured once per converter so
-- repeated passes never compound, even if an onEnd is somehow skipped. Nutrient DEPLETION
-- is untouched (area-based via the onEnd depletion hook) - only the bale output scales,
-- mirroring the combine path where the soil gives up nutrients regardless of yield.
---@return boolean success
function HookManager:installMowerYieldHook()
    if not Mower
       or type(Mower.onStartWorkAreaProcessing) ~= "function"
       or type(Mower.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("[MowerYield] Mower work-area functions not available - forage yield scaling skipped")
        return false
    end

    local hookMgrRef = self

    -- Return every converter on this mower to its pristine conversionFactor.
    local function restoreConverters(spec)
        if not spec or not spec.fruitTypeConverters then return end
        for _, converterData in pairs(spec.fruitTypeConverters) do
            if converterData._sfBaseCF ~= nil then
                converterData.conversionFactor = converterData._sfBaseCF
            end
        end
    end

    local origStart = Mower.onStartWorkAreaProcessing
    Mower.onStartWorkAreaProcessing = Utils.appendedFunction(
        origStart,
        function(mowerSelf, dt)
            if not mowerSelf.isServer then return end
            local spec = mowerSelf.spec_mower
            if not spec or not spec.fruitTypeConverters then return end
            if not g_SoilFertilityManager
               or not g_SoilFertilityManager.soilSystem
               or not g_SoilFertilityManager.settings.enabled
               or not g_SoilFertilityManager.settings.nutrientCycles then
                restoreConverters(spec)   -- never leave stale scaling when the system is off
                return
            end

            local ok, errMsg = pcall(function()
                local x, _, z = getWorldTranslation(mowerSelf.rootNode)
                if not x then return end
                local fieldId = hookMgrRef:getFieldIdAtWorldPosition(x, z)
                if not fieldId or fieldId <= 0 then
                    restoreConverters(spec)
                    return
                end

                -- The converters are keyed by their input fruit type index (Mower LUADOC:
                -- processMowerArea passes the key to updateMowerArea) and carry their output
                -- as fillTypeIndex. The modifier depends on both (#1192: soybean and pea count
                -- no N; only a grain windrow output takes the combine's tier, straw does not).
                local soilSystem = g_SoilFertilityManager.soilSystem
                for inputFruitType, converterData in pairs(spec.fruitTypeConverters) do
                    local modifier = soilSystem:computeMowerYieldModifier(fieldId, inputFruitType,
                        converterData.fillTypeIndex)
                    -- Capture the pristine factor once; always scale from it so passes never compound.
                    if converterData._sfBaseCF == nil then
                        converterData._sfBaseCF = converterData.conversionFactor
                    end
                    converterData.conversionFactor = converterData._sfBaseCF * modifier
                    if modifier ~= 1.0 then
                        SoilLogger.debug("[MowerYield] Field %d fruit %s forage modifier=%.3f",
                            fieldId, tostring(inputFruitType), modifier)
                    end
                end
            end)
            if not ok then
                SoilLogger.error("[MowerYield] start hook failed: %s", tostring(errMsg))
                restoreConverters(spec)
            end
        end
    )
    self:register(Mower, "onStartWorkAreaProcessing", origStart, "Mower.onStartWorkAreaProcessing (forage yield scale)")

    local origEnd = Mower.onEndWorkAreaProcessing
    Mower.onEndWorkAreaProcessing = Utils.appendedFunction(
        origEnd,
        function(mowerSelf, dt, hasProcessed)
            if not mowerSelf.isServer then return end
            restoreConverters(mowerSelf.spec_mower)
        end
    )
    self:register(Mower, "onEndWorkAreaProcessing", origEnd, "Mower.onEndWorkAreaProcessing (forage yield restore)")

    SoilLogger.info("[OK] Mower yield hook installed - windrow forage output now scales with soil nutrients")
    return true
end

-- =========================================================
-- THE WORK-AREA WRAP SLOT (RSF-F226)
-- =========================================================
-- There are THREE copies of a work-area processing function in series, and each
-- one freezes the previous. Verified in the decompiled engine, not inferred:
--
--   1. SpecializationUtil.registerFunction writes objectType.functions[name].
--   2. Vehicle.lua:486 calls SpecializationUtil.copyTypeFunctionsInto, which is
--      literally `for funcName, func in pairs(typeDef.functions) do
--      target[funcName] = func end` (SpecializationUtil.lua:141-145). That puts a
--      copy on the INSTANCE, and it runs before onPreLoad is raised at :532, so
--      before any onLoad.
--   3. WorkArea:onLoad then captures `workArea.processingFunction =
--      self[workArea.functionName]` (WorkArea.lua:266), reading that instance copy.
--   4. WorkArea.lua:182-183 calls ONLY the captured pointer:
--      `local xs, _ = workArea.processingFunction(self, workArea, dt)`.
--      It never re-resolves self[functionName].
--
-- So a wrapper installed on the class table, on objectType.functions, or on the
-- instance copy is INERT. All three sit upstream of a pointer that was taken
-- before the wrapper existed. This is the whole of RSF-F226, and it is why the
-- tedder hook below logged "N tedders patched" for months while its wrapper never
-- ran once, and why HayBet drying has never fired.
--
-- WHY THE OLD HOOK'S TIMING WAS NEVER THE PROBLEM. It patched at install and again
-- from VehicleSystem.addVehicle. addVehicle runs after the vehicle has finished
-- loading, which is exactly when spec_workArea.workAreas is populated, so it is
-- the RIGHT moment. Only the target was wrong.
--
-- TWO TRAPS FOR ANYONE ADDING A CARRIER HERE.
--
-- First, the signature is (vehicleSelf, workArea, dt) with the vehicle passed
-- EXPLICITLY as the first argument. It is a dot call, not a colon call, so a
-- wrapper written as a method silently shifts every argument.
--
-- Second, PRESERVE EVERY RETURN. WorkArea.lua:183 destructures `local xs, _` and
-- the very next line is `if xs > 0`. A wrapper that returns nothing therefore
-- compares nil with a number and THROWS inside the work-area loop; it does not
-- merely lose the worked-hectares figure. Delegate and return what the original
-- returned, which is what unpack over a packed result table does below.
--
-- And a naming trap: all three carrier specializations register a function called
-- `processDropArea` (Mower.lua:34, Tedder.lua:23, Windrower.lua:27). Selecting a
-- work area by functionName ALONE would conflate a mower's drop area with a
-- tedder's, so the owning spec field is part of the selector.

--- THE IDENTITY RECORD (RSF-F226 item 2): one durable table on the global HookManager
--- class, weakly keyed by work area. For each wrapped slot it holds the exact
--- predecessor, the exact wrapper installed, the owning site and an active flag. It is
--- not the per-instance hook row list, so uninstallAll's row wipe cannot erase it, and
--- a deleted vehicle's work areas fall away with it. It is the only authority for
--- "already wrapped". Kept across a re-run of this file, so it stays durable.
HookManager.workAreaRecords = HookManager.workAreaRecords or setmetatable({}, { __mode = "k" })

--- The identity record of one slot, or nil.
---@return table|nil { predecessor, wrapper, site, active }
function HookManager.workAreaRecord(workArea, functionName)
    local byName = type(workArea) == "table" and HookManager.workAreaRecords[workArea] or nil
    return byName and byName[functionName] or nil
end

--- Wrap the captured processing pointer of every matching work area on one vehicle.
--- The identity record lives in HookManager.workAreaRecords (above).
---
--- Idempotent: a slot that already has a record is REACTIVATED, never wrapped again,
--- so a second sweep, a re-entrant addVehicle or a reinstall after teardown cannot
--- stack a second Soil wrapper under a foreign one.
---
---@param vehicle table       the vehicle instance, after its load has finished
---@param specField string    e.g. "spec_tedder", the owning specialization
---@param functionName string e.g. "processTedderArea", as registered
---@param makeWrapper function  (predecessor, record) -> wrapperFn; a wrapper that reads
---                            record.active is a pure pass-through while it is false
---@param site string|nil     the owning site, for the record and the teardown log
---@param activated table|nil a set that collects every slot this call wrapped or
---                            reactivated, for the caller's teardown
---@return number wrapped  how many work areas were newly wrapped
function HookManager.wrapWorkAreaProcessing(vehicle, specField, functionName, makeWrapper, site, activated)
    if type(vehicle) ~= "table" then return 0 end
    -- The owning spec must be present: functionName alone is not unique across
    -- carriers, and a vehicle without the spec has no business being wrapped.
    if vehicle[specField] == nil then return 0 end

    local waSpec = vehicle.spec_workArea
    if waSpec == nil or type(waSpec.workAreas) ~= "table" then return 0 end

    local wrapped = 0
    for _, workArea in pairs(waSpec.workAreas) do
        if type(workArea) == "table"
           and workArea.functionName == functionName
           and type(workArea.processingFunction) == "function" then
            local byName = HookManager.workAreaRecords[workArea]
            if byName == nil then byName = {} HookManager.workAreaRecords[workArea] = byName end
            local record = byName[functionName]
            if record ~= nil then
                record.active = true
                if activated then activated[workArea] = true end
            else
                record = { predecessor = workArea.processingFunction, site = site or functionName, active = true }
                local wrapper = makeWrapper(workArea.processingFunction, record)
                if type(wrapper) == "function" then
                    record.wrapper = wrapper
                    byName[functionName] = record
                    workArea.processingFunction = wrapper
                    wrapped = wrapped + 1
                    if activated then activated[workArea] = true end
                end
            end
        end
    end
    return wrapped
end

--- Take Soil's wrapper out of one slot, but ONLY where the live pointer is still the
--- wrapper Soil installed: then the recorded predecessor goes back and the record is
--- deleted. If something else has wrapped us since, restoring would silently delete
--- that other mod's hook, so the record is set INACTIVE and KEPT: the wrapper becomes
--- a pure pass-through, and a later install reactivates it instead of stacking a
--- second Soil wrapper (for a drying delta that would dry hay at double rate, with
--- nothing anywhere reporting it). Never writes nil, a class or a type function.
---@return string|nil "restored", "left" or nil when the slot has no record
function HookManager.releaseWorkAreaSlot(workArea, functionName)
    local record = HookManager.workAreaRecord(workArea, functionName)
    if type(record) ~= "table" then return nil end
    if workArea.processingFunction == record.wrapper and type(record.predecessor) == "function" then
        workArea.processingFunction = record.predecessor
        HookManager.workAreaRecords[workArea][functionName] = nil
        return "restored"
    end
    record.active = false
    return "left"
end

--- releaseWorkAreaSlot over one vehicle's matching work areas.
---@return number restored, number leftInPlace
function HookManager.unwrapWorkAreaProcessing(vehicle, specField, functionName)
    if type(vehicle) ~= "table" or vehicle[specField] == nil then return 0, 0 end
    local waSpec = vehicle.spec_workArea
    if waSpec == nil or type(waSpec.workAreas) ~= "table" then return 0, 0 end

    local restored, leftInPlace = 0, 0
    for _, workArea in pairs(waSpec.workAreas) do
        local result = HookManager.releaseWorkAreaSlot(workArea, functionName)
        if result == "restored" then restored = restored + 1
        elseif result == "left" then leftInPlace = leftInPlace + 1 end
    end
    return restored, leftInPlace
end

--- releaseWorkAreaSlot over every slot one install wrapped or reactivated, emptying
--- the set as it goes.
---@param activated table   the weak set wrapWorkAreaProcessing filled
---@return number restored, number leftInPlace
function HookManager.releaseActivatedSlots(activated, functionName)
    local restored, leftInPlace = 0, 0
    for workArea in pairs(activated) do
        local result = HookManager.releaseWorkAreaSlot(workArea, functionName)
        if result == "restored" then restored = restored + 1
        elseif result == "left" then leftInPlace = leftInPlace + 1 end
        activated[workArea] = nil
    end
    return restored, leftInPlace
end

--- A makeWrapper whose wrapper is a pure pass-through while its identity record is
--- inactive. A slot a teardown had to leave under a foreign wrap then calls its exact
--- predecessor once, every return and error passed on, and applies no Soil effect; a
--- reinstall reactivates the record instead of stacking a second wrapper.
---@param makeWrapper function (predecessor, record) -> wrapperFn
---@return function (predecessor, record) -> wrapperFn
function HookManager.passThroughWhenInactive(makeWrapper)
    return function(predecessor, record)
        local inner = makeWrapper(predecessor, record)
        if type(inner) ~= "function" then return inner end
        return function(...)
            if not record.active then return predecessor(...) end
            return inner(...)
        end
    end
end

--- Wrap one copied instance function (Vehicle.lua:486 copies the type's functions
--- into the vehicle) and record the wrapper beside the original, under `markerKey`,
--- so the teardown can tell whether the live function is still ours.
--- One record per function name: a name already recorded is not wrapped again.
---@param makeWrapper function original -> wrapperFn
---@return boolean wrapped
function HookManager.wrapInstanceFunction(vehicle, markerKey, name, makeWrapper)
    if type(vehicle) ~= "table" then return false end
    local wraps = rawget(vehicle, markerKey)
    if wraps ~= nil and wraps[name] ~= nil then return false end
    local original = vehicle[name]
    if type(original) ~= "function" then return false end
    local wrapper = makeWrapper(original)
    if type(wrapper) ~= "function" then return false end
    if wraps == nil then
        wraps = {}
        rawset(vehicle, markerKey, wraps)
    end
    rawset(vehicle, name, wrapper)
    wraps[name] = { original = original, wrapper = wrapper }
    return true
end

--- Take Soil's copied-instance-function wraps off one vehicle, each ONLY while the live
--- function is still the wrapper Soil installed (GROUND-CONDITION-CONTRACT v1.5
--- section 3 and RSF-F211: "restore only still-owned wrappers"). A function something
--- else has wrapped since is left in place, still working, and stays in the record, so
--- a reinstall does not stack a second wrapper under the foreign one.
---@return number restored, number leftInPlace
function HookManager.releaseInstanceWraps(vehicle, markerKey)
    local wraps = type(vehicle) == "table" and rawget(vehicle, markerKey) or nil
    if type(wraps) ~= "table" then return 0, 0 end
    local restored, leftInPlace = 0, 0
    for name, w in pairs(wraps) do
        if rawget(vehicle, name) == w.wrapper then
            rawset(vehicle, name, w.original)
            wraps[name] = nil
            restored = restored + 1
        else
            leftInPlace = leftInPlace + 1
        end
    end
    if next(wraps) == nil then rawset(vehicle, markerKey, nil) end
    return restored, leftInPlace
end

-- =========================================================
-- THE LATER-VEHICLE ROUTES (RSF-F226 item 2, MAINTENANCE row 172)
-- =========================================================
-- A vehicle bought after install reaches Soil through ONE VehicleSystem.addVehicle
-- class wrap. Vehicle.lua:1044 registers every vehicle with the colon call
-- g_currentMission.vehicleSystem:addVehicle(self), which finds the class method
-- through the instance's metatable (VehicleSystem.lua:3, :6; class.lua:13-16).
--
-- Six hooks used to write the live instance field vehicleSystem.addVehicle instead,
-- each chaining the one before. That shadowed every class wrap, and it wrapped a
-- vehicle whatever the add returned. Now each hook registers a ROUTE here. The wrap:
--   * calls its predecessor first and forwards every return unchanged;
--   * runs the routes only when the add returned true (VehicleSystem.lua:178), so a
--     refused add (:163, :167) wraps nothing;
--   * runs each route under its own pcall: one route's error stops neither another
--     route nor the add, and a failing route is logged once;
--   * needs VehicleSystem only, never a specialization (the sprayer gate is a route).
-- Its cleanup row turns the wrap inactive, and restores the class method only while it
-- is still ours; under a foreign wrap it stays in the chain as a pure pass-through. Each
-- site's own teardown row switches its route off (registerSiteTeardown). Each install
-- wraps afresh, with its own route list.

--- Install the one addVehicle class wrap; the hooks installed after it register their
--- routes through addVehicleRoute.
---@return boolean success
function HookManager:installVehicleRoutes()
    self._vehicleRoutes = nil
    if type(VehicleSystem) ~= "table" or type(VehicleSystem.addVehicle) ~= "function" then
        SoilLogger.warning("[VehicleRoutes] VehicleSystem.addVehicle not available - vehicles bought later get no Soil hooks")
        return false
    end
    local routes = {}
    self._vehicleRoutes = routes

    local function packAll(...)
        return { n = select("#", ...), ... }
    end

    local predecessorAdd = VehicleSystem.addVehicle
    local addRecord = { active = true }
    local ourAdd = function(vsSelf, vehicle, ...)
        local results = packAll(predecessorAdd(vsSelf, vehicle, ...))
        if addRecord.active and results[1] == true then
            for _, route in ipairs(routes) do
                if route.active then
                    local ok, err = pcall(route.fn, vehicle)
                    if not ok and not route.failureLogged then
                        route.failureLogged = true
                        SoilLogger.warning("[VehicleRoutes] %s: install on a new vehicle failed (%s) - native work unaffected",
                            tostring(route.name), tostring(err))
                    end
                end
            end
        end
        return unpack(results, 1, results.n)
    end
    VehicleSystem.addVehicle = ourAdd
    self:registerCleanup("VehicleSystem.addVehicle (later-vehicle routes)", function()
        -- Inactive always: if something sits above us, we stay in its chain as a
        -- pure pass-through. Restored only while the live method is still ours. Each
        -- route is switched off by its own site's teardown row.
        addRecord.active = false
        if VehicleSystem.addVehicle == ourAdd then
            VehicleSystem.addVehicle = predecessorAdd
        end
    end)
    return true
end

--- Register one later-vehicle route on this install's wrap.
---@param name string    the site, for the log
---@param fn function    fn(vehicle), run for every vehicle added successfully
---@return table|nil route { name, fn, active }, whose active the site's teardown
---                        clears; nil when the wrap is not installed
function HookManager:addVehicleRoute(name, fn)
    local routes = self._vehicleRoutes
    if routes == nil or type(fn) ~= "function" then return nil end
    local route = { name = name, fn = fn, active = true }
    routes[#routes + 1] = route
    return route
end

--- The teardown row of one site: its route off, then every slot it wrapped or
--- reactivated released (still ours, restored; otherwise inactive and kept), then
--- `releaseMore` for the site's copied instance functions, when it has any.
---@param releaseMore function|nil () -> restored, leftInPlace
function HookManager:registerSiteTeardown(site, route, activated, functionName, releaseMore)
    self:registerCleanup(functionName .. " work-area slots (" .. site .. ")", function()
        if route ~= nil then route.active = false end
        local restored, left = HookManager.releaseActivatedSlots(activated, functionName)
        local fnRestored, fnLeft = 0, 0
        if releaseMore ~= nil then fnRestored, fnLeft = releaseMore() end
        SoilLogger.debug("[%s] teardown: %d slot(s) restored, %d left in place inactive; "
            .. "%d instance function(s) restored, %d left in place", site, restored, left, fnRestored, fnLeft)
    end)
end

-- =========================================================
-- THE PERMANENT SPRAYER GATE (RSF-F226 item 3)
-- =========================================================
-- The overlap block used to SWAP the captured processSprayerArea pointer for a
-- stub at the window start and swap it back in the end append. That shape had a
-- state the permanent gate cannot have: a processor error inside the work-area
-- loop skips the end event (WorkArea.lua:183 has no pcall, the end event is raised
-- only at :206), so the stub survived into the next tick while the next start
-- cleared the flag. One tick on fresh ground then painted nothing and drained
-- nothing while the nutrient hook credited and billing charged. Its unconditional
-- restore also erased any foreign wrap made during the window, and it was not
-- server-gated.
--
-- The gate is installed ONCE per sprayer work area, on the captured slot, and
-- never moved. It reads the flag on every call, and the flag is cleared at every
-- window start (WorkArea.lua:126 raises the start event unconditionally), so a
-- stale block cannot outlive its window. Where the flag is not set it is a pure
-- pass-through: one dot call to the exact predecessor, every return forwarded,
-- errors propagate. It never writes nil, a class function or a type function into
-- a slot.
--
-- WHY IT DELEGATES TO THE SAVED PREDECESSOR and never to Sprayer.processSprayerArea:
-- with Precision Farming installed the captured pointer is already PF's chain
-- (ExtendedSprayer registers processSprayerArea through registerOverwrittenFunction),
-- so the predecessor is the only PF-safe thing to call.

HookManager.SPRAYER_GATE_SITE = "sprayer overlap gate"

-- One-shot proof lines, per session. An install count is never evidence a
-- work-area wrapper runs (RSF-F226's own history); these are. Held on the table,
-- not as file locals: the bench loads every source into one chunk, which is at
-- Lua 5.1's 200-local ceiling. installSprayerOverlapGate resets both flags, so each
-- savegame in one game process logs its own first execution and refusal.
HookManager._sprayerGateLogged = { firstRun = false, firstRefusal = false }

--- The gate wrapper for one captured processSprayerArea slot.
--- Matches wrapWorkAreaProcessing's makeWrapper contract: (predecessor, record).
---@return function
function HookManager.makeSprayerGate(predecessor, record)
    return function(vehicleSelf, workArea, dt, ...)
        local logged = HookManager._sprayerGateLogged
        if not logged.firstRun then
            logged.firstRun = true
            -- THE ARMED STATE GOES IN THE SAME LINE (RSF-F226 item 2: "with the
            -- effect's armed state"), read at this pass the way the overlap prepend
            -- reads it: with overlap prevention off the prepend returns before any flag
            -- is set, so this gate runs and never refuses. A line saying only that the
            -- gate ran would read as success next to a block that can never come.
            local sfm = g_SoilFertilityManager
            local armed = sfm ~= nil and not (sfm.settings and sfm.settings.overlapPrevention == false)
            SoilLogger.info("[OverlapGate] FIRST EXECUTION: the sprayer gate ran on a real sprayer pass "
                .. "(RSF-F226 permanent gate). "
                .. (armed and "Overlap prevention ON: a pass on complete coverage is refused (server only)."
                          or "Overlap prevention OFF: this gate will not refuse any pass."))
        end
        if record.active and vehicleSelf ~= nil and vehicleSelf._sfOverlapBlockedPass then
            if not logged.firstRefusal then
                logged.firstRefusal = true
                SoilLogger.info("[OverlapGate] FIRST REFUSAL: a pass on complete coverage was refused "
                    .. "at the processor; nothing painted, nothing drained.")
            end
            -- The same pair native returns for its own refusals (Sprayer.lua:318,
            -- :321, :327); WorkArea.lua:184 needs a number first.
            return 0, 0
        end
        return predecessor(vehicleSelf, workArea, dt, ...)
    end
end

--- Does this sprayer carry at least one ACTIVE Soil gate on a processSprayerArea
--- area? Read from the identity record (HookManager.workAreaRecords).
---@return boolean
function HookManager.hasActiveSprayerGate(sprayer)
    if type(sprayer) ~= "table" or sprayer.spec_sprayer == nil then return false end
    local waSpec = sprayer.spec_workArea
    if waSpec == nil or type(waSpec.workAreas) ~= "table" then return false end
    for _, workArea in pairs(waSpec.workAreas) do
        if type(workArea) == "table" and workArea.functionName == "processSprayerArea" then
            local record = HookManager.workAreaRecord(workArea, "processSprayerArea")
            if type(record) == "table" and record.active
               and record.site == HookManager.SPRAYER_GATE_SITE then
                return true
            end
        end
    end
    return false
end

--- RSF-F226e: did the gate refuse this sprayer's pass for overlap? The ONE predicate
--- for all three readers: the nutrient skip (installSprayerAreaHook), the external-fill
--- billing skip, and SF-73 (TargetApplication.lua:466).
---
--- BOTH halves are required. The flag alone is not enough: a Sprayer-spec vehicle
--- whose drain comes from another processor (a fertilizing seeder or cultivator sets
--- the sprayer's isActive from processSowingMachineArea / processCultivatorArea,
--- FertilizingSowingMachine.lua:105, FertilizingCultivator.lua:74) has no
--- processSprayerArea area to gate, so nothing refuses its pass. It drains and must
--- be credited and billed as before. The prepend already sets the flag only where a
--- gate exists; this predicate says so again for every reader.
---@return boolean
function HookManager.isOverlapBlockedPass(sprayer)
    if type(sprayer) ~= "table" or not sprayer._sfOverlapBlockedPass then return false end
    return HookManager.hasActiveSprayerGate(sprayer)
end

--- Install the gate: one route on the later-vehicle wrap (installVehicleRoutes) for
--- sprayers bought later, then the vehicles already present.
---
--- installAll calls this right after installVehicleRoutes. Its position among the
--- other routes no longer matters: no hook writes the instance field
--- vehicleSystem.addVehicle any more (MAINTENANCE row 172), so nothing can shadow
--- the class wrap the routes ride on.
---
--- No VehicleSystem check of its own (MAINTENANCE row 188): without addVehicle,
--- installVehicleRoutes says so once and addVehicleRoute returns nil, so only the
--- sprayers bought later go ungated, as for every other route.
---@return boolean success
function HookManager:installSprayerOverlapGate()
    if not Sprayer or type(Sprayer.processSprayerArea) ~= "function" then
        SoilLogger.warning("[OverlapGate] Sprayer.processSprayerArea not available - skipping")
        return false
    end

    local SITE = HookManager.SPRAYER_GATE_SITE
    -- The one-shot proof lines are per install, as the tedder's is: a second
    -- savegame in the same game process logs its own first execution and refusal.
    HookManager._sprayerGateLogged = { firstRun = false, firstRefusal = false }
    -- Every slot this install wrapped or reactivated, for its own teardown.
    -- Weak keys: a sold sprayer's work areas are not kept alive by this set.
    local activated = setmetatable({}, { __mode = "k" })

    local function gateVehicle(vehicle)
        return HookManager.wrapWorkAreaProcessing(vehicle, "spec_sprayer", "processSprayerArea",
            HookManager.makeSprayerGate, SITE, activated)
    end

    -- 1. Sprayers bought later: one route on the later-vehicle wrap. It runs only on a
    -- successful add (true, VehicleSystem.lua:178); a failed add wraps nothing.
    local route = self:addVehicleRoute(SITE, gateVehicle)

    -- 2. THEN THE VEHICLES ALREADY PRESENT.
    local gated = 0
    local vs = g_currentMission and g_currentMission.vehicleSystem
    if vs and type(vs.vehicles) == "table" then
        for _, vehicle in pairs(vs.vehicles) do
            gated = gated + gateVehicle(vehicle)
        end
    end

    -- 3. The gate's teardown: its route off, the slots still-ours restored,
    -- otherwise inactive-and-kept.
    self:registerSiteTeardown(SITE, route, activated, "processSprayerArea")

    SoilLogger.info(
        "[OK] Sprayer overlap gate installed on %d work area(s). This is an INSTALL count, not proof it runs; "
        .. "watch for the first-execution line during an actual sprayer pass.", gated)
    return true
end

-- =========================================================
-- HOOK 1e: Tedder (hay drying acceleration - SF-44 "THE HAY BET")
-- =========================================================
--- Instance-level delegating wrapper on Tedder.processTedderArea.
--- Applies the hay bet's one-time drying delta and enqueues a
--- corrective pass at end of frame. Never a class-level assignment
--- (the brief rules it explicitly) - each existing tedder instance
--- is patched at install time, and new spawns reach it through its
--- route on the later-vehicle wrap (installVehicleRoutes).
---@return boolean success
function HookManager:installTedderHook()
    if not Tedder or type(Tedder.processTedderArea) ~= "function" then
        SoilLogger.warning("[TedderHook] Tedder.processTedderArea not available - skipping")
        return false
    end

    local hookMgrRef = self

    -- One call, every return: the native processing call must run exactly once.
    local function packAll(...)
        return { n = select("#", ...), ... }
    end

    -- RSF-F208 section 2: the native-cell observer the ground-condition carrier
    -- records through. Idempotent, server only, and inert unless a carrier frame
    -- for the calling vehicle is open.
    if GroundNativeObserver ~= nil then
        local okObs, whyObs = GroundNativeObserver.install()
        if not okObs and whyObs ~= "CLIENT" then
            SoilLogger.warning("[TedderHook] ground-condition observer not installed (%s)", tostring(whyObs))
        elseif okObs and whyObs == nil then
            -- This install wrapped the primitive, so this manager owns its removal.
            -- uninstall restores the native function only while ours is current.
            self:registerCleanup("DensityMapHeightUtil.tipToGroundAroundLine (ground-condition observer)", function()
                GroundNativeObserver.uninstall()
            end)
        end
    end

    --- [RSF-F211] The work area's own parallelogram from its start/width/height
    --- nodes: start, width, width + height - start, height. The old axis-aligned
    --- box around those corners took in ground a turned tedder never touched.
    --- {x=,z=} objects, the store contract; nil for a degenerate area.
    local function singleWAPoly(workArea)
        if not workArea
           or not workArea.start
           or not workArea.width
           or not workArea.height then
            return nil
        end
        local xs, _, zs = getWorldTranslation(workArea.start)
        local xw, _, zw = getWorldTranslation(workArea.width)
        local xh, _, zh = getWorldTranslation(workArea.height)
        if not xs or not xw or not xh then return nil end
        local cross = (xw - xs) * (zh - zs) - (zw - zs) * (xh - xs)
        if math.abs(cross) < 1e-9 then return nil end
        return {
            { x = xs,           z = zs },
            { x = xw,           z = zw },
            { x = xw + xh - xs, z = zw + zh - zs },
            { x = xh,           z = zh },
        }
    end

    --- Create a delegating wrapper for one tedder instance.
    --- DELEGATES fully (superFunc first), then applies the
    --- hay bet's drying delta and enqueues the correction pass.
    -- ONE-SHOT PROOF THAT THE WRAPPER ACTUALLY RAN. The install count above was
    -- non-zero for months while this body never executed, so "patched" can never
    -- be the acceptance again. This fires once per session, on the first real
    -- pass, and it is the line an in-game check should look for.
    local firstRunLogged = false

    local function makeWrapper(realFn)
        return function(tedderSelf, workArea, dt)
            if not firstRunLogged then
                firstRunLogged = true
                -- THE ARMED STATE GOES IN THE SAME LINE, and that is the whole
                -- point of it. This log sits ABOVE the hayBet:isArmed() gate
                -- below, so it fires whether or not any drying can follow. Saying
                -- only "the wrapper ran" would hand a tester on default settings a
                -- line that looks like success next to a drying effect that never
                -- comes, and they would report the repair as broken when it is
                -- working and HayBet is simply not armed.
                --
                -- When HayBet is not armed the honest answer is "the wrapper
                -- runs, and there is nothing behind it yet". Reading this one line tells you which of the two
                -- states you are in without opening the settings panel.
                local hb = g_SoilFertilityManager
                    and g_SoilFertilityManager.soilSystem
                    and g_SoilFertilityManager.soilSystem.hayBet
                local armed = hb ~= nil and hb.isArmed ~= nil and hb:isArmed() or false
                SoilLogger.info(
                    "[TedderHook] FIRST EXECUTION: the work-area wrapper ran on a real tedder pass "
                    .. "(RSF-F226 repair confirmed live). HayBet armed: %s. %s",
                    tostring(armed),
                    armed
                        and "Drying WILL be applied on this pass."
                        or "Drying will NOT be applied: HayBet is not armed.")
            end
            -- RSF-F208 SECTION 3: THE GROUND-CONDITION CARRIER, BEFORE HAYBET. The
            -- carrier's frame is open around the native call so the observer sees
            -- this tedder's pickups and drops in native order and projects the moved
            -- material's age and wetness onto the cells it landed on. It must finish
            -- BEFORE the drying below: projecting old wetness after the tedding effect
            -- would undo legitimate drying (contract section 2, F208 :101). Inert unless
            -- the ground-material family is armed and no StockGuard lease owns the call.
            local carrierFrame = nil
            if tedderSelf.isServer and GroundMovementCarrier ~= nil and g_SoilFertilityManager ~= nil
               and g_SoilFertilityManager.settings ~= nil and g_SoilFertilityManager.settings.enabled then
                local okBegin, frameOrErr = pcall(GroundMovementCarrier.begin, g_SoilFertilityManager.soilSystem,
                    tedderSelf, workArea, GroundMovementCarrier.KIND_TEDDER, GroundMovementCarrier.tedderRemainder)
                if okBegin then
                    carrierFrame = frameOrErr
                else
                    SoilLogger.warning("[TedderHook] ground-condition carrier failed to begin (%s) - native work unaffected", tostring(frameOrErr))
                end
            end

            -- DELEGATE fully: original processTedderArea first. Protected ONLY so the
            -- carrier frame closes whether the native call returned or raised; a raised
            -- error is re-raised unchanged below.
            local packed = packAll(pcall(realFn, tedderSelf, workArea, dt))
            if carrierFrame ~= nil then
                local okFinish, errFinish = pcall(GroundMovementCarrier.finish, carrierFrame)
                if not okFinish then
                    SoilLogger.warning("[TedderHook] ground-condition carrier failed to finish (%s)", tostring(errFinish))
                end
            end
            if not packed[1] then error(packed[2], 0) end
            local results = { unpack(packed, 2, packed.n) }

            -- HAY BET: apply drying delta + enqueue correction
            -- Server only - no client-side material logic
            if not tedderSelf.isServer then
                return unpack(results)
            end
            if not g_SoilFertilityManager
               or not g_SoilFertilityManager.soilSystem
               or not g_SoilFertilityManager.settings.enabled then
                return unpack(results)
            end

            local hayBet = g_SoilFertilityManager.soilSystem.hayBet
            if not hayBet or not hayBet:isArmed() then
                return unpack(results)
            end

            local poly = singleWAPoly(workArea)
            if not poly then return unpack(results) end

            local ok = pcall(function()
                hayBet:applyTedderDelta(poly)
                hayBet:enqueueCorrection(poly)
            end)
            if not ok then
                SoilLogger.warning("[TedderHook] hay bet apply failed for work area")
            end

            return unpack(results)
        end
    end

    -- INSTALL ON THE SLOT THE ENGINE ACTUALLY CALLS (RSF-F226).
    --
    -- This used to assign vehicle.processTedderArea, the instance copy, which
    -- WorkArea:onLoad had already read from at WorkArea.lua:266. The engine then
    -- called its own captured pointer and never looked at ours again, so this
    -- wrapper had never run once, and HayBet tedder drying has never fired in a
    -- shipped game. See the wrap-slot note above wrapWorkAreaProcessing.
    --
    -- The TIMING here was always right and is unchanged: both sweeps happen after
    -- a vehicle has finished loading, which is exactly when spec_workArea.workAreas
    -- exists. Only the target moved.
    local SITE = "tedder"
    local activated = setmetatable({}, { __mode = "k" })
    local wrapSlot = HookManager.passThroughWhenInactive(makeWrapper)
    local function tedderVehicle(vehicle)
        return HookManager.wrapWorkAreaProcessing(vehicle, "spec_tedder", "processTedderArea", wrapSlot, SITE, activated)
    end
    local patchedCount = 0
    local vs = g_currentMission and g_currentMission.vehicleSystem
    if vs and vs.vehicles then
        for _, vehicle in pairs(vs.vehicles) do
            patchedCount = patchedCount + tedderVehicle(vehicle)
        end
    end

    -- Tedders bought later: one route on the later-vehicle wrap (installVehicleRoutes).
    local route = self:addVehicleRoute(SITE, tedderVehicle)
    self:registerSiteTeardown(SITE, route, activated, "processTedderArea")

    -- A COUNT OF PATCHED WORK AREAS IS NOT EVIDENCE THE WRAPPER RUNS, and saying
    -- so here is the point. This exact line reported a non-zero count for months
    -- while nothing behind it ever executed, which is what hid the defect. The
    -- wrapper logs its FIRST REAL EXECUTION separately (see makeWrapper), and that
    -- line, not this one, is what proves the repair.
    SoilLogger.info(
        "[OK] Tedder hook installed on %d work area(s). This is an INSTALL count, not proof it runs; "
        .. "watch for the first-execution line during an actual tedder pass.", patchedCount)
    return true
end

-- =========================================================
-- HOOK 1e1: Windrower (RSF-F208 section 3, the ground-condition carrier)
-- =========================================================
--- The windrower rakes material into a windrow: it picks up along its work area and
--- drops the CURRENT pickup on its drop line (Windrower.lua:309-384). The carrier's
--- frame is open around the native call so the observer records both, in native
--- order, and the moved material's age and wetness land where it landed. Nothing else
--- runs in this wrapper; SF had no windrower hook before this one.
---
--- SAME SLOT AS THE TEDDER (RSF-F226): the captured work-area pointer the engine calls
--- (WorkArea.lua:266), never the instance copy, swept over the existing vehicles and
--- over every vehicle VehicleSystem.addVehicle registers later.
---@return boolean success
function HookManager:installWindrowerHook()
    if not Windrower or type(Windrower.processWindrowerArea) ~= "function" then
        SoilLogger.warning("[WindrowerHook] Windrower.processWindrowerArea not available - skipping")
        return false
    end

    -- One call, every return: the native processing call must run exactly once.
    local function packAll(...)
        return { n = select("#", ...), ... }
    end

    -- The same observer the tedder hook installs. Whichever hook wraps the primitive
    -- first owns its removal; the other finds it ALREADY installed and registers none.
    if GroundNativeObserver ~= nil then
        local okObs, whyObs = GroundNativeObserver.install()
        if not okObs and whyObs ~= "CLIENT" then
            SoilLogger.warning("[WindrowerHook] ground-condition observer not installed (%s)", tostring(whyObs))
        elseif okObs and whyObs == nil then
            self:registerCleanup("DensityMapHeightUtil.tipToGroundAroundLine (ground-condition observer)", function()
                GroundNativeObserver.uninstall()
            end)
        end
    end

    local function makeWrapper(realFn)
        return function(windrowerSelf, workArea, dt)
            local carrierFrame = nil
            if windrowerSelf.isServer and GroundMovementCarrier ~= nil and g_SoilFertilityManager ~= nil
               and g_SoilFertilityManager.settings ~= nil and g_SoilFertilityManager.settings.enabled then
                local okBegin, frameOrErr = pcall(GroundMovementCarrier.begin, g_SoilFertilityManager.soilSystem,
                    windrowerSelf, workArea, GroundMovementCarrier.KIND_WINDROWER, nil)
                if okBegin then
                    carrierFrame = frameOrErr
                else
                    SoilLogger.warning("[WindrowerHook] ground-condition carrier failed to begin (%s) - native work unaffected", tostring(frameOrErr))
                end
            end
            -- Protected ONLY so the carrier frame closes whether the native call
            -- returned or raised; a raised error is re-raised unchanged.
            local packed = packAll(pcall(realFn, windrowerSelf, workArea, dt))
            if carrierFrame ~= nil then
                local okFinish, errFinish = pcall(GroundMovementCarrier.finish, carrierFrame)
                if not okFinish then
                    SoilLogger.warning("[WindrowerHook] ground-condition carrier failed to finish (%s)", tostring(errFinish))
                end
            end
            if not packed[1] then error(packed[2], 0) end
            return unpack(packed, 2, packed.n)
        end
    end

    local SITE = "windrower"
    local activated = setmetatable({}, { __mode = "k" })
    local wrapSlot = HookManager.passThroughWhenInactive(makeWrapper)
    local function windrowerVehicle(vehicle)
        return HookManager.wrapWorkAreaProcessing(vehicle, "spec_windrower", "processWindrowerArea", wrapSlot, SITE, activated)
    end
    local patchedCount = 0
    local vs = g_currentMission and g_currentMission.vehicleSystem
    if vs and vs.vehicles then
        for _, vehicle in pairs(vs.vehicles) do
            patchedCount = patchedCount + windrowerVehicle(vehicle)
        end
    end
    -- Windrowers bought later: one route on the later-vehicle wrap.
    local route = self:addVehicleRoute(SITE, windrowerVehicle)
    self:registerSiteTeardown(SITE, route, activated, "processWindrowerArea")

    SoilLogger.info(
        "[OK] Windrower hook installed on %d work area(s). This is an INSTALL count, not proof it runs; "
        .. "the ground-condition carrier logs its first observed pass separately.", patchedCount)
    return true
end

-- =========================================================
-- HOOK 1e2: Mower carrier (RSF-F208 section 3, the ground-condition carrier)
-- =========================================================
--- A mower spans TWO calls over one shared drop area (Mower.lua): each work area's cut
--- (processMowerArea :328, the CAPTURED work-area pointer, mechanism 1) adds to
--- dropArea.litersToDrop, and the end of processing drops each drop area through
--- self:processDropArea (:565, the INSTANCE copy, mechanism 2). The carrier opens a
--- frame around each: the cut frame records the old windrow picked up under the cut and
--- the fresh output (GroundMovementCarrier.mowerCut), the drop frame projects the drop
--- area's mixture where it lands.
---
--- WHY THE INSTANCE COPY AND NOT A CLASS FRAME AROUND onEndWorkAreaProcessing: the end
--- drops EVERY drop area in one call, and a frame carries one account. Wrapping
--- processDropArea gives each drop area its own frame over its own account. It is
--- recognised by identity against Mower.processDropArea (the tedder and windrower copy
--- functions of the same name), and a foreign replacement is left alone.
---
--- SF's existing mower birth (installMowerHook) appends to the class end, so it runs
--- after the drop. RSF-F212 stands it down while this carrier owns the mower's
--- deposits (GroundMovementCarrier.handledThisFrame, stamped by every begin), so it
--- writes only when the ground family is not armed, exactly as before the family.
---@return boolean success
function HookManager:installMowerCarrierHook()
    if not Mower or type(Mower.processMowerArea) ~= "function" or type(Mower.processDropArea) ~= "function" then
        SoilLogger.warning("[MowerCarrier] Mower.processMowerArea/processDropArea not available - skipping")
        return false
    end
    local nativeDrop = Mower.processDropArea

    -- One call, every return: the native call must run exactly once.
    local function packAll(...)
        return { n = select("#", ...), ... }
    end

    -- The same observer the tedder and windrower hooks install; whichever wraps the
    -- primitive first owns its removal.
    if GroundNativeObserver ~= nil then
        local okObs, whyObs = GroundNativeObserver.install()
        if not okObs and whyObs ~= "CLIENT" then
            SoilLogger.warning("[MowerCarrier] ground-condition observer not installed (%s)", tostring(whyObs))
        elseif okObs and whyObs == nil then
            self:registerCleanup("DensityMapHeightUtil.tipToGroundAroundLine (ground-condition observer)", function()
                GroundNativeObserver.uninstall()
            end)
        end
    end

    local function carrierOn(vehicle)
        return vehicle.isServer and GroundMovementCarrier ~= nil and g_SoilFertilityManager ~= nil
            and g_SoilFertilityManager.settings ~= nil and g_SoilFertilityManager.settings.enabled
    end
    local function begin(vehicle, area, dropArea)
        local ok, frameOrErr = pcall(GroundMovementCarrier.begin, g_SoilFertilityManager.soilSystem, vehicle, area,
            GroundMovementCarrier.KIND_MOWER, GroundMovementCarrier.mowerRemainder, dropArea)
        if ok then return frameOrErr end
        SoilLogger.warning("[MowerCarrier] ground-condition carrier failed to begin (%s) - native work unaffected", tostring(frameOrErr))
        return nil
    end
    local function finish(frame)
        local ok, err = pcall(GroundMovementCarrier.finish, frame)
        if not ok then SoilLogger.warning("[MowerCarrier] ground-condition carrier failed to finish (%s)", tostring(err)) end
    end

    -- The cut: the captured processMowerArea pointer.
    local function makeCutWrapper(realFn)
        return function(mowerSelf, workArea, dt)
            local frame, dropArea, before = nil, nil, 0
            if carrierOn(mowerSelf) then
                dropArea = GroundMovementCarrier.mowerDropArea(mowerSelf, workArea)
                -- No drop area: the direct-to-FillUnit branch, not a ground deposit.
                if dropArea ~= nil then
                    before = tonumber(workArea.pickedUpLiters) or 0
                    frame = begin(mowerSelf, workArea, dropArea)
                end
            end
            -- Protected ONLY so the frame closes whether the native call returned or
            -- raised; a raised error is re-raised unchanged.
            local packed = packAll(pcall(realFn, mowerSelf, workArea, dt))
            if frame ~= nil then
                if packed[1] then
                    local fresh = (tonumber(workArea.pickedUpLiters) or 0) - before
                    -- The converter's output type is the drop area's after the cut
                    -- (Mower.lua:359): the fresh-grass profile only for GRASS_WINDROW.
                    local okCut, errCut = pcall(GroundMovementCarrier.mowerCut, frame, fresh, dropArea.fillType)
                    if not okCut then SoilLogger.warning("[MowerCarrier] fresh output not recorded (%s)", tostring(errCut)) end
                end
                finish(frame)
            end
            if not packed[1] then error(packed[2], 0) end
            return unpack(packed, 2, packed.n)
        end
    end

    -- The drop: the instance copy of processDropArea, one frame per drop area. The
    -- wrapper is recorded beside the original, for the still-owned teardown.
    local dropWrapped = setmetatable({}, { __mode = "k" })
    local function makeDropWrapper(real)
        return function(mowerSelf, dropArea, dt)
            -- The end of processing drops every drop area every frame; one with nothing
            -- pending drops nothing (:385), so it opens no frame and runs no barrier.
            local frame = nil
            if carrierOn(mowerSelf) and type(dropArea) == "table" and (tonumber(dropArea.litersToDrop) or 0) > 0 then
                frame = begin(mowerSelf, dropArea, dropArea)
            end
            local packed = packAll(pcall(real, mowerSelf, dropArea, dt))
            if frame ~= nil then finish(frame) end
            if not packed[1] then error(packed[2], 0) end
            return unpack(packed, 2, packed.n)
        end
    end
    local function wrapDrop(vehicle)
        if type(vehicle) ~= "table" or vehicle.spec_mower == nil then return 0 end
        -- Only over the native drop: a foreign replacement is left alone.
        if rawget(vehicle, "processDropArea") ~= nativeDrop then return 0 end
        if not HookManager.wrapInstanceFunction(vehicle, "_sfMowerDropWrap", "processDropArea", makeDropWrapper) then
            return 0
        end
        dropWrapped[vehicle] = true
        return 1
    end

    local SITE = "mower carrier"
    local activated = setmetatable({}, { __mode = "k" })
    local wrapCutSlot = HookManager.passThroughWhenInactive(makeCutWrapper)
    local function wrapCut(vehicle)
        return HookManager.wrapWorkAreaProcessing(vehicle, "spec_mower", "processMowerArea", wrapCutSlot, SITE, activated)
    end

    local patchedCount, dropCount = 0, 0
    local vs = g_currentMission and g_currentMission.vehicleSystem
    if vs and vs.vehicles then
        for _, vehicle in pairs(vs.vehicles) do
            patchedCount = patchedCount + wrapCut(vehicle)
            dropCount = dropCount + wrapDrop(vehicle)
        end
    end
    -- Mowers bought later: one route on the later-vehicle wrap, the cut and the drop.
    local route = self:addVehicleRoute(SITE, function(vehicle)
        wrapCut(vehicle)
        wrapDrop(vehicle)
    end)
    self:registerSiteTeardown(SITE, route, activated, "processMowerArea", function()
        local restored, left = 0, 0
        for vehicle in pairs(dropWrapped) do
            local r, l = HookManager.releaseInstanceWraps(vehicle, "_sfMowerDropWrap")
            restored, left = restored + r, left + l
            dropWrapped[vehicle] = nil
        end
        return restored, left
    end)

    SoilLogger.info(
        "[OK] Mower carrier installed on %d work area(s) and %d drop call(s). This is an INSTALL count, not proof "
        .. "it runs; the ground-condition carrier logs its first observed pass separately.", patchedCount, dropCount)
    return true
end

-- =========================================================
-- HOOK 1e2: Combine swath (STRAW BIRTH, SF-43 / SF-45)
-- =========================================================
-- `Combine:processCombineSwathArea(workArea)` is the function that actually lays a
-- swath, and hooking it is what makes straw birth self-gating: it is only ever in the
-- call path when the combine is dropping material, so there is no swath flag to read
-- and no phantom method to guess at. That is the same shape the mower hook has for
-- grass, which is the one birth path that has always worked.
--
-- INSTANCE LEVEL, and this is the trap-3 case rather than the Bale case below.
-- `SpecializationUtil.registerFunction(vehicleType, "processCombineSwathArea", ...)`
-- at Combine.md:2823 copies the pointer into each vehicle type's table at
-- registration, so assigning `Combine.processCombineSwathArea` here would patch a
-- table nobody reads and the hook would silently never run.
--
-- THE LANDED LITRES ARE THE EVIDENCE (MAINTENANCE rows 104 and 145). The engine returns
-- 1, 1 whenever the swath is active with litres to drop and 0, 0 otherwise
-- (Combine.lua:731-758); the tip's own droppedLiters stays local (:746). So the generic
-- birth opens a litres-only GroundNativeObserver frame around the native call and reads
-- the litres the tip actually dropped: a birth is recorded only when material actually
-- landed. No litres, no record; and no observer, no record (an unknown amount is not a
-- request to guess from).
---@return boolean success
function HookManager:installCombineSwathHook()
    if not Combine or type(Combine.processCombineSwathArea) ~= "function" then
        SoilLogger.warning("[SwathHook] Combine.processCombineSwathArea not available - straw birth skipped")
        return false
    end

    local hookMgrRef = self

    --- The dropped material's own fill type, resolved exactly the way the engine
    --- resolves it at Combine.md:2703-2706: fruit type from the drop fill type, then
    --- that fruit's windrow fill type. Never hardcoded to STRAW, so the tracked-material
    --- set stays the single place that decides what is recorded.
    local function windrowFillTypeName(combineSelf)
        local spec = combineSelf.spec_combine
        local params = spec and spec.workAreaParameters
        local dropFillType = params and params.dropFillType
        if dropFillType == nil or g_fruitTypeManager == nil then return nil end

        local fruitDesc = g_fruitTypeManager:getFruitTypeByFillTypeIndex(dropFillType)
        if fruitDesc == nil or fruitDesc.index == nil then return nil end

        local windrowIdx = g_fruitTypeManager:getWindrowFillTypeIndexByFruitTypeIndex(fruitDesc.index)
        if windrowIdx == nil or g_fillTypeManager == nil then return nil end

        local ft = g_fillTypeManager:getFillTypeByIndex(windrowIdx)
        return ft and ft.name or nil
    end

    -- RSF-F212 (contract section 4): the straw's birth is the ground-condition
    -- carrier's, through a STRAW frame around the native call: the settlement barrier
    -- first, the observer recording the swath's own tipToGroundAroundLine, the produced
    -- litres (the native tip request, Combine.lua:733) entering the one-call account
    -- born at the deposit with the fresh-straw profile before the drop is handled, and
    -- the drop projected where it landed, combined with what survived there. The
    -- generic no-record birth below runs only while the carrier does not own this
    -- combine's deposits this frame (the ground family not armed), as it always has.
    if GroundNativeObserver ~= nil then
        local okObs, whyObs = GroundNativeObserver.install()
        if not okObs and whyObs ~= "CLIENT" then
            SoilLogger.warning("[SwathHook] ground-condition observer not installed (%s)", tostring(whyObs))
        elseif okObs and whyObs == nil then
            self:registerCleanup("DensityMapHeightUtil.tipToGroundAroundLine (ground-condition observer)", function()
                GroundNativeObserver.uninstall()
            end)
        end
    end
    local function strawCarrierOn(combine)
        local sfm = g_SoilFertilityManager
        return combine.isServer and GroundMovementCarrier ~= nil and sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled
    end
    local function beginStraw(combineSelf, workArea)
        local spec = combineSelf.spec_combine
        local params = spec ~= nil and spec.workAreaParameters or nil
        -- The native gate (Combine.lua:737): no active swath, or nothing to drop, is
        -- no deposit and opens no frame.
        if params == nil or not spec.isSwathActive or (tonumber(params.litersToDrop) or 0) <= 0 then return nil end
        local ok, frameOrErr = pcall(GroundMovementCarrier.begin, g_SoilFertilityManager.soilSystem, combineSelf, workArea,
            GroundMovementCarrier.KIND_STRAW, nil)
        if ok then return frameOrErr end
        SoilLogger.warning("[SwathHook] ground-condition carrier failed to begin (%s) - native work unaffected", tostring(frameOrErr))
        return nil
    end
    local function finishStraw(frame)
        local ok, err = pcall(GroundMovementCarrier.finish, frame)
        if not ok then SoilLogger.warning("[SwathHook] ground-condition carrier failed to finish (%s)", tostring(err)) end
    end
    local function packAll(...)
        return { n = select("#", ...), ... }
    end

    -- ONE-SHOT PROOF THAT THE WRAPPER ACTUALLY RAN, with the armed state in the
    -- SAME LINE. The install count above was non-zero for this hook's entire life
    -- while this body never executed once, so "patched" can never be the
    -- acceptance again.
    --
    -- The armed state is in the line for the reason it was added to the tedder
    -- hook at aa9e61f8: straw birth needs materialDown armed
    -- (it arms in SoilFertilitySystem:initialize, and the check below returns early
    -- when it has not), and then this wrapper runs and NOTHING FOLLOWS IT. A line
    -- that reads like success above a check that fails is exactly how a tester gets sent hunting an effect that cannot
    -- appear, and how a working repair gets reported as broken.
    local firstRunLogged = false

    local function makeWrapper(realFn)
        return function(combineSelf, workArea, ...)
            -- The STRAW frame opens before the native call (RSF-F212, above) and
            -- closes whether that call returned or raised; a raised error is re-raised
            -- unchanged and every return is forwarded to the engine's own caller.
            local frame = nil
            if strawCarrierOn(combineSelf) then frame = beginStraw(combineSelf, workArea) end
            -- MAINTENANCE row 145: with no STRAW frame, a litres-only observer frame learns
            -- what the swath's tip actually dropped, for the generic birth below.
            local light = nil
            if frame == nil and combineSelf.isServer and GroundNativeObserver ~= nil and GroundNativeObserver.isInstalled() then
                light = GroundNativeObserver.open({ owner = combineSelf, litresOnly = true, litres = 0 })
            end
            local packed = packAll(pcall(realFn, combineSelf, workArea, ...))
            if frame ~= nil then finishStraw(frame) end
            if light ~= nil then GroundNativeObserver.close(light) end
            if not packed[1] then error(packed[2], 0) end
            -- The native returns, forwarded whole at the end of this wrapper.
            local results = { unpack(packed, 2, packed.n) }

            if not firstRunLogged then
                firstRunLogged = true
                local mdNow = g_SoilFertilityManager
                    and g_SoilFertilityManager.soilSystem
                    and g_SoilFertilityManager.soilSystem.materialDown
                local armed = mdNow ~= nil and mdNow.isArmed ~= nil and mdNow:isArmed() or false
                local observed = GroundNativeObserver ~= nil and GroundNativeObserver.isInstalled()
                SoilLogger.info(
                    "[SwathHook] FIRST EXECUTION: the work-area wrapper ran on a real combine pass "
                    .. "(RSF-F226 combine half confirmed live). MaterialDown armed: %s. %s",
                    tostring(armed),
                    not armed
                        and "No straw birth will be recorded: MaterialDown is not armed."
                        or not observed
                        and "No straw birth will be recorded: the ground observer is not installed, so the litres a pass lands cannot be read."
                        or "A straw birth WILL be recorded when this pass lands litres on a field.")
            end

            if not combineSelf.isServer then return unpack(results) end

            -- Nothing landed on the ground (or there was no light frame to learn it): nothing to
            -- remember (MAINTENANCE row 145; results[1] is only the engine's request flag).
            local droppedLiters = light ~= nil and light.litres or 0
            if type(droppedLiters) ~= "number" or droppedLiters <= 0 then
                return unpack(results)
            end

            if not g_SoilFertilityManager
               or not g_SoilFertilityManager.soilSystem
               or not g_SoilFertilityManager.settings
               or not g_SoilFertilityManager.settings.enabled then
                return unpack(results)
            end

            -- RSF-F212: while the ground-condition carrier owns this combine's deposits
            -- this frame (the family armed, its frame above or a StockGuard lease), the
            -- straw's birth is the carrier's and this generic no-record birth stands down.
            if GroundMovementCarrier ~= nil and type(GroundMovementCarrier.handledThisFrame) == "function"
               and GroundMovementCarrier.handledThisFrame(combineSelf) then
                return unpack(results)
            end

            -- Birth is NOT gated on nutrientCycles: a player who turns nutrient
            -- cycling off should still get straw that remembers when it was cut
            -- (Arissani ruling 2026-07-30).
            local md = g_SoilFertilityManager.soilSystem.materialDown
            if not md or not md:isArmed() then return unpack(results) end

            pcall(function()
                local poly = buildSingleWorkAreaPolygon(workArea)
                if not poly then return end

                local cx, cz = 0, 0
                for _, v in ipairs(poly) do cx, cz = cx + v.x, cz + v.z end
                cx, cz = cx / #poly, cz / #poly

                local fieldId = hookMgrRef:getFieldIdAtWorldPosition(cx, cz)
                if not fieldId or fieldId <= 0 then return end

                -- nil name is allowed through: noteMaterialAt records it as an
                -- unnamed material rather than refusing, because the caller made no
                -- claim to check. A NAMED but untracked material is refused there.
                local name = windrowFillTypeName(combineSelf)
                if md:noteMaterialAt(poly, fieldId, name) then
                    SoilLogger.debug("[SwathHook] straw birth: field %d, %s, %.1fL landed",
                        fieldId, tostring(name), droppedLiters)
                end
            end)

            return unpack(results)
        end
    end

    -- INSTALL ON THE SLOT THE ENGINE ACTUALLY CALLS (RSF-F226, the combine half).
    --
    -- This used to assign vehicle.processCombineSwathArea, the instance copy that
    -- WorkArea:onLoad had already read from at WorkArea.lua:266, so the engine
    -- called its own captured pointer and never looked at ours again. Straw birth
    -- has therefore never been recorded from a combine swath in a shipped game,
    -- dead for exactly the same reason the tedder hook was.
    --
    -- The comment above this function already knew the class table was wrong. It
    -- just stopped one copy short: the instance copy is ALSO upstream of the
    -- captured pointer. Getting trap 3 right and trap 4 wrong looks identical from
    -- the log, because both produce a healthy non-zero patched count.
    --
    -- processCombineSwathArea has zero direct callers anywhere in the engine, the
    -- same as processTedderArea and processWindrowerArea, which is what confirms it
    -- is reached only through the work-area slot.
    local SITE = "combine swath"
    local activated = setmetatable({}, { __mode = "k" })
    local wrapSlot = HookManager.passThroughWhenInactive(makeWrapper)
    local function swathVehicle(vehicle)
        return HookManager.wrapWorkAreaProcessing(vehicle, "spec_combine", "processCombineSwathArea", wrapSlot, SITE, activated)
    end
    local patchedCount = 0
    local vs = g_currentMission and g_currentMission.vehicleSystem
    if vs and vs.vehicles then
        for _, vehicle in pairs(vs.vehicles) do
            patchedCount = patchedCount + swathVehicle(vehicle)
        end
    end

    -- And combines bought later: one route on the later-vehicle wrap.
    local route = self:addVehicleRoute(SITE, swathVehicle)
    self:registerSiteTeardown(SITE, route, activated, "processCombineSwathArea")

    -- A COUNT OF PATCHED WORK AREAS IS NOT EVIDENCE THE WRAPPER RUNS. The tedder
    -- hook's equivalent line reported a non-zero count for its entire life while
    -- nothing behind it executed once, and that is the whole reason F226 went
    -- unnoticed. The wrapper logs its FIRST REAL EXECUTION separately, with the
    -- armed state in the same line, and THAT is what proves the repair.
    SoilLogger.info(
        "[OK] Combine swath hook installed on %d work area(s). This is an INSTALL count, not proof it "
        .. "runs; watch for the first-execution line during an actual combine pass with the swath on.",
        patchedCount)
    return true
end

-- =========================================================
-- HOOK 1e3: Indoor mask lifecycle (RSF-F213, contract section 5)
-- =========================================================
-- The engine paints its indoor mask per placeable area through
-- IndoorMask:setStateByArea (environment/IndoorMask.lua:101-109): INDOOR from
-- PlaceableIndoorAreas:onFinalizePlacement (:67) after the placeable's own paint,
-- OUTDOOR from onDelete (:39). The shelter read caches an exposed fraction per Soil
-- cell, so a paint must drop the cells it touched. The wrap goes on the MISSION'S
-- INSTANCE (the class is shared engine code and the instance field shadows it for
-- exactly this mission), runs the original first and reports afterwards under
-- pcall: a paint that raised, or an area we cannot place, drops the whole cache.
-- Native PLACEABLE_ADDED/REMOVED messages fire BEFORE the paint and are not
-- subscribed here; the daily invalidation stays as the backstop for writers this
-- wrap does not see.
---@return boolean success
function HookManager:installIndoorMaskHook()
    local mission = g_currentMission
    local mask = mission ~= nil and mission.indoorMask or nil
    if mask == nil or type(mask.setStateByArea) ~= "function" then
        SoilLogger.warning("[IndoorMask] g_currentMission.indoorMask:setStateByArea not available - shelter invalidation relies on the daily backstop")
        return false
    end
    if rawget(mask, "_sfShelterWrap") ~= nil then return true end
    local original = mask.setStateByArea
    local function packAll(...)
        return { n = select("#", ...), ... }
    end
    local wrapper = function(maskSelf, area, indoor, ...)
        local packed = packAll(pcall(original, maskSelf, area, indoor, ...))
        local sfm = g_SoilFertilityManager
        local mw = sfm ~= nil and sfm.soilSystem ~= nil and sfm.soilSystem.materialWetness or nil
        if mw ~= nil and type(mw.onIndoorMaskChanged) == "function" then
            local okInv, errInv = pcall(mw.onIndoorMaskChanged, mw, area, indoor, packed[1] == true)
            if not okInv then SoilLogger.warning("[IndoorMask] shelter invalidation failed (%s)", tostring(errInv)) end
        end
        if not packed[1] then error(packed[2], 0) end
        return unpack(packed, 2, packed.n)
    end
    rawset(mask, "setStateByArea", wrapper)
    rawset(mask, "_sfShelterWrap", { original = original, wrapper = wrapper })
    self:registerCleanup("IndoorMask.setStateByArea (shelter invalidation)", function()
        if rawget(mask, "setStateByArea") == wrapper then
            rawset(mask, "setStateByArea", nil)
        end
        rawset(mask, "_sfShelterWrap", nil)
    end)
    SoilLogger.info("[OK] Indoor mask lifecycle hook installed on the mission's indoor mask")
    return true
end

-- =========================================================
-- HOOK 1f: Bale birth and death (SF-46 "THE YARD LADDER")
-- =========================================================
-- Two hooks on Bale's own lifecycle, both on methods the LUADOC shows BaleManager
-- calling on bale instances (Bale:register at BaleManager.md:154, Bale:delete inherited
-- and shown at PackedBale.md:36).
--
-- CLASS-LEVEL ASSIGNMENT IS CORRECT HERE, and it is worth saying why, because the
-- opposite is true two hooks up. The tedder hook must go on at instance level because
-- SpecializationUtil.registerFunction copies the function pointer into each vehicle
-- type's table, so a later class assignment patches a table nobody reads. A Bale is an
-- Object, not a Vehicle: it has no specializations and instances resolve through the
-- class table by metatable, so patching the class is what instances actually see.

--- Resolve the yard ladder, or nil when it is not available to take an event.
local function getArmedYardLadder()
    local sfm = g_SoilFertilityManager
    if sfm == nil or sfm.soilSystem == nil then return nil end
    if sfm.settings == nil or not sfm.settings.enabled then return nil end
    local yl = sfm.soilSystem.yardLadder
    if yl == nil or not yl:isArmed() then return nil end
    return yl
end

--- One bale's birth into the yard ladder: its node, fill type, level, capacity and
--- farm read off the live bale, and `birth` when a baler's creation frame supplies it
--- (RSF-F211). Shared by the generic Bale.register door and BalerCollection.
function HookManager.baleBirth(baleSelf, birth)
    local yl = getArmedYardLadder()
    if yl == nil or baleSelf == nil then return end
    local nodeId = baleSelf.nodeId
    if nodeId == nil then return end

    local ftName = "UNKNOWN"
    if baleSelf.getFillType ~= nil and g_fillTypeManager ~= nil then
        local ftIdx = baleSelf:getFillType()
        if ftIdx ~= nil and ftIdx > 0 then
            local ft = g_fillTypeManager:getFillTypeByIndex(ftIdx)
            if ft ~= nil then ftName = ft.name end
        end
    end

    local fillLevel = 0
    if baleSelf.getFillLevel ~= nil then
        fillLevel = baleSelf:getFillLevel() or 0
    end

    -- Capacity is a REAL getter (PackedBale.md:207), and it matters: it is one third of
    -- the re-attach heuristic key, so a fill-level stand-in would make the key drift
    -- every time a bale was partly used.
    local capacity = fillLevel
    if baleSelf.getCapacity ~= nil then
        capacity = baleSelf:getCapacity() or fillLevel
    end

    local farmId = 0
    if baleSelf.getOwnerFarmId ~= nil then
        farmId = baleSelf:getOwnerFarmId() or 0
    end

    yl:onBaleCreated(nodeId, baleSelf, ftName, fillLevel, farmId, capacity, birth)
end

--- Hooks Bale.register for the yard ladder's per-bale condition rows. Catches every
--- door a bale enters the world through: baler spawn, packed-bale unpacking, console
--- creation, PlaceableObjectStorage retrieval, and savegame load.
---@return boolean success
function HookManager:installBaleBirthHook()
    if Bale == nil or type(Bale.register) ~= "function" then
        SoilLogger.warning("[BaleBirth] Bale.register not available - yard ladder birth hook skipped")
        return false
    end

    local origRegister = Bale.register
    Bale.register = function(baleSelf, ...)
        -- DELEGATE FIRST, always. The bale must be fully registered before we read a
        -- thing off it, and our failure must never be able to stop a bale existing.
        local results = { origRegister(baleSelf, ...) }
        -- [RSF-F211] Inside a Baler's creation frame the frame binds this object when
        -- createBale returns; the generic birth waits for it.
        local deferred = false
        if BalerCollection ~= nil and type(BalerCollection.deferRegistration) == "function" then
            local okD, d = pcall(BalerCollection.deferRegistration, baleSelf)
            deferred = okD and d == true
        end
        if not deferred then
            pcall(HookManager.baleBirth, baleSelf, nil)
        end
        return unpack(results)
    end

    self:register(Bale, "register", origRegister, "Bale.register (yard ladder birth)")
    SoilLogger.info("[OK] Bale birth hook installed (Bale.register)")
    return true
end

--- Rectangle covering a baler pickup pass, expanded by the engine's own line radius.
--- A work area resolves to a LINE plus a radius, not a point
--- (DensityMapHeightUtil.getLineByArea, Baler.lua:1868), so the sample has to cover
--- what the pass actually sweeps.
---@return table|nil verts
local function pickupPolygonFromWorkArea(workArea)
    if workArea == nil or workArea.start == nil then return nil end
    if DensityMapHeightUtil == nil or DensityMapHeightUtil.getLineByArea == nil then return nil end
    local ok, lsx, _, lsz, lex, _, lez, lineRadius = pcall(
        DensityMapHeightUtil.getLineByArea, workArea.start, workArea.width, workArea.height)
    if not ok or lsx == nil or lex == nil or lsz == nil or lez == nil then return nil end

    local r = tonumber(lineRadius) or 0
    if r <= 0 then r = 0.5 end

    local dx, dz = lex - lsx, lez - lsz
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.001 then
        return {
            { x = lsx - r, z = lsz - r }, { x = lsx + r, z = lsz - r },
            { x = lsx + r, z = lsz + r }, { x = lsx - r, z = lsz + r },
        }
    end

    local px, pz = -dz / len * r, dx / len * r   -- perpendicular half-width
    return {
        { x = lsx + px, z = lsz + pz },
        { x = lex + px, z = lez + pz },
        { x = lex - px, z = lez - pz },
        { x = lsx - px, z = lsz - pz },
    }
end

--- THE BIRTH SAMPLE (RULED 2026-07-31). Samples the swath at the pickup and feeds the
--- yard ladder a litres-weighted average, so a bale is born knowing what it ate. The
--- rule, and why the accumulator is ours rather than the engine's, is in YardLadder.
---@return boolean success
function HookManager:installBalerPickupHook()
    -- [RSF-F211 part 2a] THE BALER COLLECTION. The old hook replaced Baler.processBalerArea
    -- and Baler.createBale on the CLASS table: a work area captures its processing
    -- pointer at load (WorkArea.lua:182-183) and every registered function is copied
    -- into the instance (SpecializationUtil.copyTypeFunctionsInto, :141-145), so neither
    -- replacement was ever reached. Now: the captured pickup pointer and the instance
    -- finishBale/createBale on every existing and newly added baler, and the class
    -- listeners the engine looks up at call time (SpecializationUtil.raiseEvent) for the
    -- collection context, the active add and the fill-change acceptance.
    if Baler == nil or type(Baler.processBalerArea) ~= "function" or BalerCollection == nil
       or type(Baler.onStartWorkAreaProcessing) ~= "function" or type(Baler.onEndWorkAreaProcessing) ~= "function"
       or type(Baler.onFillUnitFillLevelChanged) ~= "function" then
        SoilLogger.warning("[BalerCollection] Baler listeners or the collection module not available - bale births stay unknown")
        return false
    end

    local function packAll(...) return { n = select("#", ...), ... } end

    -- The class listeners (the engine reads spec[eventName] at call time).
    -- MAINTENANCE row 189 (RSF-F211 v1.1 :58, "restore only still-owned wrappers"): the
    -- teardown row below turns them inactive, and restores each original only while the
    -- live method is still ours. Under a later wrap (a StockGuard Baler wrap installed
    -- after ours) ours stays in that chain as a pure pass-through, so the later wrap is
    -- never erased while its owner still counts on it.
    local origStart = Baler.onStartWorkAreaProcessing
    local origEnd = Baler.onEndWorkAreaProcessing
    local origFill = Baler.onFillUnitFillLevelChanged
    local origTick = Baler.onUpdateTick
    local listeners = { active = true }
    local owned = {}
    owned[#owned + 1] = { key = "onStartWorkAreaProcessing", original = origStart, wrapper = function(balerSelf, ...)
        if not listeners.active then return origStart(balerSelf, ...) end
        local r = packAll(origStart(balerSelf, ...))
        pcall(BalerCollection.onStart, balerSelf)
        return unpack(r, 1, r.n)
    end }
    owned[#owned + 1] = { key = "onEndWorkAreaProcessing", original = origEnd, wrapper = function(balerSelf, ...)
        if not listeners.active then return origEnd(balerSelf, ...) end
        return BalerCollection.aroundEnd(balerSelf, origEnd, ...)
    end }
    owned[#owned + 1] = { key = "onFillUnitFillLevelChanged", original = origFill, wrapper = function(balerSelf, ...)
        if not listeners.active then return origFill(balerSelf, ...) end
        return BalerCollection.aroundFillChange(balerSelf, origFill, ...)
    end }
    -- [part 2b] The non-stop buffer's transfer into the chamber runs in onUpdateTick.
    if type(origTick) == "function" then
        owned[#owned + 1] = { key = "onUpdateTick", original = origTick, wrapper = function(balerSelf, ...)
            if not listeners.active then return origTick(balerSelf, ...) end
            return BalerCollection.aroundTick(balerSelf, origTick, ...)
        end }
    end
    for _, o in ipairs(owned) do Baler[o.key] = o.wrapper end
    self:registerCleanup("Baler collection listeners (still-owned restore)", function()
        listeners.active = false
        local restored, left = 0, 0
        for _, o in ipairs(owned) do
            if Baler[o.key] == o.wrapper then
                Baler[o.key] = o.original
                restored = restored + 1
            else
                left = left + 1
            end
        end
        SoilLogger.debug("[BalerCollection] teardown: %d class listener(s) restored, %d left in place inactive",
            restored, left)
    end)

    -- The captured pickup pointer: a carrier frame per call, the collection's handler.
    local function makePickupWrapper(original)
        return function(balerSelf, workArea, ...)
            local ctx = (g_server ~= nil and balerSelf.isServer) and BalerCollection.currentContext(balerSelf) or nil
            local frame = nil
            if ctx ~= nil and GroundMovementCarrier ~= nil and g_SoilFertilityManager ~= nil
               and g_SoilFertilityManager.settings ~= nil and g_SoilFertilityManager.settings.enabled then
                local okBegin, f = pcall(GroundMovementCarrier.begin, g_SoilFertilityManager.soilSystem,
                    balerSelf, workArea, GroundMovementCarrier.KIND_BALER)
                if okBegin and f ~= nil then
                    f.handler = BalerCollection.handler
                    f.collection = { sources = {}, unexplained = 0, raw = 0 }
                    frame = f
                elseif not okBegin then
                    SoilLogger.warning("[BalerCollection] pickup frame failed to begin (%s) - native work unaffected", tostring(f))
                end
            end
            local packed = packAll(pcall(original, balerSelf, workArea, ...))
            if frame ~= nil then pcall(GroundMovementCarrier.finish, frame) end
            if not packed[1] then error(packed[2], 0) end
            if ctx ~= nil then
                pcall(BalerCollection.closeCall, ctx, frame ~= nil and frame.collection or { sources = {}, unexplained = 0, raw = 0 }, packed[2])
            end
            return unpack(packed, 2, packed.n)
        end
    end

    local SITE = "baler collection"
    local activated = setmetatable({}, { __mode = "k" })
    local wrapSlot = HookManager.passThroughWhenInactive(makePickupWrapper)
    local fnWrapped = setmetatable({}, { __mode = "k" })
    local function wrapBaler(vehicle)
        if type(vehicle) ~= "table" or vehicle.spec_baler == nil then return 0 end
        local n = HookManager.wrapWorkAreaProcessing(vehicle, "spec_baler", "processBalerArea", wrapSlot, SITE, activated)
        -- The copied instance functions, each recorded beside its original for the
        -- still-owned teardown (RSF-F211 :58, :106).
        if type(vehicle.finishBale) == "function" and type(vehicle.createBale) == "function" then
            local a = HookManager.wrapInstanceFunction(vehicle, "_sfBalerWraps", "finishBale", function(own)
                return function(v, ...) return BalerCollection.aroundFinish(v, own, ...) end
            end)
            local b = HookManager.wrapInstanceFunction(vehicle, "_sfBalerWraps", "createBale", function(own)
                return function(v, ...) return BalerCollection.aroundCreate(v, own, ...) end
            end)
            -- [part 2b] The partial round bale's pad scope.
            local c = HookManager.wrapInstanceFunction(vehicle, "_sfBalerWraps", "setIsUnloadingBale", function(own)
                return function(v, ...) return BalerCollection.aroundUnloading(v, own, ...) end
            end)
            if a or b or c then
                fnWrapped[vehicle] = true
                n = n + 1
            end
        end
        return n
    end

    local vs = g_currentMission and g_currentMission.vehicleSystem
    local patched = 0
    if vs and type(vs.vehicles) == "table" then
        for _, vehicle in pairs(vs.vehicles) do patched = patched + wrapBaler(vehicle) end
    end
    -- Balers bought later: one route on the later-vehicle wrap.
    local route = self:addVehicleRoute(SITE, wrapBaler)
    self:registerSiteTeardown(SITE, route, activated, "processBalerArea", function()
        local restored, left = 0, 0
        for vehicle in pairs(fnWrapped) do
            local r, l = HookManager.releaseInstanceWraps(vehicle, "_sfBalerWraps")
            restored, left = restored + r, left + l
            fnWrapped[vehicle] = nil
        end
        return restored, left
    end)

    SoilLogger.info("[OK] Baler collection installed (captured pickup pointer, fill-change acceptance, bale binding; %d existing wrap(s))", patched)
    return true
end

--- [RSF-F211 part 2b] THE FORAGE WAGON COLLECTION: the captured processForageWagonArea
--- pointer and the instance fillForageWagon, on every existing and newly added wagon
--- (both are registered functions copied into the instance, ForageWagon.lua:25-29).
function HookManager:installForageWagonCollectionHook()
    if ForageWagon == nil or type(ForageWagon.processForageWagonArea) ~= "function" or ForageWagonCollection == nil then
        SoilLogger.warning("[ForageWagonCollection] ForageWagon or the collection module not available - wagon loads stay unknown")
        return false
    end
    local SITE = "forage wagon collection"
    local activated = setmetatable({}, { __mode = "k" })
    local wrapSlot = HookManager.passThroughWhenInactive(ForageWagonCollection.makePickupWrapper)
    local fnWrapped = setmetatable({}, { __mode = "k" })
    local function wrapWagon(vehicle)
        if type(vehicle) ~= "table" or vehicle.spec_forageWagon == nil then return 0 end
        local n = HookManager.wrapWorkAreaProcessing(vehicle, "spec_forageWagon", "processForageWagonArea", wrapSlot, SITE, activated)
        -- The copied fillForageWagon, recorded beside its original for the still-owned
        -- teardown (RSF-F211 :58).
        if HookManager.wrapInstanceFunction(vehicle, "_sfForageWagonWraps", "fillForageWagon", function(own)
            return function(v, ...) return ForageWagonCollection.aroundFill(v, own, ...) end
        end) then
            fnWrapped[vehicle] = true
            n = n + 1
        end
        return n
    end
    local vs = g_currentMission and g_currentMission.vehicleSystem
    local patched = 0
    if vs and type(vs.vehicles) == "table" then
        for _, vehicle in pairs(vs.vehicles) do patched = patched + wrapWagon(vehicle) end
    end
    -- Wagons bought later: one route on the later-vehicle wrap.
    local route = self:addVehicleRoute(SITE, wrapWagon)
    self:registerSiteTeardown(SITE, route, activated, "processForageWagonArea", function()
        local restored, left = 0, 0
        for vehicle in pairs(fnWrapped) do
            local r, l = HookManager.releaseInstanceWraps(vehicle, "_sfForageWagonWraps")
            restored, left = restored + r, left + l
            fnWrapped[vehicle] = nil
        end
        return restored, left
    end)
    SoilLogger.info("[OK] ForageWagon collection installed (captured pickup pointer, fill acceptance; %d existing wrap(s))", patched)
    return true
end

--- Hooks Bale.delete so a row dies with its bale. ONE door for every way a bale
--- leaves: sale, feeding out, mixing, our own condemnation, RealisticWeather's
--- deletion, and the engine bale cap. The brief lists those separately and notes the
--- cap's internals are unexamined; hooking the single exit means we never had to
--- examine them.
---@return boolean success
function HookManager:installBaleDeleteHook()
    if Bale == nil or type(Bale.delete) ~= "function" then
        SoilLogger.warning("[BaleDeath] Bale.delete not available - yard ladder rows will rely on the entityExists sweep")
        return false
    end

    local origDelete = Bale.delete
    Bale.delete = function(baleSelf, ...)
        -- Read the node BEFORE delegating: after the base call the node is gone.
        local yl = getArmedYardLadder()
        if yl ~= nil then
            pcall(function()
                if baleSelf.nodeId ~= nil then yl:onBaleRemoved(baleSelf.nodeId, baleSelf) end
            end)
        end
        return origDelete(baleSelf, ...)
    end

    self:register(Bale, "delete", origDelete, "Bale.delete (yard ladder death)")
    SoilLogger.info("[OK] Bale delete hook installed (Bale.delete)")
    return true
end

--- [RSF-F215] An object storage takes a bale in by deleting it (a bale that is not
--- fermenting) or by deleting it and re-creating it unregistered (a fermenting one):
--- AbstractBaleObject:addToStorage, PlaceableObjectStorage.lua:931-960. Either way the
--- bale keeps its native unique id and comes back out with it (:961-985). The class is
--- local there and reachable only as PlaceableObjectStorage.ABSTRACT_OBJECTS_BY_CLASS_NAME
--- ["Bale"] (:881-889); the storage calls addToStorage on an instance whose metatable is
--- that class (:428-431), so patching the class reaches it. Inside it, the bale's delete
--- is a move into storage (the yard ladder's REBIND to STORED), not a death.
---@return boolean success
function HookManager:installBaleStorageFrame()
    local reg = PlaceableObjectStorage ~= nil and PlaceableObjectStorage.ABSTRACT_OBJECTS_BY_CLASS_NAME or nil
    local cls = reg ~= nil and reg["Bale"] or nil
    if cls == nil or type(cls.addToStorage) ~= "function" then
        SoilLogger.warning("[BaleStorage] the object storage's bale class is not available - a stored bale's row retires instead of waiting")
        return false
    end
    local original = cls.addToStorage
    cls.addToStorage = function(abstractObject, storage, object, loadedFromSavegame, ...)
        local yl = getArmedYardLadder()
        local framed = yl ~= nil and object ~= nil and not loadedFromSavegame
        if framed then pcall(yl.beginStoring, yl, object) end
        local packed = { pcall(original, abstractObject, storage, object, loadedFromSavegame, ...) }
        if framed then pcall(yl.endStoring, yl, object) end
        if not packed[1] then error(packed[2], 0) end
        return unpack(packed, 2)
    end
    self:register(cls, "addToStorage", original, "AbstractBaleObject.addToStorage (yard ladder storage frame)")
    SoilLogger.info("[OK] Bale storage frame installed (the object storage's bale class)")
    return true
end

-- =========================================================
-- HOOK 2: All fertilizer application (Sprayer + Spreader)
-- =========================================================
--- Hooks Sprayer.onEndWorkAreaProcessing, which covers ALL fertilizer vehicles:
--- liquid sprayers, manure spreaders, dry fertilizer spreaders, slurry tankers, etc.
--- All of these use the Sprayer specialization in FS25 - there is no separate Spreader class.
--- onEndWorkAreaProcessing is called via dynamic event dispatch (SpecializationUtil.registerEventListener),
--- so replacing Sprayer.onEndWorkAreaProcessing works at any time, including post-load.
---@return boolean success True if hook installed successfully
function HookManager:installSprayerAreaHook()
    if not Sprayer or type(Sprayer.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("Could not install sprayer area hook - Sprayer.onEndWorkAreaProcessing not available")
        return false
    end

    -- Capture the HookManager instance as an upvalue. g_SoilFertilityManager is the
    -- SoilFertilityManager (not HookManager) and the HookManager lives at
    -- g_SoilFertilityManager.soilSystem.hookManager - easy to get wrong, so we just
    -- capture `self` here and reference it directly in the closure.
    local hookMgrRef = self

    local original = Sprayer.onEndWorkAreaProcessing
    Sprayer.onEndWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(self, dt, hasProcessed)
            -- Server only
            if not self.isServer then return end

            -- MAINTENANCE row 169: clear the multi-tank coverage hold at the start of every
            -- tick, so a throw inside a previous tick's secondary loop can never leave it set
            -- (the same clear-at-start discipline as RSF-F226d's _sfOverlapBlockedPass).
            if g_SoilFertilityManager ~= nil and g_SoilFertilityManager.soilSystem ~= nil then
                g_SoilFertilityManager.soilSystem._multiTankCoverageHold = nil
            end

            if not g_SoilFertilityManager or
               not g_SoilFertilityManager.soilSystem or
               not g_SoilFertilityManager.settings.enabled then
                return
            end

            local spec = self.spec_sprayer
            if not spec or not spec.workAreaParameters then return end

            -- [SF-73] Close the target cycle's record before anything touches the tank
            -- (the #764 snap below included). A target cycle that put no target product
            -- down (refused, priming, held, zero dose, or never processed by native)
            -- finishes here: nothing is bought, drawn or credited by this hook.
            local sf73TA = hookMgrRef:getTargetApplication()
            local sf73Cycle = sf73TA ~= nil and sf73TA:endCycle(self) or nil
            local sf73Plan = sf73Cycle ~= nil and sf73Cycle.committed or nil
            if sf73Cycle ~= nil then
                local spent = sf73Plan.dose == true and ((sf73Cycle.physical or 0) > 0 or sf73Cycle.short == true)
                if not spent then
                    local okF, errF = pcall(sf73TA.finishWithoutCredit, sf73TA, self, sf73Cycle)
                    if not okF then SoilLogger.warning("[SF-73] cycle finish failed: %s", tostring(errF)) end
                    return
                end
                if (sf73Cycle.physical or 0) <= 0 then
                    -- a dose native processed that drew nothing: a short removal, no litres to enter
                    local okC, errC = pcall(sf73TA.commit, sf73TA, self, sf73Cycle, false)
                    if not okC then SoilLogger.warning("[SF-73] cycle commit failed: %s", tostring(errC)) end
                    return
                end
            end

            -- Issue #764: after vanilla's drain the tank can sit at a tiny residual
            -- (0 < level < 0.0005) that displays as 0.000 but never crosses the
            -- engine's 0.00001 threshold, so the fill type never resets to UNKNOWN
            -- and Sprayer:processSprayerArea never raises the AI out-of-fill stop.
            -- Courseplay is never told the tank is empty and keeps driving. This
            -- happens when the final work-area pass's usage lands just under the
            -- remaining level; our speed-based getSprayerUsage makes that exact
            -- arithmetic vary run to run, which is the intermittency. Complete the
            -- drain through the engine's own API so its reset fires and the AI stop
            -- works again. Runs only when the tank is effectively empty.
            do
                local okFu, fuIdx = pcall(function() return self:getSprayerFillUnitIndex() end)
                if okFu and fuIdx then
                    local okLvl, level = pcall(function() return self:getFillUnitFillLevel(fuIdx) end)
                    local okTy, fillTy = pcall(function() return self:getFillUnitFillType(fuIdx) end)
                    if okLvl and okTy and level and level > 0 and level < 0.001
                            and fillTy and fillTy ~= FillType.UNKNOWN
                            -- RSF-F196 R3c: this negative delta reaches the purchase
                            -- intercept, which in buy mode charges it and stamps the
                            -- vehicle, and outside buy mode physically removes it. For a
                            -- product the start append just refused, either way moves
                            -- money or material in the same frame the dose was zeroed.
                            -- So consume the refusal on the fillTy already read above and
                            -- skip the snap entirely. A valid product keeps the incumbent
                            -- #764 behaviour unchanged, intermittency and AI stop included.
                            and not hookMgrRef:isRefusedProduct(fillTy) then
                        local okFarm, farmId = pcall(function() return self:getOwnerFarmId() end)
                        pcall(function()
                            self:addFillUnitFillLevel(farmId, fuIdx, -level, fillTy, ToolType.UNDEFINED)
                        end)
                    end
                end
            end

            -- RSF-F226d: a pass whose work-area processing WE blocked for overlap
            -- put nothing on the ground, so it must credit nothing here.
            --
            -- Why the guards below do not already catch it: this hook gates on
            -- sprayFillLevel > 0 and usage > 0, and BOTH are computed inside native
            -- onStartWorkAreaProcessing (the function begins at Sprayer.lua:855,
            -- usage is computed at :928), which runs before any work area's
            -- processingFunction and is untouched by our block. So on a blocked
            -- overlapping pass every guard below still passes, no product leaves
            -- the tank, and the nutrients land anyway. Free fertiliser for driving
            -- back over ground you already sprayed. #959 shipped that ungated into
            -- every ordinary save, with no error and nothing in the log.
            --
            -- DO NOT REPLACE THIS WITH A GATE ON isActive. Read the note directly
            -- below first. On an already-fertilised field the vanilla density map
            -- returns changedArea 0, so isActive stays false while product genuinely
            -- IS consumed; gating there drops every real application and
            -- reintroduces #764 exactly, which is the trap that note was written to
            -- prevent.
            --
            -- The overlap flag is the right signal precisely because it is set only
            -- when we refused the pass ourselves. Read through the ONE predicate the
            -- billing skip and SF-73 use (RSF-F226 finding 2): the flag AND an active
            -- gate, so a vehicle that drains through another processor is credited.
            if HookManager.isOverlapBlockedPass(self) then
                local _now = (g_currentMission and g_currentMission.time) or 0
                if not self._sfOverlapSkipLogAt or (_now - self._sfOverlapSkipLogAt) > 3000 then
                    self._sfOverlapSkipLogAt = _now
                    SoilLogger.debug(
                        "SprayerHook SKIP [overlap]: veh=%s - work area blocked for overlap, no nutrients, no coverage, no billing",
                        tostring(self.id))
                end
                return
            end

            -- #1193: a tick on which the game processed no work area put nothing on the ground.
            -- WorkArea:onUpdateTick sets a work area inactive when its implement is raised or off,
            -- when its spray type is not the active one, and when the land under it needs an owned
            -- farmland that the sprayer's farm does not have (land no farm owns, released land,
            -- another farm's land). Its processing function then never runs, and the engine still
            -- raises this event, with hasProcessed false. Before this return the credit below ran
            -- anyway, and drainCreditedLitres (#1154) took the credited litres out of a tank the game
            -- had not touched: the player paid for fertilizer the ground never got.
            --
            -- This is NOT a gate on wap.isActive (read the note below first, #764). On an already
            -- fertilised field the processing function still runs and returns no changed area, so
            -- hasProcessed is true while isActive is false, and that tick is still credited.
            -- Tested with == false and not ~= true: a caller that raises the event without the
            -- argument (older callers, other mods) is not a refusal.
            if hasProcessed == false then
                local _now = (g_currentMission and g_currentMission.time) or 0
                if not self._sfNotProcessedLogAt or (_now - self._sfNotProcessedLogAt) > 3000 then
                    self._sfNotProcessedLogAt = _now
                    SoilLogger.debug(
                        "SprayerHook SKIP [not processed]: veh=%s - the game processed no work area this tick, no nutrients, no coverage, no drain",
                        tostring(self.id))
                end
                return
            end

            -- Guard: sprayer must have a valid fill type and consumed product this frame.
            -- NOTE: We deliberately do NOT gate on spec.workAreaParameters.isActive here.
            -- isActive is only set true inside processSprayerArea when FSDensityMapUtil.updateSprayArea
            -- returns changedArea > 0 - i.e., when it actually paints terrain pixels.
            -- On fields that are already fully fertilized in the vanilla FS25 density map,
            -- updateSprayArea returns changedArea=0, isActive stays false, and our hook would
            -- silently skip every application even though the sprayer IS running and product IS
            -- being consumed. This was the root cause of "NPK never increases after field scan".
            -- Using sprayFillLevel > 0 and usage > 0 is the correct gate: if the sprayer has
            -- product and consumed some this frame, we should record the nutrient application.
            local fillTypeIndex = spec.workAreaParameters.sprayFillType
            local liters        = spec.workAreaParameters.usage
            local sprayFillLevel = spec.workAreaParameters.sprayFillLevel

            -- Issue #708: under AI/Courseplay control, vanilla onStartWorkAreaProcessing can
            -- leave wap.sprayFillType pointing at a different fill type than what is physically
            -- in the tank (multi-fill-unit machines, after a headland restart). Reading it as
            -- the product source then credits the WRONG nutrient profile to the soil and
            -- mislabels the HUD. Override at the top with the physical tank contents so the
            -- one fix corrects nutrient application, coverage label, and the custom-fill stamp
            -- together. The tank only wins when it holds a valid non-UNKNOWN type, so
            -- external-fill BUY mode (empty tank → keep wap value) is preserved.
            fillTypeIndex = SoilUtils.resolveSprayerFillTypeIndex(self, fillTypeIndex)

            -- [SF-73] A target dose enters the consequence path ONCE, with the actual
            -- physical litres (the applied delta, the bought litres or the station's
            -- removal), never the planned figure, and with the product it planned.
            if sf73Cycle ~= nil then
                fillTypeIndex  = sf73Plan.fillType
                liters         = sf73Cycle.physical
                sprayFillLevel = sf73Cycle.physical
            end

            -- wap.isActive is vanilla's own "I painted terrain and drained product this
            -- frame" flag: reset to false at the end of every onStartWorkAreaProcessing and
            -- set true only inside processSprayerArea, which runs only for genuinely active
            -- (lowered + on) work areas. Vanilla onEndWorkAreaProcessing removes fill ONLY
            -- when isActive is true, so isActive==true is hard proof the implement is
            -- applying to the ground right now - regardless of what getIsTurnedOn()/fold
            -- state report. Some modded spreaders (Agromet N250, JD34, T088 - issue #671)
            -- spread product while reporting getIsTurnedOn()==false and/or a fold state our
            -- guard reads as "folded", so the turnedOff/folded guards below would drop them
            -- every frame even though product is leaving the tank. We use isActive as a
            -- positive override: when the engine confirms active application, we trust it
            -- over those flags. We do NOT gate ON isActive (never skip merely because it is
            -- false) - the saturated-field path where isActive can be false still flows
            -- through via the turnedOn check and the usage/fillLevel/speed guards below.
            local wapActive = spec.workAreaParameters.isActive == true

            -- Issue #668 diagnostics: several spreaders (modded + some modhub manure
            -- spreaders, e.g. Agromet N250 / JD34) are recognized by the SprayUsage hook
            -- but never reach the nutrient apply below - a silent early-return drops them.
            -- Log which guard fired (throttled once / 3 s per vehicle, debug-mode only) so a
            -- single user log pinpoints the exact cause instead of us guessing.
            local function _sfApplySkipLog(reason)
                local _now = (g_currentMission and g_currentMission.time) or 0
                if not self._sfApplySkipLogAt or (_now - self._sfApplySkipLogAt) > 3000 then
                    self._sfApplySkipLogAt = _now
                    local ftName = "?"
                    local ft = fillTypeIndex and g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
                    if ft then ftName = ft.name end
                    SoilLogger.debug("SprayerHook SKIP [%s]: veh=%s type=%s usage=%s fillLevel=%s isActive=%s - nutrient apply skipped",
                        reason, tostring(self.id), ftName, tostring(liters), tostring(sprayFillLevel), tostring(wapActive))
                end
            end

            -- turnedOff guard (issue b16e5df: driving with the implement turned off must
            -- not apply). Skipped when wapActive - a working spreader that mis-reports
            -- getIsTurnedOn()==false (issue #671) still applies because the engine confirmed
            -- ground application this frame. A genuinely-off implement never processes a work
            -- area, so wapActive is false and this guard still catches it.
            if not wapActive and self.getIsTurnedOn ~= nil and not self:getIsTurnedOn() then
                _sfApplySkipLog("turnedOff")
                return
            end

            -- Guard: folded implement must not record nutrient application.
            -- Mirror vanilla Foldable line 1286: working position is dir==-1,fa==0 OR dir==1,fa==1.
            -- turnOnFoldDirection is always 1 or -1 after Foldable init; nil falls back to
            -- animation-only detection (0 < fa < 1).
            -- Skipped when wapActive: a folded implement in transport raises its work areas,
            -- so the engine never processes them and wapActive stays false - the guard still
            -- fires. But a working spreader whose foldable spec our heuristic misreads as
            -- "folded" (issue #671) has wapActive true and is correctly let through.
            if not wapActive and self.spec_foldable then
                local foldSpec = self.spec_foldable
                local fa  = foldSpec.foldAnimTime
                local dir = foldSpec.turnOnFoldDirection
                if fa ~= nil then
                    local folded = dir ~= nil and ((dir == -1 and fa ~= 0) or (dir == 1 and fa ~= 1))
                                or (dir == nil and fa > 0 and fa < 1)
                    if folded then
                        _sfApplySkipLog("folded")
                        return
                    end
                end
            end

            if not fillTypeIndex or fillTypeIndex <= 0 then return end

            -- Track the active custom fill type BEFORE the liters/sprayFillLevel guards.
            -- When AI uses external-fill BUY mode, wap.usage is always 0 (no tank depletion),
            -- so the guards below would exit early every frame and _soilLastCustomFillType
            -- would never be set. getExternalFill (Hook 9) relies on this field to identify
            -- the intended product when fillType arrives as UNKNOWN - without it, Hook 9
            -- falls through to original and no money is ever charged (issue #205).
            -- RSF-F196 R1b: the _soilLastCustomFillType stamp that used to be written
            -- here is retired as an identity authority. Every consumer now resolves
            -- intent through HookManager:resolveCustomProductIntent, whose third step
            -- is the engine's own synced lastValidFillType, so the empty-tank answer no
            -- longer depends on a private field this hook happened to set on the server.

            -- AI-1: an AI helper spraying in buy mode currently leaves the ground
            -- untouched. Buy mode ships zero usage and zero sprayFillLevel (the tank
            -- is externally filled, never drained, so the two guards below exit
            -- every frame) while Hook 9's getExternalFill already charged the farm
            -- at the 1.5x AI premium. Suite doctrine: an AI action triggers our
            -- consequence like a player's. Detect a genuinely-working AI helper in
            -- buy mode and inject the three work-area parameters the guards read.
            -- Genuinely working is established upstream (the turnedOn / folded guards
            -- above already passed; the speed guard below stays). The usage is the
            -- SAME speed x width x litersPerSecond figure the external-fill billing
            -- uses (Hook 9, getExternalFill), so agronomy matches what was paid for.
            -- wap.sprayVehicle is NEVER set: the :4023 self-skip is the double-charge
            -- protection and it keys on that field staying nil on the external-fill
            -- path. isInBuyMode is scoped inside installPurchaseRefillHook, so the
            -- detection is mirrored inline (same three mission flags, same AI paths).
            -- RSF-F196 R3b: AI-1's entry condition is both dose fields being zero or
            -- nil, which is exactly what R2 leaves behind for a refused product, so a
            -- numeric refusal is indistinguishable from an empty buy-mode tank here
            -- and the `or 1` litres-per-second fallback below would fabricate a dose
            -- for a product with no registered spray type. Ask the refused table by
            -- name, BEFORE the injection, so that fallback is never reached. The
            -- direct candidate is the post-native work-area fill type, which covers
            -- an attached source; the resolver's tank steps cover loaded and empty
            -- buy-mode tanks on server and client.
            local _refusedPass = hookMgrRef:isRefusedProduct(
                hookMgrRef:resolveCustomProductIntent(self, spec.workAreaParameters.sprayFillType))
            if (liters == nil or liters <= 0) and (sprayFillLevel == nil or sprayFillLevel <= 0)
                    and not _refusedPass then
                local isAI = false
                local okAIb, resAIb = pcall(function() return self:getIsAIActive() end)
                if okAIb and resAIb then isAI = true end
                -- #1098: the spec_aiVehicle term is NOT a driving signal and is
                -- not read here any more. It is absent from the 1.20 engine and
                -- was true on 1.24 while a player drove manually, which is
                -- enough to show it cannot decide this. Left in, it fabricated
                -- usage for an otherwise empty manual pass - measured at 240 L
                -- - which changes application, not only money. getIsAIActive()
                -- above already covers the vanilla helper.
                if not isAI and self.spec_aiJobVehicle and self.spec_aiJobVehicle.job ~= nil then isAI = true end
                if not isAI and self.spec_cpAIWorker and self.spec_cpAIWorker.isActive then isAI = true end
                if not isAI and self.cp and self.cp.isActive then isAI = true end

                local buyActive = false
                if isAI and g_currentMission and g_currentMission.missionInfo then
                    local mi = g_currentMission.missionInfo
                    local ftB = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
                    local ftNameB = ftB and ftB.name or "UNKNOWN"
                    if ftNameB == "LIQUIDMANURE" or ftNameB == "DIGESTATE" then
                        buyActive = (mi.helperSlurrySource == 2)
                    elseif ftNameB == "MANURE" then
                        buyActive = (mi.helperManureSource == 2)
                    else
                        buyActive = (mi.helperBuyFertilizer == true)
                    end
                end

                if buyActive then
                    -- Same billing figure as getExternalFill (Hook 9):
                    -- scale x litersPerSecond x actualSpeed_km/h x workWidth_m x dt_ms x 0.001
                    local actualSpeedKmh = math.abs(self.lastSpeed or 0) * 3600
                    if actualSpeedKmh >= 0.5 then
                        local specB   = self.spec_sprayer
                        local usScaleB = specB and specB.usageScale
                        local okASTb, activeSpTB = pcall(function() return self:getActiveSprayType() end)
                        if okASTb and activeSpTB and activeSpTB.usageScale then
                            usScaleB = activeSpTB.usageScale
                        end
                        local workWidthB = (usScaleB and usScaleB.workingWidth) or 12
                        if usScaleB and usScaleB.workAreaIndex then
                            local okWB, wB = pcall(function() return self:getWorkAreaWidth(usScaleB.workAreaIndex) end)
                            if okWB and wB and wB > 0 then workWidthB = wB end
                        end
                        local fillScaleB = 1
                        if specB and specB.usageScale then
                            local ftScalesB = specB.usageScale.fillTypeScales
                            fillScaleB = (ftScalesB and ftScalesB[fillTypeIndex]) or specB.usageScale.default or 1
                        end
                        local spTB = g_sprayTypeManager and g_sprayTypeManager:getSprayTypeByFillTypeIndex(fillTypeIndex)
                        local lpsB = spTB and spTB.litersPerSecond or 1
                        local injectedUsage = fillScaleB * lpsB * actualSpeedKmh * workWidthB * dt * 0.001

                        if injectedUsage > 0 then
                            spec.workAreaParameters.usage          = injectedUsage
                            spec.workAreaParameters.sprayFillLevel = injectedUsage
                            spec.workAreaParameters.sprayFillType  = fillTypeIndex
                            liters         = injectedUsage
                            sprayFillLevel = injectedUsage
                            SoilLogger.debug("AI-1: buy-mode AI helper injected usage=%.2f L (agronomy matches billing)",
                                injectedUsage)
                        end
                    end
                end
            end

            if not liters or liters <= 0 then
                -- Throttle: log at most once per 3 s per vehicle to avoid headland-turn spam
                local _now = g_currentMission and g_currentMission.time or 0
                if not self._sfZeroUsageLogAt or (_now - self._sfZeroUsageLogAt) > 3000 then
                    self._sfZeroUsageLogAt = _now
                    SoilLogger.debug("SprayerHook: usage=0 for fillType=%d fillLevel=%.1f - no product consumed (multi-boom or section-control gate?)",
                        fillTypeIndex or -1, sprayFillLevel or 0)
                end
                return
            end
            if not sprayFillLevel or sprayFillLevel <= 0 then
                _sfApplySkipLog("noFillLevel")
                return
            end

            -- Require minimum forward speed (matches WeedSpotSpray.onEndWorkAreaProcessing).
            -- A stationary sprayer drains the tank and consumes liters but covers no ground -
            -- without this guard coverage climbs to 100% without moving.
            local _spd = tonumber(self.getLastSpeed and self:getLastSpeed()) or 0
            -- Towed spreaders/sprayers have no independent physics body, so their own
            -- getLastSpeed() can report ~0 even while the tractor is moving. Borrow the
            -- rootVehicle (tractor) speed the same way installSprayerUsageHook does
            -- (issue #668) - without this a moving towed manure spreader is silently
            -- dropped here even though SprayUsage shows it consuming product.
            if _spd < 0.5 then
                local root = self.rootVehicle
                if root and root ~= self and root.getLastSpeed then
                    local rootSpd = tonumber(root:getLastSpeed()) or 0
                    if rootSpd > _spd then _spd = rootSpd end
                end
            end
            if _spd < 0.5 and sf73Cycle == nil then
                _sfApplySkipLog(string.format("tooSlow spd=%.2f", _spd))
                return
            end

            -- #1154: the litres this tick's credit actually applied, counted where the credit is
            -- made (applySingle) and read after the closure, so the drain that runs after every
            -- other hook (HookManager.drainCreditedLitres) can take exactly those litres out of
            -- the tank when the game did not.
            local sfCreditedLiters = 0

            local success, errorMsg = pcall(function()
                local fillType = g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
                if not fillType then return end

                -- #780 hardening: if the resolved fill type is NOT a recognized fertilizer /
                -- protection product but wap.sprayFillType (the type vanilla actually applied
                -- this frame from the real source) IS, prefer the vanilla value instead of
                -- silently dropping the credit. The effect classification below re-derives
                -- isFertilizer / herb / pest / disease from fillType.name after this swap.
                local _ftName = fillType.name
                local _isRecognized = SoilConstants.FERTILIZER_PROFILES[_ftName] ~= nil
                    or (SoilConstants.WEED_PRESSURE and SoilConstants.WEED_PRESSURE.HERBICIDE_TYPES and SoilConstants.WEED_PRESSURE.HERBICIDE_TYPES[_ftName] ~= nil)
                    or (SoilConstants.PEST_PRESSURE and SoilConstants.PEST_PRESSURE.INSECTICIDE_TYPES and SoilConstants.PEST_PRESSURE.INSECTICIDE_TYPES[_ftName] ~= nil)
                    or (SoilConstants.DISEASE_PRESSURE and SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES and SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES[_ftName] ~= nil)
                if not _isRecognized then
                    local _wapFT = spec.workAreaParameters and spec.workAreaParameters.sprayFillType
                    if _wapFT and _wapFT > 0 and _wapFT ~= fillTypeIndex then
                        local _wapFillType = g_fillTypeManager:getFillTypeByIndex(_wapFT)
                        if _wapFillType then
                            SoilLogger.debug("SprayerHook: resolved type %s unrecognized - using wap.sprayFillType %s (external/chain supply, #780)",
                                _ftName, _wapFillType.name)
                            fillTypeIndex = _wapFT
                            fillType = _wapFillType
                            -- RSF-F196 R1b: the stamp write that used to follow here is
                            -- retired; see the note at the primary resolution above.
                        end
                    end
                end

                -- Check herbicide first (mutually exclusive with fertilizer profiles)
                local herbTypes = SoilConstants.WEED_PRESSURE and SoilConstants.WEED_PRESSURE.HERBICIDE_TYPES
                local herbEffectiveness = herbTypes and herbTypes[fillType.name]
                
                -- Check insecticide
                local pestTypes = SoilConstants.PEST_PRESSURE and SoilConstants.PEST_PRESSURE.INSECTICIDE_TYPES
                local pestEffectiveness = pestTypes and pestTypes[fillType.name]
                
                -- Check fungicide
                local diseaseTypes = SoilConstants.DISEASE_PRESSURE and SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES
                local diseaseEffectiveness = diseaseTypes and diseaseTypes[fillType.name]
                
                local isFertilizer = SoilConstants.FERTILIZER_PROFILES[fillType.name] ~= nil

                -- Crop protection products (INSECTICIDE, FUNGICIDE, HERBICIDE) that are also
                -- listed in FERTILIZER_PROFILES carry pestReduction/diseaseReduction markers
                -- and are routed through applyFertilizer → on*Applied internally.
                -- We must NOT also call on*Applied directly from here, or they would be
                -- double-applied. Only use the direct path for products NOT in FERTILIZER_PROFILES
                -- (e.g. the base game's HERBICIDE, or a mod's PESTICIDE: fill types with no profile entry).
                local herbOnlyDirect = herbEffectiveness and not isFertilizer
                local pestOnlyDirect = pestEffectiveness and not isFertilizer
                local diseaseOnlyDirect = diseaseEffectiveness and not isFertilizer

                if not isFertilizer and not herbOnlyDirect and not pestOnlyDirect and not diseaseOnlyDirect then return end

                -- Resolve field from vehicle root position.
                -- When the tractor body straddles a field boundary (common on edge fields),
                -- rootNode may fall outside the polygon and return nil. Fall back to the
                -- work-area midpoint of each attached implement so LIQUIDLIME and other
                -- products applied by a trailed sprayer are attributed correctly.
                local x, _, z = getWorldTranslation(self.rootNode)
                if not x then return end

                -- PHASE 5: route through shared MapDataGrid-backed cache.
                -- skipNegativeCache=true: if the cache has a stale -1 for this position
                -- (queried before the field was registered, e.g. freshly-purchased land),
                -- fall through to the live g_fieldManager slow-path query rather than
                -- returning nil and silently dropping the fertilizer application.
                local fieldId = (sf73Cycle ~= nil) and sf73Plan.fieldId
                    or hookMgrRef:getFieldIdAtWorldPosition(x, z, true)

                -- Fallback: try the midpoints of work areas on attached implements
                if not fieldId or fieldId <= 0 then
                    local attachedImpls = self.spec_attacherJoints and self.spec_attacherJoints.attachedImplements
                    if attachedImpls then
                        for _, impl in ipairs(attachedImpls) do
                            local obj = impl and impl.object
                            if obj then
                                -- Try implement rootNode first
                                local ix, _, iz = getWorldTranslation(obj.rootNode)
                                if ix then fieldId = hookMgrRef:getFieldIdAtWorldPosition(ix, iz, true) end
                                -- Then try each work area start point
                                if (not fieldId or fieldId <= 0) and obj.spec_workArea and obj.spec_workArea.workAreas then
                                    for _, wa in ipairs(obj.spec_workArea.workAreas) do
                                        if wa.start then
                                            local sx, _, sz = getWorldTranslation(wa.start)
                                            if sx then fieldId = hookMgrRef:getFieldIdAtWorldPosition(sx, sz, true) end
                                        end
                                        if fieldId and fieldId > 0 then break end
                                    end
                                end
                            end
                            if fieldId and fieldId > 0 then break end
                        end
                    end
                end

                if not fieldId or fieldId <= 0 then
                    SoilLogger.debug("SprayerHook: no field at rootNode (%.1f,%.1f) - skipping %s apply",
                        x, z, fillType and fillType.name or "?")
                    return
                end

                -- Rate multiplier is applied to wap.usage by installSprayerStartHook before
                -- onEndWorkAreaProcessing runs. liters (= wap.usage) already reflects the
                -- multiplier; do NOT multiply again or nutrient gain would be multiplier².
                -- Keep rateMultiplier lookup for burn-threshold check only.
                -- Resolve via rootVehicle.id so separate tanker + boom setups match
                -- (rate stored on root vehicle by getApplicatorVehicle, #754).
                local rm = g_SoilFertilityManager.sprayerRateManager
                local _root = self.rootVehicle
                local _rateVehId = (_root and _root ~= self) and (_root.id or 0) or (self.id or 0)
                local rateMultiplier = (rm ~= nil) and rm:getMultiplier(_rateVehId) or 1.0
                if sf73Cycle ~= nil then
                    -- [SF-73] the target dose is its own rate: physical litres over the
                    -- machine's measured 1x capacity on the same footprint
                    local cap = sf73Plan.capacity or 0
                    rateMultiplier = (cap > 0) and (liters / cap) or 1.0
                end
                -- #1063 part 3 (W3): the rate the player selected, for the pass-coverage
                -- notice applyFertilizer may show this tick. An SF-73 target cycle's own dose
                -- rate is not a selection: its notice names the AUTO target rate instead (W2).
                -- Both cleared after the pcall below, with _sf73TargetField.
                local _ssRate = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
                if _ssRate then
                    _ssRate._passRateMult = (sf73Cycle == nil) and rateMultiplier or nil
                    _ssRate._passRateTarget = (sf73Cycle ~= nil) or nil
                end
                local effectiveLiters = liters

                -- [#1063] The litres per hectare this pass put down, which the litre
                -- coverage estimate divides out so a covered field reads covered at any
                -- rate: the native rate of the product credited, from the terms Soil's
                -- usage formula uses, times the multiplier the start hook actually
                -- applied (rateMultiplier above misses SF-79's pH factor).
                local _wapCov = spec.workAreaParameters
                local coverageLitersPerHa = HookManager.getNativeSprayRatePerHa(self, fillTypeIndex)
                    * ((_wapCov and _wapCov.sfRateMult) or 1.0)
                -- #1063 W2: an SF-73 target cycle counts the ground it dosed, not its dose. The
                -- start hook leaves a target cycle at 1.0x, so the native rate above would count
                -- its litres as dose. Its own litres per hectare are its litres over the plan's
                -- accepted footprint (the closed pixels it doses), so the litre track adds
                -- exactly that footprint at whatever rate it applied. A refused, priming, held
                -- or zero cycle never reaches this line: it finished at the top of this hook.
                if sf73Cycle ~= nil then
                    local acceptedHa = sf73Plan.acceptedHa
                    coverageLitersPerHa = (type(acceptedHa) == "number" and acceptedHa > 0 and liters > 0)
                        and (liters / acceptedHa) or nil
                end

                -- Section Control double-penalty fix (Issue #345):
                -- wap.usage already reflects section shutoff (VariableWorkWidth.getIsWorkAreaActive
                -- gates each work area on section.isActive), so 'liters' is already proportionally reduced.
                -- Do NOT multiply by coverageFraction again, otherwise we quadratically penalize the dosage.

                -- ── Coverage tracking ──────────────────────────────────────────────
                -- Crop protection that is NOT a fertilizer profile (herbicide, PESTICIDE,
                -- PROPICONAZOLE and the other named fungicides) has no fertilizer credit, so
                -- its coverage is counted here from the litres (updateFractions=true).
                -- Every fertilizer profile, the profile-plus-protection ones (SF's INSECTICIDE
                -- and FUNGICIDE) included, passes false here and is counted ONCE: by
                -- markBoomCells on a VWW rig, or by the litre track after the credit on a rig
                -- without VWW sections, and in both only when the credit's result is true
                -- (RSF-F196 V7, DESIGN-CHECK row 70).
                -- MAINTENANCE row 170: this used to be
                -- `(not isFertilizer) or (isFertilizer and _hasCropProt)`, which is nil, not
                -- false, for a plain fertilizer and truthy for a dual-purpose one, so both
                -- counted their litres here and again after the credit, and a pass the V7
                -- gate refused still counted here. The gap it was added for (#753, coverage
                -- stuck on a sprayer without VWW sections) is cured by that commit's
                -- _geometricCoverageOwner flag (and the later F61 clear below), and PROPICONAZOLE is not a profile, so
                -- `not isFertilizer` already counts it.
                local _useLitCov = not isFertilizer
                -- #1039: whether this pass is governed by its VWW sections. The one answer
                -- for the section credit and both stamp choices below: a sprayer with
                -- sections whose active spray type does not use them (lime on the
                -- Streumaster) is a pass without sections, like the Bredal K105.
                local sectioned = hookMgrRef:_isSectionedPass(self)
                if g_SoilFertilityManager.soilSystem then
                    -- F61: for non-VWW implements using liter-based coverage, clear stale
                    -- _geometricCoverageOwner so a previous VWW session's guard does not
                    -- block the liter path (line 5123 in trackSprayerCoverage).
                    if not sectioned and g_SoilFertilityManager.soilSystem.fieldData
                       and g_SoilFertilityManager.soilSystem.fieldData[fieldId] then
                        g_SoilFertilityManager.soilSystem.fieldData[fieldId]._geometricCoverageOwner = nil
                    end
                    g_SoilFertilityManager.soilSystem:trackSprayerCoverage(fieldId, liters, fillType.name, _useLitCov, coverageLitersPerHa)
                end

                -- ── Sub-field section attribution (issue #300) ────────────────────
                -- When the pass is sectioned, distribute the nutrient credit
                -- across active section nodes so that boundary passes only affect the
                -- portion of the field the boom is actually spraying.
                -- Falls back to the rootNode single-field path otherwise (#1039: every
                -- section of a lime pass is active at full width, so a midpoint up to
                -- 10.5 m out could credit a field the spreader never reached).
                local rootX, _, rootZ = getWorldTranslation(self.rootNode)
                local vww = self.spec_variableWorkWidth
                local soilSys = g_SoilFertilityManager.soilSystem

                -- Section scratch + variable-rate state, hoisted to the scope shared by the
                -- primary VWW block and the multi-tank block below. The primary block populates
                -- them; the multi-tank block reuses scratch and scratchN (or the safe defaults
                -- when there are no active sections) and shares a second tank evenly. Declaring them here prevents the multi-tank
                -- block from referencing out-of-scope locals, which resolved to nil globals and
                -- crashed on `scratchN > 0` (compare number < nil) 1000+ times per spray pass.
                local scratch = hookMgrRef._sectionScratch
                local scratchN = 0
                local vrSectionRates = nil
                local vrWeightSum = 0.0
                local vrMissingWeight = 1.0   -- the weight of a section with no stored rate (see below)
                local herbAreaFraction = 1

                -- RSF-F905: for a lime / organic amendment, capture THIS tick's boom points
                -- before the application so the burn can be metered against the ground the
                -- boom actually covered, not one sample point. Pure read, nothing marked; the
                -- markBoomCells sweep further down keeps its own later capture and purpose.
                local burnBoomPts = nil
                if soilSys and isFertilizer and soilSys.computeCoveredBurnShare then
                    local prof = SoilConstants.FERTILIZER_PROFILES[fillType.name]
                    if prof and ((prof.pH and prof.pH > 0) or prof.OM) then
                        burnBoomPts = hookMgrRef:getBoomCellPositions(self, rootX, rootZ)
                    end
                end

                -- RSF-F196 V7: the application's result. The fertilizer-specific effects
                -- below and after the section loop require it to be exactly true. It
                -- starts true and any section's application that returns anything else
                -- clears it; refusal is per product, so every section of a pass agrees.
                -- Crop-protection-only products never set it and are never gated by it.
                local fertResult = true
                local function applySingle(fId, sectionLiters, spx, spz)
                    if not fId or fId <= 0 then return end
                    if soilSys then
                        soilSys._lastSprayX = spx or rootX
                        soilSys._lastSprayZ = spz or rootZ
                    end
                    SoilLogger.debug("Sprayer/Spreader hook: Field %d, %s, %.4fL (x%.2f rate)",
                        fId, fillType.name, sectionLiters, rateMultiplier)
                    if isFertilizer then
                        if soilSys:onFertilizerApplied(fId, fillTypeIndex, sectionLiters, burnBoomPts) ~= true then
                            fertResult = false
                        else
                            sfCreditedLiters = sfCreditedLiters + sectionLiters
                        end
                    else
                        -- crop protection with no fertilizer profile: applied directly below
                        sfCreditedLiters = sfCreditedLiters + sectionLiters
                    end
                    if herbOnlyDirect and soilSys.onHerbicideAppliedDirect then
                        soilSys:onHerbicideAppliedDirect(fId, herbEffectiveness, sectionLiters * herbAreaFraction, fillType.name)
                    end
                    if pestOnlyDirect and soilSys.onInsecticideAppliedDirect then
                        soilSys:onInsecticideAppliedDirect(fId, pestEffectiveness, sectionLiters, fillType.name)
                    end
                    if diseaseOnlyDirect and soilSys.onFungicideAppliedDirect then
                        soilSys:onFungicideAppliedDirect(fId, diseaseEffectiveness, sectionLiters, fillType.name)
                    end
                    local entry = SoilConstants.FERTILIZER_PROFILES[fillType.name]
                    if fertResult and entry and (entry.N or entry.P or entry.K) and
                       rateMultiplier > SoilConstants.SPRAYER_RATE.BURN_RISK_THRESHOLD then
                        soilSys:applyBurnEffect(fId, rateMultiplier, fillType.name)  -- + product name
                    end
                    -- CD-14 heat scorch: called UNCONDITIONALLY, BESIDE the burn
                    -- branch, never inside the FERTILIZER_PROFILES N/P/K guard
                    -- (SULFUR / COPPER_HYDROXIDE take the fungicide branch above and
                    -- would never reach a guarded line). The HEAT_SENSITIVITY probe
                    -- inside applyScorchEffect is the whole cost when absent.
                    -- RSF-F196 V7: a fertilizer product's scorch requires result == true;
                    -- a crop-protection-only product is not gated and keeps its scorch.
                    if not isFertilizer or fertResult then
                        soilSys:applyScorchEffect(fId, fillType.name)
                    end
                end

                if sf73Cycle == nil and sectioned then
                    SoilLogger.debug("SprayerHook: VWW path - %d total sections for %s", #vww.sections, fillType.name)
                    -- Collect active sections into pre-allocated scratch table (avoids per-tick allocation).
                    -- Assigns the hoisted vars (declared above); the multi-tank block reuses scratch
                    -- and scratchN.
                    scratch = hookMgrRef._sectionScratch
                    scratchN = 0
                    for _, section in ipairs(vww.sections) do
                        if section.isActive or section.isCenter then
                            scratchN = scratchN + 1
                            scratch[scratchN] = section
                        end
                    end
                    for i = scratchN + 1, #scratch do scratch[i] = nil end
                    herbAreaFraction = scratchN / #vww.sections

                    if scratchN > 0 then
                        -- Variable Rate (System 3): look up per-section weights if active
                        vrSectionRates = nil
                        do
                            local sfmVR = g_SoilFertilityManager
                            local smVR  = sfmVR and sfmVR.sensorManager
                            -- only the rates a hook stored on this tick for this product
                            if smVR and type(smVR.getCurrentSectionRates) == "function" then
                                vrSectionRates = smVR:getCurrentSectionRates(self.id, fillTypeIndex)
                            end
                        end

                        -- Normalize VR weights so total nutrient credit == effectiveLiters.
                        -- VR redistribution does NOT change the total; it only shifts credit
                        -- toward deficit sections. Without normalization, applySingle would
                        -- receive (wap.usage * manualMult) * vrWeight - a double reduction
                        -- when auto rate selects a sub-unity multiplier (#555/#538).
                        -- A section with no stored rate (a centre section, which the Variable
                        -- Rate hook skips, or a See & Spray section over no readable ground)
                        -- takes the mean of the stored rates, so it neither draws nor gives
                        -- away credit.
                        vrMissingWeight = 1.0
                        if vrSectionRates then
                            local wSum, wN = 0.0, 0
                            for i = 1, scratchN do
                                local w = vrSectionRates[scratch[i]]
                                if w then wSum = wSum + w; wN = wN + 1 end
                            end
                            if wN > 0 then vrMissingWeight = wSum / wN end
                        end
                        vrWeightSum = 0.0
                        for i = 1, scratchN do
                            local w = (vrSectionRates and vrSectionRates[scratch[i]]) or vrMissingWeight
                            vrWeightSum = vrWeightSum + w
                        end
                        -- vrWeightSum == 0 only if all weights are 0 (degenerate); guard.
                        if vrWeightSum <= 0 then vrWeightSum = scratchN end

                        for i = 1, scratchN do
                            local section = scratch[i]
                            local sx, sz = rootX, rootZ
                            if not section.isCenter and section.maxWidthNode ~= nil then
                                local wx, _, wz = getWorldTranslation(section.maxWidthNode)
                                if wx then
                                    -- Midpoint: accurate field lookup, better lateral density paint
                                    sx = (rootX + wx) * 0.5
                                    sz = (rootZ + wz) * 0.5
                                end
                            end
                            local sectionFieldId = hookMgrRef:getFieldIdAtWorldPosition(sx, sz)
                            -- Midpoint can fall outside field boundary when spraying edges.
                            -- Fall back: try the boom tip position directly, then sprayer center.
                            if (not sectionFieldId or sectionFieldId <= 0) and
                               not section.isCenter and section.maxWidthNode ~= nil then
                                local wx2, _, wz2 = getWorldTranslation(section.maxWidthNode)
                                if wx2 then
                                    sectionFieldId = hookMgrRef:getFieldIdAtWorldPosition(wx2, wz2)
                                end
                            end
                            if not sectionFieldId or sectionFieldId <= 0 then
                                sectionFieldId = fieldId  -- final fallback: credit the main field
                            end
                            local vrWeight = (vrSectionRates and vrSectionRates[section]) or vrMissingWeight
                            -- Proportional share: preserves total = effectiveLiters
                            local sectionLiters = effectiveLiters * (vrWeight / vrWeightSum)
                            applySingle(sectionFieldId, sectionLiters, sx, sz)
                        end
                    else
                        applySingle(fieldId, effectiveLiters, rootX, rootZ)
                    end
                else
                    -- No VWW: single-field path (rootNode already resolved above)
                    if soilSys then
                        soilSys._lastSprayX = rootX
                        soilSys._lastSprayZ = rootZ
                    end
                    -- [SF-73] name the target field for applyFertilizer's N/P/K hand-off
                    if sf73Cycle ~= nil and soilSys then soilSys._sf73TargetField = fieldId end
                    applySingle(fieldId, effectiveLiters, rootX, rootZ)
                    if soilSys then soilSys._sf73TargetField = nil end
                end

                -- ── Multi-tank application (secondary fill units) ─────────────────
                -- Multi-fill-unit sprayers (e.g. 3-tank rigs carrying N + P + K) have
                -- several spec.sprayTypes, each mapped to its own fillUnitIndex. Vanilla
                -- drains only the active tank; to give farmers full credit for every tank
                -- mounted, we enumerate all fill units, find every additional tank that
                -- holds a fertilizer or crop-protection product, and run the apply pipeline
                -- once per tank. Each secondary tank is drained by the same liters so the
                -- mod does not hand out free fertilizer.
                do
                    -- #1030: the player's Multi-tank application setting. This used to read
                    -- hookMgrRef._settings, which nothing assigns, so it was always nil and
                    -- the secondary tanks drained even with the setting off. The entry
                    -- guard above has already read g_SoilFertilityManager.settings. A save
                    -- with no key reads nil, and nil ~= false keeps the schema default (on).
                    local multiTankEnabled = g_SoilFertilityManager.settings.multiTankApplication
                    -- [SF-73] a target cycle's product is its one plan: no secondary replay
                    if multiTankEnabled ~= false and sf73Cycle == nil then
                        local spraySpec = self.spec_sprayer
                        local fuSpec    = self.spec_fillUnit
                        if spraySpec and fuSpec and fuSpec.fillUnits then
                            -- RSF-F196 U5b: exclude the DRIVING unit by identity, using fields
                            -- the engine actually writes. This used to read
                            -- workAreaParameters.sprayFillUnitIndex, a field nothing assigns
                            -- (native writes sprayVehicleFillUnitIndex, Sprayer.lua:859-931 in
                            -- our tree), so the exclusion was always nil, every local unit
                            -- passed it, and a single-tank custom pass was enumerated again as
                            -- its own secondary: drained and credited TWICE. Split on where the
                            -- product comes from (Sprayer.lua:863-865, :874-881, :895-896):
                            --   sprayVehicle == self : the machine draws from its own tank. The
                            --     driving unit is the one native named AND the one the resolver
                            --     reads (getSprayerFillUnitIndex, :581); both local, both excluded.
                            --   another vehicle or nil: its index numbers a unit over THERE and can
                            --     collide with an unrelated local secondary, so nothing local is
                            --     excluded by index, and the stale local getSprayerFillUnitIndex
                            --     reading is not used either (SoilUtils.lua:76-78 prefers the
                            --     work-area fill type on that path for the same reason).
                            -- Identity only: one physical unit is counted once. Two distinct
                            -- tanks holding the same product remain the open question the brief
                            -- names, and the name dedup below is unchanged.
                            -- Native external fill sets sprayVehicle to nil. The primary path
                            -- already credits that bought pass product, so a same-product local
                            -- secondary is not replayed. Other products remain independent
                            -- secondaries. The native no-fill processing path returns before it
                            -- marks a work area active, and this hook also requires positive fill.
                            local wapU5b   = spraySpec.workAreaParameters
                            local excluded = {}
                            local boughtProduct = wapU5b ~= nil and wapU5b.sprayVehicle == nil
                            if wapU5b and wapU5b.sprayVehicle == self then
                                if wapU5b.sprayVehicleFillUnitIndex ~= nil then
                                    excluded[wapU5b.sprayVehicleFillUnitIndex] = true
                                end
                                local okOwn, ownFui = pcall(function() return self:getSprayerFillUnitIndex() end)
                                if okOwn and type(ownFui) == "number" and fuSpec.fillUnits[ownFui] ~= nil then
                                    excluded[ownFui] = true
                                end
                            end
                            local profileSet = {}
                            for _, fu in ipairs(fuSpec.fillUnits) do
                                if fu.fillLevel > 0 and fu.fillType and fu.fillType > 0 then
                                    local ft = g_fillTypeManager:getFillTypeByIndex(fu.fillType)
                                    if ft and ft.name then
                                        profileSet[ft.name] = fu
                                    end
                                end
                            end

                            -- MAINTENANCE row 169: one pass covers its ground once, however many
                            -- tanks spray it, and the active tank's product is the pass's identity.
                            -- While the secondaries replay, their coverage tracks (the fertilizer
                            -- one below and the direct routes' name-only ones) must change nothing:
                            -- a secondary's different name tripped the #442 product reset every
                            -- tick and wiped the session, and its area was not new ground. Their
                            -- drain, credit, reductions, grants and cell marks all still run.
                            -- The hold names the active tank's product (truthy for the checks
                            -- above; SF-A3 pest growth reads the name: a session under it is
                            -- this pass).
                            if soilSys then soilSys._multiTankCoverageHold = (fillType and fillType.name) or true end
                            for fuIdx, fu in ipairs(fuSpec.fillUnits) do
                                -- RSF-F196 R3d: a secondary unit holding a refused product
                                -- costs only that unit. No drain, no credit, no coverage for
                                -- it; every other unit, the driving one included, is unaffected.
                                if not excluded[fuIdx] and fu.fillLevel > 0 and fu.fillType and fu.fillType > 0
                                        and not (boughtProduct and fu.fillType == fillTypeIndex)
                                        and not hookMgrRef:isRefusedProduct(fu.fillType) then
                                    local ft = g_fillTypeManager:getFillTypeByIndex(fu.fillType)
                                    local ftName = ft and ft.name or nil
                                    if ftName then
                                        local entry = profileSet[ftName]
                                        if entry and entry == fu then
                                            local herbE = SoilConstants.WEED_PRESSURE and SoilConstants.WEED_PRESSURE.HERBICIDE_TYPES and SoilConstants.WEED_PRESSURE.HERBICIDE_TYPES[ftName]
                                            local pestE = SoilConstants.PEST_PRESSURE and SoilConstants.PEST_PRESSURE.INSECTICIDE_TYPES and SoilConstants.PEST_PRESSURE.INSECTICIDE_TYPES[ftName]
                                            local disE  = SoilConstants.DISEASE_PRESSURE and SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES and SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES[ftName]
                                            local isFert2 = SoilConstants.FERTILIZER_PROFILES[ftName] ~= nil
                                            local herbOnly2 = herbE and not isFert2
                                            local pestOnly2 = pestE and not isFert2
                                            local disOnly2  = disE  and not isFert2

                                            if isFert2 or herbOnly2 or pestOnly2 or disOnly2 then
                                                local drainLiters = math.min(fu.fillLevel, liters)
                                                if drainLiters > 0 then
                                                    fu.fillLevel = fu.fillLevel - drainLiters
                                                    if fuSpec.fillUnitsDirtyFlag then
                                                        pcall(function() self:raiseDirtyFlags(fuSpec.fillUnitsDirtyFlag) end)
                                                    end
                                                end

                                                local secFillTypeIndex = fu.fillType
                                                -- RSF-F905: same pre-application boom capture as the
                                                -- primary path, for an amendment in a secondary tank.
                                                local burnBoomPts2 = nil
                                                if soilSys and isFert2 and soilSys.computeCoveredBurnShare then
                                                    local prof2 = SoilConstants.FERTILIZER_PROFILES[ftName]
                                                    if prof2 and ((prof2.pH and prof2.pH > 0) or prof2.OM) then
                                                        burnBoomPts2 = hookMgrRef:getBoomCellPositions(self, rootX, rootZ)
                                                    end
                                                end
                                                -- RSF-F196 V7, the secondary's copy of the result gate.
                                                local fertResult2 = true
                                                local function applyMulti(fId2, sLiters2, spx2, spz2)
                                                    if not fId2 or fId2 <= 0 then return end
                                                    if soilSys then
                                                        soilSys._lastSprayX = spx2 or rootX
                                                        soilSys._lastSprayZ = spz2 or rootZ
                                                    end
                                                    SoilLogger.debug("SprayerHook multi-tank: Field %d, %s, %.4fL",
                                                        fId2, ftName, sLiters2)
                                                    if isFert2 then
                                                        if soilSys:onFertilizerApplied(fId2, secFillTypeIndex, sLiters2, burnBoomPts2) ~= true then
                                                            fertResult2 = false
                                                        end
                                                    end
                                                    if herbOnly2 and soilSys.onHerbicideAppliedDirect then
                                                        soilSys:onHerbicideAppliedDirect(fId2, herbE, sLiters2 * herbAreaFraction, ftName)
                                                    end
                                                    if pestOnly2 and soilSys.onInsecticideAppliedDirect then
                                                        soilSys:onInsecticideAppliedDirect(fId2, pestE, sLiters2, ftName)
                                                    end
                                                    if disOnly2 and soilSys.onFungicideAppliedDirect then
                                                        soilSys:onFungicideAppliedDirect(fId2, disE, sLiters2, ftName)
                                                    end
                                                    if (not isFert2 or fertResult2)
                                                            and rateMultiplier > SoilConstants.SPRAYER_RATE.BURN_RISK_THRESHOLD then
                                                        soilSys:applyBurnEffect(fId2, rateMultiplier, ftName)  -- + product name
                                                    end
                                                    -- CD-14 heat scorch beside the burn branch (see applySingle);
                                                    -- RSF-F196 V7 gates it for a fertilizer product only.
                                                    if not isFert2 or fertResult2 then
                                                        soilSys:applyScorchEffect(fId2, ftName)
                                                    end
                                                end

                                                if vww and vww.sections and #vww.sections > 0 and scratchN > 0 then
                                                    for i = 1, scratchN do
                                                        local s2 = scratch[i]
                                                        local sx2, sz2 = rootX, rootZ
                                                        if not s2.isCenter and s2.maxWidthNode ~= nil then
                                                            local wx2, _, wz2 = getWorldTranslation(s2.maxWidthNode)
                                                            if wx2 then
                                                                sx2 = (rootX + wx2) * 0.5
                                                                sz2 = (rootZ + wz2) * 0.5
                                                            end
                                                        end
                                                        local sFieldId = hookMgrRef:getFieldIdAtWorldPosition(sx2, sz2)
                                                        if (not sFieldId or sFieldId <= 0) and
                                                           not s2.isCenter and s2.maxWidthNode ~= nil then
                                                            local wx3, _, wz3 = getWorldTranslation(s2.maxWidthNode)
                                                            if wx3 then
                                                                sFieldId = hookMgrRef:getFieldIdAtWorldPosition(wx3, wz3)
                                                            end
                                                        end
                                                        if not sFieldId or sFieldId <= 0 then sFieldId = fieldId end
                                                        -- even shares: the stored rates are the main
                                                        -- product's, not this tank's
                                                        applyMulti(sFieldId, effectiveLiters / scratchN, sx2, sz2)
                                                    end
                                                else
                                                    applyMulti(fieldId, effectiveLiters, rootX, rootZ)
                                                end

                                                if soilSys and fieldId and fieldId > 0 and (not isFert2 or fertResult2) then
                                                    local boomPts = burnBoomPts2 or burnBoomPts or hookMgrRef:getBoomCellPositions(self, rootX, rootZ)  -- RSF-F905: reuse this tick's capture
                                                    -- RSF-836: the true boom line (tip to tip, in the vehicle's frame),
                                                    -- NOT the ends of the cell sweep array.
                                                    local boomLine = hookMgrRef:getBoomLineEndpoints(self, rootX, rootZ)
                                                    if boomPts then
                                                        if sectioned then
                                                            soilSys:markBoomCells(fieldId, hookMgrRef:cellsToStamp(self, boomPts), false, self)
                                                        else
                                                            soilSys:markBoomCells(fieldId, hookMgrRef:cellsToStamp(self, boomPts), true, self)
                                                        end
                                                        hookMgrRef:markOverlapRecord(soilSys, fieldId, self, sectioned == true)  -- MAINTENANCE row 234; #1098 coverage when sectioned
                                                        -- REFINED: paint the real boom strip on the value maps
                                                        if soilSys.paintBoomStrip then
                                                            soilSys:paintBoomStrip(fieldId, boomPts, ftName, boomLine)
                                                        end
                                                    end
                                                    if drainLiters > 0 and isFert2 then
                                                        soilSys:trackSprayerCoverage(fieldId, drainLiters, ftName, true, coverageLitersPerHa)
                                                    end
                                                end

                                                do
                                                    local wap2 = spec.workAreaParameters
                                                    if wap2 and wap2.sprayVehicle == nil then
                                                        if drainLiters > 0 then
                                                            fu.fillLevel = fu.fillLevel + drainLiters
                                                            if fuSpec.fillUnitsDirtyFlag then
                                                                pcall(function() self:raiseDirtyFlags(fuSpec.fillUnitsDirtyFlag) end)
                                                            end
                                                        end
                                                        SoilLogger.debug("BUY SKIP multi-tank refill: external fill path active veh=%d", self.id or 0)
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                            if soilSys then soilSys._multiTankCoverageHold = nil end
                        end
                    end
                end

                -- Sweep all cells under the full boom width for display (#362).
                -- Nutrients are already attributed to the field by applySingle/section loop;
                -- markBoomCells only stamps display entries for unvisited lateral cells.
                --
                -- Pass% / session-ha accounting depends on the implement type:
                --   • VWW sprayers/spreaders: markBoomCells owns the counter - its per-section
                --     cell dedup is accurate and matches the overlap-prevention grace logic.
                --   • Broadcast / dry spreaders (no VWW): markBoomCells routes every boom cell
                --     through a per-field polygon test that credits the FIRST field on the
                --     farmland, so on multi-field farmlands (and other geometry edge cases) the
                --     cells are rejected and the counter freezes - dry spreaders "paint but the
                --     pass% / ha never move" while liquid sprayers work (#650). #626 rerouted
                --     solids onto this path; the reliable liter-based estimate (#454) has no
                --     polygon dependency, so we use it for the counter and let markBoomCells
                --     stamp the visual overlay only.
                -- RSF-F196 V7: boom paint and litre coverage for a fertilizer product
                -- require result == true; a crop-protection-only pass is not gated.
                if soilSys and fieldId and fieldId > 0 and (not isFertilizer or fertResult) then
                    local hasVWW = sectioned   -- #1039: a lime pass on the Streumaster is not sectioned
                    local boomPts = burnBoomPts or hookMgrRef:getBoomCellPositions(self, rootX, rootZ)  -- RSF-F905: reuse this tick's capture
                    -- RSF-836: the true boom line, never the ends of the cell sweep.
                    local boomLine = hookMgrRef:getBoomLineEndpoints(self, rootX, rootZ)
                    -- REFINED: paint the real boom-width strip into the per-pixel
                    -- value maps (continuous PF-style work strips at ~2 m/px).
                    if boomPts and soilSys.paintBoomStrip then
                        soilSys:paintBoomStrip(fieldId, boomPts, fillType.name, boomLine)
                    end
                    if hasVWW and boomPts then
                        soilSys:markBoomCells(fieldId, hookMgrRef:cellsToStamp(self, boomPts), false, self)
                        hookMgrRef:markOverlapRecord(soilSys, fieldId, self, true)  -- MAINTENANCE row 234; #1098 coverage
                    else
                        -- Broadcast / dry spreader (or any vehicle with no spanning boom).
                        if boomPts then
                            soilSys:markBoomCells(fieldId, hookMgrRef:cellsToStamp(self, boomPts), true, self)  -- overlay only
                            hookMgrRef:markOverlapRecord(soilSys, fieldId, self, false)  -- MAINTENANCE row 234; litres own coverage here
                        end
                        -- Fertilizers advance the counter here via the liter estimate. Crop
                        -- protection products already did so in the trackSprayerCoverage call
                        -- above (updateFractions = not isFertilizer), so don't double-count.
                        if liters > 0 and isFertilizer then
                            -- F61: clear stale geometric owner flag so the liter-based fallback
                            -- is not blocked by a previous VWW session's guard (line 5123).
                            if soilSys.fieldData and soilSys.fieldData[fieldId] then
                                soilSys.fieldData[fieldId]._geometricCoverageOwner = nil
                            end
                            soilSys:trackSprayerCoverage(fieldId, liters, fillType.name, true, coverageLitersPerHa)
                        end
                    end
                end

                -- [SF-73] The target dose's consequences ran once above with its actual
                -- litres; its N/P/K now goes down through the frozen polygon writer. The
                -- backup refill below is a second money writer, never for a target cycle.
                if sf73Cycle ~= nil then
                    sf73TA:commit(self, sf73Cycle, fertResult == true)
                    return
                end

                -- BUY mode backup refill (issue #125).
                -- SpecializationUtil.registerFunction may cache function references before
                -- our FillUnit.addFillUnitFillLevel hook installs, so the class-level hook
                -- may be bypassed. Here we handle BUY mode reliably: the tank already depleted
                -- (original ran first), so we add the consumed liters back and charge the farm.
                --
                -- IMPORTANT (issue #205 opt-in path): when getIsSprayerExternallyFilled()
                -- returns true AND getExternalFill returns a valid type, vanilla's
                -- onStartWorkAreaProcessing sets sprayVehicle=nil AND
                -- onEndWorkAreaProcessing skips addFillUnitFillLevel entirely.
                -- The tank was NEVER drained, so adding liters here would inflate the level.
                -- Detect this by checking wap.sprayVehicle == nil after vanilla ran.
                do
                    local wap = spec.workAreaParameters
                    if wap and wap.sprayVehicle == nil then
                        -- External fill path active - tank untouched, getExternalFill already
                        -- charged the farm. Skip backup refill entirely.
                        SoilLogger.debug("BUY SKIP backup refill: external fill path active (sprayVehicle=nil) veh=%d", self.id or 0)
                        return  -- exit pcall closure, backup refill block below is skipped
                    end
                end

                local hookMgr = hookMgrRef
                local buyPrices = hookMgr and hookMgr.customFillTypePrices
                local pricePerLiter = buyPrices and buyPrices[fillTypeIndex]
                -- RSF-F196 V12/R1b: identity is catalogue membership, price is only the
                -- charge. A custom product whose price is late used to fall silently to
                -- native here. No refusal gate is needed (R3e): a refused driving product
                -- had its usage zeroed by R2 and never reaches this block.
                if pricePerLiter and hookMgr and hookMgr:isCustomProduct(fillTypeIndex) then
                    -- Courseplay-aware AI detection (mirrors isInBuyMode above).
                    -- getIsAIActive() returns false for CP-driven vehicles; we must also
                    -- check CP's own spec and legacy vehicle.cp flag.
                    local isAI = false
                    local okAI, resAI = pcall(function() return self:getIsAIActive() end)
                    if okAI and resAI then isAI = true end
                    -- #1098: same unsupported term, removed here too. The
                    -- `not isEntered` guard below blocked the one observed
                    -- case, but it is not what makes the AI test valid: an
                    -- unoccupied or parked implement leaves this term deciding
                    -- alone. A guard that happens to cover one case is not a
                    -- reason to keep a known-wrong inference.
                    if not isAI and self.spec_aiJobVehicle and self.spec_aiJobVehicle.job ~= nil then
                        isAI = true
                    end
                    -- Courseplay (modern)
                    if not isAI and self.spec_cpAIWorker and self.spec_cpAIWorker.isActive then
                        isAI = true
                    end
                    -- Courseplay (legacy)
                    if not isAI and self.cp and self.cp.isActive then
                        isAI = true
                    end
                    -- Check if a human player is currently driving this vehicle (or its root vehicle).
                    -- For towed implements (spreaders, trailing sprayers), self has no cab -
                    -- getIsEntered() returns false even when the player is in the pulling tractor.
                    -- We must check the rootVehicle too.
                    local isEntered = false
                    local function checkEntered(v)
                        if not v then return false end
                        local okE, resE = pcall(function() return v:getIsEntered() end)
                        if okE and resE then return true end
                        if v.spec_enterable and v.spec_enterable.controlledPlayer ~= nil then return true end
                        return false
                    end
                    isEntered = checkEntered(self)
                    if not isEntered then
                        isEntered = checkEntered(self.rootVehicle)
                    end
                    if isAI and not isEntered and g_currentMission and g_currentMission.missionInfo then
                        local mi = g_currentMission.missionInfo
                        local ftName = fillType.name
                        local buyActive = false
                        if ftName == "LIQUIDMANURE" or ftName == "DIGESTATE" then
                            buyActive = (mi.helperSlurrySource == 2)
                        elseif ftName == "MANURE" then
                            buyActive = (mi.helperManureSource == 2)
                        else
                            buyActive = (mi.helperBuyFertilizer == true)
                        end
                        if buyActive then
                            -- Only refill if this wasn't already handled by the FillUnit hook.
                            -- We check via a per-vehicle stamp set by the FillUnit hook.
                            local alreadyHandled = self._soilBuyHandledAt and (g_currentMission.time - self._soilBuyHandledAt) < 200
                            if not alreadyHandled then
                                local fillUnitIndex = 1
                                local okFui, fuiVal = pcall(function() return self:getSprayerFillUnitIndex() end)
                                if okFui and fuiVal then fillUnitIndex = fuiVal end

                                -- Directly restore the fill level in the spec table.
                                -- self:addFillUnitFillLevel() goes through the game's network-sync
                                -- and farm-permission pipeline, which silently rejects writes on
                                -- AI-controlled vehicles (no active player session).
                                -- Writing the spec field directly is safe here - we are server-side
                                -- inside an appendedFunction that runs after the drain already happened.
                                local spec = self.spec_fillUnit
                                local fu = spec and spec.fillUnits and spec.fillUnits[fillUnitIndex]
                                if fu then
                                    -- Use the game API for capacity (spec field name varies by vehicle XML).
                                    local cap = fu.fillLevel + liters  -- safe fallback: just undo the drain
                                    local okCap, capVal = pcall(function() return self:getFillUnitCapacity(fillUnitIndex) end)
                                    if okCap and capVal and capVal > 0 then cap = capVal end
                                    fu.fillLevel = math.min(cap, fu.fillLevel + liters)
                                    -- Raise dirty flag so HUD and network layer pick up the new value.
                                    if spec.fillUnitsDirtyFlag then
                                        pcall(function() self:raiseDirtyFlags(spec.fillUnitsDirtyFlag) end)
                                    end
                                end

                                -- Resolve farmId - try every path in order of reliability for AI vehicles.
                                -- getActiveFarm() is on Sprayer spec; ownerFarmId is a plain table field
                                -- always present on every vehicle; getOwnerFarmId() returns 0 when no
                                -- player session is active (i.e. always 0 for AI-only vehicles).
                                local farmId = nil
                                pcall(function() farmId = self:getActiveFarm() end)
                                if not farmId or farmId <= 0 then
                                    farmId = self.ownerFarmId
                                end
                                if not farmId or farmId <= 0 then
                                    farmId = self.spec_enterable and self.spec_enterable.activeFarmId
                                end
                                if not farmId or farmId <= 0 then
                                    pcall(function() farmId = self:getOwnerFarmId() end)
                                end
                                local cost = liters * pricePerLiter
                                if farmId and farmId > 0 then
                                    pcall(function()
                                        -- Match Hook 9 (getExternalFill) signature - no extra bool args.
                                        g_currentMission:addMoney(-cost, farmId, MoneyType.PURCHASE_FERTILIZER)
                                    end)
                                end
                                SoilLogger.debug("BUY REFILL (sprayer hook): veh=%d, type=%s, liters=%.2f, cost=%.2f",
                                    self.id or 0, ftName, liters, cost)
                            end
                        end
                    end
                end
            end)

            local ssClear = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
            if ssClear then
                ssClear._sf73TargetField = nil
                ssClear._passRateMult = nil   -- #1063 W3: a rate never outlives its tick
                ssClear._passRateTarget = nil -- nor W2's AUTO target marker
            end
            if not success and sf73Cycle ~= nil and not sf73Cycle.commitStarted then
                -- product was spent and the consequence path threw: record the failure
                -- (target stops, anchor cleared) rather than let the next cycle re-dose
                pcall(sf73TA.commit, sf73TA, self, sf73Cycle, false)
            end

            if not success then
                SoilLogger.error("Sprayer area hook failed: %s", tostring(errorMsg))
            end

            -- #1154: hand the litres this tick credited to the drain that runs after every other
            -- hook (installDrainTokenHook's append). A target dose (SF-73) is physical already, and
            -- a credit that failed credited nothing.
            if success and sf73Cycle == nil and sfCreditedLiters > 0 then
                self._sfCreditedLitersThisTick = sfCreditedLiters
            end
        end
    )
    self:register(Sprayer, "onEndWorkAreaProcessing", original, "Sprayer.onEndWorkAreaProcessing")
    SoilLogger.info("[OK] Sprayer/Spreader hook installed (Sprayer.onEndWorkAreaProcessing)")
    return true
end

-- =========================================================
-- HOOK 2b: Organic AT-RISK advisory warning (OM-219)
-- =========================================================
--- A pre-breach HUD warning: equipment loaded with a non-approved input that is
--- actively working a field whose organic state is TRANSITION or CERTIFIED gets a
--- throttled warning the moment the field resolves under it. Advisory only - this
--- NEVER blocks, cancels or alters the application; onInputApplied (HOOK 2 above) stays
--- the real consequence if the warning is ignored. No new persisted state.
---
--- A SEPARATE Utils.appendedFunction on the same Sprayer.onEndWorkAreaProcessing entry
--- point, rather than new logic threaded into HOOK 2's body: HOOK 2 gates on
--- self.isServer because crediting nutrients is server-authoritative, but this warning
--- must show on whichever client is actually driving the equipment. No new server round
--- trip is needed - the field's organic state is already synced to every peer and the
--- loaded fill type is already known locally to its own client. Reuses the SAME cached
--- field lookup (HookManager:getFieldIdAtWorldPosition) and the SAME fill-type
--- resolution (SoilUtils.resolveSprayerFillTypeIndex) HOOK 2 uses, so this is not a
--- parallel geofence.
---@return boolean success True if hook installed successfully
function HookManager:installOrganicAtRiskWarningHook()
    if not Sprayer or type(Sprayer.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("Could not install organic AT-RISK warning hook - Sprayer.onEndWorkAreaProcessing not available")
        return false
    end

    local hookMgrRef = self

    local original = Sprayer.onEndWorkAreaProcessing
    Sprayer.onEndWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(self, dt, hasProcessed)
            if not g_SoilFertilityManager or not g_SoilFertilityManager.organic
                or not g_SoilFertilityManager.soilSystem
                or not g_SoilFertilityManager.settings or not g_SoilFertilityManager.settings.enabled then
                return
            end

            local spec = self.spec_sprayer
            if not spec or not spec.workAreaParameters then return end
            local wap = spec.workAreaParameters

            -- Must be genuinely working this frame, not just parked on a field with the
            -- implement off - mirrors the turnedOn/isActive signal HOOK 2 trusts.
            local wapActive = wap.isActive == true
            if not wapActive and self.getIsTurnedOn ~= nil and not self:getIsTurnedOn() then return end

            local fillTypeIndex = SoilUtils.resolveSprayerFillTypeIndex(self, wap.sprayFillType)
            if not fillTypeIndex or fillTypeIndex <= 0 then
                self._sfAtRiskArmKey = nil  -- nothing loaded: re-arm for the next load
                return
            end

            local x, _, z = getWorldTranslation(self.rootNode)
            if not x then return end
            local fieldId = hookMgrRef:getFieldIdAtWorldPosition(x, z, true)
            if not fieldId or fieldId <= 0 then
                self._sfAtRiskArmKey = nil  -- off-field: re-arm for the next entry
                return
            end

            -- Edge-triggered: fire once per (field, loaded product) combination, never
            -- every tick while stationary. Re-arms on field exit (above) or when the
            -- loaded fill type changes (the key below carries fillTypeIndex too).
            local armKey = fieldId .. ":" .. fillTypeIndex
            if armKey == self._sfAtRiskArmKey then return end
            self._sfAtRiskArmKey = armKey

            local fillType = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
            if not fillType then return end

            if g_SoilFertilityManager.organic:isFieldAtRisk(fieldId, fillType.name) then
                g_SoilFertilityManager.soilSystem:showNotification(
                    g_i18n:getText("sf_notify_organic_at_risk_title"),
                    string.format(g_i18n:getText("sf_notify_organic_at_risk_body"), fieldId, fillType.name))
            end
        end
    )
    self:register(Sprayer, "onEndWorkAreaProcessing", original, "Sprayer.onEndWorkAreaProcessing (organic AT-RISK warning)")
    SoilLogger.info("[OK] Organic AT-RISK warning hook installed (Sprayer.onEndWorkAreaProcessing)")
    return true
end

-- =========================================================
-- HOOK 3: Field ownership changes (MessageType.FARMLAND_OWNER_CHANGED)
-- =========================================================
-- g_farmlandManager.fieldOwnershipChanged does not exist in FS25.
-- The correct pattern is g_messageCenter:subscribe(MessageType.FARMLAND_OWNER_CHANGED, cb, target).
-- Callback receives: target, farmlandId, farmId, loadFromSavegame. With a target the
-- engine calls callback(target, ...) (MessageCenter.lua:100-101); the publish is
-- (farmlandId, farmId, loadFromSavegame) (FarmlandManager.lua:320).
-- loadFromSavegame=true fires for every field on game load; we skip those to avoid
-- resetting existing soil data on a fresh load.
---@return boolean success True if hook installed successfully
function HookManager:installOwnershipHook()
    if not g_messageCenter or not MessageType or not MessageType.FARMLAND_OWNER_CHANGED then
        SoilLogger.warning("Could not install ownership hook - g_messageCenter or MessageType.FARMLAND_OWNER_CHANGED not available")
        return false
    end

    -- #1031: the leading target parameter. Without it every argument arrived one slot
    -- early, loadFromSavegame received the farm id (1 on a buy, 0 on a sell, both
    -- truthy in Lua), and every live ownership change returned here unhandled.
    local function onOwnerChanged(_target, farmlandId, farmId, loadFromSavegame)
        if loadFromSavegame then return end  -- skip initial population on load
        if not g_SoilFertilityManager or
           not g_SoilFertilityManager.soilSystem or
           not g_SoilFertilityManager.settings.enabled then
            return
        end

        local success, errorMsg = pcall(function()
            -- farmlandId is used as the fieldId key (same value; FS25 uses farmland IDs throughout)
            g_SoilFertilityManager.soilSystem:onFieldOwnershipChanged(farmlandId, farmlandId, farmId)
        end)

        if not success then
            SoilLogger.error("Ownership hook failed: %s", tostring(errorMsg))
        end
    end

    g_messageCenter:subscribe(MessageType.FARMLAND_OWNER_CHANGED, onOwnerChanged, self)

    -- Register cleanup so uninstallAll() unsubscribes correctly
    self:registerCleanup("MessageType.FARMLAND_OWNER_CHANGED", function()
        g_messageCenter:unsubscribeAll(self)
    end)

    SoilLogger.info("[OK] Field ownership hook installed (MessageType.FARMLAND_OWNER_CHANGED)")
    return true
end

-- =========================================================
-- HOOK: Native FIELD INFO injection
-- =========================================================
-- Appends our soil rows directly into the base game's own FIELD INFO box instead of
-- spawning a separate panel.
--
-- PlayerHUDUpdater.fieldAddFarmland(hudUpdater, data, box) is the base-game function that
-- populates the FIELD INFO box (owner, size, soil type…) whenever the player/vehicle is on
-- farmland. `box` is the live InfoDisplayKeyValueBox the base game is already drawing this
-- frame. Utils.appendedFunction runs our callback AFTER the base game's own logic, with the
-- same arguments, so we can call box:addLine(...) again to tack our rows onto the SAME box.
-- We never call box:clear()/box:setTitle() - that would wipe the base game's own rows.
---@return boolean success True if hook installed successfully
function HookManager:installNativeFieldInfoHook()
    if PlayerHUDUpdater == nil or PlayerHUDUpdater.fieldAddFarmland == nil then
        SoilLogger.warning("Could not install native field info hook - PlayerHUDUpdater.fieldAddFarmland not available")
        return false
    end

    local hookManagerSelf = self -- captured upvalue for getFieldIdAtWorldPosition's cache

    --- Resolves a vehicle's world (x, z). Tries rootNode first, then falls back to
    --- components[1].node - some vehicle types (notably certain implements/trailers) don't
    --- expose rootNode directly. This gap (no components[1] fallback) in an earlier version
    --- of this hook was the most likely cause of silent fieldId-resolution failures.
    local function getVehiclePositionXZ(vehicle)
        if vehicle == nil then
            return nil, nil
        end

        local node = vehicle.rootNode
        if node == nil and vehicle.components ~= nil and vehicle.components[1] ~= nil then
            node = vehicle.components[1].node
        end
        if node == nil then
            return nil, nil
        end

        local ok, x, _, z = pcall(getWorldTranslation, node)
        if ok then return x, z end
        return nil, nil
    end

    --- Resolves the world (x, z) the player is currently associated with - the vehicle the
    --- local player is in first (covers driving/standing-in), then the on-foot player root node.
    --- Mirrors the proven SoilWorkYieldBonus:getPlayerPositionXZ() priority order. The vehicle
    --- is asked of the player (SoilUtils.getLocalPlayerVehicle): g_currentMission.controlledVehicle
    --- is never assigned in FS25, so the old read always fell through to the root node, which
    --- is not where the vehicle is while driving.
    local function getPlayerOrVehiclePositionXZ()
        local vehicle = SoilUtils.getLocalPlayerVehicle()
        if vehicle ~= nil then
            local x, z = getVehiclePositionXZ(vehicle)
            if x ~= nil then return x, z end
        end

        if g_localPlayer ~= nil and g_localPlayer.rootNode ~= nil then
            local ok, x, _, z = pcall(getWorldTranslation, g_localPlayer.rootNode)
            if ok then return x, z end
        end

        return nil, nil
    end

    --- Pulls a numeric fieldId out of an arbitrary "field-like" value: a raw id, an object
    --- with getId()/.fieldId/.id, or (last resort) any nested table carrying .fieldId/.id.
    --- Ported from the proven SoilWorkYieldBonus:getFieldIdFromFieldValue().
    local function getFieldIdFromFieldValue(field)
        if field == nil then return nil end
        if type(field) == "number" then return field end
        if type(field) ~= "table" then return nil end

        if field.getId ~= nil then
            local ok, fieldId = pcall(field.getId, field)
            if ok and fieldId ~= nil then return fieldId end
        end
        if field.fieldId ~= nil then return field.fieldId end
        if field.id ~= nil then return field.id end

        for _, value in pairs(field) do
            if type(value) == "table" then
                local fieldId = value.fieldId or value.id
                if fieldId ~= nil then return fieldId end
            end
        end

        return nil
    end

    --- Ported from SoilWorkYieldBonus:getFarmlandIdFromValue().
    local function getFarmlandIdFromValue(farmland)
        if farmland == nil then return nil end
        if type(farmland) == "number" then return farmland end
        if type(farmland) ~= "table" then return nil end
        return farmland.id or farmland.farmlandId
    end

    --- Resolves a fieldId from a farmlandId (or farmland object), trying the field manager's
    --- farmland→field mapping first, then the farmland's own .field, falling back to treating
    --- the farmlandId as the fieldId directly (true on most FS25 maps).
    --- Ported from SoilWorkYieldBonus:getFieldIdByFarmlandId().
    local function getFieldIdByFarmlandId(farmlandId)
        if farmlandId == nil then return nil end

        local farmland = nil
        if type(farmlandId) == "table" then
            farmland = farmlandId
            farmlandId = getFarmlandIdFromValue(farmland)
        end
        if farmlandId == nil then return nil end

        local field = nil
        if g_fieldManager ~= nil and g_fieldManager.farmlandIdFieldMapping ~= nil then
            field = g_fieldManager.farmlandIdFieldMapping[farmlandId]
        end

        local fieldId = getFieldIdFromFieldValue(field)
        if fieldId ~= nil then return fieldId end

        if g_farmlandManager ~= nil and g_farmlandManager.getFarmlandById ~= nil then
            farmland = farmland or g_farmlandManager:getFarmlandById(farmlandId)
            if farmland ~= nil then
                fieldId = getFieldIdFromFieldValue(farmland.field)
                if fieldId ~= nil then return fieldId end
            end
        end

        return farmlandId
    end

    --- Pulls a fieldId directly out of the `data` argument fieldAddFarmland is called with -
    --- i.e. the exact subject the FIELD INFO box is about to display, regardless of what world
    --- position we could or couldn't resolve. This is the fallback that matters most: position
    --- lookups can miss (elevated cabs, odd vehicle node hierarchies, MapDataGrid cache misses),
    --- but `data` already IS the field being shown. Ported from
    --- SoilWorkYieldBonus:getFieldIdFromFieldInfoData().
    local function getFieldIdFromFieldInfoData(data)
        if data == nil then return nil end
        if data.fieldId ~= nil then return data.fieldId end

        local fieldId = getFieldIdFromFieldValue(data.field)
        if fieldId ~= nil then return fieldId end

        fieldId = getFieldIdFromFieldValue(data.fieldData)
        if fieldId ~= nil then return fieldId end

        if data.farmland ~= nil then
            fieldId = getFieldIdFromFieldValue(data.farmland.field)
            if fieldId ~= nil then return fieldId end

            fieldId = getFieldIdByFarmlandId(data.farmland)
            if fieldId ~= nil then return fieldId end

            if data.farmland.id ~= nil then
                fieldId = getFieldIdByFarmlandId(data.farmland.id)
                if fieldId ~= nil then return fieldId end
            end
        end

        if data.farmlandId ~= nil then
            fieldId = getFieldIdByFarmlandId(data.farmlandId)
            if fieldId ~= nil then return fieldId end
        end

        return nil
    end

    --- PlayerHUDUpdater.fieldAddFarmland's exact parameter order isn't guaranteed to match
    --- across FS25 builds/patches (and the (hudUpdater, data, box) order quoted in third-party
    --- examples may simply be wrong for this version). Rather than assume a position, scan the
    --- call args for whichever one actually quacks like an InfoDisplayKeyValueBox.
    local function findBoxArg(...)
        for i = 1, select("#", ...) do
            local arg = select(i, ...)
            if type(arg) == "table" and type(arg.addLine) == "function" then
                return arg
            end
        end
        return nil
    end

    --- Maps which native hook call each buildFieldInfoLines() row group is appended after --
    --- "early" rows land right after the native Farmland/Owned by rows (fieldAddFarmland),
    --- "late" rows land right after the native Crop type/Growth/Yield bonus rows
    --- (fieldAddField, PlayerHUDUpdater.lua:272-307). FS25 has no fieldAddFruit, the FS22
    --- name this slot used to carry, so the late rows never showed. Must be declared before
    --- onFieldAddFarmland below, since it's captured as an upvalue there.
    local GROUP_FOR_SOURCE = {
        fieldAddFarmland = "early",
        fieldAddField    = "late",
    }

    local function onFieldAddFarmland(sourceFnName, hudUpdater, data, box, ...)
        if hookManagerSelf._nativeFieldInfoFired == nil then
            hookManagerSelf._nativeFieldInfoFired = {}
        end
        if hookManagerSelf._nativeFieldInfoFired[sourceFnName] ~= true then
            hookManagerSelf._nativeFieldInfoFired[sourceFnName] = true
            SoilLogger.info("Native field info hook: PlayerHUDUpdater.%s fired for the first time (argc=%d)",
                sourceFnName, select("#", hudUpdater, data, box, ...))
        end

        -- Prefer the documented (hudUpdater, data, box) order - that's what the proven
        -- SoilWorkYieldBonus mod relies on. Only fall back to scanning if it doesn't hold,
        -- as a safety net against a base-game signature change.
        if not (type(box) == "table" and type(box.addLine) == "function") then
            box = findBoxArg(hudUpdater, data, box, ...)
        end

        if box == nil then
            if hookManagerSelf._nativeFieldInfoDiagCount == nil then
                hookManagerSelf._nativeFieldInfoDiagCount = 0
            end
            if hookManagerSelf._nativeFieldInfoDiagCount < 5 then
                hookManagerSelf._nativeFieldInfoDiagCount = hookManagerSelf._nativeFieldInfoDiagCount + 1
                local argTypes = {}
                for i, arg in ipairs({hudUpdater, data, box, ...}) do
                    table.insert(argTypes, string.format("arg%d=%s", i, type(arg)))
                end
                SoilLogger.warning("Native field info hook: fieldAddFarmland fired but no addLine-capable arg found (%s) - base game signature may not match; injection skipped",
                    table.concat(argTypes, ", "))
            end
            return
        end

        if g_SoilFertilityManager == nil
            or g_SoilFertilityManager.soilSystem == nil
            or g_SoilFertilityManager.settings == nil
            or g_SoilFertilityManager.settings.enabled == false
            or g_SoilFertilityManager.settings.showFieldInfoBox == false then
            return
        end

        -- fieldId resolution: position first (matches what's actually under the player/
        -- vehicle), then fall back to pulling it straight out of `data` - the exact subject
        -- the box is already displaying. Order ported from the proven SoilWorkYieldBonus mod.
        local fieldId = nil
        local x, z = getPlayerOrVehiclePositionXZ()
        if x ~= nil then
            fieldId = hookManagerSelf:getFieldIdAtWorldPosition(x, z)
        end
        if fieldId == nil then
            fieldId = getFieldIdFromFieldInfoData(data)
        end

        if fieldId == nil then
            if hookManagerSelf._nativeFieldInfoFieldIdDiagCount == nil then
                hookManagerSelf._nativeFieldInfoFieldIdDiagCount = 0
            end
            if hookManagerSelf._nativeFieldInfoFieldIdDiagCount < 5 then
                hookManagerSelf._nativeFieldInfoFieldIdDiagCount = hookManagerSelf._nativeFieldInfoFieldIdDiagCount + 1
                SoilLogger.warning("Native field info hook: box found but fieldId could not be resolved (position=%s, data=%s)",
                    tostring(x ~= nil), tostring(data ~= nil))
            end
            return
        end

        local info = g_SoilFertilityManager.soilSystem:getFieldInfo(fieldId)
        if info == nil then
            return
        end

        -- Reuse the same line-building logic the (legacy) standalone Soil Nutrients panel
        -- used, so the two never drift out of sync. soilHUD is only created client-side
        -- (see SoilFertilityManager init), which matches where this hook actually fires.
        if g_SoilFertilityManager.soilHUD == nil or g_SoilFertilityManager.soilHUD.buildFieldInfoLines == nil then
            return
        end

        local lines = g_SoilFertilityManager.soilHUD:buildFieldInfoLines(info)
        -- Skip our own "Yield" row here when the native-row override (see installFieldInfoFn)
        -- replaced the vanilla "Yield bonus" row's value with our number in this same
        -- fieldAddField call: one yield row, not two. The engine adds that row only for a
        -- growing crop (PlayerHUDUpdater.lua:298-302), so on a cut or empty field our own row
        -- shows instead. It is a "late" row, appended after the override has run in the same
        -- call, which is what keeps this gate current.
        local yieldRowLabel = SoilL10n.tr("sf_fieldinfo_yield", "Yield")
        -- Only add the subset of rows that belong at this insertion point -- the native box
        -- draws its rows in the order addLine is called (InfoDisplayKeyValueBox.lua:130-144),
        -- so a row's on-screen position is fixed by the native call it is appended after.
        -- "early" rows go right after Farmland/Owned by (the fieldAddFarmland pass); "late"
        -- rows go right after Crop type/Growth/Yield bonus (the fieldAddField pass), before the
        -- weed and field-action rows. See GROUP_FOR_SOURCE above.
        local expectedGroup = GROUP_FOR_SOURCE[sourceFnName]
        for _, line in ipairs(lines) do
            if (expectedGroup == nil or line.group == expectedGroup)
                and (line.label ~= yieldRowLabel or hookManagerSelf._nativeYieldRowOverridden ~= true) then
                box:addLine(line.label, line.value)
            end
        end
    end

    --- The two native rows the hook acts on, matched by the engine's own text for their l10n
    --- keys, the exact label the engine draws (PlayerHUDUpdater.lua:301 and :305). A mod's
    --- g_i18n reads through to the base game's texts (mods.lua:506, I18N.lua:149-158), so
    --- this matches in every language with no list of fragments, and never matches another
    --- row, so the yield replacement happens only in fieldAddField, the one function that adds
    --- that row. The vanilla "Yield bonus" row shows our number; the vanilla "Fertilized" row
    --- is dropped from the FIELD INFO box entirely, per user preference.
    local YIELD_BONUS_KEY = "fieldInfo_yieldBonus"
    local FERTILIZED_KEY  = "ui_growthMapFertilized"

    local function isEngineLabel(label, key)
        if type(label) ~= "string" or g_i18n == nil then return false end
        local ok, text = pcall(g_i18n.getText, g_i18n, key)
        return ok and text == label
    end

    --- Wraps a single PlayerHUDUpdater function (by name) so we can intercept the box
    --- BEFORE the native call writes its own "Yield bonus" row, replace that row's
    --- displayed value with our own field-average yieldEfficiency (the same number that
    --- drives the actual harvest reduction via computeYieldModifier), then append our
    --- remaining soil rows afterward. A plain Utils.appendedFunction can only run AFTER
    --- the original and can't edit a row the original already drew, so this installs a
    --- full replacement function instead and calls `original` itself via pcall.
    local function installFieldInfoFn(functionName, appendRows)
        if appendRows == nil then appendRows = true end
        if PlayerHUDUpdater[functionName] == nil then
            SoilLogger.warning("Could not install native field info hook on PlayerHUDUpdater.%s - not available", functionName)
            return false
        end

        local original = PlayerHUDUpdater[functionName]

        PlayerHUDUpdater[functionName] = function(hudUpdater, data, box, ...)
            -- Resolve the real box arg up front (same scan onFieldAddFarmland uses) so we
            -- can wrap its addLine before calling the original.
            local realBox = box
            if not (type(realBox) == "table" and type(realBox.addLine) == "function") then
                realBox = findBoxArg(hudUpdater, data, box, ...)
            end

            hookManagerSelf._nativeYieldRowOverridden = false

            local restoreAddLine  = nil
            local replacementText = nil
            local matchedLabel    = nil

            if realBox ~= nil
                and g_SoilFertilityManager ~= nil
                and g_SoilFertilityManager.soilSystem ~= nil
                and g_SoilFertilityManager.settings ~= nil
                and g_SoilFertilityManager.settings.enabled ~= false
                and g_SoilFertilityManager.settings.showFieldInfoBox ~= false then

                local fieldId = nil
                local x, z = getPlayerOrVehiclePositionXZ()
                if x ~= nil then
                    fieldId = hookManagerSelf:getFieldIdAtWorldPosition(x, z)
                end
                if fieldId == nil then
                    fieldId = getFieldIdFromFieldInfoData(data)
                end

                if fieldId ~= nil then
                    local info = g_SoilFertilityManager.soilSystem:getFieldInfo(fieldId)
                    if info ~= nil then
                        if info.yieldEfficiency ~= nil then
                            replacementText = string.format("%d%%", math.floor(info.yieldEfficiency + 0.5))
                        end

                        local origAddLine = realBox.addLine
                        restoreAddLine = function() realBox.addLine = origAddLine end

                        realBox.addLine = function(selfBox, label, value, ...)
                            if replacementText ~= nil and matchedLabel == nil and isEngineLabel(label, YIELD_BONUS_KEY) then
                                matchedLabel = label
                                SoilLogger.debug("Native field info hook: overriding native yield row '%s' (%s -> %s)",
                                    tostring(label), tostring(value), replacementText)
                                value = replacementText
                            elseif isEngineLabel(label, FERTILIZED_KEY) then
                                -- Drop the base game's own "Fertilized" row entirely (per user
                                -- preference) -- skip calling origAddLine so it never appears.
                                SoilLogger.debug("Native field info hook: suppressing native Fertilized row '%s' (%s)",
                                    tostring(label), tostring(value))
                                return
                            else
                                if hookManagerSelf._nativeFieldInfoLabelDiagCount == nil then
                                    hookManagerSelf._nativeFieldInfoLabelDiagCount = 0
                                end
                                if hookManagerSelf._nativeFieldInfoLabelDiagCount < 20 then
                                    hookManagerSelf._nativeFieldInfoLabelDiagCount = hookManagerSelf._nativeFieldInfoLabelDiagCount + 1
                                    SoilLogger.debug("Native field info hook: row seen label='%s' value='%s'", tostring(label), tostring(value))
                                end
                            end
                            return origAddLine(selfBox, label, value, ...)
                        end
                    end
                end
            end

            local ok, errorMsg = pcall(original, hudUpdater, data, box, ...)
            if not ok then
                SoilLogger.error("Native field info hook (%s) failed in original call: %s", functionName, tostring(errorMsg))
            end

            if restoreAddLine then restoreAddLine() end

            -- No match is normal: the engine adds the yield row only for a growing crop
            -- (PlayerHUDUpdater.lua:298-302), and our own "Yield" row shows instead.
            if replacementText ~= nil and matchedLabel ~= nil then
                hookManagerSelf._nativeYieldRowOverridden = true
            end

            -- Append our remaining soil rows (Soil Grade, N/P/K, pH, OM, Needs, etc.) -- only
            -- for the functions we know own a slot for them. Other discovered field* functions
            -- (see below) are wrapped purely to catch and suppress/override native rows like
            -- "Fertilized" or "Yield bonus", without injecting our own rows a second time.
            if appendRows then
                local appendOk, appendErr = pcall(onFieldAddFarmland, functionName, hudUpdater, data, box, ...)
                if not appendOk then
                    SoilLogger.error("Native field info hook (%s) failed: %s", functionName, tostring(appendErr))
                end
            end
        end

        self:register(PlayerHUDUpdater, functionName, original, "PlayerHUDUpdater." .. functionName .. " (native soil info injection)")
        SoilLogger.info("[OK] Native FIELD INFO injection hook installed (PlayerHUDUpdater.%s)", functionName)
        return true
    end

    -- fieldAddFarmland owns the ownership rows (Farmland/Owned by); fieldAddField owns the
    -- crop rows (Crop type, Growth, Yield bonus, Fertilized; PlayerHUDUpdater.lua:272-307),
    -- the ones our soil data is relevant alongside. showFieldInfo calls fieldAddFarmland,
    -- fieldAddField, fieldAddWeed and fieldAddFieldActions in that order (:235-238).
    local farmlandHookOk = installFieldInfoFn("fieldAddFarmland", true)
    local fieldHookOk    = installFieldInfoFn("fieldAddField", true)

    -- Every other PlayerHUDUpdater function whose name starts with "field" (fieldAddWeed and
    -- fieldAddFieldActions in FS25) is wrapped too, purely so the Fertilized suppression
    -- holds if a later build moves that row. No rows of our own are appended through these
    -- (appendRows=false).
    local extraHookCount = 0
    if type(PlayerHUDUpdater) == "table" then
        local extraNames = {}
        for key, value in pairs(PlayerHUDUpdater) do
            if type(key) == "string" and type(value) == "function"
                and key ~= "fieldAddFarmland" and key ~= "fieldAddField"
                and string.find(string.lower(key), "^field") then
                table.insert(extraNames, key)
            end
        end
        table.sort(extraNames)
        for _, name in ipairs(extraNames) do
            if installFieldInfoFn(name, false) then
                extraHookCount = extraHookCount + 1
            end
        end
        if extraHookCount > 0 then
            SoilLogger.info("Native field info hook: also wrapped %d additional PlayerHUDUpdater.field* function(s) for Fertilized-row suppression: %s",
                extraHookCount, table.concat(extraNames, ", "))
        end
    end

    return farmlandHookOk or fieldHookOk or extraHookCount > 0
end

-- =========================================================
-- HOOK 4: Weather/environment updates
-- =========================================================
---@return boolean success True if hook installed successfully
function HookManager:installWeatherHook()
    if not g_currentMission or not g_currentMission.environment then
        SoilLogger.warning("Could not install weather hook - environment not available")
        return false
    end

    local env = g_currentMission.environment
    if not env.update then
        SoilLogger.warning("Could not install weather hook - environment.update not found")
        return false
    end

    local original = env.update
    env.update = Utils.appendedFunction(
        original,
        function(envSelf, dt, ...)
            if not g_SoilFertilityManager or
               not g_SoilFertilityManager.soilSystem or
               not g_SoilFertilityManager.settings.enabled or
               not g_SoilFertilityManager.settings.nutrientCycles then
                return
            end

            local success, errorMsg = pcall(function()
                g_SoilFertilityManager.soilSystem:onEnvironmentUpdate(envSelf, dt)
            end)

            if not success then
                SoilLogger.error("Weather hook failed: %s", tostring(errorMsg))
            end
        end
    )
    self:register(env, "update", original, "environment.update")
    SoilLogger.info("[OK] Weather hook installed successfully")
    return true
end

--- The world quads of a tool's active, non-auxiliary work areas, each in perimeter
--- order (start, width, width + height - start, height): the ground a relief pass
--- works this tick. The engine's work area is the parallelogram start / width /
--- height (WorkArea.lua:289-291, :307-316).
---@return table quads
function HookManager:_activeWorkAreaQuads(vehicle)
    local out = {}
    local spec = vehicle and vehicle.spec_workArea
    if not spec or type(spec.workAreas) ~= "table" then return out end
    -- MAINTENANCE row 74: the engine global is read BARE, as PositionalPH does.
    local aux = WorkAreaType.AUXILIARY
    for _, wa in ipairs(spec.workAreas) do
        local usable = type(wa) == "table" and wa.type ~= aux
            and wa.start ~= nil and wa.width ~= nil and wa.height ~= nil
        if usable and type(vehicle.getIsWorkAreaActive) == "function" then
            local ok, active = pcall(vehicle.getIsWorkAreaActive, vehicle, wa)
            if ok and active == false then usable = false end
        end
        if usable then
            local ok1, sx, _, sz = pcall(getWorldTranslation, wa.start)
            local ok2, wx, _, wz = pcall(getWorldTranslation, wa.width)
            local ok3, hx, _, hz = pcall(getWorldTranslation, wa.height)
            if ok1 and ok2 and ok3 and type(sx) == "number" and type(wx) == "number"
                and type(hx) == "number" and type(sz) == "number" and type(wz) == "number"
                and type(hz) == "number" then
                out[#out + 1] = {
                    { x = sx, z = sz }, { x = wx, z = wz },
                    { x = wx + hx - sx, z = wz + hz - sz }, { x = hx, z = hz },
                }
            end
        end
    end
    return out
end

--- #1210: the tool class of a Cultivator-spec implement for the residue burial share.
--- A subsoiler (`isSubsoiler`, or a Subsoiler spec) leaves most residue on the surface;
--- a plough-action tool buries it; a cultivator in deep mode (`useDeepMode` true, the
--- FS25 default) is a chisel; `useDeepMode` false is a disc harrow or a seedbed
--- combination (LUADOC Specializations/Cultivator.md:299-300, :513-515).
---@param vehicle table
---@param isPlowingTool boolean
---@return string toolClass  "subsoiler", "plough", "chisel" or "disc"
function HookManager.cultivatorToolClass(vehicle, isPlowingTool)
    local spec = vehicle and vehicle.spec_cultivator
    if (spec and spec.isSubsoiler) or (vehicle and vehicle.spec_subsoiler ~= nil) then
        return "subsoiler"
    end
    if isPlowingTool then return "plough" end
    if spec and spec.useDeepMode == false then return "disc" end
    return "chisel"
end

-- =========================================================
-- HOOK 5: Plowing operations (Cultivator.onEndWorkAreaProcessing)
-- =========================================================
-- WHY onEndWorkAreaProcessing instead of processCultivatorArea:
-- SpecializationUtil.registerFunction stores the function reference at
-- vehicleType registration time (game startup), then WorkArea.lua copies it
-- directly to workArea.processingFunction = self[funcName] at vehicle load.
-- A class-level Utils.appendedFunction hook applied at mod load (Mission00)
-- is completely bypassed - the workArea closure already holds the original.
-- onEndWorkAreaProcessing is an event: SpecializationUtil.raiseEvent does a
-- DYNAMIC table lookup (v10_[eventName](vehicle,...)) each tick, so our
-- class-level hook is visible and fires correctly.
---@return boolean success True if hook installed successfully
function HookManager:installPlowingHook()
    if not Cultivator or type(Cultivator.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("Could not install plowing hook - Cultivator.onEndWorkAreaProcessing not available")
        return false
    end

    local hookMgrRef = self
    local original = Cultivator.onEndWorkAreaProcessing
    Cultivator.onEndWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(cultivatorSelf, dt, hasProcessed)
            -- Fast exit: no work areas were active this tick
            if not hasProcessed then return end
            if not g_SoilFertilityManager or
               not g_SoilFertilityManager.soilSystem or
               not g_SoilFertilityManager.settings.enabled then
                return
            end
            if not cultivatorSelf.isServer then return end

            -- #1211: the harvest residue this tick cleared (start minus end count, once
            -- per vehicle and tick). It pays even when the ground type did not change.
            local residueHa = hookMgrRef:_takeResidueHa(cultivatorSelf)

            -- Confirm cultivator ACTUALLY changed terrain this tick (not just lifted/scanning).
            -- lastChangedArea = pixels that flipped to the cultivated state this tick.
            -- lastStatsArea   = pixels scanned by the work-area raycaster (non-zero even
            --                   when the plow is lifted during headland turns).
            -- Using lastStatsArea as the guard caused the daily cap to drain during turns.
            local spec = cultivatorSelf.spec_cultivator
            if not spec or not spec.workAreaParameters then return end
            local statsArea = spec.workAreaParameters.lastChangedArea or 0
            if statsArea <= 0 and residueHa <= 0 then return end

            local isPlowSpec = cultivatorSelf.spec_plow ~= nil or cultivatorSelf.spec_subsoiler ~= nil

            -- Subsoiler area fix (#693): a subsoiler does its real work DEEP - its surface
            -- "changed" area (lastChangedArea) barely moves, so incorporation scaled by it
            -- rounds to ~nothing even though the tines worked a full strip. (Compaction relief
            -- is position-based, so it looked fine and masked the gap.) Use the total processed
            -- footprint (lastTotalArea) for the incorporation magnitude instead, only when
            -- lastChangedArea > 0 proves this is genuine work, not a lifted headland pass, so this
            -- can't reintroduce the turn-time cap drain the lastChangedArea guard was added for.
            -- (#1211: a residue-only tick, with no changed area, keeps the changed area of 0.)
            local areaPixels = statsArea
            if spec.isSubsoiler and statsArea > 0 then
                local total = spec.workAreaParameters.lastTotalArea
                if total and total > areaPixels then areaPixels = total end
            end

            -- Convert density-map pixels → hectares (same as mower hook).
            if not g_currentMission or type(g_currentMission.getFruitPixelsToSqm) ~= "function" then return end
            local areaHa = math.max(0, MathUtil.areaToHa(areaPixels, g_currentMission:getFruitPixelsToSqm()))
            if areaHa <= 0 and residueHa <= 0 then return end

            SoilLogger.debug("[PlowHook] onEndWorkAreaProcessing fired - isPlow=%s subsoiler=%s area=%.1f px (%.5f ha)",
                tostring(isPlowSpec), tostring(spec.isSubsoiler), areaPixels, areaHa)

            local x, _, z = getWorldTranslation(cultivatorSelf.rootNode)
            local success, errorMsg = pcall(function()
                -- skipNegativeCache=true: player-created fields are not in the cache yet
                local farmlandId = hookMgrRef:getFieldIdAtWorldPosition(x, z, true)
                SoilLogger.debug("[PlowHook] pos=(%.1f,%.1f) farmlandId=%s isPlow=%s",
                    x, z, tostring(farmlandId), tostring(isPlowSpec))
                if farmlandId and farmlandId > 0 then
                    local isPlowingTool = isPlowSpec
                    -- Some cultivators work deep enough to act as plows
                    if not isPlowingTool and spec.workingDepth and
                       spec.workingDepth > SoilConstants.PLOWING.MIN_DEPTH_FOR_PLOWING then
                        isPlowingTool = true
                    end

                    -- Combo implements (fertilizing cultivators / seeders) spray while
                    -- tilling - they must not reset the session coverage they just laid.
                    local isAlsoSprayer = cultivatorSelf.spec_sprayer ~= nil

                    -- #674: green-manure biomass sampled (pre-clear) by the crop-biomass probe.
                    local cropBiomass = cultivatorSelf._sfCropBiomass or 0

                    -- #1210: the tool class for the residue burial share.
                    local toolClass = HookManager.cultivatorToolClass(cultivatorSelf, isPlowingTool)

                    if isPlowingTool then
                        hookMgrRef:_recordTillagePoint(cultivatorSelf, x, z, farmlandId)
                        g_SoilFertilityManager.soilSystem:onPlowing(farmlandId, areaHa, isAlsoSprayer, cropBiomass, residueHa, toolClass)
                        g_SoilFertilityManager.soilSystem:recordTillageTrailPoint(farmlandId, x, z, true)
                    else
                        hookMgrRef:_recordTillagePoint(cultivatorSelf, x, z, farmlandId)
                        g_SoilFertilityManager.soilSystem:onCultivation(farmlandId, areaHa, isAlsoSprayer, cropBiomass, residueHa, toolClass)
                        g_SoilFertilityManager.soilSystem:recordTillageTrailPoint(farmlandId, x, z, false)
                    end

                    -- Compaction: tillage LOOSENS soil - it never packs it. A subsoiler or a
                    -- plow-action tool clears compaction on every 2 m pixel under its active
                    -- work areas: one pass clears, as it did on the 10 m cells
                    -- (2026-10-15). Shallow cultivation is neutral; only traffic adds
                    -- compaction. A deep-tillage tool built on the Cultivator spec (e.g. a
                    -- Bourgault SPS configured as a subsoiler) must never ADD compaction (#672).
                    if g_SoilFertilityManager.settings.compactionEnabled and SoilConstants.COMPACTION then
                        local isSubsoiler = (cultivatorSelf.spec_cultivator and
                                            cultivatorSelf.spec_cultivator.isSubsoiler) or false
                        if isSubsoiler or isPlowingTool then
                            local relieved = 0
                            for _, quad in ipairs(hookMgrRef:_activeWorkAreaQuads(cultivatorSelf)) do
                                relieved = relieved + g_SoilFertilityManager.soilSystem:relieveCompactionInQuad(quad)
                            end
                            SoilLogger.debug(
                                "Compaction: deep-tillage relief on farmland=%d veh=%d subsoiler=%s plow=%s pixels=%d",
                                farmlandId, cultivatorSelf.id or 0,
                                tostring(isSubsoiler), tostring(isPlowingTool), relieved)
                        end
                        -- shallow cultivator: neutral, no compaction change
                    end

                    -- #680: a flagged deep grassland sward-lifter (e.g. Latapia 5P1H) is built
                    -- as a cultivator, so the pass above already destroyed the grass and the
                    -- subsoiler branch already gave it full compaction relief. Restore the
                    -- snapshotted sward (debounced inside restoreGrassSward) so the player
                    -- decompacts the pasture without having to reseed it.
                    local sward = cultivatorSelf._sfGrassRestore
                    if sward and g_SoilFertilityManager.settings.compactionEnabled then
                        g_SoilFertilityManager.soilSystem:restoreGrassSward(farmlandId, sward.fruit, sward.growth)
                    end
                end
            end)

            if not success then
                SoilLogger.error("Plowing hook failed: %s", tostring(errorMsg))
            end
        end
    )
    self:register(Cultivator, "onEndWorkAreaProcessing", original, "Cultivator.onEndWorkAreaProcessing")
    SoilLogger.info("[OK] Plowing hook installed successfully (via onEndWorkAreaProcessing)")
    return true
end

-- =========================================================
-- HOOK 5b: Dedicated plow implements (Plow.onEndWorkAreaProcessing)
-- =========================================================
--- Hooks dedicated plow implements (belt plows, disc plows, etc.) which use
--- the Plow specialization. processingFunction closure bypass applies here too -
--- same fix: hook the event listener instead of the processing function.
---@return boolean success
function HookManager:installDedicatedPlowHook()
    if not Plow or type(Plow.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("Could not install dedicated plow hook - Plow.onEndWorkAreaProcessing not available")
        return false
    end

    local hookMgrRef = self
    local original = Plow.onEndWorkAreaProcessing
    Plow.onEndWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(plowSelf, dt, hasProcessed)
            -- Fast exit: no work areas were active this tick
            if not hasProcessed then return end
            if not g_SoilFertilityManager or
               not g_SoilFertilityManager.soilSystem or
               not g_SoilFertilityManager.settings.enabled then
                return
            end
            if not plowSelf.isServer then return end

            -- #1211: the harvest residue this tick cleared (see the cultivator hook).
            local residueHa = hookMgrRef:_takeResidueHa(plowSelf)

            -- Confirm plow ACTUALLY changed terrain (lastChangedArea, not lastStatsArea).
            -- lastStatsArea is non-zero during headland turns with the plow lifted.
            local spec = plowSelf.spec_plow
            if not spec or not spec.workAreaParameters then return end
            local statsArea = spec.workAreaParameters.lastChangedArea or 0
            if statsArea <= 0 and residueHa <= 0 then return end

            -- Convert density-map pixels → hectares.
            if not g_currentMission or type(g_currentMission.getFruitPixelsToSqm) ~= "function" then return end
            local areaHa = math.max(0, MathUtil.areaToHa(statsArea, g_currentMission:getFruitPixelsToSqm()))
            if areaHa <= 0 and residueHa <= 0 then return end

            SoilLogger.debug("[DedicatedPlowHook] onEndWorkAreaProcessing fired - area=%.1f px (%.5f ha)", statsArea, areaHa)

            local x, _, z = getWorldTranslation(plowSelf.rootNode)
            local success, errorMsg = pcall(function()
                -- skipNegativeCache=true: player-created fields are not in the cache yet
                local farmlandId = hookMgrRef:getFieldIdAtWorldPosition(x, z, true)
                SoilLogger.debug("[DedicatedPlowHook] pos=(%.1f,%.1f) farmlandId=%s",
                    x, z, tostring(farmlandId))
                if farmlandId and farmlandId > 0 then
                    -- #674: green-manure biomass sampled (pre-clear) by the crop-biomass probe.
                    local cropBiomass = plowSelf._sfCropBiomass or 0
                    hookMgrRef:_recordTillagePoint(plowSelf, x, z, farmlandId)
                    g_SoilFertilityManager.soilSystem:onPlowing(farmlandId, areaHa, false, cropBiomass, residueHa, "plough")
                    g_SoilFertilityManager.soilSystem:recordTillageTrailPoint(farmlandId, x, z, true)

                    -- Compaction: a plow pass clears every 2 m pixel under its work areas (2026-10-15).
                    if g_SoilFertilityManager.settings.compactionEnabled and SoilConstants.COMPACTION then
                        local relieved = 0
                        for _, quad in ipairs(hookMgrRef:_activeWorkAreaQuads(plowSelf)) do
                            relieved = relieved + g_SoilFertilityManager.soilSystem:relieveCompactionInQuad(quad)
                        end
                        SoilLogger.debug("Compaction: plow relief on farmland=%d veh=%d pixels=%d",
                            farmlandId, plowSelf.id or 0, relieved)
                    end
                end
            end)

            if not success then
                SoilLogger.error("Dedicated plow hook failed: %s", tostring(errorMsg))
            end
        end
    )
    self:register(Plow, "onEndWorkAreaProcessing", original, "Plow.onEndWorkAreaProcessing")
    SoilLogger.info("[OK] Dedicated plow hook installed successfully (via onEndWorkAreaProcessing)")
    return true
end

-- =========================================================
-- HOOK 5b-ii: Crop-biomass probe + mulcher (Issue #674)
-- =========================================================
--- Sample how much incorporable crop biomass stands at a world position, as a 0..1
--- factor derived from the live FieldState growth state. Returns 0 for bare/plowed
--- ground, a just-emerged seedling, or harvest stubble (#1211: a residue crop's cut or
--- mulched state on harvested ground is residue, not green manure); ~1 for a mature or
--- withered crop, or a mown forage sward. Mirrors the proven FieldState query used
--- elsewhere in this mod and is fully pcall-guarded.
---@param worldX number
---@param worldZ number
---@return number biomassFactor 0..1
function HookManager:sampleCropBiomassAt(worldX, worldZ)
    if worldX == nil or worldZ == nil then return 0 end
    if FieldState == nil or FruitType == nil or g_fruitTypeManager == nil then return 0 end

    local ok, fs = pcall(function()
        local s = FieldState.new()
        s:update(worldX, worldZ)
        return s
    end)
    if not ok or not fs then return 0 end

    local idx = fs.fruitTypeIndex
    if not idx or idx == FruitType.UNKNOWN then return 0 end

    local fruitDesc = g_fruitTypeManager:getFruitTypeByIndex(idx)
    if not fruitDesc then return 0 end

    local ci = SoilConstants.CROP_INCORPORATION
    local gs = fs.growthState or 0
    -- #1211 (D3): harvest stubble (a residue crop's cut state, or its mulched state, on
    -- harvested ground) is residue, never green manure. The residue count pays cut stubble
    -- once to the plough, cultivator or drill that works it; a biomass factor here would pay
    -- the same straw a second time, or pay mulched stubble as a cover crop. The mulcher gets
    -- no biomass from stubble either (its stubble credit is held, #1211). A wheel track in a growing crop has the cut state on SOWN
    -- ground: it is not stubble and keeps its biomass, as before.
    if FieldGroundType ~= nil
       and (fs.groundType == FieldGroundType.HARVEST_READY or fs.groundType == FieldGroundType.HARVEST_READY_OTHER) then
        local mulched = (fruitDesc.mulchedState or 0) > 0 and gs == fruitDesc.mulchedState
        if HookManager.isResidueCutState(fruitDesc, gs)
           or (mulched and HookManager.isResidueCutState(fruitDesc, fruitDesc.cutState)) then
            return 0
        end
    end
    local seedling = (ci and ci.SEEDLING_GROWTH_STATE) or 1
    if gs <= seedling then return 0 end   -- negligible biomass while just emerged

    -- "Full biomass" reference = the crop's harvest-ready growth state. Anything at or
    -- beyond it (including withered / post-mow cut states, which index higher) clamps to 1.
    local ref = fruitDesc.maxHarvestingGrowthState
    if not ref or ref <= 1 then ref = fruitDesc.minHarvestingGrowthState or 6 end
    local factor = gs / ref
    if factor > 1 then factor = 1 end

    local minB = (ci and ci.MIN_BIOMASS) or 0.30
    if factor < minB then factor = minB end   -- floor for any established crop
    return factor
end

--- Is this vehicle a flagged deep grassland sward-lifter (#680)? Matched as lowercase
--- substrings of configFileName against COMPACTION.GRASSLAND_DEEP_TOOLS. Cached per vehicle.
--- These tools are Cultivator+isSubsoiler (they destroy grass), so SF preserves the sward
--- for them (snapshot pre-pass, restore post-pass) rather than letting the pass force a reseed.
---@param vehicle table
---@return boolean
function HookManager:isDeepGrasslandTool(vehicle)
    if not vehicle then return false end
    if vehicle._sfIsDeepGrasslandTool ~= nil then return vehicle._sfIsDeepGrasslandTool end
    local result = false
    local list = SoilConstants.COMPACTION and SoilConstants.COMPACTION.GRASSLAND_DEEP_TOOLS
    local name = vehicle.configFileName
    if list and name then
        name = string.lower(name)
        for _, pat in ipairs(list) do
            if string.find(name, pat, 1, true) then result = true; break end
        end
    end
    vehicle._sfIsDeepGrasslandTool = result
    return result
end

--- Sample the standing GRASS/forage sward at a world position (#680), returning
--- { fruit = index, growth = state } so a deep grassland tool's pass can be restored after
--- it tills the sward. Returns nil for bare ground or any non-forage crop, so a grassland
--- sward-lifter used on (say) a wheat field never resurrects that crop. Pcall-guarded.
---@param worldX number
---@param worldZ number
---@return table|nil
function HookManager:sampleGrassStateAt(worldX, worldZ)
    if worldX == nil or worldZ == nil then return nil end
    if FieldState == nil or FruitType == nil or g_fruitTypeManager == nil then return nil end
    local ok, fs = pcall(function()
        local s = FieldState.new()
        s:update(worldX, worldZ)
        return s
    end)
    if not ok or not fs then return nil end
    local idx = fs.fruitTypeIndex
    if not idx or idx == FruitType.UNKNOWN then return nil end
    local fruitDesc = g_fruitTypeManager:getFruitTypeByIndex(idx)
    if not fruitDesc then return nil end
    local name = string.lower(fruitDesc.name or "")
    local pf = SoilConstants.PERENNIAL_FORAGE_NAMES or {}
    if not (pf[name] or name == "grass") then return nil end  -- only preserve grass/forage swards
    return { fruit = idx, growth = fs.growthState or 0 }
end

--- True when the tool may be working this tick: one of its non-auxiliary work areas
--- passes the engine's own getIsWorkAreaActive (ground contact, direction, lowered).
--- Answers true whenever that cannot be told (no work-area spec, no function, a throw),
--- so the probe then runs as it did before.
---@param veh table
---@return boolean
function HookManager:_anyWorkAreaActive(veh)
    local waSpec = veh.spec_workArea
    if type(waSpec) ~= "table" or type(waSpec.workAreas) ~= "table"
       or type(veh.getIsWorkAreaActive) ~= "function" then
        return true
    end
    local auxiliary = WorkAreaType and WorkAreaType.AUXILIARY
    for _, wa in ipairs(waSpec.workAreas) do
        if wa.type == nil or wa.type ~= auxiliary then
            local ok, active = pcall(veh.getIsWorkAreaActive, veh, wa)
            if not ok or active then return true end
        end
    end
    return false
end

--- Install an onStartWorkAreaProcessing probe on a tillage/mulch spec. It runs BEFORE
--- the work-area functions clear the fruit, samples the crop biomass at the implement
--- position, and stashes it on the vehicle as `_sfCropBiomass` for the matching end hook
--- to consume. Event listeners dispatch through the class spec table, so replacing the
--- function reaches already-spawned vehicles too.
---@param class table The specialization table (Cultivator, Plow, …)
---@param className string Friendly name for logging/registration
---@return boolean success
function HookManager:installCropBiomassProbe(class, className)
    if not class or type(class.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("Could not install crop-biomass probe - %s.onStartWorkAreaProcessing not available",
            tostring(className))
        return false
    end

    local hookMgrRef = self
    local original = class.onStartWorkAreaProcessing
    class.onStartWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(vehSelf, dt)
            if not vehSelf.isServer then return end
            vehSelf._sfCropBiomass  = 0
            vehSelf._sfGrassRestore = nil
            local mgr = g_SoilFertilityManager
            if not mgr or not mgr.settings or not mgr.settings.enabled then return end

            -- Two independent pre-tillage samples, each only paid for when its feature is on:
            --   residueIncorporation -> crop biomass (#674 green manure)
            --   compactionEnabled + a flagged deep grassland tool -> sward snapshot (#680)
            local residueOn     = mgr.settings.residueIncorporation
            local grassPreserve = mgr.settings.compactionEnabled and hookMgrRef:isDeepGrasslandTool(vehSelf)
            -- SF-A3: a mulcher on stalks also cuts the pest carry-over (onMulching), so the
            -- mulcher samples the stalks with the pest setting on, also with residue off.
            local pestMulch     = className == "Mulcher" and mgr.settings.pestPressure
            if not residueOn and not grassPreserve and not pestMulch then return end

            -- WorkArea raises this event every tick for every ticking tool, a parked or
            -- raised one included. When no work area is active the engine processes
            -- nothing this tick (and the Mulcher's isWorking stays false), so the stash
            -- reset above is all that is needed: skip the position and density reads.
            if not hookMgrRef:_anyWorkAreaActive(vehSelf) then return end

            local node = vehSelf.rootNode
            if not node then return end
            local ok, x, _, z = pcall(getWorldTranslation, node)
            if not ok or x == nil then return end

            if residueOn or pestMulch then
                vehSelf._sfCropBiomass = hookMgrRef:sampleCropBiomassAt(x, z)
            end
            -- Snapshot the sward BEFORE this deep grassland tool tills it, so the end hook
            -- can restore the grass and the player decompacts pasture without a reseed.
            if grassPreserve then
                vehSelf._sfGrassRestore = hookMgrRef:sampleGrassStateAt(x, z)
            end
        end
    )
    self:register(class, "onStartWorkAreaProcessing", original, className .. ".onStartWorkAreaProcessing")
    SoilLogger.info("[OK] Crop-biomass probe installed on %s (#674)", tostring(className))
    return true
end

-- =========================================================
-- HOOK 5b-iii: Residue count (#1211)
-- =========================================================
-- A tillage or sowing pass pays the residue credit only for the harvest residue it works
-- in a tick, one time. Residue on a pixel: a fruit in one of its cut states (the stubble
-- a harvest leaves) on a harvested ground type (HARVEST_READY or HARVEST_READY_OTHER).
-- The ground check removes wheel tracks in a growing crop: a wheel sets growing wheat to
-- state 10, the wheat cut state, but on SOWN ground. Mulched stubble is not counted: the
-- mulcher removes the fruit, or leaves it in the crop's mulched state, which is not a cut
-- state (held, #1211).
-- The count runs at onStartWorkAreaProcessing, before the work areas clear the stubble,
-- and again at the end of the same tick over the same parallelograms (WorkArea:
-- onUpdateTick raises start, runs every work area, then raises end). The residue of the
-- tick is start minus end: a tool that clears what it works gives the stubble it worked;
-- a tool that clears nothing gives 0, however many ticks it stands on stubble. A worked
-- pixel holds no stubble, so the next pass, day, tool or reload pays nothing for it.
-- The work areas of one tool can overlap (a combination drill's cultivator and seeding
-- areas): the count reads the UNION of the areas, so a pixel under two areas counts once.
-- The end hooks (installPlowingHook, installDedicatedPlowHook, installSowingHook) take
-- the result with _takeResidueHa.

-- A failed reader build is retried after this many ms of engine time (g_time).
HookManager.RESIDUE_READER_RETRY_MS = 30000

--- Is growth state `state` of this fruit a cut state of a crop that leaves straw or
--- stover (not a PERENNIAL_FORAGE_NAMES crop, which includes grass, and not a
--- SoilConstants.RESIDUE_INCORPORATION.SKIP_CROPS crop)? The ground type is the caller's
--- check.
---@param fruitDesc table
---@param state number
---@return boolean
function HookManager.isResidueCutState(fruitDesc, state)
    if not fruitDesc or not state or not fruitDesc.cutStates or not fruitDesc.cutStates[state] then return false end
    local name = string.lower(fruitDesc.name or "")
    local ri = SoilConstants.RESIDUE_INCORPORATION or {}
    local pf = SoilConstants.PERENNIAL_FORAGE_NAMES or {}
    return not (ri.SKIP_CROPS and ri.SKIP_CROPS[name]) and not pf[name]
end

--- The map reads for the count, built once: one modifier on each residue crop's data
--- plane (its type filter and a cut-state filter), and a filter on the ground-type map
--- with the harvested values. The ground map holds raw values, not FieldGroundType
--- numbers, so the values come from fieldGroundSystem:getFieldGroundValue. nil if the
--- engine parts are missing; a failed build is retried after RESIDUE_READER_RETRY_MS.
---@return table|nil reader
function HookManager:_residueReader()
    if self._residueReaderState then return self._residueReaderState end
    local now = g_time or 0
    if self._residueReaderRetryAt ~= nil and now < self._residueReaderRetryAt then return nil end

    local reader = nil
    local ok, err = pcall(function()
        local fgs = g_currentMission and g_currentMission.fieldGroundSystem
        if fgs == nil or g_fruitTypeManager == nil or FieldGroundType == nil or FieldDensityMap == nil then return end
        local grounds = {}
        for _, t in ipairs({ FieldGroundType.HARVEST_READY, FieldGroundType.HARVEST_READY_OTHER }) do
            local v = fgs:getFieldGroundValue(t)
            if type(v) == "number" then grounds[#grounds + 1] = v end
        end
        if #grounds == 0 then return end
        local gMap, gFirst, gNum = fgs:getDensityMapData(FieldDensityMap.GROUND_TYPE)
        if gMap == nil then return end
        local groundMod = DensityMapModifier.new(gMap, gFirst, gNum, g_terrainNode)

        local crops = {}
        for _, desc in pairs(g_fruitTypeManager:getFruitTypes() or {}) do
            local cuts = {}
            for state, isCut in pairs(desc.cutStates or {}) do
                if isCut then cuts[#cuts + 1] = state end
            end
            table.sort(cuts)
            if #cuts > 0 and desc.terrainDataPlaneId ~= nil and HookManager.isResidueCutState(desc, cuts[1]) then
                -- One crop whose reads cannot be built (a modded fruit) is skipped; the others count.
                local okC, errC = pcall(function()
                    local mod = DensityMapModifier.new(desc.terrainDataPlaneId, desc.startStateChannel or 0,
                        desc.numStateChannels or 4, g_terrainNode)
                    crops[#crops + 1] = {
                        name = string.lower(desc.name or ""), mod = mod, cuts = cuts,
                        typeFilter  = type(desc.getFilter) == "function" and desc:getFilter() or nil,
                        stateFilter = DensityMapFilter.new(mod),
                    }
                end)
                if not okC then
                    SoilLogger.warning("[#1211] residue count skips %s: %s", tostring(desc.name), tostring(errC))
                end
            end
        end
        if #crops == 0 then return end
        reader = {
            crops = crops, grounds = grounds, groundMod = groundMod,
            groundFilter = DensityMapFilter.new(groundMod),
        }
    end)
    if reader == nil then
        self._residueReaderRetryAt = now + HookManager.RESIDUE_READER_RETRY_MS
        if not self._residueReaderWarned then
            self._residueReaderWarned = true
            SoilLogger.warning("[#1211] residue count unavailable (retrying): %s",
                ok and "no residue crops or no ground map" or tostring(err))
        end
        return nil
    end
    self._residueReaderState = reader
    return reader
end

--- Disjoint parallelograms that cover the union of the given ones, so a pixel under two
--- work areas is counted once. The work areas of one tool are parallel: in the frame of
--- the first area each is a box; the boxes are cut into slabs across the first area's
--- width direction and the length intervals in each slab are merged. An area that is not
--- parallel to the first is kept as it is. Each parallelogram is { sx, sz, wx, wz, hx, hz }.
---@param paras table
---@return table
function HookManager.residueUnionParas(paras)
    if #paras <= 1 then return paras end
    local p0 = paras[1]
    local ax, az = p0[3] - p0[1], p0[4] - p0[2]
    local bx, bz = p0[5] - p0[1], p0[6] - p0[2]
    local la, lb = math.sqrt(ax * ax + az * az), math.sqrt(bx * bx + bz * bz)
    if la < 1e-6 or lb < 1e-6 then return paras end
    local ux, uz, vx, vz = ax / la, az / la, bx / lb, bz / lb
    local det = ux * vz - uz * vx
    if math.abs(det) < 1e-6 then return paras end
    local ox, oz = p0[1], p0[2]
    local function toUV(x, z)
        local dx, dz = x - ox, z - oz
        return (dx * vz - dz * vx) / det, (ux * dz - uz * dx) / det
    end
    local function parallel(x1, z1, x2, z2)
        local l1 = math.sqrt(x1 * x1 + z1 * z1)
        return l1 > 1e-6 and math.abs(x1 * z2 - z1 * x2) / l1 < 1e-2   -- within about 0.6 degrees
    end

    local boxes, out = {}, {}
    for _, p in ipairs(paras) do
        local px, pz, qx, qz = p[3] - p[1], p[4] - p[2], p[5] - p[1], p[6] - p[2]
        if (parallel(px, pz, ux, uz) and parallel(qx, qz, vx, vz))
           or (parallel(px, pz, vx, vz) and parallel(qx, qz, ux, uz)) then
            local u0, u1, v0, v1 = math.huge, -math.huge, math.huge, -math.huge
            for _, c in ipairs({ { p[1], p[2] }, { p[3], p[4] }, { p[5], p[6] }, { p[3] + p[5] - p[1], p[4] + p[6] - p[2] } }) do
                local u, v = toUV(c[1], c[2])
                if u < u0 then u0 = u end
                if u > u1 then u1 = u end
                if v < v0 then v0 = v end
                if v > v1 then v1 = v end
            end
            boxes[#boxes + 1] = { u0, u1, v0, v1 }
        else
            out[#out + 1] = p
        end
    end

    local us = {}
    for _, b in ipairs(boxes) do us[#us + 1] = b[1]; us[#us + 1] = b[2] end
    table.sort(us)
    local function world(u, v) return ox + u * ux + v * vx, oz + u * uz + v * vz end
    local prevKey, prevRects = nil, nil
    for i = 1, #us - 1 do
        local ua, ub = us[i], us[i + 1]
        if ub - ua > 1e-6 then
            local iv = {}
            for _, b in ipairs(boxes) do
                if b[1] <= ua + 1e-6 and b[2] >= ub - 1e-6 then iv[#iv + 1] = { b[3], b[4] } end
            end
            table.sort(iv, function(a, b) return a[1] < b[1] end)
            local merged = {}
            for _, it in ipairs(iv) do
                local last = merged[#merged]
                if last ~= nil and it[1] <= last[2] + 1e-6 then
                    if it[2] > last[2] then last[2] = it[2] end
                else
                    merged[#merged + 1] = { it[1], it[2] }
                end
            end
            local parts = {}
            for _, m in ipairs(merged) do parts[#parts + 1] = string.format("%.6f:%.6f", m[1], m[2]) end
            local key = table.concat(parts, ",")
            if key ~= "" and key == prevKey and prevRects ~= nil then
                -- the same length intervals as the slab before: widen those rectangles
                for k, m in ipairs(merged) do
                    local r = prevRects[k]
                    r[3], r[4] = world(ub, m[1])
                end
            else
                prevRects = {}
                for _, m in ipairs(merged) do
                    local sx, sz = world(ua, m[1])
                    local wx, wz = world(ub, m[1])
                    local hx, hz = world(ua, m[2])
                    local r = { sx, sz, wx, wz, hx, hz }
                    out[#out + 1] = r
                    prevRects[#prevRects + 1] = r
                end
                prevKey = key ~= "" and key or nil
            end
        end
    end
    return out
end

--- Count the residue pixels (rule above) inside the parallelograms. Each parallelogram is
--- { sx, sz, wx, wz, hx, hz } in world coordinates; they must not overlap (see
--- residueUnionParas). nil if the count cannot run.
---@param paras table
---@return number|nil pixels
function HookManager:_countResiduePixels(paras)
    local reader = self:_residueReader()
    if reader == nil then return nil end
    local ok, result = pcall(function()
        local total = 0
        local gf = reader.groundFilter
        for _, p in ipairs(paras) do
            -- Bare and worked ground (most passes) holds no harvested ground: one read
            -- per harvested value on the ground map, and no fruit reads.
            reader.groundMod:setParallelogramWorldCoords(p[1], p[2], p[3], p[4], p[5], p[6], DensityCoordType.POINT_POINT_POINT)
            local harvested = 0
            for _, g in ipairs(reader.grounds) do
                gf:setValueCompareParams(DensityValueCompareType.EQUAL, g)
                local _, n = reader.groundMod:executeGet(gf)
                harvested = harvested + (n or 0)
            end
            if harvested > 0 then
                for _, c in ipairs(reader.crops) do
                    c.mod:setParallelogramWorldCoords(p[1], p[2], p[3], p[4], p[5], p[6], DensityCoordType.POINT_POINT_POINT)
                    -- Only the crops that are in the area: one read of the crop's pixels first.
                    local present = 1
                    if c.typeFilter ~= nil then
                        c.stateFilter:setValueCompareParams(DensityValueCompareType.GREATER, 0)
                        local _, n = c.mod:executeGet(c.typeFilter, c.stateFilter)
                        present = n or 0
                    end
                    if present > 0 then
                        for _, state in ipairs(c.cuts) do
                            c.stateFilter:setValueCompareParams(DensityValueCompareType.EQUAL, state)
                            for _, g in ipairs(reader.grounds) do
                                gf:setValueCompareParams(DensityValueCompareType.EQUAL, g)
                                local _, n
                                if c.typeFilter ~= nil then
                                    _, n = c.mod:executeGet(c.typeFilter, c.stateFilter, gf)
                                else
                                    _, n = c.mod:executeGet(c.stateFilter, gf)
                                end
                                total = total + (n or 0)
                            end
                        end
                    end
                end
            end
        end
        return total
    end)
    if not ok then
        if not self._residueCountErrorLogged then
            self._residueCountErrorLogged = true
            SoilLogger.error("[#1211] residue count failed: %s", tostring(result))
        end
        return nil
    end
    return result
end

--- Start of a tool tick: save the union of the active work areas and count the residue in
--- it. Runs once per vehicle and tick (a combination tool raises the start event once per
--- spec).
---@param vehicle table
function HookManager:_residueTickStart(vehicle)
    local now = g_time
    local st = vehicle._sfResidue
    if st ~= nil and st.stamp == now then return end
    st = { stamp = now, paras = nil, startPx = 0, ha = 0, ended = false }
    vehicle._sfResidue = st

    local mgr = g_SoilFertilityManager
    if not mgr or not mgr.settings or not mgr.settings.enabled or not mgr.settings.residueIncorporation then return end
    local paras = {}
    for _, q in ipairs(self:_activeWorkAreaQuads(vehicle)) do
        paras[#paras + 1] = { q[1].x, q[1].z, q[2].x, q[2].z, q[4].x, q[4].z }
    end
    if #paras == 0 then return end
    paras = HookManager.residueUnionParas(paras)
    local n = self:_countResiduePixels(paras)
    if n == nil or n <= 0 then return end
    st.paras, st.startPx = paras, n
end

--- End of a tool tick: the residue area (ha) the tool cleared this tick, given once. The
--- first call of the tick counts again over the parallelograms saved at the start; every
--- later call of the same tick (a second spec's end hook) gets 0.
---@param vehicle table
---@return number residueHa
function HookManager:_takeResidueHa(vehicle)
    local st = vehicle and vehicle._sfResidue
    if st == nil or st.stamp ~= g_time then return 0 end
    if not st.ended then
        st.ended = true
        if st.paras ~= nil and st.startPx > 0 then
            local endPx = self:_countResiduePixels(st.paras)
            local cleared = endPx ~= nil and math.max(0, st.startPx - endPx) or 0
            if cleared > 0 and g_currentMission and type(g_currentMission.getFruitPixelsToSqm) == "function" then
                st.ha = MathUtil.areaToHa(cleared, g_currentMission:getFruitPixelsToSqm())
            end
        end
        st.paras = nil
    end
    local ha = st.ha or 0
    st.ha = 0
    return ha
end

--- Install the residue count on a tool spec's onStartWorkAreaProcessing. The end hooks of
--- the Cultivator, Plow and SowingMachine specs take the result.
---@param class table The specialization table
---@param className string
---@return boolean success
function HookManager:installResidueCountHook(class, className)
    if not class or type(class.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("Could not install residue count - %s.onStartWorkAreaProcessing not available",
            tostring(className))
        return false
    end
    local hookMgrRef = self
    local original = class.onStartWorkAreaProcessing
    class.onStartWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(vehSelf, dt)
            if not vehSelf.isServer then return end
            local ok, err = pcall(hookMgrRef._residueTickStart, hookMgrRef, vehSelf)
            if not ok then SoilLogger.error("Residue count hook failed: %s", tostring(err)) end
        end
    )
    self:register(class, "onStartWorkAreaProcessing", original, className .. ".onStartWorkAreaProcessing (residue)")
    SoilLogger.info("[OK] Residue count installed on %s (#1211)", tostring(className))
    return true
end

--- Hooks the Mulcher specialization. When a mulcher is actively chopping a standing or
--- dead crop, the surface biomass is returned to the soil as organic matter. Harvest
--- stubble gives no biomass (#1211, D3: stubble is residue, not green manure), so a
--- mulcher on stubble pays nothing; the residue credit is held for mulched stubble. The Mulcher spec does
--- not expose a processed-area accumulator (unlike Cultivator/Mower), so the area is
--- estimated from forward speed × implement width and bounded by onMulching's per-day
--- cap. Crop biomass is read from the `_sfCropBiomass` stash set by the probe above.
---@return boolean success
function HookManager:installMulcherHook()
    if not Mulcher or type(Mulcher.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("Could not install Mulcher hook - Mulcher.onEndWorkAreaProcessing not available")
        return false
    end
    -- The biomass probe must also be installed on the Mulcher spec.
    self:installCropBiomassProbe(Mulcher, "Mulcher")

    local hookMgrRef = self
    local original = Mulcher.onEndWorkAreaProcessing
    Mulcher.onEndWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(mulcherSelf, dt)
            if not mulcherSelf.isServer then return end
            -- Residue incorporation (#674) or the pest carry-over (SF-A3) needs the pass.
            if not g_SoilFertilityManager or
               not g_SoilFertilityManager.soilSystem or
               not g_SoilFertilityManager.settings.enabled or
               not (g_SoilFertilityManager.settings.residueIncorporation
                    or g_SoilFertilityManager.settings.pestPressure) then
                return
            end
            local spec = mulcherSelf.spec_mulcher
            if not spec or not spec.isWorking then return end

            local biomass = mulcherSelf._sfCropBiomass or 0
            if biomass <= 0 then return end

            local success, errorMsg = pcall(function()
                local x, _, z = getWorldTranslation(mulcherSelf.rootNode)
                if not x then return end
                local farmlandId = hookMgrRef:getFieldIdAtWorldPosition(x, z, true)
                if not farmlandId or farmlandId <= 0 then return end

                -- Estimate area covered this tick: speed (km/h → m/s) × dt(s) × width(m).
                local speedMs = (mulcherSelf.getLastSpeed and (mulcherSelf:getLastSpeed() or 0) or 0) / 3.6
                local widthM  = (mulcherSelf.size and mulcherSelf.size.width) or 3.0
                local dtSec   = (dt or 0) / 1000
                local areaHa  = (speedMs * dtSec * widthM) / 10000
                if areaHa <= 0 then return end

                hookMgrRef:_recordTillagePoint(mulcherSelf, x, z, farmlandId)
                g_SoilFertilityManager.soilSystem:onMulching(farmlandId, areaHa, biomass)
            end)
            if not success then
                SoilLogger.error("Mulcher hook failed: %s", tostring(errorMsg))
            end
        end
    )
    self:register(Mulcher, "onEndWorkAreaProcessing", original, "Mulcher.onEndWorkAreaProcessing")
    SoilLogger.info("[OK] Mulcher hook installed (#674) - crop OM incorporation active")
    return true
end

-- =========================================================
-- HOOK 5c: Mechanical weed removal (Weeder.onEndWorkAreaProcessing)
-- =========================================================
--- Hooks the Weeder specialization via its onEndWorkAreaProcessing event.
--- FS25 weeders (inter-row hoes, mechanical weeders) use Weeder.processWeederArea
--- for terrain work, but processingFunction is captured as a direct closure
--- reference at vehicle load time and cannot be hooked post-load. The event
--- listener uses dynamic dispatch, so hooking onEndWorkAreaProcessing works.
---@return boolean success
function HookManager:installWeederHook()
    -- Same processingFunction closure bypass as Plow/Cultivator - hook the event instead
    if not Weeder or type(Weeder.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("Could not install Weeder hook - Weeder.onEndWorkAreaProcessing not available")
        return false
    end

    local hookMgrRef = self
    local original = Weeder.onEndWorkAreaProcessing
    Weeder.onEndWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(weederSelf, dt, hasProcessed)
            -- Fast exit: no work areas were active this tick
            if not hasProcessed then return end
            local mgr = g_SoilFertilityManager
            if not mgr or not mgr.soilSystem or not mgr.settings.enabled then return end
            if not weederSelf.isServer then return end

            local spec = weederSelf.spec_weeder
            if not spec or not spec.workAreaParameters then return end

            -- Two independent effects, each gated by its own setting:
            --   weedPressure                              -> mechanical weed removal (existing)
            --   compactionEnabled + isGrasslandWeeder     -> grassland compaction relief (#680).
            -- A grassland weeder/aerator works the sward WITHOUT destroying it, so it can ease
            -- pasture compaction without a reseed - the gap regular subsoilers can't fill (they
            -- kill the grass). Deep flagged sward-lifters get full relief; generic ones partial.
            local doWeed   = mgr.settings.weedPressure
            local doRelief = mgr.settings.compactionEnabled and SoilConstants.COMPACTION
                             and spec.isGrasslandWeeder == true
            if not doWeed and not doRelief then return end

            -- Confirm weeder ACTUALLY changed terrain (lastChangedArea).
            local statsArea = spec.workAreaParameters.lastChangedArea
            if not statsArea or statsArea <= 0 then return end

            -- Convert density-map pixels → hectares.
            if not g_currentMission or type(g_currentMission.getFruitPixelsToSqm) ~= "function" then return end
            local areaHa = MathUtil.areaToHa(statsArea, g_currentMission:getFruitPixelsToSqm())
            if areaHa <= 0 then return end

            local x, _, z = getWorldTranslation(weederSelf.rootNode)
            local success, errorMsg = pcall(function()
                local farmlandId = hookMgrRef:getFieldIdAtWorldPosition(x, z)
                SoilLogger.debug("[WeederHook] pos=(%.1f,%.1f) farmlandId=%s grassland=%s",
                    x, z, tostring(farmlandId), tostring(spec.isGrasslandWeeder))
                if farmlandId and farmlandId > 0 then
                    hookMgrRef:_recordTillagePoint(weederSelf, x, z, farmlandId)
                    if doWeed then
                        -- #1210: "weeder": works inside a living crop, buries no residue.
                        mgr.soilSystem:onCultivation(farmlandId, areaHa, nil, nil, nil, "weeder")
                        SoilLogger.debug("[WeederHook] Field %d: mechanical weed removal applied", farmlandId)
                    end
                    if doRelief then
                        -- One pass clears every 2 m pixel under the work areas (2026-10-15).
                        local relieved = 0
                        for _, quad in ipairs(hookMgrRef:_activeWorkAreaQuads(weederSelf)) do
                            relieved = relieved + mgr.soilSystem:relieveCompactionInQuad(quad)
                        end
                        SoilLogger.debug("[WeederHook] Field %d: grassland compaction relief, pixels=%d",
                            farmlandId, relieved)
                    end
                end
            end)

            if not success then
                SoilLogger.error("Weeder hook failed: %s", tostring(errorMsg))
            end
        end
    )
    self:register(Weeder, "onEndWorkAreaProcessing", original, "Weeder.onEndWorkAreaProcessing")
    SoilLogger.info("[OK] Weeder hook (mechanical weed removal) installed successfully (via onEndWorkAreaProcessing)")
    return true
end

-- =========================================================
-- HOOK 6b: Strip-till / Ridge tiller (RidgeTiller.processRidgeTillerArea)
-- =========================================================
-- The RidgeTiller specialization (RIDGEFORMER work area type) is completely
-- separate from Cultivator.processCultivatorArea.  Implements such as the
-- Orthman Strip Till use this path and were previously invisible to SF.
--
-- Strip-till effects are a distinct middle tier between cultivation and plowing:
--   Weeds:   partial reduction (only ~30% surface coverage)
--   Pests:   higher than cultivator (deep 6-8" knife disrupts soil larvae)
--   Disease: lower than cultivator (surface residue left in untilled zones)
--   pH:      no normalization (no soil-layer inversion)
--   OM:      small boost (subsurface incorporation in tilled strips only)
---@return boolean success
function HookManager:installRidgeTillerHook()
    -- RidgeTiller is an FS22 class that does not exist in FS25.
    -- FS25 uses Cultivator for all tillage work areas including strip-till.
    -- This hook is kept as a no-op to avoid log spam; strip-till effects
    -- are captured via the Cultivator hook (installPlowingHook) instead.
    SoilLogger.info("RidgeTiller hook skipped (FS22 class, not present in FS25)")
    return true
end

-- SF-75: soil-class seed-rate factor. Mirrors SpatialNutrients:textureWeight
-- probe order (getFieldSoilType, then getSoilType); neutral 1.0 when SCS absent.
function HookManager:_seedRateSoilFactor(fieldId)
    local tbl = SoilConstants.SEED_RATE_BY_SOIL
    if not tbl then return 1.0 end
    local csMgr = g_currentMission and g_currentMission.cropStressManager
    if not csMgr then return 1.0 end
    local soilClass
    local ok, a = pcall(function() return csMgr:getFieldSoilType(fieldId) end)
    if ok and type(a) == "string" then soilClass = a end
    if soilClass == nil then
        local ok2, b = pcall(function() return csMgr:getSoilType(fieldId) end)
        if ok2 and type(b) == "string" then soilClass = b end
    end
    if soilClass == nil then return 1.0 end
    return tbl[string.lower(soilClass)] or 1.0
end

-- =========================================================
-- HOOK 6: Sowing / planting (SowingMachine)
-- =========================================================
-- Clears field.lastCrop when seeds go in the ground so the HUD immediately
-- falls through to live FieldState detection instead of showing the stale
-- crop name from the previous harvest (fix for issue #123).
---@return boolean success True if hook installed successfully
function HookManager:installSowingHook()
    -- processSowingMachineArea has the same processingFunction closure bypass -
    -- hook onEndWorkAreaProcessing for dynamic dispatch instead.
    if not SowingMachine or type(SowingMachine.onEndWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("Could not install sowing hook - SowingMachine.onEndWorkAreaProcessing not available")
        return false
    end

    local hookMgrRef = self
    local original = SowingMachine.onEndWorkAreaProcessing

    -- SF-75: wrap original to scale seed usage by soil type BEFORE the drain.
    -- seedUsageScale is modified before the game code computes `usage`, then
    -- restored after the original returns. Neutral 1.0 = no-op (ships LOCKED).
    local seedRateWrapped = function(sowingSelf, dt, hasProcessed)
        local savedScale = nil
        local spec75 = sowingSelf.spec_sowingMachine
        if sowingSelf.isServer and spec75
           and g_SoilFertilityManager and g_SoilFertilityManager.settings
           and g_SoilFertilityManager.settings.enabled then
            local okPos, x75, _, z75 = pcall(getWorldTranslation, sowingSelf.rootNode)
            if okPos and x75 then
                local fid75 = hookMgrRef:getFieldIdAtWorldPosition(x75, z75)
                if fid75 and fid75 > 0 then
                    local soilFactor = hookMgrRef:_seedRateSoilFactor(fid75)
                    if soilFactor ~= 1.0 then
                        savedScale = spec75.seedUsageScale
                        spec75.seedUsageScale = savedScale * soilFactor
                    end
                end
            end
        end
        original(sowingSelf, dt, hasProcessed)
        if savedScale ~= nil and spec75 then
            spec75.seedUsageScale = savedScale
        end
    end

    SowingMachine.onEndWorkAreaProcessing = Utils.appendedFunction(
        seedRateWrapped,
        function(sowingSelf, dt, hasProcessed)
            -- Note: do NOT fast-exit on hasProcessed=false here.
            -- SowingMachine.onEndWorkAreaProcessing also ignores hasProcessed
            -- (it uses lastChangedArea as the real guard). On some ticks the
            -- work area activation can flicker, making hasProcessed=false while
            -- seeds are still going in the ground.
            if not sowingSelf.isServer then return end
            if not g_SoilFertilityManager or
               not g_SoilFertilityManager.soilSystem or
               not g_SoilFertilityManager.settings.enabled then
                return
            end

            -- Confirm seeds actually went in the ground this tick (mirrors game's own guard)
            local spec = sowingSelf.spec_sowingMachine
            if not spec or not spec.workAreaParameters then return end
            if (spec.workAreaParameters.lastChangedArea or 0) <= 0 then return end

            local ok, err = pcall(function()
                local x, _, z = getWorldTranslation(sowingSelf.rootNode)
                if not x then return end

                local fieldId = hookMgrRef:getFieldIdAtWorldPosition(x, z)
                SoilLogger.debug("[SowingHook] pos=(%.1f,%.1f) fieldId=%s crop=%s",
                    x, z, tostring(fieldId),
                    tostring(spec.workAreaParameters.seedsFruitType))
                if not fieldId or fieldId <= 0 then return end

                local statsArea = spec.workAreaParameters.lastStatsArea or spec.workAreaParameters.lastChangedArea or 0
                if statsArea <= 0 then return end
                if not g_currentMission or type(g_currentMission.getFruitPixelsToSqm) ~= "function" then return end
                local areaHa = MathUtil.areaToHa(statsArea, g_currentMission:getFruitPixelsToSqm())
                if areaHa <= 0 then return end
                hookMgrRef:_recordTillagePoint(sowingSelf, x, z, fieldId)
                local cropBiomass = sowingSelf._sfCropBiomass or 0
                -- #1211: the residue this tick cleared, taken only when seed went in (a
                -- combination tool's cultivator end hook takes it otherwise; once per tick).
                local residueHa = hookMgrRef:_takeResidueHa(sowingSelf)
                g_SoilFertilityManager.soilSystem:onSowing(fieldId, areaHa, spec.workAreaParameters.seedsFruitType, cropBiomass, residueHa)

                -- [SF-14 One Ground] Clear only the matching polygon-fruit
                -- receipts at the exact sowing work-area coordinates. A machine
                -- root position is not crop-cycle identity; an unprovable polygon
                -- leaves unrelated frozen receipts untouched.
                local zy = g_SoilFertilityManager.zoneYield
                if zy and type(zy.onSowingWorkArea) == "function"
                   and sowingSelf.spec_workArea and sowingSelf.spec_workArea.workAreas then
                    for _, wa in ipairs(sowingSelf.spec_workArea.workAreas) do
                        pcall(function() zy:onSowingWorkArea(wa) end)
                    end
                end
            end)

            if not ok then
                SoilLogger.error("Sowing hook failed: %s", tostring(err))
            end
        end
    )
    self:register(SowingMachine, "onEndWorkAreaProcessing", original, "SowingMachine.onEndWorkAreaProcessing")
    SoilLogger.info("[OK] Sowing hook installed (via SowingMachine.onEndWorkAreaProcessing)")
    return true
end

-- =========================================================
-- HOOK 7a: Early FillUnit.onPostLoad hook (installed before vehicles load)
-- =========================================================
-- Must run as prependedFunction so custom types are in supportedFillTypes BEFORE
-- vanilla's onPostLoad restores the saved fill level.  Called from
-- SoilFertilitySystem.new() so it is installed inside Mission00.load (prepend),
-- guaranteeing it fires for every vehicle the game loads from the savegame.
function HookManager:installFillUnitHookEarly()
    if self._fillUnitOnPostLoadHooked then return true end
    if not FillUnit or type(FillUnit.onPostLoad) ~= "function" then
        SoilLogger.warning("FillUnit early hook: FillUnit.onPostLoad not available - skipping")
        return false
    end

    local solidNames         = {"UREA", "AN", "AMS", "MAP", "DAP", "POTASH", "POLIFOSKA",
                                 "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE", "GYPSUM", "LIME"}
    local liquidNames        = {"UAN32", "UAN28", "ANHYDROUS", "STARTER", "LIQUIDLIME", "INSECTICIDE", "FUNGICIDE", "PROPICONAZOLE", "AZOXYSTROBIN", "BOSCALID", "MANCOZEB", "METALAXYL", "TEBUCONAZOLE", "SULFUR", "COPPER_HYDROXIDE",
                                "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH"}
    -- CD-12: prepended hook -- blends must exist BEFORE vanilla save restore, or a saved
    -- tank holding one resolves to nothing on load.
    SoilBlends.appendNames(liquidNames)
    -- Organic dry types also work in manure spreaders (MANURE fill-unit base)
    local manureCompatNames  = {"COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE"}
    -- GYPSUM is physically applied the same way as lime; inject it into dedicated lime spreaders
    local limeCompatNames    = {"GYPSUM"}
    local hookMgrRef = self

    local original = FillUnit.onPostLoad
    FillUnit.onPostLoad = Utils.prependedFunction(original, function(vehicleSelf)
        -- RSF-F196 V12c: a vehicle loading after installAll carries raw copies of its
        -- type's functions (Vehicle.lua:486, before this event at :905). Give it
        -- exactly one owned-layer wrapper per installed layer; a copy that already
        -- IS a layer wrapper (its type was patched first) gets nothing.
        hookMgrRef:ensureOwnedLayers(vehicleSelf)
        local fm = g_fillTypeManager
        if not fm then return end
        local fertIdx    = fm:getFillTypeIndexByName("FERTILIZER")
        local liqFertIdx = fm:getFillTypeIndexByName("LIQUIDFERTILIZER")
        local manureIdx  = fm:getFillTypeIndexByName("MANURE")
        local limeIdx    = fm:getFillTypeIndexByName("LIME")
        local spec = vehicleSelf.spec_fillUnit
        if not spec or not spec.fillUnits then return end
        for _, fu in pairs(spec.fillUnits) do
            if fu.supportedFillTypes then
                local addSolid  = fertIdx    and fu.supportedFillTypes[fertIdx]
                local addLiquid = liqFertIdx and fu.supportedFillTypes[liqFertIdx]
                local addManure = manureIdx  and fu.supportedFillTypes[manureIdx]
                local addLime   = limeIdx    and fu.supportedFillTypes[limeIdx]
                if addSolid then
                    for _, name in ipairs(solidNames) do
                        local idx = fm:getFillTypeIndexByName(name)
                        if idx then fu.supportedFillTypes[idx] = true end
                    end
                end
                if addLiquid then
                    for _, name in ipairs(liquidNames) do
                        local idx = fm:getFillTypeIndexByName(name)
                        if idx then fu.supportedFillTypes[idx] = true end
                    end
                end
                if addManure then
                    for _, name in ipairs(manureCompatNames) do
                        local idx = fm:getFillTypeIndexByName(name)
                        if idx then fu.supportedFillTypes[idx] = true end
                    end
                end
                if addLime then
                    for _, name in ipairs(limeCompatNames) do
                        local idx = fm:getFillTypeIndexByName(name)
                        if idx then fu.supportedFillTypes[idx] = true end
                    end
                end
                -- Category-based expansion: also accept any fill type in the fertilizer/liquid
                -- categories (safety net for fill types added to fillTypes.xml but not solidNames)
                if addSolid then
                    local ok, catTypes = pcall(function()
                        return fm:getFillTypesByCategoryNames("fertilizer")
                    end)
                    if ok and catTypes then
                        for _, ft in pairs(catTypes) do
                            if ft then fu.supportedFillTypes[ft] = true end
                        end
                    end
                end
                if addLiquid then
                    local ok, catTypes = pcall(function()
                        return fm:getFillTypesByCategoryNames("liquidFertilizer")
                    end)
                    if ok and catTypes then
                        for _, ft in pairs(catTypes) do
                            if ft then fu.supportedFillTypes[ft] = true end
                        end
                    end
                end
            end
        end
    end)

    self:register(FillUnit, "onPostLoad", original, "FillUnit.onPostLoad (early)")
    self._fillUnitOnPostLoadHooked = true
    SoilLogger.info("[OK] FillUnit early hook installed - custom fill types injected before vanilla save restore")
    return true
end

-- =========================================================
-- HOOK 7: Patch vehicle fill units to accept custom types
-- =========================================================
-- Vanilla spreaders/sprayers have fillUnit#fillTypes="FERTILIZER" or "LIQUIDFERTILIZER".
-- FS25 resolves these by NAME at parse time, yielding only the single vanilla type index.
-- Our fillTypes.xml extends those categories, but category extension only helps vehicles
-- that use fillTypeCategories="..." (category lookup), not fillTypes="..." (name lookup).
-- Therefore vanilla equipment never gets DAP/UREA/etc added to their supportedFillTypes.
--
-- Fix: hook FillUnit.onPostLoad to inject our custom fill type indices into any fill unit
-- that already accepts the corresponding vanilla base type (FERTILIZER or LIQUIDFERTILIZER).
-- This runs on every vehicle after its fill unit data is fully parsed, covering all
-- vanilla spreaders, sprayers, and any mod equipment using the standard category names.
--
-- Additionally, after the hook is installed, all vehicles already in memory are patched
-- retroactively. This covers the save/load scenario where FillUnit.onPostLoad fires during
-- Mission00.load - well before our deferred hook installation - leaving saved sprayers
-- unable to accept custom fill types until a new one is bought from the shop.
---@return boolean success
function HookManager:installFillUnitHook()
    if not FillUnit or type(FillUnit.onPostLoad) ~= "function" then
        SoilLogger.warning("Could not install FillUnit hook - FillUnit.onPostLoad not available")
        return false
    end

    -- Resolve fill type indices once at install time (used by hook closure + retroactive patch)
    local fm = g_fillTypeManager
    if not fm then
        SoilLogger.warning("FillUnit hook: g_fillTypeManager not available")
        return false
    end

    local fertIndex    = fm:getFillTypeIndexByName("FERTILIZER")
    local liqFertIndex = fm:getFillTypeIndexByName("LIQUIDFERTILIZER")
    if not fertIndex and not liqFertIndex then
        SoilLogger.warning("FillUnit hook: base fertilizer fill types not registered")
        return false
    end

    -- Vanilla MANURE base: enables organic dry products in manure spreaders.
    -- Manure spreaders support MANURE but not FERTILIZER, so BIOSOLIDS and
    -- CHICKEN_MANURE (organic dry products) were accepted by trailers (which
    -- support both) but rejected by dedicated spreaders (MANURE-only fill unit).
    local manureIndex = fm:getFillTypeIndexByName("MANURE")
    local limeIndex   = fm:getFillTypeIndexByName("LIME")

    local solidNames  = {"UREA", "AN", "AMS", "MAP", "DAP", "POTASH", "POLIFOSKA",
                          "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE", "GYPSUM", "LIME"}
    local liquidNames = {"UAN32", "UAN28", "ANHYDROUS", "STARTER", "LIQUIDLIME", "INSECTICIDE", "FUNGICIDE", "PROPICONAZOLE", "AZOXYSTROBIN", "BOSCALID", "MANCOZEB", "METALAXYL", "TEBUCONAZOLE", "SULFUR", "COPPER_HYDROXIDE",
                         "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH"}
    -- CD-12. NOT the same hook as installFillUnitHookEarly: this later one has a category
    -- safety net the early one lacks, so both need feeding.
    SoilBlends.appendNames(liquidNames)
    -- Organic dry types also work in manure spreaders (MANURE fill-unit base).
    local manureCompatNames = {"COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE"}
    -- GYPSUM is physically applied the same way as lime; inject into dedicated lime spreaders.
    local limeCompatNames   = {"GYPSUM"}
    -- Store for deferred re-patch (dedi server timing fix)
    self._fuSolidNames  = solidNames
    self._fuLiquidNames = liquidNames
    self._fuManureCompatNames = manureCompatNames
    self._fuLimeCompatNames   = limeCompatNames
    self._fuFertIndex    = fertIndex
    self._fuLiqFertIndex = liqFertIndex
    self._fuManureIndex  = manureIndex
    self._fuLimeIndex    = limeIndex
    self._fuFm           = fm

    local solidIndices        = {}
    local liquidIndices       = {}
    local manureCompatIndices = {}
    local limeCompatIndices   = {}
    for _, name in ipairs(solidNames) do
        local idx = fm:getFillTypeIndexByName(name)
        if idx then table.insert(solidIndices, idx) end
    end
    for _, name in ipairs(liquidNames) do
        local idx = fm:getFillTypeIndexByName(name)
        if idx then table.insert(liquidIndices, idx) end
    end
    for _, name in ipairs(manureCompatNames) do
        local idx = fm:getFillTypeIndexByName(name)
        if idx then table.insert(manureCompatIndices, idx) end
    end
    for _, name in ipairs(limeCompatNames) do
        local idx = fm:getFillTypeIndexByName(name)
        if idx then table.insert(limeCompatIndices, idx) end
    end

    -- Category-based indices: safety net for fill types in our fillTypes.xml not yet in solidNames
    local categoryFertIndices    = {}
    local categoryLiqFertIndices = {}
    local ok1, catFert = pcall(function() return fm:getFillTypesByCategoryNames("fertilizer") end)
    if ok1 and catFert then
        for _, ft in pairs(catFert) do
            if ft then table.insert(categoryFertIndices, type(ft) == "table" and ft.index or ft) end
        end
    end
    local ok2, catLiq = pcall(function() return fm:getFillTypesByCategoryNames("liquidFertilizer") end)
    if ok2 and catLiq then
        for _, ft in pairs(catLiq) do
            if ft then table.insert(categoryLiqFertIndices, type(ft) == "table" and ft.index or ft) end
        end
    end
    if #categoryFertIndices > 0 or #categoryLiqFertIndices > 0 then
        SoilLogger.info("FillUnit hook: detected %d solid + %d liquid category fill types (third-party support)",
            #categoryFertIndices, #categoryLiqFertIndices)
    end

    -- Shared helper: inject custom fill type indices into one vehicle's fill units
    local function patchVehicleFillUnits(vehicleSelf)
        local spec = vehicleSelf.spec_fillUnit
        if not spec or not spec.fillUnits then return end
        for _, fillUnit in pairs(spec.fillUnits) do
            if fillUnit.supportedFillTypes then
                local addSolid  = fertIndex    and fillUnit.supportedFillTypes[fertIndex]
                local addLiquid = liqFertIndex and fillUnit.supportedFillTypes[liqFertIndex]
                -- Manure spreaders support MANURE; enable organic dry types for them too
                local addManure = manureIndex  and fillUnit.supportedFillTypes[manureIndex]
                -- Dedicated lime spreaders support LIME; enable GYPSUM for them too
                local addLime   = limeIndex    and fillUnit.supportedFillTypes[limeIndex]
                if addSolid then
                    for _, idx in ipairs(solidIndices) do
                        fillUnit.supportedFillTypes[idx] = true
                    end
                end
                if addLiquid then
                    for _, idx in ipairs(liquidIndices) do
                        fillUnit.supportedFillTypes[idx] = true
                    end
                end
                if addManure then
                    for _, idx in ipairs(manureCompatIndices) do
                        fillUnit.supportedFillTypes[idx] = true
                    end
                end
                if addLime then
                    for _, idx in ipairs(limeCompatIndices) do
                        fillUnit.supportedFillTypes[idx] = true
                    end
                end
                -- Category-based expansion: safety net for our own fill types not in solidNames
                if addSolid then
                    for _, idx in ipairs(categoryFertIndices) do
                        fillUnit.supportedFillTypes[idx] = true
                    end
                end
                if addLiquid then
                    for _, idx in ipairs(categoryLiqFertIndices) do
                        fillUnit.supportedFillTypes[idx] = true
                    end
                end
            end
        end
    end

    -- Only hook FillUnit.onPostLoad if the early hook wasn't already installed.
    -- installFillUnitHookEarly() runs before vehicles load (from SoilFertilitySystem.new),
    -- which is the only way to ensure custom types are in supportedFillTypes BEFORE
    -- vanilla's onPostLoad tries to restore the saved fill level.
    if not self._fillUnitOnPostLoadHooked then
        local original = FillUnit.onPostLoad
        FillUnit.onPostLoad = Utils.prependedFunction(
            original,
            function(vehicleSelf, savegame)
                patchVehicleFillUnits(vehicleSelf)
            end
        )
        self:register(FillUnit, "onPostLoad", original, "FillUnit.onPostLoad")
        self._fillUnitOnPostLoadHooked = true
        SoilLogger.info("[OK] FillUnit hook installed - custom types injected into compatible vehicles")
    else
        SoilLogger.info("[OK] FillUnit.onPostLoad already hooked by early install - skipping duplicate")
    end

    -- Build customToBase: custom fill type index → vanilla base type index.
    -- Used by getFillUnitSupportsFillType hook below.
    local customToBase   = {}
    local customToManure = {}  -- organic dry types that also fit in MANURE-based fill units
    local customToLime   = {}  -- lime-compatible types (GYPSUM) that fit in LIME-based fill units
    if fertIndex then
        for _, idx in ipairs(solidIndices) do
            customToBase[idx] = fertIndex
        end
    end
    if liqFertIndex then
        for _, idx in ipairs(liquidIndices) do
            customToBase[idx] = liqFertIndex
        end
    end
    if manureIndex then
        for _, idx in ipairs(manureCompatIndices) do
            customToManure[idx] = manureIndex
        end
    end
    if limeIndex then
        for _, idx in ipairs(limeCompatIndices) do
            customToLime[idx] = limeIndex
        end
    end

    -- Hook getFillUnitSupportsFillType so Dischargeable:dischargeToObject (vehicle-to-vehicle
    -- auger wagon → spreader, tanker → sprayer, etc.) passes the fill type check for our
    -- custom types. Patching supportedFillTypes covers the table lookup, but some FS25
    -- versions / specializations call this method via a C++ fast-path that bypasses the Lua
    -- table. Wrapping the method directly is the belt-and-suspenders fix.
    --
    -- Logic: if the vehicle supports the corresponding vanilla base type (FERTILIZER or
    -- LIQUIDFERTILIZER or MANURE or LIME), it also supports the matching custom type.
    if FillUnit.getFillUnitSupportsFillType then
        local origGetSupports = FillUnit.getFillUnitSupportsFillType
        FillUnit.getFillUnitSupportsFillType = function(vehicleSelf, fillUnitIndex, fillType)
            -- Short-circuit: original already knows about this type (vanilla or already patched table)
            if origGetSupports(vehicleSelf, fillUnitIndex, fillType) then
                return true
            end
            -- Custom type? Check against FERTILIZER/LIQUIDFERTILIZER base type.
            local baseType = customToBase[fillType]
            if baseType and origGetSupports(vehicleSelf, fillUnitIndex, baseType) then
                return true
            end
            -- Organic dry types (BIOSOLIDS, CHICKEN_MANURE) also fit MANURE-based fill units.
            local manureBase = customToManure[fillType]
            if manureBase and origGetSupports(vehicleSelf, fillUnitIndex, manureBase) then
                return true
            end
            -- GYPSUM fits LIME-based fill units (dedicated lime spreaders).
            local limeBase = customToLime[fillType]
            if limeBase and origGetSupports(vehicleSelf, fillUnitIndex, limeBase) then
                return true
            end
            -- Category-based fallback: support any fill type in the "fertilizer" /
            -- "liquidFertilizer" category for vehicles that already accept the vanilla
            -- base type. Safety net for our own fill types not in the hardcoded lists.
            if fertIndex and origGetSupports(vehicleSelf, fillUnitIndex, fertIndex) then
                local ok, inCat = pcall(function()
                    return fm:getIsFillTypeInCategory(fillType, "fertilizer")
                end)
                if ok and inCat then return true end
            end
            if liqFertIndex and origGetSupports(vehicleSelf, fillUnitIndex, liqFertIndex) then
                local ok, inCat = pcall(function()
                    return fm:getIsFillTypeInCategory(fillType, "liquidFertilizer")
                end)
                if ok and inCat then return true end
            end
            return false
        end
        self:register(FillUnit, "getFillUnitSupportsFillType", origGetSupports, "FillUnit.getFillUnitSupportsFillType")
        SoilLogger.info("[OK] getFillUnitSupportsFillType hook installed - vehicle-to-vehicle transfer enabled")
    else
        SoilLogger.warning("FillUnit.getFillUnitSupportsFillType not available - skipping transfer hook")
    end

    -- Retroactively patch all vehicles already in memory.
    -- On save/load, FillUnit.onPostLoad fires during Mission00.load (before our deferred
    -- hook installation runs), so saved sprayers miss the injection entirely. Patching them
    -- here ensures they accept custom fill types without needing a shop purchase.
    -- NOTE: In FS25, vehicles are stored in g_currentMission.vehicleSystem.vehicles,
    --       not g_currentMission.vehicles (which does not exist).
    local vehicleSystem = g_currentMission and g_currentMission.vehicleSystem
    if vehicleSystem and vehicleSystem.vehicles then
        local patched = 0
        for _, vehicle in pairs(vehicleSystem.vehicles) do
            patchVehicleFillUnits(vehicle)
            patched = patched + 1
        end
        if patched > 0 then
            SoilLogger.info("Retroactively patched %d existing vehicles with custom fill types", patched)
        end
    end

    return true
end

-- =========================================================
-- DEFERRED FILL UNIT RE-PATCH (dedicated server timing fix)
-- =========================================================
-- On dedicated servers, fill types from fillTypes.xml may not be registered in
-- g_fillTypeManager at the time installFillUnitHook runs (inside loadMission00Finished).
-- This results in empty solidIndices/liquidIndices and a no-op retroactive patch.
-- SoilFertilityManager:_updateDeferredInit() calls this every tick until it returns
-- true, to re-resolve indices and re-patch vehicles once fill types are available.
--
-- The RETURN VALUE is half of that caller's completion test, so it has to mean
-- something: false is "not done, call me again", true is "indices resolved and
-- vehicles patched". It is not a success/failure report about the mod. The caller
-- previously ignored it entirely and keyed completion on _sprayTypesComplete alone,
-- which is how the deferred init could consider itself finished while this function
-- had never once succeeded.
function HookManager:reapplyFillUnitPatch()
    -- EVERY warning in this function is one-shot, and that is load-bearing rather than
    -- tidiness. Before this PR the deferred loop reached here exactly once per load, so
    -- an unguarded warning could not repeat. The loop now runs every tick until the work
    -- actually completes, which is the point of the fix, and that turns each unguarded
    -- warning into one line PER FRAME for as long as the condition holds. On a dedicated
    -- server with late fill types, which is #431 and the whole reason this retry exists,
    -- that is thousands of identical lines burying the give-up message that carries the
    -- real diagnostics. The frequency of these messages must not change just because the
    -- call frequency did.
    local fm = self._fuFm or g_fillTypeManager
    if not fm then
        if not self._loggedFuNoFillTypeManager then
            self._loggedFuNoFillTypeManager = true
            SoilLogger.warning("[DeferredInit] reapplyFillUnitPatch skipped: g_fillTypeManager not available")
        end
        return false
    end

    local fertIdx    = self._fuFertIndex    or fm:getFillTypeIndexByName("FERTILIZER")
    local liqFertIdx = self._fuLiqFertIndex or fm:getFillTypeIndexByName("LIQUIDFERTILIZER")
    local manureIdx  = self._fuManureIndex  or fm:getFillTypeIndexByName("MANURE")
    local limeIdx    = self._fuLimeIndex    or fm:getFillTypeIndexByName("LIME")

    -- NOT `self._fuSolidNames or {}`. That substitution is why this function used to
    -- report a diagnosis it had never made.
    --
    -- _fuSolidNames is assigned from a 13-name literal in installFillUnitHook, so once
    -- that has run it is never legitimately empty. Before it runs the field is nil, the
    -- `or {}` made the loop body execute zero times, and `found` stayed 0 with
    -- missingNames empty. The `found == 0` test below then announced "custom fill types
    -- still unavailable (missing: )" with nothing after the colon, which is zero names
    -- CHECKED being reported as zero names FOUND.
    --
    -- Those are different facts and only one of them is a problem. Returning early here
    -- keeps the `found == 0` branch meaning what it says: we looked, and nothing we
    -- expected was registered.
    if self._fuSolidNames == nil then
        if not self._loggedFuHookPending then
            self._loggedFuHookPending = true
            SoilLogger.debug("[DeferredInit] reapplyFillUnitPatch: installFillUnitHook has not run yet, so there is nothing to re-patch (this is normal during load)")
        end
        return false
    end

    local solidIdxs, liquidIdxs, manureIdxs, limeIdxs = {}, {}, {}, {}
    local found, missing = 0, 0
    local missingNames = {}
    for _, name in ipairs(self._fuSolidNames) do
        local idx = fm:getFillTypeIndexByName(name)
        if idx then table.insert(solidIdxs, idx); found = found + 1
        else missing = missing + 1; table.insert(missingNames, name) end
    end
    for _, name in ipairs(self._fuLiquidNames or {}) do
        local idx = fm:getFillTypeIndexByName(name)
        if idx then table.insert(liquidIdxs, idx) end
    end
    for _, name in ipairs(self._fuManureCompatNames or {}) do
        local idx = fm:getFillTypeIndexByName(name)
        if idx then table.insert(manureIdxs, idx) end
    end
    for _, name in ipairs(self._fuLimeCompatNames or {}) do
        local idx = fm:getFillTypeIndexByName(name)
        if idx then table.insert(limeIdxs, idx) end
    end

    if found == 0 then
        -- A plain one-shot, deliberately, after trying to be cleverer than this.
        --
        -- The first attempt keyed the guard on the missing SET, so that a shrinking set
        -- could speak again while an unchanging one stayed quiet. The bar proved that
        -- state is unreachable: this branch runs only when `found == 0`, meaning NOTHING
        -- in _fuSolidNames resolved, so missingNames is always the complete list. The
        -- moment a single name resolves, found is non-zero and this warning is not
        -- reached at all. There is exactly one possible set here, and keying on it was
        -- sophistication that could never fire.
        if not self._loggedFuAllMissing then
            self._loggedFuAllMissing = true
            SoilLogger.warning("[DeferredInit] reapplyFillUnitPatch: custom fill types still unavailable (missing: %s)", table.concat(missingNames, ", "))
        end
        return false  -- still not available
    end

    local vehicleSystem = g_currentMission and g_currentMission.vehicleSystem
    if not vehicleSystem or not vehicleSystem.vehicles then
        if not self._loggedFuNoVehicles then
            self._loggedFuNoVehicles = true
            SoilLogger.warning("[DeferredInit] reapplyFillUnitPatch skipped: no vehicleSystem.vehicles")
        end
        return false
    end

    local patched = 0
    local skipped = 0
    for _, vehicle in pairs(vehicleSystem.vehicles) do
        local spec = vehicle.spec_fillUnit
        if spec and spec.fillUnits then
            local vehiclePatched = false
            for _, fillUnit in pairs(spec.fillUnits) do
                if fillUnit.supportedFillTypes then
                    local addSolid  = fertIdx    and fillUnit.supportedFillTypes[fertIdx]
                    local addLiquid = liqFertIdx and fillUnit.supportedFillTypes[liqFertIdx]
                    local addManure = manureIdx  and fillUnit.supportedFillTypes[manureIdx]
                    local addLime   = limeIdx    and fillUnit.supportedFillTypes[limeIdx]
                    if addSolid  then for _, idx in ipairs(solidIdxs)  do fillUnit.supportedFillTypes[idx] = true end end
                    if addLiquid then for _, idx in ipairs(liquidIdxs) do fillUnit.supportedFillTypes[idx] = true end end
                    if addManure then for _, idx in ipairs(manureIdxs) do fillUnit.supportedFillTypes[idx] = true end end
                    if addLime   then for _, idx in ipairs(limeIdxs)   do fillUnit.supportedFillTypes[idx] = true end end
                    if addSolid or addLiquid or addManure or addLime then
                        vehiclePatched = true
                    end
                end
            end
            if vehiclePatched then patched = patched + 1
            else skipped = skipped + 1 end
        else
            skipped = skipped + 1
        end
    end

    if patched > 0 then
        if not self._loggedFillUnitRepatch then
            self._loggedFillUnitRepatch = true
            SoilLogger.info("[DeferredInit] Deferred fill unit re-patch: %d vehicles patched, %d skipped (no eligible fill unit) (%d types found)", patched, skipped, found)
        end
    elseif not self._loggedFillUnitRepatchEmpty then
        self._loggedFillUnitRepatchEmpty = true
        SoilLogger.warning("[DeferredInit] Deferred fill unit re-patch: 0 vehicles patched (%d skipped - none had eligible fill units) (%d types found)", skipped, found)
    end
    return true
end

-- =========================================================
-- HOOK: Inject custom fill types into placeable silos / storage bins  (#605)
-- =========================================================
-- Placeable silos (PlaceableSilo spec) accept fill types via three independent
-- gates, each resolved from XML as EITHER #fillTypeCategories OR #fillTypes (names):
--   * Storage.fillTypes          - the capacity holder (one per spec.storages entry)
--   * UnloadTrigger.fillTypes    - gate for discharging INTO the silo from a spreader/trailer
--   * LoadTrigger.fillTypes      - gate for loading OUT of the silo into equipment
-- Storage/triggers that list base types by NAME (e.g. fillTypes="FERTILIZER LIME")
-- never see our fillTypeCategory extension, so SF types are rejected. This hook
-- injects our custom indices into any storage/trigger that already accepts the
-- corresponding base type (FERTILIZER / LIME / MANURE / LIQUIDFERTILIZER), so bulk
-- bins from third-party mods accept SF products automatically - no manual config.
--
-- Injection runs appended to PlaceableSilo.onLoad, i.e. AFTER storages/triggers are
-- parsed but BEFORE onFinalizePlacement aggregates storages into the station's
-- supportedFillTypes. Augmenting Storage.fillTypes first means the game builds the
-- station aggregate (the discharge-allow gate) with our types included - no need to
-- poke redacted station internals on the normal path.

-- SF custom fill types grouped by the vanilla base type a bin must already accept.
HookManager.SILO_GROUPS = {
    { base = "FERTILIZER",       names = { "UREA", "AN", "AMS", "MAP", "DAP", "POTASH", "POLIFOSKA" } },
    { base = "LIME",             names = { "GYPSUM" } },
    { base = "MANURE",           names = { "COMPOST", "BIOSOLIDS", "CHICKEN_MANURE", "PELLETIZED_MANURE" } },
    { base = "LIQUIDFERTILIZER", names = { "UAN32", "UAN28", "ANHYDROUS", "STARTER",
                                           "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH",
                                           "INSECTICIDE", "FUNGICIDE", "PROPICONAZOLE", "AZOXYSTROBIN", "BOSCALID", "MANCOZEB", "METALAXYL", "TEBUCONAZOLE", "SULFUR", "COPPER_HYDROXIDE", "LIQUIDLIME" } },
}

-- CD-12: the 28 tank mixes are liquid-fertilizer-based like their partners. Found by base
-- name rather than index so reordering the groups above cannot silently drop them.
for _, group in ipairs(HookManager.SILO_GROUPS) do
    if group.base == "LIQUIDFERTILIZER" then SoilBlends.appendNames(group.names) end
end

-- Resolve SILO_GROUPS names → { baseIdx, idxList } once (cached; re-resolves while empty
-- to cover dedicated-server timing where fill types aren't registered yet at first call).
function HookManager:getResolvedSiloGroups()
    if self._siloGroupsResolved then return self._siloGroupsResolved end
    local fm = g_fillTypeManager
    if not fm then return nil end
    local resolved = {}
    local total = 0
    for _, group in ipairs(HookManager.SILO_GROUPS) do
        local baseIdx = fm:getFillTypeIndexByName(group.base)
        local idxList = {}
        for _, name in ipairs(group.names) do
            local idx = fm:getFillTypeIndexByName(name)
            if idx then table.insert(idxList, idx); total = total + 1 end
        end
        if baseIdx and #idxList > 0 then
            table.insert(resolved, { baseIdx = baseIdx, idxList = idxList })
        end
    end
    if total == 0 then return nil end  -- types not registered yet; try again next call
    self._siloGroupsResolved = resolved
    return resolved
end

-- Add the custom indices of every group whose base type the storage already holds.
-- Seeds fillLevels / sync / publish tables so getFreeCapacity() doesn't return 0
-- (Storage:getFreeCapacity returns 0 for any fillType missing from fillLevels).
function HookManager.injectStorage(storage, groups)
    if not storage or not storage.fillTypes then return end
    local changed = false
    for _, group in ipairs(groups) do
        if storage.fillTypes[group.baseIdx] then
            for _, idx in ipairs(group.idxList) do
                if not storage.fillTypes[idx] then
                    storage.fillTypes[idx] = true
                    if storage.fillLevels then storage.fillLevels[idx] = storage.fillLevels[idx] or 0 end
                    if storage.fillLevelsLastSynced then storage.fillLevelsLastSynced[idx] = storage.fillLevelsLastSynced[idx] or 0 end
                    if storage.fillLevelsLastPublished then storage.fillLevelsLastPublished[idx] = storage.fillLevelsLastPublished[idx] or 0 end
                    if storage.sortedFillTypes then table.insert(storage.sortedFillTypes, idx) end
                    changed = true
                end
            end
        end
    end
    if changed and storage.sortedFillTypes then table.sort(storage.sortedFillTypes) end
end

-- Add custom indices to a trigger's fillTypes set when it already holds the base type.
-- A nil fillTypes means "accepts everything" - nothing to do.
function HookManager.injectTriggerFillTypes(triggerFillTypes, groups)
    if not triggerFillTypes then return end
    for _, group in ipairs(groups) do
        if triggerFillTypes[group.baseIdx] then
            for _, idx in ipairs(group.idxList) do
                triggerFillTypes[idx] = true
            end
        end
    end
end

-- Defensive station-aggregate patch (retroactive path only - silos already finalized).
-- Copies the base type's existing value so we preserve whatever shape the table uses
-- (boolean set vs. descriptor map). Membership is what the allow-checks read.
function HookManager.injectStationAggregate(station, groups)
    if not station then return end
    for _, tableName in ipairs({ "supportedFillTypes", "acceptedFillTypes" }) do
        local tbl = station[tableName]
        if type(tbl) == "table" then
            for _, group in ipairs(groups) do
                local baseVal = tbl[group.baseIdx]
                if baseVal ~= nil then
                    for _, idx in ipairs(group.idxList) do
                        if tbl[idx] == nil then tbl[idx] = baseVal end
                    end
                end
            end
        end
    end
end

-- Inject SF types into one silo placeable's storages and triggers (idempotent).
function HookManager:injectSiloFillTypes(placeable)
    if not placeable then return end
    local spec = placeable.spec_silo
    if not spec then return end
    local groups = self:getResolvedSiloGroups()
    if not groups then return end

    if spec.storages then
        for _, storage in ipairs(spec.storages) do
            HookManager.injectStorage(storage, groups)
        end
    end

    local us = spec.unloadingStation
    if us then
        if us.unloadTriggers then
            for _, trigger in ipairs(us.unloadTriggers) do
                HookManager.injectTriggerFillTypes(trigger.fillTypes, groups)
            end
        end
        HookManager.injectStationAggregate(us, groups)
    end

    local ls = spec.loadingStation
    if ls then
        if ls.loadTriggers then
            for _, trigger in ipairs(ls.loadTriggers) do
                HookManager.injectTriggerFillTypes(trigger.fillTypes, groups)
            end
        end
        HookManager.injectStationAggregate(ls, groups)
    end
end

-- Install the appended PlaceableSilo hooks. Installed early (from SoilFertilitySystem.new)
-- so they are in place before savegame silos load. Injection runs at two points, both
-- idempotent:
--   onLoad             - storage.fillTypes + trigger.fillTypes BEFORE savegame fill-level
--                        restore and stream sync, so saved SF levels and sortedFillTypes
--                        ordering stay consistent.
--   onFinalizePlacement - re-runs after the station's supportedFillTypes aggregate is built
--                        from storages, covering the discharge-allow gate for silos placed
--                        mid-game (where no installAll sweep follows).
---@return boolean success
function HookManager:installSiloFillTypeHook()
    if self._siloHooked then return true end
    if not PlaceableSilo or type(PlaceableSilo.onLoad) ~= "function" then
        SoilLogger.warning("Silo hook: PlaceableSilo.onLoad not available - skipping")
        return false
    end

    local hm = self
    local function safeInject(placeableSelf)
        local ok, err = pcall(function() hm:injectSiloFillTypes(placeableSelf) end)
        if not ok then
            SoilLogger.warning("Silo fill type injection failed: %s", tostring(err))
        end
    end

    local origOnLoad = PlaceableSilo.onLoad
    PlaceableSilo.onLoad = Utils.appendedFunction(origOnLoad, safeInject)
    self:register(PlaceableSilo, "onLoad", origOnLoad, "PlaceableSilo.onLoad")

    if type(PlaceableSilo.onFinalizePlacement) == "function" then
        local origFinalize = PlaceableSilo.onFinalizePlacement
        PlaceableSilo.onFinalizePlacement = Utils.appendedFunction(origFinalize, safeInject)
        self:register(PlaceableSilo, "onFinalizePlacement", origFinalize, "PlaceableSilo.onFinalizePlacement")
    end

    self._siloHooked = true
    SoilLogger.info("[OK] Silo fill type hook installed - SF types injected into compatible bulk storage")
    return true
end

-- Retroactively inject SF types into silos already loaded before the hook ran.
-- Covers any timing edge where a silo's onLoad fired before installSiloFillTypeHook.
-- Idempotent: re-running on an already-patched silo is a no-op.
---@return integer patchedCount
function HookManager:patchExistingSilos()
    local placeableSystem = g_currentMission and g_currentMission.placeableSystem
    local placeables = placeableSystem and placeableSystem.placeables
    if not placeables then return 0 end
    local patched = 0
    for _, placeable in pairs(placeables) do
        if placeable.spec_silo then
            local ok = pcall(function() self:injectSiloFillTypes(placeable) end)
            if ok then patched = patched + 1 end
        end
    end
    -- _updateDeferredInit calls this every tick until setup completes, so this line
    -- printed once per frame (#1098: 7,000 copies in one log). Log a count only when
    -- it differs from the last one logged, so a silo placed later still reports.
    if patched > 0 and patched ~= self._loggedSiloPatchCount then
        self._loggedSiloPatchCount = patched
        SoilLogger.info("Retroactively injected SF fill types into %d existing silo(s)", patched)
    end
    return patched
end

-- =========================================================
-- DEFERRED EFFECT TYPE REMAP REBUILD (dedi server timing fix)
-- =========================================================
-- The effect type hook captures its remap table by reference in a closure.
-- If fill types weren't in g_fillTypeManager at install time (dedi server),
-- the remap table is sparsely populated. Since it's a Lua table reference,
-- we can add missing entries directly - the closures automatically see them.
-- Called by SoilFertilityManager:_updateDeferredInit() alongside reapplyFillUnitPatch().
function HookManager:reapplyEffectTypeRemap()
    local remap = self._effectTypeRemap
    if not remap then return end

    local fm = g_fillTypeManager
    if not fm then return end

    local fertIdx = self._effectFertIdx or fm:getFillTypeIndexByName("FERTILIZER")
    local liqIdx  = self._effectLiqIdx  or fm:getFillTypeIndexByName("LIQUIDFERTILIZER")

    local added = 0
    if fertIdx and self._effectSolidNames then
        for _, name in ipairs(self._effectSolidNames) do
            local idx = fm:getFillTypeIndexByName(name)
            if idx and not remap[idx] then
                remap[idx] = fertIdx
                added = added + 1
            end
        end
    end
    if liqIdx and self._effectLiquidNames then
        for _, name in ipairs(self._effectLiquidNames) do
            local idx = fm:getFillTypeIndexByName(name)
            if idx and not remap[idx] then
                remap[idx] = liqIdx
                added = added + 1
            end
        end
    end

    if added > 0 then
        SoilLogger.info("[DeferredInit] Effect type remap rebuilt: %d fill types added (total entries: %d)", added, (function() local n=0; for _ in pairs(remap) do n=n+1 end; return n end)())
    end
end

-- =========================================================
-- HOOK 8: "BUY" refill mode for custom fill types (issue #125)
-- =========================================================
-- In FS25, when the player sets the sprayer refill mode to "BUY", the game is
-- supposed to charge money per liter consumed instead of depleting the tank.
-- This works for vanilla fill types (FERTILIZER, LIQUIDFERTILIZER) because they
-- are registered with a purchasable economy entry that the game's FillUnit system
-- can look up via g_fillTypeManager.
--
-- Our custom fill types (UREA, UAN32, DAP, etc.) ARE defined with pricePerLiter
-- in fillTypes.xml, but FS25's internal "BUY" purchase path only fires for fill
-- types whose economy entry is recognized by FillUnit:getIsAvailableForPurchase()
-- (or equivalent internal check). Custom mod fill types are not in that list, so
-- "BUY" mode silently falls back to normal depletion for our types.
--
-- Root cause: FS25's Sprayer specialization calls
--   FillUnit:addFillUnitFillLevel(fillUnitIndex, -delta, fillTypeIndex)
-- On vanilla types, FillUnit internally intercepts the negative delta when
-- purchase mode is active and handles the money transaction instead. For our
-- types, no such interception exists - the fill level just depletes as normal.
--
-- Fix: hook FillUnit.addFillUnitFillLevel. When:
--   1. The delta is negative (consumption, not filling)
--   2. The fill type is one of our custom purchasable types
--   3. AI is active on the vehicle AND the player has opted in via helper settings
--      (helperBuyFertilizer / helperSlurrySource==2 / helperManureSource==2)
-- → Charge the player pricePerLiter * |delta| and return 0 (no depletion).
--
-- Detection: per LUADOC Sprayer:getIsSprayerExternallyFilled, BUY mode is an
-- AI-only feature controlled by g_currentMission.missionInfo.helperBuyFertilizer
-- (and the slurry/manure equivalents). There are no per-vehicle spec fields for
-- this - checking spec_sprayer or fillUnit reloadState is incorrect.
---@return boolean success
function HookManager:installPurchaseRefillHook()
    -- RSF-F196: the FillUnit wrapper below needs the manager for catalogue identity.
    -- Captured explicitly, the way installSprayerAreaHook does, rather than leaning
    -- on `self` as an implicit upvalue from inside a function that has no self.
    local hookMgrRef = self
    if not FillUnit or type(FillUnit.addFillUnitFillLevel) ~= "function" then
        SoilLogger.warning("Purchase refill hook: FillUnit.addFillUnitFillLevel not available - skipping")
        return false
    end

    local fm = g_fillTypeManager
    if not fm then
        SoilLogger.warning("Purchase refill hook: g_fillTypeManager not available - skipping")
        return false
    end

    -- Build a lookup table: fillTypeIndex → pricePerLiter for all our custom types.
    -- Prices come from Constants (authoritative single source) and fall back to
    -- the fillTypes.xml economy values via FillTypeManager if a type isn't in Constants.
    -- RSF-F196 V12b/X1: ONE name population (HookManager.buildCustomNamePopulation)
    -- and ONE price source (HookManager.customPriceFor), both read by the one
    -- rebuild. The population used to be a second copy of the same list living
    -- beside a price table that lived only here, which is how identity and price
    -- could drift apart without anything failing, and how a product resolving
    -- after this install never got a price at all (X1: the rebuild now runs on
    -- every registration attempt).
    --
    -- customPrices[fillTypeIndex] = pricePerLiter, read here only to count and log
    -- what this install saw. The owned layer below does NOT capture it: every wrapper
    -- reads self.customFillTypePrices at CALL time (V12a's wrapper half, landed with
    -- V12c in #987), so a product priced after this install is billed too.
    self:rebuildCustomPriceMap()
    local customPrices = self.customFillTypePrices

    if not next(customPrices) then
        SoilLogger.warning("Purchase refill hook: no custom fill types with prices found yet - the layer installs anyway and reads the live map at call time (V12a)")
    end

    local count = 0
    for _ in pairs(customPrices) do count = count + 1 end

    -- Helper: check if a fill unit on a vehicle is in "BUY/auto-purchase" mode.
    --
    -- Per LUADOC (Sprayer:getIsSprayerExternallyFilled), BUY mode is exclusively
    -- an AI/helper feature - it only activates when the vehicle is AI-controlled
    -- AND the player has opted in via the helper settings panel. For a human player
    -- driving manually, the tank always depletes normally (no BUY mode exists).
    --
    -- The three authoritative mission flags:
    --   helperBuyFertilizer   → "Buy Fertilizer" on in helper settings (covers all spray types)
    --   helperSlurrySource==2 → "Buy Slurry" from shop (covers liquid manure/digestate)
    --   helperManureSource==2 → "Buy Manure" from shop (covers solid manure)
    local function isInBuyMode(vehicle, fillUnitIndex, fillTypeIndex)
        if not vehicle then return false end

        -- 1. Check if AI is active (Standard Helper or Courseplay)
        --
        -- FS25 vanilla: getIsAIActive(), which AIJobVehicle extends
        -- with `or spec_aiJobVehicle.job ~= nil`. spec_aiVehicle.isActive is
        -- deliberately NOT consulted: see #1098 below. It is absent from the
        -- 1.20 engine and was observed true on 1.24 during manual driving,
        -- so it is not a reliable driving signal.
        -- Courseplay: drives via its own input-injection pipeline and does NOT set the
        -- vanilla AI-job system active.  CP marks itself via spec_cpAIWorker.isActive
        -- (all modern CP versions) and optionally vehicle.cp.isActive (legacy CP builds).
        -- We must check all paths so BUY mode works regardless of which AI mod is running.
        local isAI = false

        -- Vanilla Helper (primary)
        local ok, res = pcall(function() return vehicle:getIsAIActive() end)
        if ok and res then
            isAI = true
        end
        -- Vanilla Helper (spec fallback)
        --
        -- #1098: spec_aiVehicle.isActive was read here as a helper signal.
        -- Two things are established, and no more than these two. In the 1.20
        -- extract AIVehicle's spec is agentAttachments plus a debug box and
        -- has no such field, so this read was inert there. In a 1.24 runtime
        -- it was observed TRUE while a player drove manually, with job=na,
        -- cp=na, fieldwork=n and the player in the tractor, and billing
        -- followed. Together those show the field is NOT a reliable driving
        -- signal. They do NOT establish what it means on 1.24, and no claim
        -- about that is made here. getIsAIActive() above is the engine's own
        -- accessor and already covers the vanilla helper, including the job
        -- term AIJobVehicle adds to it, so nothing legitimate is lost by not
        -- guessing from this spec.
        if not isAI and vehicle.spec_aiJobVehicle and vehicle.spec_aiJobVehicle.job ~= nil then
            isAI = true
        end
        -- Courseplay (modern): spec_cpAIWorker is added by CP to every vehicle it controls
        if not isAI and vehicle.spec_cpAIWorker and vehicle.spec_cpAIWorker.isActive then
            isAI = true
        end
        -- Courseplay (legacy / fallback): CP sets vehicle.cp.isActive in older builds
        if not isAI and vehicle.cp and vehicle.cp.isActive then
            isAI = true
        end

        if not isAI then
            return false
        end

        -- 2. AI is active - check the mission settings for buy mode
        if g_currentMission and g_currentMission.missionInfo then
            local mi = g_currentMission.missionInfo
            
            -- Identify product category to check the right helper setting
            local fillType = g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)
            local ftName = fillType and fillType.name or "UNKNOWN"
            
            local isSlurry = (ftName == "LIQUIDMANURE" or ftName == "DIGESTATE")
            local isManure = (ftName == "MANURE")
            
            local buyActive = false
            if isSlurry then
                buyActive = (mi.helperSlurrySource == 2)
            elseif isManure then
                buyActive = (mi.helperManureSource == 2)
            else
                -- Fertilizer, Lime, Herbicide, and all our custom NPK/Crop-Protection types
                buyActive = mi.helperBuyFertilizer
            end

            -- Detailed debug logging (only when AI is active to avoid spam)
            if SoilLogger then
                SoilLogger.debug("BUY check: veh=%d, type=%s, buyActive=%s (AI=%s, SlurrySrc=%s, ManureSrc=%s, BuyFert=%s)",
                    vehicle.id or 0, ftName, tostring(buyActive), tostring(isAI),
                    tostring(mi.helperSlurrySource), tostring(mi.helperManureSource), tostring(mi.helperBuyFertilizer))
            end

            return buyActive
        end

        return false
    end

    -- FS25 real signature: FillUnit:addFillUnitFillLevel(farmId, fillUnitIndex, fillLevelDelta, fillTypeIndex, toolType, fillPositionData)
    -- When replaced as a class method, 'vehicle' is the implicit self (the vehicle with FillUnit spec).
    -- RSF-F196 V12c + V13. The FillUnit layer, one wrapper per reference (class,
    -- every fillUnit type, every live instance, late instances via onPostLoad),
    -- each around the function ACTUALLY in its slot. A delta is billed here ONLY
    -- when it carries the V13 token native's drain set on this vehicle a moment
    -- ago and the exact call matches; then, in BUY mode with a resolved, unrefused
    -- product that has a price, the farm is charged and the predecessor is NOT
    -- called (the tank is untouched, native's drain becomes a purchase). Every
    -- other delta, positive or negative, tokened or not, delegates: -math.huge,
    -- emptyAllFillUnits, the settings drain, the residual snap, stream sync and
    -- SoilDrainVehicle all reach the chain that was there. Prices and identity are
    -- read from the manager at CALL time (V12a's wrapper half), never captured, so
    -- a product that resolved after install is billable.
    -- ===============================================================
    -- #1098 BUY-DECISION DIAGNOSTIC. Disabled by default; one line per
    -- session. Set HookManager.DIAG1098.enabled = true to arm it.
    --
    -- It answers the one question offline work cannot: when the F196 layer
    -- decides to bill, WHICH term made the predicate true, and was anybody
    -- driving. Each flag is recorded separately rather than collapsed into
    -- one boolean, because "AI was active" is what is already in doubt.
    -- ===============================================================
    HookManager.DIAG1098 = HookManager.DIAG1098 or {
        enabled      = false,  -- set true to arm
        fired        = false,
        armVehicleId = nil,    -- optional: only this vehicle id
        armProduct   = nil,    -- optional: only this fill type index
    }

    --- Tri-state renderer. nil means the predicate could NOT be read and is
    --- reported as "na"; it is never collapsed into "n". Vanilla
    --- getIsSprayerExternallyFilled returns the rootVehicle TABLE on success,
    --- so anything that is neither nil nor false counts as y.
    function HookManager.DIAG1098.flag(value)
        if value == nil then return "na" end
        if value == false then return "n" end
        return "y"
    end

    --- Sample a predicate EXACTLY ONCE. Returns nil when the function is
    --- absent or raises, so unknown stays distinguishable from false.
    function HookManager.DIAG1098.sample(target, name)
        if type(target) ~= "table" or type(target[name]) ~= "function" then
            return nil
        end
        local ok, res = pcall(target[name], target)
        if not ok then return nil end
        return res
    end

    --- A number or "na". Never a fabricated 0.
    function HookManager.DIAG1098.num(value)
        if type(value) ~= "number" then return "na" end
        return string.format("%.2f", value)
    end

    --- Farm balance, read-only, nil when it cannot be read.
    function HookManager.DIAG1098.balance(farmId)
        if g_currentMission == nil or farmId == nil then return nil end
        local ok, res = pcall(function()
            if g_currentMission.getMoney ~= nil then
                return g_currentMission:getMoney(farmId)
            end
            local fm = g_farmManager
            local farm = fm and fm.getFarmById and fm:getFarmById(farmId)
            if farm and farm.getBalance then return farm:getBalance() end
            return nil
        end)
        if not ok or type(res) ~= "number" then return nil end
        return res
    end

    --- Tank level for one fill unit, read-only, nil when unreadable.
    function HookManager.DIAG1098.tank(vehicle, fillUnitIndex)
        if type(vehicle) ~= "table"
           or type(vehicle.getFillUnitFillLevel) ~= "function" then
            return nil
        end
        local ok, res = pcall(vehicle.getFillUnitFillLevel, vehicle,
                              fillUnitIndex)
        if not ok or type(res) ~= "number" then return nil end
        return res
    end

    --- Observed money delta, or nil when either end could not be read.
    function HookManager.DIAG1098.deltaMoney(farmId, before)
        if type(before) ~= "number" then return nil end
        local after = HookManager.DIAG1098.balance(farmId)
        if type(after) ~= "number" then return nil end
        return after - before
    end

    --- Observed tank delta, or nil when either end could not be read.
    function HookManager.DIAG1098.deltaTank(vehicle, fillUnitIndex, before)
        if type(before) ~= "number" then return nil end
        local after = HookManager.DIAG1098.tank(vehicle, fillUnitIndex)
        if type(after) ~= "number" then return nil end
        return after - before
    end

    --- Raw AI spec flags for ONE vehicle table. Returns nil per flag when
    --- the spec is absent, so "absent" stays distinguishable from "false".
    --- Used for the implement AND for the root, because
    --- Vehicle:getIsAIActive recurses to the attacher: without the root's
    --- flags a towed sprayer logs aiActive=y with job=na and the term that
    --- made the predicate true goes unnamed.
    function HookManager.DIAG1098.rawFlags(v)
        local job, cpM, cpL, aiv = nil, nil, nil, nil
        if type(v) == "table" then
            if v.spec_aiJobVehicle ~= nil then
                job = v.spec_aiJobVehicle.job ~= nil
            end
            if v.spec_cpAIWorker ~= nil then
                cpM = v.spec_cpAIWorker.isActive == true
            end
            if v.cp ~= nil then cpL = v.cp.isActive == true end
            if v.spec_aiVehicle ~= nil then
                aiv = v.spec_aiVehicle.isActive == true
            end
        end
        return job, cpM, cpL, aiv
    end

    --- Is this the decision we were aimed at? Both filters are optional and
    --- nil by default, in which case the first tokened decision wins.
    function HookManager.DIAG1098.isTarget(vehicle, rawType)
        local D = HookManager.DIAG1098
        if D.armVehicleId ~= nil then
            local id = type(vehicle) == "table" and vehicle.id or nil
            if id ~= D.armVehicleId then return false end
        end
        -- armProduct is a RAW fill-type-index filter, identical on both
        -- branches. It was ambiguous while the two sites passed different
        -- values for the same parameter.
        if D.armProduct ~= nil and rawType ~= D.armProduct then
            return false
        end
        return true
    end

    --- One line, once, at the decision. plannedCharge is what the code
    --- INTENDED to bill; moneyObs and tankObs are measured before and after
    --- and are the only fields that evidence what actually happened.
    function HookManager.DIAG1098.record(vehicle, path, product, rawType,
                                         billed, plannedCharge, moneyObs,
                                         tankObs)
        local D = HookManager.DIAG1098
        if not D.enabled or D.fired then return end
        -- Filter on the RAW fill type, which is the engine's own call
        -- argument and means the same thing on both branches. `product` may
        -- be the resolved custom index on the billed path and the raw index
        -- on the delegated one, so filtering on it meant two different
        -- things depending on which branch ran.
        if not D.isTarget(vehicle, rawType) then return end
        D.fired = true
        local root = type(vehicle) == "table" and vehicle.rootVehicle or nil

        -- Each predicate sampled ONCE.
        local extFill   = D.sample(vehicle, "getIsSprayerExternallyFilled")
        local aiActive  = D.sample(vehicle, "getIsAIActive")
        local fieldwork = D.sample(root, "getIsFieldWorkActive")
        local entSelf   = D.sample(vehicle, "getIsEntered")
        local entRoot   = D.sample(root, "getIsEntered")

        -- Raw flags for BOTH sides. nil when the spec is absent, so absent
        -- stays distinguishable from false.
        local job, cpM, cpL, aiv = D.rawFlags(vehicle)
        local rJob, rCpM, rCpL, rAiv = D.rawFlags(root)
        local rootAi = D.sample(root, "getIsAIActive")

        print(string.format(
            "[1098-BUY] path=%s veh=%s root=%s product=%s rawType=%s "
            .. "billed=%s extFill=%s aiActive=%s "
            .. "job=%s aiVehActive=%s cpModern=%s cpLegacy=%s "
            .. "rootAiActive=%s rootJob=%s rootAiVehActive=%s "
            .. "rootCpModern=%s rootCpLegacy=%s "
            .. "fieldwork=%s enteredSelf=%s enteredRoot=%s "
            .. "plannedCharge=%s moneyObs=%s tankObs=%s",
            tostring(path),
            tostring(type(vehicle) == "table" and vehicle.id or "na"),
            tostring(type(root) == "table" and root.id or "na"),
            tostring(product), tostring(rawType), D.flag(billed),
            D.flag(extFill), D.flag(aiActive),
            D.flag(job), D.flag(aiv), D.flag(cpM), D.flag(cpL),
            D.flag(rootAi), D.flag(rJob), D.flag(rAiv),
            D.flag(rCpM), D.flag(rCpL),
            D.flag(fieldwork), D.flag(entSelf), D.flag(entRoot),
            D.num(plannedCharge), D.num(moneyObs), D.num(tankObs)))
    end

    local function makeFillUnitWrapper(predecessor)
        return function(vehicle, farmId, fillUnitIndex, fillLevelDelta, fillTypeIndex, toolType, fillPositionData)
            local token = type(vehicle) == "table" and vehicle._sfF196DrainToken or nil
            -- #1098 (824): sample the BEFORE values once, only when armed,
            -- so the observed deltas below are measurements rather than
            -- expectations. Reads only; nil when unreadable.
            local diag1098Money0, diag1098Tank0, diag1098Farm = nil, nil, nil
            if token ~= nil and HookManager.DIAG1098.enabled then
                pcall(function()
                    local D = HookManager.DIAG1098
                    diag1098Farm = (farmId and farmId > 0) and farmId
                        or (type(vehicle) == "table" and vehicle.ownerFarmId)
                        or nil
                    diag1098Money0 = D.balance(diag1098Farm)
                    diag1098Tank0 = D.tank(vehicle, fillUnitIndex)
                end)
            end
            if token ~= nil and HookManager.drainTokenMatches(token, fillUnitIndex, fillLevelDelta, fillTypeIndex) then
                vehicle._sfF196DrainToken = nil   -- consumed, billed or not
                -- [SF-73] the actual physical litres of a target dose are the magnitude of
                -- what this call applies (FillUnit.lua addFillUnitFillLevel returns it)
                local sf73Cycle = token.sf73Cycle
                local prices = hookMgrRef.customFillTypePrices
                local resolved = hookMgrRef:resolveCustomProductIntent(vehicle, fillTypeIndex)
                local pricePerLiter = (resolved ~= nil and prices ~= nil) and prices[resolved] or nil
                if resolved ~= nil and not hookMgrRef:isRefusedProduct(resolved) and pricePerLiter ~= nil
                   and isInBuyMode(vehicle, fillUnitIndex, fillTypeIndex) then
                    local litersConsumed = -fillLevelDelta
                    local cost = litersConsumed * pricePerLiter
                    local chargeFarmId = (farmId and farmId > 0) and farmId
                        or vehicle.ownerFarmId
                        or (vehicle.spec_enterable and vehicle.spec_enterable.activeFarmId)
                    if chargeFarmId and chargeFarmId > 0 and g_currentMission then
                        pcall(function()
                            g_currentMission:addMoney(-cost, chargeFarmId, MoneyType.PURCHASE_FERTILIZER, true, true)
                        end)
                    end
                    if g_currentMission then
                        vehicle._soilBuyHandledAt = g_currentMission.time
                    end
                    hookMgrRef._f196LayerCharges = (hookMgrRef._f196LayerCharges or 0) + 1
                    SoilLogger.debug("BUY SUCCESS (F196 FillUnit layer): veh=%d, type=%d, liters=%.2f, cost=%.2f",
                        vehicle.id or 0, fillTypeIndex, litersConsumed, cost)
                    if sf73Cycle ~= nil and TargetApplication ~= nil then
                        TargetApplication.recordApplied(sf73Cycle, fillLevelDelta)
                    end
                    -- #1098: the billed decision. plannedCharge is what this
                    -- branch INTENDED to bill; the observed deltas are
                    -- measured, because the addMoney above is inside a pcall
                    -- that can fail and skipping the predecessor is an
                    -- expectation rather than a measurement. The whole
                    -- recorder runs under pcall so no diagnostic failure can
                    -- reach the billing path.
                    if HookManager.DIAG1098.enabled then
                        pcall(function()
                            local D = HookManager.DIAG1098
                            D.record(vehicle, "f196-billed", resolved,
                                     fillTypeIndex, true, -cost,
                                     D.deltaMoney(diag1098Farm,
                                                  diag1098Money0),
                                     D.deltaTank(vehicle, fillUnitIndex,
                                                 diag1098Tank0))
                        end)
                    end
                    return fillLevelDelta
                end
                local applied = predecessor(vehicle, farmId, fillUnitIndex, fillLevelDelta, fillTypeIndex, toolType, fillPositionData)
                if sf73Cycle ~= nil and TargetApplication ~= nil then
                    TargetApplication.recordApplied(sf73Cycle, applied)
                end
                -- #1098: a tokened delta that was NOT billed. Recording this
                -- too means a trace that shows nothing is a trace that never
                -- reached the layer, rather than one that chose not to bill.
                if HookManager.DIAG1098.enabled then
                    pcall(function()
                        local D = HookManager.DIAG1098
                        D.record(vehicle, "f196-delegated", fillTypeIndex,
                                 fillTypeIndex, false, 0,
                                 D.deltaMoney(diag1098Farm, diag1098Money0),
                                 D.deltaTank(vehicle, fillUnitIndex,
                                             diag1098Tank0))
                    end)
                end
                return applied
            end
            return predecessor(vehicle, farmId, fillUnitIndex, fillLevelDelta, fillTypeIndex, toolType, fillPositionData)
        end
    end
    self:installOwnedRegisteredFunctionLayer(FillUnit, "addFillUnitFillLevel", makeFillUnitWrapper, "fillUnit",
        "FillUnit.addFillUnitFillLevel (F196 purchase layer)")

    -- The live price table the sprayer hook, the backup refill and the layer above
    -- read at CALL time is self.customFillTypePrices, assigned by rebuildCustomPriceMap
    -- above and replaced on every registration attempt (X1); the owned layer's cleanup
    -- is registered by installOwnedRegisteredFunctionLayer, nothing to share here.

    SoilLogger.info("[OK] Purchase refill hook installed - BUY mode enabled for %d custom fill types", count)
    return true
end

-- =========================================================
-- HOOK 9: Fix AI "external fill" for custom fertilizer types
-- =========================================================
-- When getIsSprayerExternallyFilled() returns true (AI + helperBuyFertilizer) and the
-- vehicle's tank is empty (fillType == FillType.UNKNOWN), FS25's getExternalFill
-- matches the condition:
--   (fillType == UNKNOWN and (allowLiquidFertilizer or allowFertilizer or allowHerbicide))
-- Because we patched the fill unit to also accept vanilla FERTILIZER/LIQUIDFERTILIZER
-- (via installFillUnitHook), allowFertilizer == true even on a spreader loaded with UREA.
-- getExternalFill then returns vanilla FERTILIZER with buy-mode charging - silently
-- applying the wrong product to the terrain density map.
--
-- Fix: wrap getExternalFill. When fillType is one of our custom types (direct match),
-- OR fillType == UNKNOWN but the vehicle was last spraying a custom type
-- (_soilLastCustomFillType), intercept:
--   • Buy mode active → charge our price (1.5× AI premium), return our custom type.
--   • Buy mode inactive → return (UNKNOWN, 0) so the AI stops rather than falling
--     through to vanilla FERTILIZER.
--
-- RSF-F226e: a pass WE blocked for overlap is not billed, at any of the six places
-- that charge for external fill. See the wrapper at the bottom of this function.
---@return boolean success
function HookManager:installExternalFillHook()
    if not Sprayer or type(Sprayer.getExternalFill) ~= "function" then
        SoilLogger.warning("External fill hook: Sprayer.getExternalFill not available - skipping")
        return false
    end

    -- Capture HookManager instance (see note in installSprayerAreaHook).
    local hookMgrRef = self

    -- Everything that bills for external fill: our own custom-type charge below,
    -- and the original, which holds the other five. RSF-F196 V12c: `original` is
    -- the PREDECESSOR the owned layer hands each wrapper (class, type or instance),
    -- not a captured class pointer, so the chain present in the slot is what runs.
    local function billedExternalFill(original, sprayerSelf, fillType, dt)
        local hookMgr = hookMgrRef
        local prices  = hookMgr and hookMgr.customFillTypePrices

        if not prices then
            return original(sprayerSelf, fillType, dt)
        end

        -- Identify the intended custom product (the issue #205 shape: a STARTER tank
        -- must never let vanilla's allowLiquidFertilizer/allowFertilizer/allowHerbicide
        -- cascade pick LIQUIDFERTILIZER when the caller passes fillType=UNKNOWN).
        -- RSF-F196 R3a: identity comes from the ONE resolver, never from the price
        -- table. The three steps that lived here (direct argument, tank contents,
        -- the _soilLastCustomFillType stamp) were keyed on prices[], which is V12's
        -- defect: a product whose price arrived late was not a product at all, and
        -- the stamp was a private server-side field standing in for the engine's own
        -- synced lastValidFillType. The resolver's third step reads that engine field,
        -- so the empty-tank AI case that step 3 existed for is covered by the engine.
        --
        -- This runs from inside native onStartWorkAreaProcessing (Sprayer.lua:889),
        -- BEFORE native's final assignment that R2 follows, which is why it is the
        -- first consumer the engine reaches and must refuse on its own.
        local customIdx = hookMgr:resolveCustomProductIntent(sprayerSelf, fillType)

        if not customIdx then
            -- No catalogue member in reach: native owns this fill entirely.
            return original(sprayerSelf, fillType, dt)
        end

        -- A catalogue member IS in reach, so native is never delegated to from here:
        -- delegating would let vanilla's allowFertilizer cascade pick FERTILIZER for
        -- a tank that holds UREA (the #205 shape). Three refusals, each UNKNOWN, 0:
        if hookMgr:isRefusedProduct(customIdx) then
            -- a refused rate contract. No paint, no drain, no money for this frame.
            return FillType.UNKNOWN, 0
        end
        if prices[customIdx] == nil or prices[customIdx] <= 0 then
            -- an absent or invalid current price. The `or 1.0` that used to sit at the
            -- charge below fabricated a price here; V17 says a source failure is not a
            -- product refusal, so this is UNKNOWN, 0 and the loaded tank stays on its
            -- native path, not a charge at a made-up rate.
            return FillType.UNKNOWN, 0
        end

        local mi = g_currentMission and g_currentMission.missionInfo
        if not mi then
            return FillType.UNKNOWN, 0
        end

        local fm = g_fillTypeManager
        local ft = fm and fm:getFillTypeByIndex(customIdx)
        local ftName = ft and ft.name or ""

        local buyActive = false
        if ftName == "LIQUIDMANURE" or ftName == "DIGESTATE" then
            buyActive = (mi.helperSlurrySource == 2)
        elseif ftName == "MANURE" then
            buyActive = (mi.helperManureSource == 2)
        else
            buyActive = (mi.helperBuyFertilizer == true)
        end

        if not buyActive then
            -- No buy mode: don't fall through to vanilla FERTILIZER; AI stops when empty.
            return FillType.UNKNOWN, 0
        end

        -- Buy mode active: charge our price and return the custom type so the
        -- correct product is written to the terrain density map.
        --
        -- Area-normalized usage (speed-based).
        -- Vanilla getSprayerUsage uses self.speedLimit (configured max speed in km/h),
        -- which over-charges when the vehicle moves slower than its speed limit.
        -- We replicate the vanilla formula but substitute lastSpeed (actual m/s → km/h)
        -- so consumption truly scales with area covered, not with the speed dial setting.
        -- Formula: scale × litersPerSecond × actualSpeed_km/h × workWidth_m × dt_ms × 0.001
        local usage
        -- [SF-73] a target cycle buys exactly its one quantity, asked through the
        -- vehicle's own usage slot; everything else keeps the formula below
        local sf73Quote = nil
        local sf73TA = hookMgr:getTargetApplication()
        if sf73TA ~= nil then sf73Quote = sf73TA:externalQuote(sprayerSelf, customIdx, dt) end
        if sf73Quote ~= nil then usage = sf73Quote end
        if usage == nil then
            local actualSpeedKmh = math.abs(sprayerSelf.lastSpeed or 0) * 3600
            if actualSpeedKmh < 0.5 then
                -- Sprayer not moving (headland pivot, stopped).  No area covered, no charge.
                usage = 0
            else
                local spec_s   = sprayerSelf.spec_sprayer
                local usScale  = spec_s and spec_s.usageScale
                -- Prefer active spray-type's usageScale if present.
                local okAST, activeSpT = pcall(function() return sprayerSelf:getActiveSprayType() end)
                if okAST and activeSpT and activeSpT.usageScale then
                    usScale = activeSpT.usageScale
                end
                local workWidth = (usScale and usScale.workingWidth) or 12
                if usScale and usScale.workAreaIndex then
                    local okW, w = pcall(function()
                        return sprayerSelf:getWorkAreaWidth(usScale.workAreaIndex)
                    end)
                    if okW and w and w > 0 then workWidth = w end
                end
                -- fillType-specific scale (usually 1 for custom types, fallback to default).
                local fillScale = 1
                if spec_s and spec_s.usageScale then
                    local ft_scales = spec_s.usageScale.fillTypeScales
                    fillScale = (ft_scales and ft_scales[customIdx])
                        or spec_s.usageScale.default
                        or 1
                end
                -- litersPerSecond registered in g_sprayTypeManager for this fill type.
                local spT = g_sprayTypeManager and g_sprayTypeManager:getSprayTypeByFillTypeIndex(customIdx)
                local lps = spT and spT.litersPerSecond or 1
                usage = fillScale * lps * actualSpeedKmh * workWidth * dt * 0.001
            end
        end
        if sprayerSelf.isServer and usage > 0 then
            -- prices[customIdx] is known present and positive: the absent-price case
            -- returned UNKNOWN, 0 above rather than charging at a fabricated 1.0.
            local pricePerLiter = prices[customIdx]
            local price = usage * pricePerLiter * 1.5  -- 1.5× AI premium (matches vanilla)
            local farmId = sprayerSelf:getActiveFarm()
            local statsFarmId = farmId
            pcall(function() statsFarmId = sprayerSelf:getLastTouchedFarmlandFarmId() end)
            pcall(function()
                g_farmManager:updateFarmStats(statsFarmId, "expenses", price)
                g_currentMission:addMoney(-price, farmId, MoneyType.PURCHASE_FERTILIZER)
            end)
            -- Diagnostic: log BUY billing details every frame (debug mode only).
            -- usage = L charged this dt; price = cost this dt; eff = effective L/ha.
            -- Compare eff to BASE_RATES to validate the speed-based formula is correct.
            local spd   = math.abs(sprayerSelf.lastSpeed or 0) * 3600  -- km/h
            local spT2  = g_sprayTypeManager and g_sprayTypeManager:getSprayTypeByFillTypeIndex(customIdx)
            local lps2  = spT2 and spT2.litersPerSecond or 0
            local usagePerSec = (dt > 0) and (usage * 1000 / dt) or 0
            -- Resolve width via workAreaIndex (same path as SprayUsage hook) so eff
            -- in the log matches the actual billing width used in the usage calc above.
            local spec_s2   = sprayerSelf.spec_sprayer
            local usScale2  = spec_s2 and spec_s2.usageScale
            local okAST2, activeSpT2 = pcall(function() return sprayerSelf:getActiveSprayType() end)
            if okAST2 and activeSpT2 and activeSpT2.usageScale then
                usScale2 = activeSpT2.usageScale
            end
            local ww2 = (usScale2 and usScale2.workingWidth) or 12
            if usScale2 and usScale2.workAreaIndex then
                local okW2, w2 = pcall(function()
                    return sprayerSelf:getWorkAreaWidth(usScale2.workAreaIndex)
                end)
                if okW2 and w2 and w2 > 0 then ww2 = w2 end
            end
            local areaPerSec = spd * ww2 / 36000  -- ha/s
            local effLpha = (areaPerSec > 0) and (usagePerSec / areaPerSec) or 0
            SoilLogger.debug(
                "ExternalFill BUY veh=%d type=%-12s  spd=%.1f km/h  w=%.1fm  lps=%.6f  usage=%.4fL  cost=%s  eff=%.1f L/ha",
                sprayerSelf.id or 0, ftName, spd, ww2, lps2, usage, UIHelper.formatCurrencyValue(price, 2), effLpha)
        end

        return customIdx, usage
    end

    -- RSF-F226e: A PASS WE BLOCKED FOR OVERLAP IS NOT BILLED.
    --
    -- #964 stopped such a pass crediting nutrients. It still cost the player,
    -- because getExternalFill runs inside native onStartWorkAreaProcessing
    -- (called at Sprayer.lua:889), before any work area processes, where the
    -- block cannot reach. Six places bill from here:
    --   - native buy-mode money: slurry :407, manure :430, helperBuyFertilizer :457
    --   - native loading-station WITHDRAWALS, real stored product and not money:
    --     slurry :413 and :416 (helperSlurrySource > 2), manure :436 (helperManureSource > 2)
    --   - our own 1.5x custom-type charge in billedExternalFill above
    -- Not calling billedExternalFill covers all six at once. A refund afterwards
    -- could not: it cannot put product back into a station, and the usage it
    -- would have to reverse varies with speed from frame to frame.
    --
    -- WHAT IT RETURNS INSTEAD, and why neither obvious answer works.
    --
    -- (UNKNOWN, 0), the refusal this hook already uses, makes native fall back to
    -- the tank at :890-892. For an empty buy-mode tank that writes UNKNOWN into
    -- wap.sprayFillType at :926, the overlap prepend reads that stale UNKNOWN at
    -- the start of the NEXT pass and returns before its block decision, so that
    -- pass is unblocked and billed, and the one after blocks again. Suppression on
    -- every other frame (trace in ledger 35d0dad).
    --
    -- The correct type with zero usage keeps wap trackable, but computing the type
    -- without calling the original means copying about 40 lines of engine fill-type
    -- branching, and for the station modes the type depends on what the withdrawal
    -- itself returns, which cannot be known without making it.
    --
    -- So a blocked pass repeats what this wrapper returned the last time it reached
    -- the billing path, with zero usage. On consecutive passes that is the return
    -- native built wap from on the pass before, so native stays on the branch it
    -- was already on and the skip changes billing and nothing else: an external
    -- type stays external, and a last return of UNKNOWN (nothing external found)
    -- keeps the tank fallback, where the tank pays for anything an unswapped area
    -- still sprays. Repeating wap's own type instead would push a tank-fallback
    -- pass onto the external branch. No engine branching is copied, so nothing
    -- can drift from it. A sprayer that has never reached the billing path has
    -- nothing to repeat and returns UNKNOWN, the engine's own "nothing external".
    --
    -- Zero usage is safe downstream: native writes it to wap.sprayFillLevel and
    -- wap.usage, the tank draw at :940 is gated on isActive (false on a blocked
    -- pass), and it skips the nil sprayVehicle an external type implies (:943).
    -- When the repeated type is a real one, an area the block did not swap (a mod
    -- alias for processSprayerArea) sees sprayFillLevel 0 and returns at :320
    -- without spraying, and without the out-of-fill AI stop at :316, which only
    -- fires on an UNKNOWN type.
    --
    -- ONLY WHILE IT IS STILL THE SAME PRODUCT. Native writes whatever this returns
    -- into wap.sprayFillType (:926), and the next prepend decides on that. If the
    -- tank now holds a different product (fertiliser billed, then herbicide loaded
    -- over ground already covered), repeating the old trackable type keeps the
    -- prepend blocking a product the overlap rule does not track, pass after pass,
    -- and it never goes down. So the last return is repeated only when the type
    -- native passed in is the one the billing path last saw. On any other real
    -- type this returns UNKNOWN, 0, and native's tank fallback (:890-892) puts the
    -- tank's real type into wap for the next prepend to judge on its own. An
    -- UNKNOWN argument (an empty tank, the buy-mode case) still repeats: UNKNOWN is
    -- the stale value the repeat exists to keep out of wap, and a tank that ran dry
    -- part way through a blocked stretch is still the same helper buying the same
    -- product.
    local function repeatedFill(sprayerSelf, fillType)
        local last = sprayerSelf._sfLastExternalFillType
        if last == nil then
            return FillType.UNKNOWN, 0
        end
        if fillType ~= FillType.UNKNOWN and fillType ~= sprayerSelf._sfLastExternalFillArg then
            return FillType.UNKNOWN, 0
        end
        return last, 0
    end

    local function packn(...)
        return select("#", ...), { ... }
    end

    -- RSF-F196 V12c: one factory, three surfaces, through the owned layer. This
    -- replaces the class assignment plus propagateExternalFillHookToLiveVehicles,
    -- which assigned the CLASS wrapper onto types and instances and discarded any
    -- type-level predecessor, and whose cleanup restored the class only.
    local function makeExternalFillWrapper(original)
        return function(sprayerSelf, fillType, dt)
            if HookManager.isOverlapBlockedPass(sprayerSelf) then
                return repeatedFill(sprayerSelf, fillType)
            end
            -- [SF-73] A target cycle's station supply is one capped request to the first
            -- accessible stocked storage, measured on the station's own side; its bought
            -- litres are recorded as the cycle's actual physical litres.
            local sf73TA = self:getTargetApplication()
            local sf73Live = sf73TA ~= nil and sf73TA:cycleFor(sprayerSelf) ~= nil
            if sf73Live then
                local handled, ftS, uS = sf73TA:stationFill(sprayerSelf, fillType, dt)
                if handled then
                    sprayerSelf._sfLastExternalFillType = ftS
                    sprayerSelf._sfLastExternalFillArg = fillType
                    return ftS, uS
                end
            end
            local n, r = packn(billedExternalFill(original, sprayerSelf, fillType, dt))
            sprayerSelf._sfLastExternalFillType = r[1]
            sprayerSelf._sfLastExternalFillArg = fillType
            if sf73Live and r[1] ~= nil and r[1] ~= FillType.UNKNOWN then
                sf73TA:recordExternal(sprayerSelf, r[1], r[2])
            end
            return unpack(r, 1, n)
        end
    end
    self:installOwnedRegisteredFunctionLayer(Sprayer, "getExternalFill", makeExternalFillWrapper, "sprayer",
        "Sprayer.getExternalFill (F196 owned layer)")
    SoilLogger.info("[OK] External fill hook installed (Sprayer.getExternalFill, owned layer)")
    return true
end

-- =========================================================
-- [SF-73] TARGET-ACCURATE N/P/K: the resolver's seams
-- =========================================================
-- One Soil-owned resolver answers a target cycle's quantity on the live
-- getSprayerUsage path used by own, attached, helper-buy and station supply
-- (Implementation v1.1 section 2). The seams, in the order a cycle meets them:
--   * a PREPEND on Sprayer.onStartWorkAreaProcessing opens the cycle record;
--   * the owned OUTER layer on getSprayerUsage (class, every sprayer type, every
--     live instance and every later vehicle through ensureOwnedLayers) answers a
--     target product's quote and delegates everything else to the captured
--     predecessor, which is the actual-speed replacement installSprayerUsageHook
--     put there (so non-target consumption is byte-identical);
--   * the LAST start append (installTargetStartEnforcement) makes the work-area
--     parameters say what the plan says;
--   * the drain token, the external fill layer and the area hook record the
--     actual litres and route the cycle (see those hooks).
-- The controller is TargetApplication; nothing runs unless the vehicle's AUTO
-- is on.

--- The target controller this manager serves, or nil.
function HookManager:getTargetApplication()
    local ss = self._soilSystemRef or (g_SoilFertilityManager and g_SoilFertilityManager.soilSystem)
    return ss and ss.targetApplication or nil
end

--- The cycle-start prepend and the owned outer layer on getSprayerUsage.
---@return boolean success
function HookManager:installTargetApplicationHooks()
    if not Sprayer or type(Sprayer.onStartWorkAreaProcessing) ~= "function"
       or type(Sprayer.getSprayerUsage) ~= "function" then
        SoilLogger.warning("[SF-73] Sprayer start/usage not available - target application not installed")
        return false
    end
    local hookMgrRef = self

    local origStart = Sprayer.onStartWorkAreaProcessing
    Sprayer.onStartWorkAreaProcessing = Utils.prependedFunction(origStart, function(sprayerSelf, dt)
        local ta = hookMgrRef:getTargetApplication()
        if ta == nil then return end
        local ok, err = pcall(ta.onCycleStart, ta, sprayerSelf, dt)
        if not ok then SoilLogger.warning("[SF-73] cycle start failed: %s", tostring(err)) end
    end)
    self:register(Sprayer, "onStartWorkAreaProcessing", origStart,
        "Sprayer.onStartWorkAreaProcessing (SF-73 cycle start)")

    local function makeTargetUsageWrapper(predecessor)
        return function(sprayerSelf, fillType, dt)
            local ta = hookMgrRef:getTargetApplication()
            if ta ~= nil and fillType ~= nil and fillType ~= FillType.UNKNOWN then
                local ok, q = pcall(ta.quote, ta, sprayerSelf, fillType, dt, predecessor)
                if ok and q ~= nil then return q end
                -- a target cycle that cannot be quoted buys nothing, never the non-target rate
                if not ok and ta:cycleFor(sprayerSelf) ~= nil then return 0 end
            end
            return predecessor(sprayerSelf, fillType, dt)
        end
    end
    self:installOwnedRegisteredFunctionLayer(Sprayer, "getSprayerUsage", makeTargetUsageWrapper, "sprayer",
        "Sprayer.getSprayerUsage (SF-73 owned target layer)")
    SoilLogger.info("[OK] SF-73 target application installed (cycle start + owned usage layer)")
    return true
end

--- The last start append: a target cycle's work-area parameters say exactly what
--- its plan says. A refused cycle keeps its resolved spray type but carries zero
--- usage and zero fill level, so native neither paints nor raises out-of-fill
--- (Sprayer.lua:314-321); the legacy multiplier already stood down for it.
---@return boolean success
function HookManager:installTargetStartEnforcement()
    if not Sprayer or type(Sprayer.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("[SF-73] Sprayer.onStartWorkAreaProcessing not available - no target enforcement")
        return false
    end
    local hookMgrRef = self
    local original = Sprayer.onStartWorkAreaProcessing
    Sprayer.onStartWorkAreaProcessing = Utils.appendedFunction(original, function(sprayerSelf, dt)
        if not sprayerSelf.isServer then return end
        local ta = hookMgrRef:getTargetApplication()
        if ta == nil or ta:cycleFor(sprayerSelf) == nil then return end
        local ok, err = pcall(ta.enforceStart, ta, sprayerSelf, dt)
        if not ok then
            -- fail closed: a target cycle that cannot be enforced spends and paints nothing
            local wap = sprayerSelf.spec_sprayer and sprayerSelf.spec_sprayer.workAreaParameters
            if wap ~= nil and ta:isTargetCycle(sprayerSelf) then
                wap.usage, wap.usagePerMin, wap.sprayFillLevel = 0, 0, 0
            end
            SoilLogger.warning("[SF-73] start enforcement failed: %s", tostring(err))
        end
    end)
    self:register(Sprayer, "onStartWorkAreaProcessing", original,
        "Sprayer.onStartWorkAreaProcessing (SF-73 enforcement)")
    return true
end

-- =========================================================
-- HOOK 9a-pre: Rate multiplier applied to wap.usage / wap.usagePerMin
-- =========================================================
-- onStartWorkAreaProcessing is registered as an EVENT LISTENER (not registerFunction),
-- so class-table patches via Utils.appendedFunction reach ALL vehicles reliably without
-- any 3-layer instance-table patching. This is the correct place to apply the rate
-- multiplier to the values that control:
--   • tank drain rate (wap.usage read in onEndWorkAreaProcessing)
--   • L/min HUD display (wap.usagePerMin read by getVariableWorkWidthUsage)
-- Applying mapMult inside getSprayerUsage (Hook 9a) was unreliable because
-- copyTypeFunctionsInto copies getSprayerUsage directly into vehicle instance tables,
-- and Layer-3 live patching missed vehicles in some FS25 versions (issue #538).
---@return boolean success
function HookManager:installSprayerStartHook()
    if not Sprayer or type(Sprayer.onStartWorkAreaProcessing) ~= "function" then
        SoilLogger.warning("SprayerStart hook: Sprayer.onStartWorkAreaProcessing not available - skipping")
        return false
    end

    local hookMgrRef = self
    local original = Sprayer.onStartWorkAreaProcessing
    Sprayer.onStartWorkAreaProcessing = Utils.appendedFunction(
        original,
        function(self, dt, workAreas)
            if not self.isServer then return end
            local spec = self.spec_sprayer
            if not spec or not spec.workAreaParameters then return end
            -- [#1063] The multiplier this hook actually applied to the usage, recorded
            -- beside it for the litre coverage estimate to divide out: SF-79's pH factor
            -- included, and 1 on every early return and for a usage that was 0 (so a
            -- usage another writer fills in later, AI-1's injection, reads as 1.0x).
            local wap = spec.workAreaParameters
            wap.sfRateMult = 1.0
            if not g_SoilFertilityManager or not g_SoilFertilityManager.sprayerRateManager then return end
            if HookManager.modSwitchedOff() then return end
            -- [SF-73] a target cycle's one quantity is never multiplied afterwards:
            -- the pH factor was resolved inside its plan, before the minimum
            local ta = hookMgrRef:getTargetApplication()
            if ta ~= nil and ta:isTargetCycle(self) then return end

            -- Resolve rate via rootVehicle.id so separate tanker + boom setups
            -- (where self is the boom but rate was stored on the tractor) match.
            local root = self.rootVehicle
            local rateVehId = (root and root ~= self) and (root.id or 0) or (self.id or 0)
            local mult = g_SoilFertilityManager.sprayerRateManager:getMultiplier(rateVehId)
            -- [SF-79] pH-aware AUTO whole-rate, resolved before the multiplier and
            -- applied once together with it.
            local phFactor = 1.0
            local soilSystem = g_SoilFertilityManager.soilSystem
            if soilSystem and type(soilSystem.updatePHWorkAuto) == "function" then
                -- [SF-79 D] Hand AUTO the CURRENT work-area list: the one the engine
                -- raised this event with (WorkArea.lua:126 passes spec.workAreas), or the
                -- vehicle's own list. spec_sprayer has no workArea member (none in the
                -- decompiled Sprayer.lua), so the old read here was nil on every real
                -- vehicle: AUTO could never have sampled anything even with its own two
                -- defects fixed. The third defect, in the caller.
                local currentAreas = workAreas
                if type(currentAreas) ~= "table" then
                    currentAreas = self.spec_workArea and self.spec_workArea.workAreas
                end
                local okPh, f = pcall(function()
                    return soilSystem:updatePHWorkAuto(self, dt, currentAreas)
                end)
                if okPh and type(f) == "number" then phFactor = f end
            end
            local totalMult = mult * phFactor
            if totalMult == 1.0 then return end

            if wap.usage and wap.usage ~= 0 then
                wap.usage = wap.usage * totalMult
                wap.sfRateMult = totalMult
            end
            if wap.usagePerMin and wap.usagePerMin ~= 0 then
                wap.usagePerMin = wap.usagePerMin * totalMult
            end
        end
    )

    self:register(Sprayer, "onStartWorkAreaProcessing", original, "Sprayer.onStartWorkAreaProcessing (rate multiplier)")
    SoilLogger.info("[OK] SprayerStart hook installed - rate multiplier applied to wap.usage/usagePerMin")
    return true
end

-- =========================================================
-- HOOK 9a: Speed-based area-normalized sprayer consumption
-- =========================================================
-- Vanilla Sprayer:getSprayerUsage multiplies by self.speedLimit (configured max speed,
-- km/h) rather than self.lastSpeed (actual current speed, m/s). When the vehicle drives
-- slower than its speed limit (Courseplay following a planned route, turning at headlands,
-- slowing for obstacles), vanilla over-charges and under-applies per hectare.
--
-- Fix: replace speedLimit with lastSpeed × 3600 (converted to km/h for formula
-- compatibility). The rest of the vanilla formula is identical:
--   scale × litersPerSecond × actualSpeed_km/h × workWidth_m × dt_ms × 0.001
-- When the vehicle stops (headland pivot), lastSpeed ≈ 0 → usage = 0 → boom shuts off.
-- This is correct - no area is being covered.
--
-- Three-layer patch required: SpecializationUtil.registerFunction (line 91 of Sprayer.lua)
-- + copyTypeFunctionsInto means class-table patches never reach live vehicle instances.
-- Rate multiplier is no longer applied here; see installSprayerStartHook above.

--- The two per-product terms of Soil's usage formula below: the sprayer's fill-type
--- scale (else its default scale, else 1) and the spray type's litersPerSecond (else 1,
--- as Sprayer.lua:509-513 defaults it). One function, so the formula and the native
--- rate cannot disagree.
---@return number fillScale, number litersPerSecond
function HookManager.getSprayUsageTerms(sprayer, fillTypeIndex)
    local spec = sprayer and sprayer.spec_sprayer
    local fillScale = 1
    if spec and spec.usageScale then
        local scales = spec.usageScale.fillTypeScales
        fillScale = (scales and fillTypeIndex and scales[fillTypeIndex])
            or spec.usageScale.default or 1
    end
    local spT = g_sprayTypeManager and fillTypeIndex
        and g_sprayTypeManager:getSprayTypeByFillTypeIndex(fillTypeIndex)
    local lps = spT and spT.litersPerSecond or 1
    return fillScale, lps
end

--- [#1063] The litres per hectare Soil's usage formula puts down at 1.0x. A tick uses
--- fillScale x lps x km/h x width x dt x 0.001 litres and covers km/h x width x dt / 3.6e7
--- hectares, so the rate is fillScale x lps x 36000, whatever the speed and width
--- (lps 0.005 is 180 L/ha, 0.006 is 216).
---@return number litresPerHa
function HookManager.getNativeSprayRatePerHa(sprayer, fillTypeIndex)
    local fillScale, lps = HookManager.getSprayUsageTerms(sprayer, fillTypeIndex)
    return fillScale * lps * 36000
end

--- [#1063 W4] The 1.0x rate the map itself applies for a product, for the HUD's rate
--- readout and ghost bar. It is the native rate the usage formula uses (the same
--- getNativeSprayRatePerHa the coverage estimate reads), stated in the product's public
--- unit: kilograms per hectare for the twelve dry products (litres x density, U2), litres
--- per hectare for everything else. A product Soil registers drains exactly its
--- BASE_RATES entry, so for those this is that entry; a base-game or map product (FERTILIZER,
--- LIQUIDFERTILIZER, LIME, a map's own fill type) keeps the rate its own spray type
--- carries, which BASE_RATES never claimed to measure. A product with no spray type has no
--- rate here: nil is "unavailable", never a stand-in calibration.
---@param sprayer table|nil  the sprayer, for its usage scale; nil reads the default scale
---@param fillType table|nil a fill-type descriptor (name, index, massPerLiter)
---@return table|nil rate { value = number, unit = "dry"|"liquid" }
function HookManager.getMapBaseRate(sprayer, fillType)
    if type(fillType) ~= "table" or type(fillType.index) ~= "number" then return nil end
    local stm = g_sprayTypeManager
    if stm == nil or type(stm.getSprayTypeByFillTypeIndex) ~= "function" then return nil end
    local spT = stm:getSprayTypeByFillTypeIndex(fillType.index)
    local lps = spT and spT.litersPerSecond
    if type(lps) ~= "number" or lps ~= lps or lps <= 0 then return nil end

    local litres = HookManager.getNativeSprayRatePerHa(sprayer, fillType.index)
    if type(litres) ~= "number" or litres ~= litres or litres <= 0 then return nil end

    local br = SoilConstants and SoilConstants.SPRAYER_RATE and SoilConstants.SPRAYER_RATE.BASE_RATES
    local entry = br and fillType.name and br[fillType.name]
    return {
        value = HookManager.massEquivalent(fillType, litres),
        unit  = (entry and entry.unit) or "liquid",
    }
end

---@return boolean success
function HookManager:installSprayerUsageHook()
    if not Sprayer or type(Sprayer.getSprayerUsage) ~= "function" then
        SoilLogger.warning("SprayerUsage hook: Sprayer.getSprayerUsage not available - skipping")
        return false
    end

    local originalClassFn = Sprayer.getSprayerUsage

    -- Throttle table: vehId → last log time (ms).  Shared across all replacement closures
    -- so that Layer-1/2/3 duplicates don't each log independently for the same vehicle.
    local _usageLogLastTime = {}

    local function makeUsageReplacement(originalFn)
        return function(sprayerSelf, fillType, dt)
            if fillType == FillType.UNKNOWN then return 0 end

            -- For towed implements (spreaders, trailing sprayers) lastSpeed may be nil
            -- because the implement has no independent physics body.
            -- If fillType is a custom type, we MUST NOT fall back to vanilla originalFn -
            -- vanilla getSprayerUsage only knows vanilla spray types and returns 0 for
            -- custom fill types (lps=nil), so the tank never depletes for towed spreaders.
            -- Instead, borrow speed from the rootVehicle (tractor pulling the implement).
            -- For vanilla fill types with nil lastSpeed, still fall back to originalFn as before.
            local effectiveSpeed = sprayerSelf.lastSpeed
            if effectiveSpeed == nil then
                local root = sprayerSelf.rootVehicle
                if root and root ~= sprayerSelf then
                    effectiveSpeed = root.lastSpeed
                end
            end

            local spT = g_sprayTypeManager and g_sprayTypeManager:getSprayTypeByFillTypeIndex(fillType)
            if effectiveSpeed == nil or not spT then
                -- Vanilla fill type or no speed available: fall back to original vanilla formula
                return originalFn(sprayerSelf, fillType, dt)
            end

            -- Actual speed in km/h. effectiveSpeed is the implement's own lastSpeed,
            -- or the rootVehicle (tractor) speed for towed implements where lastSpeed=nil.
            local actualSpeedKmh = math.abs(effectiveSpeed) * 3600
            if actualSpeedKmh < 0.5 then
                -- Below 0.5 km/h (stopping, pivoting at headlands): no area covered.
                return 0
            end

            -- Mirror vanilla's full formula, substituting actualSpeed for speedLimit.
            local spec_s = sprayerSelf.spec_sprayer
            if not spec_s then
                return originalFn(sprayerSelf, fillType, dt)
            end

            -- fillType-specific scale (falls back to usageScale.default, normally 1.0) and
            -- litersPerSecond from the spray type manager (registered for all custom types
            -- by registerCustomSprayTypes; vanilla types are always present). The same
            -- terms give the coverage estimate its native rate (#1063).
            local fillScale, lps = HookManager.getSprayUsageTerms(sprayerSelf, fillType)

            -- Working width: prefer active spray-type's usageScale, then vehicle default.
            local usScale = spec_s.usageScale
            local okAST, activeSpT = pcall(function() return sprayerSelf:getActiveSprayType() end)
            if okAST and activeSpT and activeSpT.usageScale then
                usScale = activeSpT.usageScale
            end
            local workWidth = (usScale and usScale.workingWidth) or 12
            if usScale and usScale.workAreaIndex then
                local okW, w = pcall(function()
                    return sprayerSelf:getWorkAreaWidth(usScale.workAreaIndex)
                end)
                if okW and w and w > 0 then workWidth = w end
            end

            -- Rate multiplier is NOT applied here. It is applied via installSprayerStartHook
            -- (appended to Sprayer.onStartWorkAreaProcessing, an event listener with reliable
            -- class-table dispatch) which multiplies wap.usage and wap.usagePerMin after vanilla
            -- sets them. Applying it here via the 3-layer instance-table patch was unreliable:
            -- copyTypeFunctionsInto copies getSprayerUsage into vehicle instances at load time,
            -- and Layer 3 instance patching missed vehicles in some FS25 versions (issue #538).
            local usage = fillScale * lps * actualSpeedKmh * workWidth * dt * 0.001

            -- Throttled diagnostic: log once per 4 s per vehicle (debug mode only).
            -- Shows speed / width / lps / usage-per-second / effective L/ha so you can
            -- confirm the speed-based formula is working at the actual travel speed.
            local vehId = sprayerSelf.id or 0
            local now   = (g_currentMission and g_currentMission.time) or 0
            if (now - (_usageLogLastTime[vehId] or 0)) >= 4000 then
                _usageLogLastTime[vehId] = now
                local usagePerSec = (dt > 0) and (usage * 1000 / dt) or 0
                -- Effective L/ha = usage-rate / area-rate
                -- area/s = speed_kmh * 1000/3600 m/s * width_m / 10000 ha/m² = speed*width/36000
                local areaPerSec    = actualSpeedKmh * workWidth / 36000
                local effectiveLpha = (areaPerSec > 0) and (usagePerSec / areaPerSec) or 0
                local ftName = "?"
                local ft = g_fillTypeManager and g_fillTypeManager:getFillTypeByIndex(fillType)
                if ft then ftName = ft.name end
                SoilLogger.debug(
                    "SprayUsage veh=%d type=%-12s  spd=%.1f km/h  w=%.1fm  lps=%.6f  scale=%.2f  usage/s=%.4f L/s  eff=%.1f L/ha",
                    vehId, ftName, actualSpeedKmh, workWidth, lps, fillScale, usagePerSec, effectiveLpha)
            end

            return usage
        end
    end

    -- Layer 1: class table
    Sprayer.getSprayerUsage = makeUsageReplacement(originalClassFn)

    -- Layer 2: vehicleType.functions for every type with Sprayer spec
    local typesPatched = 0
    if g_vehicleTypeManager and g_vehicleTypeManager.types then
        for _, typeDef in pairs(g_vehicleTypeManager.types) do
            local hasSprayer = typeDef.specializationsByName and typeDef.specializationsByName.sprayer
            if hasSprayer and typeDef.functions and typeDef.functions.getSprayerUsage then
                local origTypeFn = typeDef.functions.getSprayerUsage
                typeDef.functions.getSprayerUsage = makeUsageReplacement(origTypeFn)
                typesPatched = typesPatched + 1
            end
        end
    end

    -- Layer 3: every already-live vehicle instance
    local vehPatched = 0
    local vList = (g_currentMission and g_currentMission.vehicleSystem and
                   g_currentMission.vehicleSystem.vehicles) or
                  (g_currentMission and g_currentMission.vehicles) or {}
    for _, vehicle in pairs(vList) do
        if vehicle and rawget(vehicle, "getSprayerUsage") then
            local origInstFn = vehicle.getSprayerUsage
            vehicle.getSprayerUsage = makeUsageReplacement(origInstFn)
            vehPatched = vehPatched + 1
        end
    end

    self:register(Sprayer, "getSprayerUsage", originalClassFn, "Sprayer.getSprayerUsage (class only)")
    SoilLogger.info("[OK] SprayerUsage hook installed - actual-speed consumption (%d types, %d vehicles patched)",
        typesPatched, vehPatched)
    return true
end

-- =========================================================
-- HOOK 9b: Opt custom fill types into the vanilla "external fill" skip-depletion path
-- =========================================================
-- Root cause of issue #205 (BUY mode doesn't work with custom types / Courseplay):
-- vanilla Sprayer:getIsSprayerExternallyFilled() returns true only when
-- missionInfo.helperBuyFertilizer is true AND the sprayer is flagged as a
-- fertilizer sprayer. For SlurryTankers (helperSlurrySource==2) and
-- ManureSpreaders (helperManureSource==2) it always returns false, so vanilla
-- drains the tank normally. With custom slurry/manure fill types loaded, that
-- drain writes directly to the tank and then our getExternalFill hook refills
-- it - a race that flickers and double-charges.
--
-- Canonical fix: override getIsSprayerExternallyFilled so it ALSO returns true
-- when the tank holds one of our custom fill types AND the corresponding BUY
-- mode is active. This tells vanilla's onStartWorkAreaProcessing to clear
-- sprayVehicle/sprayVehicleFillUnitIndex to nil - which means
-- onEndWorkAreaProcessing's `if sprayVehicle ~= nil` check is false and
-- addFillUnitFillLevel is NEVER called. No tank drain. No race. No refill hook
-- needed. Money is still charged inside getExternalFill.
--
-- Covers all Sprayer-using implements:
--   - Pure Sprayer (field sprayer)
--   - SlurryTanker (uses Sprayer spec; helperSlurrySource==2 → BUY)
--   - ManureSpreader (uses Sprayer spec; helperManureSource==2 → BUY)
--   - FertilizingSowingMachine (planter+fertilizer; uses Sprayer spec)
--   - FertilizingCultivator (cultivator+fertilizer; uses Sprayer spec)
---@return boolean success
-- IMPORTANT: `SpecializationUtil.registerFunction` stores the function reference
-- in `vehicleType.functions[name]`, and at vehicle instantiation
-- `SpecializationUtil.copyTypeFunctionsInto` COPIES each reference directly onto
-- the vehicle instance (vehicle[name] = func).  Replacing only
-- `Sprayer.getIsSprayerExternallyFilled` on the class table has ZERO effect on
-- vehicles that were loaded before our hook ran - hence the fix must patch:
--   (1) the Sprayer class table (future loads)
--   (2) every vehicleType.functions["getIsSprayerExternallyFilled"] that has
--       Sprayer in its specialization list (new instances of known types)
--   (3) every already-live vehicle instance with the method copied on it
function HookManager:installExternalFillOptInHook()
    if not Sprayer or type(Sprayer.getIsSprayerExternallyFilled) ~= "function" then
        SoilLogger.warning("External fill opt-in hook: Sprayer.getIsSprayerExternallyFilled not available - skipping")
        return false
    end

    local originalClassFn = Sprayer.getIsSprayerExternallyFilled
    local hookMgr = self
    local hookMgrRef = self  -- upvalue used inside the closure below
    hookMgr._soilPatchedVehicles = hookMgr._soilPatchedVehicles or {}

    -- Build the replacement factory.  Each patched target gets its own wrapper
    -- that captures the ORIGINAL function it replaces (so we can still delegate
    -- to vanilla inside the wrapper).
    local function makeReplacement(originalFn)
        return function(sprayerSelf)
            -- Delegate to vanilla first - if vanilla already handles this vehicle
            -- (e.g. it's a recognised slurry tanker with helperSlurrySource==2),
            -- there's nothing extra to do.
            local okVanilla, vanillaRes = pcall(originalFn, sprayerSelf)
            local vanillaResult = okVanilla and vanillaRes or false
            if vanillaResult then
                return true
            end

            -- Only extend behaviour for our custom fill types.
            -- hookMgrRef is the captured HookManager upvalue (self at install time).
            local hm     = hookMgrRef
            local prices = hm and hm.customFillTypePrices
            if not prices then return vanillaResult end

            -- Require active AI field work (BUY mode is AI-only).
            local okAI, aiActive = pcall(function() return sprayerSelf:getIsAIActive() end)
            if not (okAI and aiActive) then return vanillaResult end

            local root = sprayerSelf.rootVehicle
            if not root then return vanillaResult end
            local okFW, fw = pcall(function() return root:getIsFieldWorkActive() end)
            if not (okFW and fw) then return vanillaResult end

            -- RSF-F196 R1b: identity through the one resolver (current tank, then the
            -- engine's synced lastValidFillType), not through prices[] and not through
            -- the retired _soilLastCustomFillType stamp. A refused product is not opted
            -- in: the opt-in is what puts a tank on the external-fill path, and a
            -- refused product must not reach that path at all.
            local fillType = hm:resolveCustomProductIntent(sprayerSelf, nil)
            if not fillType then return vanillaResult end
            if hm:isRefusedProduct(fillType) then return vanillaResult end
            if not prices[fillType] then return vanillaResult end

            local mi = g_currentMission and g_currentMission.missionInfo
            if not mi then return vanillaResult end

            local fm     = g_fillTypeManager
            local ftDef  = fm and fillType and fm:getFillTypeByIndex(fillType)
            local ftName = ftDef and ftDef.name or ""

            local buyActive = false
            if ftName == "LIQUIDMANURE" or ftName == "DIGESTATE" then
                buyActive = (mi.helperSlurrySource == 2)
            elseif ftName == "MANURE" then
                buyActive = (mi.helperManureSource == 2)
            else
                buyActive = (mi.helperBuyFertilizer == true)
            end
            if not buyActive then return vanillaResult end

            SoilLogger.debug("BUY opt-in engaged: veh=%s type=%s", tostring(sprayerSelf.id or "?"), ftName)
            return true
        end
    end

    -- -----------------------------------------------------------------
    -- Layer 1: patch the Sprayer class table (future vehicleType loads).
    -- -----------------------------------------------------------------
    -- RSF-F196 V12c: the same factory on all three surfaces through the owned
    -- layer. This replaces the inline class assignment, the vehicle-type scan and
    -- the live-vehicle scan that lived here unowned: no records, no idempotence
    -- guard, no late-vehicle ensure, and a cleanup that restored the class only.
    local layer = self:installOwnedRegisteredFunctionLayer(Sprayer, "getIsSprayerExternallyFilled", makeReplacement, "sprayer",
        "Sprayer.getIsSprayerExternallyFilled (F196 owned layer)")
    SoilLogger.debug("BUY opt-in hook: owned layer references=%d", layer and #layer.refs or 0)
    SoilLogger.info("[OK] External fill opt-in hook installed - BUY mode should now engage for custom types")
    return true
end

-- =========================================================
-- HOOK 10: Fix fill plane and fill volume texture for custom types
-- =========================================================
-- updateFillUnitFillPlane (FillUnit) and FillVolume:onUpdate both call:
--   g_fillTypeManager:getTextureArrayIndexByFillTypeIndex(fillType)
-- to set the "fillTypeId" shader parameter that selects which texture in the
-- terrain fill-type array is shown on the fill plane / fill volume mesh.
-- Custom fill types are not registered with texture array entries, so the
-- call returns nil and the visual never updates - the fill plane and hopper
-- mesh stay on whatever they showed before (or show nothing/wrong colour).
--
-- Fix: wrap getTextureArrayIndexByFillTypeIndex. When the index belongs to one
-- of our custom types and the original returns nil, remap to the vanilla
-- equivalent (FERTILIZER for solid types, LIQUIDFERTILIZER for liquid types)
-- and return its texture array index. Purely cosmetic - nutrient tracking is
-- unaffected.
---@return boolean success
function HookManager:installFillTypeMaterialHook()
    if not g_fillTypeManager or type(g_fillTypeManager.getTextureArrayIndexByFillTypeIndex) ~= "function" then
        SoilLogger.warning("Fill type material hook: getTextureArrayIndexByFillTypeIndex not available - skipping")
        return false
    end

    local fm = g_fillTypeManager
    local origGetTexIdx = fm.getTextureArrayIndexByFillTypeIndex

    -- Helper: resolve the first vanilla fill type from a priority list that actually
    -- has a textureArrayIndex registered on this map's terrain fill layer array.
    -- Returns the fill type INDEX (not textureArrayIndex) of the best match, or nil.
    local function bestVanilla(priorityNames)
        for _, name in ipairs(priorityNames) do
            local idx = fm:getFillTypeIndexByName(name)
            if idx then
                local texIdx = origGetTexIdx(fm, idx)
                if texIdx ~= nil then
                    return idx
                end
            end
        end
        return nil
    end

    -- Per-type visual priority lists (best match first, broad fallbacks last).
    -- Each list is ordered from closest visual match to broadest fallback.
    -- All candidates are vanilla FS25 base-game fill types guaranteed to exist
    -- on standard maps. The runtime probe above ensures we only use types that
    -- actually have a registered texture on the current map.
    --
    -- Appearance reference:
    --   LIME            → bright white powder
    --   FERTILIZER      → off-white/pale granular
    --   MANURE          → dark brown chunky organic
    --   DIGESTATE       → dark brown/grey liquid-spread organic
    --   LIQUIDMANURE    → dark brown liquid slurry
    --   LIQUIDFERTILIZER→ amber/clear liquid
    --   SEEDS           → small pale tan granules
    --   STRAW           → golden-yellow fibre
    --   CHAFF           → greenish/yellow fine fibre

    local PER_TYPE_PRIORITIES = {
        -- ── GRANULAR MINERAL FERTILIZERS ──────────────────────────────────
        -- White to off-white crystalline/granular powders
        UREA     = { "LIME", "FERTILIZER" },            -- Urea is bright white granular → LIME first
        AMS      = { "FERTILIZER", "LIME" },            -- AMS is off-white/light grey granular
        MAP      = { "FERTILIZER", "LIME" },            -- MAP is off-white/light brown granular
        DAP      = { "FERTILIZER", "LIME" },            -- DAP is off-white/grey-brown granular
        POTASH    = { "FERTILIZER", "LIME" },           -- Potassium chloride - pinkish but granular
        POLIFOSKA = { "FERTILIZER", "LIME" },           -- Compound 6-20-30 granular - off-white/pinkish
        GYPSUM    = { "LIME", "FERTILIZER" },            -- Gypsum is bright white powder → LIME first

        -- ── ORGANIC / COMPOST TYPES ────────────────────────────────────────
        -- Dark brown to black matte organic material
        COMPOST          = { "MANURE", "DIGESTATE", "FERTILIZER" },         -- Dark brown chunky compost
        BIOSOLIDS        = { "DIGESTATE", "MANURE", "FERTILIZER" },         -- Very dark, fine-grained sludge cake
        CHICKEN_MANURE   = { "MANURE", "DIGESTATE", "FERTILIZER" },         -- Dark brown granular litter
        PELLETIZED_MANURE = { "MANURE", "DIGESTATE", "FERTILIZER" },        -- Dark brown pellets
    }

    -- Liquid custom types → LIQUIDFERTILIZER (all liquid, colour difference is minor)
    local LIQUID_NAMES = {
        "UAN32", "UAN28", "ANHYDROUS", "STARTER", "LIQUIDLIME",
        "INSECTICIDE", "FUNGICIDE", "PROPICONAZOLE", "AZOXYSTROBIN", "BOSCALID", "MANCOZEB", "METALAXYL", "TEBUCONAZOLE", "SULFUR", "COPPER_HYDROXIDE",
        "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH"
    }
    local liqFertIdx = fm:getFillTypeIndexByName("LIQUIDFERTILIZER")

    -- Build the final remap table: customFillTypeIndex → bestVanillaFillTypeIndex
    local remap = {}
    local logLines = {}

    for customName, priorities in pairs(PER_TYPE_PRIORITIES) do
        local customIdx = fm:getFillTypeIndexByName(customName)
        if customIdx then
            local vanillaIdx = bestVanilla(priorities)
            if vanillaIdx then
                remap[customIdx] = vanillaIdx
                local vanillaFT = fm:getFillTypeByIndex(vanillaIdx)
                table.insert(logLines, string.format("  %-20s → %s", customName, vanillaFT and vanillaFT.name or "?"))
            else
                SoilLogger.warning("Fill type material hook: no texture array entry found for %s priorities (%s) - type will show default",
                    customName, table.concat(priorities, ", "))
            end
        end
    end

    if liqFertIdx then
        -- Only add to remap if liqFertIdx actually has a textureArrayIndex
        local liqTexIdx = origGetTexIdx(fm, liqFertIdx)
        if liqTexIdx then
            for _, name in ipairs(LIQUID_NAMES) do
                local idx = fm:getFillTypeIndexByName(name)
                if idx then
                    remap[idx] = liqFertIdx
                end
            end
        end
    end

    if not next(remap) then
        SoilLogger.warning("Fill type material hook: no custom fill types could be remapped - skipping")
        return false
    end

    local count = 0
    for _ in pairs(remap) do count = count + 1 end

    fm.getTextureArrayIndexByFillTypeIndex = function(mgr, fillTypeIndex, ...)
        local result = origGetTexIdx(mgr, fillTypeIndex, ...)
        if result == nil and fillTypeIndex then
            local vanillaIdx = remap[fillTypeIndex]
            if vanillaIdx then
                result = origGetTexIdx(mgr, vanillaIdx, ...)
            end
        end
        return result
    end

    self:registerCleanup("g_fillTypeManager.getTextureArrayIndexByFillTypeIndex", function()
        fm.getTextureArrayIndexByFillTypeIndex = origGetTexIdx
    end)

    SoilLogger.info("[OK] Fill type material hook installed - %d custom types remapped:\n%s",
        count, table.concat(logLines, "\n"))
    return true
end

-- =========================================================
-- HOOK 11: Direct client-side visual effects for custom liquid fill types
-- =========================================================
-- FertilizerMotionPathEffect (used by liquid sprayer boom visuals) looks up motion
-- path data by fill type index. Vanilla types have data registered; our custom types
-- do not, so the lookup returns nil and the effect never starts - even when our
-- setEffectTypeInfo hook correctly remaps the index to LIQUIDFERTILIZER before storage.
-- The failure is inside FS25's internal C++ effect pipeline, which may execute before
-- the Lua hook fires.
--
-- Fix: hook Sprayer.onUpdateTick (registered via SpecializationUtil.registerEventListener,
-- dynamic dispatch - reaches all vehicles immediately). On the client (visual only):
--   • detect fill type change and when getAreEffectsVisible() changes state
--   • call setEffectTypeInfo + startEffects directly with the vanilla-equivalent fill type
--   • call stopEffects when the sprayer stops or fill type changes
-- This runs once per state-change (not per-frame), is purely cosmetic, and does NOT
-- interfere with nutrient tracking which uses the real fill type from wap.sprayFillType.
---@return boolean success
function HookManager:installSprayerVisualEffectHook()
    if not Sprayer or type(Sprayer.onUpdateTick) ~= "function" then
        SoilLogger.warning("Sprayer visual effect hook: Sprayer.onUpdateTick not available - skipping")
        return false
    end
    if not g_fillTypeManager then
        SoilLogger.warning("Sprayer visual effect hook: g_fillTypeManager not available - skipping")
        return false
    end

    local fm = g_fillTypeManager
    local fertIdx    = fm:getFillTypeIndexByName("FERTILIZER")
    local liqFertIdx = fm:getFillTypeIndexByName("LIQUIDFERTILIZER")

    -- Build remap: custom fill type index → vanilla fill type index (cosmetic only).
    -- LIQUID types only - solid types are intentionally EXCLUDED.
    -- Solid types (UREA, AMS, MAP, DAP, etc.) use the vanilla path (remap returns nil →
    -- just return), which lets vanilla's onEndWorkAreaProcessing/updateSprayerEffects manage
    -- effects. This matches how AN works (AN is absent from this remap and works correctly).
    -- The custom path (Sprayer.onUpdateTick appended) fires BEFORE WorkArea.onUpdateTick,
    -- so getAreEffectsVisible() is false when our code runs - the stop-path kills effects
    -- every tick for solid types. The vanilla path fires from onEndWorkAreaProcessing, which
    -- runs AFTER processSprayerArea sets lastSprayTime → effectsVisible = true → effects start.
    local remap = {}
    if liqFertIdx then
        for _, name in ipairs(SoilBlends.appendNames({ "UAN32", "UAN28", "ANHYDROUS", "STARTER", "LIQUIDLIME",
                                 "HERBICIDE", "INSECTICIDE", "FUNGICIDE", "PROPICONAZOLE", "AZOXYSTROBIN", "BOSCALID", "MANCOZEB", "METALAXYL", "TEBUCONAZOLE", "SULFUR", "COPPER_HYDROXIDE",
                                 "LIQUID_UREA", "LIQUID_AMS", "LIQUID_MAP", "LIQUID_DAP", "LIQUID_POTASH" })) do   -- CD-12
            local idx = fm:getFillTypeIndexByName(name)
            if idx then remap[idx] = liqFertIdx end
        end
    end

    if not next(remap) then
        SoilLogger.warning("Sprayer visual effect hook: no custom fill types found - skipping")
        return false
    end

    local function startSprayerEffects(vehicle, vanillaFillType)
        local spec = vehicle.spec_sprayer
        if not spec then return end
        if spec.effects and #spec.effects > 0 then
            g_effectManager:setEffectTypeInfo(spec.effects, vanillaFillType)
            g_effectManager:startEffects(spec.effects)
        end
        for _, st in ipairs(spec.sprayTypes or {}) do
            if st.effects and #st.effects > 0 then
                g_effectManager:setEffectTypeInfo(st.effects, vanillaFillType)
                g_effectManager:startEffects(st.effects)
                g_animationManager:startAnimations(st.animationNodes)
                g_soundManager:playSamples(st.samples and st.samples.spray or {})
            end
        end
        -- Start VWW wing-section effects for sections that are active and not suppressed.
        -- (The per-tick loop in onUpdateTick will stop suppressed sections dynamically.)
        local vww = vehicle.spec_variableWorkWidth
        if vww and vww.sections then
            local sfSuppressed      = vehicle._sfSuppressedSections       or {}
            local overlapSuppressed = vehicle._sfOverlapSuppressedSections or {}
            for i, section in ipairs(vww.sections) do
                if section.isActive and not sfSuppressed[i] and not overlapSuppressed[i] and
                   section.effects and #section.effects > 0 then
                    g_effectManager:setEffectTypeInfo(section.effects, vanillaFillType)
                    g_effectManager:startEffects(section.effects)
                end
            end
        end
    end

    local function stopSprayerEffects(vehicle)
        local spec = vehicle.spec_sprayer
        if not spec then return end
        -- Mirror vanilla Sprayer updateSprayerEffects off-path exactly:
        -- spec.effects, spec.animationNodes, spec.samples.spray, then all sprayTypes.
        g_effectManager:stopEffects(spec.effects)
        g_animationManager:stopAnimations(spec.animationNodes)
        g_soundManager:stopSamples(spec.samples and spec.samples.spray or {})
        for _, st in ipairs(spec.sprayTypes or {}) do
            g_effectManager:stopEffects(st.effects)
            g_animationManager:stopAnimations(st.animationNodes)
            g_soundManager:stopSamples(st.samples and st.samples.spray or {})
        end
        -- Stop VWW wing-section effects.
        local vww = vehicle.spec_variableWorkWidth
        if vww and vww.sections then
            for _, section in ipairs(vww.sections) do
                if section.effects and #section.effects > 0 then
                    g_effectManager:stopEffects(section.effects)
                end
            end
        end
    end

    local original = Sprayer.onUpdateTick
    Sprayer.onUpdateTick = Utils.appendedFunction(
        original,
        function(sprayerSelf, dt, isActiveForInput, isActiveForInputIgnoreSelection, isSelected)
            if not sprayerSelf.isClient then return end

            local spec = sprayerSelf.spec_sprayer
            if not spec then return end

            local fillUnitIndex = sprayerSelf:getSprayerFillUnitIndex()
            local fillType = sprayerSelf:getFillUnitFillType(fillUnitIndex)
            local vanillaFillType = fillType and remap[fillType]

            -- If fill type changed away from custom, stop our managed effects and reset.
            -- Also reset lastEffectsState so vanilla re-evaluates its state machine next
            -- tick - without this, vanilla thinks effects are still running after our stop
            -- and won't restart them when switching to a vanilla fill type (HERBICIDE etc.).
            local lastFT = spec._soilManagedFillType
            if lastFT and lastFT ~= fillType then
                stopSprayerEffects(sprayerSelf)
                spec._soilManagedFillType = nil
                spec._soilEffectsActive   = nil
                spec.lastEffectsState     = nil
            end

            -- Fold detection - computed once, applied to both vanilla and custom paths below.
            -- Mirror vanilla Foldable line 1286: working position is dir==-1,fa==0 OR dir==1,fa==1.
            -- turnOnFoldDirection defaults to 1 or -1 (never 0 after Foldable init); if somehow
            -- nil, fall back to animation-only detection (0 < fa < 1).
            local isFolded = false
            if sprayerSelf.spec_foldable then
                local foldSpec = sprayerSelf.spec_foldable
                local fa  = foldSpec.foldAnimTime
                local dir = foldSpec.turnOnFoldDirection
                if fa ~= nil then
                    if dir ~= nil then
                        isFolded = (dir == -1 and fa ~= 0) or (dir == 1 and fa ~= 1)
                    else
                        isFolded = fa > 0 and fa < 1
                    end
                end
            end

            if not vanillaFillType then
                return
            end

            -- getAreEffectsVisible() uses a 100ms window on lastSprayTime; if processSprayerArea
            -- isn't running (vehicle stopped or empty) that window expires naturally - no speed
            -- check needed. The speed check broke trailed spreaders whose getLastSpeed() returns 0.
            local effectsVisible = sprayerSelf:getAreEffectsVisible()

            if isFolded then effectsVisible = false end

            -- Stop path: suppress every tick (no state-change guard).
            -- vanilla onUpdateTick runs before us (appendedFunction) and can
            -- restart effects each tick, so we must cancel every tick - same
            -- reason the vanilla fill type path at line ~4725 does the same.
            if not effectsVisible then
                stopSprayerEffects(sprayerSelf)
                if spec._soilEffectsActive ~= false then
                    spec._soilEffectsActive   = false
                    spec._soilManagedFillType = fillType
                    SoilLogger.debug("SprayerVisual: stopped effects (fillType=%d)", fillType)
                end
                return
            end

            -- Per-tick VWW section effect correction.
            -- startSprayerEffects handles the initial start (state change). This loop handles
            -- dynamic suppression changes: stops effects on sections suppressed by Smart Sensor,
            -- boundary enforcement, or overlap prevention; restarts them when un-suppressed.
            -- Does NOT stop sections that VWW set to isActive=false for its own reasons
            -- (overlap prevention, width control, "no width" mode) - those are VWW's concern.
            do
                local vwwS = sprayerSelf.spec_variableWorkWidth
                if vwwS and vwwS.sections then
                    local sfSuppressed      = sprayerSelf._sfSuppressedSections       or {}
                    local overlapSuppressed = sprayerSelf._sfOverlapSuppressedSections or {}
                    for i, section in ipairs(vwwS.sections) do
                        if section.effects and #section.effects > 0 then
                            if sfSuppressed[i] or overlapSuppressed[i] then
                                -- Positively suppressed by our system: stop nozzle animation
                                g_effectManager:stopEffects(section.effects)
                            elseif section.isActive then
                                -- Active and not suppressed: ensure running (handles un-suppress)
                                g_effectManager:setEffectTypeInfo(section.effects, vanillaFillType)
                                g_effectManager:startEffects(section.effects)
                            end
                            -- isActive=false + not suppressed: VWW-managed, do not interfere
                        end
                    end

                    -- When ALL VWW sections are overlap-suppressed, also stop global effects.
                    -- Self-propelled boom sprayers (e.g. Agri-Dino) have a non-VWW centre
                    -- work area whose spray comes from spec.effects / sprayTypes - the
                    -- per-section loop above never reaches those.
                    local overlapSuppressed2 = sprayerSelf._sfOverlapSuppressedSections
                    if overlapSuppressed2 and #vwwS.sections > 0 then
                        local allSuppressed = true
                        for i = 1, #vwwS.sections do
                            if not overlapSuppressed2[i] then allSuppressed = false; break end
                        end
                        if allSuppressed then
                            g_effectManager:stopEffects(spec.effects)
                            for _, st in ipairs(spec.sprayTypes or {}) do
                                g_effectManager:stopEffects(st.effects)
                            end
                            sprayerSelf._sfWasAllOverlapSuppressed = true
                            SoilLogger.debug("[OverlapPrev] allSuppressed=%d → global effects stopped", #vwwS.sections)
                            return  -- skip start path - nothing unsuppressed to start
                        elseif sprayerSelf._sfWasAllOverlapSuppressed then
                            -- Transitioning out of full suppression: force global effect restart
                            sprayerSelf._sfWasAllOverlapSuppressed = nil
                            spec._soilEffectsActive = nil
                        end
                    end
                end
            end

            -- Start path: only act on state change to avoid per-tick overhead
            if spec._soilEffectsActive then return end

            spec._soilEffectsActive   = true
            spec._soilManagedFillType = fillType
            startSprayerEffects(sprayerSelf, vanillaFillType)
            SoilLogger.debug("SprayerVisual: started effects (fillType=%d → vanilla=%d)", fillType, vanillaFillType)
        end
    )
    self:register(Sprayer, "onUpdateTick", original, "Sprayer.onUpdateTick (sprayer visual effects)")

    local count = 0
    for _ in pairs(remap) do count = count + 1 end
    SoilLogger.info("[OK] Sprayer visual effect hook installed on onUpdateTick - %d custom fill types", count)
    return true
end

-- =========================================================
-- HOOK 12: Client Joined (FSBaseMission.onConnectionFinished)
-- =========================================================
--- Hooks FSBaseMission.onConnectionFinished to send soil data to a newly joined client
---@return boolean success
function HookManager:installClientJoinHook()
    -- FSBaseMission.onConnectionFinished does not exist in FS25.
    -- The correct FS25 pattern is addModEventListener with an onClientJoined(connection)
    -- method, which the C++ engine calls on all registered mod event listeners
    -- when a new client successfully connects to the server.
    local listener = {
        onClientJoined = function(self, connection)
            if not g_SoilFertilityManager or
               not g_SoilFertilityManager.soilSystem or
               not g_SoilFertilityManager.settings.enabled then
                return
            end
            -- Server only - send full state to the connecting client
            if g_server ~= nil and connection then
                local success, errorMsg = pcall(function()
                    g_SoilFertilityManager.soilSystem:onClientJoined(connection)
                end)
                if not success then
                    SoilLogger.error("Client join hook failed: %s", tostring(errorMsg))
                end
            end
        end
    }
    addModEventListener(listener)
    -- Store reference so uninstallAll can remove it
    self._clientJoinListener = listener
    SoilLogger.info("[OK] Client join hook installed (addModEventListener/onClientJoined)")
    return true
end

-- =========================================================
-- UTILITY: Boom Cell Sweep (issue #362)
-- =========================================================
--- Collect world positions spanning the spray boom's lateral extent by reading
--- work-area start/end nodes on the vehicle and all attached implements.
--- Used to mark every 10 m cell the boom passes over - not just the rootNode cell.
---
--- Falls back to nil when no spanning node pair is found (caller marks only rootNode).
---@param vehicle table  The sprayer vehicle (self in the spray hook)
---@param rootX   number  Vehicle root-node world X
---@param rootZ   number  Vehicle root-node world Z
---@return table|nil  Array of {x=, z=} world positions, or nil if span < 2 nodes
function HookManager:getBoomCellPositions(vehicle, rootX, rootZ)
    local cellSize = SoilConstants.ZONE.CELL_SIZE
    local xs, zs = {}, {}

    -- #1039: the cells and the boom line come from ONE collector. This used to be an
    -- inline copy of _collectBoomNodes, so a fix to one left the other wide.
    for _, node in ipairs(self:_collectBoomNodes(vehicle)) do
        local ok, x, _, z = pcall(getWorldTranslation, node)
        if ok and x then table.insert(xs, x); table.insert(zs, z) end
    end

    if #xs < 2 then
        -- Fallback for broadcast spreaders (e.g. Bredal K105): work area nodes are
        -- co-located at the implement centre, giving a near-zero span.  Use the
        -- implement's working width to generate a proper sweep so coverage tracks
        -- correctly (#758); the active spray type's width, like the boom line (#1039).
        local implWW = self:_implWorkingWidth(vehicle)
        if implWW and implWW > 0 then
            local halfW = implWW * 0.5
            local pts = {}
            -- Detect travel direction from vehicle rotation; default east-west sweep.
            local _, _, yRot = getWorldRotation(vehicle.rootNode)
            if yRot and (math.abs(yRot) > math.pi * 0.25 and math.abs(yRot) < math.pi * 0.75) then
                -- travelling roughly north-south: sweep along Z
                local z = rootZ - halfW
                while z <= rootZ + halfW + cellSize * 0.5 do
                    table.insert(pts, {x = rootX, z = z})
                    z = z + cellSize
                end
            else
                -- default: sweep along X
                local x = rootX - halfW
                while x <= rootX + halfW + cellSize * 0.5 do
                    table.insert(pts, {x = x, z = rootZ})
                    x = x + cellSize
                end
            end
            table.insert(pts, {x = rootX, z = rootZ})
            return (#pts > 1) and pts or nil
        end
        return nil
    end

    local minX, maxX = xs[1], xs[1]
    local minZ, maxZ = zs[1], zs[1]
    for _, x in ipairs(xs) do minX = math.min(minX, x); maxX = math.max(maxX, x) end
    for _, z in ipairs(zs) do minZ = math.min(minZ, z); maxZ = math.max(maxZ, z) end

    local spanX = maxX - minX
    local spanZ = maxZ - minZ
    -- Only sweep if the detected span is meaningfully wider than one cell
    if math.max(spanX, spanZ) < cellSize * 0.5 then return nil end

    local halfCell = cellSize * 0.5
    local pts = {}

    if spanX >= spanZ then
        -- Boom runs primarily east-west: sweep along X
        local x = minX
        while x <= maxX + halfCell do
            table.insert(pts, {x = x, z = rootZ})
            x = x + cellSize
        end
    else
        -- Boom runs primarily north-south: sweep along Z
        local z = minZ
        while z <= maxZ + halfCell do
            table.insert(pts, {x = rootX, z = z})
            z = z + cellSize
        end
    end

    -- Always include the root cell so the center section has a stamp to check.
    -- The sweep may skip it depending on alignment with the 10 m grid.
    table.insert(pts, {x = rootX, z = rootZ})

    return (#pts > 1) and pts or nil
end

-- =========================================================
-- RSF-836: the true boom line, derived the way the engine derives a working width
-- =========================================================
-- paintBoomStrip used to take its boom line off the ends of the cell sweep array,
-- whose last element is ALWAYS the vehicle root and whose extent is a world-axis
-- projection, so it painted half the boom, foreshortened by the heading cosine.
-- The true line is derived in the vehicle's own frame, exactly like the base game
-- computes workArea.workWidth (WorkArea.lua:307-314): every collected node is
-- transformed into components[1].node, the min and max local X are the boom's
-- lateral extent, and those two nodes are the endpoints. No node is classified,
-- because the engine is symmetric in width/height and local X is lateral by the
-- working-width definition, not by any modelling convention.

-- The frame is components[1].node explicitly, NOT rootNode: it is the frame the
-- engine spans for working width. rootNode is a defensive last resort only when a
-- vehicle has no components array at all. The old fallback branch's
-- getWorldRotation(vehicle.rootNode) read is not inherited.

--- #1039: the spray type obj is spreading now, through the vehicle's own
--- getActiveSprayType (Sprayer.lua:626-648: the first spray type whose fill types
--- hold the tank's fill type, with Foldable's folding-configuration gate at
--- Foldable.lua:1164-1176). nil for a non-sprayer or when none is active.
function HookManager:_activeSprayType(obj)
    if obj == nil or type(obj.getActiveSprayType) ~= "function" then return nil end
    local ok, sprayType = pcall(obj.getActiveSprayType, obj)
    if ok and type(sprayType) == "table" then return sprayType end
    return nil
end

--- #1039: whether a work area belongs to the pass the active spray type makes. The
--- engine's rule (Sprayer:getIsWorkAreaActive, Sprayer.lua:726-734): a work area that
--- names another spray type is idle. One that names none, or a machine with no
--- active spray type, always belongs.
function HookManager.workAreaInPass(workArea, activeSprayType)
    return workArea.sprayType == nil or activeSprayType == nil
        or activeSprayType.index == workArea.sprayType
end

--- #1039: whether obj's variable-width sections govern this pass. For a spray type
--- that does not support variable work width the engine switches the sections off
--- and sets every one to full width (Sprayer:onSprayTypeChange, Sprayer.lua:1034-1041;
--- VariableWorkWidth.lua:290-296), so they are all isActive and say nothing about
--- where the product lands (lime on the Streumaster FW 212 TD Profi).
function HookManager.sectionsInPass(obj, activeSprayType)
    local vww = obj and obj.spec_variableWorkWidth
    if not (vww and vww.sections and #vww.sections > 0) then return false end
    return activeSprayType == nil or activeSprayType.supportsVariableWorkWidth ~= false
end

--- #1039: HookManager.sectionsInPass for obj's own active spray type.
function HookManager:_isSectionedPass(obj)
    return HookManager.sectionsInPass(obj, self:_activeSprayType(obj))
end

--- Collect the boom's spanning node references (workArea corners + active VWW
--- section tips) from a vehicle and its attached implements. Inactive VWW sections
--- are excluded on purpose: their nodes sit at the boom tip whether or not they are
--- spraying, so including them would inflate the line back to full width in Partial
--- Width mode (#475/#476). The one node set for both the cell sweep
--- (getBoomCellPositions) and the boom line (getBoomLineEndpoints).
---
--- #1039: only the pass the active spray type makes, read per object because every
--- attached implement has its own. A work area for another spray type is left out,
--- and so are the sections when the spray type does not use them. Lime on the
--- Streumaster was tracked at the fertilizer sections' 42 m instead of its own 15 m
--- work area, and the Bredal K105 at its outermost 30 m in every configuration.
function HookManager:_collectBoomNodes(vehicle)
    local nodes = {}
    local function addNode(node)
        if node then nodes[#nodes + 1] = node end
    end
    local function collectFromObj(obj)
        if not obj then return end
        local activeSprayType = self:_activeSprayType(obj)
        -- WorkArea corner nodes. FS25 work areas are defined by start/width/height nodes
        -- (confirmed in SDK Combine/Baler/CropSensor): 'width' is the lateral boom edge,
        -- 'height' the forward edge. Reading a non-existent 'end' collapsed a broadcast
        -- spreader without VariableWorkWidth to the single start node (#626).
        if obj.spec_workArea and obj.spec_workArea.workAreas then
            for _, wa in ipairs(obj.spec_workArea.workAreas) do
                if HookManager.workAreaInPass(wa, activeSprayType) then
                    addNode(wa.start)
                    addNode(wa.width)
                    addNode(wa.height)
                end
            end
        end
        -- VWW section maxWidthNodes capture the outer boom edge of each section:
        -- workArea nodes are often co-located at the centre on boom sprayers.
        if HookManager.sectionsInPass(obj, activeSprayType) then
            for _, section in ipairs(obj.spec_variableWorkWidth.sections) do
                if section.isActive ~= false and section.maxWidthNode then
                    addNode(section.maxWidthNode)
                end
            end
        end
    end
    collectFromObj(vehicle)
    if vehicle.spec_attacherJoints and vehicle.spec_attacherJoints.attachedImplements then
        for _, impl in ipairs(vehicle.spec_attacherJoints.attachedImplements or {}) do
            collectFromObj(impl and impl.object)
        end
    end
    return nodes
end

-- =========================================================
-- MAINTENANCE row 229: a switched-off section does not stamp
-- =========================================================
-- The cell sweep is one span from the min to the max collected node, so a section
-- switched off in the middle of the boom lies inside it, and a work area's corners
-- hold a switched-off edge section in it (workAreaInPass is a spray-type test only).
-- #475/#476 (RSF-836 invariant 1) decided that a switched-off section does not stamp.
--
-- "Off" is the state a section had before Soil's own per-tick section logic ran: the
-- player's width, the engine, or another mod such as CoursePlay. The section state
-- preserver saves it at the start of the tick (_sfSavedSectionStates), and the stamp
-- runs inside the same tick's onEndWorkAreaProcessing, before the preserver restores
-- and clears it. So Soil's own See & Spray, Smart Sensor, overlap and boundary
-- suppressions keep stamping as before (ruled 2026-10-06, Option B).
--
-- Only the stamp is filtered. getBoomCellPositions returns what it always did, so the
-- boom paint and the burn metering that share its points are untouched, and with no
-- section off nothing here runs: a full-width pass stamps exactly what it did.

--- The lateral ground each section covers, in obj's own frame (local X, the engine's
--- working-width axis, WorkArea.lua:307-314, the frame getBoomLineEndpoints uses).
--- A work area tied to the section (workArea.sectionIndex, which the engine idles
--- while the section is off, VariableWorkWidth.lua:377-383) gives it exactly, from its
--- nodes. Otherwise a side section reaches from the next tip inward on its side (or
--- the frame's centre line) out to its own maxWidthNode, and a centre section covers
--- its tip either side. A section with neither has no known ground. Returns
--- [sectionIndex] = { lo, hi } and [sectionIndex] = the local Z (along the travel) of
--- the nodes that gave it: the boom line at that section.
function HookManager.sectionLateralExtents(obj, frame, activeSprayType)
    local sections = obj.spec_variableWorkWidth.sections
    local fwdSum, fwdN = {}, {}
    local function lat(node, i)
        local ok, x, _, z = pcall(localToLocal, node, frame, 0, 0, 0)
        if ok and type(x) == "number" then
            if type(z) == "number" then
                fwdSum[i] = (fwdSum[i] or 0) + z
                fwdN[i] = (fwdN[i] or 0) + 1
            end
            return x
        end
        return nil
    end
    local ground = {}
    local workAreas = obj.spec_workArea and obj.spec_workArea.workAreas
    if workAreas then
        for _, wa in ipairs(workAreas) do
            local i = wa.sectionIndex
            if i ~= nil and sections[i] ~= nil and HookManager.workAreaInPass(wa, activeSprayType) then
                local corners = { wa.start, wa.width, wa.height }
                for k = 1, 3 do
                    local x = corners[k] ~= nil and lat(corners[k], i) or nil
                    if x then
                        local g = ground[i]
                        if g == nil then
                            ground[i] = { x, x }
                        else
                            g[1] = math.min(g[1], x)
                            g[2] = math.max(g[2], x)
                        end
                    end
                end
            end
        end
    end
    local tips = {}
    for i, section in ipairs(sections) do
        if ground[i] == nil and section.maxWidthNode ~= nil then
            local t = lat(section.maxWidthNode, i)
            if t then tips[#tips + 1] = { i = i, t = t, centre = section.isCenter == true } end
        end
    end
    local centreHalf = 0
    for _, a in ipairs(tips) do
        if a.centre and math.abs(a.t) > 0 then
            centreHalf = math.max(centreHalf, math.abs(a.t))
            ground[a.i] = { -math.abs(a.t), math.abs(a.t) }
        end
    end
    for _, a in ipairs(tips) do
        if not a.centre then
            local reach = math.abs(a.t)
            local inner = (centreHalf < reach) and centreHalf or 0
            for _, b in ipairs(tips) do
                if not b.centre and b.i ~= a.i and (b.t > 0) == (a.t > 0) then
                    local r = math.abs(b.t)
                    if r < reach and r > inner then inner = r end
                end
            end
            local sign = (a.t > 0) and 1 or -1
            ground[a.i] = (sign > 0) and { inner, reach } or { -reach, -inner }
        end
    end
    local fwd = {}
    for i in pairs(ground) do
        if fwdN[i] then fwd[i] = fwdSum[i] / fwdN[i] end
    end
    return ground, fwd
end

--- sectionLateralExtents, with the outermost section on each side also owning
--- everything beyond it, which is where a boom-wide work area's corners sit (the
--- stamp's ground, MAINTENANCE row 229). Returns [sectionIndex] = { lo, hi }.
function HookManager.sectionLateralGround(obj, frame, activeSprayType)
    local extents = HookManager.sectionLateralExtents(obj, frame, activeSprayType)
    local ground = {}
    for i, e in pairs(extents) do ground[i] = { e[1], e[2] } end
    local outer = {}   -- [1] = outermost on the +X side, [-1] = on the -X side
    for i, g in pairs(ground) do
        local side = (g[1] >= 0) and 1 or ((g[2] <= 0) and -1 or 0)
        if side ~= 0 then
            local reach = (side > 0) and g[2] or -g[1]
            if outer[side] == nil or reach > outer[side].reach then outer[side] = { i = i, reach = reach } end
        end
    end
    if outer[1] then ground[outer[1].i][2] = math.huge end
    if outer[-1] then ground[outer[-1].i][1] = -math.huge end
    return ground
end

-- =========================================================
-- MAINTENANCE row 232: each section reads the ground under itself
-- =========================================================
-- Smart Sensor, See & Spray and Variable Rate each decided a section from one point
-- halfway between the vehicle root and the section's tip, so an outer section read
-- the ground inside an inner section's strip and the outer half of the boom was never
-- read. They now read points on the boom line across the section's own width.
HookManager.SECTION_SAMPLE_POINTS = 3

--- Where the sprayer hooks read the ground under each section this tick, in world
--- space: [sectionIndex] = { centre, then the others across its width }, each {x=, z=},
--- spaced evenly across the section's own lateral ground on its boom line. A section
--- whose ground is unknown gets one point, the boom-line centre (the preserver's) or
--- the root. Cached on the sprayer per mission time and root position.
function HookManager:sectionSamplePoints(sprayer)
    local vww = sprayer.spec_variableWorkWidth
    local sections = vww and vww.sections or {}
    local now = g_currentMission and g_currentMission.time or 0
    local rx, rz = sprayer._sfRootX, sprayer._sfRootZ
    local cache = sprayer._sfSectionSampleCache
    if cache and cache.t == now and cache.rx == rx and cache.rz == rz then return cache.points end

    local fallback = {
        x = sprayer._sfBoomCentreX or rx or 0,
        z = sprayer._sfBoomCentreZ or rz or 0,
    }
    local points = {}
    local frame = sprayer.components and sprayer.components[1] and sprayer.components[1].node or sprayer.rootNode
    local extents, fwd = {}, {}
    if frame ~= nil and #sections > 0 then
        extents, fwd = HookManager.sectionLateralExtents(sprayer, frame, self:_activeSprayType(sprayer))
    end
    local n = HookManager.SECTION_SAMPLE_POINTS
    local middle = math.floor(n / 2) + 1
    for i = 1, #sections do
        local e, f = extents[i], fwd[i]
        local list = nil
        if e and f then
            local at = {}
            for k = 1, n do
                local lat = e[1] + (k - 0.5) / n * (e[2] - e[1])
                local ok, wx, _, wz = pcall(localToWorld, frame, lat, 0, f)
                if ok and type(wx) == "number" and type(wz) == "number" then
                    at[k] = { x = wx, z = wz }
                end
            end
            if at[middle] then
                list = { at[middle] }
                for k = 1, n do
                    if k ~= middle and at[k] then list[#list + 1] = at[k] end
                end
            end
        end
        points[i] = list or { fallback }
    end
    sprayer._sfSectionSampleCache = { t = now, rx = rx, rz = rz, points = points }
    return points
end

--- The lateral ground only obj's switched-off sections cover, as { frame, y, off }
--- where off is a list of { lo, hi }; nil when none of obj's sections is off.
function HookManager:_switchedOffGround(obj, activeSprayType)
    local sections = obj.spec_variableWorkWidth.sections
    local saved = obj._sfSavedSectionStates
    local isOn, anyOff = {}, false
    for i, section in ipairs(sections) do
        local s = saved and saved[i]
        if s == nil then s = section.isActive ~= false end
        isOn[i] = s and true or false
        if not isOn[i] then anyOff = true end
    end
    if not anyOff then return nil end
    local frame = obj.components and obj.components[1] and obj.components[1].node or obj.rootNode
    if frame == nil then return nil end
    local ground = HookManager.sectionLateralGround(obj, frame, activeSprayType)
    local offs, ons = {}, {}
    for i = 1, #sections do
        local g = ground[i]
        if g then
            if isOn[i] then ons[#ons + 1] = g else offs[#offs + 1] = { g[1], g[2] } end
        elseif isOn[i] then
            -- A spraying section whose ground is unknown could reach any of it, so
            -- nothing is left out.
            return nil
        end
    end
    -- What only the switched-off sections cover: each off interval minus every on one.
    local off = offs
    for _, on in ipairs(ons) do
        local rest = {}
        for _, piece in ipairs(off) do
            if on[2] < piece[1] or on[1] > piece[2] then
                rest[#rest + 1] = piece
            else
                if piece[1] < on[1] then rest[#rest + 1] = { piece[1], on[1] } end
                if on[2] < piece[2] then rest[#rest + 1] = { on[2], piece[2] } end
            end
        end
        off = rest
    end
    if #off == 0 then return nil end
    -- Neighbouring switched-off sections are one stretch of ground.
    table.sort(off, function(a, b) return a[1] < b[1] end)
    local merged = { off[1] }
    for k = 2, #off do
        local last, piece = merged[#merged], off[k]
        if piece[1] <= last[2] then
            if piece[2] > last[2] then last[2] = piece[2] end
        else
            merged[#merged + 1] = piece
        end
    end
    off = merged
    local ok, _, fy = pcall(getWorldTranslation, frame)
    return { frame = frame, y = (ok and fy) or 0, off = off }
end

--- The switched-off ground of every object whose sections govern this pass (vehicle and
--- its attached implements, each as _switchedOffGround gives it); nil when nothing is
--- left out: no governing section is off, or a governing object with every section on
--- keeps every point. Shared by cellsToStamp and the overlap record (MAINTENANCE 234).
function HookManager:_switchedOffGrounds(vehicle)
    local grounds = {}
    local function fromObj(obj)
        if not obj then return true end
        local activeSprayType = self:_activeSprayType(obj)
        if not HookManager.sectionsInPass(obj, activeSprayType) then return true end
        local g = self:_switchedOffGround(obj, activeSprayType)
        if g == nil then return false end   -- a boom with every section on keeps every point
        grounds[#grounds + 1] = g
        return true
    end
    if not fromObj(vehicle) then return nil end
    if vehicle.spec_attacherJoints and vehicle.spec_attacherJoints.attachedImplements then
        for _, impl in ipairs(vehicle.spec_attacherJoints.attachedImplements) do
            if not fromObj(impl and impl.object) then return nil end
        end
    end
    if #grounds == 0 then return nil end
    return grounds
end

--- MAINTENANCE row 229: the points markBoomCells may stamp. pts is the tick's cell
--- sweep (getBoomCellPositions), an axis-aligned line through the vehicle root. A
--- point is left out only when the sweep line's whole stretch through its 10 m cell
--- lies on ground that only switched-off sections cover, so a cell any sprayed ground
--- reaches is still stamped (the 10 m resolution is the zone grid's, as built), and the
--- cells stamped are always a subset of the ones the sweep alone would stamp. Returns
--- pts itself when no section that governs this pass is off.
function HookManager:cellsToStamp(vehicle, pts)
    if pts == nil or #pts < 2 or vehicle == nil then return pts end
    local grounds = self:_switchedOffGrounds(vehicle)
    if grounds == nil then return pts end

    local cellSize = SoilConstants.ZONE.CELL_SIZE
    local alongX = pts[1].z == pts[2].z
    local function wholeStretchOff(g, ax, az, bx, bz)
        local okA, la = pcall(worldToLocal, g.frame, ax, g.y, az)
        local okB, lb = pcall(worldToLocal, g.frame, bx, g.y, bz)
        if not (okA and okB and type(la) == "number" and type(lb) == "number") then return false end
        local lo, hi = math.min(la, lb), math.max(la, lb)
        for _, piece in ipairs(g.off) do
            if lo >= piece[1] and hi <= piece[2] then return true end
        end
        return false
    end
    local out = {}
    for _, pt in ipairs(pts) do
        local ax, az, bx, bz
        if alongX then
            ax = math.floor(pt.x / cellSize) * cellSize
            bx, az, bz = ax + cellSize, pt.z, pt.z
        else
            az = math.floor(pt.z / cellSize) * cellSize
            bz, ax, bx = az + cellSize, pt.x, pt.x
        end
        local leaveOut = true
        for _, g in ipairs(grounds) do
            if not wholeStretchOff(g, ax, az, bx, bz) then leaveOut = false; break end
        end
        if not leaveOut then out[#out + 1] = pt end
    end
    return out
end

--- [SF-934] Record where a tillage / sowing tick actually worked, for the additive
--- strip painter in SoilFertilitySystem:vmLocalBump.
---
--- The root node on its own is a single point: it carries no working width and no
--- heading, so any painter seeded from it can only stamp a fixed square, which is
--- what made the nutrient change depend on travel direction (#934). The work line is
--- the same lateral span the sprayer painter uses, derived from the work-area
--- start/width/height nodes that every tillage implement has, so the painted strip
--- follows the real working width at any heading. fieldId keys the sweep anchor so a
--- pass on one field never links to a pass on another.
---@param vehicle table    the implement whose work area defines the span
---@param x number         root-node world X (kept for the coarse zone-grid consumers)
---@param z number         root-node world Z
---@param fieldId number   the field this tick worked
function HookManager:_recordTillagePoint(vehicle, x, z, fieldId)
    local ss = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    if ss == nil then return end
    ss._lastTillageX = x
    ss._lastTillageZ = z
    ss._lastTillageFieldId = fieldId
    ss._lastTillageLine = self:getBoomLineEndpoints(vehicle, x, z)
end

--- #1039: obj's working width for the pass its active spray type makes, sized the
--- way the engine sizes usage (Sprayer:getSprayerUsage, Sprayer.lua:503-523) and the
--- usage override does: the active spray type's usageScale, else the machine's; the
--- named work area's width when it has one, else workingWidth. nil for a non-sprayer.
function HookManager:_sprayTypeWorkingWidth(obj)
    local spec_s = obj and obj.spec_sprayer
    if not spec_s then return nil end
    local usScale = spec_s.usageScale
    local activeSprayType = self:_activeSprayType(obj)
    if activeSprayType and activeSprayType.usageScale then
        usScale = activeSprayType.usageScale
    end
    if not usScale then return nil end
    local ww = usScale.workingWidth
    if usScale.workAreaIndex ~= nil and type(obj.getWorkAreaWidth) == "function" then
        local okW, w = pcall(obj.getWorkAreaWidth, obj, usScale.workAreaIndex)
        if okW and type(w) == "number" and w > 0 then ww = w end
    end
    return ww
end

--- The implement working width used by the fallback (broadcast spreader whose work
--- area nodes are co-located at the centre, so no lateral span exists). Both the
--- cell sweep and the boom line fall back through here.
function HookManager:_implWorkingWidth(vehicle)
    local ww = self:_sprayTypeWorkingWidth(vehicle)
    if not ww and vehicle and vehicle.spec_attacherJoints and vehicle.spec_attacherJoints.attachedImplements then
        for _, impl in ipairs(vehicle.spec_attacherJoints.attachedImplements) do
            ww = self:_sprayTypeWorkingWidth(impl and impl.object)
            if ww then break end
        end
    end
    return ww
end

--- The true boom endpoints in world space: { ax, az, bx, bz }. Derived in the
--- vehicle's own frame from the same node set the cell sweep uses, so a diagonal
--- pass needs no heading handling and the painted length is the real boom length
--- at any heading. Falls back to the working-width half span laid along the frame's
--- local X when no lateral span exists. Returns nil when nothing can be derived.
function HookManager:getBoomLineEndpoints(vehicle, _rootX, _rootZ)
    if not vehicle then return nil end
    local frame = nil
    if vehicle.components then
        local c = vehicle.components[1]
        frame = c and c.node or nil
    end
    if frame == nil then frame = vehicle.rootNode end
    if frame == nil then return nil end

    local nodes = self:_collectBoomNodes(vehicle)
    if #nodes >= 2 then
        local minNode, maxNode, minLX, maxLX = nil, nil, nil, nil
        for _, n in ipairs(nodes) do
            local lx = 0
            pcall(function() local x, _, _ = localToLocal(n, frame, 0, 0, 0); lx = x end)
            if minLX == nil or lx < minLX then minLX, minNode = lx, n end
            if maxLX == nil or lx > maxLX then maxLX, maxNode = lx, n end
        end
        if minNode ~= nil and maxNode ~= nil then
            local ax, _, az = getWorldTranslation(minNode)
            local bx, _, bz = getWorldTranslation(maxNode)
            return { ax = ax, az = az, bx = bx, bz = bz }
        end
        return nil
    end

    -- Fallback: no spanning node pair. Lay the working-width half span along the
    -- frame's own local X axis and transform it out, which carries the vehicle's
    -- real orientation instead of quantising onto a world axis.
    local ww = self:_implWorkingWidth(vehicle)
    if not ww or ww <= 0 then return nil end
    local halfW = ww * 0.5
    local ax, _, az = localToWorld(frame, -halfW, 0, 0)
    local bx, _, bz = localToWorld(frame, halfW, 0, 0)
    return { ax = ax, az = az, bx = bx, bz = bz }
end