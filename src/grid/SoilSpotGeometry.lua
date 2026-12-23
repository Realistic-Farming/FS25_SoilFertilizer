-- Dormant source geometry for the shared 2 m spot-spray planner.
-- No native paint, debit, Soil write or gameplay consumer is connected here.
do
SoilSpotGeometry = SoilSpotGeometry or {}

local CELL = 2
local EPS = 1e-9
local AXES = { "x", "z" }

local function finite(n)
    return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

local function point(p)
    return type(p) == "table" and finite(p.x) and finite(p.z)
end

local function clip(poly, axis, bound, lower)
    local out = {}
    if #poly == 0 then return out end
    local function inside(p)
        if lower then return p[axis] >= bound - EPS end
        return p[axis] <= bound + EPS
    end
    local prior = poly[#poly]
    local priorIn = inside(prior)
    for _, current in ipairs(poly) do
        local currentIn = inside(current)
        if currentIn ~= priorIn then
            local span = current[axis] - prior[axis]
            if span ~= 0 then
                local t = (bound - prior[axis]) / span
                out[#out + 1] = { x = prior.x + t * (current.x - prior.x),
                    z = prior.z + t * (current.z - prior.z) }
            end
        end
        if currentIn then out[#out + 1] = current end
        prior, priorIn = current, currentIn
    end
    return out
end

local function polygonArea(poly)
    if #poly < 3 then return 0 end
    local ax, az = poly[1].x, poly[1].z
    local twice = 0
    -- Use cell-local differences. World-coordinate products cancel at
    -- distant map corners before the clipped area can be recovered.
    for i = 2, #poly - 1 do
        local a, b = poly[i], poly[i + 1]
        twice = twice + (a.x - ax) * (b.z - az) - (b.x - ax) * (a.z - az)
    end
    return math.abs(twice) / 2
end

local function contains(s, ux, uz, vx, vz, det, x, z)
    local dx, dz = x - s.x, z - s.z
    local u = (dx * vz - dz * vx) / det
    local v = (ux * dz - uz * dx) / det
    -- False negatives at a machine boundary are acceptable; a tolerance here can authorize
    -- a full native square that extends outside the actual sweep.
    return u >= 0 and u <= 1 and v >= 0 and v <= 1
end

-- A concave field edge can pass between four interior corners. Require the
-- centre to be interior and the complete square to miss every boundary edge.
function SoilSpotGeometry.squareInsideField(poly, minX, minZ)
    if type(poly) ~= "table" or #poly < 3 or not finite(minX) or not finite(minZ) then
        return false
    end
    local cx, cz = minX + CELL / 2, minZ + CELL / 2
    local inside = false
    for i = 1, #poly do
        local a, b = poly[i], poly[i % #poly + 1]
        if not point(a) or not point(b) then return false end
        local lo, hi = 0, 1
        for _, axis in ipairs(AXES) do
            local bound = axis == "x" and minX or minZ
            local first, delta = a[axis], b[axis] - a[axis]
            if delta == 0 then
                if first < bound or first > bound + CELL then lo, hi = 1, 0 end
            else
                local enter = (bound - first) / delta
                local leave = (bound + CELL - first) / delta
                lo = math.max(lo, math.min(enter, leave))
                hi = math.min(hi, math.max(enter, leave))
            end
        end
        if lo <= hi then return false end
        if (a.z > cz) ~= (b.z > cz)
            and cx < a.x + (b.x - a.x) * (cz - a.z) / (b.z - a.z) then inside = not inside end
    end
    return inside
end

--- Classify one 2 m square against one captured same-cycle parallelogram.
--- `full` is only a geometric candidate for later server-owned native paint, never actuation.
--- Full-square domain/ownership, source/debit and native raster bounds are separate gates.
function SoilSpotGeometry.classify(sweep, minX, minZ)
    if type(sweep) ~= "table" or not point(sweep.start) or not point(sweep.width)
        or not point(sweep.height) or not finite(minX) or not finite(minZ) then
        return nil, "SWEEP_INVALID"
    end
    local s, w, h = sweep.start, sweep.width, sweep.height
    local ux, uz = w.x - s.x, w.z - s.z
    local vx, vz = h.x - s.x, h.z - s.z
    local det = ux * vz - uz * vx
    if not finite(det) or math.abs(det) <= EPS then return nil, "SWEEP_INVALID" end
    local poly = { s, w, { x = w.x + vx, z = w.z + vz }, h }
    poly = clip(poly, "x", minX, true)
    poly = clip(poly, "x", minX + CELL, false)
    poly = clip(poly, "z", minZ, true)
    poly = clip(poly, "z", minZ + CELL, false)
    local area = polygonArea(poly)
    if not finite(area) then return nil, "SWEEP_INVALID" end
    if area < EPS then area = 0 end
    if area > CELL * CELL then area = CELL * CELL end
    local full = area >= CELL * CELL - EPS
        and contains(s, ux, uz, vx, vz, det, minX, minZ)
        and contains(s, ux, uz, vx, vz, det, minX + CELL, minZ)
        and contains(s, ux, uz, vx, vz, det, minX + CELL, minZ + CELL)
        and contains(s, ux, uz, vx, vz, det, minX, minZ + CELL)
    return { overlapArea = area, full = full,
        nativeCandidateArea = full and CELL * CELL or 0,
        residualArea = full and 0 or area }
end

-- Derive an exact rectangle where the captured sweep allows one. A rotated
-- intersection may be a polygon with more than four corners and cannot be
-- represented by inflating a native parallelogram to its bounding box.
function SoilSpotGeometry.paintRectangle(sweep, minX, minZ)
    local coverage, reason = SoilSpotGeometry.classify(sweep, minX, minZ)
    if coverage == nil then return nil, reason end
    if coverage.full then
        return { x0 = minX, z0 = minZ, x1 = minX + CELL, z1 = minZ + CELL,
            area = CELL * CELL, full = true }
    end
    if coverage.overlapArea == 0 then return nil, "NO_SWEEP_INTERSECTION" end
    local s, w, h = sweep.start, sweep.width, sweep.height
    if not ((s.x == w.x and s.z == h.z) or (s.z == w.z and s.x == h.x)) then
        return nil, "UNREPRESENTABLE_SWEEP"
    end
    local x0, x1 = math.max(minX, math.min(s.x, w.x, h.x)), math.min(minX + CELL, math.max(s.x, w.x, h.x))
    local z0, z1 = math.max(minZ, math.min(s.z, w.z, h.z)), math.min(minZ + CELL, math.max(s.z, w.z, h.z))
    return { x0 = x0, z0 = z0, x1 = x1, z1 = z1, area = (x1 - x0) * (z1 - z0) }
end

-- Decompose a clipped sweep into complete native pixels when the caller has
-- independently proved this raster's axes and origin. Coalesce consecutive
-- pixels with identical row spans to reduce native calls. A slanted edge
-- can still leave partial pixels withheld; never expand a row to fill them.
function SoilSpotGeometry.completeRasterRectangles(sweep, minX, minZ, raster)
    local coverage, why = SoilSpotGeometry.classify(sweep, minX, minZ)
    if coverage == nil then return nil, why end
    if type(raster) ~= "table" or not finite(raster.originX) or not finite(raster.originZ)
        or not finite(raster.stepX) or raster.stepX <= 0 or not finite(raster.stepZ) or raster.stepZ <= 0 then
        return nil, "RASTER_GRID_UNAVAILABLE"
    end
    local sx, sz = raster.stepX, raster.stepZ
    local nx, nz = CELL / sx, CELL / sz
    if nx < 1 or nz < 1 or nx > 8 or nz > 8 or nx % 1 ~= 0 or nz % 1 ~= 0
        or (minX - raster.originX) % sx ~= 0 or (minZ - raster.originZ) % sz ~= 0 then
        return nil, "RASTER_GRID_UNALIGNED"
    end
    local s, w, h = sweep.start, sweep.width, sweep.height
    local ux, uz, vx, vz = w.x - s.x, w.z - s.z, h.x - s.x, h.z - s.z
    local det = ux * vz - uz * vx
    local function inside(x, z)
        return contains(s, ux, uz, vx, vz, det, x, z)
    end
    local rects, prior, pixels = {}, {}, 0
    for z = 0, nz - 1 do
        local z0, z1 = minZ + z * sz, minZ + (z + 1) * sz
        local row, first = {}, nil
        for x = 0, nx do
            local x0, x1 = minX + x * sx, minX + (x + 1) * sx
            local complete = x < nx and inside(x0, z0) and inside(x1, z0)
                and inside(x0, z1) and inside(x1, z1)
            if complete then
                first = first or x
                pixels = pixels + 1
            elseif first ~= nil then
                local key = first * (nx + 1) + x
                local rect = prior[key]
                if rect == nil then
                    rect = { x0 = minX + first * sx, x1 = x0, z0 = z0 }
                    rects[#rects + 1] = rect
                end
                rect.z1 = z1
                row[key], first = rect, nil
            end
        end
        prior = row
    end
    local area = pixels * sx * sz
    if area > coverage.overlapArea + EPS then return nil, "RASTER_GEOMETRY_CHANGED" end
    return { rectangles = rects, pixels = pixels, candidateArea = area,
        withheldArea = math.max(0, coverage.overlapArea - area) }
end

--- Enumerate every positive-area 2 m square touched by one captured sweep.
--- This is geometry only: the caller must establish server admission and ownership.
function SoilSpotGeometry.enumerateSweepCells(sweep, grid)
    if type(grid) ~= "table" or not finite(grid.originX) or not finite(grid.originZ)
        or type(sweep) ~= "table" or not point(sweep.start)
        or not point(sweep.width) or not point(sweep.height) then
        return nil, "SWEEP_INVALID"
    end
    local s, w, h = sweep.start, sweep.width, sweep.height
    local dx, dz = h.x - s.x, h.z - s.z
    local ux, uz = w.x - s.x, w.z - s.z
    local determinant = ux * dz - uz * dx
    if not finite(determinant) or math.abs(determinant) <= EPS then
        return nil, "SWEEP_INVALID"
    end
    local farX, farZ = w.x + dx, w.z + dz
    if not finite(farX) or not finite(farZ) then return nil, "SWEEP_INVALID" end
    local minX, maxX = math.min(s.x, w.x, h.x, farX), math.max(s.x, w.x, h.x, farX)
    local minZ, maxZ = math.min(s.z, w.z, h.z, farZ), math.max(s.z, w.z, h.z, farZ)
    local firstX = math.floor((minX - grid.originX) / CELL)
    local lastX = math.ceil((maxX - grid.originX) / CELL) - 1
    local firstZ = math.floor((minZ - grid.originZ) / CELL)
    local lastZ = math.ceil((maxZ - grid.originZ) / CELL) - 1
    local countX, countZ = lastX - firstX + 1, lastZ - firstZ + 1
    if not finite(countX) or not finite(countZ) or countX < 1 or countZ < 1
        or countX * countZ > 4096 then return nil, "SWEEP_BOUNDS" end
    local cells = {}
    for gx = firstX, lastX do
        for gz = firstZ, lastZ do
            local geometry, why = SoilSpotGeometry.classify(sweep,
                grid.originX + gx * CELL, grid.originZ + gz * CELL)
            if geometry == nil then return nil, why end
            if geometry.overlapArea > EPS then
                cells[#cells + 1] = { gx = gx, gz = gz,
                    overlapArea = geometry.overlapArea, full = geometry.full,
                    residualArea = geometry.residualArea }
            end
        end
    end
    return cells
end
end
