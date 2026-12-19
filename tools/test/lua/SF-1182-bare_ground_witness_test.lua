-- SF-1182-bare_ground_witness_test.lua
--
-- #1182: AUTO on a field with no crop said "No soil reading under the boom". The width
-- witness (TargetFootprint.witness) gave a bare cell UNKNOWN_GROUND, although the cell had
-- passed the field, farmland, soil record and engine field checks. A bare cell on a known
-- field is BARE_GROUND now. The engine fixture is the width witness bench's
-- (SF-73-width_witness_spec_test.lua): an 8 x 8 m field of 1 m cells, farmland 7, farm 1.
--
-- Groups:
--   G  the witness: bare (0 and nil), part bare, off field, stubble, denied access
--   H  the access question is the sprayer's own
--   I  what a refusal names: a part-sown width names no crop
--   N  what the pre-plant build may take (notBuildable)
--   O  the display order: what a surface names when bare ground meets another reason
--   P  the PDA: bare ground is never a crop pause
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua

local F = TargetFootprint
local C = TargetNutrientCore

local CELLS = {}
local function key(i, j) return i .. ":" .. j end
local function cell(x, z, size) return CELLS[key(math.floor(x + size / 2), math.floor(z + size / 2))] end
local function env(size)
  size = size or 64
  return {
    terrainSize = function() return size end,
    fruitGrain = function() return 1 end,
    fruitAt = function(x, z)
      local c = cell(x, z, size)
      if c == nil or c.fruit == "nil" then return nil end
      if c.fruit == "noreader" then return false end
      return c.fruit, c.growth or 3
    end,
    fruitDesc = function(i)
      return ({ [1] = { name = "WHEAT", getIsCut = function(_, s) return s == 9 end }, [2] = { name = "BARLEY" } })[i]
    end,
    onField = function(x, z) return cell(x, z, size) ~= nil end,
    farmlandAt = function(x, z) local c = cell(x, z, size) return c and c.farmland or 0 end,
    canAccess = function(farmId, x, z) local c = cell(x, z, size) return c ~= nil and c.owner == farmId end,
    engineFieldFor = function(farmlandId) return farmlandId ~= 0 and {} or nil end,
  }
end
local function fill(fruit)
  CELLS = {}
  for i = 32, 39 do for j = 32, 39 do CELLS[key(i, j)] = { fruit = fruit, farmland = 7, owner = 1 } end end
end
local function opts()
  return {
    farmId = 1, env = env(), cache = {}, accessCache = {}, cropKeyCache = {},
    soilRecordFor = function(id) return id == 7 or id == 9 end,
    cropKeyFor = function(desc) return C.resolveCropKey(desc.name, SoilConstants.CROP_NUTRIENT_TARGETS,
      SoilConstants.PERENNIAL_FORAGE_NAMES, SoilConstants.SF73_CROP_ALIASES) end,
  }
end
local function box(x0, z0, x1, z1) return { { x = x0, z = z0 }, { x = x1, z = z0 }, { x = x1, z = z1 }, { x = x0, z = z1 } } end
local B = box(1.1, 1.1, 4.9, 4.9)   -- an interior width, its guard ring on the field
local function run() return F.witness({ B }, opts()) end
local function reasons(v) return table.concat(v.reasons, ",") end

-- G. the witness
fill(0)
local v = run()
T.eq("G1 NAMED: a fully bare footprint is BARE_GROUND, not UNKNOWN_GROUND", reasons(v), "BARE_GROUND")
T.eq("G2 it is a refusal, INACTIVE (the ground was read), never a paid guess", tostring(v.accepted) .. "/" .. tostring(v.state), "false/INACTIVE")
T.eq("G3 the field it read is kept", v.farmlandId, 7)
T.eq("G4 no crop is named", v.cropKey, nil)
fill("nil")
T.eq("G5 a nil fruit on a known field is bare too (onField answered through the same util)", reasons(run()), "BARE_GROUND")
fill(1)
T.ok("G6 a wheat footprint is still accepted", run().accepted)
CELLS[key(34, 34)] = { fruit = 0, farmland = 7, owner = 1 }
T.eq("G7 one unsown cell inside wheat: BARE_GROUND alone, not MIXED_CROP", reasons(run()), "BARE_GROUND")
fill(1)
CELLS[key(34, 34)] = nil
-- [edge stop, spec SoilFertilizer-auto-helper-edge-stop] off-field ground with no farmland
-- is an edge share up to 10% of the core cells (1 of 16 here), and never BARE_GROUND
T.eq("G8 one off-field cell of 16 is an edge share: accepted, not BARE_GROUND", reasons(run()), "")
CELLS[key(35, 34)] = nil
T.eq("G8b two of 16 (over 10%): still UNKNOWN_GROUND, never BARE_GROUND", reasons(run()), "UNKNOWN_GROUND")
fill(0)
CELLS[key(34, 34)] = { fruit = 1, farmland = 7, owner = 1, growth = 9 }
T.eq("G9 bare ground and a stubble cell: both reasons", reasons(run()), "UNSUPPORTED_CROP,BARE_GROUND")
fill(0)
CELLS[key(34, 34)] = { fruit = 0, farmland = 9, owner = 2 }
local vd = run()
T.ok("G10 bare ground on another farm's land still carries FARM_ACCESS",
     reasons(vd):find("FARM_ACCESS", 1, true) ~= nil and reasons(vd):find("BARE_GROUND", 1, true) ~= nil)

fill("noreader")
T.eq("G11 no fruit reader (the engine wrapper answers false) is unread ground, not bare", reasons(run()), "UNKNOWN_GROUND")
local savedUtil = FSDensityMapUtil
FSDensityMapUtil = { getFieldDataAtWorldPosition = function() return true end }
T.eq("G12 the shipped wrapper answers false when the fruit reader is missing", F.ENGINE.fruitAt(0, 0), false)
FSDensityMapUtil = nil
T.eq("G13 and when the util is missing", F.ENGINE.fruitAt(0, 0), false)
FSDensityMapUtil = savedUtil

-- H. the access question is the sprayer's own (#1182: land that no farm owns)
do
  local savedFm = g_farmlandManager
  local owner = 0
  g_farmlandManager = {
    getCanAccessLandAtWorldPosition = function() return true end,
    getFarmlandIdAtWorldPosition = function() return 7 end,
    getFarmlandOwner = function() return owner end,
  }
  local seen
  local function sprayer(answer)
    return { getIsAccessibleAtWorldPosition = function(_, farmId, x, z, t) seen = table.concat({ farmId, x, z, t }, ",") return answer end }
  end
  T.eq("H1 NAMED: the sprayer says no: no access, whatever the farmland manager says", F.ENGINE.canAccess(1, 2, 3, sprayer(false), 18), false)
  T.eq("H2 the sprayer is asked about this farm, point and work area type", seen, "1,2,3,18")
  T.eq("H3 the sprayer says yes (a mission): access, although no farm owns the land", F.ENGINE.canAccess(1, 2, 3, sprayer(true), 18), true)
  T.eq("H4 NAMED: with no sprayer test, land that no farm owns is not accessible", F.ENGINE.canAccess(1, 2, 3, nil, 18), false)
  T.eq("H5 a sprayer test that raises falls back to the same rule", F.ENGINE.canAccess(1, 2, 3, { getIsAccessibleAtWorldPosition = function() error("x") end }, 18), false)
  T.eq("H6 with no work area type the sprayer is not asked", F.ENGINE.canAccess(1, 2, 3, sprayer(true), nil), false)
  owner = 1
  T.eq("H7 owned land with no sprayer test: the farmland manager answers", F.ENGINE.canAccess(1, 2, 3, nil, 18), true)
  T.eq("H14 NAMED: a no from the sprayer stands on owned land (a mission vehicle off its contract)", F.ENGINE.canAccess(1, 2, 3, sprayer(false), 18), false)
  g_farmlandManager = savedFm
  fill(0)
  local o = opts()
  local got
  o.env.canAccess = function(_, _, _, v, t) got = tostring(v) .. "," .. tostring(t) return true end
  o.vehicle, o.workAreaType = "SPRAYER_VEHICLE", 18
  F.witness({ B }, o)
  T.eq("H8 the witness passes the vehicle and the work area type to the access test", got, "SPRAYER_VEHICLE,18")
end

-- A contract answers by position (its mission map), and native accepts a work area when
-- any of its corners passes. One yes in a farmland is access to that farmland.
do
  fill(0)
  local calls = 0
  local o = opts()
  o.env.canAccess = function(_, x) calls = calls + 1 return x > 3 end
  T.eq("H9 NAMED: a contract edge: the first cell says no, a later one yes: not refused for access", reasons(F.witness({ B }, o)), "BARE_GROUND")
  local first = calls
  o.cache = {}
  F.witness({ B }, o)
  T.eq("H10 once a farmland is granted it is not asked again", calls, first)
  o = opts()
  o.env.canAccess = function() return false end
  T.eq("H11 no yes anywhere: refused", reasons(F.witness({ B }, o)), "FARM_ACCESS,BARE_GROUND")
  CELLS[key(34, 34)] = { fruit = 0, farmland = 9, owner = 2 }
  o = opts()
  local farmlandAt = o.env.farmlandAt
  o.env.canAccess = function(_, x, z) return farmlandAt(x, z) == 7 end
  T.ok("H12 NAMED: a yes in one farmland is no yes for the next", reasons(F.witness({ B }, o)):find("FARM_ACCESS", 1, true) ~= nil)
  fill(0)
  o = opts()
  o.env.canAccess = function() return false end
  o.openArea = true
  T.eq("H13 NAMED: a work area that native processes without an access check is not refused", reasons(F.witness({ B }, o)), "BARE_GROUND")
  T.eq("H15 NAMED: and it leaves no grant in the cache, because no access test ran", next(o.accessCache), nil)
end

-- I. what a refusal names: a part-sown width never names the sown crop as its target
fill(1)
CELLS[key(34, 34)] = { fruit = 0, farmland = 7, owner = 1 }
local vp = run()
local fid, fruitIdx, ck = TargetApplication.refusalIdentity(vp)
T.eq("I1 a part-sown width names its field but no crop", tostring(fid) .. "/" .. tostring(fruitIdx) .. "/" .. tostring(ck), "7/nil/nil")

-- N. what the pre-plant build may take (verdict.notBuildable, #1182 draft): bare ground and the
-- cut or withered remains of a supported arable crop; never a growing, perennial or unknown crop
local function nb(v) return tostring(v.notBuildable == true) end
fill(0)
T.eq("N1 bare ground is buildable", nb(run()), "false")
fill(1)
for i = 32, 39 do for j = 32, 39 do CELLS[key(i, j)].growth = 9 end end
local vs = run()
T.eq("N2 wheat stubble is buildable (and still UNSUPPORTED_CROP for the pause)", nb(vs) .. "/" .. reasons(vs), "false/UNSUPPORTED_CROP")
CELLS[key(34, 34)] = { fruit = 1, farmland = 7, owner = 1, growth = 3 }
T.eq("N3 one growing wheat cell among the stubble: not buildable", nb(run()), "true")
fill(0)
CELLS[key(34, 34)] = { fruit = 3, farmland = 7, owner = 1, growth = 9 }
local o3 = opts()
o3.env.fruitDesc = function(i) return ({ [1] = { name = "WHEAT" }, [3] = { name = "GRASS", getIsCut = function(_, s) return s == 9 end } })[i] end
T.eq("N4 cut grass (a perennial) under the width: not buildable", tostring(F.witness({ B }, o3).notBuildable == true), "true")
CELLS[key(34, 34)] = { fruit = 2, farmland = 7, owner = 1, growth = 3 }
local o4 = opts()
o4.cropKeyFor = function() return false end
T.eq("N5 an unknown crop (no crop key) under the width: not buildable", tostring(F.witness({ B }, o4).notBuildable == true), "true")
fill(1)
T.eq("N6 a growing supported crop is accepted, and marked not buildable (no build over a crop)", tostring(run().accepted) .. "/" .. nb(run()), "true/true")
-- bare ground with one growing wheat cell: the bare cell names the refusal, the wheat cell
-- marks it not buildable, and the gate refuses the build whatever reason comes first
fill(0)
CELLS[key(34, 34)] = { fruit = 1, farmland = 7, owner = 1, growth = 3 }
local vb = run()
T.eq("N7 bare ground plus one growing wheat cell: BARE_GROUND, not buildable", reasons(vb) .. "/" .. nb(vb), "BARE_GROUND/true")
local sfmWas = g_SoilFertilityManager
g_SoilFertilityManager = { settings = { preplantBuild = true } }
T.eq("N8 NAMED: and the gate refuses the build (a crop is growing under the width)",
     TargetApplication.bareBuildEligible(vb, SoilConstants.FERTILIZER_PROFILES.LIQUID_DAP), false)
g_SoilFertilityManager = sfmWas
-- withered remains of a supported crop: no growing crop, so the build may take them
fill(1)
for i = 32, 39 do for j = 32, 39 do CELLS[key(i, j)].growth = 10 end end
local o5 = opts()
o5.env.fruitDesc = function(i)
  return ({ [1] = { name = "WHEAT", getIsCut = function(_, s) return s == 9 end, getIsWithered = function(_, s) return s == 10 end } })[i]
end
local vw = F.witness({ B }, o5)
T.eq("N9 NAMED: withered wheat is buildable (and UNSUPPORTED_CROP for the pause)", nb(vw) .. "/" .. reasons(vw), "false/UNSUPPORTED_CROP")

-- O. the display order
local function primary(rs) return C.primaryReason({ doseState = "INACTIVE", reasons = rs }) end
T.eq("O1 bare ground alone names itself", primary({ "BARE_GROUND" }), "BARE_GROUND")
T.eq("O2 bare ground over stubble names the unplanted ground", primary({ "UNSUPPORTED_CROP", "BARE_GROUND" }), "BARE_GROUND")
T.eq("O3 denied access comes first", primary({ "BARE_GROUND", "FARM_ACCESS" }), "FARM_ACCESS")
T.eq("O4 a field boundary comes first", primary({ "BARE_GROUND", "MIXED_FIELD" }), "MIXED_FIELD")
T.eq("O5 unread ground comes first", primary({ "BARE_GROUND", "UNKNOWN_GROUND" }), "UNKNOWN_GROUND")
T.eq("O6 bare ground comes before overlap", primary({ "CELL_OVERLAP", "BARE_GROUND" }), "BARE_GROUND")
local inOrder, inDisplay = 0, 0
for _, r in ipairs(C.REASON_ORDER) do if r == "BARE_GROUND" then inOrder = inOrder + 1 end end
for _, r in ipairs(C.REASON_DISPLAY_ORDER) do if r == "BARE_GROUND" then inDisplay = inDisplay + 1 end end
-- #1192 appended N_FIXING_CROP after it: BARE_GROUND keeps its place, fifteenth
T.eq("O7 BARE_GROUND is in the wire order once, and appended (older entries keep their place)",
     inOrder .. "/" .. tostring(C.REASON_ORDER[15]), "1/BARE_GROUND")
T.eq("O8 and in the display order once", inDisplay, 1)
T.eq("O9 the two orders name the same reasons", #C.REASON_ORDER, #C.REASON_DISPLAY_ORDER)

-- P. the PDA
T.eq("P1 bare ground on a named field is not a crop pause",
     TargetApplication.isCropPause({ fieldId = 7, doseState = "INACTIVE", reasons = { "BARE_GROUND" } }), false)
T.eq("P2 bare ground over stubble is not one either (the surface names the unplanted ground)",
     TargetApplication.isCropPause({ fieldId = 7, doseState = "INACTIVE", reasons = { "UNSUPPORTED_CROP", "BARE_GROUND" } }), false)
T.eq("P3 stubble alone still is", TargetApplication.isCropPause({ fieldId = 7, doseState = "INACTIVE", reasons = { "UNSUPPORTED_CROP" } }), true)
