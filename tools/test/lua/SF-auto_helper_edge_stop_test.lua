-- SF-auto_helper_edge_stop_test.lua
--
-- Spec SoilFertilizer-auto-helper-edge-stop (user decisions D1 to D5, 2026-12-07): AUTO
-- stopped an AI helper sprayer at its first pass, because one off-field cell at the field
-- edge refused the cycle and two refused cycles stopped the job.
--
-- K: the witness (B). Off-field ground that no farm can own (farmland 0, the not-buyable id)
--    or that is on the field's own farmland is an edge cell. Edge cells refuse only above
--    10% of the core cells (the cells the polygons meet, no ring). Any other off-field
--    ground refuses. fieldCells is the field-ground core cell count, nil on an unfinished walk.
-- R: the guard (C), one finished cycle at a time through TargetApplication:updateGuard, as
--    finishWithoutCredit calls it: counted, neutral and reset cycles, and the 10 m stop.
-- The entry-point rows (the helper through Sprayer.onStartWorkAreaProcessing) are E6 and E13
-- in SF-73-target_entry_point_test.lua.
--
-- The engine fixture is the width witness bench's (SF-73-width_witness_spec_test.lua): an
-- 8 x 8 m field of 1 m cells, farmland 7, farm 1; off-field cells read farmland `OFF`.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua

local F = TargetFootprint
local C = TargetNutrientCore
local TA = TargetApplication

local CELLS, OFF, NOT_BUYABLE = {}, 0, 255
local function key(i, j) return i .. ":" .. j end
local function cell(x, z) return CELLS[key(math.floor(x + 32), math.floor(z + 32))] end
local function env()
  return {
    terrainSize = function() return 64 end,
    fruitGrain = function() return 1 end,
    fruitAt = function(x, z) local c = cell(x, z); if c == nil then return nil end; return c.fruit, 3 end,
    fruitDesc = function(i) return ({ [1] = { name = "WHEAT" } })[i] end,
    onField = function(x, z) return cell(x, z) ~= nil end,
    farmlandAt = function(x, z) local c = cell(x, z); if c then return c.farmland end; return OFF end,
    canAccess = function(farmId, x, z) local c = cell(x, z); return c ~= nil and c.owner == farmId end,
    engineFieldFor = function(id) return id ~= 0 and {} or nil end,
    notBuyableFarmland = function() return NOT_BUYABLE end,
  }
end
local function fill()
  CELLS = {}
  for i = 32, 39 do for j = 32, 39 do CELLS[key(i, j)] = { fruit = 1, farmland = 7, owner = 1 } end end
end
local function opts()
  return {
    farmId = 1, env = env(), cache = {}, accessCache = {}, cropKeyCache = {},
    soilRecordFor = function(id) return id == 7 end,
    cropKeyFor = function(desc) return C.resolveCropKey(desc.name, SoilConstants.CROP_NUTRIENT_TARGETS,
      SoilConstants.PERENNIAL_FORAGE_NAMES, SoilConstants.SF73_CROP_ALIASES) end,
  }
end
local function box(x0, z0, x1, z1) return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } } end
local function run(polys) return F.witness(polys, opts()) end
local function reasons(v) return table.concat(v.reasons, ",") end
-- world cell (i, j) spans [i - 32, i - 31); the field spans [0, 8)

-- ── K: the witness ──────────────────────────────────────────────────────────
-- A 5 x 4 core (20 cells) at x 0..5, z 2..6, its ring on the field except the x = -1 column.
local B20 = box(0.1, 2.1, 4.9, 5.9)
T.eq("K0 the bench: the core is 20 cells", F.forEachCell({ B20 }, 1, 0, 64, function() end), 20)
fill()
OFF = 0
local v = run({ B20 })
T.ok("K1 the ring over off-field ground with no farmland is ring-only: it counts nowhere, accepted", v.accepted)
T.eq("K2 fieldCells is the 20 field-ground core cells (ring cells excluded)", v.fieldCells, 20)
CELLS[key(32, 34)], CELLS[key(32, 35)] = nil, nil
v = run({ B20 })
T.ok("K3 2 off-field core cells of 20 (10%, the limit) are accepted", v.accepted)
T.eq("K4 and fieldCells counts the 18 field-ground core cells", v.fieldCells, 18)
CELLS[key(32, 36)] = nil
v = run({ B20 })
T.eq("K5 3 of 20 (15%) are refused: UNKNOWN_GROUND", reasons(v), "UNKNOWN_GROUND")
T.eq("K6 UNDETERMINED, never a paid guess", v.state, "UNDETERMINED")
fill()
CELLS[key(32, 34)], CELLS[key(32, 35)] = nil, nil
OFF = NOT_BUYABLE
T.ok("K7 the same 10% over not-buyable land (a road) is accepted", run({ B20 }).accepted)
OFF = 7
T.ok("K8 the same 10% over off-field ground of the field's own farmland (a verge) is accepted", run({ B20 }).accepted)
OFF = 5
T.eq("K9 the same 10% over off-field ground of another farmland is refused", reasons(run({ B20 })), "UNKNOWN_GROUND")
fill()
OFF = 5
T.eq("K10 another farmland's off-field ground in the ring only is refused too", reasons(run({ B20 })), "UNKNOWN_GROUND")
do
  fill()
  local o = opts()
  o.env.notBuyableFarmland = nil   -- an env without the reader: farmland 0 only
  OFF = NOT_BUYABLE
  T.eq("K11 with no not-buyable id known, id 255 is another farmland: refused", reasons(F.witness({ B20 }, o)), "UNKNOWN_GROUND")
end
do
  fill()
  OFF = 0
  local o = opts()
  o.env.farmlandAt = function(x, z) local c = cell(x, z); return c and c.farmland or nil end
  T.eq("K12 off-field ground with no farmland reading (nil) stays unknown ground", reasons(F.witness({ B20 }, o)), "UNKNOWN_GROUND")
  o = opts()
  o.env.onField = function(x, z) if cell(x, z) ~= nil then return true end return nil end
  T.eq("K13 ground with no field reading (nil) stays unknown ground", reasons(F.witness({ B20 }, o)), "UNKNOWN_GROUND")
end
fill()
OFF = 0
-- a core wholly off field (x -4..-1), with field ground only in its ring (x = 0)
v = run({ box(-3.9, 2.1, -0.1, 5.9) })
T.eq("K14 a boom wholly off field refuses (field ground only in the ring)", reasons(v), "UNKNOWN_GROUND")
T.eq("K15 with fieldCells 0: no field ground under the polygons", v.fieldCells, 0)
v = run({ box(-20.9, 2.1, -16.1, 5.9) })
T.eq("K16 a boom far from any field refuses, fieldCells 0", reasons(v) .. "/" .. tostring(v.fieldCells), "UNKNOWN_GROUND/0")
v = run({ box(-40, 2.1, -34, 5.9) })
T.eq("K17 a walk that did not finish (off the map) has no fieldCells", reasons(v) .. "/" .. tostring(v.fieldCells), "OUTSIDE_MAP/nil")
fill()
CELLS[key(33, 34)] = { fruit = 1, farmland = 0, owner = 0 }
T.eq("K18 field ground with farmland 0 stays unknown ground (not an edge cell)", reasons(run({ B20 })), "UNKNOWN_GROUND")

-- ── R: the guard ────────────────────────────────────────────────────────────
function getWorldTranslation(node) return node.x, 0, node.z end
local D = TA.HELPER_STOP_DISTANCE
local sprayer = { rootNode = { x = 0, z = 0 } }
local function st() return { guard = TA.newGuard() } end
local COUNTED = { refused = true, reasons = { "MIXED_CROP" }, geometry = { areaKey = "WA1" } }
local NO_FIELD = { refused = true, reasons = { "UNKNOWN_GROUND" }, fieldCells = 0, geometry = { areaKey = "WA1" } }
local UNFINISHED = { refused = true, reasons = { "UNKNOWN_GROUND" }, geometry = { areaKey = "WA1" } }
local PRIMING = { refused = true, reasons = { "FOOTPRINT_PRIMING" }, geometry = { areaKey = "WA1" } }
local UNKNOWN_PRODUCT = { refused = true, reasons = { "UNKNOWN_PRODUCT" } }
local HOLD = { hold = true, quote = 0, geometry = { areaKey = "WA1" } }
local ZERO_DOSE = { dose = false, quote = 0, geometry = { areaKey = "WA1" } }
local INACTIVE = { refused = true, reasons = {}, nativeInactive = true }
--- Feed `plans` in turn, moving the sprayer `step` m before each; returns the metres moved
--- until the stop (nil: no stop) and the stop count.
local function drive(s, plans, step, metres, progress)
  local moved, stops, at = 0, 0, nil
  local i = 0
  while moved < metres do
    i = i + 1
    sprayer.rootNode.z = sprayer.rootNode.z + step
    moved = moved + step
    local plan = plans[(i - 1) % #plans + 1]
    if TA:updateGuard(s, sprayer, plan, progress) then
      stops = stops + 1
      at = at or moved
    end
  end
  return at, stops
end

local s = st()
local at = drive(s, { COUNTED }, 0.1, 30)
T.ok("R1 counted refusals stop the helper after 10 m of travel, not before (" .. tostring(at) .. " m)",
     at ~= nil and at >= D + 0.1 - 1e-9 and at < D + 0.25)
local _, stops = drive(st(), { COUNTED }, 0.1, 25)
T.eq("R2 the stop clears the count: 25 m give two stops, not one per cycle after 10 m", stops, 2)
T.eq("R3 a finished witness walk with no field ground (fieldCells 0) is neutral: no stop in 30 m",
     drive(st(), { NO_FIELD }, 0.1, 30), nil)
T.ok("R4 an unfinished walk (fieldCells nil) is counted: a stop", drive(st(), { UNFINISHED }, 0.1, 30) ~= nil)
at = drive(st(), { COUNTED, PRIMING }, 0.1, 40)
T.ok("R5 refuse, prime, refuse: priming resets nothing and its travel counts (AUTO paused the whole way); the stop comes after 10 m (" ..
     tostring(at) .. " m moved)", at ~= nil and at >= D - 1e-9 and at < D + 0.3)
at = drive(st(), { COUNTED, HOLD }, 0.1, 40)
T.ok("R6 an accepted hold counts its travel too (" .. tostring(at) .. " m moved)", at ~= nil and at >= D - 1e-9 and at < D + 0.3)
T.eq("R6a priming alone never stops the helper", drive(st(), { PRIMING }, 0.1, 30), nil)
T.eq("R6d a hold alone never stops the helper", drive(st(), { HOLD }, 0.1, 30), nil)
do
  local g = st()
  drive(g, { PRIMING }, 0.1, 12)
  local first = drive(g, { COUNTED }, 0.1, 1)
  T.ok("R6e 12 m of priming, then one counted refusal: the stop comes on that refusal", first ~= nil)
end
T.ok("R6b a refusal with no reason (not native-inactive) resets nothing",
     drive(st(), { COUNTED, { refused = true, reasons = {}, geometry = { areaKey = "WA1" } } }, 0.1, 40) ~= nil)
T.eq("R6c and it counts nothing alone", drive(st(), { { refused = true, reasons = {}, geometry = { areaKey = "WA1" } } }, 0.1, 30), nil)
T.ok("R7 an unknown product refusal resets nothing (and, with no geometry, changes no work-area key)",
     drive(st(), { COUNTED, UNKNOWN_PRODUCT }, 0.1, 40) ~= nil)
T.eq("R8 an accepted zero dose resets", drive(st(), { COUNTED, COUNTED, COUNTED, ZERO_DOSE }, 0.1, 60), nil)
T.eq("R9 a native-inactive cycle (boom lifted, sprayer off) resets", drive(st(), { COUNTED, COUNTED, INACTIVE }, 0.1, 60), nil)
T.eq("R10 primary progress resets", drive(st(), { COUNTED }, 0.1, 60, true), nil)
do
  local g = st()
  drive(g, { COUNTED }, 0.1, 9)
  local other = { refused = true, reasons = { "MIXED_CROP" }, geometry = { areaKey = "WA2" } }
  local first = drive(g, { other }, 0.1, 5)
  T.eq("R11 a work-area key change starts the count again (no stop 5 m after 9 m)", first, nil)
end
do
  local g = st()
  drive(g, { COUNTED }, 0.1, 9)
  T.eq("R12 a jump longer than 10 m in one cycle resets, never stops", drive(g, { COUNTED }, 10.5, 10.5), nil)
  local after = drive(g, { COUNTED }, 0.1, 30)
  T.ok("R13 and the count runs from the jump (" .. tostring(after) .. " m)", after ~= nil and after >= D - 1e-9)
end
do
  -- a dose resets: the stored position clears too, so a refusal after a long dosing run
  -- adds nothing for the run
  local g = st()
  drive(g, { COUNTED }, 0.1, 5)
  TA.resetGuard(g.guard)                              -- commitInner on an accepted dose
  sprayer.rootNode.z = sprayer.rootNode.z + 9.5      -- 9.5 m of dosing, below the jump bound
  T.eq("R14 the first refusal after a dosing run adds 0 m (the position cleared on the dose)",
       TA:updateGuard(g, sprayer, COUNTED, false) == false and g.guard.travel, 0)
end
do
  local g = st()
  local noNode = { rootNode = nil }
  T.eq("R15 a sprayer with no root node is never stopped", TA:updateGuard(g, noNode, COUNTED, false), false)
  drive(g, { COUNTED }, 0.1, 3)                      -- about 2.9 m counted
  TA:updateGuard(g, noNode, COUNTED, false)          -- the position cannot be read this cycle
  sprayer.rootNode.z = sprayer.rootNode.z + 6
  TA:updateGuard(g, sprayer, COUNTED, false)
  T.ok("R16 after a cycle with no readable position, the next cycle measures from itself (no 6 m step; travel "
       .. string.format("%.2f", g.guard.travel) .. ")", g.guard.travel > 2.5 and g.guard.travel < 3.1)
end
-- R-141 on #1225 (2026-12-15): NOZZLE_PARTIAL (a partial nozzle shut-off, a refusal before the
-- witness, so no geometry) is paused and not counted, like no field ground under the boom.
local NOZZLE = { refused = true, reasons = { "NOZZLE_PARTIAL" } }
T.eq("R17 NOZZLE_PARTIAL alone never stops the helper (30 m)", drive(st(), { NOZZLE }, 0.1, 30), nil)
at = drive(st(), { COUNTED, NOZZLE }, 0.1, 60)
T.ok("R18 its travel does not count: counted and NOZZLE_PARTIAL in turn stop only after 10 m of the counted cycles' own travel ("
     .. tostring(at) .. " m moved)", at ~= nil and at >= 2 * D - 0.2 - 1e-9 and at < 2 * D + 0.3)
do
  local g = st()
  drive(g, { COUNTED }, 0.1, 9)
  drive(g, { NOZZLE }, 0.1, 5)
  local first = drive(g, { COUNTED }, 0.1, 2)
  T.ok("R19 and it resets nothing: 9 m counted, 5 m NOZZLE_PARTIAL, then the counted refusals stop within 2 m",
       first ~= nil and first <= 1.2)
end
T.eq("R20 a boundary refusal (FARM_ACCESS) still counts and stops after 10 m",
     drive(st(), { { refused = true, reasons = { "FARM_ACCESS" }, geometry = { areaKey = "WA1" } } }, 0.1, 30) ~= nil, true)

T.summary()
