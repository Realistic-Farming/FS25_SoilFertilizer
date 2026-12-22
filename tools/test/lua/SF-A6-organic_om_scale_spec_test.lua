-- SF-A6-organic_om_scale_spec_test.lua: manure, slurry, digestate, compost, biosolids,
-- chicken manure and manure pellets add organic matter (OM) by the carbon that stays in
-- the soil, on the scale the HUD shows (OM as % of the soil).
--
-- THE DEFECT. #695 set the target "compost (5,000 kg/ha) ~0.10-0.15 per pass" and the
-- rule "~10-15% of applied carbon stabilises in year one". The cut that closed it made
-- the coefficient 0.12, but the coefficient is per 1,000 kg, so a compost pass gave 0.60.
-- Manure, slurry and digestate were not changed (0.04, 0.03, 0.04 per 1,000 L): a manure
-- pass gave 0.56, three passes took a field from 3.5 to 5.0 (+5 % yield). One point is
-- 1 % SOM: 29.9 t SOM/ha in 0-23 cm. A 9.8 t manure pass carries 1.6 t OM, so 0.56
-- points (16.7 t SOM) is 10 times all the OM that the manure holds.
--
-- THE RULE (rule H). OM points per pass = t fresh x t C per t fresh x h / 17.4 (t C in
-- one point). h is the long-term humification coefficient (ICBM). The inputs are in
-- this file, apart from the source code, so the bar checks the code against the rule.
--
-- Groups:
--   A  each stored value is rule H, +-2 %, and the per-pass value is the agreed table, +-5 %
--   B  one full pass at 1.0x through the REAL applyFertilizer gives the per-pass value
--   C  no product adds more SOM than the OM it carries (the mass check)
--   D  every organic keeps OM > 0, so every classifier treats it as an organic, as before
--   E  the 4.0x step on the strongest settings gives at most 16x the 1.0x pass
--   F  the gain has no time term: the same litres at 1 and at 28 days a month
--   G  ten years on a ploughed field with chopped straw: no manure stays near 0,
--      35 t of manure a year (Broadbalk rate) gains +0.02 to +0.10 a year
--   H  the sprayer info panel shows the OM row for every organic (D6)
--   I  composting solid manure gives no more OM than spreading it
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/SprayerRateManager.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, src/CompostManager.lua, src/maps/SoilValueMaps.lua, src/ui/SoilHUD.lua, src/ui/SoilSprayerInfoPanel.lua
--!text: src/ui/SoilSprayerInfoPanel.lua

local PF  = SoilConstants.FERTILIZER_PROFILES
local BR  = SoilConstants.SPRAYER_RATE.BASE_RATES
local RRS = SoilConstants.DIFFICULTY.REPLENISHMENT_MULTIPLIERS
local TUNS = SoilConstants.TUNING.RATE_MULT

-- One OM point: 1 % SOM of 0-23 cm at 1.3 t/m3 = 2,990 t soil/ha; SOM = C x 1.72.
local T_SOM_PER_POINT = 2990 * 0.01
local T_C_PER_POINT   = T_SOM_PER_POINT / 1.72

-- name, kg/L (FS25 maps_fillTypes.xml; mod fillTypes.xml), dry?, t C per t fresh,
-- h, t OM per t fresh (mass check), agreed per-pass value (spec section 9, S1).
local ROWS = {
  { "MANURE",            0.70, false, 0.082, 0.245, 0.163, 0.0113 },
  { "LIQUIDMANURE",      0.90, false, 0.030, 0.18,  0.060, 0.0039 },
  { "DIGESTATE",         0.90, false, 0.025, 0.22,  0.040, 0.0040 },
  { "COMPOST",           0.60, true,  0.084, 0.43,  0.187, 0.0104 },
  { "BIOSOLIDS",         0.90, true,  0.075, 0.362, 0.150, 0.0070 },
  { "CHICKEN_MANURE",    0.65, true,  0.180, 0.14,  0.359, 0.0029 },
  { "PELLETIZED_MANURE", 0.75, true,  0.300, 0.14,  0.600, 0.0011 },
}

-- Fill types as the engine and the mod register them (massPerLiter is t/L).
local FT, BY_INDEX = {}, {}
for i, r in ipairs(ROWS) do
  local ft = { name = r[1], index = 70 + i, massPerLiter = r[2] / 1000 }
  FT[r[1]] = ft; BY_INDEX[ft.index] = ft
end
local savedFtm = g_fillTypeManager
g_fillTypeManager = {
  getFillTypeByIndex = function(_, i) return BY_INDEX[i] end,
  getFillTypeByName  = function(_, n) return FT[n] end,
}

-- Fresh tonnes in one full hectare at 1.0x, and the engine litres the tank drains for it.
local function tonnesPerPass(r) local v = BR[r[1]].value; return r[3] and v / 1000 or v * r[2] / 1000 end
local function litresPerPass(r) local v = BR[r[1]].value; return r[3] and v / r[2] or v end
local function ruleH(r) return tonnesPerPass(r) * r[4] * r[5] / T_C_PER_POINT end

local function newSys(rrIdx, tunIdx)
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.settings  = { enabled = true, replenishmentRate = rrIdx or 3, showNotifications = false,
                  tuningFertilizerEfficiency = tunIdx }
  s.fieldData = {}
  s.showNotification = function() end
  return s
end
local function newField(s, fid, areaHa, om)
  local f = { fieldArea = areaHa, _farmlandAreaConfirmed = true,
              sessionCoverageCells = { seeded = true },
              nitrogen = 50, phosphorus = 50, potassium = 50, organicMatter = om or 3.0, pH = 6.5 }
  s.fieldData[fid] = f
  return f
end
g_currentMission.time = 5000

local function passGain(r, litres, rrIdx, tunIdx, areaHa)
  local s = newSys(rrIdx, tunIdx); local f = newField(s, 1, areaHa or 1.0)
  local om0 = f.organicMatter
  s:applyFertilizer(1, FT[r[1]].index, litres, nil)
  return f.organicMatter - om0
end

-- =====================================================================
-- GROUP A: the stored values follow rule H and the agreed table.
-- =====================================================================
for _, r in ipairs(ROWS) do
  local name, om = r[1], PF[r[1]].OM
  local perPass = ruleH(r)
  local stored  = perPass / (BR[name].value / 1000)
  T.ok(string.format("A1 %s: stored OM %.6f is rule H %.6f per 1,000 %s, +-2 %%",
       name, om or -1, stored, r[3] and "kg" or "L"),
       type(om) == "number" and math.abs(om - stored) <= 0.02 * stored)
  T.ok(string.format("A2 %s: rule H per pass %.5f is the agreed %.4f, +-5 %%", name, perPass, r[7]),
       math.abs(perPass - r[7]) <= 0.05 * r[7])
end

-- =====================================================================
-- GROUP B: one full pass at 1.0x on 1 ha through the REAL applyFertilizer.
-- =====================================================================
for _, r in ipairs(ROWS) do
  local g = passGain(r, litresPerPass(r))
  T.ok(string.format("B1 %s: one pass at 1.0x adds %.5f OM (agreed %.4f, +-5 %%)", r[1], g, r[7]),
       math.abs(g - r[7]) <= 0.05 * r[7])
end
do
  -- The same litres on a 4 ha field give a quarter of the gain: the dose is per hectare.
  local r = ROWS[1]
  local g1 = passGain(r, litresPerPass(r), 3, nil, 1.0)
  local g4 = passGain(r, litresPerPass(r), 3, nil, 4.0)
  T.near("B2 MANURE: the same litres on 4 ha give a quarter of the gain", g4, g1 / 4, 1e-12)
end

-- =====================================================================
-- GROUP C: the mass check. A pass cannot add more SOM than the OM it carries.
-- =====================================================================
for _, r in ipairs(ROWS) do
  local g = passGain(r, litresPerPass(r))
  local somAdded   = g * T_SOM_PER_POINT
  local omCarried  = tonnesPerPass(r) * r[6]
  T.ok(string.format("C1 %s: SOM added %.3f t/ha <= OM carried %.3f t/ha", r[1], somAdded, omCarried),
       somAdded <= omCarried)
end

-- =====================================================================
-- GROUP D: OM stays above 0, so the classifiers treat each product as before.
-- isOMAmendment (applyFertilizer: OM not nil), the boom-point capture (HookManager:
-- OM not nil), TA.isBuildProduct (OM 0 counts as no OM) and the AUTO organic path
-- (OM > 0 and OM_PRIMARY_PRODUCTS).
-- =====================================================================
for _, r in ipairs(ROWS) do
  local p = PF[r[1]]
  T.ok("D1 " .. r[1] .. ": OM is a number above 0", type(p.OM) == "number" and p.OM > 0)
  T.eq("D2 " .. r[1] .. ": not a P/K build product (organic)", TargetApplication.isBuildProduct(p), false)
  T.eq("D3 " .. r[1] .. ": the AUTO rate sizes it as an organic",
       SoilConstants.SPRAYER_RATE.OM_PRIMARY_PRODUCTS[r[1]] == true and p.OM > 0, true)
end

-- =====================================================================
-- GROUP E: the worst case. 4.0x build step, replenishment 2.0x, efficiency 2.0x.
-- =====================================================================
do
  local r = ROWS[1]
  local base  = passGain(r, litresPerPass(r))
  local worst = passGain(r, 4.0 * litresPerPass(r), #RRS, #TUNS)
  T.ok(string.format("E1 MANURE: worst settings %.4f <= 16x the 1.0x pass %.4f", worst, base),
       worst <= 16 * base * (1 + 1e-9))
  T.ok(string.format("E2 MANURE: the worst pass stays below 0.2 OM (got %.4f)", worst), worst < 0.2)
end

-- =====================================================================
-- GROUP F: the gain has no time term.
-- =====================================================================
do
  local r = ROWS[2]
  local env = g_currentMission.environment
  g_currentMission.environment = { daysPerPeriod = 1, currentDay = 10, currentPeriod = 3 }
  local g1 = passGain(r, litresPerPass(r))
  g_currentMission.environment = { daysPerPeriod = 28, currentDay = 10, currentPeriod = 3 }
  local g28 = passGain(r, litresPerPass(r))
  g_currentMission.environment = env
  T.near("F1 LIQUIDMANURE: the same litres give the same OM at 1 and 28 days a month", g1, g28, 1e-12)
end

-- =====================================================================
-- GROUP G: ten years, one plough pass a year, wheat straw chopped (spec section 2).
-- Real code: applyFertilizer (manure) and _applyTillageOxidation (plough). From the
-- constants: the straw OM at harvest, the plough residue OM (paid once at the first
-- pass on stubble) and the passive decay (DAILY_DECAY a game month, x1.0 ploughed).
-- =====================================================================
do
  local ri, omd = SoilConstants.RESIDUE_INCORPORATION, SoilConstants.OM_DYNAMICS
  local function tenYears(manureTonnesPerYear)
    local s = newSys(3); local f = newField(s, 1, 1.0, 3.0)
    s.vmAvailable = function() return false end
    local start = f.organicMatter
    for _ = 1, 10 do
      f.organicMatter = f.organicMatter + SoilConstants.CHOPPED_STRAW.OM_RATE   -- harvest
      -- residue: ri.PLOW.OM before #1222, ri.OM (one amount for every tool) after it
      f.organicMatter = f.organicMatter + ((ri.PLOW and ri.PLOW.OM) or ri.OM)
      s:_applyTillageOxidation(f, omd.OXIDATION.PLOW, 1.0, 0.01)               -- plough
      if manureTonnesPerYear > 0 then
        s:applyFertilizer(1, FT.MANURE.index, manureTonnesPerYear * 1000 / 0.70, nil)
      end
      f.organicMatter = f.organicMatter - 12 * omd.DAILY_DECAY                  -- 12 months
    end
    return (f.organicMatter - start) / 10
  end
  local none, heavy = tenYears(0), tenYears(35)
  T.ok(string.format("G1 no manure: %.4f a year, within +-0.05 of 0", none), math.abs(none) <= 0.05)
  T.ok(string.format("G2 35 t manure a year: %+.4f a year, in +0.02 to +0.10 (Broadbalk +0.057)", heavy),
       heavy >= 0.02 and heavy <= 0.10)
end

-- =====================================================================
-- GROUP H: the sprayer info panel rows (D6).
-- =====================================================================
local function rowKeys(name, profile)
  local keys = {}
  for _, nd in ipairs(SoilSprayerInfoPanel.activeNutrientRows(profile, name)) do keys[#keys + 1] = nd.profileKey end
  return table.concat(keys, ",")
end
for _, r in ipairs(ROWS) do
  T.ok("H1 " .. r[1] .. ": the panel shows the OM row (" .. rowKeys(r[1], PF[r[1]]) .. ")",
       rowKeys(r[1], PF[r[1]]):find("OM", 1, true) ~= nil)
end
T.eq("H2 MANURE: N, P, K and OM rows", rowKeys("MANURE", PF.MANURE), "N,P,K,OM")
T.eq("H3 MAP: the 8 % rule still hides its trace N", rowKeys("MAP", PF.MAP), "P")
T.eq("H4 a non-organic product with a trace OM does not get the OM row",
     rowKeys("UREA", { N = 100, OM = 0.001 }), "N")
T.eq("H5 an organic with OM 0 gets no OM row", rowKeys("MANURE", { N = 1, P = 1, K = 1, OM = 0 }), "N,P,K")
T.eq("H6 no profile: no rows", rowKeys("MANURE", nil), "")
do
  local src = SOURCE_TEXT["src/ui/SoilSprayerInfoPanel.lua"]
  local draw = src:match("function SoilSprayerInfoPanel:draw%(%)(.-)\nend\n")
  T.ok("H7 draw() takes its rows from activeNutrientRows with the product name",
       draw ~= nil and draw:find("SoilSprayerInfoPanel.activeNutrientRows(profile, fillType and fillType.name)", 1, true) ~= nil)
end

-- =====================================================================
-- GROUP I: the compost loop for solid manure (acceptance 6, manure row).
-- Slurry and digestate still give more OM composted than spread, because the
-- compost yield is 0.45 L of compost a litre for any feedstock. That is the
-- CompostManager yield item, not this change.
-- =====================================================================
do
  local yield = CompostManager.FEEDSTOCK_YIELD.MANURE
  local spread    = PF.MANURE.OM * 1.0                         -- 1,000 L of manure (passthrough)
  local composted = PF.COMPOST.OM * (1000 * yield * 0.60) / 1000 -- its compost, litres to kg
  T.ok(string.format("I1 1,000 L of manure: composted %.6f <= spread %.6f", composted, spread), composted <= spread)
end

-- =====================================================================
-- GROUP J: named, not fixed here. Every full organic pass is now below half a raw OM
-- map step (10 / 254 / 2 = 0.0197), so the pass write rounds the map dose to 0 while
-- the field value rises. The OM map precision is its own item. This row states the
-- size; it does not pin the rounding.
-- =====================================================================
do
  local def
  for _, d in ipairs(SoilValueMaps and SoilValueMaps.LAYER_DEFS or {}) do if d.key == "organicMatter" then def = d end end
  local halfStep = def and 0.5 * (def.maxVal - def.minVal) / SoilValueMaps.RAW_SPAN or 0.0197
  for _, r in ipairs(ROWS) do
    local g = passGain(r, litresPerPass(r))
    T.ok(string.format("J1 %s: one pass %.5f is below half an OM map step %.4f (OM map precision, own item)", r[1], g, halfStep),
         g < halfStep)
  end
end

g_fillTypeManager = savedFtm
