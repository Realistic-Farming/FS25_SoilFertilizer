-- SF-1261-fungicide_spray_protection_test.lua
--
-- #1261 (R-147), the spray path of "a pass at control 0 grants no protection window". A named
-- physical fungicide (or a tank mix) sprayed through the REAL sprayer hook into the REAL soil
-- system (MAINT-166-protection_sprayer_world.lua, the world SF-1030 uses) reaches
-- onFungicideAppliedDirect. Once the pass covers 80% of the field the route grants a window
-- (#1030); on development it granted one whatever the product did to the disease, so a cheap
-- sulfur pass froze lucerne verticillium wilt, which no foliar product controls.
--
-- Each group runs the same 18 passes as SF-1030's route groups on a field with a named
-- infection and reads the window and the day's metered reduction:
--   Z  zero control (verticillium, ergot, head blight with a strobilurin, a mix of two zero
--      products): no window, no reduction
--   P  positive control (head blight with tebuconazole, septoria with propiconazole, the mix
--      AZOXYSTROBIN + TEBUCONAZOLE on head blight): the window is granted as before
--   E  an existing window from another product is left alone by a zero pass
-- The reduction row also pins the blend arithmetic: the mix of a strobilurin (0) and
-- tebuconazole (.40) on head blight meters about what tebuconazole alone meters.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/DiseaseSystem.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/maps/SoilValueMaps.lua, src/OrganicCertification.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/hooks/HookManager.lua, src/network/NetworkEvents.lua, tools/test/lua/MAINT-166-protection_sprayer_world.lua

local group = PSW.group

-- More products in the world's fill-type table and the map's spray types (the world ships
-- PROPICONAZOLE only). Indices are above the world's own.
local EXTRA = { "TEBUCONAZOLE", "AZOXYSTROBIN", "SULFUR", "COPPER_HYDROXIDE",
                "BLEND_AZOXYSTROBIN_TEBUCONAZOLE", "BLEND_COPPER_HYDROXIDE_SULFUR" }
for i, name in ipairs(EXTRA) do
  PSW.FT[name] = { name = name, index = 80 + i, massPerLiter = 0.001 }
  PSW.SPRAY_LPS[name] = 100 / 36000
end

--- 18 passes as SF-1030's route groups; returns the field, the day's metered reduction and the
--- soil system.
local function spray(product, disease, opts)
  opts = opts or {}
  local w = PSW.new({ product = product, multiplayer = true, areaHa = 0.008 })
  local f = w:field()
  f.activeDisease = disease
  f.diseasePressure = 60
  f.diseaseDiscovered = true
  if opts.window then f.fungicideDaysLeft = opts.window end
  w:tick(0.01, w:cells(1, 1))
  w:tick(20, w:cells(2, 2))
  for i = 3, 18 do w:tick(0.2, w:cells(i, i)) end
  local entry = w.sys.fungicideDailyApplied and w.sys.fungicideDailyApplied[7]
  return f, entry and entry.applied or 0, w
end

local ZERO = {
  { "SULFUR",        "verticillium_wilt", "a cheap sulfur pass on verticillium wilt" },
  { "PROPICONAZOLE", "verticillium_wilt", "propiconazole on verticillium wilt" },
  { "AZOXYSTROBIN",  "verticillium_wilt", "azoxystrobin on verticillium wilt" },
  { "TEBUCONAZOLE",  "ergot",             "tebuconazole on ergot" },
  { "SULFUR",        "ergot",             "sulfur on ergot" },
  { "AZOXYSTROBIN",  "fhb",               "a strobilurin on head blight" },
  { "SULFUR",        "fhb",               "sulfur on head blight" },
  { "BLEND_COPPER_HYDROXIDE_SULFUR", "verticillium_wilt", "the copper and sulfur mix on verticillium wilt" },
}
for i, c in ipairs(ZERO) do
  group("Z" .. i, function()
    local f, applied, w = spray(c[1], c[2])
    T.ok("Z" .. i .. "a [reached: the pass ran through the hook and the coverage is past 80%]",
      applied ~= nil and w.sys.fungicideDailyApplied ~= nil and (f.sessionCoverageFraction or 0) >= 0.80)
    T.eq("Z" .. i .. "b NAMED: " .. c[3] .. " grants no protection window", f.fungicideDaysLeft or 0, 0)
    T.eq("Z" .. i .. "c and takes no pressure off", applied, 0)
  end)
end

local POSITIVE = {
  { "TEBUCONAZOLE",  "fhb",              "tebuconazole on head blight" },
  { "PROPICONAZOLE", "septoria_tritici", "propiconazole on septoria" },
  { "BLEND_AZOXYSTROBIN_TEBUCONAZOLE", "fhb", "the strobilurin and tebuconazole mix on head blight" },
}
local metered = {}
for i, c in ipairs(POSITIVE) do
  group("P" .. i, function()
    local f, applied, w = spray(c[1], c[2])
    T.ok("P" .. i .. "a [reached: coverage past 80%]", (f.sessionCoverageFraction or 0) >= 0.80)
    T.ok("P" .. i .. "b " .. c[3] .. " still grants the window", (f.fungicideDaysLeft or 0) > 0)
    T.ok("P" .. i .. "c and meters a reduction", applied > 0)
    metered[i] = applied
  end)
end
group("P4", function()
  -- Max over partners: the strobilurin (0) adds nothing and does not drag tebuconazole (.40)
  -- down, so the mix meters about what tebuconazole alone meters (the two jugs differ a
  -- little through the pass's dose arithmetic, not through the catalog), where the strobilurin
  -- alone meters nothing (Z6c).
  T.ok("P4 the mix meters within 5% of what tebuconazole alone meters on head blight",
    metered[1] ~= nil and metered[3] ~= nil and math.abs(metered[3] - metered[1]) <= 0.05 * metered[1])
end)

group("E", function()
  local f = spray("SULFUR", "verticillium_wilt", { window = 6 })
  T.ok("E1 a zero pass leaves a window another product gave as it was (it only counts down by days)", (f.fungicideDaysLeft or 0) == 6)
  local f2 = spray("PROPICONAZOLE", "septoria_tritici", { window = 1 })
  T.ok("E2 a working pass lengthens it", (f2.fungicideDaysLeft or 0) > 1)
end)

PSW.restore()
