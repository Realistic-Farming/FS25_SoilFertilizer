-- Bind a planner to the server's current Soil registry and farmland bitmap.
-- The raster envelope is conservative. Its 1 m halo still needs native
-- validation before an owning session can declare the feature ready.
do
SoilSpotAuthority = {}

local function positiveInt(n)
    return type(n) == "number" and n > 0 and n < math.huge and n % 1 == 0
end

-- Snapshot map field geometry once per migration step. Native fields may
-- share a parcel; retain both geometry and the individual field identity.
local function fieldPolygons(fields, world, farmlands, terrain, parcel)
    local result = {}
    for _, field in pairs(fields) do
        local farmland = type(field) == "table" and field.farmland
        local id = type(farmland) == "table" and farmland.id
        if positiveInt(id) and farmlands[id] == farmland and (parcel == nil or id == parcel) then
            local nodes = field.polygonPoints
            if type(nodes) ~= "table" then return nil end
            local size, count = #nodes, 0
            if size < 3 or size > 512 then return nil end
            for index in pairs(nodes) do
                if not positiveInt(index) or index > size then return nil end
                count = count + 1
            end
            if count ~= size then return nil end
            local vertices = { parcel = id }
            for index = 1, size do
                local node = nodes[index]
                if not positiveInt(node) then return nil end
                local ok, x, _, z = pcall(world, node)
                if not ok or type(x) ~= "number" or type(z) ~= "number"
                    or not (math.abs(x) <= terrain / 2 and math.abs(z) <= terrain / 2) then return nil end
                vertices[index] = { node = node, x = x, z = z }
            end
            result[field] = vertices
        end
    end
    return result
end

local function samePolygons(previous, live)
    if live == nil then return false end
    for field, vertices in pairs(previous) do
        local fresh = live[field]
        if fresh == nil or vertices.parcel ~= fresh.parcel or #fresh ~= #vertices then return false end
        for index, point in ipairs(vertices) do
            local now = fresh[index]
            if point.node ~= now.node or point.x ~= now.x or point.z ~= now.z then return false end
        end
        live[field] = nil
    end
    return next(live) == nil
end

local function bindFarmMap(geom, stillBound)
    local mission, server, land = g_currentMission, g_server, g_farmlandManager
    local terrainNode, terrainSize = g_terrainNode, getTerrainSize
    if mission == nil or server == nil or type(geom) ~= "table"
        or geom.cellSize ~= 2 or geom.terrainSize ~= mission.terrainSize
        or type(land) ~= "table" or type(land.farmlands) ~= "table"
        or type(land.farmlandMapping) ~= "table"
        or type(FarmlandManager) ~= "table"
        or not positiveInt(terrainNode) or type(terrainSize) ~= "function"
        or type(getBitVectorMapSize) ~= "function"
        or type(getBitVectorMapNumChannels) ~= "function"
        or type(getBitVectorMapPoint) ~= "function" then
        return nil, "SPOT_MAP_UNAVAILABLE"
    end
    local map, bits = land.localMap, land.numberOfBits
    local farmlands, mapping = land.farmlands, land.farmlandMapping
    local read = getBitVectorMapPoint
    local readSize, readChannels = getBitVectorMapSize, getBitVectorMapNumChannels
    local farmlandClass = FarmlandManager
    local notBuyable = farmlandClass.NOT_BUYABLE_FARM_ID
    local noOwner = farmlandClass.NO_OWNER_FARM_ID
    local terrain = geom.terrainSize
    local okTerrain, nativeTerrain = pcall(terrainSize, terrainNode)
    if not positiveInt(map) or not positiveInt(bits) or bits > 16
        or notBuyable ~= 2 ^ bits - 1 or noOwner ~= 0
        or not okTerrain or terrain ~= nativeTerrain then
        return nil, "SPOT_MAP_UNAVAILABLE"
    end
    local okSize, width, height = pcall(readSize, map)
    local okChannels, channels = pcall(readChannels, map)
    if not okSize or not okChannels or not positiveInt(width)
        or not positiveInt(height) or width ~= land.localMapWidth
        or height ~= land.localMapHeight or channels ~= bits
        or terrain / width > 2 or terrain / height > 2 then
        return nil, "SPOT_MAP_RESOLUTION"
    end
    local function current()
        return g_server == server and g_currentMission == mission
            and mission.terrainSize == terrain and g_farmlandManager == land
            and g_terrainNode == terrainNode and getTerrainSize == terrainSize
            and stillBound()
            and land.localMap == map and land.numberOfBits == bits
            and land.localMapWidth == width and land.localMapHeight == height
            and land.farmlands == farmlands and land.farmlandMapping == mapping
            and FarmlandManager == farmlandClass
            and farmlandClass.NOT_BUYABLE_FARM_ID == notBuyable
            and farmlandClass.NO_OWNER_FARM_ID == noOwner
            and getBitVectorMapPoint == read and getBitVectorMapSize == readSize
            and getBitVectorMapNumChannels == readChannels
    end
    local function covers(gx, gz, fieldId, halo, ring)
        if not current() then return false, "MIGRATION_FIELD_CHANGED" end
        if not SoilFineGrid.onGrid(geom, gx, gz) or not positiveInt(fieldId)
            or fieldId >= notBuyable or farmlands[fieldId] == nil then return false end
        local cx, cz = SoilFineGrid.cellCentre(geom, gx, gz)
        local half, margin = terrain / 2, geom.cellSize / 2 + halo
        local x0 = math.floor(width * (cx - margin + half) / terrain) - ring
        local z0 = math.floor(height * (cz - margin + half) / terrain) - ring
        local x1, z1
        if ring == 0 then
            -- Membership is the half-open 2 m square. Physical paint uses
            -- a separate conservative outer ring at the point of use.
            x1 = math.ceil(width * (cx + margin + half) / terrain) - 1
            z1 = math.ceil(height * (cz + margin + half) / terrain) - 1
        else
            x1 = math.floor(width * (cx + margin + half) / terrain) + ring
            z1 = math.floor(height * (cz + margin + half) / terrain) + ring
        end
        if x0 < 0 or x1 >= width or z0 < 0 or z1 >= height
            or x1 < x0 or z1 < z0 or (x1 - x0 + 1) * (z1 - z0 + 1) > 256 then return false end
        for x = x0, x1 do
            for z = z0, z1 do
                local ok, id = pcall(read, map, x, z, 0, bits)
                if not ok or type(id) ~= "number" or id % 1 ~= 0 or id < 0 or id > notBuyable then
                    return false, "MIGRATION_FARMLAND_READ"
                end
                if id ~= fieldId then return false end
            end
        end
        if not current() then return false, "MIGRATION_FIELD_CHANGED" end
        return true
    end
    local function verify()
        if not current() then return false end
        local measured, w, h = pcall(readSize, map)
        local channelOk, nativeBits = pcall(readChannels, map)
        return measured and channelOk and w == width and h == height
            and nativeBits == bits and current()
    end
    return { current = current, verify = verify, covers = covers, terrain = terrain,
        farmlands = farmlands, mapping = mapping, notBuyable = notBuyable }
end

-- Iterate the map's actual field bounds in deterministic, bounded batches.
-- The save owner gets no candidate cells from a client or an equipment request.
function SoilSpotAuthority.membershipScanner(registry)
    local grid, manager, world = SoilFineGrid, g_fieldManager, getWorldTranslation
    local hold = grid.holdState(registry)
    if hold == nil or hold.held or registry.sc.committed or type(world) ~= "function"
        or type(manager) ~= "table" or type(manager.fields) ~= "table" then
        return nil, "MIGRATION_MEMBERSHIP_UNAVAILABLE"
    end
    local geom, fields = registry.geom, manager.fields
    local permission, sidecar = grid.permissionRevision(registry), registry.sc
    local map, reason = bindFarmMap(geom, function()
        return g_fieldManager == manager and manager.fields == fields
            and getWorldTranslation == world and registry.geom == geom and registry.sc == sidecar
            and grid.permissionRevision(registry) == permission
    end)
    if map == nil then return nil, reason end
    local original = fieldPolygons(fields, world, map.farmlands, geom.terrainSize)
    if original == nil or next(original) == nil then return nil, "MIGRATION_FIELD_GEOMETRY" end
    local parcels, order = {}, {}
    local half = geom.terrainSize / 2
    for _, points in pairs(original) do
        local id = points.parcel
        local bounds = parcels[id]
        if bounds == nil then
            bounds = { x0 = geom.dim, z0 = geom.dim, x1 = -1, z1 = -1 }
            parcels[id] = bounds
            order[#order + 1] = id
        end
        for _, point in ipairs(points) do
            local x, z = (point.x + half) / 2, (point.z + half) / 2
            bounds.x0, bounds.z0 = math.min(bounds.x0, math.floor(x)), math.min(bounds.z0, math.floor(z))
            bounds.x1, bounds.z1 = math.max(bounds.x1, math.ceil(x) - 1), math.max(bounds.z1, math.ceil(z) - 1)
        end
    end
    table.sort(order)
    local parcel, x, z = 1, nil, nil
    local function verify()
        return map.verify() and samePolygons(original,
            fieldPolygons(fields, world, map.farmlands, geom.terrainSize)) and map.current()
    end
    local function nextBatch(validateBeforeHandout)
        -- The first-migration caller has an equivalent ordering fence around
        -- each page: stageMembership rechecks the current field and every
        -- candidate's live parcel pixels, then stepLegacyMigration runs the
        -- complete scanner.verify before the page can return successfully.
        -- Defer that full all-field polygon snapshot until the post-page check
        -- to avoid translating every field twice per 128-cell page. The public
        -- default still validates before handing cells to independent callers.
        if validateBeforeHandout ~= false and not verify() then
            return nil, "MIGRATION_FIELD_CHANGED"
        end
        while parcel <= #order do
            local id = order[parcel]
            local box = parcels[id]
            x, z = x or box.x0, z or box.z0
            local cells = {}
            if box.z0 <= box.z1 then
                while x <= box.x1 and #cells < 128 do
                    cells[#cells + 1] = { gx = x, gz = z }
                    z = z + 1
                    if z > box.z1 then x, z = x + 1, box.z0 end
                end
            end
            if x > box.x1 or box.z0 > box.z1 then parcel, x, z = parcel + 1, nil, nil end
            if #cells > 0 then return id, cells end
        end
        return nil
    end
    local function reset()
        if not verify() then return nil, "MIGRATION_FIELD_CHANGED" end
        parcel, x, z = 1, nil, nil
        return true
    end
    local function checkStaged(expectedCount, expectedVersion)
        -- The sliced VERIFYING pass proves the candidate at that time. The
        -- native parcel raster has no exposed revision token, so that proof
        -- cannot stand in for a fresh native read at save/publication boundaries.
        local store = registry.stores[registry.layers[1]]
        local sidecar = registry.sc
        if type(expectedCount) ~= "number" or expectedCount < 1 or expectedCount % 1 ~= 0
            or type(expectedVersion) ~= "number" or expectedVersion < 1 or expectedVersion % 1 ~= 0 then
            return nil, "MIGRATION_FIELD_CHANGED"
        end
        local function proofCurrent()
            return registry.sc == sidecar and sidecar.ownedCount == expectedCount
                and grid.membershipVersion(store) == expectedVersion
        end
        if not verify() or not proofCurrent() then return nil, "MIGRATION_FIELD_CHANGED" end
        local checked, why = grid.checkMembership(registry, function(gx, gz, id)
            if parcels[id] == nil then return nil, "MIGRATION_FIELD_CHANGED" end
            return map.covers(gx, gz, id, 0, 0)
        end)
        if not checked or not verify() or not proofCurrent() then
            return nil, why or "MIGRATION_FIELD_CHANGED"
        end
        return true
    end
    return { nextBatch = function() return nextBatch(true) end,
        nextBatchForMigration = function() return nextBatch(false) end,
        verify = verify, reset = reset, checkStaged = checkStaged, isCurrent = map.current }
end

-- A promoted first-migration payload may have survived a skipped or refused
-- finish callback. Re-establish its complete membership on cold restore.
function SoilSpotAuthority.checkMigratedMembership(registry)
    local manager, world = g_fieldManager, getWorldTranslation
    local geom = registry.geom
    if type(world) ~= "function" or type(manager) ~= "table" or type(manager.fields) ~= "table" then
        return nil, "MIGRATION_FIELD_GEOMETRY"
    end
    local fields = manager.fields
    local map, why = bindFarmMap(geom, function()
        return g_fieldManager == manager and manager.fields == fields
            and getWorldTranslation == world and registry.geom == geom
    end)
    if map == nil then return nil, why end
    local polygons = fieldPolygons(fields, world, map.farmlands, geom.terrainSize)
    if polygons == nil then return nil, "MIGRATION_FIELD_GEOMETRY" end
    local parcels = {}
    for _, polygon in pairs(polygons) do
        local id = polygon.parcel
        parcels[id] = parcels[id] or {}
        parcels[id][#parcels[id] + 1] = polygon
    end
    local covered, failure = SoilFineGrid.checkMembership(registry, function(gx, gz, id)
        local cx, cz = SoilFineGrid.cellCentre(geom, gx, gz)
        for _, polygon in ipairs(parcels[id] or {}) do
            if SoilSpotGeometry.squareInsideField(polygon, cx - 1, cz - 1) then
                return map.covers(gx, gz, id, 0, 0)
            end
        end
        return false, "MIGRATION_FIELD_CHANGED"
    end)
    if not covered or not samePolygons(polygons,
        fieldPolygons(fields, world, map.farmlands, geom.terrainSize)) or not map.verify() then
        return nil, failure or "MIGRATION_FIELD_CHANGED"
    end
    return true
end

-- Populate only privately staged membership. An owned parcel can include
-- grass, roads and several disjoint fields. A cell must be wholly inside one
-- current field polygon and wholly represented by that same native parcel.
function SoilSpotAuthority.stageMembership(registry, fieldId, cells, verifyOnly)
    local grid, fieldManager, world = SoilFineGrid, g_fieldManager, getWorldTranslation
    local hold = grid.holdState(registry)
    if hold == nil or hold.held or registry.sc.committed or #registry.layers == 0
        or type(fieldManager) ~= "table" or type(fieldManager.fields) ~= "table"
        or type(world) ~= "function" or not positiveInt(fieldId) then
        return nil, "MIGRATION_MEMBERSHIP_UNAVAILABLE"
    end
    local geom, fields, sidecar, stores = registry.geom, fieldManager.fields, registry.sc, registry.stores
    local permission = grid.permissionRevision(registry)
    if permission == nil then return nil, "MIGRATION_MEMBERSHIP_UNAVAILABLE" end
    local authority, reason = bindFarmMap(geom, function()
        return g_fieldManager == fieldManager and fieldManager.fields == fields
            and getWorldTranslation == world and registry.geom == geom
            and registry.sc == sidecar and not sidecar.committed and registry.stores == stores
            and grid.permissionRevision(registry) == permission
    end)
    if authority == nil then return nil, reason end
    local fieldOwner = authority.farmlands[fieldId]
    local function polygons()
        return fieldPolygons(fields, world, authority.farmlands, geom.terrainSize, fieldId)
    end
    local function abandon(reason)
        grid.markPermissionFault(registry, reason)
        return nil, reason
    end
    if fieldOwner == nil or fieldOwner.id ~= fieldId then return nil, "MIGRATION_FARMLAND_UNKNOWN" end
    local original = polygons()
    if original == nil or next(original) == nil then return abandon("MIGRATION_FIELD_GEOMETRY") end
    if type(cells) ~= "table" then return nil, "MIGRATION_MEMBERSHIP_CELLS" end
    local count, size = 0, 0
    for index in pairs(cells) do
        if not positiveInt(index) or index > 1024 then return nil, "MIGRATION_MEMBERSHIP_CELLS" end
        count, size = count + 1, math.max(size, index)
    end
    if count == 0 or size ~= count then return nil, "MIGRATION_MEMBERSHIP_CELLS" end
    local seen, operations, accepted = {}, {}, {}
    local firstStore = stores[registry.layers[1]]
    local membership = grid.membershipVersion(firstStore)
    for index = 1, size do
        local cell = cells[index]
        if type(cell) ~= "table" or not grid.onGrid(geom, cell.gx, cell.gz) then
            return nil, "MIGRATION_MEMBERSHIP_CELLS"
        end
        local gx, gz = cell.gx, cell.gz
        local key = gx * geom.dim + gz
        if seen[key] then return nil, "MIGRATION_MEMBERSHIP_CELLS" end
        seen[key] = true
        local cx, cz = grid.cellCentre(geom, gx, gz)
        local inside = false
        for _, polygon in pairs(original) do
            if SoilSpotGeometry.squareInsideField(polygon, cx - 1, cz - 1) then
                inside = true
                break
            end
        end
        local existing = grid.membershipOf(firstStore, gx, gz)
        local covered, failure = false, nil
        if inside then covered, failure = authority.covers(gx, gz, fieldId, 0, 0) end
        if failure then return abandon(failure) end
        if covered then
            if existing ~= nil and existing ~= fieldId then return abandon("MIGRATION_MEMBERSHIP_CONFLICT") end
            if verifyOnly == true and existing ~= fieldId then return abandon("MIGRATION_FIELD_CHANGED") end
            if existing == nil then
                operations[#operations + 1] = { kind = "membership", gx = gx, gz = gz, fieldId = fieldId }
            end
            accepted[#accepted + 1] = { gx = gx, gz = gz }
        elseif existing == fieldId then
            return abandon("MIGRATION_FIELD_CHANGED")
        end
    end
    for _, cell in ipairs(accepted) do
        local covered, failure = authority.covers(cell.gx, cell.gz, fieldId, 0, 0)
        if not covered then return abandon(failure or "MIGRATION_FIELD_CHANGED") end
    end
    if not samePolygons(original, polygons()) or not authority.verify()
        or authority.farmlands[fieldId] ~= fieldOwner or grid.membershipVersion(firstStore) ~= membership then
        return abandon("MIGRATION_FIELD_CHANGED")
    end
    if #operations > 0 then
        local writer = registry.migration and registry.migration.legacyImport == true
            and grid.applyUnpublishedMigrationBatch or grid.applyBatch
        local written, why = writer(registry, operations)
        if not written then return nil, why end
    end
    return accepted, size - #accepted
end


end
