-- =========================================================
-- FS25 Realistic Soil & Fertilizer - SF-73 target footprint
-- =========================================================
-- The read-only geometry and the pre-spend width witness of target-accurate
-- N/P/K (SF-73 Implementation v1.1, section 3).
--
--   * treatment geometry: the boom line from the sprayer's own active SPRAYER work
--     areas only (never an attached implement or a VWW effect tip), and for
--     usageScale.workAreaIndex the moved corners of exactly that work area, which
--     is the area native reads its width from (Sprayer.lua:520-524);
--   * the swept quad between the anchor line and this cycle's line, paired tip to
--     tip the way paintBoomStrip pairs them so a swapped pair never folds;
--   * the witness: every fruit-plane cell whose square, inflated by an outer guard,
--     meets the swept quad or a native paint parallelogram, classified by the
--     engine's own point readers at the cell centre. A centre, four-corner or
--     whole-field sample is not this witness.
--
-- Engine reads go through F.ENGINE so the bench can model the rasters. Nothing
-- here writes anything, spends anything or keeps state between calls; the caller
-- owns the per-vehicle cell cache it passes in.
-- =========================================================

TargetFootprint = TargetFootprint or {}
local F = TargetFootprint

F.MERGE_TOLERANCE = 0.10    -- metres: collinear work-area pieces closer than this are one line
F.MAX_CELLS       = 60000   -- a region needing more cells than this is refused, never sampled thin
F.GUARD_CELLS     = 1       -- the outer guard ring, in fine cells
-- Off-field ground the boom may cover at a field edge: at most this share of the cells
-- the cycle's polygons meet (ring excluded). User decision D2, 2026-12-07, spec
-- SoilFertilizer-auto-helper-edge-stop. The logged edge pass had about 1.4%.
F.EDGE_SHARE      = 0.10

-- ── the engine surface (verified against the decompiled scripts) ────────────
-- FSDensityMapUtil.getFruitTypeIndexAtWorldPos        utils/FSDensityMapUtil.lua:2849
-- FSDensityMapUtil.getFieldDataAtWorldPosition        utils/FSDensityMapUtil.lua:13
-- FruitTypeManager:getDefaultDataPlaneId              fruits/FruitTypeManager.lua:472
-- getDensityMapSize (the fruit plane's size)          FSBaseMission.lua:1333
-- FarmlandManager:getFarmlandIdAtWorldPosition        economy/FarmlandManager.lua:406
-- FarmlandManager:getCanAccessLandAtWorldPosition     economy/FarmlandManager.lua:374
-- FarmlandManager:getFarmlandOwner (0 = no owner)     economy/FarmlandManager.lua:392
-- WorkArea:getIsAccessibleAtWorldPosition             Community LUADOC, Specializations/WorkArea.md
-- FieldManager.farmlandIdFieldMapping                 field/FieldManager.lua:43, :119
F.ENGINE = {
    terrainSize = function()
        local m = g_currentMission
        return m and m.terrainSize or nil
    end,
    fruitGrain = function(terrainSize)
        if g_fruitTypeManager == nil or type(g_fruitTypeManager.getDefaultDataPlaneId) ~= "function"
           or getDensityMapSize == nil then
            return nil
        end
        local id = g_fruitTypeManager:getDefaultDataPlaneId()
        if id == nil or id == 0 then return nil end
        local size = getDensityMapSize(id)
        if type(size) ~= "number" or size <= 0 or type(terrainSize) ~= "number" or terrainSize <= 0 then
            return nil
        end
        return terrainSize / size
    end,
    fruitAt = function(x, z)
        -- false, not nil: no reader at all is unread ground, never bare ground (#1182)
        if FSDensityMapUtil == nil or FSDensityMapUtil.getFruitTypeIndexAtWorldPos == nil then return false end
        return FSDensityMapUtil.getFruitTypeIndexAtWorldPos(x, z)
    end,
    fruitDesc = function(index)
        return g_fruitTypeManager and g_fruitTypeManager:getFruitTypeByIndex(index) or nil
    end,
    onField = function(x, z)
        if FSDensityMapUtil == nil or FSDensityMapUtil.getFieldDataAtWorldPosition == nil then return nil end
        local isOnField = FSDensityMapUtil.getFieldDataAtWorldPosition(x, 0, z)
        return isOnField == true
    end,
    farmlandAt = function(x, z)
        if g_farmlandManager == nil then return nil end
        return g_farmlandManager:getFarmlandIdAtWorldPosition(x, z)
    end,
    -- The sprayer's own test, the one native asks before it processes a work area: the
    -- land has an owner this farm can use, or a mission allows the work (#1182). The
    -- farmland manager alone answers true on land that no farm owns, where native paints
    -- nothing. Without the sprayer's test, unowned land is refused.
    canAccess = function(farmId, x, z, vehicle, workAreaType)
        if workAreaType ~= nil and vehicle ~= nil and type(vehicle.getIsAccessibleAtWorldPosition) == "function" then
            local ok, accessible = pcall(vehicle.getIsAccessibleAtWorldPosition, vehicle, farmId, x, z, workAreaType)
            if ok then return accessible == true end
        end
        local fm = g_farmlandManager
        if fm == nil then return false end
        if type(fm.getFarmlandOwner) == "function"
           and fm:getFarmlandOwner(fm:getFarmlandIdAtWorldPosition(x, z)) == 0 then
            return false
        end
        return fm:getCanAccessLandAtWorldPosition(farmId, x, z) == true
    end,
    engineFieldFor = function(farmlandId)
        local fm = g_fieldManager
        return fm and fm.farmlandIdFieldMapping and fm.farmlandIdFieldMapping[farmlandId] or nil
    end,
    -- The id of land that cannot be bought (roads, towns): 2^bits - 1, set when the
    -- farmland map loads (FarmlandManager.lua:106). nil before that.
    notBuyableFarmland = function()
        return FarmlandManager ~= nil and FarmlandManager.NOT_BUYABLE_FARM_ID or nil
    end,
}

local function worldXZ(node)
    if node == nil then return nil end
    local ok, x, _, z = pcall(getWorldTranslation, node)
    if not ok or type(x) ~= "number" or type(z) ~= "number" then return nil end
    return x, z
end

--- The polygon native paints for one work area: start, width, width+height-start,
--- height (the parallelogram updateSprayArea is handed, Sprayer.lua:314-331).
local function paintPolygon(wa)
    local sx, sz = worldXZ(wa.start)
    local wx, wz = worldXZ(wa.width)
    local hx, hz = worldXZ(wa.height)
    if sx == nil or wx == nil or hx == nil then return nil end
    return {
        { x = sx, z = sz }, { x = wx, z = wz },
        { x = wx + hx - sx, z = wz + hz - sz }, { x = hx, z = hz },
    }, { ax = sx, az = sz, bx = wx, bz = wz }
end

--- Is this work area processed right now? The engine's own predicate, which on a
--- sprayer also refuses an area bound to another spray type (Sprayer.lua:726-733).
local function areaActive(sprayer, wa)
    if type(sprayer.getIsWorkAreaActive) ~= "function" then return false end
    local ok, active = pcall(sprayer.getIsWorkAreaActive, sprayer, wa)
    return ok and active == true
end

local function isSprayerArea(wa)
    local sprayerType = WorkAreaType ~= nil and WorkAreaType.SPRAYER or nil
    if sprayerType == nil then return wa.type ~= nil end
    return wa.type == sprayerType
end

--- Merge collinear, touching line pieces into one line; nil when they are not one line.
local function mergeLines(lines, tol)
    local base = lines[1]
    local dx, dz = base.bx - base.ax, base.bz - base.az
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 1e-6 then return nil end
    local ux, uz = dx / len, dz / len
    local spans = {}
    for _, l in ipairs(lines) do
        for _, p in ipairs({ { l.ax, l.az }, { l.bx, l.bz } }) do
            local rx, rz = p[1] - base.ax, p[2] - base.az
            local off = math.abs(rx * (-uz) + rz * ux)
            if off > tol then return nil end
        end
        local t1 = (l.ax - base.ax) * ux + (l.az - base.az) * uz
        local t2 = (l.bx - base.ax) * ux + (l.bz - base.az) * uz
        spans[#spans + 1] = { math.min(t1, t2), math.max(t1, t2) }
    end
    table.sort(spans, function(a, b) return a[1] < b[1] end)
    local lo, hi = spans[1][1], spans[1][2]
    for i = 2, #spans do
        if spans[i][1] > hi + tol then return nil end
        if spans[i][2] > hi then hi = spans[i][2] end
    end
    return { ax = base.ax + ux * lo, az = base.az + uz * lo, bx = base.ax + ux * hi, bz = base.az + uz * hi }
end

--- The cycle's treatment geometry from the sprayer's own active SPRAYER work areas.
---@return table|nil geometry { line, paintPolys, areaKey, width }, string|nil refusal
function F.treatmentGeometry(sprayer)
    local waSpec = sprayer and sprayer.spec_workArea
    local spec = sprayer and sprayer.spec_sprayer
    if waSpec == nil or type(waSpec.workAreas) ~= "table" or spec == nil then return nil, nil end

    local usageScale = spec.usageScale
    if type(sprayer.getActiveSprayType) == "function" then
        local ok, st = pcall(sprayer.getActiveSprayType, sprayer)
        if ok and st ~= nil and st.usageScale ~= nil then usageScale = st.usageScale end
    end

    local chosen = {}
    local areaKey = "ROOT"
    local idx = usageScale and usageScale.workAreaIndex
    if idx ~= nil then
        local wa = waSpec.workAreas[idx]
        if wa == nil or not areaActive(sprayer, wa) then return nil, nil end
        chosen[1] = wa
        areaKey = "WA" .. tostring(idx)
    else
        for i, wa in ipairs(waSpec.workAreas) do
            if isSprayerArea(wa) and areaActive(sprayer, wa) then
                chosen[#chosen + 1] = wa
                areaKey = (#chosen == 1) and ("WA" .. tostring(i)) or "ROOT"
            end
        end
        if #chosen == 0 then return nil, nil end
    end

    local polys, lines = {}, {}
    local openArea = false      -- native asks no access for requiresOwnedFarmland false
    for _, wa in ipairs(chosen) do
        if wa.requiresOwnedFarmland == false then openArea = true end
        local poly, line = paintPolygon(wa)
        if poly == nil then return nil, "UNKNOWN_GROUND" end
        polys[#polys + 1] = poly
        lines[#lines + 1] = line
    end
    local line = lines[1]
    if #lines > 1 then
        line = mergeLines(lines, F.MERGE_TOLERANCE)
        -- Disjoint pieces would need non-overlapping carrier cells proved; refuse
        -- rather than risk counting a cell twice.
        if line == nil then return nil, "CELL_OVERLAP" end
    end
    local dx, dz = line.bx - line.ax, line.bz - line.az
    local width = math.sqrt(dx * dx + dz * dz)
    if width < 0.01 then return nil, "UNKNOWN_GROUND" end
    return { line = line, paintPolys = polys, areaKey = areaKey, width = width, areaType = chosen[1].type,
             openArea = openArea }, nil
end

--- The swept quad between the anchor line and this line, tip-paired.
---@return table|nil verts, number travel, number areaM2
function F.sweptQuad(anchor, line)
    if anchor == nil or line == nil then return nil, 0, 0 end
    -- Pair each tip with its nearer anchor tip by the summed squared tip distances.
    -- (The summed displacement vector cannot tell a swapped pair from a straight one:
    -- for a boom moved straight ahead both sums are the same vector.)
    local function d2(x1, z1, x2, z2) return (x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2) end
    local straight = d2(line.ax, line.az, anchor.ax, anchor.az) + d2(line.bx, line.bz, anchor.bx, anchor.bz)
    local swapped  = d2(line.ax, line.az, anchor.bx, anchor.bz) + d2(line.bx, line.bz, anchor.ax, anchor.az)
    local ax, az, bx, bz = line.ax, line.az, line.bx, line.bz
    if swapped < straight then
        ax, az, bx, bz = line.bx, line.bz, line.ax, line.az
    end
    -- travel is the movement of the line's midpoint
    local tx = (ax + bx - anchor.ax - anchor.bx) * 0.5
    local tz = (az + bz - anchor.az - anchor.bz) * 0.5
    local verts = {
        { x = anchor.ax, z = anchor.az }, { x = anchor.bx, z = anchor.bz },
        { x = bx, z = bz }, { x = ax, z = az },
    }
    local area = 0
    for i = 1, 4 do
        local p, q = verts[i], verts[i % 4 + 1]
        area = area + (p.x * q.z - q.x * p.z)
    end
    return verts, math.sqrt(tx * tx + tz * tz), math.abs(area) * 0.5
end

--- The x-extent of a polygon over the horizontal band [z0, z1]: every vertex in the
--- band and every edge crossing a band edge. nil when the polygon misses the band.
local function bandExtent(poly, z0, z1)
    local lo, hi = nil, nil
    local function take(x)
        if lo == nil or x < lo then lo = x end
        if hi == nil or x > hi then hi = x end
    end
    local n = #poly
    for i = 1, n do
        local p, q = poly[i], poly[i % n + 1]
        if p.z >= z0 and p.z <= z1 then take(p.x) end
        for _, zc in ipairs({ z0, z1 }) do
            if (p.z - zc) * (q.z - zc) < 0 then
                take(p.x + (q.x - p.x) * (zc - p.z) / (q.z - p.z))
            end
        end
        -- a horizontal edge lying inside the band is covered by its two vertices
    end
    return lo, hi
end

--- Every fine cell whose square, grown by `halo` cells, meets one of the polygons.
--- The cell (i, j) spans [-T/2 + i*g, -T/2 + (i+1)*g] on each axis; fn(i, j, cx, cz)
--- receives its centre. Returns the number of distinct cells, or nil with a reason
--- (OUTSIDE_MAP when a polygon leaves the terrain, UNKNOWN_GROUND over budget).
function F.forEachCell(polys, grain, halo, terrainSize, fn)
    local half = terrainSize * 0.5
    local h = halo * grain
    local seen, count = {}, 0
    local cellsPerRow = math.floor(terrainSize / grain + 0.5)
    for _, poly in ipairs(polys) do
        local minZ, maxZ
        for _, v in ipairs(poly) do
            if v.x < -half or v.x > half or v.z < -half or v.z > half then return nil, "OUTSIDE_MAP" end
            if minZ == nil or v.z < minZ then minZ = v.z end
            if maxZ == nil or v.z > maxZ then maxZ = v.z end
        end
        local j0 = math.max(0, math.floor((minZ - h + half) / grain))
        local j1 = math.min(cellsPerRow - 1, math.floor((maxZ + h + half) / grain))
        for j = j0, j1 do
            local z0 = -half + j * grain - h
            local z1 = -half + (j + 1) * grain + h
            local lo, hi = bandExtent(poly, z0, z1)
            if lo ~= nil then
                local i0 = math.max(0, math.floor((lo - h + half) / grain))
                local i1 = math.min(cellsPerRow - 1, math.floor((hi + h + half) / grain))
                for i = i0, i1 do
                    local key = j * cellsPerRow + i
                    if not seen[key] then
                        seen[key] = true
                        count = count + 1
                        if count > F.MAX_CELLS then return nil, "UNKNOWN_GROUND" end
                        fn(i, j, -half + (i + 0.5) * grain, -half + (j + 0.5) * grain, key)
                    end
                end
            end
        end
    end
    return count, nil
end

--- Whether a fruit state is a growing crop to feed. A cut or withered state is stubble or
--- remains, not a crop. AUTO reads each cell with this, and the field info reads the field
--- centre with it, so the two cannot disagree about what stubble is.
function F.isLivingCrop(desc, growth)
    local living = desc ~= nil and type(growth) == "number" and growth > 0
    if living and type(desc.getIsCut) == "function" and desc:getIsCut(growth) then living = false end
    if living and type(desc.getIsWithered) == "function" and desc:getIsWithered(growth) then living = false end
    return living
end

--- Classify one cell centre: its farmland, whether it is field ground, and its fruit.
local function readCell(env, x, z)
    local farmland = env.farmlandAt(x, z)
    local onField = env.onField(x, z)
    local fruitIndex, growthState = env.fruitAt(x, z)
    return { farmland = farmland, onField = onField, fruit = fruitIndex, growth = growthState, x = x, z = z }
end

--- The witness over the swept quad and the native paint polygons, with the guard.
---
--- Field edge (spec SoilFertilizer-auto-helper-edge-stop, B): a boom on an edge pass always
--- reaches a little off-field ground. An off-field cell (the field reader says false, the
--- farmland reader gives a number) is an edge cell when no farm can own its land (farmland
--- 0, or the not-buyable id: roads, towns) or it is on the farmland of the field's own
--- cells. Edge cells take no other check. They refuse the cycle only when the edge cells
--- among the core cells (the cells the polygons themselves meet, no ring) are more than
--- F.EDGE_SHARE of the core cells. Any other off-field cell refuses, ring included.
---@param polys table        the polygons that can meet treated ground
---@param opts table         { farmId, env, cache, soilRecordFor(farmlandId), cropKeyFor(desc), nExemptFor(desc, growth) }
---@return table verdict { accepted, state, reasons = {..}, fruitIndex, cropKey, farmlandId, cells, nExempt,
---                        fieldCells } where fieldCells is the number of field-ground core cells, nil when
---                        the walk did not finish
function F.witness(polys, opts)
    local env = opts.env or F.ENGINE
    local verdict = { accepted = false, reasons = {}, cells = 0, newCells = 0 }
    local reasons = {}
    local function add(reason) reasons[reason] = true end

    local terrainSize = env.terrainSize()
    local grain = terrainSize and env.fruitGrain(terrainSize)
    if terrainSize == nil or grain == nil or grain <= 0 then
        add("UNKNOWN_GROUND")
    else
        local cache = opts.cache or {}
        local access = opts.accessCache or {}
        local cropKeys = opts.cropKeyCache or {}
        local fruit, farmland = nil, nil
        local seenFarmlands = {}
        local standing = {}   -- [#1192] nExemptFor's answer per fruit and growth state, this call
        -- The core cells: the polygons with no ring. No engine read; the same limits as the
        -- walk below, which reaches every one of them.
        local core, coreCount = {}, 0
        F.forEachCell(polys, grain, 0, terrainSize, function(_i, _j, _cx, _cz, key)
            core[key] = true
            coreCount = coreCount + 1
        end)
        local offField, offCore = {}, {}   -- off-field farmlands seen; their core cell counts
        local onFarmlands = {}             -- farmlands of the field-ground cells
        local fieldCells = 0
        local count, why = F.forEachCell(polys, grain, F.GUARD_CELLS, terrainSize, function(_i, _j, cx, cz, key)
            local c = cache[key]
            if c == nil then
                c = readCell(env, cx, cz)
                cache[key] = c
                verdict.newCells = verdict.newCells + 1
            end
            -- off-field ground: judged after the walk, when the field's own farmland is known
            if c.onField == false and type(c.farmland) == "number" then
                offField[c.farmland] = true
                if core[key] then offCore[c.farmland] = (offCore[c.farmland] or 0) + 1 end
                return
            end
            if c.onField == true then
                if core[key] then fieldCells = fieldCells + 1 end
                if c.farmland ~= nil then onFarmlands[c.farmland] = true end
            end
            if c.farmland == nil or c.farmland == 0 or c.onField ~= true then add("UNKNOWN_GROUND") return end
            if opts.soilRecordFor ~= nil and not opts.soilRecordFor(c.farmland) then add("UNKNOWN_GROUND") return end
            if env.engineFieldFor(c.farmland) == nil then add("UNKNOWN_GROUND") return end
            -- One yes grants the farmland. A contract answers by position, and native
            -- accepts a work area when any of its corners passes, so a no at one cell
            -- does not decide. A farmland with no yes is refused after the walk.
            if opts.openArea ~= true then
                seenFarmlands[c.farmland] = true
                if not access[c.farmland]
                   and env.canAccess(opts.farmId, c.x, c.z, opts.vehicle, opts.workAreaType) == true then
                    access[c.farmland] = true
                end
            end
            if farmland ~= nil and c.farmland ~= farmland then add("MIXED_FIELD") end
            farmland = farmland or c.farmland
            -- Bare ground is not a crop an ordinary sprayer can target. The cell is on a
            -- known field with a soil record, so it is named bare ground, not unread ground
            -- (#1182). onField above answered through the same FSDensityMapUtil, so a nil
            -- fruit here is the engine's "no fruit". A missing fruit reader answers false.
            if c.fruit == false then add("UNKNOWN_GROUND") return end
            if c.fruit == nil or c.fruit == 0 then add("BARE_GROUND") return end
            local desc = env.fruitDesc(c.fruit)
            local ck = cropKeys[c.fruit]
            if ck == nil then
                ck = (desc ~= nil and opts.cropKeyFor ~= nil and opts.cropKeyFor(desc)) or false
                cropKeys[c.fruit] = ck
            end
            -- A cut or withered state is not a growing crop to feed.
            local living = F.isLivingCrop(desc, c.growth)
            if not ck or not living then add("UNSUPPORTED_CROP") end
            -- [#1192] one standing soybean or pea cell marks the width: a boom over
            -- emerged and not-yet-up cells of the same crop counts as standing
            if living and ck and opts.nExemptFor ~= nil then
                local byState = standing[c.fruit]
                if byState == nil then byState = {}; standing[c.fruit] = byState end
                local g = c.growth or false
                if byState[g] == nil then byState[g] = opts.nExemptFor(desc, c.growth) == true end
                if byState[g] then verdict.nExempt = true end
            end
            -- [#1182 pre-plant build] only bare ground and the cut or withered remains of a
            -- supported arable crop can take a build; a growing crop, a perennial or an
            -- unknown crop under the width cannot
            if living or not ck then verdict.notBuildable = true end
            if fruit ~= nil and c.fruit ~= fruit then add("MIXED_CROP") end
            fruit = fruit or c.fruit
        end)
        if count == nil then add(why) else verdict.cells = count end
        -- the field edge: off-field ground no farm can own, or on the field's own farmland,
        -- up to F.EDGE_SHARE of the core cells; any other off-field ground refuses
        local notBuyable = env.notBuyableFarmland ~= nil and env.notBuyableFarmland() or nil
        local edgeCore = 0
        for id in pairs(offField) do
            if id == 0 or id == notBuyable or onFarmlands[id] then
                edgeCore = edgeCore + (offCore[id] or 0)
            else
                add("UNKNOWN_GROUND")
            end
        end
        -- (a walk with no field ground at all also refuses here: every core cell is off-field)
        if edgeCore > F.EDGE_SHARE * coreCount then add("UNKNOWN_GROUND") end
        if count ~= nil then verdict.fieldCells = fieldCells end
        for id in pairs(seenFarmlands) do
            if not access[id] then add("FARM_ACCESS") end
        end
        if count == 0 then add("UNKNOWN_GROUND") end
        verdict.fruitIndex = fruit
        verdict.farmlandId = farmland
        verdict.cropKey = (fruit ~= nil and cropKeys[fruit]) or nil
        if verdict.cropKey == false then verdict.cropKey = nil end
    end

    for _, r in ipairs(TargetNutrientCore.REASON_ORDER) do
        if reasons[r] then verdict.reasons[#verdict.reasons + 1] = r end
    end
    if #verdict.reasons == 0 then
        verdict.accepted = true
        verdict.state = nil
    elseif reasons.UNKNOWN_GROUND or reasons.OUTSIDE_MAP then
        verdict.state = TargetNutrientCore.STATE.UNDETERMINED
    else
        verdict.state = TargetNutrientCore.STATE.INACTIVE
    end
    return verdict
end
