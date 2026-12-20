-- SF-1322-windrow_reads_spec_test.lua
--
-- SoilFertilizer #1322, the part #1342 left: a lowered tedder, windrower, baler or mower that is
-- working a REAL windrow (or cutting grass) still read the occupancy of every cell its pickup could
-- reach, three types before the call and three after, for each pickup, each frame. Measured in game
-- on a Kuhn GA 4731 over a 4,000 L windrow: about 295 density reads per pickup, 1.36 ms per frame
-- for the mod's own work, against a 0.5 ms bar (see the PR). A windrow is a thin strip inside an
-- envelope several times wider, and almost always one type: after the one read that finds the type
-- (#1342's probe), the other types are probed once over the same rectangle, a type that is not there
-- is zero on every cell without being read, and a cell that held nothing is still empty after a pickup.
--
-- THE ENTRY POINT IS THE ONE THE TEDDER CARRIER BAR USES (see SF-1322-tedder_bare_pickup_spec_test.lua):
-- SoilFertilitySystem.new, the family armed in production's order, HookManager:installTedderHook, and a
-- pass is the engine's per-area order calling the wrapped work-area pointer.
--
-- Groups:
--   R  reads per pickup over a windrow: far fewer, and the condition still moves
--   Q  the record the handlers get (cell before and after, per type) equals the full read, for random scenes
--   T  a type other than the picked one lying in reach is still recorded
--   U  an unreadable type probe falls back to reading every type on every cell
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
-- R. READS OVER A WINDROW
-- ══════════════════════════════════════════════════════════════════════════
group("R", function()
    world(100)
    local tedder = install(tedderInWorld())
    HEIGHT.fill(FT.GRASS_WINDROW, 0, 0, 8, 2, 50)
    setCell(8, 8, 3, 60)
    setCell(9, 8, 5, 100)
    local cells0 = O.stats.cellsRead
    local reads, picks = counted(function() ENGINE.tick(tedder, 16) end)
    local cells = O.stats.cellsRead - cells0
    T.ok("R1 [reached] the pass picked up the grass and read cells (reads=" .. reads .. " picks=" .. picks .. " cells=" .. cells .. ")", HEIGHT.total(FT.GRASS_WINDROW) == 0 and cells >= 8)
    -- development read every type of every cell twice: 6 reads per cell
    T.ok("R2 over a windrow the density reads are at most two per cell read (was six, and more for the drop)", reads <= cells * 2)
    T.ok("R2b the whole pass, pickup and the drop it makes, is under 40 density reads (was 97)", reads < 40)
    T.eq("R3 the condition still moves with the grass (oldest age, wettest band)", condition(8, 9) .. " " .. condition(9, 9), "5/100 5/100")
    T.eq("R4 the emptied source cells are cleared", condition(8, 8) .. " " .. condition(9, 8), "0/0 0/0")
end)

-- ══════════════════════════════════════════════════════════════════════════
-- Q. THE RECORD EQUALS THE FULL READ
-- ══════════════════════════════════════════════════════════════════════════
local function sameLevels(a, b)
    if a == nil or b == nil then return a == b end
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k, v in pairs(b) do if a[k] ~= v then return false end end
    return true
end
-- Wraps the carrier's handler so that each primitive's recorded before and after are compared with
-- the plain per-cell, per-type read taken at the same moments. Returns a table of counts.
local function watchRecords()
    local R = { prims = 0, cells = 0, badBefore = 0, badAfter = 0, badWhole = 0 }
    local refBefore = {}
    local origBefore, origOn = C.beforePrimitive, C.onPrimitive
    C.beforePrimitive = function(frame, prim)
        refBefore = {}
        if prim.cells ~= nil and not prim.unobservable then
            for i, cell in ipairs(prim.cells) do
                local lv, whole = O.readCell(cell, prim.typeIndices, prim.windrowSet)
                refBefore[i] = { lv, whole }
            end
        end
        return origBefore(frame, prim)
    end
    C.onPrimitive = function(frame, prim)
        if prim.cells ~= nil and not prim.unobservable then
            R.prims = R.prims + 1
            for i, cell in ipairs(prim.cells) do
                R.cells = R.cells + 1
                local lvA, wholeA = O.readCell(cell, prim.typeIndices, prim.windrowSet)
                local rb = refBefore[i]
                if rb ~= nil and not sameLevels(cell.before, rb[1]) then R.badBefore = R.badBefore + 1 end
                if not sameLevels(cell.after, lvA) then R.badAfter = R.badAfter + 1 end
                if rb ~= nil and (cell.beforeWhole ~= rb[2] or cell.afterWhole ~= wholeA) then R.badWhole = R.badWhole + 1 end
            end
        end
        return origOn(frame, prim)
    end
    R.restore = function() C.beforePrimitive, C.onPrimitive = origBefore, origOn end
    return R
end

group("Q", function()
    local seed = 4242
    local function rnd() seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648 end
    local scenes, prims, cells, badB, badA, badW, withMaterial = 0, 0, 0, 0, 0, 0, 0
    for scene = 1, 30 do
        world(100)
        local tedder = install(tedderInWorld("t" .. scene))
        local types = { FT.GRASS_WINDROW, FT.DRYGRASS_WINDROW, FT.STRAW }
        local n = 0
        for _, ft in ipairs(types) do
            if rnd() < 0.7 then
                local x0, z0 = math.floor(rnd() * 8) - 1, math.floor(rnd() * 3) - 1
                local x1, z1 = x0 + 1 + math.floor(rnd() * 6), z0 + 1 + math.floor(rnd() * 3)
                HEIGHT.fill(ft, x0, z0, x1, z1, 5 + math.floor(rnd() * 80))
                n = n + 1
            end
        end
        if n > 0 then withMaterial = withMaterial + 1 end
        local R = watchRecords()
        for _ = 1, 2 do ENGINE.tick(tedder, 16) end
        R.restore()
        scenes, prims, cells = scenes + 1, prims + R.prims, cells + R.cells
        badB, badA, badW = badB + R.badBefore, badA + R.badAfter, badW + R.badWhole
    end
    T.ok("Q0 [reached] random scenes with material were observed", withMaterial >= 15 and prims > 30 and cells > 500)
    T.eq("Q1 every cell's recorded before-levels equal the full read", badB, 0)
    T.eq("Q2 every cell's recorded after-levels equal the full read", badA, 0)
    T.eq("Q3 every whole-cell sum equals the full read", badW, 0)
end)

-- ══════════════════════════════════════════════════════════════════════════
-- T. ANOTHER TYPE IN REACH IS STILL RECORDED
-- ══════════════════════════════════════════════════════════════════════════
group("T", function()
    world(100)
    local tedder = install(tedderInWorld())
    HEIGHT.fill(FT.GRASS_WINDROW, 0, 0, 8, 2, 50)
    HEIGHT.set(FT.STRAW, 3, 1, 40)     -- one pixel of straw in the same envelope
    local R = watchRecords()
    ENGINE.tick(tedder, 16)
    R.restore()
    T.ok("T1 [reached] cells were observed", R.cells > 20)
    T.eq("T2 the straw pixel's cell is recorded as the full read records it (before)", R.badBefore, 0)
    T.eq("T3 and after the pass", R.badAfter, 0)
end)

-- ══════════════════════════════════════════════════════════════════════════
-- U. AN UNREADABLE TYPE PROBE
-- ══════════════════════════════════════════════════════════════════════════
group("U", function()
    world(100)
    local geometry = W.sys.groundConditionCells:getConditionGeometry()
    local types = { FT.GRASS_WINDROW, FT.DRYGRASS_WINDROW, FT.STRAW }
    HEIGHT.pixels = {}
    HEIGHT.fill(FT.GRASS_WINDROW, 0, 0, 6, 2, 30)
    HEIGHT.set(FT.STRAW, 2, 1, 10)
    local present = O.typesPresent(geometry, types, FT.GRASS_WINDROW, 0, 0, 6, 0, 2)
    T.ok("U1 the type probe names the types that are there (grass as known, straw found, dry grass absent)",
        present ~= nil and present[FT.GRASS_WINDROW] == true and present[FT.STRAW] == true and present[FT.DRYGRASS_WINDROW] == nil)
    -- a read that raises: no answer (nil), never "absent"
    local armedRead = DensityMapHeightUtil.getFillLevelAtArea
    DensityMapHeightUtil.getFillLevelAtArea = function(ft, ...)
        if ft == FT.DRYGRASS_WINDROW then error("density read failed") end
        return armedRead(ft, ...)
    end
    local failed = O.typesPresent(geometry, types, FT.GRASS_WINDROW, 0, 0, 6, 0, 2)
    DensityMapHeightUtil.getFillLevelAtArea = armedRead
    T.ok("U2 a type probe whose read raises gives no answer, so every type is read on every cell", failed == nil)
    -- a read that is not a number, or negative
    DensityMapHeightUtil.getFillLevelAtArea = function(ft, ...) if ft == FT.STRAW then return -1 end return armedRead(ft, ...) end
    local negative = O.typesPresent(geometry, types, FT.GRASS_WINDROW, 0, 0, 6, 0, 2)
    DensityMapHeightUtil.getFillLevelAtArea = armedRead
    T.ok("U3 a negative answer gives no answer either", negative == nil)
    T.ok("U4 a non-finite line gives no answer", O.typesPresent(geometry, types, FT.GRASS_WINDROW, 0, 0, 0 / 0, 0, 2) == nil)
    -- and a whole pass with the probe failing for its first read still records what the full read records
    local tedder = install(tedderInWorld())
    HEIGHT.pixels = {}
    HEIGHT.fill(FT.GRASS_WINDROW, 0, 0, 8, 2, 50)
    setCell(8, 8, 3, 60)
    setCell(9, 8, 5, 100)
    local failedOnce = false
    local origTP = O.typesPresent
    O.typesPresent = function(...) if not failedOnce then failedOnce = true; return nil end return origTP(...) end
    local R = watchRecords()
    ENGINE.tick(tedder, 16)
    R.restore()
    O.typesPresent = origTP
    T.ok("U5 [reached] the pass picked up the grass", HEIGHT.total(FT.GRASS_WINDROW) == 0 and failedOnce)
    T.eq("U6 the record equals the full read (before)", R.badBefore, 0)
    T.eq("U7 and after", R.badAfter, 0)
    T.eq("U8 and the condition still moves", condition(8, 9) .. " " .. condition(9, 9), "5/100 5/100")
end)
