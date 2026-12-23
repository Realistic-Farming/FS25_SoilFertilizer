-- SF-1205-nitrogen_one_scale_spec_test.lua: the eight straight nitrogen fertilizers
-- give soil N points from the nitrogen they hold, on one scale (#1205).
--
-- THE DEFECT. One soil N point stood for about 3 kg of N in dry urea, AN and AMS,
-- 1.7 kg in UAN, 1.4 kg in liquid urea and liquid AMS and 0.6 kg in anhydrous
-- ammonia. So the product in the tank, not the nitrogen, set what a field got.
--
-- The N contents, rates, points and price ratios in this file are written here from
-- the product grades and the price rule, not read from the code under test.
--
-- Groups:
--   A  3 kg N per point for each product; the code's densities are fillTypes.xml's
--   B  the REAL registerCustomSprayTypes gives each product its 1.0x litres per hectare
--   C  one full 1 ha pass at that rate through the REAL applyFertilizer adds the points
--   D  the over-rate burn: liquid urea keeps urea's drain, liquid AMS keeps AMS's
--   E  doubling N_KG_PER_POINT halves the eight coefficients and nothing else
--   F  price per kg N against urea in the shop, helper and bulk channels
--   G  every other product's profile, rate and price is unchanged
--   H  the shop text of all 27 translation files states the new rate and N
--   I  the treatment dialog and the PDA rows give the same litres (two code paths)
--   J  a KNOWN LIMIT, pinned so that a change to it is seen: a second tank drains the
--      driving tank's litres, so behind UAN32 it now drains at 185 L/ha. A change that
--      gives a second tank its own rate changes this group.
--
-- NOT PROVED here: the engine's own spray types and money, a loaded save, a real
-- multi-tank vehicle, the shop screen, multiplayer.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, src/ui/SoilTreatmentRates.lua, src/ui/SoilTreatmentDialog.lua, tools/test/lua/MAINT-166-protection_sprayer_world.lua
--!text: fillTypes.xml, src/config/Constants.lua, README.md, translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_de.xml, translations/translation_ea.xml, translations/translation_en.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml, objects/liquidTank/uan32/multiPurchaseLiquidTank_uan32.xml, objects/liquidTank/uan32/liquidTank_uan32.xml, objects/liquidTank/uan28/multiPurchaseLiquidTank_uan28.xml, objects/liquidTank/uan28/liquidTank_uan28.xml, objects/liquidTank/anhydrous/multiPurchaseLiquidTank_anhydrous.xml, objects/liquidTank/anhydrous/liquidTank_anhydrous.xml, objects/liquidTank/liquid_urea/multiPurchaseLiquidTank_liquid_urea.xml, objects/liquidTank/liquid_urea/liquidTank_liquid_urea.xml, objects/liquidTank/liquid_ams/multiPurchaseLiquidTank_liquid_ams.xml, objects/liquidTank/liquid_ams/liquidTank_liquid_ams.xml, objects/bigBag/urea/multiPurchaseBigBag_urea.xml, objects/bigBag/an/multiPurchaseBigBag_an.xml, objects/bigBag/ams/multiPurchaseBigBag_ams.xml

SoilLogger.debug = function() end
SoilLogger.info = function() end
SoilLogger.warning = function() end
FillType = FillType or { UNKNOWN = 0 }
ToolType = ToolType or { UNDEFINED = 0 }

local PF = SoilConstants.FERTILIZER_PROFILES
local BR = SoilConstants.SPRAYER_RATE.BASE_RATES

-- name, N share by weight (the product grade), dry?, 1.0x rate (kg/ha dry, L/ha
-- liquid), N points one full pass adds.
local ROWS = {
  { "UREA",        0.46,  true,  168, 25.76 },
  { "AN",          0.345, true,  200, 23.00 },
  { "AMS",         0.21,  true,  168, 11.76 },
  { "UAN32",       0.32,  false, 185, 26.05 },
  { "UAN28",       0.28,  false, 215, 25.69 },
  { "ANHYDROUS",   0.82,  false, 155, 25.84 },
  { "LIQUID_UREA", 0.20,  false, 350, 25.67 },
  { "LIQUID_AMS",  0.08,  false, 385, 11.81 },
}

-- fillTypes.xml, as the engine loads it: density (kg/L) and bulk price per litre.
local function xmlBlock(name)
  local x = SOURCE_TEXT["fillTypes.xml"]
  local i = x:find('<fillType name="' .. name .. '"', 1, true)
  if i == nil then return nil end
  return x:sub(i, x:find("</fillType>", i, true))
end
local function density(name) return tonumber(xmlBlock(name):match('massPerLiter="([%d%.]+)"')) end
local function bulkPrice(name) return tonumber(xmlBlock(name):match('pricePerLiter="([%d%.]+)"')) end
-- kg of N in one litre of the product as the game holds it
local function kgNPerLitre(r) return r[2] * density(r[1]) end

-- =====================================================================
-- A. one scale
-- =====================================================================
T.eq("A0 N_KG_PER_POINT is 3 kg of N per soil point", SoilConstants.N_KG_PER_POINT, 3.0)
for _, r in ipairs(ROWS) do
  local name = r[1]
  -- profile units: per 1,000 kg for a dry product, per 1,000 L for a liquid
  local kgNPer1000 = (r[3] and r[2] or kgNPerLitre(r)) * 1000
  T.near("A1 " .. name .. ": kg of N for one soil point", kgNPer1000 / PF[name].N, 3.0, 1e-9)
  if not r[3] then
    local c = SoilConstants.N_CONTENT and SoilConstants.N_CONTENT[name]
    T.eq("A2 " .. name .. ": the code's density is fillTypes.xml massPerLiter", c and c.kgPerLiter, density(name))
  end
end

-- =====================================================================
-- B and C. the registered rate, and one full pass through applyFertilizer
-- =====================================================================
local FT, BY_INDEX = {}, {}
for i, r in ipairs(ROWS) do
  local ft = { name = r[1], index = 100 + i, massPerLiter = density(r[1]) / 1000 }  -- the engine stores t/L
  FT[r[1]] = ft; BY_INDEX[ft.index] = ft
end
local savedFtm, savedStm = g_fillTypeManager, g_sprayTypeManager
g_fillTypeManager = {
  getFillTypeByIndex = function(_, i) return BY_INDEX[i] end,
  getFillTypeByName  = function(_, n) return FT[n] end,
  getFillTypeIndexByName = function(_, n) return FT[n] and FT[n].index or nil end,
}
local STM = { by = {} }
function STM:getSprayTypeByName(n)
  if n == "LIQUIDFERTILIZER" then return { litersPerSecond = 0.0081, sprayGroundType = 2 } end
  if n == "FERTILIZER" then return { litersPerSecond = 0.0060, sprayGroundType = 1 } end
  return self.by[n]
end
function STM:addSprayType(n, lps) self.by[n] = { name = n, litersPerSecond = lps, index = 1 } return self.by[n] end
g_sprayTypeManager = STM
HookManager.new():registerCustomSprayTypes()

local function registeredLitresPerHa(name) return STM.by[name] and STM.by[name].litersPerSecond * 36000 or -1 end
g_currentMission.time = 5000
local function passGain(name, litres, areaHa)
  local s = setmetatable({ fieldData = {}, showNotification = function() end,
    settings = { enabled = true, replenishmentRate = 3, showNotifications = false } }, { __index = SoilFertilitySystem })
  local f = { fieldArea = areaHa or 1.0, _farmlandAreaConfirmed = true, sessionCoverageCells = { seeded = true },
              nitrogen = 10, phosphorus = 50, potassium = 50, organicMatter = 3.0, pH = 6.5 }
  s.fieldData[1] = f
  s:applyFertilizer(1, FT[name].index, litres, nil)
  return f.nitrogen - 10, f
end
for _, r in ipairs(ROWS) do
  local name = r[1]
  local wantLitres = r[3] and r[4] / density(name) or r[4]
  T.near("B1 " .. name .. ": registered litres per hectare at 1.0x", registeredLitresPerHa(name), wantLitres, 1e-6)
  T.near("C1 " .. name .. ": one full 1 ha pass adds these N points", (passGain(name, registeredLitresPerHa(name))), r[5], 0.01)
end
do
  -- the premise in one row: the same 77 kg of N gives the same points from urea and anhydrous
  local urea = passGain("UREA", 77 / 0.46 / density("UREA"))
  local nh3  = passGain("ANHYDROUS", 77 / (0.82 * density("ANHYDROUS")))
  T.near("C2 77 kg of N as anhydrous gives the points 77 kg of N as urea gives", nh3, urea, 1e-9)
end

-- =====================================================================
-- D. the over-rate burn
-- =====================================================================
do
  local SR = SoilConstants.SPRAYER_RATE
  local function drain(name)
    local f = { pH = 7.0, nitrogen = 60 }
    local s = setmetatable({ fieldData = { [1] = f }, settings = { showNotifications = false } }, { __index = SoilFertilitySystem })
    for t = 0, SR.BURN_FULL_DAMAGE_MS * 2, 1000 do
      g_currentMission.time = 100000 + t
      s:applyBurnEffect(1, SR.BURN_GUARANTEED_THRESHOLD, name)
    end
    return 60 - f.nitrogen
  end
  local full = SR.BURN_N_DRAIN_CERTAIN
  for _, n in ipairs({ "UREA", "LIQUID_UREA", "AN", "UAN32", "UAN28", "ANHYDROUS" }) do
    T.near("D1 " .. n .. ": the full N drain", drain(n), full, 1e-9)
  end
  for _, n in ipairs({ "AMS", "LIQUID_AMS" }) do
    T.near("D2 " .. n .. ": 0.70 of the full N drain", drain(n), full * 0.70, 1e-9)
  end
  T.near("D3 STARTER, not on the scale, keeps its own share", drain("STARTER"), full * 0.635, 1e-9)
end

-- =====================================================================
-- E. the constant is the one place the scale is set
-- =====================================================================
do
  local src, n = SOURCE_TEXT["src/config/Constants.lua"]:gsub("SoilConstants%.N_KG_PER_POINT = 3%.0", "SoilConstants.N_KG_PER_POINT = 6.0")
  T.eq("E0 the constant is assigned in one line", n, 1)
  local env = setmetatable({}, { __index = _G })
  -- Constants.lua opens with `SoilConstants = SoilConstants or {}`: give it its own
  -- table, or the 6 kg values would land in the one every later group reads
  env.SoilConstants = {}
  local chunk = load(src, "=Constants.lua at 6 kg", "t", env)
  local ok = chunk ~= nil and pcall(chunk)
  local six = ok and rawget(env, "SoilConstants") or nil
  T.ok("E1 Constants.lua loads with the constant at 6", six ~= nil and six.FERTILIZER_PROFILES ~= PF)
  if six ~= nil then
    local scaled = {}
    for _, r in ipairs(ROWS) do
      scaled[r[1]] = true
      T.near("E2 " .. r[1] .. ": the coefficient halves", six.FERTILIZER_PROFILES[r[1]].N, PF[r[1]].N / 2, 1e-9)
    end
    for _, n2 in ipairs({ "LIQUID_UREA", "LIQUID_AMS" }) do
      T.near("E3 " .. n2 .. ": burnN halves with it", six.FERTILIZER_PROFILES[n2].burnN, (PF[n2].burnN or 0) / 2, 1e-9)
    end
    local moved = {}
    for name, p in pairs(PF) do
      for k, v in pairs(p) do
        if not (scaled[name] and (k == "N" or k == "burnN")) and six.FERTILIZER_PROFILES[name][k] ~= v then
          moved[#moved + 1] = name .. "." .. k
        end
      end
    end
    T.eq("E4 no other profile value moves", table.concat(moved, ","), "")
  end
end

T.near("E5 the real constants are still at 3 kg", PF.UREA.N, SoilConstants.FERTILIZER_PROFILES.UREA.N, 1e-12)
T.eq("E6 and the live scale was not changed", SoilConstants.N_KG_PER_POINT, 3.0)

-- =====================================================================
-- F. prices: the same price per kg N rule in each of the three channels
--    (2 % tolerance: the litre prices are rounded to cents)
-- =====================================================================
do
  local TANK = { UAN32 = "uan32", UAN28 = "uan28", ANHYDROUS = "anhydrous", LIQUID_UREA = "liquid_urea", LIQUID_AMS = "liquid_ams" }
  local function shopFile(name)
    local d = TANK[name]
    if d then return SOURCE_TEXT["objects/liquidTank/" .. d .. "/multiPurchaseLiquidTank_" .. d .. ".xml"], 2000 end
    local low = name:lower()
    return SOURCE_TEXT["objects/bigBag/" .. low .. "/multiPurchaseBigBag_" .. low .. ".xml"], 1000
  end
  local function shopPerLitre(name)
    local x, litres = shopFile(name)
    return tonumber(x:match("<price>(%d+)</price>")) / litres
  end
  local row = {}
  for _, r in ipairs(ROWS) do row[r[1]] = r end
  local CHANNEL = { shop = shopPerLitre, helper = function(n) return HookManager.customPriceFor(n) end, bulk = bulkPrice }
  -- price per kg N against the channel's anchor (DTN retail, mean of May and December 2025)
  local RULE = {
    { "UAN32", "UREA", 1.131 }, { "UAN28", "UREA", 1.110 }, { "ANHYDROUS", "UREA", 0.765 },
    { "LIQUID_UREA", "UREA", 1.0 }, { "LIQUID_AMS", "AMS", 1.0 },
  }
  for _, ch in ipairs({ "shop", "helper", "bulk" }) do
    local price = CHANNEL[ch]
    for _, rule in ipairs(RULE) do
      local name, anchor, ratio = rule[1], rule[2], rule[3]
      local mine = price(name) / kgNPerLitre(row[name])
      local theirs = price(anchor) / kgNPerLitre(row[anchor])
      T.near(string.format("F1 %s %s: price per kg N is %.3f x %s's (2 %%)", ch, name, ratio, anchor), mine / theirs, ratio, ratio * 0.02)
    end
  end
  for name, d in pairs(TANK) do
    local x = shopFile(name)
    local base = tonumber(x:match("<price>(%d+)</price>"))
    local bad = {}
    for q = 1, 8 do
      local got = tonumber(x:match('<multipleItemPurchaseAmountConfiguration name="' .. q .. '" price="(%d+)"'))
      if got ~= (q - 1) * base then bad[#bad + 1] = q .. "=" .. tostring(got) end
    end
    T.eq("F2 " .. name .. ": each quantity row is (quantity - 1) x the tank price", table.concat(bad, " "), "")
    local single = SOURCE_TEXT["objects/liquidTank/" .. d .. "/liquidTank_" .. d .. ".xml"]
    T.eq("F3 " .. name .. ": the single tank file has the same price", tonumber(single:match('storeData%.price"%s+value="(%d+)"')), base)
  end
  T.eq("F4 urea's three prices stay (shop per bag, helper, bulk)", string.format("%.2f %.2f %.2f", shopPerLitre("UREA") * 1000, CHANNEL.helper("UREA"), bulkPrice("UREA")), "1850.00 1.65 0.55")
  T.eq("F5 AN's three prices stay", string.format("%.2f %.2f %.2f", shopPerLitre("AN") * 1000, CHANNEL.helper("AN"), bulkPrice("AN")), "1850.00 1.55 0.50")
  T.eq("F6 AMS's three prices stay", string.format("%.2f %.2f %.2f", shopPerLitre("AMS") * 1000, CHANNEL.helper("AMS"), bulkPrice("AMS")), "1600.00 1.40 0.45")
end

-- =====================================================================
-- G. nothing else moved
-- =====================================================================
do
-- [#1263] the P of the eight mineral P products is the old value x 0.27 (SF-1263-phosphorus_scale_test.lua);
-- N and K, which this change owns the pin of, are as #1205 left them.
local OTHER_PROFILES = {
  BIOSOLIDS = { K=1.23, N=2.05, OM=0.1, P=1.2 },
  CHICKEN_MANURE = { K=2.78, N=3.7, OM=0.1, P=2.8 },
  COMPOST = { K=0.55, N=0.74, OM=0.12, P=0.55 },
  DAP = { K=0.0, N=16.4, P=89.0 },
  DIGESTATE = { K=0.8, N=1.32, OM=0.04, P=0.8 },
  FERTILIZER = { K=24.7, N=41.1, P=44.4 },
  FUNGICIDE = { diseaseReduction=1.0 },
  GYPSUM = { OM=0.03, pH=-0.1 },
  INSECTICIDE = { pestReduction=1.0 },
  LIME = { pH=0.16 },
  LIQUIDFERTILIZER = { K=44.5, N=79.2, P=53.5 },
  LIQUIDLIME = { pH=1.07 },
  LIQUIDMANURE = { K=0.65, N=0.5, OM=0.03, P=0.35 },
  LIQUID_DAP = { K=0.0, N=16.4, P=89.0 },
  LIQUID_MAP = { K=0.0, N=11.1, P=111.0 },
  LIQUID_POTASH = { K=100.0, N=0.0, P=0.0 },
  MANURE = { K=0.45, N=0.53, OM=0.04, P=0.25 },
  MAP = { K=0.0, N=11.1, P=111.0 },
  PELLETIZED_MANURE = { K=18.5, N=16.4, OM=0.08, P=8.2 },
  POLIFOSKA = { K=50.0, N=5.4, P=38.6 },
  POTASH = { K=100.0, N=0.0, P=0.0 },
  STARTER = { K=0.0, N=63.5, P=161.0 },
}
local OTHER_RATES = { AZOXYSTROBIN = 100, BIOSOLIDS = 4500, BOSCALID = 100, CHICKEN_MANURE = 2000, COMPOST = 5000, COPPER_HYDROXIDE = 100, DAP = 225, DEFAULT = 93.5, DIGESTATE = 14000, FERTILIZER = 225, FUNGICIDE = 100, GYPSUM = 1500, HERBICIDE = 100, INSECTICIDE = 100, LIME = 2500, LIQUIDFERTILIZER = 93.5, LIQUIDLIME = 374, LIQUIDMANURE = 14000, LIQUID_DAP = 225, LIQUID_MAP = 225, LIQUID_POTASH = 225, MANCOZEB = 100, MANURE = 14000, MAP = 225, METALAXYL = 100, PELLETIZED_MANURE = 450, POLIFOSKA = 250, POTASH = 225, PROPICONAZOLE = 100, STARTER = 46.8, SULFUR = 100, TEBUCONAZOLE = 100 }
local OTHER_HELPER = { AZOXYSTROBIN = 1.6, BIOSOLIDS = 0.55, BOSCALID = 1.85, CHICKEN_MANURE = 0.5, COMPOST = 0.6, COPPER_HYDROXIDE = 0.55, DAP = 1.75, FUNGICIDE = 1.3, GYPSUM = 0.35, INSECTICIDE = 1.2, LIQUIDLIME = 1.2, LIQUID_DAP = 1.8, LIQUID_MAP = 2, LIQUID_POTASH = 1.85, MANCOZEB = 0.9, MAP = 1.95, METALAXYL = 1.45, PELLETIZED_MANURE = 0.7, POLIFOSKA = 1.35, POTASH = 1.8, PROPICONAZOLE = 1.4, STARTER = 1.7, SULFUR = 0.4, TEBUCONAZOLE = 1.55 }

  local OTHER_BULK = { STARTER = 0.90, MAP = 0.85, DAP = 0.78, POTASH = 0.55, POLIFOSKA = 0.60, INSECTICIDE = 0.45,
    FUNGICIDE = 0.52, PROPICONAZOLE = 1.40, AZOXYSTROBIN = 1.60, BOSCALID = 1.85, MANCOZEB = 0.90, METALAXYL = 1.45,
    TEBUCONAZOLE = 1.55, SULFUR = 0.40, COPPER_HYDROXIDE = 0.55, LIQUID_MAP = 0.90, LIQUID_DAP = 0.82,
    LIQUID_POTASH = 0.60, GYPSUM = 0.10, COMPOST = 0.03, BIOSOLIDS = 0.03, CHICKEN_MANURE = 0.06,
    PELLETIZED_MANURE = 0.35, LIQUIDLIME = 0.28 }
  local bad = {}
  for name, want in pairs(OTHER_PROFILES) do
    local got = PF[name] or {}
    -- OM is left out: organic matter is not part of this change and has its own work (#1219)
    for k, v in pairs(want) do if k ~= "OM" and got[k] ~= v then bad[#bad + 1] = name .. "." .. k end end
    for k in pairs(got) do if want[k] == nil then bad[#bad + 1] = name .. " gained " .. k end end
  end
  T.eq("G1 no other profile changed", table.concat(bad, ","), "")
  bad = {}
  for name, v in pairs(OTHER_RATES) do if not BR[name] or BR[name].value ~= v then bad[#bad + 1] = name end end
  T.eq("G2 no other 1.0x rate changed", table.concat(bad, ","), "")
  bad = {}
  for name, v in pairs(OTHER_HELPER) do if HookManager.customPriceFor(name) ~= v then bad[#bad + 1] = name end end
  T.eq("G3 no other helper price changed", table.concat(bad, ","), "")
  bad = {}
  for name, v in pairs(OTHER_BULK) do if bulkPrice(name) ~= v then bad[#bad + 1] = name end end
  T.eq("G4 no other bulk price changed", table.concat(bad, ","), "")
end

-- =====================================================================
-- H. the shop text
-- =====================================================================
do
  -- key, N figure the HUD scale gives for one pass (points x 3), rate, unit
  local TXT = {
    uan32 = { 78, "185", "l/ha" }, uan28 = { 77, "215", "l/ha" }, anhydrous = { 78, "155", "l/ha" },
    urea = { 77, "168", "kg/ha" }, an = { 69, "200", "kg/ha" }, ams = { 35, "168", "kg/ha" },
    liquid_urea = { 77, "350", "l/ha" }, liquid_ams = { 35, "385", "l/ha" },
  }
  local rowFor = {}
  for _, r in ipairs(ROWS) do rowFor[r[1]:lower()] = r end
  local HASH = { uan32 = "ba735d5e", uan28 = "59b43103", anhydrous = "f1455add", urea = "32fd5cc8", an = "0a57f18a", ams = "99b1f288", liquid_urea = "fd8b1d32", liquid_ams = "f63db55e" }
  local LANGS = { "br", "cs", "ct", "cz", "da", "de", "ea", "en", "es", "fc", "fi", "fr", "hu", "id", "it", "jp", "kr", "nl", "no", "pl", "pt", "ro", "ru", "sv", "tr", "uk", "vi" }
  for key, want in pairs(TXT) do
    T.near("H0 " .. key .. ": the stated N is the points of one pass x the ppm scale", want[1], rowFor[key][5] * 3, 0.6)
    local wrongText, wrongHash = {}, {}
    for _, lang in ipairs(LANGS) do
      local x = SOURCE_TEXT["translations/translation_" .. lang .. ".xml"]
      local v, eh = x:match('<e k="sf_bigBag_' .. key .. '_function" v="([^"]*)" eh="(%x+)"')
      local low = (v or ""):lower()
      if not (low:find(want[2] .. " " .. want[3], 1, true) and low:find(tostring(want[1]), 1, true)) then wrongText[#wrongText + 1] = lang end
      if eh ~= HASH[key] then wrongHash[#wrongHash + 1] = lang end
    end
    T.eq("H1 " .. key .. ": every language states " .. want[2] .. " " .. want[3] .. " and " .. want[1] .. " N", table.concat(wrongText, " "), "")
    T.eq("H2 " .. key .. ": every language carries the hash of the new English", table.concat(wrongHash, " "), "")
  end
  local de = SOURCE_TEXT["translations/translation_de.xml"]
  T.ok("H3 German liquid urea states 20 % N, not 46", de:find('sf_bigBag_liquid_urea_function" v="[^"]*20 %% N') ~= nil)
  T.ok("H4 German liquid AMS states 8 % N and 9 % S", de:find('sf_bigBag_liquid_ams_function" v="[^"]*8 %% N und 9 %% S') ~= nil)
  T.ok("H5 the README no longer calls UAN the liquid with the most N per litre", SOURCE_TEXT["README.md"]:find("Highest N/L of liquid sources", 1, true) == nil)
end

-- =====================================================================
-- I. the dialog and the PDA rows
-- =====================================================================
do
  local savedMgr = g_SoilFertilityManager
  g_SoilFertilityManager = { settings = { replenishmentRate = 3 }, soilSystem = {
    getFieldInfo = function() return { pH = 6.8, organicMatter = 4.5, fieldArea = 2.0, nitrogen = { value = 20 },
      phosphorus = { value = 60 }, potassium = { value = 60 }, cropTargets = { N = { opt = 55 }, P = { opt = 40 }, K = { opt = 40 } } } end } }
  local rx = SoilTreatmentDialog.buildPrescription(1)
  -- 35 points of N: 35 x 3 = 105 kg N/ha = 248.6 L/ha of UAN32 (0.4224 kg N/L)
  T.ok("I1 the dialog asks for 249 L/ha of UAN32 (498 L on 2 ha)", rx ~= nil and rx.n.text:find("UAN32 249 L/ha (498 L)", 1, true) ~= nil, rx and rx.n.text)
  T.ok("I2 the PDA row code gives the same litres", (SoilTreatmentRates.rateString("UAN32", "N", 35, 1.0, 2.0) or ""):find("249 L/ha", 1, true) ~= nil,
       SoilTreatmentRates.rateString("UAN32", "N", 35, 1.0, 2.0))
  g_SoilFertilityManager = savedMgr
end

g_fillTypeManager, g_sprayTypeManager = savedFtm, savedStm

-- =====================================================================
-- J. a second tank behind UAN32 (today's multi-tank rule, not a goal of this change)
-- =====================================================================
PSW.group("J second tank", function()
  PSW.FT.UAN32 = { name = "UAN32", index = 78, massPerLiter = 0.00132 }
  PSW.FT.STARTER = { name = "STARTER", index = 79, massPerLiter = 0.0011 }
  PSW.SPRAY_LPS.UAN32 = BR.UAN32.value / 36000
  PSW.SPRAY_LPS.STARTER = BR.STARTER.value / 36000
  local w = PSW.new({ product = "UAN32", secondTank = "STARTER", noVww = true, areaHa = 1.0 })
  local first, second = w.units[1].fillLevel, w.units[2].fillLevel
  -- what the engine draws for 0.02 ha at the registered rate
  local litres = BR.UAN32.value * 0.02
  w:tick(litres, w:cells(1, 1))
  T.near("J1 the second tank gave up the same litres as a UAN32 pass over 0.02 ha (3.7 L)", second - w.units[2].fillLevel, 3.7, 1e-9)
  T.near("J2 and the driving tank is not drawn twice by the hook", first - w.units[1].fillLevel, 0, 1e-9)
  PSW.restore()
end)
