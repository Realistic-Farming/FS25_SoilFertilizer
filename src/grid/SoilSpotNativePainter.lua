-- Dormant fallback painter. A future server controller must bind a physical
-- command, one actual drain and durable incident record before invoking this.
-- This helper validates captured full-square geometry; it is not authority.
do
SoilSpotNativePainter = {}

local P = SoilSpotNativePainter
local READY = setmetatable({}, { __mode = "k" })
local HERBICIDE_RESULTS = setmetatable({}, { __mode = "k" })
local HERBICIDE_PROGRESS = setmetatable({}, { __mode = "k" })
local META = { __metatable = "SoilSpotNativePaintPlan" }
-- Production main loads the receipt first; standalone tests load an explicit
-- test-only authority fixture. Missing authority never permits native paint.
local receiptVerifier = type(SoilApplicationReceipt) == "table"
    and SoilApplicationReceipt.verifyFallbackPaintAuthority or nil

local function finite(n)
    return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

local function integer(n)
    return finite(n) and n % 1 == 0
end

local function dense(list)
    if type(list) ~= "table" then return nil end
    local count = #list
    for key in pairs(list) do
        if not integer(key) or key < 1 or key > count then return nil end
    end
    for index = 1, count do
        if type(list[index]) ~= "table" then return nil end
    end
    return count
end

local function point(node, transform)
    if node == nil or type(transform) ~= "function" then return nil end
    local ok, x, _, z = pcall(transform, node)
    if not ok or not finite(x) or not finite(z) then return nil end
    return { x = x, z = z }
end

local function liveSweep(area, transform)
    if type(area) ~= "table" then return nil end
    local start, width, height = point(area.start, transform), point(area.width, transform), point(area.height, transform)
    if start == nil or width == nil or height == nil then return nil end
    return { start = start, width = width, height = height }
end

local function sameSweep(a, b)
    return type(a) == "table" and type(b) == "table"
        and type(a.start) == "table" and type(a.width) == "table"
        and type(a.height) == "table"
        and a.start.x == b.start.x and a.start.z == b.start.z
        and a.width.x == b.width.x and a.width.z == b.width.z
        and a.height.x == b.height.x and a.height.z == b.height.z
end

local function liveSlot(areas, index, area, expectedType)
    return type(area) == "table" and type(areas) == "table"
        and areas[index] == area and area.index == index
        and area.type == expectedType
        and area.functionName == "processSprayerArea"
end

local function nativeProduct(vehicle, sprayTypeIndex, realFillTypeIndex, herbicide)
    local manager = g_sprayTypeManager
    local wap = vehicle.spec_sprayer and vehicle.spec_sprayer.workAreaParameters
    if type(manager) ~= "table" or type(wap) ~= "table"
        or type(manager.getSprayTypeByIndex) ~= "function"
        or type(manager.getSprayTypeIndexByFillTypeIndex) ~= "function"
        or wap.sprayType ~= sprayTypeIndex
        or wap.sprayFillType ~= realFillTypeIndex
        or not integer(realFillTypeIndex)
        or type(HookManager) ~= "table"
        or type(HookManager.resolveSpotNativeSprayRoute) ~= "function" then return nil end
    local resolver = HookManager.resolveSpotNativeSprayRoute
    local routed, realIndex, nativeIndex, routeKind =
        pcall(resolver, realFillTypeIndex)
    if not routed or nativeIndex ~= sprayTypeIndex
        or not integer(realIndex)
        or routeKind ~= (herbicide and "NATIVE_HERBICIDE" or "NATIVE_RASTER")
        or herbicide and realIndex ~= nativeIndex then return nil end
    local realOk, realDescriptor = pcall(manager.getSprayTypeByIndex,
        manager, realIndex)
    if not realOk or type(realDescriptor) ~= "table"
        or realDescriptor.index ~= realIndex
        or type(realDescriptor.fillType) ~= "table"
        or realDescriptor.fillType.index ~= realFillTypeIndex
        or not herbicide and realDescriptor.isHerbicide == true then return nil end
    local ok, descriptor = pcall(manager.getSprayTypeByIndex,
        manager, sprayTypeIndex)
    if not ok or type(descriptor) ~= "table"
        or descriptor.index ~= sprayTypeIndex
        or type(descriptor.fillType) ~= "table" then return nil end
    if herbicide then
        if descriptor ~= realDescriptor or descriptor.name ~= "HERBICIDE"
            or descriptor.fillType.name ~= "HERBICIDE" or descriptor.isHerbicide ~= true
            or descriptor.isFertilizer == true or descriptor.isLime == true then return nil end
    elseif descriptor.isHerbicide == true
        or (descriptor.isFertilizer ~= true and descriptor.isLime ~= true) then return nil end
    local mapped, index = pcall(manager.getSprayTypeIndexByFillTypeIndex,
        manager, realFillTypeIndex)
    if not mapped or index ~= realIndex then return nil end
    local nativeMapped, nativeReverse = pcall(
        manager.getSprayTypeIndexByFillTypeIndex, manager,
        descriptor.fillType.index)
    if not nativeMapped or nativeReverse ~= sprayTypeIndex then return nil end
    return descriptor, realDescriptor, manager, resolver
end

local sameRaster, sameProduct

local function prepare(vehicle, geom, captured, selected, sprayTypeIndex, sprayAmount,
    realFillTypeIndex, beforeEffect, readHerbicide)
    if g_server == nil or type(vehicle) ~= "table" or vehicle.isServer ~= true then
        return nil, "NOT_SERVER"
    end
    if type(geom) ~= "table" or geom.cellSize ~= 2
        or not finite(geom.terrainSize) or geom.terrainSize <= 0
        or not integer(geom.dim) or geom.dim < 1
        or geom.dim * 2 ~= geom.terrainSize then
        return nil, "GRID_UNAVAILABLE"
    end
    if type(captured) ~= "table" or captured.vehicle ~= vehicle
        or not integer(captured.sequence) or captured.sequence < 1
        or dense(captured.units) == nil or dense(selected) == nil then
        return nil, "CAPTURE_UNAVAILABLE"
    end
    if not integer(sprayTypeIndex) or sprayTypeIndex < 1
        or (sprayAmount ~= 1 and sprayAmount ~= 2)
        or (beforeEffect ~= nil and type(beforeEffect) ~= "function") then
        return nil, "SPRAY_TYPE_UNAVAILABLE"
    end
    local mission, server, density = g_currentMission, g_server, FSDensityMapUtil
    local transform = getWorldTranslation
    local wap = vehicle.spec_sprayer and vehicle.spec_sprayer.workAreaParameters
    local updateSpray = type(density) == "table" and density.updateSprayArea or nil
    if type(updateSpray) ~= "function" then return nil, "NATIVE_PAINT_UNAVAILABLE" end
    local descriptor, realDescriptor, manager, resolver = nativeProduct(
        vehicle, sprayTypeIndex, realFillTypeIndex, readHerbicide ~= nil)
    if descriptor == nil then return nil, "SPRAY_TYPE_UNAVAILABLE" end
    local typeList, fillList = rawget(manager, "sprayTypes"), rawget(manager, "fillTypeIndexToSprayType")
    if type(typeList) ~= "table" or type(fillList) ~= "table"
        or rawget(typeList, descriptor.index) ~= descriptor or rawget(typeList, realDescriptor.index) ~= realDescriptor
        or rawget(fillList, descriptor.fillType.index) ~= descriptor or rawget(fillList, realFillTypeIndex) ~= realDescriptor then
        return nil, "SPRAY_TYPE_UNAVAILABLE"
    end
    local areas = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
    if type(areas) ~= "table" or type(WorkAreaType) ~= "table"
        or type(SoilSpotGeometry) ~= "table"
        or type(SoilSpotGeometry.paintRectangle) ~= "function" then
        return nil, "CAPTURE_UNAVAILABLE"
    end
    local units, witnesses = {}, {}
    for _, unit in ipairs(captured.units) do
        if not integer(unit.index) or unit.index < 1 or units[unit.index] ~= nil
            or not liveSlot(areas, unit.index, unit.workArea, unit.type)
            or unit.type ~= WorkAreaType.SPRAYER
            or type(unit.nativeResult) ~= "table"
            or unit.nativeResult.suppressed ~= true
            or not sameSweep(liveSweep(unit.workArea, transform), unit.sweep) then
            return nil, "CAPTURE_CHANGED"
        end
        units[unit.index] = unit
        witnesses[#witnesses + 1] = { index = unit.index,
            area = unit.workArea, type = unit.type, sweep = unit.sweep,
            start = unit.workArea.start, width = unit.workArea.width, height = unit.workArea.height }
    end
    local calls, seen = {}, {}
    for _, cell in ipairs(selected) do
        if not integer(cell.gx) or not integer(cell.gz)
            or cell.gx < 0 or cell.gz < 0
            or cell.gx >= geom.dim or cell.gz >= geom.dim
            or not integer(cell.unitIndex) or units[cell.unitIndex] == nil then
            return nil, "CELL_UNAVAILABLE"
        end
        local key = cell.gx .. ":" .. cell.gz
        if seen[key] then return nil, "DUPLICATE_CELL" end
        seen[key] = true
        local minX = -geom.terrainSize / 2 + cell.gx * 2
        local minZ = -geom.terrainSize / 2 + cell.gz * 2
        local rect = SoilSpotGeometry.paintRectangle(units[cell.unitIndex].sweep, minX, minZ)
        if rect == nil or rect.full ~= true then
            return nil, "PARTIAL_SWEEP"
        end
        calls[#calls + 1] = { rect.x0, rect.z0, rect.x1, rect.z0, rect.x0, rect.z1,
            gx = cell.gx, gz = cell.gz, unitIndex = cell.unitIndex }
    end
    local plan = setmetatable({}, META)
    local saved = { vehicle = vehicle, calls = calls, witnesses = witnesses,
        descriptor = descriptor, realDescriptor = realDescriptor,
        manager = manager, resolver = resolver, hooks = HookManager,
        descriptorIndex = descriptor.index, realIndex = realDescriptor.index,
        nativeFill = descriptor.fillType, realFill = realDescriptor.fillType, nativeFillIndex = descriptor.fillType.index,
        isFertilizer = descriptor.isFertilizer, isLime = descriptor.isLime, isHerbicide = descriptor.isHerbicide,
        sprayGroundType = descriptor.sprayGroundType,
        typeList = typeList, fillList = fillList,
        typeGetter = manager.getSprayTypeByIndex, fillGetter = manager.getSprayTypeIndexByFillTypeIndex,
        wap = wap,
        mission = mission, server = server, density = density,
        updateSpray = updateSpray, areas = areas, transform = transform,
        realFillTypeIndex = realFillTypeIndex,
        sprayTypeIndex = sprayTypeIndex, sprayAmount = sprayAmount,
        beforeEffect = beforeEffect, herbicide = readHerbicide }
    READY[plan] = saved
    return plan, nil, function()
        return READY[plan] == saved and sameRaster(saved, vehicle) and sameProduct(saved, vehicle)
    end
end

function P.prepare(vehicle, geom, captured, selected, sprayTypeIndex, sprayAmount, realFillTypeIndex, beforeEffect)
    return prepare(vehicle, geom, captured, selected, sprayTypeIndex, sprayAmount, realFillTypeIndex, beforeEffect)
end

-- The initial verified mineral pilot uses one stock dose on one captured
-- work area and one square. The receipt still has to authorize execution.
function P.prepareMineralPilot(vehicle, geom, captured, selected, sprayTypeIndex, realFillTypeIndex)
    local raster = SoilSpotMineralRaster
    local fillTypes = FillType
    if dense(selected) ~= 1 or type(raster) ~= "table" or type(raster.begin) ~= "function"
        or type(fillTypes) ~= "table" or fillTypes.FERTILIZER ~= realFillTypeIndex then
        return nil, "MINERAL_RASTER_UNAVAILABLE"
    end
    local plan, reason, routeReady = prepare(vehicle, geom, captured, selected, sprayTypeIndex, 1, realFillTypeIndex)
    if plan == nil then return nil, reason end
    local saved = READY[plan]
    if #saved.witnesses ~= 1 or saved.descriptor ~= saved.realDescriptor
        or saved.sprayGroundType ~= 1 or geom.terrainSize ~= 2048 then
        return nil, "MINERAL_RASTER_UNAVAILABLE"
    end
    local begin = raster.begin
    local cell = saved.calls[1]
    local read, verify, unchanged = pcall(begin, cell[1] + 1, cell[2] + 1)
    if not read or type(verify) ~= "function" or type(unchanged) ~= "function" or not routeReady() then
        return nil, "MINERAL_RASTER_UNAVAILABLE"
    end
    saved.verifyMineral, saved.mineralUnchanged = verify, unchanged
    local function authority()
        return SoilSpotMineralRaster == raster and raster.begin == begin
            and FillType == fillTypes and fillTypes.FERTILIZER == realFillTypeIndex
    end
    saved.mineralAuthority = authority
    return plan, nil, function()
        return authority() and routeReady() and unchanged() and authority() and routeReady()
    end
end

-- Unlike mineral/lime plans, herbicide requires both the strict measured
-- source entry and exact readback for each cell. Preparation is still inert.
function P.prepareHerbicide(vehicle, geom, captured, selected, sprayTypeIndex, realFillTypeIndex, readHerbicide)
    if type(readHerbicide) ~= "function" then return nil, "HERBICIDE_READBACK_UNAVAILABLE" end
    return prepare(vehicle, geom, captured, selected, sprayTypeIndex, 1, realFillTypeIndex, nil, readHerbicide)
end

sameRaster = function(saved, vehicle)
    return g_currentMission == saved.mission and g_server == saved.server and rawget(vehicle, "isServer") == true
        and FSDensityMapUtil == saved.density and rawget(saved.density, "updateSprayArea") == saved.updateSpray
end

-- Native manager methods may be inherited through the class table. At the
-- signed debit boundary there must be no function-valued __index callback.
local function managerMethod(manager, key)
    local direct = rawget(manager, key)
    if direct ~= nil then return direct end
    local meta = getmetatable(manager)
    local class = type(meta) == "table" and rawget(meta, "__index")
    if type(class) == "table" then return rawget(class, key) end
end

sameProduct = function(saved, vehicle)
    local spec = rawget(vehicle, "spec_sprayer")
    local wap = type(spec) == "table" and rawget(spec, "workAreaParameters")
    local manager, descriptor, real = saved.manager, saved.descriptor, saved.realDescriptor
    return type(wap) == "table" and wap == saved.wap
        and rawget(wap, "sprayType") == saved.sprayTypeIndex and rawget(wap, "sprayFillType") == saved.realFillTypeIndex
        and HookManager == saved.hooks and rawget(saved.hooks, "resolveSpotNativeSprayRoute") == saved.resolver
        and g_sprayTypeManager == manager and managerMethod(manager, "getSprayTypeByIndex") == saved.typeGetter
        and managerMethod(manager, "getSprayTypeIndexByFillTypeIndex") == saved.fillGetter
        and rawget(manager, "sprayTypes") == saved.typeList
        and rawget(saved.typeList, saved.descriptorIndex) == descriptor and rawget(saved.typeList, saved.realIndex) == real
        and rawget(manager, "fillTypeIndexToSprayType") == saved.fillList
        and rawget(saved.fillList, saved.realFillTypeIndex) == real
        and rawget(saved.fillList, saved.nativeFillIndex) == descriptor
        and rawget(descriptor, "index") == saved.descriptorIndex and rawget(real, "index") == saved.realIndex
        and rawget(descriptor, "fillType") == saved.nativeFill and rawget(saved.nativeFill, "index") == saved.nativeFillIndex
        and rawget(real, "fillType") == saved.realFill and rawget(saved.realFill, "index") == saved.realFillTypeIndex
        and (saved.herbicide ~= nil and real == descriptor and rawget(real, "name") == "HERBICIDE"
            and rawget(saved.realFill, "name") == "HERBICIDE" or saved.herbicide == nil and rawget(real, "isHerbicide") ~= true)
        and rawget(descriptor, "isFertilizer") == saved.isFertilizer and rawget(descriptor, "isHerbicide") == saved.isHerbicide
        and rawget(descriptor, "isLime") == saved.isLime and rawget(descriptor, "sprayGroundType") == saved.sprayGroundType
end

-- Only a completely verified native pass produces this one-use evidence.
-- A count in the public result cannot identify the squares that landed.
function P.takeHerbicideResult(plan, vehicle)
    local result = HERBICIDE_RESULTS[plan]
    if result == nil or result.saved.vehicle ~= vehicle then return nil end
    HERBICIDE_RESULTS[plan] = nil
    if sameRaster(result.saved, vehicle) and sameProduct(result.saved, vehicle) then return result.cells end
end

function P.verifiedHerbicideCell(plan, vehicle, gx, gz)
    local progress = HERBICIDE_PROGRESS[plan]
    if progress == nil or progress.vehicle ~= vehicle then return nil end
    local cell = progress.byCell[gx .. ":" .. gz]
    if cell ~= nil then return cell.unitIndex, cell.weedPixels end
end

-- Each call can mutate native pixels before returning or throwing. A failure
-- reports how many prior calls completed; the controller must persist a hold
-- with its already measured physical debit and never replay the plan.
function P.execute(plan, vehicle)
    local saved = READY[plan]
    if saved == nil or saved.vehicle ~= vehicle then return nil, "PAINT_PLAN_USED" end
    READY[plan] = nil
    if not sameRaster(saved, vehicle) then
        return nil, "NATIVE_PAINT_UNAVAILABLE", { completed = 0 }
    end
    local changed, total, verifiedHerbicide = 0, 0, 0
    local herbicideCells = saved.herbicide ~= nil and {} or nil
    local herbicideProgress = herbicideCells ~= nil and { vehicle = vehicle, byCell = {} } or nil
    HERBICIDE_PROGRESS[plan] = herbicideProgress
    local function progress(completed, attempted)
        return { completed = completed, attempted = attempted, changed = changed, total = total,
            herbicidePixels = saved.herbicide ~= nil and verifiedHerbicide or nil }
    end
    for index, call in ipairs(saved.calls) do
        if saved.beforeEffect ~= nil then
            local ok, allowed = pcall(saved.beforeEffect, index)
            if not ok or allowed ~= true then
                return nil, "PAINT_AUTHORITY_CHANGED", progress(index - 1)
            end
        end
        local descriptor, realDescriptor, manager, resolver = nativeProduct(
            vehicle, saved.sprayTypeIndex, saved.realFillTypeIndex, saved.herbicide ~= nil)
        if descriptor ~= saved.descriptor
            or realDescriptor ~= saved.realDescriptor
            or manager ~= saved.manager or resolver ~= saved.resolver then
            return nil, "SPRAY_TYPE_UNAVAILABLE", progress(index - 1)
        end
        local areas = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
        for _, witness in ipairs(saved.witnesses) do
            if not liveSlot(areas, witness.index, witness.area, witness.type)
                or not sameSweep(liveSweep(witness.area, saved.transform), witness.sweep) then
                return nil, "CAPTURE_CHANGED", progress(index - 1)
            end
        end
        if type(receiptVerifier) ~= "function" then
            return nil, "PAINT_AUTHORITY_CHANGED", progress(index - 1)
        end
        local verified, permitted, enterEffect = pcall(receiptVerifier,
            plan, vehicle, index)
        if not verified or permitted ~= true then
            return nil, "PAINT_AUTHORITY_CHANGED", progress(index - 1)
        end
        local readBack, stillAuthorized
        if saved.herbicide ~= nil then
            if type(enterEffect) ~= "function" then
                return nil, "HERBICIDE_SOURCE_UNPROVEN", progress(index - 1)
            end
            local observed
            observed, readBack, stillAuthorized = pcall(saved.herbicide, index)
            if not observed or type(readBack) ~= "function" or type(stillAuthorized) ~= "function" then
                return nil, "HERBICIDE_READBACK_UNAVAILABLE", progress(index - 1)
            end
        end
        if saved.mineralUnchanged ~= nil then
            local readable, unchanged = pcall(saved.mineralUnchanged)
            if not readable or unchanged ~= true then
                return nil, "MINERAL_RASTER_AUTHORITY_CHANGED", progress(index - 1)
            end
        end
        -- The authorized rectangle belongs to the processing-time sweep,
        -- and the implement must still be there. Sample the pinned engine
        -- transform after the verifier, then finish with direct checks.
        if getWorldTranslation ~= saved.transform then
            return nil, "CAPTURE_CHANGED", progress(index - 1)
        end
        for _, witness in ipairs(saved.witnesses) do
            if not sameSweep(liveSweep(witness.area, saved.transform), witness.sweep) then
                return nil, "CAPTURE_CHANGED", progress(index - 1)
            end
        end
        if not sameRaster(saved, vehicle) then
            return nil, "NATIVE_PAINT_UNAVAILABLE", progress(index - 1)
        end
        local current = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
        if current ~= saved.areas or getWorldTranslation ~= saved.transform then
            return nil, "CAPTURE_CHANGED", progress(index - 1)
        end
        for _, witness in ipairs(saved.witnesses) do
            local area = witness.area
            if not liveSlot(current, witness.index, area, witness.type) or area.start ~= witness.start
                or area.width ~= witness.width or area.height ~= witness.height then
                return nil, "CAPTURE_CHANGED", progress(index - 1)
            end
        end
        if not sameProduct(saved, vehicle) then
            return nil, "SPRAY_TYPE_UNAVAILABLE", progress(index - 1)
        end
        if saved.mineralAuthority ~= nil and not saved.mineralAuthority() then
            return nil, "MINERAL_RASTER_AUTHORITY_CHANGED", progress(index - 1)
        end
        if stillAuthorized ~= nil then
            local checked, current = pcall(stillAuthorized)
            if not checked or current ~= true then
                return nil, "HERBICIDE_AUTHORITY_CHANGED", progress(index - 1)
            end
        end
        if enterEffect ~= nil then
            local checked, current = pcall(enterEffect)
            if not checked or current ~= true then
                return nil, "PAINT_AUTHORITY_CHANGED", progress(index - 1)
            end
        end
        local ok, nextChanged, nextTotal = pcall(saved.updateSpray,
            call[1], call[2], call[3], call[4], call[5], call[6],
            saved.sprayTypeIndex, saved.sprayAmount)
        if not ok or not finite(nextChanged) or not finite(nextTotal)
            or nextChanged < 0 or nextTotal < 0 or nextChanged > nextTotal then
            return nil, "NATIVE_PAINT_FAILED", progress(index - 1, index)
        end
        if nextTotal == 0 then
            return nil, "NATIVE_NO_PIXELS", progress(index - 1, index)
        end
        if saved.verifyMineral ~= nil then
            if nextChanged ~= 16 or nextTotal ~= 16 then
                return nil, "MINERAL_RASTER_UNVERIFIED", progress(index - 1, index)
            end
            local checked, exact = pcall(saved.verifyMineral)
            if not checked or exact ~= true then
                return nil, "MINERAL_RASTER_UNVERIFIED", progress(index - 1, index)
            end
        end
        if readBack ~= nil then
            local checked, raster = pcall(readBack)
            if not checked or type(raster) ~= "table" or not integer(raster.changedPixels)
                or raster.changedPixels <= 0 or raster.changedPixels ~= raster.eligiblePixels
                or nextChanged <= 0 then
                return nil, "HERBICIDE_RASTER_UNVERIFIED", progress(index - 1, index)
            end
            verifiedHerbicide = verifiedHerbicide + raster.changedPixels
            herbicideCells[index] = { gx = call.gx, gz = call.gz, unitIndex = call.unitIndex,
                weedPixels = raster.changedPixels }
            herbicideProgress.byCell[call.gx .. ":" .. call.gz] = herbicideCells[index]
        end
        changed, total = changed + nextChanged, total + nextTotal
    end
    if herbicideCells ~= nil then
        HERBICIDE_RESULTS[plan] = { saved = saved, cells = herbicideCells }
        HERBICIDE_PROGRESS[plan] = nil
    end
    return progress(#saved.calls)
end
end
