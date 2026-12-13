-- SF-1263-phosphorus_auto_rate_spec_test.lua: the legacy AUTO rate (SoilFertilityManager
-- :calculateAutoRateIndex) after the mineral P coefficients became 0.27 of their old value (#1263).
--
-- The AUTO index weights each nutrient's deficit by the product's coefficient for that nutrient,
-- so the coefficient size does not set the dose; only the weights move. With P smaller, a
-- product that carries N, P and K is sized less by P: FERTILIZER's P weight falls from 71 to
-- 40 percent, POLIFOSKA's from 72 to 41 percent (K drives it). The cap stays 1.20x (under the
-- 1.25x burn threshold) and a straight P product (MAP) is still sized by P.
-- The field: AUTO_RATE_TARGETS N 80, P 50, K 75. The rate is 0.20 + the weighted deficit, to the
-- nearest step. Expected values are worked here by hand from the profiles' numbers.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/NExempt.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/SoilContextInput.lua, src/SoilSensorManager.lua, src/specializations/SFNozzleEffects.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/hooks/HookManager.lua, src/SprayerRateManager.lua, src/ui/SoilHUD.lua, src/SoilFertilityManager.lua

SoilLogger.debug = function() end
SoilLogger.info = function() end
SoilLogger.warning = function() end

local STEPS = SoilConstants.SPRAYER_RATE.STEPS
local function info(n, p, k)
  return { nitrogen = { value = n }, phosphorus = { value = p }, potassium = { value = k },
           pH = 6.5, organicMatter = 5 }
end
local function rate(name, fd)
  local i = SoilFertilityManager.calculateAutoRateIndex({}, fd, { name = name })
  return i and STEPS[i]
end
local PF = SoilConstants.FERTILIZER_PROFILES

-- FERTILIZER (N 41.1, P 44.4, K 24.7) at N 10 (deficit 0.875), P 40 (0.2), K 70 (0.0667):
-- (0.875 * 41.1 + 0.2 * 44.4 + 0.0667 * 24.7) / 110.2 = 0.4219 -> 0.62 -> 0.60x
-- (with P 164.6: (35.96 + 32.92 + 1.65) / 230.4 = 0.306 -> 0.506 -> 0.50x)
T.eq("E1 FERTILIZER, N short and P a little: 0.60x", rate("FERTILIZER", info(10, 40, 70)), 0.60)
-- P at the target, N and K short: the P term is zero: (0.875 * 41.1 + 0.0667 * 24.7) / 110.2 = 0.3369 -> 0.54 -> 0.50x
T.eq("E2 FERTILIZER, P at target: 0.50x", rate("FERTILIZER", info(10, 50, 70)), 0.50)
-- MAP (N 11.1, P 111): P 10 (deficit 0.8), N 60 (0.25): (0.25 * 11.1 + 0.8 * 111) / 122.1 = 0.7545 -> 0.95 -> 0.90x or 1.00x by the step
local m = rate("MAP", info(60, 10, 75))
T.ok("E3 MAP, P 10: a straight P product is sized by P, 0.90x to 1.00x (" .. tostring(m) .. ")", m ~= nil and m >= 0.90 and m <= 1.00)
T.eq("E4 MAP, P at target: its N term only, 0.20x plus 0.25 x 0.0909 = 0.22 -> 0.20x", rate("MAP", info(60, 50, 75)), 0.20)
-- the cap: every nutrient empty never passes 1.20x, under BURN_RISK_THRESHOLD
for _, name in ipairs({ "MAP", "DAP", "POLIFOSKA", "FERTILIZER", "LIQUIDFERTILIZER", "STARTER", "LIQUID_MAP" }) do
  local r = rate(name, info(0, 0, 0))
  T.ok("E5 " .. name .. " with N, P and K at zero: at most 1.20x (" .. tostring(r) .. ")",
       r ~= nil and r <= 1.20 + 1e-9 and r < SoilConstants.SPRAYER_RATE.BURN_RISK_THRESHOLD)
end
-- the weight of P in the blends
local function share(name) local p = PF[name]; return p.P / (p.N + p.P + p.K) end
T.near("E6 FERTILIZER: P is 40 percent of the weight (was 71)", share("FERTILIZER"), 44.4 / 110.2, 1e-9)
T.near("E7 POLIFOSKA: P is 41 percent of the weight (was 72)", share("POLIFOSKA"), 38.6 / 94.0, 1e-9)
