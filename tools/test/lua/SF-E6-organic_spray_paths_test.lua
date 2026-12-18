-- SF-E6-organic_spray_paths_test.lua: every spray route reports its input to the
-- organic certification (OrganicCertification:onInputApplied).
--
-- Before: only the fertilizer route (onFertilizerApplied) and the sprayer fungicide route
-- (onFungicideAppliedDirect) called the hook. A herbicide pass (onHerbicideAppliedDirect), an
-- insecticide pass on the direct route (onInsecticideAppliedDirect, the PESTICIDE slot) and the
-- menu and console fungicide (applyNamedFungicide) never did, so a synthetic spray on a
-- transitioning or certified field never counted as a breach.
--
-- ENTRY-POINT BARS: H and P go through the real sprayer hook (HookManager) into the real soil
-- system on the MAINT-166 world rig, with the REAL OrganicCertification on the field; N calls the
-- real applyNamedFungicide. Rows read what the hook was called with (a recording wrapper) and the
-- field's own organic state afterwards.
--
--   H1-H3  herbicide through the hook: the hook gets "HERBICIDE", the field loses status, one breach
--   P1-P3  insecticide direct route (PESTICIDE): same
--   F1-F2  a synthetic fungicide through the hook still breaches (already true, must stay)
--   M1-M3  the multi-tank replay: a herbicide or PESTICIDE in the second tank is reported too
--   N1-N9  applyNamedFungicide: synthetic breaches, SULFUR and COPPER_HYDROXIDE pass, conventional
--          field untouched; a refused call (no host, no standing, a client) reports nothing
--   X1-X4  weed or pest pressure OFF still reports; a conventional field keeps no breach; no
--          organic manager: no error
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/DiseaseSystem.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/OrganicCertification.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, tools/test/lua/MAINT-166-protection_sprayer_world.lua

local group = PSW.group
local PROT = SoilConstants.ORGANIC.STATE_CERTIFIED

-- Give the world's field the real certification and a recorder around its hook.
local function withOrganic(w, state)
  local cert = OrganicCertification.new(w.sys)
  local calls = {}
  local real = cert.onInputApplied
  cert.onInputApplied = function(self, fieldId, name)
    calls[#calls + 1] = { fieldId = fieldId, name = name }
    return real(self, fieldId, name)
  end
  g_SoilFertilityManager.organic = cert
  local f = w:field()
  f.organic = { state = state or PROT, startDay = 0, certifiedDay = 5, breaches = 0 }
  return cert, calls, f
end

group("H herbicide through the hook", function()
  local w = PSW.new({ product = "HERBICIDE", noVww = true })
  local _, calls, f = withOrganic(w)
  w:tick(0.2, w:cells(1, 1))
  T.eq("H0 [reached: one pass ran the real herbicide route]", (f.nutrientBuffer or {})[99991] ~= nil, true)
  T.eq("H1 NAMED: the hook is called once with HERBICIDE", #calls == 1 and calls[1].name or #calls, "HERBICIDE")
  T.eq("H2 NAMED: the certified field lost status", f.organic.state, SoilConstants.ORGANIC.STATE_CONVENTIONAL)
  T.eq("H3 NAMED: one breach is recorded", f.organic.breaches, 1)
end)

group("P insecticide direct route", function()
  local w = PSW.new({ product = "PESTICIDE", noVww = true })
  local _, calls, f = withOrganic(w)
  w:tick(0.2, w:cells(1, 1))
  T.eq("P0 [reached: one pass ran the real insecticide route]", (f.nutrientBuffer or {})[99992] ~= nil, true)
  T.eq("P1 NAMED: the hook is called once with PESTICIDE", #calls == 1 and calls[1].name or #calls, "PESTICIDE")
  T.eq("P2 NAMED: the certified field lost status", f.organic.state, SoilConstants.ORGANIC.STATE_CONVENTIONAL)
  T.eq("P3 NAMED: one breach is recorded", f.organic.breaches, 1)
end)

group("F synthetic fungicide through the hook (already reported)", function()
  local w = PSW.new({ product = "PROPICONAZOLE", noVww = true })
  local _, calls, f = withOrganic(w)
  w:tick(0.2, w:cells(1, 1))
  T.eq("F1 the hook is called once with PROPICONAZOLE", #calls == 1 and calls[1].name or #calls, "PROPICONAZOLE")
  T.eq("F2 the field lost status", f.organic.state, SoilConstants.ORGANIC.STATE_CONVENTIONAL)
end)

group("X edges", function()
  local w = PSW.new({ product = "HERBICIDE", noVww = true })
  local _, calls, f = withOrganic(w)
  w.sys.settings.weedPressure = false
  w:tick(0.2, w:cells(1, 1))
  T.eq("X1 NAMED: weed pressure off still reports the herbicide", #calls == 1 and calls[1].name or #calls, "HERBICIDE")
  -- Conventional field: the hook is called (it decides), nothing changes.
  local w2 = PSW.new({ product = "HERBICIDE", noVww = true })
  local _, calls2, f2 = withOrganic(w2, SoilConstants.ORGANIC.STATE_CONVENTIONAL)
  w2:tick(0.2, w2:cells(1, 1))
  T.eq("X2 a conventional field stays conventional with no breach", f2.organic.state == SoilConstants.ORGANIC.STATE_CONVENTIONAL and f2.organic.breaches, 0)
  -- No organic manager at all (a bench, another mod load order): no error.
  local w3 = PSW.new({ product = "HERBICIDE", noVww = true })
  g_SoilFertilityManager.organic = nil
  local ok = pcall(function() w3:tick(0.2, w3:cells(1, 1)) end)
  T.eq("X3 no organic manager: the pass runs without error", ok, true)
  g_SoilFertilityManager = nil
  local ok2 = pcall(function() w3.sys:onHerbicideAppliedDirect(7, 1.0, 0.2, "HERBICIDE") end)
  T.eq("X5 NAMED: no mod manager at all (early load): the herbicide route runs without error", ok2, true)
end)

group("Y pest pressure off", function()
  local w = PSW.new({ product = "PESTICIDE", noVww = true })
  local _, calls = withOrganic(w)
  w.sys.settings.pestPressure = false
  w:tick(0.2, w:cells(1, 1))
  T.eq("X4 NAMED: pest pressure off still reports the insecticide", #calls == 1 and calls[1].name or #calls, "PESTICIDE")
end)

group("M multi-tank replay", function()
  for _, second in ipairs({ "HERBICIDE", "PESTICIDE" }) do
    local w = PSW.new({ product = "FERTILIZER", secondTank = second, noVww = true })
    local _, calls = withOrganic(w)
    w:tick(0.2, w:cells(1, 1))
    T.ok("M0 [reached: the " .. second .. " tank drained, so the secondary loop ran]", w.units[2].fillLevel < 5000)
    local seen = false
    for _, c in ipairs(calls) do if c.name == second then seen = true end end
    T.ok("M1 NAMED: the second tank's " .. second .. " is reported to the hook", seen)
  end
end)

PSW.restore()

-- N: the menu and console fungicide, called directly (charge = false skips the standing test).
local function newSys(field)
  local s = setmetatable({
    fieldData = { [1] = field },
    settings  = { diseasePressure = true, showNotifications = false },
    fungicideAppliedDay = {}, herbicideAppliedDay = {}, insecticideAppliedDay = {}, lastUpdateDay = 0,
  }, { __index = SoilFertilitySystem })
  s.getOrCreateField = function(self, id) return self.fieldData[id] end
  s._diseaseClimateNow = function() return false, false end
  s._currentSeason = function() return 2 end
  s._currentDay = function() return 100 end
  s._getFieldGrowthFraction = function() return 0.5 end
  return s
end
local function newField(state)
  return { fieldArea = 1.0, resistance = {}, diseasePressure = 50, nutrientBuffer = {},
           nitrogen = 50, phosphorus = 40, potassium = 45, pH = 6.5, organicMatter = 3,
           organic = { state = state or PROT, startDay = 0, certifiedDay = 5, breaches = 0 } }
end
local function withCert(s)
  local cert = OrganicCertification.new(s)
  local calls = {}
  local real = cert.onInputApplied
  cert.onInputApplied = function(self, fieldId, name) calls[#calls + 1] = name; return real(self, fieldId, name) end
  g_SoilFertilityManager = { organic = cert }
  g_server = nil
  return calls
end

group("N applyNamedFungicide", function()
  local f = newField(); local s = newSys(f); local calls = withCert(s)
  local ok = s:applyNamedFungicide(1, "AZOXYSTROBIN", { charge = false })
  T.eq("N0 [reached: the named fungicide applied]", ok, true)
  T.eq("N1 NAMED: the hook is called once with AZOXYSTROBIN", #calls == 1 and calls[1] or #calls, "AZOXYSTROBIN")
  T.eq("N2 NAMED: the certified field lost status", f.organic.state, SoilConstants.ORGANIC.STATE_CONVENTIONAL)

  for _, id in ipairs({ "SULFUR", "COPPER_HYDROXIDE" }) do
    local f2 = newField(); local s2 = newSys(f2); local c2 = withCert(s2)
    local ok2 = s2:applyNamedFungicide(1, id, { charge = false })
    T.eq("N3 [reached: " .. id .. " applied]", ok2, true)
    T.eq("N3 NAMED: " .. id .. " is reported and keeps the field certified", (#c2 == 1 and c2[1] == id) and f2.organic.state or "wrong", PROT)
  end

  local f3 = newField(SoilConstants.ORGANIC.STATE_CONVENTIONAL); local s3 = newSys(f3); withCert(s3)
  s3:applyNamedFungicide(1, "AZOXYSTROBIN", { charge = false })
  T.eq("N4 a conventional field has no breach", f3.organic.breaches, 0)

  local f4 = newField(); f4.hostLive = false; local s4 = newSys(f4); local c4 = withCert(s4)
  local ok4, key = s4:applyNamedFungicide(1, "AZOXYSTROBIN", { charge = false })
  T.eq("N5 [reached: refused for no host]", key, "sf_treat_no_host")
  T.eq("N5 NAMED: a refused treatment reports nothing and the field keeps status", #c4 == 0 and f4.organic.state, PROT)

  local f5 = newField(); local s5 = newSys(f5); local c5 = withCert(s5)
  local _, key5 = s5:applyNamedFungicide(1, "NOT_A_CHEMICAL", { charge = false })
  T.eq("N6 an unknown chemical is refused and reports nothing", (key5 == "sf_treat_bad_chem") and #c5, 0)

  -- a call with no standing (charge not false, no acting farm) is refused before anything is written
  local f6 = newField(); local s6 = newSys(f6); local c6 = withCert(s6)
  local ok6, key6 = s6:applyNamedFungicide(1, "AZOXYSTROBIN", {})
  T.eq("N7 [reached: refused for no standing]", key6, "sf_treat_no_standing")
  T.eq("N7 NAMED: a call with no standing reports nothing and the field keeps status", #c6 == 0 and f6.organic.state, PROT)

  -- a multiplayer client only sends the request; the server applies and reports
  local f7 = newField(); local s7 = newSys(f7); local c7 = withCert(s7)
  local sent = 0
  g_currentMission = { missionDynamicInfo = { isMultiplayer = true } }
  g_server = nil
  g_client = { getServerConnection = function() return { sendEvent = function() sent = sent + 1 end } end }
  SoilTreatFieldEvent = { new = function() return {} end }
  local ok7, key7 = s7:applyNamedFungicide(1, "AZOXYSTROBIN", { charge = false })
  T.eq("N8 [reached: a client sent the request]", key7 == "sf_treat_sent" and sent, 1)
  T.eq("N8 NAMED: a client reports nothing locally", #c7 == 0 and f7.organic.state, PROT)
  g_currentMission, g_client, SoilTreatFieldEvent = nil, nil, nil

  -- charge = false (a hired worker or another mod's treatment on the farm's own land) is a real application:
  -- it counts, the same as the sprayer route does for a worker's pass
  local f8 = newField(); local s8 = newSys(f8); local c8 = withCert(s8)
  s8:applyNamedFungicide(1, "AZOXYSTROBIN", { charge = false })
  T.eq("N9 a treatment with charge = false is reported like any other", #c8, 1)
end)
