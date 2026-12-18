-- SF-A3-pest_growth_spray_spec_test.lua: an insecticide pass kills a share of the
-- field's own pest population at once and protects the crop for 10 real days
-- (spec SF-A3 pest growth, section 2 rule 11, section 7 rule 5; acceptance G7).
--
-- Before this change a pass subtracted points (INSECTICIDE_PRESSURE_REDUCTION 100 a full
-- pass, capped per day) and protected for 30 season-scaled days. Now the kill follows
-- the pass's covered share: own = own0 x (1 - kill x c) from the own value at the day's
-- first spray tick, natural enemies E = E0 x (1 - 0.8 c), and at 80% coverage the
-- residual is one third of a game month (insecticideMonthsLeft).
--
-- ENTRY-POINT BAR: every route group drives passes through the real sprayer hook into
-- the real soil system (MAINT-166-protection_sprayer_world.lua):
--   I  INSECTICIDE   applyFertilizer, pest branch
--   P  PESTICIDE     onInsecticideAppliedDirect
-- and the whole-field API onInsecticideApplied (no caller in this mod; kept for other
-- mods) is driven directly. A route reads the coverage its hook tracked on the previous
-- tick, so each pass ends with one tick over an already covered cell.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/maps/SoilValueMaps.lua, src/OrganicCertification.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/hooks/HookManager.lua, src/network/NetworkEvents.lua, tools/test/lua/MAINT-166-protection_sprayer_world.lua

local group = PSW.group
local PG = SoilConstants.PEST_GROWTH

--- The world's field 7 as a wheat crop at heading with an own population.
local function wheat(w, own, extra)
  local f = w:field()
  f.hostLive, f.hostCrop = true, "wheat"
  f.pestPressure, f.pestGeneralist, f.pestEnemies = own, 0, 1
  f.pestInjury, f.pestInjuryFruit = 0, "wheat"
  f.insecticideMonthsLeft = 0
  for k, v in pairs(extra or {}) do f[k] = v end
  return f
end

--- A full pass of 20 cells (0.008 ha field), then one tick over an already covered cell
--- so the route reads the last tick's coverage.
local function fullPass(w, liters)
  for i = 1, 20 do w:tick(liters or 0.05, w:cells(i, i)) end
  w:tick(0.001, w:cells(20, 20))
end

for _, r in ipairs({ { key = "I", product = "INSECTICIDE", what = "applyFertilizer" },
                     { key = "P", product = "PESTICIDE", what = "insecticide direct" } }) do
  local K = r.key
  group(K .. " " .. r.what, function()
    local w = PSW.new({ product = r.product, areaHa = 0.008 })
    local f = wheat(w, 40)
    fullPass(w)
    T.ok(K .. "0 [reached: the pass covered the field]", (f.sessionCoverageFraction or 0) >= 0.999)
    T.near(K .. "1 NAMED: a full pass at P 40 on wheat gives 4 at once (kill 0.9)", f.pestPressure, 4, 1e-6)
    T.near(K .. "2 NAMED: protection is 1/3 month", f.insecticideMonthsLeft, 1 / 3, 1e-12)
    T.near(K .. "3 NAMED: natural enemies x 0.2", f.pestEnemies, 0.2, 1e-9)
    fullPass(w)
    T.near(K .. "4 NAMED: a second pass the same day kills nothing more", f.pestPressure, 4, 1e-6)
    T.near(K .. "5 and costs no more natural enemies", f.pestEnemies, 0.2, 1e-9)
    PSW.restore()
  end)

  group(K .. " spot", function()
    local w = PSW.new({ product = r.product, areaHa = 0.008 })
    local f = wheat(w, 40)
    for i = 1, 5 do w:tick(0.05, w:cells(i, i)) end
    w:tick(0.001, w:cells(5, 5))
    -- PESTICIDE's own litres path adds a one-time share on the first tick (see
    -- SF-1030-protection_grant_spec_test), so its covered share is read, not assumed.
    local c = f.sessionCoverageFraction
    T.ok(K .. "6 [reached: a spot pass, about a quarter of the field (" .. c .. ")]", c > 0.2 and c < 0.35)
    if K == "I" then T.near(K .. "6b exactly a quarter on the cell-counted route", c, 0.25, 1e-6) end
    T.near(K .. "7 NAMED: a spot pass gives own x (1 - 0.9 c) (0.775 at 25%)", f.pestPressure, 40 * (1 - 0.9 * c), 1e-6)
    T.near(K .. "8 NAMED: and natural enemies x (1 - 0.8 c) (0.8 at 25%)", f.pestEnemies, 1 - 0.8 * c, 1e-9)
    T.eq(K .. "9 below 80% coverage there is no residual", f.insecticideMonthsLeft, 0)
    PSW.restore()
  end)

  group(K .. " generalist", function()
    local w = PSW.new({ product = r.product, areaHa = 0.008 })
    local f = wheat(w, 14, { pestGeneralist = 4 })      -- own 10, generalist 4
    fullPass(w)
    T.near(K .. "10 NAMED: the spray leaves the generalist part (1 + 4 = 5)", f.pestPressure, 5, 1e-6)
    PSW.restore()
  end)
end

-- Another product's coverage the same day is not the insecticide's share.
group("OP other product", function()
  local w = PSW.new({ product = "FERTILIZER", areaHa = 0.008 })
  local f = wheat(w, 40)
  for i = 1, 20 do w:tick(0.05, w:cells(i, i)) end
  T.ok("OP0 [reached: a full fertilizer pass]", (f.sessionCoverageFraction or 0) >= 0.999)
  w:setProduct("INSECTICIDE")
  for i = 1, 5 do w:tick(0.05, w:cells(i, i)) end
  w:tick(0.001, w:cells(5, 5))
  local c = f.sessionCoverageFraction
  T.ok("OP1 [reached: the insecticide session is a quarter of the field (" .. c .. ")]", c > 0.2 and c < 0.3)
  T.near("OP2 NAMED: the kill follows the insecticide's own quarter, not the fertilizer's full pass",
         f.pestPressure, 40 * (1 - 0.9 * c), 1e-6)
  PSW.restore()
end)

-- onInsecticideApplied: the whole-field API
group("A onInsecticideApplied", function()
  local w = PSW.new({ product = "INSECTICIDE", areaHa = 0.008 })
  local f = wheat(w, 40)
  f.sessionCoverageFraction = 1
  w.sys:onInsecticideApplied(7, 1.0)
  T.near("A1 NAMED: the whole-field API kills 90% of own at once", f.pestPressure, 4, 1e-9)
  T.near("A2 and protects for 1/3 month", f.insecticideMonthsLeft, 1 / 3, 1e-12)
  PSW.restore()
end)

-- The kill acts at once: the pressure is written by the route, not by the next pass.
group("N no daily pass between", function()
  local w = PSW.new({ product = "INSECTICIDE", areaHa = 0.008 })
  local f = wheat(w, 60)
  local passes = 0
  local real = w.sys._processOneDailyField
  w.sys._processOneDailyField = function(...) passes = passes + 1; return real(...) end
  fullPass(w)
  T.eq("N1 [reached: no daily pass ran]", passes, 0)
  T.near("N2 NAMED: the pressure fell during the pass (60 to 6)", f.pestPressure, 6, 1e-6)
  PSW.restore()
end)

-- A maize crop takes its own kill (0.6).
group("M maize kill", function()
  local w = PSW.new({ product = "INSECTICIDE", areaHa = 0.008 })
  local f = wheat(w, 50, { hostCrop = "maize", pestInjuryFruit = "maize" })
  fullPass(w)
  T.near("M1 the maize group's kill 0.6: 50 to 20", f.pestPressure, 20, 1e-6)
  PSW.restore()
end)

-- Pest setting off: nothing changes.
group("S setting off", function()
  local w = PSW.new({ product = "INSECTICIDE", areaHa = 0.008 })
  w.sys.settings.pestPressure = SettingsSchema.validate("pestPressure", false)
  local f = wheat(w, 40)
  fullPass(w)
  T.eq("S1 with the pest setting off a pass changes nothing", f.pestPressure, 40)
  T.eq("S2 and grants no residual", f.insecticideMonthsLeft, 0)
  PSW.restore()
end)

T.summary()
