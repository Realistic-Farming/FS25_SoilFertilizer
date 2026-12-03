-- SF-1192-legume_growth_test.lua
--
-- #1192: the growth hold and the growth credit cast no N vote where soybean or pea
-- grows, at every growth state, state 1 (sown, not yet up) included. Compaction still
-- votes. Before the change (bafc47b0) the N band was crop-blind: below 20 the square
-- was BLOCKED and GrowthBlock held it, so a soybean sown on poor ground never came up
-- (and so never became "standing"); above 60 it was EXCELLENT and GrowthCredit could
-- speed it.
--
-- ENTRY POINTS: ViabilityMask:runPass (the real carrier-square walk, _enumerateSome),
-- ViabilityMask:getCellGrowthInfo (the published getter: GrowthCredit, GrowthBlock's
-- restore and the map tooltip read it), GrowthBlock:_captureFarmland (the hold's
-- capture at the first START: a captured square is the one the FINISHED restore
-- puts back, so captured = held) and GrowthCredit.isExcellent on the getter's bands.
--
-- MODELLED: the value maps (readValueAtWorld / writeValueAtWorld over a table), the
-- growth-input token, the farmland polygons, and the fruit plane
-- (SF-1192-legume_world.lua). No engine growth step runs here: the in-game check
-- (spec AC 10) is owed.
--!load: tools/test/lua/SF-1192-legume_world.lua, src/utils/Logger.lua, src/config/Constants.lua, src/NExempt.lua, src/maps/SoilValueMaps.lua, src/ViabilityMask.lua, src/integrations/OptionScalingResolver.lua, src/GrowthBlock.lua, src/GrowthCredit.lua

SoilLogger.info = function() end
SoilLogger.warning = function() end
SoilLogger.debug = function() end

local group = SF1192.group
local V = ViabilityMask
local GRAIN = 10
local FL = 7
-- One farmland, 4 x 2 carrier squares: centres x 5, 15, 25, 35 and z 5, 15.
local POLY = { { x = 0, z = 0 }, { x = 40, z = 0 }, { x = 40, z = 20 }, { x = 0, z = 20 } }

local function newWorld(n, c)
  local layers = {}
  local function key(x, z) return string.format("%.3f:%.3f", x, z) end
  local vm = { available = true, terrainSize = 2048, resolution = 2048 }
  function vm:getGrainMetres() return GRAIN end
  function vm:getGrowthInputToken(_id) return { globalRevision = 1, farmlandRevision = 1, unscopedRevision = 1 } end
  function vm:establishGrowthInputRevisions() end
  function vm:readValueAtWorld(k, x, z)
    if k == "nitrogen" then return n end
    if k == "compaction" then return c end
    local l = layers[k]
    return l and l[key(x, z)] or nil
  end
  function vm:writeValueAtWorld(k, x, z, v)
    layers[k] = layers[k] or {}
    layers[k][key(x, z)] = v
  end
  local ss = { fieldData = { [FL] = true }, valueMaps = vm }
  ss._getFarmlandPolygons = function(_s, id) if id == FL then return { POLY } end return nil end
  g_farmlandManager = { getFarmlandById = function(_s, id) if id == FL then return { id = id } end return nil end }
  local manager = { soilSystem = ss }
  local mask = V.new(manager)
  mask:initialize()
  manager.viability = mask
  manager.getGrowthEligibleRegionPlan = function(_s, id) return mask:getGrowthEligibleRegionPlan(id) end
  return mask, vm, manager
end

-- Left half soybean (or the given fruit), right half wheat, both at `state`.
local function sow(leftFruit, state)
  SF1192.setGround({
    { x0 = 0,  x1 = 20, z0 = 0, z1 = 20, fruit = leftFruit,    state = state },
    { x0 = 20, x1 = 40, z0 = 0, z1 = 20, fruit = SF1192.WHEAT, state = state },
  })
end

local function planBlocked(mask)
  local plan = mask:getGrowthEligibleRegionPlan(FL)
  local out = {}
  for i = 1, V.regionCount(plan) do
    local _, gx, gz, blocked = V.regionAt(plan, i)
    out[gx .. ":" .. gz] = blocked
  end
  return out
end

local function captured(gb, vm)
  local out = {}
  for gx = 0, 3 do for gz = 0, 1 do
    out[gx .. ":" .. gz] = gb:_readPair(vm, gx * GRAIN + GRAIN * 0.5, gz * GRAIN + GRAIN * 0.5) ~= nil
  end end
  return out
end

-- =====================================================================
-- G1. The plan (the hold's input): soybean at state 1 on N 10 is not blocked
-- =====================================================================
group("G1", function()
  for _, case in ipairs({ { "soybean", SF1192.SOYBEAN }, { "pea", SF1192.PEA }, { "peas", SF1192.PEAS } }) do
    local mask = newWorld(10, 50)
    sow(case[2], 1)
    T.ok("G1 " .. case[1] .. " [reached] the pass committed a plan", mask:runPass() >= 1)
    local b = planBlocked(mask)
    T.eq("G1 " .. case[1] .. " state 1 on N 10: square 0:0 not blocked", b["0:0"], false)
    T.eq("G1 " .. case[1] .. " state 1 on N 10: square 1:1 not blocked", b["1:1"], false)
    T.eq("G1 " .. case[1] .. " wheat beside it on N 10: square 2:0 blocked", b["2:0"], true)
    T.eq("G1 " .. case[1] .. " wheat beside it on N 10: square 3:1 blocked", b["3:1"], true)
    local s = mask:getFieldGrowthSummary(FL)
    T.near("G1 " .. case[1] .. " field summary: half the area blocked (PDA growth rows)", s and s.blockedFrac, 0.5, 1e-9)
  end
  -- Green bean keeps the N vote (not in N_EXEMPT_CROPS).
  local mask = newWorld(10, 50)
  sow(SF1192.GREENBEAN, 1)
  mask:runPass()
  T.eq("G1 green bean on N 10 stays blocked", planBlocked(mask)["0:0"], true)
  -- Compaction still blocks soybean.
  local m2 = newWorld(10, 90)
  sow(SF1192.SOYBEAN, 1)
  m2:runPass()
  T.eq("G1 soybean on compaction 90 is still blocked (compaction votes)", planBlocked(m2)["0:0"], true)
  -- Bare ground keeps the N vote, whether the engine answers nil or UNKNOWN.
  for _, bareNil in ipairs({ false, true }) do
    SF1192.bareReturnsNil = bareNil
    local m3 = newWorld(10, 50)
    SF1192.setGround({})
    m3:runPass()
    T.eq("G1 bare ground on N 10 stays blocked (bare answers " .. (bareNil and "nil" or "UNKNOWN") .. ")",
         planBlocked(m3)["0:0"], true)
  end
  SF1192.bareReturnsNil = false
end)

-- =====================================================================
-- G2. The published getter: no N vote, no "blocked by N" on an exempt square
-- =====================================================================
group("G2", function()
  for _, st in ipairs({ 1, 4, 7 }) do
    local mask = newWorld(10, 50)
    sow(SF1192.SOYBEAN, st)
    local soy = mask:getCellGrowthInfo(FL, 5, 5)
    local wheat = mask:getCellGrowthInfo(FL, 25, 5)
    T.ok("G2 state " .. st .. " [reached] the getter read both squares", soy ~= nil and wheat ~= nil)
    T.eq("G2 state " .. st .. " soybean on N 10: not blocked", soy and soy.blocked, false)
    T.eq("G2 state " .. st .. " soybean: blockedBy.n false (tooltip shows no N block)", soy and soy.blockedBy.n, false)
    T.eq("G2 state " .. st .. " soybean: the N band casts no vote", soy and soy.bands.n, nil)
    T.eq("G2 state " .. st .. " soybean: compaction still votes", soy and soy.bands.compaction, V.BAND_NORMAL)
    T.eq("G2 state " .. st .. " soybean: the raw N reading is still published", soy and soy.n, 10)
    T.eq("G2 state " .. st .. " wheat on N 10: blocked by N", wheat and wheat.blocked and wheat.blockedBy.n, true)
  end
end)

-- =====================================================================
-- G3. Credit: high N speeds wheat, not soybean
-- =====================================================================
group("G3", function()
  local mask = newWorld(80, 50)
  sow(SF1192.SOYBEAN, 3)
  local soy = mask:getCellGrowthInfo(FL, 5, 5)
  local wheat = mask:getCellGrowthInfo(FL, 25, 5)
  T.eq("G3 wheat on N 80 is excellent (casual)", GrowthCredit.isExcellent(wheat.bands, true), true)
  T.eq("G3 soybean on N 80 is not excellent (casual)", GrowthCredit.isExcellent(soy.bands, true), false)
  T.eq("G3 soybean on N 80 is not excellent (strict)", GrowthCredit.isExcellent(soy.bands, false), false)
  mask:runPass()
  local s = mask:getFieldGrowthSummary(FL)
  T.near("G3 field summary: only the wheat half is excellent", s and s.excellentFrac, 0.5, 1e-9)
end)

-- =====================================================================
-- G4. The hold: GrowthBlock captures wheat on N 10, never soybean or pea
-- =====================================================================
local function gbFor(manager)
  local gb = GrowthBlock.new(manager)
  gb:initialize()
  return gb
end

group("G4", function()
  local mask, vm, manager = newWorld(10, 50)
  sow(SF1192.SOYBEAN, 1)
  mask:runPass()
  local gb = gbFor(manager)
  local r = gb:_captureFarmland(FL, vm, 1)
  T.ok("G4 [reached] the capture committed (wheat is held)", r ~= nil)
  local c = captured(gb, vm)
  T.eq("G4 soybean square 0:0 is not captured, so it grows", c["0:0"], false)
  T.eq("G4 soybean square 1:1 is not captured", c["1:1"], false)
  T.eq("G4 wheat square 2:0 is captured (held)", c["2:0"], true)
  T.eq("G4 wheat square 3:1 is captured (held)", c["3:1"], true)
end)

-- The plan was built on bare ground; soybean was sown before the growth step.
group("G5", function()
  local mask, vm, manager = newWorld(10, 50)
  SF1192.setGround({})
  mask:runPass()
  T.eq("G5 [reached] the bare plan blocks the left half on N 10", planBlocked(mask)["0:0"], true)
  sow(SF1192.SOYBEAN, 1)                           -- sown after the day's plan
  local gb = gbFor(manager)
  gb:_captureFarmland(FL, vm, 1)
  local c = captured(gb, vm)
  T.eq("G5 soybean sown after the plan is not held", c["0:0"], false)
  T.eq("G5 wheat sown after the plan is held", c["2:0"], true)
  -- Compaction blocks a soybean square in the plan and at capture: still held.
  local mask2, vm2, manager2 = newWorld(10, 90)
  SF1192.setGround({})
  mask2:runPass()
  sow(SF1192.SOYBEAN, 1)
  local gb2 = gbFor(manager2)
  gb2:_captureFarmland(FL, vm2, 1)
  T.eq("G5 soybean on compaction 90 is still held", captured(gb2, vm2)["0:0"], true)
end)

-- =====================================================================
-- G6. An unproved fresh read (nil) does not hold a sown soybean
-- =====================================================================
group("G6", function()
  local mask, vm, manager = newWorld(10, 50)
  SF1192.setGround({})
  mask:runPass()
  sow(SF1192.SOYBEAN, 1)
  local savedFM = g_farmlandManager
  g_farmlandManager = nil                          -- the getter cannot prove the point: nil
  T.eq("G6 [reached] the fresh read is unproved", mask:getCellGrowthInfo(FL, 5, 5), nil)
  local gb = gbFor(manager)
  gb:_captureFarmland(FL, vm, 1)
  local c = captured(gb, vm)
  g_farmlandManager = savedFM
  T.eq("G6 soybean with an unproved fresh read is not held", c["0:0"], false)
  T.eq("G6 wheat on the same plan is still held (no fresh read for it)", c["2:0"], true)
end)

-- =====================================================================
-- G7. A NORMAL N vote is left as it is (no fruit read); hold and credit unchanged
-- =====================================================================
group("G7", function()
  local mask = newWorld(40, 20)                    -- N normal, compaction excellent
  sow(SF1192.SOYBEAN, 3)
  local soy = mask:getCellGrowthInfo(FL, 5, 5)
  local wheat = mask:getCellGrowthInfo(FL, 25, 5)
  T.eq("G7 soybean on N 40: the N vote stays NORMAL", soy and soy.bands.n, V.BAND_NORMAL)
  T.eq("G7 soybean and wheat on N 40 get the same casual credit",
       GrowthCredit.isExcellent(soy.bands, true), GrowthCredit.isExcellent(wheat.bands, true))
  T.eq("G7 soybean and wheat on N 40 get the same strict credit",
       GrowthCredit.isExcellent(soy.bands, false), GrowthCredit.isExcellent(wheat.bands, false))
end)
