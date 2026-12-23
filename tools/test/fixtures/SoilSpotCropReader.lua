-- Read a living crop only when all native pixel centres of the 2 m Soil cell
-- agree. Production and the isolated read-only diagnostic share this code.
do
SoilSpotCropReader = {}
local Crop = SoilSpotCropReader

local function positiveInt(n)
    return type(n) == "number" and n > 0 and n < math.huge and n % 1 == 0
end

local riverbendFruitBindings = setmetatable({}, { __mode = "k" })

-- Explicit provider for the isolated 413c6c9c Riverbend fruit reference only.
-- The default/WHEAT read view agreed with the decoded asset at the recorded
-- 36 centres and 12 near-edge points. Native supplied a width and no height;
-- the reference asset supplies the other axis. No other carrier inherits it.
function Crop.riverbendFruitReferenceGrid(mission)
    local info, dynamic = mission and mission.missionInfo, mission and mission.missionDynamicInfo
    local node, manager, server = g_terrainNode, g_fruitTypeManager, g_server
    local terrainSize, densitySize, filename = getTerrainSize, getDensityMapSize, getDensityMapFilename
    local function scope()
        return mission == g_currentMission and g_server == server and server ~= nil
            and mission.missionInfo == info and info.mapId == "MapUS" and mission.terrainSize == 2048
            and mission.missionDynamicInfo == dynamic and dynamic.isMultiplayer == false
            and g_gameVersionDisplay == "1.25.1.0" and g_buildName == "b42384" and g_gameRevision == "83761"
            and g_terrainNode == node and g_fruitTypeManager == manager and getTerrainSize == terrainSize
            and getDensityMapSize == densitySize and getDensityMapFilename == filename
    end
    if type(info) ~= "table" or type(dynamic) ~= "table" or not scope() or not positiveInt(node)
        or type(manager) ~= "table" or type(terrainSize) ~= "function" or type(densitySize) ~= "function"
        or type(filename) ~= "function" then return nil end
    local getDefault, byName = manager.getDefaultDataPlaneId, manager.getFruitTypeByName
    local descriptors = rawget(manager, "nameToFruitType")
    if type(getDefault) ~= "function" or type(byName) ~= "function" or type(descriptors) ~= "table" then return nil end
    local ok, reference = pcall(function()
        local plane = getDefault(manager)
        if not positiveInt(plane) or terrainSize(node) ~= 2048 then return nil end
        local width, height = densitySize(plane)
        if width ~= 4096 or height ~= nil and height ~= 4096 or filename(plane) ~= "densityMap_fruits.png" then return nil end
        local wheat, barley = byName(manager, "WHEAT"), byName(manager, "BARLEY")
        if type(wheat) ~= "table" or type(barley) ~= "table" then return nil end
        local otherPlane = rawget(barley, "terrainDataPlaneId")
        if not positiveInt(otherPlane) or otherPlane == plane then return nil end
        local function bound()
            return scope() and manager.getDefaultDataPlaneId == getDefault and manager.getFruitTypeByName == byName
                and rawget(manager, "defaultDataPlaneId") == plane and rawget(manager, "nameToFruitType") == descriptors
                and rawget(descriptors, "WHEAT") == wheat and rawget(wheat, "name") == "WHEAT"
                and rawget(wheat, "index") == 1 and rawget(wheat, "terrainDataPlaneId") == plane
                and rawget(descriptors, "BARLEY") == barley and rawget(barley, "name") == "BARLEY"
                and rawget(barley, "index") == 2 and rawget(barley, "terrainDataPlaneId") == otherPlane
        end
        if not bound() then return nil end
        local reference = { plane = plane, width = width, height = 4096, nativeHeight = height, originX = -1024, originZ = -1024 }
        riverbendFruitBindings[reference] = bound
        return reference
    end)
    if ok then return reference end
end

function Crop.isCurrentRiverbendReference(reference)
    local bound = riverbendFruitBindings[reference]
    return bound ~= nil and bound()
end

function Crop.new(mission, geom, session, current)
    local fineGrid, terrain = SoilFineGrid, geom.terrainSize
    local readFruitGrid = session.fruitGrid
    local function readCrop(gx, gz)
        local footprint, manager, native = TargetFootprint, g_fruitTypeManager, FSDensityMapUtil
        local engine = footprint and footprint.ENGINE
        if not current() or not fineGrid.onGrid(geom, gx, gz)
            or type(engine) ~= "table" or type(readFruitGrid) ~= "function"
            or session.fruitGrid ~= readFruitGrid or type(manager) ~= "table" then return nil end
        local getDefault, getDesc = manager.getDefaultDataPlaneId, manager.getFruitTypeByIndex
        local indices = rawget(manager, "indexToFruitType")
        local grain, read, describe = engine.fruitGrain, engine.fruitAt, engine.fruitDesc
        local nativeRead = native and native.getFruitTypeIndexAtWorldPos
        if type(getDefault) ~= "function" or type(indices) ~= "table"
            or type(grain) ~= "function" or type(read) ~= "function" or type(describe) ~= "function" then return nil end

        local grid = readFruitGrid(session, mission)
        if type(grid) ~= "table" then return nil end
        local reference = riverbendFruitBindings[grid]
        local plane = getDefault(manager)
        local half = terrain / 2
        if not positiveInt(plane) or grid.plane ~= plane or rawget(manager, "defaultDataPlaneId") ~= plane
            or not positiveInt(grid.width) or not positiveInt(grid.height)
            or grid.originX ~= -half or grid.originZ ~= -half then return nil end
        local width, height = grid.width, grid.height
        local grainX, grainZ = terrain / width, terrain / height
        local stepsX, stepsZ = geom.cellSize / grainX, geom.cellSize / grainZ
        -- A cell must cover an integral bounded block of observed fruit
        -- pixels. Every pixel must agree. A centre hit is insufficient.
        if not positiveInt(stepsX) or stepsX < 2 or stepsX > 8
            or not positiveInt(stepsZ) or stepsZ < 2 or stepsZ > 8 or grainX ~= grain(terrain) then return nil end
        local function scope()
            return current() and SoilFineGrid == fineGrid and session.fruitGrid == readFruitGrid
                and TargetFootprint == footprint and footprint.ENGINE == engine
                and engine.fruitGrain == grain and engine.fruitAt == read and engine.fruitDesc == describe
                and FSDensityMapUtil == native and (native == nil or native.getFruitTypeIndexAtWorldPos == nativeRead)
                and g_fruitTypeManager == manager and manager.getDefaultDataPlaneId == getDefault
                and manager.getFruitTypeByIndex == getDesc and rawget(manager, "indexToFruitType") == indices
                and rawget(manager, "defaultDataPlaneId") == plane and (reference == nil or reference())
        end
        if not scope() then return nil end
        local cx, cz = fineGrid.cellCentre(geom, gx, gz)
        local x0, z0 = cx - geom.cellSize / 2, cz - geom.cellSize / 2
        local fruit, growth
        for x = 0, stepsX - 1 do
            for z = 0, stepsZ - 1 do
                local crop, state = read(x0 + (x + 0.5) * grainX, z0 + (z + 0.5) * grainZ)
                if not positiveInt(crop) or not positiveInt(state)
                    or fruit ~= nil and (fruit ~= crop or growth ~= state) then return nil end
                fruit, growth = crop, state
            end
        end
        local desc = describe(fruit)
        if type(desc) ~= "table" or rawget(indices, fruit) ~= desc
            or desc.index ~= fruit or desc.terrainDataPlaneId ~= plane then return nil end
        local cut, withered, name = desc.getIsCut, desc.getIsWithered, desc.name
        local states, cutStates = rawget(desc, "growthStateToName"), rawget(desc, "cutStates")
        local witheredState = rawget(desc, "witheredState")
        if type(states) ~= "table" or type(cutStates) ~= "table"
            or witheredState ~= nil and not positiveInt(witheredState) then return nil end
        local stateName = rawget(states, growth)
        if type(name) ~= "string" or type(stateName) ~= "string" or stateName == ""
            or rawget(cutStates, growth) ~= nil or witheredState == growth
            or type(cut) ~= "function" or type(withered) ~= "function"
            or cut(desc, growth) ~= false or withered(desc, growth) ~= false then return nil end

        local now = readFruitGrid(session, mission)
        if type(now) ~= "table" then return nil end
        local nowReference = riverbendFruitBindings[now]
        -- Read once more before all the direct authority checks. A getter may
        -- return the old handle while replacing the current map or descriptor.
        if getDefault(manager) == plane and scope()
            and (reference ~= nil) == (nowReference ~= nil) and (nowReference == nil or nowReference())
            and now.plane == plane and now.width == width and now.height == height
            and now.originX == -half and now.originZ == -half
            and rawget(indices, fruit) == desc and desc.index == fruit and desc.name == name
            and desc.terrainDataPlaneId == plane and desc.getIsCut == cut and desc.getIsWithered == withered
            and rawget(desc, "growthStateToName") == states and rawget(states, growth) == stateName
            and rawget(desc, "cutStates") == cutStates and rawget(cutStates, growth) == nil
            and rawget(desc, "witheredState") == witheredState then
            return fruit, growth, name
        end
    end
    return function(gx, gz)
        local ok, crop, growth, name = pcall(readCrop, gx, gz)
        if ok then return crop, growth, name end
    end
end
end
