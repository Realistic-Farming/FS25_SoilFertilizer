-- SF-1192-legume_yield_test.lua
--
-- #1192: a soybean or pea crop loses no yield to low soil N. The N deficit counts as
-- 0 in Soil's nutrient yield penalty; P and K count as for any crop of the same tier,
-- and the average stays over three nutrients. One formula, _nutrientPenalty, feeds
-- every path: the harvest (computeYieldModifier), ZoneYield's capture and baseline,
-- the monitor forecast (getFieldInfo.yieldEfficiency), the console forecast and the
-- swath mower's windrow factor.
--
-- Before the change (development at bafc47b0) the penalty averaged the N, P and K
-- deficits for every crop: soybean on its own target (N 30, P 50, K 55) lost 26.7 %.
--
-- Assumption T (see SF-1192-legume_world.lua): the threshold below which a nutrient
-- costs yield is read from the code under test, 50 on development, or each crop's
-- own threshold once #1209 (#1196) is in. Expected values come from the rule by hand
-- (SF1192.ruleByHand) with that threshold. The spec's fixed numbers (worked out
-- with 50) are checked only where the crop's thresholds are 50 (SF1192.isT50).
--
-- Groups:
--   P   the penalty table of the spec (section 4), every cell
--   E   soybean / pea / peas in any letter case: N from 0 to 100 changes nothing
--   W   pea and wheat at 50/30/35 lose the same (the three-nutrient average)
--   L   green bean, field beans, clover and wheat: unchanged
--   X   the entry points agree: harvest, monitor, console, ZoneYield baseline and capture
--   M   the mower hook, per converter: soybean or pea N counts 0 on every output; the
--       crop's own tier only for its grain windrow (SOYBEAN_CUT), the tolerant forage
--       tier for STRAW and anything else; wheat keeps today's tolerant share
--   Z   ZoneYield save marker: READY soybean and pea receipts reopen once (XML and
--       StateLedger); wheat and FROZEN_* receipts keep their status
--   F   a frozen soybean modifier (harvest in progress) is kept
--   O   main.lua loads NExempt after Constants and before every user
--!load: tools/test/lua/SF-1192-legume_world.lua, src/utils/Logger.lua, src/config/Constants.lua, src/NExempt.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/ViabilityMask.lua, src/integrations/OptionScalingResolver.lua, src/ZoneYield.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/hooks/HookManager.lua, src/settings/SoilSettingsGUI.lua
--!text: src/main.lua

SoilLogger.info = function() end
SoilLogger.warning = function() end
SoilLogger.debug = function() end

local group = SF1192.group
local ys = SoilConstants.YIELD_SENSITIVITY

local function pen(crop, n, p, k)
  local sys = SF1192.newSys()
  return (sys:_nutrientPenalty(crop, n, p, k))
end

-- The rule with N counted: every crop before this change, and every crop that is not
-- exempt after it (the "today" column), at the code's threshold (assumption T).
local function today(crop, n, p, k)
  return SF1192.ruleByHand(crop, n, p, k, true)
end
-- The built rule (A1) by hand: N deficit 0 for soybean, pea, peas; three-nutrient average.
local EXEMPT = { soybean = true, pea = true, peas = true }
local function a1(crop, n, p, k)
  return SF1192.ruleByHand(crop, n, p, k, not EXEMPT[string.lower(crop)])
end
-- The pre-existing yield helper's nutrient share (OM 4.0 is the healthy band: factor 1.0).
local function viaHelper(crop, n, p, k)
  return 1 - SF1192.newSys():_yieldModifierFromNutrients({ organicMatter = 4.0 }, crop, n, p, k, nil)
end
-- Decision 3 as written (average over P and K only), for the "as written" column.
local function asWritten(crop, n, p, k)
  return SF1192.ruleByHand(crop, n, p, k, false, nil, "pk")
end

-- =====================================================================
-- P. The spec's table (section 4), every cell
-- =====================================================================
group("P", function()
  T.ok("P0 constants the table assumes (cap 0.50, soybean demanding x2, pea moderate x1)",
       ys.MAX_PENALTY == 0.50 and ys.CROP_TIERS.soybean == "demanding" and ys.TIERS.demanding.scale == 2.0
       and select(2, SF1192.newSys():_nutrientPenalty("PEA", 50, 50, 50)) == "moderate"
       and ys.TIERS.moderate.scale == 1.0)
  T.eq("P0b OPTIMAL_THRESHOLD is 50 (the value the table was worked out with)", ys.OPTIMAL_THRESHOLD, 50)
  -- { crop, N, P, K, today, A1 (built), as written }
  local rows = {
    { "SOYBEAN", 40, 30, 35, 0.500, 0.4667, 0.500 },
    { "PEA",     40, 30, 35, 0.300, 0.2333, 0.350 },
    { "SOYBEAN", 30, 50, 55, 0.2667, 0.0,   0.0 },
    { "PEAS",    30, 45, 50, 0.1667, 0.0333, 0.050 },
    { "PEA",     50, 40, 40, 0.1333, 0.1333, 0.200 },
    { "SOYBEAN",  5, 50, 55, 0.500, 0.0,   0.0 },
    { "PEA",      5, 50, 55, 0.300, 0.0,   0.0 },
    { "SOYBEAN", 50, 30, 35, 0.4667, 0.4667, 0.500 },
    { "PEA",     50, 30, 35, 0.2333, 0.2333, 0.350 },
  }
  for i, r in ipairs(rows) do
    local tag = string.format("P%d %s %d/%d/%d", i, r[1], r[2], r[3], r[4])
    -- Every threshold: the code equals the rule by hand.
    local want = a1(r[1], r[2], r[3], r[4])
    T.near(tag .. " built, through the yield helper", viaHelper(r[1], r[2], r[3], r[4]), want, 1e-12)
    T.near(tag .. " built (A1: N deficit 0, three-nutrient average)", pen(r[1], r[2], r[3], r[4]), want, 1e-12)
    if r[2] < SF1192.yieldThresholds(r[1]).N then
      T.ok(tag .. " built is less than the rule with N counted", want < today(r[1], r[2], r[3], r[4]) or today(r[1], r[2], r[3], r[4]) == ys.MAX_PENALTY)
    end
    -- Assumption T50 only: the spec's fixed numbers.
    if SF1192.isT50(r[1]) then
      T.near(tag .. " [T50] today (pre-change formula)", today(r[1], r[2], r[3], r[4]), r[5], 1e-4)
      T.near(tag .. " [T50] built is the spec's value", pen(r[1], r[2], r[3], r[4]), r[6], 1e-4)
      T.near(tag .. " [T50] as written (P and K only)", asWritten(r[1], r[2], r[3], r[4]), r[7], 1e-4)
    end
  end
end)

-- =====================================================================
-- E. Every exempt name, any letter case, N 0..100: one penalty
-- =====================================================================
group("E", function()
  for _, name in ipairs({ "soybean", "SOYBEAN", "Soybean", "pea", "PEA", "peas", "PEAS" }) do
    local base = pen(name, 50, 30, 35)
    local same = true
    for n = 0, 100, 5 do
      if math.abs(pen(name, n, 30, 35) - base) > 1e-12 then same = false end
    end
    T.ok("E " .. name .. ": N 0..100 at P 30, K 35 gives one penalty", same)
    local sameH = true
    local baseH = viaHelper(name, 50, 30, 35)
    for n = 0, 100, 5 do
      if math.abs(viaHelper(name, n, 30, 35) - baseH) > 1e-12 then sameH = false end
    end
    T.ok("E " .. name .. ": the same through the yield helper", sameH)
  end
  local soyN = SF1192.yieldThresholds("SOYBEAN").N
  T.near("E soybean at N 0 equals soybean with N at its threshold", pen("SOYBEAN", 0, 30, 35), today("SOYBEAN", soyN, 30, 35), 1e-12)
end)

-- =====================================================================
-- W. Pea at 50/30/35 equals wheat at 50/30/35
-- =====================================================================
group("W", function()
  -- Pea and wheat are both moderate. Give wheat the same P and K deficits as pea
  -- (the same share of each crop's own threshold) and no N deficit: then the two must
  -- lose the same, whatever the thresholds are. With assumption T50 that is simply
  -- pea 0/30/35 against wheat 50/30/35, as the spec states it.
  local thPea, thWheat = SF1192.yieldThresholds("PEA"), SF1192.yieldThresholds("WHEAT")
  local _, peaTier = SF1192.newSys():_nutrientPenalty("PEA", 50, 50, 50)
  local _, wheatTier = SF1192.newSys():_nutrientPenalty("WHEAT", 50, 50, 50)
  T.eq("W0 [reached] pea and wheat have one tier", peaTier, wheatTier)
  local wP, wK = thWheat.P * 30 / thPea.P, thWheat.K * 35 / thPea.K
  local wheatSame = pen("WHEAT", thWheat.N, wP, wK)
  T.near("W0b pea 0/30/35 equals wheat with the same P and K deficits, through the yield helper",
         viaHelper("PEA", 0, 30, 35), viaHelper("WHEAT", thWheat.N, wP, wK), 1e-12)
  T.near("W1 pea at its N threshold equals wheat with the same P and K deficits", pen("PEA", thPea.N, 30, 35), wheatSame, 1e-12)
  T.near("W3 pea 0/30/35 equals wheat with the same P and K deficits (N does not count)", pen("PEA", 0, 30, 35), wheatSame, 1e-12)
  T.ok("W4 the average is over three nutrients, not P and K only", math.abs(pen("PEA", 0, 30, 35) - asWritten("PEA", 0, 30, 35)) > 0.01)
  if SF1192.isT50("PEA") and SF1192.isT50("WHEAT") then
    T.near("W2 [T50] pea 50/30/35 equals wheat 50/30/35, 23.3 %", pen("PEA", 50, 30, 35), pen("WHEAT", 50, 30, 35), 1e-12)
    T.near("W2b [T50] the value is 23.3 %", pen("PEA", 50, 30, 35), 0.2333, 1e-4)
  end
end)

-- =====================================================================
-- L. Not exempt: green bean, field beans, clover, wheat keep today's values
-- =====================================================================
group("L", function()
  for _, name in ipairs({ "GREENBEAN", "BEANS", "CLOVER", "WHEAT", "LUZERNE", "ALFALFA" }) do
    T.near("L " .. name .. " 10/50/55 keeps today's penalty", pen(name, 10, 50, 55), today(name, 10, 50, 55), 1e-12)
    T.ok("L " .. name .. " low N still costs yield", pen(name, 10, 50, 55) > pen(name, 50, 50, 55))
  end
  local sys = SF1192.newSys()
  T.near("L clover stays a non-row crop in the yield modifier (no nutrient cut)",
         sys:_yieldModifierFromNutrients({ organicMatter = 4.0 }, "CLOVER", 0, 0, 0, nil), 1.0, 1e-12)
  T.near("L wheat 10/50/55 through the yield modifier",
         sys:_yieldModifierFromNutrients({ organicMatter = 4.0 }, "WHEAT", 10, 50, 55, nil), 1 - today("WHEAT", 10, 50, 55), 1e-12)
  if SF1192.isT50("WHEAT") then
    T.near("L [T50] that is 1 - 0.8/3", 1 - today("WHEAT", 10, 50, 55), 1 - 0.8 / 3, 1e-12)
  end
  T.ok("L N_EXEMPT_CROPS is exactly soybean, pea, peas", (function()
    local c = 0
    for k, v in pairs(SoilConstants.N_EXEMPT_CROPS) do c = c + 1 end
    return c == 3 and SoilConstants.N_EXEMPT_CROPS.soybean and SoilConstants.N_EXEMPT_CROPS.pea
      and SoilConstants.N_EXEMPT_CROPS.peas
  end)())
  T.eq("L NExempt: unknown fruit index is not exempt", NExempt.isExemptFruitIndex(99), false)
  T.eq("L NExempt: nil index is not exempt", NExempt.isExemptFruitIndex(nil), false)
  T.eq("L NExempt: FruitType.UNKNOWN is not exempt", NExempt.isExemptFruitIndex(FruitType.UNKNOWN), false)
  T.eq("L NExempt: soybean index is exempt", NExempt.isExemptFruitIndex(SF1192.SOYBEAN), true)
  T.eq("L NExempt: a non-string name is not exempt", NExempt.isExemptCropName(42), false)
end)

-- =====================================================================
-- X. The entry points agree on the same inputs
-- =====================================================================
local FID_SOY, FID_WHEAT = 11, 12
local function entryWorld(n, p, k)
  SF1192.setGround({
    { x0 = 0,   x1 = 100, z0 = 0, z1 = 100, fruit = SF1192.SOYBEAN, state = 5 },
    { x0 = 100, x1 = 200, z0 = 0, z1 = 100, fruit = SF1192.WHEAT,   state = 5 },
  })
  SF1192.setFields({ { id = FID_SOY, x = 50, z = 50 }, { id = FID_WHEAT, x = 150, z = 50 } })
  local sys = SF1192.newSys({ [FID_SOY] = SF1192.field(n, p, k), [FID_WHEAT] = SF1192.field(n, p, k) })
  sys.vmAvailable = function() return false end
  g_SoilFertilityManager = { soilSystem = sys, settings = sys.settings }
  return sys
end

group("X", function()
  for _, npk in ipairs({ { 5, 50, 55 }, { 50, 50, 55 }, { 40, 30, 35 }, { 10, 20, 20 } }) do
    local n, p, k = npk[1], npk[2], npk[3]
    local tag = string.format("X %d/%d/%d", n, p, k)
    local sys = entryWorld(n, p, k)
    local expect = 1 - a1("SOYBEAN", n, p, k)          -- OM 4.0 is the healthy band: factor 1.0

    local applied = sys:computeYieldModifier(FID_SOY, SF1192.SOYBEAN)
    T.near(tag .. " harvest (computeYieldModifier) is the soybean rule", applied, expect, 1e-9)

    local info = sys:getFieldInfo(FID_SOY)
    T.eq(tag .. " [reached] the monitor read the live soybean", info and string.upper(info.lastCrop or ""), "SOYBEAN")
    T.eq(tag .. " monitor forecast (getFieldInfo.yieldEfficiency)", info and info.yieldEfficiency, math.floor(expect * 100 + 0.5))

    local out = SoilSettingsGUI.consoleCommandFieldForecast(SoilSettingsGUI.new(), tostring(FID_SOY))
    local pct = tonumber(tostring(out):match("Projected Yield Penalty: (%d+)%%"))
    T.eq(tag .. " console forecast penalty", pct, math.floor((1 - expect) * 100 + 0.5))

    local zy = ZoneYield.new({ soilSystem = sys })
    T.near(tag .. " ZoneYield baseline", zy:_baselineRaw(FID_SOY, SF1192.SOYBEAN), expect, 1e-9)

    -- ZoneYield's per-region capture reads N/P/K at the region and runs the same helper.
    local written
    local vm = {
      readValueAtWorld = function(_s, key)
        if key == "nitrogen" then return n elseif key == "phosphorus" then return p
        elseif key == "potassium" then return k elseif key == "yieldEfficiency" then return written end
      end,
      writeValueAtWorld = function(_s, key, _x, _z, v) if key == "yieldEfficiency" then written = v end end,
    }
    local job = { farmlandId = FID_SOY, baselines = {}, variationScale = 1.0, radius = 1 }
    local ok = zy:_writeRegion(job, { fruitTypeIndex = SF1192.SOYBEAN, cx = 1, cz = 1 }, vm)
    T.eq(tag .. " [reached] ZoneYield capture wrote", ok, true)
    T.near(tag .. " ZoneYield capture: local equals baseline, so the captured percent is 100",
           written, ZoneYield.capturedScalar(expect, expect, 1.0) * 100, 1e-9)
    T.near(tag .. " ZoneYield capture baseline is the soybean rule", job.baselines[SF1192.SOYBEAN], expect, 1e-9)

    -- Wheat on the same soil keeps the N term on every path.
    local wexp = 1 - today("WHEAT", n, p, k)
    T.near(tag .. " wheat harvest keeps the N term", sys:computeYieldModifier(FID_WHEAT, SF1192.WHEAT), wexp, 1e-9)
    local winfo = sys:getFieldInfo(FID_WHEAT)
    T.eq(tag .. " wheat monitor keeps the N term", winfo and winfo.yieldEfficiency, math.floor(wexp * 100 + 0.5))
  end
  -- The exempt soybean at N 5 and at N 50 give the same harvest scalar (AC 9 offline).
  local a = entryWorld(5, 50, 55):computeYieldModifier(FID_SOY, SF1192.SOYBEAN)
  local b = entryWorld(50, 50, 55):computeYieldModifier(FID_SOY, SF1192.SOYBEAN)
  T.near("X soybean harvest scalar at N 5 equals N 50 (P 50, K 55)", a, b, 1e-12)
end)

-- =====================================================================
-- M. The swath mower hook, per converter
-- =====================================================================
group("M", function()
  local savedMower, savedUtils, savedFTM = Mower, Utils, g_fillTypeManager
  Utils = Utils or {}
  -- Utils.appendedFunction: call the old function, then the new one, same arguments.
  Utils.appendedFunction = function(old, new)
    return function(...) old(...); return new(...) end
  end
  Mower = {
    onStartWorkAreaProcessing = function() end,
    onEndWorkAreaProcessing = function() end,
  }
  -- Fill types by index, as FillTypeManager:getFillTypeNameByIndex returns them
  -- (indexToName, upper case: FillTypeManager.md :581). The converter data carries
  -- its output as fillTypeIndex (Mower.md :1252, :1268).
  local FT = { STRAW = 11, SOYBEAN_CUT = 12, WHEAT_CUT = 13, CHAFF = 14, PEA_CUT = 15, GRASS_WINDROW = 16 }
  local ftName = {}
  for n, i in pairs(FT) do ftName[i] = n end
  g_fillTypeManager = {
    getFillTypeNameByIndex = function(_self, index) return ftName[index] end,
  }

  local sys = entryWorld(10, 30, 35)
  sys.fieldData[FID_SOY].organicMatter = 4.0
  g_SoilFertilityManager.settings = { enabled = true, nutrientCycles = true }
  local hm = setmetatable({ hooks = {} }, { __index = HookManager })
  hm.register = function() end
  hm.getFieldIdAtWorldPosition = function() return FID_SOY end
  T.eq("M0 [reached] the mower yield hook installed", hm:installMowerYieldHook(), true)

  local savedWT = getWorldTranslation
  getWorldTranslation = function(node) return node.x, 0, node.z end
  -- One mower per converter table, as a mower vehicle names one converter (Mower.md :600-607).
  local function runMower(convs)
    local mower = { isServer = true, rootNode = { x = 50, z = 50 }, spec_mower = { fruitTypeConverters = convs } }
    Mower.onStartWorkAreaProcessing(mower, 16)
    return mower
  end
  -- The base game's MOWER converter: soybean and wheat to STRAW (maps_fruitTypes.xml :62, :66).
  local mSoyStraw, mWheatStraw = { conversionFactor = 1.0, fillTypeIndex = FT.STRAW }, { conversionFactor = 2.0, fillTypeIndex = FT.STRAW }
  local mowerBase = runMower({ [SF1192.SOYBEAN] = mSoyStraw, [SF1192.WHEAT] = mWheatStraw })
  -- The COMBINE_MOWER converter: soybean to SOYBEAN_CUT, wheat to WHEAT_CUT (:69, :73).
  local cSoyCut, cWheatCut = { conversionFactor = 1.0, fillTypeIndex = FT.SOYBEAN_CUT }, { conversionFactor = 2.0, fillTypeIndex = FT.WHEAT_CUT }
  local mowerCut = runMower({ [SF1192.SOYBEAN] = cSoyCut, [SF1192.WHEAT] = cWheatCut })
  getWorldTranslation = savedWT

  -- The forage path keeps OPTIMAL_THRESHOLD under both versions of assumption T
  -- (a tier override reads no crop row).
  local mt = SF1192.yieldThresholds("SOYBEAN", "tolerant")
  T.ok("M0b [reached] the forage path's threshold is 50", mt.N == 50 and mt.P == 50 and mt.K == 50)
  local d = function(v) return math.max(0, 50 - v) / 50 end
  local tolScale = ys.TIERS.tolerant.scale
  local tolN0    = 1 - math.min(0.5, ((0 + d(30) + d(35)) / 3) * tolScale)       -- N counted 0, tolerant
  local tolN     = 1 - math.min(0.5, ((d(10) + d(30) + d(35)) / 3) * tolScale)   -- today's forage path
  local soyShare = 1 - a1("SOYBEAN", 10, 30, 35)                                  -- demanding, N 0

  -- Soybean straw: N counts 0, the tolerant forage tier (user decision 2026-12-03).
  T.near("M1 soybean to STRAW: tolerant tier with N counted 0", mSoyStraw.conversionFactor, tolN0, 1e-9)
  T.near("M1b that factor is 0.8833", mSoyStraw.conversionFactor, 0.8833, 1e-4)
  T.ok("M1c soybean straw is not cut on the demanding tier", math.abs(mSoyStraw.conversionFactor - soyShare) > 0.1)
  -- Soybean grain windrow: the combine's share (demanding tier, N 0).
  T.near("M2 soybean to SOYBEAN_CUT takes the combine's share (demanding tier, N counted 0)", cSoyCut.conversionFactor, soyShare, 1e-9)
  if SF1192.isT50("SOYBEAN") then
    T.near("M2b [T50] that share is 0.5333", cSoyCut.conversionFactor, 1 - 0.4667, 1e-4)
  end
  T.near("M2c the SOYBEAN_CUT share equals the combine's harvest scalar on the same soil",
         cSoyCut.conversionFactor, sys:computeYieldModifier(FID_SOY, SF1192.SOYBEAN), 1e-9)
  -- Wheat keeps today's tolerant path with N counted, on both outputs.
  T.near("M3 wheat to STRAW keeps today's tolerant share (N counted)", mWheatStraw.conversionFactor, 2.0 * tolN, 1e-9)
  T.near("M3b wheat to WHEAT_CUT keeps today's tolerant share (N counted)", cWheatCut.conversionFactor, 2.0 * tolN, 1e-9)

  -- The modifier itself, by output.
  T.near("M4 no fruit keeps the tolerant tier with N counted", sys:computeMowerYieldModifier(FID_SOY), tolN, 1e-9)
  T.near("M4b soybean with no output is tolerant, N 0", sys:computeMowerYieldModifier(FID_SOY, SF1192.SOYBEAN), tolN0, 1e-9)
  T.near("M4c soybean to CHAFF (another output) is tolerant, N 0", sys:computeMowerYieldModifier(FID_SOY, SF1192.SOYBEAN, FT.CHAFF), tolN0, 1e-9)
  T.near("M4d soybean to GRASS_WINDROW is tolerant, N 0", sys:computeMowerYieldModifier(FID_SOY, SF1192.SOYBEAN, FT.GRASS_WINDROW), tolN0, 1e-9)
  T.near("M4e soybean to an unknown fill type index is tolerant, N 0", sys:computeMowerYieldModifier(FID_SOY, SF1192.SOYBEAN, 999), tolN0, 1e-9)
  T.near("M4f soybean to another crop's windrow (WHEAT_CUT) is tolerant, N 0", sys:computeMowerYieldModifier(FID_SOY, SF1192.SOYBEAN, FT.WHEAT_CUT), tolN0, 1e-9)
  -- Pea follows the same rule; its own tier is the default (moderate).
  local peaShare = 1 - a1("PEA", 10, 30, 35)
  T.near("M5 pea to STRAW is tolerant, N 0", sys:computeMowerYieldModifier(FID_SOY, SF1192.PEA, FT.STRAW), tolN0, 1e-9)
  T.near("M5b pea to PEA_CUT takes the pea's own tier, N 0", sys:computeMowerYieldModifier(FID_SOY, SF1192.PEA, FT.PEA_CUT), peaShare, 1e-9)
  -- N plays no part in soybean straw: N 5 and N 50 give one factor.
  local function soyStrawAt(n)
    local w = entryWorld(n, 50, 55); w.fieldData[FID_SOY].organicMatter = 4.0
    return w:computeMowerYieldModifier(FID_SOY, SF1192.SOYBEAN, FT.STRAW)
  end
  T.near("M6 soybean straw at N 5 equals N 50 (P 50, K 55)", soyStrawAt(5), soyStrawAt(50), 1e-12)
  T.near("M6b and both are 1.0 (P and K at or above the threshold)", soyStrawAt(5), 1.0, 1e-12)

  Mower.onEndWorkAreaProcessing(mowerBase, 16, true)
  Mower.onEndWorkAreaProcessing(mowerCut, 16, true)
  T.eq("M7 the end hook restores the pristine soybean straw factor", mSoyStraw.conversionFactor, 1.0)
  T.eq("M7b the end hook restores the pristine wheat straw factor", mWheatStraw.conversionFactor, 2.0)
  T.eq("M7c the end hook restores the pristine SOYBEAN_CUT factor", cSoyCut.conversionFactor, 1.0)
  T.eq("M7d the end hook restores the pristine WHEAT_CUT factor", cWheatCut.conversionFactor, 2.0)
  Mower, Utils, g_fillTypeManager = savedMower, savedUtils, savedFTM
end)

-- =====================================================================
-- Z. ZoneYield save marker and migration
-- =====================================================================
local function receiptsFixture(zy)
  local R = {}
  local function add(fruit, status, fp)
    local key = ZoneYield.receiptKey(7, fp, fruit)
    zy._receipts[key] = { farmlandId = 7, sourcePolygonFingerprint = fp, fruitTypeIndex = fruit, status = status,
                          captureGeneration = 1, planContentHash = "h", carrierOwnershipHash = "o",
                          polygonUnionFingerprint = "g", settingsFingerprint = "", fallbackScalar = 0.9, forageRoute = false }
    R[fp] = key
  end
  add(SF1192.SOYBEAN, ZoneYield.STATUS_READY, "a")
  add(SF1192.PEA, ZoneYield.STATUS_READY, "b")
  add(SF1192.PEAS, ZoneYield.STATUS_READY, "c")
  add(SF1192.WHEAT, ZoneYield.STATUS_READY, "d")
  add(SF1192.SOYBEAN, ZoneYield.STATUS_FROZEN_SPATIAL, "e")
  add(SF1192.PEA, ZoneYield.STATUS_FROZEN_FALLBACK, "f")
  add(SF1192.GREENBEAN, ZoneYield.STATUS_READY, "g")
  add(SF1192.SOYBEAN, ZoneYield.STATUS_PENDING, "h")
  return R
end
local function statuses(zy, R)
  local s = {}
  for fp, key in pairs(R) do s[fp] = zy._receipts[key] and zy._receipts[key].status end
  return s
end
local function checkMigrated(tag, s)
  T.eq(tag .. " READY soybean -> PENDING", s.a, ZoneYield.STATUS_PENDING)
  T.eq(tag .. " READY pea -> PENDING", s.b, ZoneYield.STATUS_PENDING)
  T.eq(tag .. " READY peas -> PENDING", s.c, ZoneYield.STATUS_PENDING)
  T.eq(tag .. " READY wheat kept", s.d, ZoneYield.STATUS_READY)
  T.eq(tag .. " FROZEN_SPATIAL soybean kept", s.e, ZoneYield.STATUS_FROZEN_SPATIAL)
  T.eq(tag .. " FROZEN_FALLBACK pea kept", s.f, ZoneYield.STATUS_FROZEN_FALLBACK)
  T.eq(tag .. " READY green bean kept", s.g, ZoneYield.STATUS_READY)
  T.eq(tag .. " PENDING soybean stays PENDING", s.h, ZoneYield.STATUS_PENDING)
end

group("Z", function()
  -- XML: a block saved without the marker (the pre-change save), then load.
  local src = ZoneYield.new({})
  src:initialize()
  local R = receiptsFixture(src)
  local xml = {}
  src:saveToXMLFile(xml, "soilData.zoneYield")
  T.eq("Z0 a save writes the marker", xml["soilData.zoneYield#legumeNExempt"], true)
  xml["soilData.zoneYield#legumeNExempt"] = nil            -- as a save from before the change

  local zy = ZoneYield.new({})
  zy:initialize()
  zy:loadFromXMLFile(xml, "soilData.zoneYield")
  checkMigrated("Z1 XML load without marker:", statuses(zy, R))

  -- Save again: the marker is present, and a second load changes nothing.
  local xml2 = {}
  zy:saveToXMLFile(xml2, "soilData.zoneYield")
  T.eq("Z2 the next save carries the marker", xml2["soilData.zoneYield#legumeNExempt"], true)
  -- put a READY soybean receipt into the marked file: a marked load must not reopen it
  local zyR = ZoneYield.new({}); zyR:initialize()
  local R3 = receiptsFixture(zyR)
  local xml3 = {}
  zyR:saveToXMLFile(xml3, "soilData.zoneYield")
  local zy3 = ZoneYield.new({}); zy3:initialize()
  zy3:loadFromXMLFile(xml3, "soilData.zoneYield")
  local s3 = statuses(zy3, R3)
  T.eq("Z3 a marked load keeps READY soybean READY", s3.a, ZoneYield.STATUS_READY)
  T.eq("Z3b a marked load keeps READY pea READY", s3.b, ZoneYield.STATUS_READY)

  -- StateLedger: the same rule on the table path.
  local zyL = ZoneYield.new({}); zyL:initialize()
  local RL = receiptsFixture(zyL)
  local tbl = zyL:getStateTable()
  T.eq("Z4 the StateLedger table carries the marker", tbl.legumeNExempt, true)
  tbl.legumeNExempt = nil
  local zyL2 = ZoneYield.new({}); zyL2:initialize()
  zyL2:applyStateTable(tbl)
  checkMigrated("Z5 StateLedger without marker:", statuses(zyL2, RL))
  local zyL3 = ZoneYield.new({}); zyL3:initialize()
  local RL3 = receiptsFixture(zyL3)
  local zyL4 = ZoneYield.new({}); zyL4:initialize()
  zyL4:applyStateTable(zyL3:getStateTable())
  T.eq("Z6 a marked StateLedger table keeps READY soybean READY", statuses(zyL4, RL3).a, ZoneYield.STATUS_READY)
end)

-- =====================================================================
-- F. A frozen soybean modifier (harvest in progress) is kept
-- =====================================================================
group("F", function()
  local sys = entryWorld(5, 50, 55)
  local f = sys.fieldData[FID_SOY]
  f.frozenYieldModifier, f.frozenYieldFruitType = 0.5, SF1192.SOYBEAN   -- frozen before the change
  T.eq("F1 the frozen soybean value is returned until the harvest ends", sys:computeYieldModifier(FID_SOY, SF1192.SOYBEAN), 0.5)
  local info = sys:getFieldInfo(FID_SOY)
  T.eq("F2 the monitor shows the frozen value during that harvest", info and info.yieldEfficiency, 50)
  f.frozenYieldModifier, f.frozenYieldFruitType = nil, nil             -- the harvest ended
  T.near("F3 the next harvest takes the new rule", sys:computeYieldModifier(FID_SOY, SF1192.SOYBEAN), 1.0, 1e-12)
end)

-- =====================================================================
-- O. main.lua load order
-- =====================================================================
group("O", function()
  local main = SOURCE_TEXT and SOURCE_TEXT["src/main.lua"]
  T.ok("O0 [reached] main.lua text is available", type(main) == "string")
  local function at(path) return main:find('source(modDirectory .. "' .. path .. '")', 1, true) end
  local nx = at("src/NExempt.lua")
  T.ok("O1 main.lua sources NExempt.lua", nx ~= nil)
  T.ok("O2 after Constants", nx ~= nil and nx > at("src/config/Constants.lua"))
  for _, user in ipairs({ "src/ZoneYield.lua",
                          "src/SoilFertilitySystem.lua", "src/hooks/HookManager.lua" }) do
    T.ok("O3 before " .. user, nx ~= nil and at(user) ~= nil and nx < at(user))
  end
end)
