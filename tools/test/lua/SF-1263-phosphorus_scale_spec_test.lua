-- SF-1263-phosphorus_scale_spec_test.lua: the eight mineral phosphorus products give
-- soil P by a compressed scale: one 1.0x pass of MAP adds 25 points = 15 ppm, not 92.6
-- points = 55.6 ppm (#1263).
--
-- THE DEFECT. One 1.0x pass of MAP (225 kg/ha, 117 kg P2O5) added 92.6 points, 55.6 ppm on
-- the HUD (PPM_DISPLAY.P 0.6). A real pass moves the soil test by about 6 ppm: 20 kg P2O5/ha
-- per ppm (Iowa State PM 1688, Feb 2023: 16 to 18 lb P2O5 per ppm; Ohio State BMP fact sheet:
-- 15 to 20 lb). 55.6 / 5.85 is 9.5 times too strong. The change multiplies every mineral P
-- coefficient by 0.27: 15.0 ppm, 2.6 times the real pass, on purpose (decided in #1263).
--
-- Every number below is written here from the old coefficients and the rates, not read from
-- the code under test.
--
-- Groups:
--   A  one full 1 ha pass through the REAL applyFertilizer adds these P points, for each of
--      the eight products; N and K of the same pass are the old ones
--   B  the pass in ppm against the real pass (grade x rate / 20 kg P2O5 per ppm)
--   C  nothing else moved: every N and K coefficient, every organic and other profile, the
--      harvest removal
--   E  the cab panel's nutrient rows are the ones shown before #1263 (the trace N of MAP, DAP
--      and POLIFOSKA stays hidden although it is a larger share of P now)
--   D  the target dose (TargetNutrientCore): MAP for a 30 point P need is 270 kg/ha; with a
--      small N need N binds and P falls short (the N to P ratio of MAP is 0.10 now, 0.027 before)
--
-- NOT PROVED here: a loaded save, a real sprayer, the shop and HUD text, multiplayer.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, src/ui/SoilTreatmentRates.lua, src/ui/SoilTreatmentDialog.lua, src/target/TargetNutrientCore.lua, src/ui/SoilSprayerInfoPanel.lua, tools/test/lua/MAINT-166-protection_sprayer_world.lua
--!text: fillTypes.xml, src/config/Constants.lua, README.md

SoilLogger.debug = function() end
SoilLogger.info = function() end
SoilLogger.warning = function() end
FillType = FillType or { UNKNOWN = 0 }
ToolType = ToolType or { UNDEFINED = 0 }

local PF = SoilConstants.FERTILIZER_PROFILES
local PPM_P = 0.6   -- HUD ppm per P point (Constants PPM_DISPLAY.P)

local function xmlBlock(name)
  local x = SOURCE_TEXT["fillTypes.xml"]
  local i = x:find('<fillType name="' .. name .. '"', 1, true)
  if i == nil then return nil end
  return x:sub(i, x:find("</fillType>", i, true))
end
local function density(name) return tonumber(xmlBlock(name):match('massPerLiter="([%d%.]+)"')) end

-- name, V1.7 P coefficient (before #1263), N, K (unchanged), 1.0x rate (kg/ha dry, L/ha
-- liquid), dry?, P2O5 share of the product by weight (nil: no grade in the code, no source)
local ROWS = {
  { "MAP",              411.5, 11.1,  0.0, 225,  true,  0.52 },
  { "LIQUID_MAP",       411.5, 11.1,  0.0, 225,  false, nil },
  { "DAP",              329.2, 16.4,  0.0, 225,  true,  nil },
  { "LIQUID_DAP",       329.2, 16.4,  0.0, 225,  false, nil },
  { "POLIFOSKA",        143.0, 5.4,  50.0, 250,  true,  0.20 },
  { "FERTILIZER",       164.6, 41.1, 24.7, 225,  false, nil },
  { "LIQUIDFERTILIZER", 198.0, 79.2, 44.5, 93.5, false, nil },
  { "STARTER",          595.0, 63.5,  0.0, 46.8, false, nil },
}
local SCALE = 0.27

-- the P points a full 1.0x pass over one hectare gave before #1263, from the old coefficient
local function oldPoints(r) return r[2] * r[5] / 1000 end

local FT, BY_INDEX = {}, {}
for i, r in ipairs(ROWS) do
  local name = r[1]
  -- the engine stores t/L; only the dry products convert litres to kg (HookManager.rateKgPerLiter)
  local mpl = r[6] and (density(name) / 1000) or 0.001
  local ft = { name = name, index = 100 + i, massPerLiter = mpl }
  FT[name] = ft; BY_INDEX[ft.index] = ft
end
g_fillTypeManager = {
  getFillTypeByIndex = function(_, i) return BY_INDEX[i] end,
  getFillTypeByName  = function(_, n) return FT[n] end,
  getFillTypeIndexByName = function(_, n) return FT[n] and FT[n].index or nil end,
}
g_currentMission.time = 5000

-- litres in the tank for one full pass of the 1.0x rate over one hectare
local function passLitres(r)
  if r[6] then return r[5] / density(r[1]) end
  return r[5]
end
local function pass(r, litres, areaHa)
  local s = setmetatable({ fieldData = {}, showNotification = function() end,
    settings = { enabled = true, replenishmentRate = 3, showNotifications = false } }, { __index = SoilFertilitySystem })
  local f = { fieldArea = areaHa or 1.0, _farmlandAreaConfirmed = true, sessionCoverageCells = { seeded = true },
              nitrogen = 10, phosphorus = 10, potassium = 10, organicMatter = 3.0, pH = 6.5 }
  s.fieldData[1] = f
  s:applyFertilizer(1, FT[r[1]].index, litres, nil)
  return f.phosphorus - 10, f.nitrogen - 10, f.potassium - 10
end

-- =====================================================================
-- A. one full 1 ha pass through applyFertilizer
-- =====================================================================
local WANT = { MAP = 25.0, LIQUID_MAP = 25.0, DAP = 20.0, LIQUID_DAP = 20.0, POLIFOSKA = 9.65,
               FERTILIZER = 10.0, LIQUIDFERTILIZER = 5.0, STARTER = 7.5 }
for _, r in ipairs(ROWS) do
  local name = r[1]
  local dp, dn, dk = pass(r, passLitres(r))
  T.near("A1 " .. name .. ": one full pass adds these P points (a bit under 0.27 of the old " ..
         string.format("%.1f", oldPoints(r)) .. ")", dp, WANT[name], 0.1)
  T.near("A2 " .. name .. ": the pass is 0.27 of the old gain, to the rounding of the coefficient",
         dp / oldPoints(r), SCALE, 0.002)
  T.near("A3 " .. name .. ": N of the same pass is as before", dn, r[3] * r[5] / 1000, 1e-6)
  T.near("A4 " .. name .. ": K of the same pass is as before", dk, r[4] * r[5] / 1000, 1e-6)
end

-- =====================================================================
-- B. against the real pass
-- =====================================================================
-- real ppm = kg P2O5 per ha / 20 (Iowa State PM 1688: 16 to 18 lb P2O5 per ppm; Ohio State: 15 to 20)
do
  local map = ROWS[1]
  local dp = pass(map, passLitres(map))
  local ppm = dp * PPM_P
  local real = 225 * 0.52 / 20
  T.near("B1 MAP, 225 kg/ha at 52 percent P2O5: the real pass is 5.85 ppm", real, 5.85, 1e-9)
  T.near("B2 MAP: the game pass is 15 ppm on the HUD", ppm, 15.0, 0.1)
  T.ok("B3 MAP: 2.4 to 2.8 times the real pass (was 9.5) " .. string.format("(%.2f)", ppm / real), ppm / real > 2.4 and ppm / real < 2.8)
  local pol = ROWS[5]
  local dpp = pass(pol, passLitres(pol))
  local realPol = 250 * 0.20 / 20
  T.ok("B4 POLIFOSKA (6-20-30): 2 to 3 times the real pass " .. string.format("(%.2f)", dpp * PPM_P / realPol),
       dpp * PPM_P / realPol > 2.0 and dpp * PPM_P / realPol < 3.0)
  -- a field at P 8 no longer reaches the cap in one pass
  local f = {}
  local s = setmetatable({ fieldData = {}, showNotification = function() end,
    settings = { enabled = true, replenishmentRate = 3, showNotifications = false } }, { __index = SoilFertilitySystem })
  f = { fieldArea = 1.0, _farmlandAreaConfirmed = true, sessionCoverageCells = { seeded = true },
        nitrogen = 10, phosphorus = 8, potassium = 10, organicMatter = 3.0, pH = 6.5 }
  s.fieldData[1] = f
  s:applyFertilizer(1, FT.MAP.index, passLitres(map), nil)
  T.ok("B5 a field at P 8 is at about 33, not at the cap of 100, after one MAP pass " .. tostring(f.phosphorus), f.phosphorus > 32 and f.phosphorus < 34)
end

-- =====================================================================
-- C. nothing else moved
-- =====================================================================
do
  for _, r in ipairs(ROWS) do
    local p = PF[r[1]]
    T.eq("C1 " .. r[1] .. ": N is as before", p.N, r[3])
    T.eq("C2 " .. r[1] .. ": K is as before", p.K, r[4])
    T.near("C3 " .. r[1] .. ": P is the old value x 0.27 within 0.3 percent", p.P / r[2], SCALE, 0.0008)
  end
  -- organic and other products: the P coefficient is the one the audit read
  local ORG = { MANURE = 0.25, LIQUIDMANURE = 0.35, DIGESTATE = 0.80, COMPOST = 0.55, BIOSOLIDS = 1.20,
                CHICKEN_MANURE = 2.80, PELLETIZED_MANURE = 8.20, POTASH = 0, LIQUID_POTASH = 0, UREA = 0, UAN32 = 0, LIME = nil }
  for name, want in pairs(ORG) do
    T.eq("C4 " .. name .. ": P is unchanged", PF[name].P or 0, want)
  end
  T.eq("C4b POTASH K is unchanged (potassium has its own proposal)", PF.POTASH.K, 100.0)
  T.eq("C4c LIQUID_POTASH K is unchanged", PF.LIQUID_POTASH.K, 100.0)
  T.eq("C5 harvest removal: wheat P per 1,000 L is 0.80", SoilConstants.CROP_EXTRACTION.wheat.P, 0.80)
  T.eq("C6 maize P removal is 1.00", SoilConstants.CROP_EXTRACTION.maize.P, 1.00)
  T.eq("C7 the display scale is 0.6 ppm per P point", SoilConstants.PPM_DISPLAY.P, PPM_P)
  -- one MAP pass is 3.9 wheat harvests of P (6.4 points each), was 14
  local map = ROWS[1]
  local dp = pass(map, passLitres(map))
  T.ok("C8 one MAP pass pays back 3 to 4.5 wheat harvests of P " .. string.format("(%.2f)", dp / 6.4), dp / 6.4 > 3 and dp / 6.4 < 4.5)
end

-- =====================================================================
-- D. the target dose
-- =====================================================================
do
  local C = SoilTargetCore or TargetNutrientCore
  T.ok("D0 the target core is loaded", C ~= nil)
  local map = PF.MAP
  -- kilograms: unitFactor 1, one hectare, replenishment 1, tuning 1
  local l, b = C.bindingLitres({ N = 400, P = 30, K = 0 }, { N = map.N, P = map.P, K = map.K }, 1, 1, 1, 1)
  T.eq("D1 MAP, a 30 point P need and a large N need: P binds", b, "P")
  T.near("D2 and the dose is 270 kg/ha (was 73 kg/ha)", l, 270.27, 0.5)
  local ln, bn, per = C.bindingLitres({ N = 2, P = 30, K = 0 }, { N = map.N, P = map.P, K = map.K }, 1, 1, 1, 1)
  T.eq("D3 MAP, a 2 point N need beside the 30 point P need: N binds now (it did not before)", bn, "N")
  T.near("D4 the dose is the N one, 180 kg/ha", ln, 2 * 1000 / 11.1, 0.5)
  T.near("D5 and it delivers only 20 of the 30 P points: the rest is the SHORT_BINDING case", ln * map.P / 1000, 20.0, 0.1)
  T.near("D6 the P-only dose for the same field is 270 kg/ha", per.P, 270.27, 0.5)
end

-- =====================================================================
-- E. the panel's nutrient rows
-- =====================================================================
do
  local WANT = { MAP = "P", LIQUID_MAP = "P", DAP = "P", LIQUID_DAP = "P", POLIFOSKA = "P,K",
                 FERTILIZER = "N,P,K", LIQUIDFERTILIZER = "N,P,K", STARTER = "N,P" }
  for _, r in ipairs(ROWS) do
    local keys = {}
    for _, nd in ipairs(SoilSprayerInfoPanel.activeNutrientRows(PF[r[1]], r[1])) do keys[#keys + 1] = nd.profileKey end
    T.eq("E " .. r[1] .. ": the panel rows are as before", table.concat(keys, ","), WANT[r[1]])
  end
end
