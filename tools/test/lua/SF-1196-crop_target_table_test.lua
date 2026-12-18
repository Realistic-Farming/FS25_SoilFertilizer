-- SF-1196-crop_target_table_test.lua
--
-- #1196, the target table: seven soil targets move to the values the extension
-- guides support (maintainer's answer on #1196, 2026-12-06). On screen (ppm, the HUD
-- scale PPM_DISPLAY): potato K 320 to 200; sugar beet K 340 to 160, P 33 to 24 and
-- N 195 to 165; soybean, pea and bean K 220 / 200 / 200 to 160. Each changed `min` is the
-- wheat row's, except potato K (35, 15 under its opt). No other row and no other value changes. The yield rule is not part of
-- this change.
--
-- Before the change (development at 9b36da8c) every row read the old values, so the
-- R and A to H rows below fail there.
--
-- Groups:
--   R   the rows of CROP_NUTRIENT_TARGETS: the seven new values, their `min`, the
--       ppm on screen; every other row and value as on development
--   A   the AUTO windows (TA.cropKeyForDesc, C.cropWindows, TA.carrierBounds), what a
--       target pass doses to: PEA reads the peas row, GREENBEAN the beans row
--   G   getCropNutrientRelationship (SeasonalCropStress, DairyCore): a FIELD_REPORT of a
--       standing crop carries the new upper edge; potato at K 50 points is IDEAL
--   F   getFieldInfo().cropTargets (HUD, field dialog, FarmTablet): the new rows for
--       potato, sugar beet and soybean
--   H   the treatment screen sizes the potash row of a potato field to the new target
--
--!load: tools/test/lua/SF-1196-world.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/ui/SoilTreatmentRates.lua

SoilLogger.info = function() end
SoilLogger.warning = function() end
SoilLogger.debug = function() end

local group = SF1196.group
local CT = SoilConstants.CROP_NUTRIENT_TARGETS
local PPM = SoilConstants.PPM_DISPLAY
local C = TargetNutrientCore
local TA = TargetApplication

-- The table on development 9b36da8c, every row, every value.
local OLD = {
  wheat      = { N = { 35, 55 }, P = { 25, 40 }, K = { 25, 40 } },
  barley     = { N = { 25, 45 }, P = { 20, 35 }, K = { 20, 35 } },
  maize      = { N = { 40, 60 }, P = { 25, 40 }, K = { 30, 45 } },
  canola     = { N = { 45, 65 }, P = { 30, 45 }, K = { 30, 45 } },
  soybean    = { N = { 15, 30 }, P = { 30, 50 }, K = { 35, 55 } },
  sunflower  = { N = { 35, 55 }, P = { 25, 40 }, K = { 35, 55 } },
  potato     = { N = { 45, 65 }, P = { 35, 55 }, K = { 60, 80 } },
  sugarbeet  = { N = { 45, 65 }, P = { 35, 55 }, K = { 65, 85 } },
  oat        = { N = { 25, 45 }, P = { 20, 35 }, K = { 20, 35 } },
  oats       = { N = { 25, 45 }, P = { 20, 35 }, K = { 20, 35 } },
  rye        = { N = { 25, 45 }, P = { 20, 35 }, K = { 20, 35 } },
  triticale  = { N = { 35, 55 }, P = { 25, 40 }, K = { 25, 40 } },
  sorghum    = { N = { 30, 50 }, P = { 20, 35 }, K = { 25, 40 } },
  peas       = { N = { 15, 30 }, P = { 25, 45 }, K = { 30, 50 } },
  beans      = { N = { 15, 30 }, P = { 25, 45 }, K = { 30, 50 } },
  luzerne    = { N = { 10, 20 }, P = { 25, 45 }, K = { 30, 50 } },
  clover     = { N = { 10, 20 }, P = { 25, 45 }, K = { 30, 50 } },
  default    = { N = { 30, 50 }, P = { 25, 40 }, K = { 20, 40 } },
}
-- The new values (min, opt) in points, and the opt on screen in ppm.
local NEW = {
  { "potato",    "K", 35, 50, 200 },
  { "sugarbeet", "N", 35, 55, 165 },
  { "sugarbeet", "P", 25, 40, 24 },
  { "sugarbeet", "K", 25, 40, 160 },
  { "soybean",   "K", 25, 40, 160 },
  { "peas",      "K", 25, 40, 160 },
  { "beans",     "K", 25, 40, 160 },
}
local CHANGED = {}
for _, r in ipairs(NEW) do CHANGED[r[1] .. "." .. r[2]] = r end

-- =====================================================================
-- R. The rows
-- =====================================================================
group("R", function()
  for i, r in ipairs(NEW) do
    local crop, n, mn, opt, ppm = r[1], r[2], r[3], r[4], r[5]
    local e = CT[crop] and CT[crop][n]
    T.eq(string.format("R%d %s %s opt %d points (was %d)", i, crop, n, opt, OLD[crop][n][2]),
         e and e.opt, opt)
    T.eq(string.format("R%d.min %s %s min %d points (was %d)", i, crop, n, mn, OLD[crop][n][1]),
         e and e.min, mn)
    T.near(string.format("R%d.ppm %s %s on screen %d ppm (was %g)", i, crop, n, ppm, OLD[crop][n][2] * PPM[n]),
           e and e.opt * PPM[n], ppm, 1e-9)
  end
  -- every other value as on development, and no row added or removed
  local diffs, count = {}, 0
  for crop, row in pairs(OLD) do
    for _, n in ipairs({ "N", "P", "K" }) do
      if not CHANGED[crop .. "." .. n] then
        local e = CT[crop] and CT[crop][n]
        if not (e and e.min == row[n][1] and e.opt == row[n][2]) then diffs[#diffs + 1] = crop .. "." .. n end
        count = count + 1
      end
    end
  end
  for crop in pairs(CT) do if OLD[crop] == nil then diffs[#diffs + 1] = "new row " .. crop end end
  T.eq("R8 the other " .. count .. " nutrient entries (min and opt) and the row list are unchanged", table.concat(diffs, ","), "")
  T.eq("R9 the pre-plant build window still reads the default row (P 40, K 40)",
       SoilConstants.SF73_BARE_BUILD.targets.P.opt .. "/" .. SoilConstants.SF73_BARE_BUILD.targets.K.opt, "40/40")
end)

-- =====================================================================
-- A. The AUTO windows: what a target pass doses to
-- =====================================================================
local STEP = 100 / 254
local function windowsFor(name)
  local d = g_fruitTypeManager:getFruitTypeByName(name)
  local key = TA:cropKeyForDesc(d)
  local wins = key and C.cropWindows(CT[key], TA.carrierBounds()) or nil
  return key, wins
end
group("A", function()
  local rows = {
    { "POTATO",    "potato",    "K", 50 },
    { "SUGARBEET", "sugarbeet", "N", 55 },
    { "SUGARBEET", "sugarbeet", "P", 40 },
    { "SUGARBEET", "sugarbeet", "K", 40 },
    { "SOYBEAN",   "soybean",   "K", 40 },
    { "PEA",       "peas",      "K", 40 },
    { "GREENBEAN", "beans",     "K", 40 },
  }
  for i, r in ipairs(rows) do
    local key, wins = windowsFor(r[1])
    local w = wins and wins[r[3]]
    T.eq(string.format("A%d %s reads the %s row", i, r[1], r[2]), key, r[2])
    T.near(string.format("A%d.u %s %s: AUTO's window tops out at %d points", i, r[1], r[3], r[4]),
           w and w.upper, r[4], 1e-9)
    T.near(string.format("A%d.l %s %s: and starts two map steps lower, %.2f", i, r[1], r[3], r[4] - 2 * STEP),
           w and w.lower, r[4] - 2 * STEP, 1e-9)
  end
  local _, wheat = windowsFor("WHEAT")
  T.near("A8 wheat K is unchanged at 40", wheat and wheat.K.upper, 40, 1e-9)
  local _, pot = windowsFor("POTATO")
  T.near("A9 potato N and P are unchanged (65, 55)", pot and (pot.N.upper * 100 + pot.P.upper), 6555, 1e-9)
end)

-- =====================================================================
-- G. getCropNutrientRelationship, the cross-mod read
-- =====================================================================
local function newManager(fields)
  SF1196.setFields(5)
  local ss = SF1196.newSys(fields)
  ss.targetApplication = TA.new(ss)
  g_SoilFertilityManager = { soilSystem = ss, settings = { replenishmentRate = 3 } }
  return ss
end
group("G", function()
  local ss = newManager({
    [1] = SF1196.field(60, 45, 50),
    [2] = SF1196.field(60, 45, 40),
    [3] = SF1196.field(60, 45, 40),
    [4] = SF1196.field(60, 45, 40),
    [5] = SF1196.field(55, 40, 40),
  })
  SF1196.setGround({})
  SF1196.plant(1, "POTATO", SF1196.growing("POTATO"))
  SF1196.plant(2, "SOYBEAN", SF1196.growing("SOYBEAN"))
  SF1196.plant(3, "PEA", SF1196.growing("PEA"))
  SF1196.plant(4, "GREENBEAN", SF1196.growing("GREENBEAN"))
  SF1196.plant(5, "SUGARBEET", SF1196.growing("SUGARBEET"))
  local rows = {
    { 1, "potato",    "K", 50, "IDEAL" },
    { 2, "soybean",   "K", 40, "IDEAL" },
    { 3, "peas",      "K", 40, "IDEAL" },
    { 4, "beans",     "K", 40, "IDEAL" },
    { 5, "sugarbeet", "N", 55, "IDEAL" },
    { 5, "sugarbeet", "P", 40, "IDEAL" },
    { 5, "sugarbeet", "K", 40, "IDEAL" },
  }
  for i, r in ipairs(rows) do
    local rel = ss:getCropNutrientRelationship(r[1])
    local x = rel and rel.nutrients and rel.nutrients[r[3]]
    T.eq(string.format("G%d field %d is a FIELD_REPORT of %s", i, r[1], r[2]),
         rel and (rel.scope .. "/" .. tostring(rel.cropKey)), "FIELD_REPORT/" .. r[2])
    T.near(string.format("G%d.u %s %s upper edge %d", i, r[2], r[3], r[4]), x and x.upper, r[4], 1e-9)
    T.eq(string.format("G%d.r %s at %s %d points is %s (development: BELOW)", i, r[2], r[3], r[4], r[5]),
         x and x.relationship, r[5])
  end
end)

-- =====================================================================
-- F. getFieldInfo().cropTargets: the HUD, the field dialog, FarmTablet
-- =====================================================================
group("F", function()
  local ss = newManager({
    [1] = SF1196.field(60, 45, 50),
    [2] = SF1196.field(60, 45, 40),
    [5] = SF1196.field(55, 40, 40),
  })
  SF1196.setGround({})
  SF1196.plant(1, "POTATO", SF1196.growing("POTATO"))
  SF1196.plant(2, "SOYBEAN", SF1196.growing("SOYBEAN"))
  SF1196.plant(5, "SUGARBEET", SF1196.growing("SUGARBEET"))
  local function ct(id) local info = ss:getFieldInfo(id); return info and info.cropTargets end
  local p, s, b = ct(1), ct(2), ct(5)
  T.eq("F1 potato targets on the HUD: N 65, P 55, K 50", p and (p.N.opt .. "/" .. p.P.opt .. "/" .. p.K.opt), "65/55/50")
  T.eq("F2 soybean: N 30, P 50, K 40", s and (s.N.opt .. "/" .. s.P.opt .. "/" .. s.K.opt), "30/50/40")
  T.eq("F3 sugar beet: N 55, P 40, K 40 (165, 24, 160 ppm)", b and (b.N.opt .. "/" .. b.P.opt .. "/" .. b.K.opt), "55/40/40")
end)

-- =====================================================================
-- H. The treatment screen
-- =====================================================================
group("H", function()
  local ss = newManager({ [1] = SF1196.field(70, 60, 30) })
  SF1196.setGround({})
  SF1196.plant(1, "POTATO", SF1196.growing("POTATO"))
  local rows = SoilTreatmentRates.buildPlanTableRows(1)
  local k
  for _, r in ipairs(rows) do if r.nutrient == "K" and not r.isAlternate then k = r end end
  local rr = SoilConstants.DIFFICULTY.REPLENISHMENT_MULTIPLIERS[3] or 1.0
  local want = SoilTreatmentRates.rateParts("POTASH", "K", 50 - 30, rr, 2.0)
  local old = SoilTreatmentRates.rateParts("POTASH", "K", 80 - 30, rr, 2.0)
  T.ok("H0 [reached] the screen lists a potash row for potato at K 30", k ~= nil)
  T.eq("H1 the potash row closes the gap to 50 points (20 points), not to 80 (" .. tostring(old and old.total) .. ")",
       k and k.total, want and want.total)
end)
