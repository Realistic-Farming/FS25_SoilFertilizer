-- Server planner for mineral fertilizer and stock herbicide. The mission owner
-- must provide the same fine-grid authority for readiness, field and access
-- reads. Construction does not publish the adapter or enable a vehicle mode.
do
SoilSpotPlanner = {}

local nutrients = {
    { key = "N", layer = "nitrogen" },
    { key = "P", layer = "phosphorus" },
    { key = "K", layer = "potassium" },
}

local function positive(n)
    return type(n) == "number" and n > 0 and n < math.huge
end

local function productConversion(product, fill, sprayType)
    if product.name == "FERTILIZER" or product.name == "LIQUIDFERTILIZER" then return 1 end
    local hooks = HookManager
    local resolve = hooks and hooks.resolveSpotNativeSprayRoute
    if type(resolve) ~= "function" then return nil end
    local real, native, kind = resolve(fill)
    if not positive(real) or real % 1 ~= 0 or not positive(native)
        or native % 1 ~= 0 or native ~= sprayType
        or kind ~= "NATIVE_RASTER" then return nil end
    if hooks.isDryProductName(product.name) then
        local density = hooks.rateKgPerLiter(product)
        if not positive(density) then return nil end
        return density, resolve, real
    end
    return 1, resolve, real
end

local function herbicideRate(vehicle, product, sprayType)
    local hooks = HookManager
    local route = hooks and hooks.resolveSpotNativeSprayRoute
    local rate = hooks and hooks.getMapBaseRate
    if product.name ~= "HERBICIDE" or type(route) ~= "function" or type(rate) ~= "function" then return nil end
    local real, native, kind = route(product.index)
    if kind ~= "NATIVE_HERBICIDE" or not positive(real) or real ~= sprayType or real ~= native then return nil end
    local value = rate(vehicle, product)
    if HookManager == hooks and hooks.resolveSpotNativeSprayRoute == route and hooks.getMapBaseRate == rate
        and type(value) == "table" and value.unit == "liquid" and positive(value.value) then
        return value.value / 10000, route, rate
    end
end

local function serverVehicle(mission, vehicle)
    return g_currentMission == mission and g_server ~= nil
        and type(vehicle) == "table" and vehicle.isServer == true
end

local function sameCoverageSession(before, now)
    if now == nil then return false end
    for key, value in pairs(before) do
        if now[key] ~= value then return false end
    end
    for key in pairs(now) do
        if before[key] == nil then return false end
    end
    return true
end

-- Use the existing mineral AUTO deficit scale and rate steps. For an
-- indivisible section the input is the area-weighted deficit of its
-- measured 2 m cells. At-target cells still take the physical dose if the
-- section opens, and contribute a zero deficit to this calculation.
local function autoMultiplier(area, cells, profile)
    local areaM2, weighted = 0, 0
    local totalWeight = profile.N + profile.P + profile.K
    for index, swept in ipairs(area.cells) do
        if area.creditMask[index] then
            local cell = cells[swept.gx .. ":" .. swept.gz]
            if cell == nil or cell.before == nil or cell.cropTargets == nil then return nil end
            local deficit = 0
            for _, nutrient in ipairs(nutrients) do
                local strength = profile[nutrient.key]
                if strength > 0 then
                    local target = cell.cropTargets[nutrient.layer]
                    deficit = deficit + strength
                        * math.max(0, target - cell.before[nutrient.layer]) / target
                end
            end
            areaM2 = areaM2 + swept.area
            weighted = weighted + swept.area * deficit
        end
    end
    if areaM2 <= 0 or totalWeight <= 0 then return nil end
    local demand = math.min(1, weighted / (areaM2 * totalWeight))
    local desired = 0.2 + demand
    local best, distance = nil, math.huge
    for _, step in ipairs(SoilConstants.SPRAYER_RATE.STEPS) do
        local diff = math.abs(step - desired)
        if diff < distance then best, distance = step, diff end
    end
    return best
end

function SoilSpotPlanner.new(registry, authority)
    local mission = g_currentMission
    if mission == nil or g_server == nil or type(registry) ~= "table"
        or type(registry.geom) ~= "table" or registry.geom.cellSize ~= 2
        or type(registry.stores) ~= "table" or type(authority) ~= "table" then
        return nil, "SPOT_AUTHORITY_UNAVAILABLE"
    end
    for _, method in ipairs({ "isReady", "modeFor", "revision",
        "farmlandDomain", "resolve", "cellAccess" }) do
        if type(authority[method]) ~= "function" then
            return nil, "SPOT_AUTHORITY_UNAVAILABLE"
        end
    end
    local function registryReady()
        local hold = SoilFineGrid.holdState(registry)
        return hold ~= nil and not hold.held
            and SoilFineGrid.permissionRevision(registry) ~= nil
    end
    local validateMineralPilot = authority.verifiedStockMineralPilot
    if validateMineralPilot ~= nil and type(validateMineralPilot) ~= "function" then
        return nil, "SPOT_AUTHORITY_UNAVAILABLE"
    end
    local function ready()
        return authority.verifiedStockMineralPilot == validateMineralPilot and registryReady()
            and authority:isReady(mission, registry) == true
            and authority.verifiedStockMineralPilot == validateMineralPilot
    end
    local planner = {}
    local usesCoverage = type(authority.ownsCoverage) == "function" and authority:ownsCoverage() == true
    function planner:ownsCoverage() return usesCoverage end
    local function modeAndRate(vehicle, witness)
        local mode, multiplier, selectedFill, selectedSource, selectedIndex, primaryIndex = authority:modeFor(vehicle, witness)
        if mode == false then return false end
        if mode == "stockHerbicide" and type(authority.herbicideAt) == "function" then
            return mode, 1, selectedFill, selectedSource, selectedIndex, primaryIndex
        end
        if mode == "stockMineralFixed" then return mode, 1, selectedFill, selectedSource, selectedIndex, primaryIndex end
        if mode == "stockMineralAuto" and type(authority.cropAt) == "function" then
            return mode, 1, selectedFill, selectedSource, selectedIndex, primaryIndex
        end
        if mode == "stockMineralCropTarget" and type(authority.cropAt) == "function" then
            for _, step in ipairs(SoilConstants.SPRAYER_RATE.STEPS) do
                if step == multiplier and positive(step) then
                    return mode, step, selectedFill, selectedSource, selectedIndex, primaryIndex
                end
            end
        end
    end
    function planner:isArmed(vehicle)
        if not serverVehicle(mission, vehicle) then return false end
        local mode = modeAndRate(vehicle)
        if mode == false then return false end
        -- An enabled but unavailable mode must close before supply.
        if mode == nil or authority.verifiedStockMineralPilot ~= validateMineralPilot
            or not registryReady() then return nil end
        if authority:isReady(mission, registry) ~= true then
            if type(authority.isWaitingForPeers) == "function"
                and authority:isWaitingForPeers(mission, registry) == true
                and registryReady() and serverVehicle(mission, vehicle) then return true, "WAITING_FOR_PEERS" end
            return nil
        end
        if authority.verifiedStockMineralPilot ~= validateMineralPilot then return nil end
        return true
    end

    function planner:plan(vehicle, admission, liveRegistry)
        if liveRegistry ~= registry or self:isArmed(vehicle) ~= true or not ready()
            or type(admission) ~= "table" or not positive(admission.admittedCount) then
            return nil
        end
        local wap = vehicle.spec_sprayer and vehicle.spec_sprayer.workAreaParameters
        local manager = g_fillTypeManager
        local sfm = g_SoilFertilityManager
        local settings = sfm and sfm.settings
        if type(wap) ~= "table" or type(manager) ~= "table"
            or type(settings) ~= "table" or settings.enabled ~= true then return nil end
        local fill, source, index = wap.sprayFillType, wap.sprayVehicle,
            wap.sprayVehicleFillUnitIndex
        local product = manager:getFillTypeByIndex(fill)
        if type(product) ~= "table" or product.index ~= fill or type(product.name) ~= "string"
            or type(source) ~= "table" or not positive(index) or index % 1 ~= 0
            or source:getFillUnitFillType(index) ~= fill then return nil end
        local farm = vehicle:getActiveFarm()
        local revision = authority:revision()
        local mode, multiplier, selectedFill, selectedSource, selectedIndex, primaryIndex = modeAndRate(vehicle)
        if (selectedFill ~= nil and selectedFill ~= fill) or (selectedSource ~= nil and selectedSource ~= source)
            or (selectedIndex ~= nil and selectedIndex ~= index) then
            return nil
        end
        if not positive(farm) or farm % 1 ~= 0 or not positive(revision)
            or revision % 1 ~= 0 or not positive(multiplier) then return nil end

        local cfg = SoilConstants.SPRAYER_RATE
        local productName, sprayType = product.name, wap.sprayType
        local useOverlap = settings.overlapPrevention ~= false
        local herbicide = mode == "stockHerbicide"
        local replenishment = settings.replenishmentRate or 3
        local efficiency = settings.tuningFertilizerEfficiency or 3
        local litresPerM2, conversion, route, realSprayType, baseRate, readRate, readWeed, previewPressure, readBack
        local stagePressure, finishProtection
        local policy, effects, strengths = { kind = "belowAnyTarget", targets = {} }, {}, {}
        if herbicide then
            if settings.weedPressure ~= true then return nil end
            policy = { kind = "herbicideNeed" }
            readWeed = authority.herbicideAt
            previewPressure = authority.previewHerbicidePressure
            readBack = authority.beginHerbicideRasterReadback
            stagePressure = authority.prepareHerbicideLedger
            finishProtection = authority.finishHerbicideProtection
            litresPerM2, route, readRate = herbicideRate(vehicle, product, sprayType)
        else
            local profile = SoilConstants.FERTILIZER_PROFILES[productName]
            local base = cfg.BASE_RATES[productName]
            if type(profile) ~= "table" or profile.OM ~= nil or profile.pH ~= nil
                or type(base) ~= "table" then return nil end
            baseRate = base.value
            conversion, route, realSprayType = productConversion(product, fill, sprayType)
            local rr = SoilConstants.DIFFICULTY.REPLENISHMENT_MULTIPLIERS[replenishment] or 1
            local tuning = SoilConstants.TUNING.RATE_MULT
            local tune = tuning[efficiency] or tuning[3] or 1
            if not positive(conversion) or not positive(baseRate)
                or not positive(rr) or not positive(tune) then return nil end
            litresPerM2 = baseRate / conversion / 10000 * multiplier
            if mode ~= "stockMineralFixed" then policy.cropTargets = true end
            -- Soil's dry rates use kg/ha. The FillUnit meters engine litres.
            local cellHectares = registry.geom.cellSize ^ 2 / 10000
            for _, nutrient in ipairs(nutrients) do
                local target, strength = cfg.AUTO_RATE_TARGETS[nutrient.key], profile[nutrient.key]
                if type(strength) ~= "number" or strength < 0
                    or (strength ~= 0 and not positive(strength)) then return nil end
                strengths[nutrient.key] = strength
                if strength > 0 then
                    if registry.stores[nutrient.layer] == nil or not positive(target) then return nil end
                    local effect = strength * conversion * rr * tune / (1000 * cellHectares)
                    if not positive(effect) then return nil end
                    policy.targets[#policy.targets + 1] = { layer = nutrient.layer, target = target }
                    effects[#effects + 1] = { layer = nutrient.layer, perUnit = effect }
                end
            end
            if #effects == 0 then return nil end
        end
        if not positive(litresPerM2) then return nil end
        local invalid = false
        local canSelect = authority.fullSquareCapability
        local capabilities, selectsFullSquares = {}, false
        local readCapability
        if type(canSelect) == "function" then
            readCapability = function(area, index)
                local proof = canSelect(authority, mission, registry, vehicle, area, index)
                if type(proof) == "table" and proof.vehicle == vehicle and proof.workArea == area
                    and proof.nativeIndex == index and positive(proof.revision) and proof.revision % 1 == 0 then
                    return proof.revision
                end
            end
            for _, area in ipairs(admission.areas) do
                if area.admitted then
                    local proofRevision = readCapability(area.workArea, area.index)
                    capabilities[area.index] = { slot = area.workArea, revision = proofRevision }
                    selectsFullSquares = selectsFullSquares or proofRevision ~= nil
                end
            end
        end
        local function sameCapabilities()
            if authority.fullSquareCapability ~= canSelect then return false end
            if readCapability == nil then return true end
            local areas = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
            for index, proof in pairs(capabilities) do
                if type(areas) ~= "table" or areas[index] ~= proof.slot
                    or readCapability(proof.slot, index) ~= proof.revision then return false end
            end
            return true
        end
        local witness = selectedSource and { source = selectedSource, index = selectedIndex,
            fill = selectedFill, primary = primaryIndex } or nil
        local coverageSessions = {}
        local function coverageCurrent(fieldId, observe)
            local live = authority:coverageSnapshot(fieldId)
            local expected = coverageSessions[fieldId]
            if expected ~= nil then return sameCoverageSession(expected, live) end
            if observe and live ~= nil then coverageSessions[fieldId] = live; return true end
            return false
        end
        local function sameProduct(present)
            if herbicide then
                local current, resolver, reader = herbicideRate(vehicle, present, sprayType)
                return present == product and current == litresPerM2 and resolver == route and reader == readRate
                    and authority.herbicideAt == readWeed and settings.weedPressure == true
                    and authority.previewHerbicidePressure == previewPressure
                    and authority.beginHerbicideRasterReadback == readBack
                    and authority.prepareHerbicideLedger == stagePressure
                    and authority.finishHerbicideProtection == finishProtection
            end
            local nowConversion, nowRoute, nowReal = productConversion(present, fill, sprayType)
            local formula = SoilConstants.FERTILIZER_PROFILES[productName]
            local rate = cfg.BASE_RATES[productName]
            return type(formula) == "table" and formula.OM == nil and formula.pH == nil
                and formula.N == strengths.N and formula.P == strengths.P and formula.K == strengths.K
                and type(rate) == "table" and rate.value == baseRate
                and nowConversion == conversion and nowRoute == route and nowReal == realSprayType
        end
        local function stillCurrent()
            if invalid then return false end
            local ok, valid = pcall(function()
                local currentMode, currentMultiplier, currentFill, currentSource, currentIndex, primary =
                    modeAndRate(vehicle, witness)
                local present = manager:getFillTypeByIndex(fill)
                if type(present) ~= "table" or present.index ~= fill
                    or present.name ~= productName then return false end
                if not sameProduct(present) then return false end
                return sameCapabilities() and serverVehicle(mission, vehicle) and ready() and authority:revision() == revision
                    and currentMode == mode and currentMultiplier == multiplier
                    and currentFill == selectedFill and currentSource == selectedSource and currentIndex == selectedIndex
                    and primary == primaryIndex
                    and vehicle:getActiveFarm() == farm
                    and vehicle.spec_sprayer.workAreaParameters == wap
                    and wap.sprayFillType == fill and wap.sprayVehicle == source
                    and wap.sprayVehicleFillUnitIndex == index
                    and wap.sprayType == sprayType
                    and g_fillTypeManager == manager
                    and g_SoilFertilityManager == sfm and sfm.settings == settings
                    and settings.enabled == true
                    and (settings.overlapPrevention ~= false) == useOverlap
                    and (not usesCoverage or authority:ownsCoverage() == true)
                    and (settings.replenishmentRate or 3) == replenishment
                    and (settings.tuningFertilizerEfficiency or 3) == efficiency
            end)
            invalid = not ok or valid ~= true
            return not invalid
        end
        return { policy = policy, effects = effects, revision = revision,
            litresPerM2 = litresPerM2, vehicle = vehicle,
            mode = mode, profile = strengths,
            resolver = {
                epoch = function() return stillCurrent() and revision or 0 end,
                verifiedStockMineralPilot = type(validateMineralPilot) == "function" and function(candidate, slot, cell)
                    if candidate ~= vehicle or slot ~= index or not stillCurrent()
                        or authority.verifiedStockMineralPilot ~= validateMineralPilot then return false end
                    local allowed = validateMineralPilot(authority, vehicle, slot, cell)
                    return allowed == true and stillCurrent()
                        and authority.verifiedStockMineralPilot == validateMineralPilot
                end or nil,
                selectFullSquares = selectsFullSquares and function(index)
                    if index == nil then return stillCurrent() end
                    local proof = capabilities[index]
                    return proof ~= nil and proof.revision ~= nil
                end or nil,
                farmlandDomain = function()
                    if stillCurrent() then return authority:farmlandDomain() end
                end,
                resolve = function(gx, gz)
                    return authority:resolve(gx, gz)
                end,
                cellAccess = function(gx, gz, fieldId)
                    return authority:cellAccess(gx, gz, fieldId, farm)
                end,
                herbicideAt = herbicide and function(gx, gz, fieldId)
                    if not stillCurrent() then return nil end
                    local sample = readWeed(authority, gx, gz, fieldId, farm)
                    if stillCurrent() then return sample end
                end or nil,
                previewHerbicidePressure = type(previewPressure) == "function" and function(litresByField)
                    if not stillCurrent() then return nil end
                    local quotes, current = previewPressure(authority, litresByField, farm)
                    if stillCurrent() then return quotes, current end
                end or nil,
                beginHerbicideRasterReadback = type(readBack) == "function" and function(gx, gz, fieldId, before)
                    if not stillCurrent() then return nil end
                    -- Authority's first-effect lease follows the last engine
                    -- transform and descriptor callbacks. Keep this binder
                    -- direct after the baseline is taken.
                    return readBack(authority, gx, gz, fieldId, farm, before)
                end or nil,
                prepareHerbicideLedger = type(stagePressure) == "function" and function(litresByField)
                    if not stillCurrent() then return nil end
                    local current, publish, quotes = stagePressure(authority, litresByField, farm)
                    if stillCurrent() then return current, publish, quotes end
                end or nil,
                finishHerbicideProtection = type(finishProtection) == "function" and function(quotes)
                    return stillCurrent() and finishProtection(authority, quotes, farm)
                end or nil,
                overlapAt = useOverlap and type(authority.overlapAt) == "function" and function(gx, gz, fieldId)
                    if stillCurrent() then return authority:overlapAt(gx, gz, fieldId, vehicle, productName) end
                end or nil,
                observeCoverage = usesCoverage and function(fieldId)
                    return stillCurrent() and coverageCurrent(fieldId, true)
                end or nil,
                coverageReady = usesCoverage and function(fields)
                    if not stillCurrent() or not authority:coverageReady(fields) then return false end
                    for _, id in ipairs(fields) do
                        if not coverageCurrent(id, false) then return false end
                    end
                    return true
                end or nil,
                recordCoverage = usesCoverage and function(fieldId, points, litres)
                    return stillCurrent() and coverageCurrent(fieldId, false)
                        and authority:recordCoverage(fieldId, points, vehicle, productName, litres)
                end or nil,
                targetsAt = function(gx, gz)
                    local fruit, growth, name = authority:cropAt(gx, gz)
                    local crop = TargetNutrientCore.resolveCropKey(name,
                        SoilConstants.CROP_NUTRIENT_TARGETS,
                        SoilConstants.PERENNIAL_FORAGE_NAMES,
                        SoilConstants.SF73_CROP_ALIASES)
                    if crop == nil then return nil end
                    local entry = SoilConstants.CROP_NUTRIENT_TARGETS[crop]
                    local targets = {}
                    for _, n in ipairs(nutrients) do targets[n.layer] = entry[n.key].opt end
                    return fruit, growth, targets
                end,
            } }
    end

    function planner:rate(vehicle, _, area, plan, decisions)
        if plan.vehicle == vehicle and plan.resolver.epoch() == plan.revision then
            if plan.mode == "stockMineralAuto" then
                local multiplier = autoMultiplier(area, decisions, plan.profile)
                if multiplier == nil then return nil end
                return plan.litresPerM2 * multiplier
            end
            return plan.litresPerM2
        end
    end
    return planner
end
end
