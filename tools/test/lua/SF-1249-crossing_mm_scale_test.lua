-- SF-1249-crossing_mm_scale_test.lua
--
-- Proposal #1249, rule 4: the neighbour crossing "conducive" threshold on SCS's millimetre scale.
--
-- THE DEFECT THIS PINS (development c03fc5eb): NeighbourCrossing.arcConducive (src/NeighbourCrossing.lua)
-- gates disease crossing at moisture >= 0.6 (CONDUCIVE_THRESHOLD). On the millimetre scale (an SCS that
-- publishes getFieldWater: 0 = wilting point, field capacity 0.8) 0.6 is open on 63 percent of days
-- (docs audit, soil-moisture rules under part A), so crossing fires on ordinary moist ground. The decided
-- value there is 0.7. The old scale (no getFieldWater) keeps 0.6; no read keeps "no crossing".
--
-- THE BAR GOES THROUGH THE REAL ENTRY: rollDiseaseCrossing (the daily roll), with the hash forced to
-- succeed and the boundary seeding stubbed to count, so the only thing that decides is the gate.
--
--   C1  mm scale, moisture 0.65 and 0.69: no crossing (fail on development)
--   C2  mm scale, moisture 0.70 and 0.90: crossing
--   C3  old scale (no getFieldWater): 0.59 no, 0.60 yes, 0.65 yes, unchanged
--   C4  getFieldWater raises or answers nil: still the mm gate (0.65 no, 0.70 yes)
--   C5  getFieldWater present but not a function: old scale
--   C6  no moisture read (nil, raising getMoisture, no manager): no crossing on either scale
--   C7  no infected neighbour: no crossing even when wet
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SpatialPressures.lua, src/NeighbourCrossing.lua

local NC = NeighbourCrossing

local function roll(csMgr, arcs)
  g_currentMission = csMgr and { cropStressManager = csMgr } or nil
  local field = { fungicideDaysLeft = 0, hostLive = true, diseasePressure = 40, _snCenter = { x = 0, z = 0 } }
  local savedHash, savedSeed = SpatialPressures.hash, SpatialPressures.seedBoundaryOrigin
  SpatialPressures.hash = function() return 0.01 end
  SpatialPressures.seedBoundaryOrigin = function() return true end
  local seeded = NC:rollDiseaseCrossing({}, 1, field, arcs or { { pest = 90, disease = 90 } }, 10)
  SpatialPressures.hash, SpatialPressures.seedBoundaryOrigin = savedHash, savedSeed
  return seeded
end

local function mm(m, fw) return { getMoisture = function() return m end, getFieldWater = fw or function() return { fieldCapacity = 0.8 } end } end
local function old(m) return { getMoisture = function() return m end } end

do -- C1
  T.eq("C1 mm 0.65 -> no crossing", roll(mm(0.65)), 0)
  T.eq("C1 mm 0.69 -> no crossing", roll(mm(0.69)), 0)
  T.eq("C1 mm 0.60 -> no crossing", roll(mm(0.60)), 0)
end
do -- C2
  T.ok("C2 mm 0.70 -> crossing", roll(mm(0.70)) >= 1)
  T.ok("C2 mm 0.90 -> crossing", roll(mm(0.90)) >= 1)
end
do -- C3
  T.eq("C3 old 0.59 -> no crossing", roll(old(0.59)), 0)
  T.ok("C3 old 0.60 -> crossing", roll(old(0.60)) >= 1)
  T.ok("C3 old 0.65 -> crossing", roll(old(0.65)) >= 1)
  T.eq("C3 constant kept at 0.6", NC.CONDUCIVE_THRESHOLD, 0.6)
end
do -- C4
  local raises = function() error("boom") end
  local nilFw = function() return nil end
  T.eq("C4 raising getFieldWater, 0.65 -> no crossing", roll(mm(0.65, raises)), 0)
  T.ok("C4 raising getFieldWater, 0.70 -> crossing", roll(mm(0.70, raises)) >= 1)
  T.eq("C4 nil getFieldWater, 0.65 -> no crossing", roll(mm(0.65, nilFw)), 0)
  T.ok("C4 nil getFieldWater, 0.70 -> crossing", roll(mm(0.70, nilFw)) >= 1)
end
do -- C5
  local m = old(0.65); m.getFieldWater = { fieldCapacity = 0.8 }
  T.ok("C5 non-function getFieldWater is the old scale", roll(m) >= 1)
end
do -- C6
  T.eq("C6 mm, nil moisture", roll({ getMoisture = function() return nil end, getFieldWater = function() return {} end }), 0)
  T.eq("C6 old, nil moisture", roll({ getMoisture = function() return nil end }), 0)
  T.eq("C6 mm, raising getMoisture", roll({ getMoisture = function() error("x") end, getFieldWater = function() return {} end }), 0)
  T.eq("C6 no manager", roll(nil), 0)
end
do -- C7
  T.eq("C7 no infected neighbour", roll(mm(0.95), { { pest = 90, disease = 0 } }), 0)
end
