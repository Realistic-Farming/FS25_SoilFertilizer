-- SF-perf-viability_timed_pass_test.lua
--
-- PERF: ViabilityMask's daily pass cost 2.5 ms a frame (up to 24.6 ms) for about 400
-- frames each game day on a 2048 m map, and about 175 MB of transient memory, because the
-- driver walked a fixed 1024 squares per frame, committed a whole farmland in one frame and
-- kept a table and a string per square. The live driver is now
-- ViabilityMask:stepPassTimed(ms): small units until the wall-clock budget is spent, the
-- regions held as columns, integer square keys, a bounding-box prefilter before the polygon
-- test, and a commit assembled in units.
--
-- THE CLAIM THE BAR PROVES: the committed result is IDENTICAL. Rows G compare the plan
-- columns, both hashes, the ownership digest and the summary fractions of the timed pass
-- against an independent GOLDEN MODEL in this file: the old algorithm (a region table and a
-- "gx:gz" string per square, no box prefilter, string-keyed owners, assembleGroundPlan,
-- areaWeightedSummary) written out from the base source. Rows W prove the work per call is
-- bounded by the clock budget (a fake clock) and that the commit is cut into units. Row C1
-- covers a write that lands mid-pass, P the prefilter's degenerate polygon, K the digest.
--
-- ENTRY POINTS: ViabilityMask:startPass / :stepPassTimed / :stepPass / :runPass, the calls
-- SoilFertilityManager:update and the Time Guard onSettle make. MODELLED: the value maps
-- (readValueAtWorld) and the farmland geometry (_getFarmlandPolygons), as the #1128 bench does.
--!load: src/utils/Logger.lua, src/maps/SoilValueMaps.lua, src/ViabilityMask.lua

local V = ViabilityMask

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- ---- fixtures ---------------------------------------------------------------------------
local function lcg(seed)
  local s = seed
  return function() s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648 end
end

local function newVM(grain, fieldFn, revisions)
  local vm = { available = true, reads = 0 }
  function vm:getGrainMetres() return grain end
  function vm:getGrowthInputToken(id)
    local r = revisions[id]; if r == nil then return nil end
    return { globalRevision = 1, farmlandRevision = r, unscopedRevision = 1 }
  end
  function vm:establishGrowthInputRevisions(ids) for _, id in ipairs(ids) do revisions[id] = revisions[id] or 1 end end
  function vm:readValueAtWorld(key, x, z)
    self.reads = self.reads + 1
    return fieldFn(key, x, z)
  end
  return vm
end

local function newMask(vm, polysByFarmland, revisions)
  local ss = { fieldData = {}, valueMaps = vm }
  for id in pairs(polysByFarmland) do ss.fieldData[id] = true; revisions[id] = 1 end
  ss._getFarmlandPolygons = function(_self, id) return polysByFarmland[id] end
  return V.new({ soilSystem = ss }), ss
end

local function rect(x0, z0, x1, z1)
  return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } }
end

-- A value field with all three bands and some nil reads (an unreadable cell).
local function mixedField(seed)
  return function(key, x, z)
    local h = math.floor(x * 7.3 + z * 3.1 + seed) % 11
    if key == 'nitrogen' then
      if h == 0 then return nil end
      return (h * 9) % 80
    end
    if h == 1 then return nil end
    return (h * 13) % 100
  end
end

-- Random fixture: several farmlands, touching and overlapping, some with two fields and a gap,
-- negative coordinates, an L shape.
local function buildFixture(seed, grain, fieldFn)
  local rnd = lcg(seed)
  local polys = {}
  local nf = 4 + math.floor(rnd() * 3)
  for i = 1, nf do
    local id = 3 + i * 2
    local x0 = -40 + math.floor(rnd() * 60)
    local z0 = -30 + math.floor(rnd() * 50)
    local w, h = 14 + math.floor(rnd() * 30), 10 + math.floor(rnd() * 24)
    local fields = { rect(x0, z0, x0 + w, z0 + h) }
    if i % 2 == 0 then fields[#fields + 1] = rect(x0 + w + 6, z0 + 2, x0 + w + 6 + 9, z0 + h - 2) end
    if i % 3 == 0 then
      fields[1] = { { x = x0, z = z0 }, { x = x0 + w, z = z0 }, { x = x0 + w, z = z0 + h / 2 },
                    { x = x0 + w / 2, z = z0 + h / 2 }, { x = x0 + w / 2, z = z0 + h }, { x = x0, z = z0 + h } }
    end
    polys[id] = fields
  end
  local revisions = {}
  local vm = newVM(grain, fieldFn or mixedField(seed), revisions)
  local mask, ss = newMask(vm, polys, revisions)
  return mask, vm, polys, revisions, ss
end

-- ---- the GOLDEN MODEL: the base algorithm, written out -----------------------------------
local function golden(polysByFarmland, grain, vm, generation)
  local ids = {}
  for id in pairs(polysByFarmland) do ids[#ids + 1] = id end
  table.sort(ids)
  local perFarmland, owners = {}, {}
  for _, id in ipairs(ids) do
    local polygons = polysByFarmland[id]
    local minX, maxX, minZ, maxZ
    for _, verts in ipairs(polygons) do
      for _, v in ipairs(verts) do
        if minX == nil or v.x < minX then minX = v.x end
        if maxX == nil or v.x > maxX then maxX = v.x end
        if minZ == nil or v.z < minZ then minZ = v.z end
        if maxZ == nil or v.z > maxZ then maxZ = v.z end
      end
    end
    local fps = {}
    for i, verts in ipairs(polygons) do fps[i] = V.polygonFingerprint(verts) end
    local gx0, gz0 = math.floor(minX / grain), math.floor(minZ / grain)
    local gx1, gz1 = math.floor(maxX / grain), math.floor(maxZ / grain)
    local regions = {}
    for gx = gx0, gx1 do
      for gz = gz0, gz1 do
        local cx, cz = gx * grain + grain * 0.5, gz * grain + grain * 0.5
        local best
        for i, verts in ipairs(polygons) do
          if V._pointInPolygon(cx, cz, verts) and (best == nil or fps[i] < best) then best = fps[i] end
        end
        if best ~= nil then
          local band = V.combine({
            n = V.bandNitrogen(vm:readValueAtWorld('nitrogen', cx, cz)),
            compaction = V.bandCompaction(vm:readValueAtWorld('compaction', cx, cz)),
            moisture = nil,
          })
          local key = gx .. ':' .. gz
          regions[#regions + 1] = { key = key, sourcePolygonFingerprint = best,
            blocked = (band == V.BAND_BLOCKED), band = band, area = grain * grain }
          local prior = owners[key]
          if prior == nil or id < prior then owners[key] = id end
        end
      end
    end
    if #regions > 0 then perFarmland[id] = regions end
  end
  local digest = V.carrierOwnershipHash(owners)
  local plans, sums = {}, {}
  for _, id in ipairs(ids) do
    local regions = perFarmland[id]
    if regions ~= nil then
      local w = V.areaWeightedSummary(regions)
      local resultHash = string.format('%d|%.6f|%.6f|%.6f|%.6f', generation,
        w.blockedFrac, w.excellentFrac, w.normalFrac, w.unknownFrac)
      plans[id] = V.assembleGroundPlan(regions, resultHash, id, owners, digest)
      sums[id] = w
    end
  end
  return plans, sums
end

local function samePlan(a, b)
  if a.regionCount ~= b.regionCount then return false, "regionCount " .. tostring(a.regionCount) .. " vs " .. tostring(b.regionCount) end
  if a.planContentHash ~= b.planContentHash then return false, "planContentHash" end
  if a.carrierOwnershipHash ~= b.carrierOwnershipHash then return false, "carrierOwnershipHash" end
  if a.resultHash ~= b.resultHash then return false, "resultHash" end
  if a.regionArea ~= b.regionArea then return false, "regionArea" end
  for i = 1, a.regionCount do
    if a.regionGX[i] ~= b.regionGX[i] or a.regionGZ[i] ~= b.regionGZ[i] or a.regionBlocked[i] ~= b.regionBlocked[i]
        or a.regionOwner[i] ~= b.regionOwner[i] or a.polygonFingerprints[a.regionPoly[i]] ~= b.polygonFingerprints[b.regionPoly[i]] then
      return false, "region " .. i
    end
  end
  if #a.polygonFingerprints ~= #b.polygonFingerprints then return false, "polygonFingerprints count" end
  return true
end

local function sameSummary(s, w)
  return s.blockedFrac == w.blockedFrac and s.excellentFrac == w.excellentFrac and s.normalFrac == w.normalFrac
    and s.unknownFrac == w.unknownFrac and s.eligibleArea == w.eligibleArea
end

-- A fake clock: every reading moves it by `tick` seconds.
local function fakeClock(tick)
  local t = 0
  return function() t = t + tick; return t end
end

local function count(t) local c = 0; for _ in pairs(t) do c = c + 1 end; return c end

local function runTimed(mask, ms, tick)
  local old = V._now
  V._now = fakeClock(tick)
  assert(mask:startPass())
  local calls = 0
  while mask:stepPassTimed(ms) do
    calls = calls + 1
    if calls > 200000 then error("timed pass did not finish") end
  end
  V._now = old
  return calls + 1
end

-- ============================================================
-- G: the committed result equals the golden model
-- ============================================================
for _, case in ipairs({ { 11, 2 }, { 12, 2 }, { 13, 1.5 }, { 14, 0.7 }, { 15, 3 } }) do
  local seed, grain = case[1], case[2]
  group("G " .. seed, function()
    local mask, vm, polys = buildFixture(seed, grain)
    local calls = runTimed(mask, 1.0, 0.0002)
    local plans, sums = golden(polys, grain, vm, mask._planGeneration)
    local n = 0
    for id, gp in pairs(plans) do
      n = n + 1
      local p = mask._plans[id]
      T.ok("G" .. seed .. " farmland " .. id .. " has a plan", p ~= nil)
      if p ~= nil then
        local ok, why = samePlan(p, gp)
        T.ok("G" .. seed .. " farmland " .. id .. " plan equals the golden model" .. (why and (" (" .. why .. ")") or ""), ok)
        T.ok("G" .. seed .. " farmland " .. id .. " summary equals the golden model", sameSummary(mask._summaries[id], sums[id]))
      end
    end
    T.ok("G" .. seed .. " the pass was cut into several updates (" .. calls .. ")", calls > 5)
    T.eq("G" .. seed .. " no extra farmland has a plan", count(mask._plans), n)
  end)
end

-- a region with both layers unreadable: unknown area stays unknown (never normal)
group("G unknown", function()
  local field = function(key, x, z)
    if x > 5 then return nil end
    return mixedField(16)(key, x, z)
  end
  local mask, vm, polys = buildFixture(16, 2, field)
  runTimed(mask, 1.0, 0.0002)
  local plans, sums = golden(polys, 2, vm, mask._planGeneration)
  local sawUnknown = false
  for id, gp in pairs(plans) do
    local ok, why = samePlan(mask._plans[id], gp)
    T.ok("G unknown farmland " .. id .. " plan equals the golden model" .. (why and (" (" .. why .. ")") or ""), ok)
    T.ok("G unknown farmland " .. id .. " summary equals the golden model", sameSummary(mask._summaries[id], sums[id]))
    if mask._summaries[id].unknownFrac > 0 then sawUnknown = true end
  end
  T.ok("G unknown [reached] some area is unknown", sawUnknown)
end)

-- the whole-pass entry (runPass) reaches the same plans as the timed one
group("G runPass", function()
  local a, _, polys = buildFixture(21, 2)
  local b = buildFixture(21, 2)
  a:runPass()
  runTimed(b, 1.0, 0.0002)
  for id in pairs(polys) do
    local ok, why = samePlan(a._plans[id], b._plans[id])
    T.ok("G runPass farmland " .. id .. " equals the timed pass" .. (why and (" (" .. why .. ")") or ""), ok)
  end
end)

-- ============================================================
-- W: the work per call is bounded by the clock budget
-- ============================================================
group("W", function()
  local mask = buildFixture(31, 1)   -- grain 1: thousands of squares
  local squares, maxSquares = 0, 0
  local origSource = V._squareSource
  V._squareSource = function(self, ...) squares = squares + 1; return origSource(self, ...) end
  local origStepCommit = V._stepCommit
  local commitCalls = 0
  V._stepCommit = function(self, job, units) commitCalls = commitCalls + 1; return origStepCommit(self, job, units) end
  local old = V._now
  V._now = fakeClock(0.0005)      -- 0.5 ms a reading, budget 1 ms: at most 2 units a call
  T.ok("W [reached] pass starts", mask:startPass())
  local calls = 0
  while true do
    squares = 0
    local running = mask:stepPassTimed(1.0)
    calls = calls + 1
    if squares > maxSquares then maxSquares = squares end
    if not running then break end
    if calls > 100000 then error("no end") end
  end
  V._now, V._squareSource, V._stepCommit = old, origSource, origStepCommit
  T.ok("W1 a timed call walks at most 2 units of squares (" .. maxSquares .. ")", maxSquares <= 2 * V.PASS_UNIT_SQUARES)
  T.ok("W2 the commit of a farmland is cut into several calls (" .. commitCalls .. " calls)", commitCalls > 10)
  T.ok("W3 the pass needs many calls (" .. calls .. ")", calls > 20)
end)

-- the old driver's count budget is unchanged for direct callers
group("W4", function()
  local mask = buildFixture(32, 2)
  assert(mask:startPass())
  local n = 0
  while mask:stepPass(V.PASS_SQUARES_PER_UPDATE) do n = n + 1; if n > 1000 then error("no end") end end
  T.ok("W4 stepPass(count) still finishes the pass", mask._pass == nil and next(mask._plans) ~= nil)
end)

-- ============================================================
-- C: a write that lands during the pass cancels that farmland's commit, in the timed pass too
-- ============================================================
group("C1", function()
  local mask, _, polys, revisions = buildFixture(41, 2)
  local target
  for id in pairs(polys) do if target == nil or id > target then target = id end end   -- the last to commit
  local old = V._now
  V._now = fakeClock(0.0002)
  assert(mask:startPass())
  local bumped, n = false, 0
  while mask:stepPassTimed(1.0) do
    n = n + 1
    if not bumped and mask._pass and mask._pass.phase ~= 'ENUMERATE' then revisions[target] = revisions[target] + 1; bumped = true end
    if n > 100000 then error("no end") end
  end
  V._now = old
  T.ok("C1 [reached] the write landed during the pass", bumped)
  T.eq("C1 the written farmland has no plan from this pass", mask._plans[target], nil)
  T.eq("C1 and stays pending", mask._pendingFarmlands[target], true)
  T.eq("C1 the other farmlands committed", count(mask._plans), count(polys) - 1)
end)

-- a write that lands while the farmland's commit job is running (after _beginCommit, before the publish)
group("C2", function()
  local mask, _, polys, revisions = buildFixture(42, 2)
  local target
  for id in pairs(polys) do if target == nil or id > target then target = id end end
  local bumped = false
  local origStepCommit = V._stepCommit
  V._stepCommit = function(self, job, units)
    -- the first unit of the target's job has run; the write lands before the next
    if not bumped and job.farmlandId == target and job.stage ~= 'KEYS' then revisions[target] = revisions[target] + 1; bumped = true end
    return origStepCommit(self, job, units)
  end
  local old = V._now
  V._now = fakeClock(0.0002)
  assert(mask:startPass())
  local n = 0
  while mask:stepPassTimed(1.0) do n = n + 1; if n > 100000 then error("no end") end end
  V._now, V._stepCommit = old, origStepCommit
  T.ok("C2 [reached] the write landed while the commit job ran", bumped)
  T.eq("C2 the farmland is not published from stale data", mask._plans[target], nil)
  T.eq("C2 and stays pending", mask._pendingFarmlands[target], true)
end)

-- a stopped clock cannot make one call run the whole pass
group("W5", function()
  local mask = buildFixture(43, 1)
  local old = V._now
  V._now = function() return 0 end
  assert(mask:startPass())
  local squares = 0
  local origSource = V._squareSource
  V._squareSource = function(self, ...) squares = squares + 1; return origSource(self, ...) end
  mask:stepPassTimed(1.0)
  V._now, V._squareSource = old, origSource
  T.ok("W5 one call with a stopped clock still stops (" .. squares .. " squares)", mask._pass ~= nil and squares <= V.PASS_MAX_UNITS_PER_CALL * V.PASS_UNIT_SQUARES)
end)

-- ============================================================
-- P: the bounding-box prefilter changes no square
-- ============================================================
group("P1", function()
  -- a polygon with a repeated vertex: _pointInPolygon accepts EVERY point for it (a zero-length
  -- edge), so its farmland covers its whole bounding box; the prefilter must leave it alone.
  local dup = { { x = 0, z = 0 }, { x = 10, z = 0 }, { x = 10, z = 0 }, { x = 10, z = 10 }, { x = 0, z = 10 } }
  local polys = { [5] = { dup, rect(30, 0, 40, 10) } }
  local revisions = {}
  local vm = newVM(2, mixedField(5), revisions)
  local mask = newMask(vm, polys, revisions)
  runTimed(mask, 1.0, 0.0002)
  local plans = golden(polys, 2, vm, mask._planGeneration)
  local ok, why = samePlan(mask._plans[5], plans[5])
  T.ok("P1 a polygon with a repeated vertex keeps its base squares" .. (why and (" (" .. why .. ")") or ""), ok)
end)
group("P2", function()
  -- points exactly on the border of a field (boundary inclusive) stay inside with the prefilter
  local polys = { [5] = { rect(0, 0, 10, 10) } }
  local revisions = {}
  local vm = newVM(1, function() return 40 end, revisions)
  local mask = newMask(vm, polys, revisions)
  runTimed(mask, 1.0, 0.0002)
  local plans = golden(polys, 1, vm, mask._planGeneration)
  local ok, why = samePlan(mask._plans[5], plans[5])
  T.ok("P2 border squares equal the golden model" .. (why and (" (" .. why .. ")") or ""), ok)
  local st = mask:_beginEnumeration(5, polys[5], 1)
  local b = st.boxes[1]
  T.ok("P2 a clean rectangle gets a padded box", b ~= false and b[1] < 0 and b[2] > 10)
  local dupSt = mask:_beginEnumeration(6, { { { x = 0, z = 0 }, { x = 0, z = 0 }, { x = 5, z = 5 } } }, 1)
  T.eq("P2 a polygon with a zero-length edge gets no box", dupSt.boxes[1], false)
end)

group("P3", function()
  -- grain 2 over a field with odd integer corners: square centres fall exactly on the box edge
  local polys = { [5] = { rect(1, 1, 9, 9) }, [7] = { rect(-9, -9, -1, -1) } }
  local revisions = {}
  local vm = newVM(2, mixedField(7), revisions)
  local mask = newMask(vm, polys, revisions)
  runTimed(mask, 1.0, 0.0002)
  local plans = golden(polys, 2, vm, mask._planGeneration)
  for id in pairs(polys) do
    local ok, why = samePlan(mask._plans[id], plans[id])
    T.ok("P3 centres on the box edge are kept, farmland " .. id .. (why and (" (" .. why .. ")") or ""), ok)
    T.ok("P3 the field has squares", mask._plans[id] ~= nil and mask._plans[id].regionCount > 0)
  end
end)

-- ============================================================
-- K: the integer square key and the ownership digest
-- ============================================================
group("K1", function()
  local owners, strOwners = {}, {}
  for _, c in ipairs({ { -3, 4 }, { 0, 0 }, { 12, -7 }, { -100, -200 }, { 1023, 1023 } }) do
    owners[c[1] * 1048576 + c[2]] = 9
    strOwners[c[1] .. ':' .. c[2]] = 9
  end
  T.eq("K1 the digest over integer keys equals the digest over gx:gz text", V.carrierOwnershipHash(owners), V.carrierOwnershipHash(strOwners))
end)
