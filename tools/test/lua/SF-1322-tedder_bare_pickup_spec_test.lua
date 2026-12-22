-- SF-1322-tedder_bare_pickup_spec_test.lua
--
-- SoilFertilizer #1322 "FPS drop while using tedder". A lowered, running tedder asks the
-- engine for a pickup of each of its input types on every work area on every frame
-- (Tedder.lua processTedderArea), over bare ground as over a windrow. The ground-condition
-- observer read the occupancy of every cell the pickup could reach, three types before and
-- three after, to learn that nothing was there: on a Poettinger HIT 16.18 T that was about
-- 3,500 density reads, 10 ms of main-thread time, every frame (measured in game, see the PR).
-- A pickup that finds none of its type in reach changes no cell, so the observer asks once.
--
-- THE ENTRY POINT IS THE ONE THE TEDDER CARRIER BAR USES. Production enters through
-- SoilFertilitySystem.new, the family armed in production's own order, and
-- HookManager:installTedderHook; a pass is the engine's per-area order calling the wrapped
-- work-area pointer, whose native body calls the real (wrapped) tipToGroundAroundLine.
-- Nothing here opens a frame or calls the observer by hand.
--
-- Groups:
--   B  bare ground: the pass reads once per pickup, marks nothing, projects nothing
--   M  material in reach: the full read still runs and the condition still moves
--   E  material at the very edge of the envelope is still found (the probe holds every cell)
--   G  the probe rectangle holds every enumerated cell, for many lines (pure geometry)
--   X  an envelope the full path would not read (over the cap, off the map) keeps its old answer
--   U  an unreadable probe falls back to the full path
--
--!load: tools/test/lua/RSF-F208-s3-engine_model.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, src/ground/GroundConditionCells.lua, src/ground/GroundConditionCoordinator.lua, src/ground/GroundConditionAdmission.lua, src/ground/GroundNativeObserver.lua, src/ground/GroundMovementProjector.lua, src/ground/GroundMovementCarrier.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end

local FT = ENGINE.FT
local O, C = GroundNativeObserver, GroundMovementCarrier

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

local W = {}
local function world(today)
    HEIGHT.pixels = {}
    local settings = { enabled = true }
    local sys = SoilFertilitySystem.new(settings)
    local vm, age, wet = ENGINE.newValueMaps()
    W.sys, W.age, W.wet = sys, age, wet
    g_currentMission = { environment = { currentMonotonicDay = today }, vehicleSystem = ENGINE.newVehicleSystem() }
    sys.hookManager:installVehicleRoutes()
    g_SoilFertilityManager = { settings = settings, soilSystem = sys }
    sys.materialDown.ageAppliedThroughDay = today
    sys.materialWetness.appliedThroughDay = today
    local armedCells = sys.groundConditionCells:arm(vm)
    local armedCoord = armedCells and sys.groundConditionCoordinator:arm(sys.groundConditionCells, sys.materialDown, sys.materialWetness, sys)
    local armedAdmit = armedCoord and sys.groundConditionAdmission:arm(sys.groundConditionCoordinator, sys.groundConditionCells)
    return armedCells and armedCoord and armedAdmit
end
local function cellAge(gx, gz) return ENGINE.layerGet(W.age, gx, gz) end
local function cellWet(gx, gz) return ENGINE.layerGet(W.wet, gx, gz) end
local function setCell(gx, gz, ageRaw, wetRaw) ENGINE.layerSet(W.age, gx, gz, ageRaw) ENGINE.layerSet(W.wet, gx, gz, wetRaw) end
local function condition(gx, gz) return cellAge(gx, gz) .. "/" .. cellWet(gx, gz) end

local function tedderInWorld(uid)
    local tedder, work, drop = ENGINE.newTedder({ uid = uid or "tedder", x0 = 0, z0 = 0, width = 8, depth = 2, dropZ = 6 })
    g_currentMission.vehicleSystem.vehicles[#g_currentMission.vehicleSystem.vehicles + 1] = tedder
    return tedder, work, drop
end

-- What the engine is asked for: density reads (the model's getFillLevelAtArea) and
-- pickups (a tip with a negative delta), counted OUTSIDE the mod's wraps.
local COUNT = { reads = 0, picks = 0, drops = 0 }
local nativeRead = DensityMapHeightUtil.getFillLevelAtArea
DensityMapHeightUtil.getFillLevelAtArea = function(...)
    COUNT.reads = COUNT.reads + 1
    return nativeRead(...)
end
local function counted(fn)
    COUNT.reads, COUNT.picks, COUNT.drops = 0, 0, 0
    fn()
    return COUNT.reads, COUNT.picks
end
local function install(tedder)
    W.sys.hookManager:installTedderHook()
    local inner = DensityMapHeightUtil.tipToGroundAroundLine
    DensityMapHeightUtil.tipToGroundAroundLine = function(vehicle, delta, ...)
        if delta < 0 then COUNT.picks = COUNT.picks + 1 else COUNT.drops = COUNT.drops + 1 end
        return inner(vehicle, delta, ...)
    end
    return tedder
end

-- ══════════════════════════════════════════════════════════════════════════
-- B. BARE GROUND
-- ══════════════════════════════════════════════════════════════════════════
group("B", function()
    T.ok("B0 [world] the family arms in production's order", world(100) == true)
    local tedder = install(tedderInWorld())
    local cellsBefore = O.stats.cellsRead
    local reads, picks = counted(function() for _ = 1, 10 do ENGINE.tick(tedder, 16) end end)
    T.ok("B1 [reached] the tedder asked the engine for pickups", picks >= 10)
    T.eq("B2 a pickup over bare ground reads the ground once, not once per cell and type", reads, picks)
    T.eq("B3 nothing is marked unavailable", W.sys.groundConditionCoordinator:getUnavailableCount(), 0)
    T.eq("B4 nothing is projected or cleared", C.stats.projected .. "/" .. C.stats.cleared, "0/0")
    T.ok("B5 the observer's cell counter did not move (no cell was read)", O.stats.cellsRead == cellsBefore)
    T.ok("B6 the carrier still opened its frame for every work area pass", C.stats.frames >= 10)
end)

-- ══════════════════════════════════════════════════════════════════════════
-- M. MATERIAL IN REACH
-- ══════════════════════════════════════════════════════════════════════════
group("M", function()
    world(100)
    local tedder = install(tedderInWorld())
    HEIGHT.fill(FT.GRASS_WINDROW, 0, 0, 8, 2, 50)
    setCell(8, 8, 3, 60)
    setCell(9, 8, 5, 100)
    local reads, picks = counted(function() ENGINE.tick(tedder, 16) end)
    T.ok("M1 [reached] the pass picked up the grass", HEIGHT.total(FT.GRASS_WINDROW) == 0)
    T.ok("M2 with material in reach the cells are still read, per cell and type", reads > picks * 6)
    T.eq("M3 and the condition still moves with the grass (oldest age, wettest band)", condition(8, 9) .. " " .. condition(9, 9), "5/100 5/100")
    T.eq("M4 the emptied source cells are cleared", condition(8, 8) .. " " .. condition(9, 8), "0/0 0/0")
    -- the next pass finds nothing again and reads once per pickup
    local reads2, picks2 = counted(function() ENGINE.tick(tedder, 16) end)
    T.eq("M5 the pass after it, over ground now bare of grass, is back to one read per pickup", reads2, picks2)
    T.eq("M6 and leaves the moved condition alone", condition(8, 9) .. " " .. condition(9, 9), "5/100 5/100")
end)

-- ══════════════════════════════════════════════════════════════════════════
-- E. THE EDGE OF THE ENVELOPE
-- ══════════════════════════════════════════════════════════════════════════
group("E", function()
    world(100)
    local tedder, work = tedderInWorld()
    install(tedder)
    local geometry = W.sys.groundConditionCells:getConditionGeometry()
    -- the line the native body asks for, and the cells the observer would enumerate for it
    local lsx, _, lsz, lex, _, lez, lineRadius = DensityMapHeightUtil.getLineByAreaDimensions(
        work.start.x, 0, work.start.z, work.width.x, 0, work.width.z, work.height.x, 0, work.height.z, true)
    local cells = O.envelopeCells(geometry, lsx, lsz, lex, lez, lineRadius + ENGINE.DEFAULT_RADIUS)
    T.ok("E0 [reached] the envelope names cells", cells ~= nil and #cells > 0)
    -- one pixel of grass in the far corner of each outermost cell in turn
    local picked, total = 0, 0
    for _, which in ipairs({ "x1", "z2", "x0", "z0" }) do
        local best
        for _, cell in ipairs(cells) do
            local score = (which == "x1" and cell.x1) or (which == "z2" and cell.z2) or (which == "x0" and -cell.x0) or -cell.z0
            if best == nil or score > best.score then best = { cell = cell, score = score } end
        end
        local cell = best.cell
        local px = which == "x0" and cell.x0 + ENGINE.PIXEL * 0.5 or cell.x1 - ENGINE.PIXEL * 0.5
        local pz = which == "z0" and cell.z0 + ENGINE.PIXEL * 0.5 or cell.z2 - ENGINE.PIXEL * 0.5
        HEIGHT.pixels = {}
        HEIGHT.set(FT.GRASS_WINDROW, math.floor(px / ENGINE.PIXEL), math.floor(pz / ENGINE.PIXEL), 10)
        local reads, picks = counted(function() ENGINE.tick(tedder, 16) end)
        total = total + 1
        if reads > picks then picked = picked + 1 end
    end
    T.eq("E1 grass in the outermost pixel of the outermost cell, on each side, still takes the full read", picked, total)
end)

-- ══════════════════════════════════════════════════════════════════════════
-- G. THE PROBE RECTANGLE HOLDS EVERY ENUMERATED CELL
-- ══════════════════════════════════════════════════════════════════════════
group("G", function()
    world(100)
    local geometry = W.sys.groundConditionCells:getConditionGeometry()
    local seed = 12345
    local function rnd() seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648 end
    local lines, cellsChecked, outside, tight = 0, 0, 0, 0
    for _ = 1, 300 do
        local sx, sz = (rnd() - 0.5) * 40, (rnd() - 0.5) * 40
        local angle, len = rnd() * 2 * math.pi, rnd() * 20
        if rnd() < 0.1 then len = 0 end
        local ex, ez = sx + math.cos(angle) * len, sz + math.sin(angle) * len
        local reach = rnd() * 6
        local cells = O.envelopeCells(geometry, sx, sz, ex, ez, reach)
        local x0, z0, x1, z1, x2, z2 = O.pickupProbeArea(geometry.grainMetres, sx, sz, ex, ez, reach)
        if cells ~= nil then
            lines = lines + 1
            -- the area is x0,z0 + a*(x1-x0,z1-z0) + b*(x2-x0,z2-z0), a and b in 0..1
            local ux, uz, vx, vz = x1 - x0, z1 - z0, x2 - x0, z2 - z0
            local det = ux * vz - uz * vx
            for _, cell in ipairs(cells) do
                local corners = { { cell.x0, cell.z0 }, { cell.x1, cell.z0 }, { cell.x0, cell.z2 }, { cell.x1, cell.z2 } }
                for _, p in ipairs(corners) do
                    cellsChecked = cellsChecked + 1
                    local dx, dz = p[1] - x0, p[2] - z0
                    local a = (dx * vz - dz * vx) / det
                    local b = (ux * dz - uz * dx) / det
                    if a < -1e-9 or a > 1 + 1e-9 or b < -1e-9 or b > 1 + 1e-9 then outside = outside + 1 end
                    -- and with at least one grain to spare on every side (a pixel on the edge of a cell must not be missed)
                    local ma, mb = geometry.grainMetres / math.sqrt(ux * ux + uz * uz), geometry.grainMetres / math.sqrt(vx * vx + vz * vz)
                    if a < ma or a > 1 - ma or b < mb or b > 1 - mb then tight = tight + 1 end
                end
            end
        end
    end
    T.eq("G3 every corner has a full grain to spare inside the rectangle, on rotated lines too", tight, 0)
    T.ok("G0 [reached] lines were enumerated", lines > 200 and cellsChecked > 1000)
    T.eq("G1 every corner of every enumerated cell lies inside the probe rectangle", outside, 0)
    T.ok("G2 a non-finite argument gives no rectangle", O.pickupProbeArea(2, 0, 0, 0 / 0, 1, 1) == nil and O.pickupProbeArea(2, 0, 0, 1, 1, -1) == nil)
end)

-- ══════════════════════════════════════════════════════════════════════════
-- X. AN ENVELOPE THE FULL PATH WOULD NOT READ KEEPS ITS OLD ANSWER
-- ══════════════════════════════════════════════════════════════════════════
group("X", function()
    -- An envelope that names more cells than the observer reads (the cap lowered to 2 here): every cell it
    -- covers is marked unavailable, with or without material, as before the probe.
    world(100)
    local savedCap = O.MAX_CELLS
    O.MAX_CELLS = 2
    local tedder = install(tedderInWorld())
    local refusedBefore, cellsBefore = O.stats.refusedEnvelopes, O.stats.cellsRead
    local reads, picks = counted(function() ENGINE.tick(tedder, 16) end)
    O.MAX_CELLS = savedCap
    T.ok("X1 [reached] the pickup asked for an envelope over the read cap", O.stats.refusedEnvelopes > refusedBefore)
    T.ok("X2 over bare ground it is still marked unavailable cell by cell, not skipped as empty", W.sys.groundConditionCoordinator:getUnavailableCount() > 0)
    T.ok("X3 and no cell was read", O.stats.cellsRead == cellsBefore)

    -- The cap's boundary: an envelope of exactly the cap is read (so the shortcut applies and
    -- reads once), one cell over it is refused.
    world(100)
    local t2, work2 = tedderInWorld()
    install(t2)
    local geometry = W.sys.groundConditionCells:getConditionGeometry()
    local lsx, _, lsz, lex, _, lez, lineRadius = DensityMapHeightUtil.getLineByAreaDimensions(
        work2.start.x, 0, work2.start.z, work2.width.x, 0, work2.width.z, work2.height.x, 0, work2.height.z, true)
    local n = O.envelopeCells(geometry, lsx, lsz, lex, lez, lineRadius + ENGINE.DEFAULT_RADIUS, nil, true)
    T.ok("X5 [reached] the tedder's envelope has a known cell count", type(n) == "number" and n > 2)
    O.MAX_CELLS = n
    local empty0, refused0 = O.stats.emptyPickups or 0, O.stats.refusedEnvelopes
    local reads5, picks5 = counted(function() ENGINE.tick(t2, 16) end)
    T.ok("X6 an envelope of exactly the cap takes the shortcut: one read per pickup, nothing refused",
        reads5 == picks5 and (O.stats.emptyPickups or 0) > empty0 and O.stats.refusedEnvelopes == refused0)
    O.MAX_CELLS = n - 1
    local refused1 = O.stats.refusedEnvelopes
    counted(function() ENGINE.tick(t2, 16) end)
    O.MAX_CELLS = savedCap
    T.ok("X7 one cell over the cap keeps the refused envelope", O.stats.refusedEnvelopes > refused1)

    -- A line off the map: the envelope is refused (OFF_MAP) as before.
    world(100)
    local off = ENGINE.newTedder({ uid = "off", x0 = ENGINE.TERRAIN * 2, z0 = 0, width = 8, depth = 2, dropZ = 6 })
    g_currentMission.vehicleSystem.vehicles[#g_currentMission.vehicleSystem.vehicles + 1] = off
    install(off)
    local refused2 = O.stats.refusedEnvelopes
    counted(function() ENGINE.tick(off, 16) end)
    T.ok("X8 a pickup line off the map keeps its refused envelope", O.stats.refusedEnvelopes > refused2)
end)

-- ══════════════════════════════════════════════════════════════════════════
-- U. AN UNREADABLE PROBE
-- ══════════════════════════════════════════════════════════════════════════
group("U", function()
    world(100)
    local tedder = install(tedderInWorld())
    HEIGHT.fill(FT.GRASS_WINDROW, 0, 0, 8, 2, 50)
    setCell(8, 8, 3, 60)
    setCell(9, 8, 5, 100)
    -- the probe's read raises: the full path must run and the pass must come out the same
    local armedRead = DensityMapHeightUtil.getFillLevelAtArea
    local first = true
    DensityMapHeightUtil.getFillLevelAtArea = function(...)
        if first then first = false; error("density read failed") end
        return armedRead(...)
    end
    local reads, picks = counted(function() ENGINE.tick(tedder, 16) end)
    DensityMapHeightUtil.getFillLevelAtArea = armedRead
    T.ok("U1 [reached] the pass picked up the grass", HEIGHT.total(FT.GRASS_WINDROW) == 0)
    T.eq("U2 a probe that raises falls back to the full read and the condition still moves", condition(8, 9) .. " " .. condition(9, 9), "5/100 5/100")
    T.ok("U3 the fallback read cells", reads > picks)
end)
