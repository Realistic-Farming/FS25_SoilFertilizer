-- SF-1196-yield_crop_targets_test.lua
--
-- #1196: the nutrient yield penalty uses each crop's own N, P and K targets. A crop
-- loses no yield to a nutrient at or above the lower edge of the window AUTO fills
-- into: its CROP_NUTRIENT_TARGETS opt less two map steps (TargetNutrientCore.window,
-- a step being 100 / 254 on the 0-100 carrier layers). PEA reads the peas row,
-- GREENBEAN the beans row, a crop with no row the default row. The deficit stays the
-- average of N, P and K, times the crop tier, capped at 50 %.
--
-- The words that predict the cut follow the same thresholds (nutrientNeedLevels):
-- while a crop stands, a nutrient below its threshold is never "Good", counts as a
-- need and adds urgency. With no crop standing, P and K are judged on the default
-- row (what the pre-plant build aims at) and N keeps the fixed rule. A cut or
-- withered fruit (stubble) is no crop: lastCrop is never used.
--
-- Before the change (development at 9b36da8c) every crop was judged against one value,
-- OPTIMAL_THRESHOLD = 50, so wheat at P 40 and K 40 lost 13.3 % although the HUD and
-- AUTO call 40 its target, and potato K above 50 earned nothing.
--
-- Groups:
--   E   every arable row, every nutrient: at the lower edge no penalty, 1 point below one
--   W   the window AUTO fills to (its aim) gives no penalty; a patchy field's per-square
--       loss is recorded (accepted in the decision on #1196)
--   S   the numbers of #1196 ("The effect on balance") on both target tables: the table on
--       development and the table of #1208 (#1196's other PR). The group finds the table
--       that is loaded, so it holds whichever of the two PRs merges first
--   K   row lookup: PEA reads peas, GREENBEAN beans, an unknown crop default; tiers
--   X   the entry points agree on even soil: harvest, monitor, console, ZoneYield
--       baseline and capture
--   G   the grass and mower path keeps 50; a frozen harvest value is kept
--   V   the words: status, need flag, urgency (also the painted urgency layer), for a
--       standing crop, stubble, a withered crop, bare ground and a just-sown field
--   R   each advice screen: an N row or a short nutrient for potato at N 55
--
--!load: tools/test/lua/SF-1196-world.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/ViabilityMask.lua, src/integrations/OptionScalingResolver.lua, src/ZoneYield.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/settings/SoilSettingsGUI.lua, src/ui/SoilTreatmentRates.lua, src/ui/SoilTreatmentDialog.lua, src/ui/RfPdaSoilMerge.lua, src/ui/SoilFieldDetailDialog.lua
--!text: src/ui/SoilPDAScreen.lua, src/ui/SoilMapOverlay.lua, src/ui/SoilSprayerInfoPanel.lua, src/ui/SoilFieldDetailDialog.lua, src/ui/SoilHUD.lua, src/ui/RfPdaSoilPanel.lua

SoilLogger.info = function() end
SoilLogger.warning = function() end
SoilLogger.debug = function() end

local group = SF1196.group
local ys = SoilConstants.YIELD_SENSITIVITY
local CT = SoilConstants.CROP_NUTRIENT_TARGETS
local STEP = 100 / 254
local NUT = { "N", "P", "K" }

-- The rule by hand, from the constants: threshold = opt - 2 x step of the row read.
local ALIAS = { pea = "peas", greenbean = "beans", green_beans = "beans" }
local function rowOf(crop)
  local c = string.lower(crop)
  if CT[c] then return CT[c], c end
  if ALIAS[c] and CT[ALIAS[c]] then return CT[ALIAS[c]], ALIAS[c] end
  return CT.default, "default"
end
local function byHand(crop, n, p, k, table_)
  local c = string.lower(crop)
  local row, key = rowOf(c)
  if table_ then row = table_[key] or table_.default end
  local tier = ys.CROP_TIERS[c] or ys.CROP_TIERS[key] or ys.DEFAULT_TIER
  local function d(v, nut) local t = row[nut].opt - 2 * STEP; return math.max(0, t - v) / t end
  return math.min(0.50, (d(n, "N") + d(p, "P") + d(k, "K")) / 3 * ys.TIERS[tier].scale)
end
local function pen(crop, n, p, k)
  return (SF1196.newSys():_nutrientPenalty(crop, n, p, k))
end

-- =====================================================================
-- E. Every arable row: the lower edge is the threshold
-- =====================================================================
group("E", function()
  local i = 0
  local keys = {}
  for key in pairs(CT) do keys[#keys + 1] = key end
  table.sort(keys)
  for _, key in ipairs(keys) do
    if not ys.NON_CROP_NAMES[key] then
      for _, nut in ipairs(NUT) do
        i = i + 1
        local edge = CT[key][nut].opt - 2 * STEP
        local v = { N = 100, P = 100, K = 100 }
        v[nut] = edge
        local at = pen(key, v.N, v.P, v.K)
        v[nut] = edge - 1
        local below = pen(key, v.N, v.P, v.K)
        T.ok(string.format("E%d %s %s: no penalty at the lower edge %.2f (got %.4f), a penalty 1 point below (got %.4f)",
             i, key, nut, edge, at, below), at == 0 and below > 0)
      end
    end
  end
  -- the edge, not opt and not min
  T.ok("E.w wheat P 39.5 (between edge 39.21 and opt 40) loses nothing", pen("WHEAT", 100, 39.5, 100) == 0)
  T.ok("E.m wheat P 30 (above min 25) loses yield", pen("WHEAT", 100, 30, 100) > 0)
  -- development's rule cut wheat at P 40 and K 40 (13.3 %); this rule does not
  T.eq("E.d wheat at 55/40/40, the AUTO targets: no penalty (development: 13.3 %)", pen("WHEAT", 55, 40, 40), 0)
  T.ok("E.p potato at 50/50/80: N and P below its own edges cost yield (development: none)", pen("POTATO", 50, 50, 80) > 0.15)
end)

-- =====================================================================
-- W. The window AUTO fills to, and a patchy field
-- =====================================================================
group("W", function()
  local i = 0
  for key in pairs(CT) do
    if not ys.NON_CROP_NAMES[key] then
      i = i + 1
      local aim = {}
      for _, nut in ipairs(NUT) do aim[nut] = CT[key][nut].opt - STEP end   -- C.window aim
      T.eq(string.format("W%d %s at AUTO's aim (%.2f/%.2f/%.2f): no penalty", i, key, aim.N, aim.P, aim.K),
           pen(key, aim.N, aim.P, aim.K), 0)
    end
  end
  -- A seeded field AUTO filled to its aim keeps the seeded spread (about 6 N, 5 P and K,
  -- SoilFertilitySystem's seeding variation). Judged square by square (the usual path),
  -- the squares under the edge cost a little. Record it: wheat and potato.
  for _, crop in ipairs({ "WHEAT", "POTATO" }) do
    local row = rowOf(crop)
    local sum, n = 0, 0
    for a = -1, 1, 0.1 do
      for b = -1, 1, 0.1 do
        local N = row.N.opt - STEP + 6 * a
        local P = row.P.opt - STEP + 5 * b
        local K = row.K.opt - STEP + 5 * (a * b)
        sum = sum + pen(crop, N, P, K); n = n + 1
      end
    end
    local mean = sum / n
    T.ok(string.format("W.%s patchy field filled to aim, uniform spread N +-6, P and K +-5: mean per-square loss %.2f %% (accepted, recorded for the PR)",
         crop, mean * 100), mean > 0 and mean < 0.08)
  end
end)

-- =====================================================================
-- S. The numbers of #1196 ("The effect on balance"), percent, one decimal
-- =====================================================================
-- #1208 changes seven targets in five rows. Either PR can merge first, so this group
-- assumes neither table. It holds the five rows of both tables, finds the table that is
-- loaded (S0), checks the built helper against that table's column, and checks the rule
-- by hand against the other table's column.
local ROWS_DEV = {    -- development 9b36da8c
  potato    = { K = { min = 60, opt = 80 } },
  sugarbeet = { N = { min = 45, opt = 65 }, P = { min = 35, opt = 55 }, K = { min = 65, opt = 85 } },
  soybean   = { K = { min = 35, opt = 55 } },
  peas      = { K = { min = 30, opt = 50 } },
  beans     = { K = { min = 30, opt = 50 } },
}
local ROWS_1208 = {   -- #1208
  potato    = { K = { min = 35, opt = 50 } },
  sugarbeet = { N = { min = 35, opt = 55 }, P = { min = 25, opt = 40 }, K = { min = 25, opt = 40 } },
  soybean   = { K = { min = 25, opt = 40 } },
  peas      = { K = { min = 25, opt = 40 } },
  beans     = { K = { min = 25, opt = 40 } },
}
local function withRows(rows)
  local t = {}
  for key, v in pairs(CT) do t[key] = { N = v.N, P = v.P, K = v.K } end
  for key, r in pairs(rows) do if t[key] then for nut, w in pairs(r) do t[key][nut] = w end end end
  return t
end
local function isLoaded(rows)
  for key, r in pairs(rows) do for nut, w in pairs(r) do
    local got = CT[key] and CT[key][nut]
    if not got or got.min ~= w.min or got.opt ~= w.opt then return false end
  end end
  return true
end
local TABLE_DEV, TABLE_1208 = withRows(ROWS_DEV), withRows(ROWS_1208)
local LOADED = (isLoaded(ROWS_DEV) and "development") or (isLoaded(ROWS_1208) and "#1208") or nil
group("S", function()
  T.ok("S0 the loaded target table is development's or #1208's (else update ROWS_DEV and ROWS_1208): "
       .. tostring(LOADED), LOADED ~= nil)
  if LOADED == nil then return end   -- a third table: the checks below would only repeat S0
  -- The built helper reads the loaded table; the rule by hand reads the other one.
  local col, otherCol, otherTable, otherName = 2, 3, TABLE_1208, "#1208"
  if LOADED == "#1208" then col, otherCol, otherTable, otherName = 3, 2, TABLE_DEV, "development" end
  -- per soil: { development's rule (not checked), this rule on development's table,
  -- this rule on #1208's table }, for the soils 40/30/35, 50/50/50 and 65/50/50
  local SPEC = {
    { "wheat",     { 30.0, 20.2, 20.2 }, { 0, 2.6, 2.6 },  { 0, 0, 0 } },
    { "barley",    { 15.0, 3.6, 3.6 },   { 0, 0, 0 },      { 0, 0, 0 } },
    { "maize",     { 30.0, 25.6, 25.6 }, { 0, 5.2, 5.2 },  { 0, 0, 0 } },
    { "canola",    { 30.0, 30.2, 30.2 }, { 0, 7.4, 7.4 },  { 0, 0, 0 } },
    { "soybean",   { 46.7, 49.7, 33.2 }, { 0, 5.2, 0 },    { 0, 5.2, 0 } },
    { "sunflower", { 15.0, 14.2, 14.2 }, { 0, 2.6, 2.6 },  { 0, 1.3, 1.3 } },
    { "sorghum",   { 15.0, 7.0, 7.0 },   { 0, 0, 0 },      { 0, 0, 0 } },
    { "triticale", { 30.0, 20.2, 20.2 }, { 0, 2.6, 2.6 },  { 0, 0, 0 } },
    { "peas",      { 23.3, 20.3, 14.3 }, { 0, 0, 0 },      { 0, 0, 0 } },
    { "beans",     { 30.0, 20.3, 14.3 }, { 0, 0, 0 },      { 0, 0, 0 } },
    { "potato",    { 50.0, 50.0, 50.0 }, { 0, 44.5, 19.9 }, { 0, 29.8, 5.2 } },
    { "sugarbeet", { 50.0, 50.0, 40.3 }, { 0, 47.0, 5.2 }, { 0, 32.3, 0 } },
  }
  local SOILS = { { 40, 30, 35 }, { 50, 50, 50 }, { 65, 50, 50 } }
  -- The first value of each cell is not checked: the soybean and pea values include the
  -- N exemption of #1192, which this branch does not carry.
  local i = 0
  for _, r in ipairs(SPEC) do
    for s = 1, 3 do
      local n, p, k = SOILS[s][1], SOILS[s][2], SOILS[s][3]
      local cell = r[s + 1]
      i = i + 1
      local built = pen(r[1], n, p, k) * 100
      T.near(string.format("S%d %s at %d/%d/%d, the built helper, the loaded table (%s): %.1f %%",
             i, r[1], n, p, k, tostring(LOADED), cell[col]), built, cell[col], 0.051)
      local other = byHand(r[1], n, p, k, otherTable) * 100
      T.near(string.format("S%d.t %s at %d/%d/%d, the rule by hand, the other table (%s): %.1f %%",
             i, r[1], n, p, k, otherName, cell[otherCol]), other, cell[otherCol], 0.051)
    end
  end
  -- the hand rule and the built helper agree on the loaded table, every crop, many soils
  local worst = 0
  for key in pairs(CT) do
    if not ys.NON_CROP_NAMES[key] then
      for n = 0, 100, 7 do for p = 0, 100, 11 do for k = 0, 100, 13 do
        worst = math.max(worst, math.abs(pen(key, n, p, k) - byHand(key, n, p, k)))
      end end end
    end
  end
  T.ok(string.format("S.all the built helper equals the rule by hand on every row and soil (worst %.2e)", worst), worst < 1e-12)
end)

-- =====================================================================
-- K. Row lookup and tier
-- =====================================================================
group("K", function()
  local _, kPea = SoilFertilitySystem.cropTargetRow("PEA")
  local _, kGb = SoilFertilitySystem.cropTargetRow("GREENBEAN")
  local _, kCarrot = SoilFertilitySystem.cropTargetRow("CARROT")
  local _, kWheat = SoilFertilitySystem.cropTargetRow("Wheat")
  T.eq("K1 PEA reads the peas row", kPea, "peas")
  T.eq("K2 GREENBEAN reads the beans row", kGb, "beans")
  T.eq("K3 CARROT (no row) reads default", kCarrot, "default")
  T.eq("K4 any letter case: Wheat reads wheat", kWheat, "wheat")
  local th = SoilFertilitySystem.yieldThresholds("PEA")
  T.near("K5 PEA K threshold is the peas row's opt less two steps", th.K, CT.peas.K.opt - 2 * STEP, 1e-9)
  local _, tier = SF1196.newSys():_nutrientPenalty("PEA", 50, 50, 50)
  T.eq("K6 PEA takes the peas tier (moderate)", tier, ys.CROP_TIERS.peas)
  local _, tierP = SF1196.newSys():_nutrientPenalty("POTATO", 50, 50, 50)
  T.eq("K7 POTATO keeps its own tier (demanding)", tierP, "demanding")
  T.near("K8 CARROT judged on the default row", pen("CARROT", 30, 30, 30), byHand("default", 30, 30, 30), 1e-12)
  local thNone = SoilFertilitySystem.yieldThresholds(nil)
  T.eq("K9 no crop name keeps OPTIMAL_THRESHOLD on every nutrient", thNone.N .. "/" .. thNone.P .. "/" .. thNone.K, "50/50/50")
  -- a tier override is the forage path's (#1200 passes it from the swath mower): 50 stays
  local d = function(v) return math.max(0, 50 - v) / 50 end
  T.near("K10 a tier override keeps 50 on every nutrient, whatever the crop",
         SF1196.newSys():_nutrientPenalty("WHEAT", 45, 35, 35, "tolerant"), (d(45) + d(35) + d(35)) / 3 * ys.TIERS.tolerant.scale, 1e-12)
end)

-- =====================================================================
-- X. The entry points agree on even soil
-- =====================================================================
local FID_W, FID_P = 1, 2
local function entryWorld(n, p, k)
  SF1196.setFields(4)
  SF1196.setGround({})
  SF1196.plant(FID_W, "WHEAT", SF1196.growing("WHEAT"))
  SF1196.plant(FID_P, "POTATO", SF1196.growing("POTATO"))
  local sys = SF1196.newSys({ [FID_W] = SF1196.field(n, p, k), [FID_P] = SF1196.field(n, p, k) })
  sys.vmAvailable = function() return false end
  g_SoilFertilityManager = { soilSystem = sys, settings = sys.settings }
  return sys
end
group("X", function()
  for _, npk in ipairs({ { 55, 40, 40 }, { 40, 40, 40 }, { 50, 50, 50 }, { 40, 30, 35 }, { 80, 80, 90 } }) do
    local n, p, k = npk[1], npk[2], npk[3]
    for _, c in ipairs({ { FID_W, "WHEAT" }, { FID_P, "POTATO" } }) do
      local fid, crop = c[1], c[2]
      local tag = string.format("X %s %d/%d/%d", crop, n, p, k)
      local sys = entryWorld(n, p, k)
      local expect = 1 - byHand(crop, n, p, k)
      local idx = SF1196.IDX[crop]
      T.near(tag .. " harvest (computeYieldModifier, the fallback path)", sys:computeYieldModifier(fid, idx), expect, 1e-9)
      local info = sys:getFieldInfo(fid)
      T.eq(tag .. " monitor forecast (getFieldInfo.yieldEfficiency)", info and info.yieldEfficiency, math.floor(expect * 100 + 0.5))
      local out = SoilSettingsGUI.consoleCommandFieldForecast(SoilSettingsGUI.new(), tostring(fid))
      local pct = tonumber(tostring(out):match("Projected Yield Penalty: (%d+)%%"))
      T.eq(tag .. " console forecast (SoilFieldForecast)", pct, math.floor((1 - expect) * 100 + 0.5))
      local zy = ZoneYield.new({ soilSystem = sys })
      T.near(tag .. " ZoneYield baseline", zy:_baselineRaw(fid, idx), expect, 1e-9)
      local written
      local vm = {
        readValueAtWorld = function(_s, key)
          if key == "nitrogen" then return n elseif key == "phosphorus" then return p
          elseif key == "potassium" then return k elseif key == "yieldEfficiency" then return written end
        end,
        writeValueAtWorld = function(_s, key, _x, _z, v) if key == "yieldEfficiency" then written = v end end,
      }
      local job = { farmlandId = fid, baselines = {}, variationScale = 1.0, radius = 1 }
      T.eq(tag .. " [reached] ZoneYield capture wrote", zy:_writeRegion(job, { fruitTypeIndex = idx, cx = 1, cz = 1 }, vm), true)
      T.near(tag .. " ZoneYield capture, before its 0.70 limit, is the same rule", job.baselines[idx], expect, 1e-9)
    end
  end
end)

-- =====================================================================
-- G. Grass, mower and a frozen harvest
-- =====================================================================
group("G", function()
  local sys = entryWorld(40, 30, 35)
  local tol = ys.TIERS.tolerant.scale
  local d = function(v) return math.max(0, 50 - v) / 50 end
  local want = 1 - math.min(0.5, (d(40) + d(30) + d(35)) / 3 * tol)
  T.near("G1 the mower forage factor keeps 50 on every nutrient (tolerant tier)", sys:computeMowerYieldModifier(FID_W), want, 1e-9)
  T.near("G2 grass: no nutrient penalty in the yield helper", sys:_yieldModifierFromNutrients({ organicMatter = 4.0 }, "GRASS", 0, 0, 0, nil), 1.0, 1e-12)
  local f = sys.fieldData[FID_W]
  f.frozenYieldModifier, f.frozenYieldFruitType = 0.777, SF1196.IDX.WHEAT
  T.eq("G3 a frozen harvest value (an old save mid-harvest) is kept", sys:computeYieldModifier(FID_W, SF1196.IDX.WHEAT), 0.777)
end)

-- =====================================================================
-- V. The words
-- =====================================================================
local function wordsWorld(crop, state, n, p, k, over)
  SF1196.setFields(4)
  SF1196.setGround({})
  if crop then SF1196.plant(1, crop, state) end
  local sys = SF1196.newSys({ [1] = SF1196.field(n, p, k, over) })
  sys.vmAvailable = function() return false end
  sys._vmShownDiseasePressure = function() return 0 end
  g_SoilFertilityManager = { soilSystem = sys, settings = sys.settings }
  return sys, sys:getFieldInfo(1)
end
group("V", function()
  -- a standing wheat crop at N 52: under its edge 54.21, so it loses yield: never Good
  local sys, info = wordsWorld("WHEAT", SF1196.growing("WHEAT"), 52, 45, 45)
  T.ok("V0 [reached] wheat at N 52 loses yield (the rule by hand)", byHand("WHEAT", 52, 45, 45) > 0)
  T.eq("V1 standing wheat, N 52: N is not Good (development: Good)", info.nitrogen.status, "Fair")
  T.eq("V2 standing wheat, N 52: the field needs fertilization (development: no)", info.needsFertilization, true)
  local u = sys:getFieldUrgency(1)
  T.ok(string.format("V3 standing wheat, N 52: urgency above 0 (%.3f)", u), u > 0)
  local vu = sys:_vmComputeUrgency(sys.fieldData[1], 1)
  T.near("V4 the painted urgency layer equals getFieldUrgency", vu, u, 1e-9)
  -- at its thresholds: Good, no need from N/P/K, urgency 0
  local sys2, info2 = wordsWorld("WHEAT", SF1196.growing("WHEAT"), 54.3, 39.3, 39.3)
  T.eq("V5 standing wheat at its edges: N, P, K Good", info2.nitrogen.status .. info2.phosphorus.status .. info2.potassium.status, "GoodGoodGood")
  T.eq("V6 standing wheat at its edges: no need", info2.needsFertilization, false)
  T.near("V7 standing wheat at its edges: N/P/K add no urgency", sys2:getFieldUrgency(1), 0, 1e-9)
  -- potato standing at K 45: under its K edge on both tables (79.21 on development's, 49.21 on #1208's)
  local sys3, info3 = wordsWorld("POTATO", SF1196.growing("POTATO"), 70, 60, 45)
  T.eq("V8 standing potato, K 45: K Fair, need", info3.potassium.status .. tostring(info3.needsFertilization), "Fairtrue")
  local u3 = sys3:getFieldUrgency(1)
  T.ok("V9 standing potato, K 45: urgency above 0, also on the painted layer",
       sys3:getFieldUrgency(1) > 0 and sys3:_vmComputeUrgency(sys3.fieldData[1], 1) > 0)
  -- potato stubble (a cut potato fruit) at K 45: judged on the default row, not potato K
  local sys4, info4 = wordsWorld("POTATO", SF1196.cut("POTATO"), 70, 60, 45, { lastCrop = "POTATO" })
  T.eq("V10 potato stubble, K 45: K Good (the default row's edge 39.21), not potato K", info4.potassium.status, "Good")
  T.eq("V11 potato stubble, K 45: no need", info4.needsFertilization, false)
  T.near("V12 potato stubble: the painted urgency equals getFieldUrgency", sys4:_vmComputeUrgency(sys4.fieldData[1], 1), sys4:getFieldUrgency(1), 1e-9)
  T.ok(string.format("V12.k potato stubble has a lower urgency than standing potato on the same soil (%.2f < %.2f)", sys4:getFieldUrgency(1), u3),
       sys4:getFieldUrgency(1) < u3)
  T.eq("V13 potato stubble: the need levels name no crop", (info4.needLevels or {}).crop, nil)
  -- a withered potato is no crop either
  local _, info5 = wordsWorld("POTATO", SF1196.withered("POTATO"), 70, 60, 45)
  T.eq("V14 withered potato, K 45: K Good on the default row", info5.potassium.status, "Good")
  -- bare ground with no plan: P and K on the default row; N keeps the fixed rule
  local _, info6 = wordsWorld(nil, 0, 45, 38, 45)
  T.eq("V15 bare ground, P 38: P below the default edge 39.21 is a need", info6.phosphorus.status .. tostring(info6.needsFertilization), "Fairtrue")
  local _, info7 = wordsWorld(nil, 0, 45, 45, 45)
  T.eq("V16 bare ground, N 45: N keeps the fixed rule (Fair below 50, no need above 30)",
       info7.nitrogen.status .. tostring(info7.needsFertilization), "Fairfalse")
  -- just sown: the centre carries no fruit yet, sownCrop stands
  local _, info8 = wordsWorld(nil, 0, 70, 60, 45, { sownCrop = "POTATO" })
  T.eq("V17 just-sown potato (sownCrop), K 45: judged on potato", tostring((info8.needLevels or {}).crop) .. "/" .. info8.potassium.status, "POTATO/Fair")
  -- growth state 0 of a known fruit is not a standing crop
  local _, info9 = wordsWorld("POTATO", 0, 70, 60, 45)
  T.eq("V18 a fruit index at growth state 0 is not a standing crop", (info9.needLevels or {}).crop, nil)
  -- grass keeps the fixed rules
  local _, info10 = wordsWorld("GRASS", 2, 45, 30, 30)
  T.eq("V19 grass: no need level", tostring((info10.needLevels or {}).N) .. tostring((info10.needLevels or {}).P), "nilnil")
  -- a field AUTO filled to its aim (opt less one step: 54.61/39.61/39.61) reads under 40 on
  -- screen; no screen may advise it (the shown value is rounded down, the level is not)
  local aim = { 55 - STEP, 40 - STEP, 40 - STEP }
  local sysA, infoA = wordsWorld("WHEAT", SF1196.growing("WHEAT"), aim[1], aim[2], aim[3])
  local rowsA = SoilTreatmentRates.buildPlanTableRows(1)
  local npk = {}
  for _, r in ipairs(rowsA) do if r.nutrient == "N" or r.nutrient == "P" or r.nutrient == "K" then npk[#npk + 1] = r.nutrient end end
  T.eq("V21 wheat at AUTO's aim (shown P 39): no N, P or K treatment row", table.concat(npk, ","), "")
  T.near("V22 wheat at AUTO's aim: N/P/K add no urgency", sysA:getFieldUrgency(1), 0, 1e-9)
  local rxA = SoilTreatmentDialog.buildPrescription(1)
  T.eq("V23 wheat at AUTO's aim: the treatment dialog says OK for P", rxA and rxA.p and rxA.p.text, "OK")
  T.eq("V24 wheat at AUTO's aim: status Good, no need", infoA.phosphorus.status .. tostring(infoA.needsFertilization), "Goodfalse")
  -- a merged PDA block of two wheat fields at AUTO's aim: Good, as each alone
  local mergedA = RfPdaSoilMerge.aggregateInfo({ infoA, infoA })
  T.eq("V25 merged block of two wheat fields at AUTO's aim: P Good (rounding must not judge it)", mergedA.phosphorus.status, "Good")
  -- barley stubble at P 37: a need on the default row, sized to the default target (40),
  -- not to barley's 35 (a row with no amount)
  local _, infoB = wordsWorld("BARLEY", SF1196.cut("BARLEY"), 60, 37, 45, { lastCrop = "BARLEY" })
  local pRow
  for _, r in ipairs(SoilTreatmentRates.buildPlanTableRows(1)) do if r.nutrient == "P" and not r.isAlternate then pRow = r end end
  T.eq("V26 barley stubble, P 37: P is a need on the default row", infoB.phosphorus.status .. tostring(infoB.needsFertilization), "Fairtrue")
  T.ok("V26.r and the P row carries an amount (sized to the default row's 40, not barley's 35): " .. tostring(pRow and pRow.total),
       pRow ~= nil and pRow.total ~= nil and pRow.total ~= "")
  -- potato drilled into wheat stubble, the drill not yet at the centre
  local _, infoC = wordsWorld("WHEAT", SF1196.cut("WHEAT"), 70, 60, 45, { sownCrop = "POTATO", lastCrop = "WHEAT" })
  T.eq("V27 potato drilled into wheat stubble (centre still cut wheat): judged on potato",
       tostring((infoC.needLevels or {}).crop) .. "/" .. infoC.potassium.status, "POTATO/Fair")
  -- a withered crop whose sownCrop is the same crop is no crop
  local _, infoD = wordsWorld("POTATO", SF1196.withered("POTATO"), 70, 60, 45, { sownCrop = "POTATO" })
  T.eq("V28 withered potato with sownCrop POTATO: no crop", (infoD.needLevels or {}).crop, nil)
  -- bare ground: the N word does not depend on the last crop
  local _, infoE = wordsWorld(nil, 0, 32, 45, 45, { lastCrop = "SOYBEAN" })
  local _, infoF = wordsWorld(nil, 0, 32, 45, 45, { lastCrop = "WHEAT" })
  T.eq("V29 bare ground N 32: the same word after soybean and after wheat (no lastCrop)", infoE.nitrogen.status, infoF.nitrogen.status)
  -- the field detail dialog
  local dlg = setmetatable({ detailN = SF1196.widget("n"), detailNStatus = SF1196.widget("ns") }, { __index = SoilFieldDetailDialog })
  local _, infoG = wordsWorld("WHEAT", SF1196.growing("WHEAT"), 54.5, 45, 45)
  local lvG = infoG.needLevels or {}
  dlg:_setNutrient(dlg.detailN, dlg.detailNStatus, infoG.nitrogen.value, infoG.nitrogen.status, "%", infoG.cropTargets.N, lvG.N, infoG.nitrogen.exact)
  T.ok("V30 field detail dialog: standing wheat at N 54.5 (no yield loss) reads Good: " .. tostring(dlg.detailNStatus.text),
       tostring(dlg.detailNStatus.text):find("Good", 1, true) ~= nil)
  local src = (SOURCE_TEXT and SOURCE_TEXT["src/ui/SoilFieldDetailDialog.lua"]) or ""
  T.ok("V31 the dialog passes crop targets only while the crop stands (needLevels.crop)",
       src:find("(info.needLevels == nil or lv.crop ~= nil) and info.cropTargets or nil", 1, true) ~= nil)
  -- wheat drilled into its own stubble (a harvest clears sownCrop, so this is a new sowing)
  local _, infoH = wordsWorld("WHEAT", SF1196.cut("WHEAT"), 50, 45, 45, { sownCrop = "WHEAT", lastCrop = "WHEAT" })
  T.eq("V32 wheat drilled into wheat stubble: judged on wheat", tostring((infoH.needLevels or {}).crop) .. "/" .. infoH.nitrogen.status, "WHEAT/Fair")
  -- canola drilled into wheat stubble: one crop everywhere (targets, forecast, need levels)
  local _, infoI = wordsWorld("WHEAT", SF1196.cut("WHEAT"), 60, 45, 45, { sownCrop = "CANOLA", lastCrop = "WHEAT" })
  T.eq("V33 canola drilled into wheat stubble: cropTargets, lastCrop and the forecast are canola's",
       tostring(infoI.cropTargets == CT.canola) .. "/" .. tostring(infoI.lastCrop) .. "/" .. tostring(infoI.yieldEfficiency),
       "true/CANOLA/" .. tostring(math.floor((1 - byHand("CANOLA", 60, 45, 45)) * 100 + 0.5)))
  -- potato stubble: the monitor keeps the harvested crop's forecast (the field info box shows
  -- it on a cut crop, MAINT-192), from the same rule as the harvest
  local sysJ, infoJ = wordsWorld("POTATO", SF1196.cut("POTATO"), 70, 60, 45, { lastCrop = "POTATO" })
  T.eq("V34 potato stubble: the monitor shows the harvested crop's forecast from its own thresholds",
       infoJ.yieldEfficiency, math.floor((1 - byHand("POTATO", 70, 60, 45)) * 100 + 0.5))
  -- a frozen harvest value still shows on the cut part of the field
  sysJ.fieldData[1].frozenYieldModifier, sysJ.fieldData[1].frozenYieldFruitType = 0.9, SF1196.IDX.POTATO
  T.eq("V36 mid-harvest (frozen value, centre cut): the monitor shows the frozen value", sysJ:getFieldInfo(1).yieldEfficiency, 90)
  -- the field detail dialog shows getFieldInfo's word: standing wheat at N 32 is Fair (Poor under 30)
  local _, infoK = wordsWorld("WHEAT", SF1196.growing("WHEAT"), 32, 45, 45)
  local dlgK = setmetatable({ detailN = SF1196.widget("n"), detailNStatus = SF1196.widget("ns") }, { __index = SoilFieldDetailDialog })
  dlgK:_setNutrient(dlgK.detailN, dlgK.detailNStatus, infoK.nitrogen.value, infoK.nitrogen.status, "%", infoK.cropTargets.N, infoK.needLevels.N, infoK.nitrogen.exact)
  T.ok("V37 field detail dialog: wheat N 32 reads Fair, as the other screens: " .. tostring(dlgK.detailNStatus.text),
       tostring(dlgK.detailNStatus.text):find("Fair", 1, true) ~= nil)
  local hud = (SOURCE_TEXT and SOURCE_TEXT["src/ui/SoilHUD.lua"]) or ""
  T.ok("V38 the HUD nutrient row shows getFieldInfo's word when need levels exist",
       hud:find("local ownWord = info ~= nil and info.needLevels ~= nil\n    if cropTarget and not ownWord then", 1, true) ~= nil)
  local pnl = (SOURCE_TEXT and SOURCE_TEXT["src/ui/RfPdaSoilPanel.lua"]) or ""
  T.ok("V39 the PDA manual plan targets use the row the plan sizes to",
       pnl:find("local ct = (info.needLevels and info.needLevels.targets) or info.cropTargets", 1, true) ~= nil)
  -- a fruit index at growth state 0 with a just-sown crop: the sown crop stands
  local _, infoL = wordsWorld("WHEAT", 0, 50, 45, 45, { sownCrop = "BARLEY" })
  T.eq("V40 fruit index at state 0, sownCrop BARLEY: judged on barley", tostring((infoL.needLevels or {}).crop), "BARLEY")
  -- a row without all three nutrients is not used (no error on the harvest path)
  CT.zzpartial = { N = { min = 30, opt = 50 } }
  local okP, thP = pcall(SoilFertilitySystem.yieldThresholds, "ZZPARTIAL")
  local _, keyP = SoilFertilitySystem.cropTargetRow("ZZPARTIAL")
  CT.zzpartial = nil
  T.ok("V41 a row with only N reads the default row, without an error (key " .. tostring(keyP) .. ")", okP and keyP == "default")
  -- the PEA row through getFieldInfo
  local _, info11 = wordsWorld("PEA", SF1196.growing("PEA"), 40, 50, 50)
  T.eq("V20 PEA shows the peas row on the HUD (cropTargets)", info11.cropTargets == CT.peas, true)
end)

-- =====================================================================
-- R. Each advice screen, potato at N 55 (its edge is 64.21: about 10 % loss)
-- =====================================================================
group("R", function()
  local sys, info = wordsWorld("POTATO", SF1196.growing("POTATO"), 55, 60, 85)
  T.ok(string.format("R0 [reached] potato at 55/60/85 loses %.1f %% (the rule by hand)", byHand("POTATO", 55, 60, 85) * 100), byHand("POTATO", 55, 60, 85) > 0.05)
  T.eq("R1 status word: N Fair (development: Good)", info.nitrogen.status, "Fair")
  local rows = SoilTreatmentRates.buildPlanTableRows(1)
  local nRow
  for _, r in ipairs(rows) do if r.nutrient == "N" then nRow = r end end
  T.ok("R2 treatment plan (PDA PRODUCTS, tablet): an N row (development: none)", nRow ~= nil)
  local rx = SoilTreatmentDialog.buildPrescription(1)
  T.ok("R3 treatment dialog: N is not 'OK' (development: OK)", rx ~= nil and rx.n ~= nil and rx.n.text ~= "sf_treat_action_ok" and rx.n.text ~= "OK")
  local merged = RfPdaSoilMerge.aggregateInfo({ info, info })
  T.eq("R4 merged PDA row: N Fair (development: Good)", merged.nitrogen.status, "Fair")
  local out = SoilSettingsGUI.consoleCommandFieldForecast(SoilSettingsGUI.new(), "1")
  T.ok("R5 console forecast recommends N", tostring(out):find("Apply Nitrogen", 1, true) ~= nil)
  -- screens whose rule is a local function: the source reads the need levels
  local function src(path) return (SOURCE_TEXT and SOURCE_TEXT[path]) or "" end
  local pda = src("src/ui/SoilPDAScreen.lua")
  local needs = pda:match("local function buildNeedsString%(info%)(.-)\nend\n") or ""
  T.ok("R6 PDA treatment list (buildNeedsString) reads info.needLevels", needs:find("info.needLevels", 1, true) ~= nil)
  local ov = src("src/ui/SoilMapOverlay.lua")
  local lim = ov:match("layerIdx == 6 then(.-)sf_map_limiting") or ""
  T.ok("R7 map overlay, limiting nutrient, reads info.needLevels", lim:find("info.needLevels", 1, true) ~= nil)
  local sp = src("src/ui/SoilSprayerInfoPanel.lua")
  T.ok("R8.e sprayer panel eases toward the unrounded value",
       sp:find("(raw.exact or raw.value or 0)", 1, true) ~= nil)
  T.ok("R8 sprayer panel colours and flags with the field's need levels",
       sp:find("statusColor(pKey, rawVal, info and info.needLevels)", 1, true) ~= nil
       and sp:find("targetFraction(pKey, maxVal, info and info.needLevels)", 1, true) ~= nil)
  T.ok("R9 [reached] the need levels carry potato's N edge", info.needLevels ~= nil and math.abs((info.needLevels.N or 0) - (CT.potato.N.opt - 2 * STEP)) < 1e-9)
end)
