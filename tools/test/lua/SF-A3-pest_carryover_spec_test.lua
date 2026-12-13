-- SF-A3-pest_carryover_spec_test.lua - pests fall without a host; a host-specific
-- part carries over to the next crop (spec SF-A3 pest carry-over, rows B1 to B16).
--
-- THE DEFECTS THIS PINS (development 9b36da8c):
--   * Pest pressure grew on every simulated field, crop or not, with the multiplier
--     of the LAST HARVESTED crop (SoilFertilitySystem.lua:5716-5756). In game, the
--     stubble of a harvested wheat field grew 0.38 -> 1.15 -> 1.55 in six days.
--   * onHarvest multiplied pest pressure by 0.60 on every call (:817-823). The call
--     runs once for each combine cut: 2,970 calls in one 0.96 ha helper harvest in
--     game, so the pressure went to about 0 at every harvest.
--   * The base-game oat fruit is named "oat"; the multiplier table had "oats" only.
--
-- THE ENTRY-POINT BAR: every row drives production's own entries: the daily pass
-- (_processOneDailyField, with the real host step and host read through the host
-- world), onHarvest, onSowing, the tillage entries, the insecticide paths, the save
-- and load functions and the field streams. A field's ground is painted in the host
-- world (crop, growth state, share of the field); nothing sets hostCrop, hostLive or a
-- carry-over by hand except where a row says it starts from a saved state.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/DurationScaling.lua, src/DiseaseSystem.lua, src/SpatialPressures.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, tools/test/lua/SF-A3-host_world.lua

local pp = SoilConstants.PEST_PRESSURE
-- The spec numbers (half-life 12 months, shares) are written out, not read from the constants.

-- The in-memory XML of the prelude, with the bool pair the save path also uses.
setXMLBool = setXMLBool or function(h, k, v) if h then h[k] = v end end
getXMLBool = getXMLBool or function(h, k) if h then return h[k] end end

-- ── Host world adapter ───────────────────────────────────────────────────────
-- The host world (SF-A3-host_world.lua, HW) supplies the engine's density maps, fruit
-- types and fields, so the real host read (_livingHostAt) and host step run.
-- W.paint(fieldId, crop, living, cut): the ground of the field: crop (engine name, or
-- nil for bare ground), the share of the field's pixels living and cut (the rest bare).
-- W.day(s, fieldId, field, days): one game day through updateDailySoil and update()
-- frames (HW.runDay); `days` moves the monotonic day on by more than one, for a frozen
-- spell, with a single pass.
local W = {}
local ENV = g_currentMission.environment
ENV.currentSeason = 2   -- summer
local DAY, MONO = 100, 1000
local LIVE_STATE = { GRASS = 3, OILSEEDRADISH = 2 }   -- else 4 (growing)
local CUT_STATE  = { GRASS = 5 }                      -- else 10
function W.paint(fieldId, crop, living, cut)
  HW.paint(fieldId, nil, 0, 1)
  if crop and (living or 0) > 0 then HW.paint(fieldId, crop, LIVE_STATE[crop] or 4, living) end
  if crop and (cut or 0) > 0 then HW.paint(fieldId, crop, CUT_STATE[crop] or 10, cut, { from = living or 0 }) end
end
function W.day(s, _fieldId, _field, days)
  DAY = DAY + 1
  MONO = MONO + (days or 1)
  HW.runDay(s, DAY, { monotonic = MONO, elapsed = 1 })
end

--- The field's carry-over (amount x tillage factor) through the production reader;
--- nil on a build without one (development), so each row fails on its own there.
local function CARRY(s, f)
  if type(s._pestCarryEffective) ~= "function" then return nil end
  return s:_pestCarryEffective(f)
end
local function RATIO(a, b)
  if type(a) ~= "number" or type(b) ~= "number" or b == 0 then return nil end
  return a / b
end

-- ── The system ───────────────────────────────────────────────────────────────
local RAIN = 0
local function newSys(over)
  local st = { pestPressure = true, diseasePressure = false, weedPressure = false,
               cropRotation = false, compactionEnabled = false, plowingBonus = false,
               residueIncorporation = false, showNotifications = false, enabled = true,
               nutrientCycles = true }
  for k, v in pairs(over or {}) do st[k] = v end
  local s = HW.system({}, st)
  s.vmAvailable           = function() return false end
  s.getFieldInfo          = function() return { yieldEfficiency = 0 } end
  s.getEffectiveRainScale = function() return RAIN end
  s.updateFieldNutrients  = function() end   -- onHarvest's nutrient part is not under test
  return s
end

--- A Soil field record on its own farmland and engine field, 20 m x 20 m (100 pixels of
--- 2 m: small, so the long runs at 28 days a month stay fast; the rules use shares).
local function newField(s, fid, over)
  HW.farmland(fid, fid * 300, 0, 20, 20)
  HW.field(fid, fid * 300, 0, 20, 20)
  local f = HW.newField({ fieldArea = 0.04, organicMatter = 4.0, pH = 6.8, lastHarvest = 0,
                          compaction = 0, zoneData = {} })
  for k, v in pairs(over or {}) do f[k] = v end
  s.fieldData[fid] = f
  s.activeFieldIds[fid] = true
  s._activeListDirty = true
  return f
end

--- The pressure after one pass of the in-season pest model (SF-A3 pest growth), on a
--- scratch copy of the growth state, with the sys's own batch temperature and rain.
--- st: own (the field's own population), gen (pestGeneralist), E (natural enemies,
--- 0.5 at a host start), field (for the crop stage the host read left on it).
--- The rows that use it prove where the pass started (the carry-over picked up or not);
--- the growth itself is pinned by the SF-A3-pest_growth_* bars.
local function modelPass(s, crop, st)
  local c = { pestPressure = (st.own or 0) + (st.gen or 0), pestGeneralist = st.gen or 0,
              pestEnemies = st.E or 0.5, pestInjury = 0, pestInjuryFruit = string.lower(crop),
              insecticideMonthsLeft = 0, pestHostMonths = 0,
              hostGrowthState = st.field and st.field.hostGrowthState, hostMinHarvestState = st.field and st.field.hostMinHarvestState }
  s:_pestGrow(c, string.lower(crop), 1 / ENV.daysPerPeriod, s:_pestStageU(c, string.lower(crop)))
  return c.pestPressure, c.pestGeneralist
end

--- A field with a living host of `crop` read on one pass (host start), at `pressure`.
local function hostField(s, fid, crop, pressure, over)
  local f = newField(s, fid, over)
  W.paint(fid, crop, 1.0, 0)
  W.day(s, fid, f)
  f.pestPressure = pressure
  return f
end

--- Harvest: n combine cuts through onHarvest, then the ground reads as stubble.
local RESET = SoilConstants.PEST_PRESSURE.HARVEST_RESET_FRACTION
local function harvest(s, fid, crop, n)
  local idx = HW.FRUITS[crop].index   -- a cut of the host fruit itself
  -- The first cut of a crop cycle multiplies the pressure by RESET one time (onHarvest,
  -- development #1221). The rows below name the pressure that is LEFT after that reset
  -- (the number the carry-over is made from), so a field that has not had its reset yet
  -- gets its pressure divided by RESET here, and the cuts bring it back to that number.
  local fd = s.fieldData[fid]
  if fd and s.settings.pestPressure and fd.pestHarvestResetDone ~= true then fd.pestPressure = (fd.pestPressure or 0) / RESET end
  for _ = 1, n or 300 do s:onHarvest(fid, idx, 10, 0.5, 1) end
  W.paint(fid, crop, 0, 1.0)
end

-- ── B1: no host, no growth ───────────────────────────────────────────────────
for _, dpm in ipairs({ 1, 12, 28 }) do
  ENV.daysPerPeriod = dpm
  RAIN = 1
  local s = newSys()
  local f = newField(s, 1)
  W.paint(1, nil, 0, 0)
  for _ = 1, 24 * dpm do W.day(s, 1, f) end
  T.eq(string.format("B1 (%d d/month): bare field, 24 months of passes in rain: pest stays 0", dpm),
       f.pestPressure, 0)
  RAIN = 0
end
ENV.daysPerPeriod = 1

-- ── B2: the harvest no longer wipes pests; the next pass with no cut makes the carry ──
do
  local s = newSys()
  local f = hostField(s, 2, "MAIZE", 20)
  harvest(s, 2, "MAIZE", 300)
  T.near("B2: 300 onHarvest calls apply the 0.60 reset one time: the pressure is 20 (not 0)", f.pestPressure, 20, 1e-9)
  T.eq("B2: ...and the reset flag is set", f.pestHarvestResetDone, true)
  W.day(s, 2, f)   -- the pass right after the cuts: cutSincePass defers the host end
  T.near("B2: the pass with cuts since the last pass keeps 20 (no growth on stubble)",
         f.pestPressure, 20, 1e-9)
  T.eq("B2: ...and makes no carry-over yet", f.pestCarryAmount, nil)
  W.day(s, 2, f)
  T.eq("B2: the next pass with no cut sets the pressure to 0", f.pestPressure, 0)
  T.near("B2: ...and leaves a carry-over of 20 x 0.5 (maize)", CARRY(s, f), 10, 1e-9)
  T.eq("B2: the carry-over is of the maize group", f.pestCarryGroup, "maize")
end

-- ── B3: same group picks it up in full; another group takes a fifth and leaves it ──
do
  local s = newSys()
  local f = hostField(s, 3, "MAIZE", 20)
  harvest(s, 3, "MAIZE")
  W.day(s, 3, f); W.day(s, 3, f)
  T.near("B3: maize host end at 20 gives a carry-over of 10", CARRY(s, f), 10, 1e-9)
  local decay = 0.5 ^ ((1 / ENV.daysPerPeriod) / 12)
  W.paint(3, "MAIZE", 1.0, 0)
  W.day(s, 3, f)
  T.near("B3: maize after it starts at 10 (one day of decay), plus one day of maize growth",
         f.pestPressure, (modelPass(s, "MAIZE", { own = 10 * decay, field = f })), 1e-6)
  T.ok("B3: ...it grew from the carry-over, not from 0 (above 10 x decay)", f.pestPressure > 10 * decay)
  T.eq("B3: ...and the carry-over is used up", f.pestCarryAmount, nil)

  local s2 = newSys()
  local g = hostField(s2, 4, "MAIZE", 20)
  harvest(s2, 4, "MAIZE")
  W.day(s2, 4, g); W.day(s2, 4, g)
  W.paint(4, "SOYBEAN", 1.0, 0)
  W.day(s2, 4, g)
  -- SF-A3 pest growth: another group's fifth is the generalist part (it does not multiply)
  local wantP, wantGen = modelPass(s2, "SOYBEAN", { gen = 2 * decay, field = g })
  T.near("B3: soybean after it starts at 2 (a fifth, one day of decay) in pestGeneralist, plus soybean growth",
         g.pestPressure, wantP, 1e-6)
  T.near("B3: ...the fifth is the generalist part, halving each month", g.pestGeneralist, wantGen, 1e-9)
  T.near("B3: ...and the carry-over stays at 10 (minus one day of decay)",
         CARRY(s2, g), 10 * decay, 1e-6)
  T.eq("B3: ...still of the maize group", g.pestCarryGroup, "maize")
  -- The soybean ends at a low pressure: its own carry-over (x 0.1) is smaller than the
  -- maize one, so the maize carry-over stays (one carry-over a field, the larger stays).
  local soyEnd = g.pestPressure
  harvest(s2, 4, "SOYBEAN")
  W.day(s2, 4, g); W.day(s2, 4, g)
  T.eq("B3: after the soybean host end the larger maize carry-over stays", g.pestCarryGroup, "maize")
  T.near("B3: ...at 10 minus three days of decay (not soybean's " .. string.format("%.2f", soyEnd * 0.1) .. ")",
         CARRY(s2, g), 10 * decay ^ 3, 1e-6)
end

-- ── B4: the pest rules get the ended crop from the event record ──────────────
do
  -- lastCrop says wheat (cereal, 0.3); a default would give 0.2. The host was maize.
  local s = newSys({ diseasePressure = true })
  local f = hostField(s, 5, "MAIZE", 20, { lastCrop = "WHEAT" })
  harvest(s, 5, "MAIZE")
  W.day(s, 5, f); W.day(s, 5, f)
  T.near("B4: a maize host end gives share 0.5 (carry 10), not 0.3 or the default 0.2",
         CARRY(s, f), 10, 1e-9)
end

-- ── B5: host events with the disease setting off; pest off then on ──────────
do
  local s = newSys({ diseasePressure = false, pestPressure = false })
  local f = hostField(s, 6, "MAIZE", 20, { lastCrop = "MAIZE" })
  T.eq("B5: with pest and disease off, the host step still stores the host", f.hostCrop, "maize")
  harvest(s, 6, "MAIZE")
  W.day(s, 6, f); W.day(s, 6, f)
  T.eq("B5: with pest and disease off, the host end still happens", f.hostLive, false)
  T.near("B5: pest off: the pressure is not touched", f.pestPressure, 20, 1e-9)
  s.settings.pestPressure = true
  W.day(s, 6, f)
  T.eq("B5: pest on again: the pressure on the bare field goes to 0", f.pestPressure, 0)
  T.near("B5: ...and becomes a carry-over of lastCrop's group (maize, 10)",
         CARRY(s, f), 10, 1e-9)
end

-- ── B6: decay by elapsed days, at each month length; a frozen field catches up ──
for _, dpm in ipairs({ 1, 12, 28 }) do
  ENV.daysPerPeriod = dpm
  local s = newSys()
  local f = newField(s, 7, { pestCarryAmount = 10, pestCarryGroup = "maize", pestCarryTill = 1 })
  W.paint(7, nil, 0, 0)
  W.day(s, 7, f)   -- first pass: starts the decay clock
  local start = CARRY(s, f)
  for _ = 1, 12 * dpm do W.day(s, 7, f) end
  T.near(string.format("B6 (%d d/month): the carry-over halves in 12 months (within 0.5%%)", dpm),
         RATIO(CARRY(s, f), start), 0.5, 0.0025)

  local s2 = newSys()
  local g = newField(s2, 8, { pestCarryAmount = 10, pestCarryGroup = "maize", pestCarryTill = 1 })
  W.paint(8, nil, 0, 0)
  W.day(s2, 8, g)
  local before = CARRY(s2, g)
  W.day(s2, 8, g, 12 * dpm)   -- frozen for 12 months, then one pass
  T.near(string.format("B6 (%d d/month): a field frozen 12 months catches up on its next pass", dpm),
         RATIO(CARRY(s2, g), before), 0.5, 0.0025)
end
ENV.daysPerPeriod = 1

-- B6b: the floor. A carry-over of a few tenths of a point stays (a crop that ends at a
-- low pressure leaves one); one below 0.05 points goes.
do
  local s = newSys()
  local f = newField(s, 9, { pestCarryAmount = 0.3, pestCarryGroup = "potato", pestCarryTill = 1 })
  local g = newField(s, 19, { pestCarryAmount = 0.08, pestCarryGroup = "potato", pestCarryTill = 1 })
  W.paint(9, nil, 0, 0); W.paint(19, nil, 0, 0)
  W.day(s, 9, f)
  W.day(s, 9, f, 12)   -- 12 months on: 0.3 -> 0.15, 0.08 -> 0.04
  T.near("B6b: a carry-over of 0.3 halves to 0.15 and stays", CARRY(s, f), 0.15, 1e-6)
  T.eq("B6b: a carry-over that falls below 0.05 points is removed", g.pestCarryAmount, nil)
end

-- ── B7: tillage by tool class through the tillage entries ───────────────────
-- A bare field with a carry-over; lastCrop is the crop that left it (its stalks).
local LAST_OF = { maize = "MAIZE", cereal = "WHEAT" }
local function carryField(s, fid, group)
  group = group or "maize"
  local f = newField(s, fid, { pestCarryAmount = 10, pestCarryGroup = group, pestCarryTill = 1,
                               lastCrop = LAST_OF[group] })
  W.paint(fid, nil, 0, 0)
  W.day(s, fid, f)
  return f
end
local function ticks(fn, n, areaHa) for _ = 1, n do fn(areaHa) end end
do
  local s = newSys()
  local f = carryField(s, 10)
  ticks(function(a) s:onPlowing(10, a, false, 0, nil, "plough") end, 1000, f.fieldArea / 1000)
  T.near("B7: 1000 plough ticks that add up to the field give till 0.6", f.pestCarryTill, 0.6, 1e-6)
  ticks(function(a) s:onPlowing(10, a, false, 0, nil, "plough") end, 1000, f.fieldArea / 1000)
  T.near("B7: plough then plough stays 0.6", f.pestCarryTill, 0.6, 1e-6)
  ticks(function(a) s:onCultivation(10, a, false, 0, nil, "disc") end, 1000, f.fieldArea / 1000)
  T.near("B7: plough then disc gives 0.48 (classes multiply)", f.pestCarryTill, 0.48, 1e-6)

  local s2 = newSys()
  local g = carryField(s2, 11)
  s2:onPlowing(11, g.fieldArea * 0.1, false, 0, nil, "plough")
  T.near("B7: a 10% plough strip gives 0.96", g.pestCarryTill, 0.96, 1e-6)

  local s3 = newSys()
  local h = carryField(s3, 12, "maize")
  ticks(function(a) s3:onMulching(12, a, 1.0) end, 100, h.fieldArea / 100)
  T.near("B7: a mulcher over a maize carry-over gives 0.7", h.pestCarryTill, 0.7, 1e-6)
  ticks(function(a) s3:onPlowing(12, a, false, 0, nil, "plough") end, 100, h.fieldArea / 100)
  T.near("B7: mulcher then plough on maize gives 0.42", h.pestCarryTill, 0.42, 1e-6)

  local s4 = newSys()
  local w = carryField(s4, 13, "cereal")
  ticks(function(a) s4:onMulching(13, a, 1.0) end, 100, w.fieldArea / 100)
  T.near("B7: a mulcher over a wheat carry-over changes nothing", w.pestCarryTill, 1.0, 1e-9)

  local s5 = newSys()
  local x = carryField(s5, 14)
  ticks(function(a) s5:onCultivation(14, a, nil, nil, nil, "weeder") end, 100, x.fieldArea / 100)
  T.near("B7: a weeder pass changes nothing", x.pestCarryTill, 1.0, 1e-9)

  local s6 = newSys()
  local y = carryField(s6, 15)
  ticks(function(a) s6:onCultivation(15, a, false, 0, nil, "subsoiler") end, 100, y.fieldArea / 100)
  T.near("B7: a subsoiler pass gives 0.9", y.pestCarryTill, 0.9, 1e-6)

  -- A maize carry-over that a wheat crop left in place: the mulcher on the wheat
  -- stubble shreds no maize stalks, so neither the maize carry-over nor the wheat's own
  -- tillage factor changes.
  local s8 = newSys()
  local m = newField(s8, 17, { pestCarryAmount = 10, pestCarryGroup = "maize", pestCarryTill = 1, lastCrop = "MAIZE" })
  W.paint(17, "WHEAT", 1.0, 0)
  W.day(s8, 17, m)   -- wheat starts (another group: the maize carry-over stays)
  harvest(s8, 17, "WHEAT")
  m.lastCrop = "WHEAT"   -- what the harvest's nutrient path records (stubbed here)
  W.day(s8, 17, m); W.day(s8, 17, m)   -- the wheat ends
  local before = m.pestCarryTill
  ticks(function(a) s8:onMulching(17, a, 1.0) end, 100, m.fieldArea / 100)
  T.eq("B7: a mulcher on wheat stubble does not cut the maize carry-over the wheat left", m.pestCarryTill, before)
  T.eq("B7: ...and adds no mulch share", m.tillMulch or 0, 0)

  -- The flat pest reductions are gone: a plough on a field with a crop and pressure
  -- does not change the pressure (it counts only toward a later carry-over).
  local s7 = newSys()
  local z = hostField(s7, 16, "WHEAT", 30)
  ticks(function(a) s7:onPlowing(16, a, false, 0, nil, "plough") end, 10, z.fieldArea / 10)
  T.near("B7: no flat pest reduction on a plough pass", z.pestPressure, 30, 1e-9)
end

-- ── B8: tillage between the harvest and the host end counts ─────────────────
do
  local s = newSys()
  local f = hostField(s, 20, "MAIZE", 20)
  harvest(s, 20, "MAIZE")
  ticks(function(a) s:onPlowing(20, a, false, 0, nil, "plough") end, 100, f.fieldArea / 100)
  W.paint(20, nil, 0, 0)   -- ploughed: no fruit
  W.day(s, 20, f); W.day(s, 20, f)
  T.near("B8: harvest, plough the same day, then the pass: carry = 20 x 0.5 x 0.6 = 6",
         CARRY(s, f), 6, 1e-6)
end

-- B8b: the end and the next start in one pass (harvest, then plough and drill wheat
-- before the pass after the cuts): the tillage still counts. The host start of that pass
-- resets the shares, so the pass takes the factor before the host step.
do
  local s = newSys()
  local f = hostField(s, 23, "MAIZE", 20)
  harvest(s, 23, "MAIZE")
  W.day(s, 23, f)   -- the pass with cuts: the end waits
  ticks(function(a) s:onPlowing(23, a, false, 0, nil, "plough") end, 100, f.fieldArea / 100)
  s:onSowing(23, f.fieldArea, HW.FRUITS.WHEAT.index, nil)
  W.paint(23, "WHEAT", 1.0, 0)   -- ploughed and drilled wheat
  W.day(s, 23, f)                -- maize ends and wheat starts in this pass
  T.eq("B8b: the maize end and the wheat start are one pass", f.hostCrop, "wheat")
  T.near("B8b: the maize carry-over is 20 x 0.5 x 0.6 = 6 (the plough counts)", CARRY(s, f), 6, 1e-6)
  -- SF-A3 pest growth: another group's fifth is the generalist part (it does not multiply)
  local wantP = modelPass(s, "WHEAT", { gen = 1.2, field = f })
  T.near("B8b: ...and the wheat starts at a fifth of it (in pestGeneralist) plus a day of wheat growth",
         f.pestPressure, wantP, 1e-6)
end

-- ── B9: a catch crop makes no pest events and does not use the carry-over ────
do
  local s = newSys()
  local f = newField(s, 21, { pestCarryAmount = 10, pestCarryGroup = "maize", pestCarryTill = 1 })
  W.paint(21, nil, 0, 0)
  W.day(s, 21, f)
  W.paint(21, "OILSEEDRADISH", 1.0, 0)
  for _ = 1, 3 do W.day(s, 21, f) end
  T.eq("B9: a catch crop grows no pest pressure", f.pestPressure, 0)
  T.eq("B9: ...and keeps the maize carry-over", f.pestCarryGroup, "maize")
  W.paint(21, nil, 0, 0)   -- destroyed
  W.day(s, 21, f)
  local carry = CARRY(s, f) or 0
  W.paint(21, "MAIZE", 1.0, 0)
  W.day(s, 21, f)
  local decay = 0.5 ^ ((1 / ENV.daysPerPeriod) / 12)
  T.near("B9: the second maize starts at the decayed carry-over",
         f.pestPressure, (modelPass(s, "MAIZE", { own = carry * decay, field = f })), 1e-6)
end

-- B9b: grass is read as a living host (perennial forage), but grass makes no pest events
-- either: it neither grows pests nor takes or uses the carry-over.
do
  local s = newSys()
  local f = newField(s, 22, { pestCarryAmount = 10, pestCarryGroup = "maize", pestCarryTill = 1 })
  W.paint(22, nil, 0, 0)
  W.day(s, 22, f)
  W.paint(22, "GRASS", 1.0, 0)
  for _ = 1, 3 do W.day(s, 22, f) end
  T.eq("B9b: a grass host is stored (the read counts forage as living)", f.hostCrop, "grass")
  T.eq("B9b: ...it grows no pest pressure and takes none from the carry-over", f.pestPressure, 0)
  T.eq("B9b: ...and the maize carry-over stays", f.pestCarryGroup, "maize")
end

-- B9c: a grass host ends (ploughed): its pressure goes, with no carry-over, also when
-- lastCrop is an older cash crop.
do
  local s = newSys()
  local f = hostField(s, 24, "GRASS", 30, { lastCrop = "WHEAT" })
  T.eq("B9c: grass is the stored host", f.hostCrop, "grass")
  W.paint(24, nil, 0, 0)   -- ploughed
  W.day(s, 24, f)
  T.eq("B9c: the grass end sets the pressure to 0", f.pestPressure, 0)
  T.eq("B9c: ...with no carry-over (not a cereal one from lastCrop)", f.pestCarryAmount, nil)
end

-- ── B10: two farms' fields each change only by their own host ───────────────
-- (each field's state is its own record; no farm id is read)
do
  local s = newSys()
  local a = newField(s, 30)
  local b = newField(s, 31)
  W.paint(30, "MAIZE", 1.0, 0)
  W.paint(31, "WHEAT", 1.0, 0)
  W.day(s, 30, a)
  a.pestPressure, b.pestPressure = 20, 20
  harvest(s, 30, "MAIZE")
  W.day(s, 30, a); W.day(s, 30, a)
  T.near("B10: field A (maize harvested) has the maize carry-over", CARRY(s, a), 10, 1e-9)
  T.ok("B10: field B (wheat standing) keeps its host and grows", b.hostLive == true and b.pestPressure > 20)
  T.eq("B10: field B has no carry-over", b.pestCarryAmount, nil)
end

-- ── B11: an unowned (frozen) field: no pass, tillage still counts, decay catches up ──
do
  local s = newSys()
  local f = carryField(s, 32)
  -- No pass runs while unowned. The plough hook still calls the entry.
  ticks(function(a) s:onPlowing(32, a, false, 0, nil, "plough") end, 10, f.fieldArea / 10)
  T.near("B11: a plough on an unowned field still lowers the carry-over's till", f.pestCarryTill, 0.6, 1e-6)
  local before = CARRY(s, f)
  W.day(s, 32, f, 12)   -- bought back after 12 months
  T.near("B11: the first pass after purchase decays the 12 frozen months", RATIO(CARRY(s, f), before), 0.5, 0.0025)
end

-- ── B12: FieldSentry disabled and meadow fields make no host events ─────────
do
  local saved = FieldSentry_API
  local mode = "disabled"
  FieldSentry_API = {
    isFieldSimDisabled = function() if mode == "disabled" then return true, "test", false end; return false, nil, true end,
  }
  local s = newSys()
  local f = newField(s, 33, { pestPressure = 20, lastCrop = "MAIZE" })
  W.paint(33, "MAIZE", 1.0, 0)
  W.day(s, 33, f)
  T.eq("B12: a FieldSentry-disabled field stores no host", f.hostLive, nil)
  T.near("B12: ...and its pressure is frozen", f.pestPressure, 20, 1e-9)
  mode = "meadow"
  W.day(s, 33, f)
  T.eq("B12: a meadow field stores no host (the meadow returns before the host step)", f.hostLive, nil)
  FieldSentry_API = saved
end

-- ── B13: insecticide on a field with no host changes nothing ────────────────
do
  local s = newSys()
  local f = hostField(s, 40, "MAIZE", 30)
  harvest(s, 40, "MAIZE")
  W.day(s, 40, f); W.day(s, 40, f)
  f.pestPressure = 25   -- a console value, still on the bare field
  f.sessionCoverageFraction = 1.0
  local before = { p = f.pestPressure, d = f.insecticideDaysLeft or 0 }
  s:onInsecticideApplied(40, 1.0)
  -- (SF-A3 pest growth removed onInsecticideAppliedIncremental and the daily cap: the
  -- three routes left are the whole-field API, the direct route and applyFertilizer.)
  s:onInsecticideAppliedDirect(40, 1.0, 1000, "PESTICIDE")
  -- the sprayer's route for the mod's own INSECTICIDE fill type
  local savedFTM = g_fillTypeManager
  g_fillTypeManager = { getFillTypeByIndex = function(_, i) return { name = "INSECTICIDE", index = i } end,
                        getFillTypeIndexByName = function() return 77 end }
  local cellsBefore = 0
  for _ in pairs(f.zoneData or {}) do cellsBefore = cellsBefore + 1 end
  s._lastSprayX, s._lastSprayZ = 15, 15
  local okA, errA = pcall(s.applyFertilizer, s, 40, 77, 500)
  g_fillTypeManager = savedFTM
  T.ok("B13: applyFertilizer ran (" .. tostring(errA) .. ")", okA)
  local cellsAfter = 0
  for _ in pairs(f.zoneData or {}) do cellsAfter = cellsAfter + 1 end
  T.eq("B13: the applyFertilizer pest branch stamps no zone cell", cellsAfter, cellsBefore)
  local capUsed = s.insecticideDailyApplied and s.insecticideDailyApplied[40]
  T.ok("B13: the applyFertilizer pest branch uses none of the day's insecticide cap",
       capUsed == nil or (capUsed.applied or 0) == 0)
  local granted = s:_grantCropProtection(40, f, "insecticide")
  T.near("B13: the applyFertilizer branch and the two insecticide functions leave the pressure", f.pestPressure, before.p, 1e-9)
  T.eq("B13: no protection days", f.insecticideDaysLeft or 0, before.d)
  T.eq("B13: _grantCropProtection grants nothing", granted, false)

  -- with a crop sown the same day (sownAfterEnd), it works
  s:onSowing(40, f.fieldArea, HW.FRUITS.WHEAT.index, nil)
  s.insecticideAppliedDay = {}
  s:onInsecticideApplied(40, 1.0)
  T.ok("B13: with a crop sown since the host end, insecticide works", f.pestPressure < before.p)
  T.ok("B13: ...and the protection grant works", s:_grantCropProtection(40, f, "insecticide") ~= nil and (f.insecticideDaysLeft or 0) > 0)
  -- the host start on the next pass keeps the protection the new crop got
  local days = f.insecticideDaysLeft
  W.paint(40, "MAIZE", 1.0, 0)
  W.day(s, 40, f)
  T.eq("B13: the host start of the sown crop keeps its insecticide protection (one day used)",
       f.insecticideDaysLeft, days - 1)
end

-- B13b: a crop drilled after the harvest and sprayed while the old crop's end still
-- waits for the combine keeps its protection through the old crop's end.
-- (SF-A3 pest growth: the residual is one third of a game month, so the row runs at 28 days
-- per month, where two passes use 2/28 of a month and leave the rest.)
do
  local dpm0 = ENV.daysPerPeriod
  ENV.daysPerPeriod = 28
  local s = newSys()
  local f = hostField(s, 47, "MAIZE", 20)
  harvest(s, 47, "MAIZE")
  s:onSowing(47, f.fieldArea, HW.FRUITS.WHEAT.index, nil)
  f.sessionCoverageFraction = 1.0
  s.insecticideAppliedDay = {}
  s:onInsecticideApplied(47, 1.0)
  local months = f.insecticideMonthsLeft or 0
  W.paint(47, "WHEAT", 1.0, 0)
  W.day(s, 47, f)   -- the maize end waits (cut since the last pass)
  W.day(s, 47, f)   -- the maize ends and the wheat starts
  T.eq("B13b: the old crop's end and the new crop's start", f.hostCrop, "wheat")
  T.ok("B13b: the wheat keeps the protection it got (" .. tostring(months) .. " -> " .. tostring(f.insecticideMonthsLeft) .. " months)",
       months > 0 and math.abs((f.insecticideMonthsLeft or 0) - (months - 2 / 28)) < 1e-9)
  ENV.daysPerPeriod = dpm0
end

-- B13c: a spray on the old crop does not protect the next crop.
do
  local s = newSys()
  local f = hostField(s, 48, "MAIZE", 20)
  f.sessionCoverageFraction = 1.0
  s.insecticideAppliedDay = {}
  s:onInsecticideApplied(48, 1.0)   -- on the standing maize
  T.ok("B13c: the maize is protected", (f.insecticideDaysLeft or 0) > 0)
  W.day(s, 48, f)
  harvest(s, 48, "MAIZE")
  s:onSowing(48, f.fieldArea, HW.FRUITS.WHEAT.index, nil)   -- wheat drilled after the cut
  W.paint(48, "WHEAT", 1.0, 0)
  W.day(s, 48, f); W.day(s, 48, f)
  T.eq("B13c: at the maize end the old protection ends; the wheat has none", f.insecticideDaysLeft, 0)
end

-- B13d: a spray on the old crop on the day of the harvest and the drilling, before the
-- drilling, does not protect the new crop (the order inside the day counts).
do
  local s = newSys()
  local f = hostField(s, 50, "MAIZE", 20)
  harvest(s, 50, "MAIZE")
  f.sessionCoverageFraction = 1.0
  s.insecticideAppliedDay = {}
  ENV.dayTime = 8 * 3600000
  s:onInsecticideApplied(50, 1.0)        -- 08:00, on the old crop's stubble day
  ENV.dayTime = 15 * 3600000
  s:onSowing(50, f.fieldArea, HW.FRUITS.WHEAT.index, nil)  -- 15:00, the new crop is drilled
  ENV.dayTime = nil
  W.paint(50, "WHEAT", 1.0, 0)
  W.day(s, 50, f); W.day(s, 50, f)
  T.eq("B13d: a spray before the drilling on the same day ends with the old crop", f.insecticideDaysLeft, 0)
end

-- B13e: a host end paints the pest map of the field to its value (0).
do
  local s = newSys()
  local f = hostField(s, 51, "MAIZE", 20)
  local painted = {}
  s.vmAvailable = function() return true end
  s._vmSnapshotField = function() return nil end
  s._vmApplySnapshotDeltas = function() end
  s._vmMirrorDisplayField = function() end
  s._getFieldPolyVerts = function() return { { 0, 0 }, { 1, 0 }, { 1, 1 } } end
  s.valueMaps = { paintPolygon = function(_, key, verts, value) painted[#painted + 1] = { key = key, value = value } end }
  f._vmDisp = { pestPressure = 20 }
  harvest(s, 51, "MAIZE")
  W.day(s, 51, f)
  T.eq("B13e: no repaint while the end waits", #painted, 0)
  W.day(s, 51, f)
  local p = painted[1]
  T.ok("B13e: the host end paints the pest layer of the field", p ~= nil and p.key == "pestPressure")
  T.eq("B13e: ...to the display value of 0 pressure, and the mirror cache follows",
       f._vmDisp.pestPressure, p and p.value)
end

-- B13f: insecticide after a catch crop is sown on a field with no host does nothing.
do
  local s = newSys()
  local f = hostField(s, 52, "MAIZE", 20)
  harvest(s, 52, "MAIZE")
  W.day(s, 52, f); W.day(s, 52, f)   -- maize ended: no host
  s:onSowing(52, f.fieldArea, HW.FRUITS.OILSEEDRADISH.index, nil)
  f.pestPressure = 5
  f.sessionCoverageFraction = 1.0
  s.insecticideAppliedDay = {}
  s:onInsecticideApplied(52, 1.0)
  T.near("B13f: after a catch-crop sowing, insecticide leaves the pressure", f.pestPressure, 5, 1e-9)
  T.eq("B13f: ...and grants no protection", f.insecticideDaysLeft or 0, 0)
end

-- B13g: grass sown on a field with no host opens the sown gate (it can be a host), but it
-- is no pest host, so insecticide still does nothing.
do
  local s = newSys()
  local f = hostField(s, 53, "MAIZE", 20)
  harvest(s, 53, "MAIZE")
  W.day(s, 53, f); W.day(s, 53, f)
  s:onSowing(53, f.fieldArea, HW.FRUITS.GRASS.index, nil)
  T.eq("B13g: a grass sowing marks the field as sown since the host end", f.sownAfterEnd, true)
  f.pestPressure = 5
  f.sessionCoverageFraction = 1.0
  s.insecticideAppliedDay = {}
  s:onInsecticideApplied(53, 1.0)
  T.near("B13g: after a grass sowing, insecticide leaves the pressure", f.pestPressure, 5, 1e-9)
  T.eq("B13g: ...and grants no protection", f.insecticideDaysLeft or 0, 0)
end

-- B15b: the level rule makes no carry-over from grass or a catch crop.
do
  local s = newSys()
  local f = newField(s, 49, { pestPressure = 15, lastCrop = "GRASS" })
  W.paint(49, nil, 0, 0)
  W.day(s, 49, f)
  T.eq("B15b: pressure on a field after grass goes to 0", f.pestPressure, 0)
  T.eq("B15b: ...with no carry-over", f.pestCarryAmount, nil)
end

-- ── B14: oat (the engine name) is a cereal ───────────────────────────────────
-- SF-A3 pest growth replaced the crop multiplier table: the crop's group sets the model.
do
  T.eq("B14: oat (the engine name) is in the cereal group", SoilConstants.PEST_CARRY.GROUP_OF.oat, "cereal")
  local s = newSys()
  local f = hostField(s, 41, "OAT", 5)
  T.eq("B14: ...and grows with the cereal parameters", s:_pestModelGroup("oat"), "cereal")
  local E0 = f.pestEnemies
  W.day(s, 41, f)
  T.near("B14: a day of growth under oat is one pass of the cereal model", f.pestPressure,
         (modelPass(s, "OAT", { own = 5, E = E0, field = f })), 1e-9)
end

-- ── B15: save and load (XML and StateLedger); old save ───────────────────────
do
  local s = newSys()
  local f = newField(s, 42, { pestCarryAmount = 7.5, pestCarryGroup = "potato", pestCarryTill = 0.8,
                               tillMulch = 0.4, insecticideGrantDay = 1201, pestSowDay = 1199 })
  local xml = {}
  local key = "soilData"
  s:saveToXMLFile(xml, key)
  local s2 = newSys()
  s2:loadFromXMLFile(xml, key)
  local g = s2.fieldData[42]
  T.ok("B15: XML: the field loads", g ~= nil)
  if g then
    T.near("B15: XML: carry amount", g.pestCarryAmount, 7.5, 1e-6)
    T.eq("B15: XML: carry group", g.pestCarryGroup, "potato")
    T.near("B15: XML: carry till", g.pestCarryTill, 0.8, 1e-6)
    T.near("B15: XML: mulcher share", g.tillMulch, 0.4, 1e-6)
    T.eq("B15: XML: insecticide grant day and sowing day", tostring(g.insecticideGrantDay) .. "/" .. tostring(g.pestSowDay), "1201/1199")
  end
  local snap = s:getSoilStateTable()
  local s3 = newSys()
  s3:applySoilStateTable(snap)
  local h = s3.fieldData[42]
  T.ok("B15: ledger: the field loads", h ~= nil)
  if h then
    T.near("B15: ledger: carry amount", h.pestCarryAmount, 7.5, 1e-6)
    T.eq("B15: ledger: carry group", h.pestCarryGroup, "potato")
    T.near("B15: ledger: carry till", h.pestCarryTill, 0.8, 1e-6)
    T.eq("B15: ledger: insecticide grant day and sowing day", tostring(h.insecticideGrantDay) .. "/" .. tostring(h.pestSowDay), "1201/1199")
  end

  -- An old save: pressure 20 on a bare field, no host state and no carry-over.
  local s4 = newSys()
  local old = newField(s4, 43, { pestPressure = 20, lastCrop = "POTATO" })
  W.paint(43, nil, 0, 0)
  W.day(s4, 43, old)
  T.eq("B15: old save, bare field: the level rule sets the pressure to 0", old.pestPressure, 0)
  T.near("B15: ...and makes a potato carry-over of 10", CARRY(s4, old), 10, 1e-9)
  -- An old save with a standing crop keeps the pressure.
  local s5 = newSys()
  local crop = newField(s5, 44, { pestPressure = 20, lastCrop = "WHEAT" })
  W.paint(44, "WHEAT", 1.0, 0)
  W.day(s5, 44, crop)
  T.ok("B15: old save, standing wheat: the pressure is kept (and grows)", crop.pestPressure >= 20)
end

-- ── B16: what a client reads ────────────────────────────────────────────────
-- (the stream round trips run in network_events_roundtrip_test.lua and
-- networksync_roundtrip_test.lua; here the server's getFieldInfo and a client field)
do
  local s = newSys()
  local f = newField(s, 45, { pestCarryAmount = 10, pestCarryGroup = "maize", pestCarryTill = 0.6 })
  s.getFieldInfo = nil   -- the real getFieldInfo
  local ok, info = pcall(s.getFieldInfo, s, 45)
  T.ok("B16: getFieldInfo runs (" .. tostring(ok and "ok" or info) .. ")", ok and type(info) == "table")
  if ok and type(info) == "table" then
    T.near("B16: getFieldInfo gives pestCarry = amount x till", info.pestCarry, 6, 1e-9)
    T.eq("B16: getFieldInfo gives pestCarryGroup", info.pestCarryGroup, "maize")
  end
  local client = { pestCarry = 6, pestCarryGroup = "maize" }
  T.near("B16: a client field (synced value only) reads the synced value", CARRY(s, client), 6, 1e-9)
end

-- ── SF-19 spatial spread: no pest origin or spread without a host ────────────
local function spreadField(hostLive)
  local a = { pestPressure = 30, diseasePressure = 0, gx = 0, gz = 0 }
  local b = { pestPressure = 0, diseasePressure = 0, gx = 1, gz = 0 }
  return { hostLive = hostLive, pestPressure = 30, _prevPest = 30, diseasePressure = 0,
           zoneData = { [SpatialPressures:keyAt(5, 5)] = a,
                        [SpatialPressures:keyAt(5 + SoilConstants.ZONE.CELL_SIZE, 5)] = b } }, b
end
do
  local g, c = spreadField(true)
  g.hostCrop = "grass"
  SpatialPressures:run(nil, 48, g, 1, nil, nil)
  T.eq("SP: under grass, a pest cell does not spread", c.pestPressure, 0)
end
do
  local f, b = spreadField(false)
  SpatialPressures:run(nil, 46, f, 1, nil, nil)
  T.eq("SP: with no host stored, a pest cell does not spread to its neighbour", b.pestPressure, 0)
  local g, c = spreadField(true)
  SpatialPressures:run(nil, 47, g, 1, nil, nil)
  T.ok("SP: with a host stored, it spreads (control)", c.pestPressure > 0)
end

HW.restore()
T.summary()
