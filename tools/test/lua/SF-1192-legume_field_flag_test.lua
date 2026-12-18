-- SF-1192-legume_field_flag_test.lua
--
-- #1192 part b: getFieldInfo publishes nitrogenExempt, true while soybean or pea
-- stands at the field centre (growth state 2 to the last harvest-ready state), and
-- every Soil judgement of N on the field follows it: the N status word ("Good"),
-- the FERT flag, the urgency (N deficit 0, average still over 7 terms), the urgency
-- map layer, the crop relationship report (N IDEAL, exempt = true), the merged PDA
-- block, the Soil Treatment advice, the plan rows and the console.
--
-- Before the change (bafc47b0) every one of these judged N with crop-blind cut-offs:
-- a soybean at N 5 read "Poor", FERT, high urgency and "Apply UREA or UAN32".
--
-- The live crop is read the way the engine allows (a new FieldState, update at the
-- field label), modelled in SF-1192-legume_world.lua with the base-game state
-- numbers the in-game seed probe confirmed (soybean 7 / 8 / 9, pea 5 / 6 / 7).
--
-- Groups:
--   F  the flag (AC 1, 2): crops, states, fallbacks, map-only state, no fruit
--   S  status, FERT, urgency (AC 3, 4, 11): exempt equals the same field at N 50;
--      state 1 and harvested equal today's values; the flip at harvest
--   U  the urgency layer equals getFieldUrgency (AC 5); without an id N counts
--   R  the relationship report, FIELD_REPORT and LOCAL (AC 6)
--   T  the treatment advice and the plan rows (AC 7)
--   M  the merged PDA block
--   C  the console
--   X  the flag drives every surface here (AC 12): forced true on wheat, forced
--      false on standing soybean
--   L  land and farm cases (spec section 5)
--!load: tools/test/lua/SF-1192-legume_world.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/NExempt.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/settings/SoilSettingsGUI.lua, src/ui/RfPdaSoilMerge.lua, src/ui/SoilTreatmentDialog.lua, src/ui/SoilTreatmentRates.lua

SoilLogger.info = function() end
SoilLogger.warning = function() end
SoilLogger.debug = function() end

local group = SF1192.group
local FID = 21

-- One field (farmland FID), label at (50, 50), the given crop and state under it.
local function world(fruit, state, n, p, k, over)
  if fruit then
    SF1192.setGround({ { x0 = 0, x1 = 100, z0 = 0, z1 = 100, fruit = fruit, state = state } })
  else
    SF1192.setGround({})
  end
  SF1192.setFields({ { id = FID, x = 50, z = 50 } })
  g_fieldManager.farmlandIdFieldMapping = { [FID] = g_fieldManager.fields[1] }
  local f = SF1192.field(n, p, k, over)
  f.pH = 6.8
  local sys = SF1192.newSys({ [FID] = f })
  sys.vmAvailable = function() return false end
  sys.valueMaps = { available = false }
  sys.targetApplication = TargetApplication.new(sys)
  g_SoilFertilityManager = { soilSystem = sys, settings = { enabled = true, replenishmentRate = 3 } }
  return sys, f
end

-- =====================================================================
-- F. The flag
-- =====================================================================
group("F", function()
  for st = 1, 10 do
    world(SF1192.SOYBEAN, st, 10, 50, 55)
    local info = g_SoilFertilityManager.soilSystem:getFieldInfo(FID)
    local want = st >= 2 and st <= 7
    T.eq("F soybean state " .. st .. (want and " stands" or " does not stand"), info and info.nitrogenExempt, want)
    T.eq("F soybean state " .. st .. " isNitrogenExemptNow agrees", g_SoilFertilityManager.soilSystem:isNitrogenExemptNow(FID), want)
  end
  for st = 1, 7 do
    for _, fr in ipairs({ { "pea", SF1192.PEA }, { "peas", SF1192.PEAS } }) do
      world(fr[2], st, 10, 50, 55)
      local want = st >= 2 and st <= 5
      T.eq("F " .. fr[1] .. " state " .. st, g_SoilFertilityManager.soilSystem:getFieldInfo(FID).nitrogenExempt, want)
    end
  end
  for _, fr in ipairs({ { "green bean", SF1192.GREENBEAN }, { "beans", SF1192.BEANS }, { "clover", SF1192.CLOVER }, { "wheat", SF1192.WHEAT } }) do
    for st = 1, 6 do
      world(fr[2], st, 10, 50, 55)
      T.eq("F " .. fr[1] .. " state " .. st .. " is never exempt", g_SoilFertilityManager.soilSystem:getFieldInfo(FID).nitrogenExempt, false)
    end
  end
  world(nil, 0, 10, 50, 55, { sownCrop = "SOYBEAN" })
  T.eq("F sownCrop only (nothing at the centre) is not exempt", g_SoilFertilityManager.soilSystem:getFieldInfo(FID).nitrogenExempt, false)
  world(nil, 0, 10, 50, 55, { lastCrop = "SOYBEAN" })
  T.eq("F lastCrop only is not exempt", g_SoilFertilityManager.soilSystem:getFieldInfo(FID).nitrogenExempt, false)
  world(nil, 0, 10, 50, 55)
  T.eq("F no fruit is not exempt", g_SoilFertilityManager.soilSystem:getFieldInfo(FID).nitrogenExempt, false)
  -- The flag is a boolean even when the engine field is missing.
  local sys = world(SF1192.SOYBEAN, 4, 10, 50, 55)
  g_fieldManager.fields = {}
  T.eq("F no engine field: false, a boolean", sys:getFieldInfo(FID).nitrogenExempt, false)
  -- NExempt.isStanding directly
  local soy = SF1192.DESCS[SF1192.SOYBEAN]
  T.eq("F isStanding nil desc", NExempt.isStanding(nil, 4), false)
  T.eq("F isStanding nil state", NExempt.isStanding(soy, nil), false)
  T.eq("F isStanding state 0", NExempt.isStanding(soy, 0), false)
  T.eq("F isStanding desc without maxHarvestingGrowthState",
       NExempt.isStanding({ name = "SOYBEAN" }, 4), false)
end)

-- =====================================================================
-- S. Status, FERT, urgency
-- =====================================================================
local function snapshot(sys)
  local info = sys:getFieldInfo(FID)
  return { status = info.nitrogen.status, fert = info.needsFertilization, urg = sys:getFieldUrgency(FID),
           exempt = info.nitrogenExempt }
end

group("S", function()
  local sys = world(SF1192.SOYBEAN, 4, 5, 50, 55)
  local s = snapshot(sys)
  T.eq("S1 exempt soybean at N 5: status Good", s.status, "Good")
  T.eq("S1 exempt soybean at N 5: no FERT", s.fert, false)
  local sys50 = world(SF1192.SOYBEAN, 4, 50, 50, 55)
  T.near("S1 urgency equals the same field at N 50", s.urg, snapshot(sys50).urg, 1e-9)
  T.ok("S1 urgency still averages over 7 terms (P, K, pH at target: 0)", s.urg == 0)
  -- P short on the exempt field: urgency is P's share over 7, not over 6.
  local sysP = world(SF1192.SOYBEAN, 4, 5, 20, 55)
  -- Assumption T (SF-1192-legume_world.lua): urgency takes P's deficit below the
  -- field's P level: 50 on development; with #1209 the level getFieldInfo publishes
  -- (needLevels.P). Either way N adds nothing and the sum is over 7 terms.
  local infoP = sysP:getFieldInfo(FID)
  local levelP = (infoP.needLevels and infoP.needLevels.P) or SoilConstants.YIELD_SENSITIVITY.OPTIMAL_THRESHOLD
  local pExact = (infoP.phosphorus.exact or infoP.phosphorus.value)
  T.near("S2 urgency with P 20 is P's deficit over 7 terms", sysP:getFieldUrgency(FID),
         math.max(0, levelP - pExact) / levelP / 7 * 100, 1e-9)
  if levelP == 50 then
    T.near("S2b [T50] that is (0.6/7)*100", sysP:getFieldUrgency(FID), 0.6 / 7 * 100, 1e-9)
  end
  T.eq("S2 P short still asks for fertilizer", sysP:getFieldInfo(FID).needsFertilization, true)

  -- Today's values: the same soil with the flag forced off.
  for _, st in ipairs({ 1, 8, 9, 10 }) do
    local a = world(SF1192.SOYBEAN, st, 5, 50, 55)
    local got = snapshot(a)
    local b = world(SF1192.SOYBEAN, st, 5, 50, 55)
    b._nitrogenExemptFor = function() return false end
    local want = snapshot(b)
    T.eq("S3 state " .. st .. " status is today's", got.status, want.status)
    T.eq("S3 state " .. st .. " status is Poor", got.status, "Poor")
    T.eq("S3 state " .. st .. " FERT is today's (true)", got.fert, true)
    T.near("S3 state " .. st .. " urgency is today's", got.urg, want.urg, 1e-9)
  end

  -- AC 11: the flip at harvest.
  local before = snapshot(world(SF1192.SOYBEAN, 7, 10, 50, 55))
  local after = snapshot(world(SF1192.SOYBEAN, 9, 10, 50, 55))
  T.eq("S4 state 7 at N 10: Good", before.status, "Good")
  T.eq("S4 state 7 at N 10: no FERT", before.fert, false)
  T.eq("S4 harvested at N 10: Poor", after.status, "Poor")
  T.eq("S4 harvested at N 10: FERT", after.fert, true)
  T.ok("S4 harvested: urgency rises", after.urg > before.urg)
  T.near("S4 the rise is N's share, (0.8/7)*100", after.urg - before.urg, 0.8 / 7 * 100, 1e-9)
  -- P and K keep their own status words on an exempt field.
  local pk = world(SF1192.SOYBEAN, 4, 5, 10, 10):getFieldInfo(FID)
  T.eq("S5 exempt field, P 10: P Poor", pk.phosphorus.status, "Poor")
  T.eq("S5 exempt field, K 10: K Poor", pk.potassium.status, "Poor")
  T.eq("S5 the N reading is still the soil value", pk.nitrogen.value, 5)
end)

-- =====================================================================
-- U. The urgency layer
-- =====================================================================
group("U", function()
  for _, case in ipairs({ { SF1192.SOYBEAN, 4, "exempt" }, { SF1192.SOYBEAN, 1, "state 1" }, { SF1192.WHEAT, 4, "wheat" } }) do
    local sys, f = world(case[1], case[2], 10, 30, 35)
    T.near("U " .. case[3] .. ": _vmComputeUrgency equals getFieldUrgency",
           sys:_vmComputeUrgency(f, FID), sys:getFieldUrgency(FID), 1e-9)
    T.near("U " .. case[3] .. ": _vmDisplayValues carries it",
           sys:_vmDisplayValues(f, FID).urgency, sys:getFieldUrgency(FID), 1e-9)
  end
  local sys, f = world(SF1192.SOYBEAN, 4, 10, 30, 35)
  T.ok("U a call without an id keeps the N term", sys:_vmComputeUrgency(f) > sys:_vmComputeUrgency(f, FID))
  -- The mirror's own call site passes the id (production path, not the helper): the
  -- field is seeded at state 1, the crop comes up, and the next mirror round paints
  -- the N share off the urgency layer.
  local msys, mf = world(SF1192.SOYBEAN, 1, 10, 50, 55)
  local deltas = {}
  msys.valueMaps = { available = true,
                     applyDeltaToPolygon = function(_s, key, _v, delta) deltas[key] = (deltas[key] or 0) + delta; return delta end,
                     paintPolygon = function() end }
  msys.vmAvailable = function() return true end
  msys._getFieldPolyVerts = function() return { { x = 0, z = 0 }, { x = 1, z = 0 }, { x = 0, z = 1 } } end
  msys._zoneYieldOwnsYieldLayer = function() return false end
  local before = msys:getFieldUrgency(FID)
  local ok1 = pcall(function() msys:_vmMirrorDisplayField(FID, mf) end)
  SF1192.setGround({ { x0 = 0, x1 = 100, z0 = 0, z1 = 100, fruit = SF1192.SOYBEAN, state = 2 } })
  local after = msys:getFieldUrgency(FID)
  local ok2, err2 = pcall(function() msys:_vmMirrorDisplayField(FID, mf) end)
  T.ok("U [reached] the mirror ran twice: " .. tostring(err2), ok1 and ok2)
  T.ok("U emergence lowers the field urgency", after < before)
  T.near("U the mirror painted the drop onto the urgency layer", deltas.urgency, after - before, 1e-9)
end)

-- =====================================================================
-- R. The relationship report
-- =====================================================================
group("R", function()
  local sys = world(SF1192.SOYBEAN, 4, 10, 50, 55)
  local ta = sys.targetApplication
  local rep = ta:getCropNutrientRelationship(FID)
  T.eq("R1 [reached] FIELD_REPORT for soybean", rep and rep.cropKey, "soybean")
  T.eq("R1 N IDEAL on exempt", rep.nutrients.N.relationship, TargetNutrientCore.REL.IDEAL)
  T.eq("R1 N exempt = true", rep.nutrients.N.exempt, true)
  T.ok("R1 N window kept", rep.nutrients.N.lower ~= nil and rep.nutrients.N.upper ~= nil)
  T.eq("R1 P not marked exempt", rep.nutrients.P.exempt, nil)
  local sys1 = world(SF1192.SOYBEAN, 1, 10, 50, 55)
  local rep1 = sys1.targetApplication:getCropNutrientRelationship(FID)
  T.ok("R2 state 1: N not IDEAL at N 10", rep1.nutrients.N.relationship ~= TargetNutrientCore.REL.IDEAL)
  T.ok("R2 state 1: N not exempt", not rep1.nutrients.N.exempt)
  -- LOCAL: the point read decides, not the field.
  sys.valueMaps = { available = true, getGrainMetres = function() return 2.0 end,
                    readValueAtWorld = function(_s, key) if key == "nitrogen" then return 10 end return 50 end }
  SF1192.setGround({
    { x0 = 0, x1 = 50, z0 = 0, z1 = 100, fruit = SF1192.SOYBEAN, state = 4 },
    { x0 = 50, x1 = 100, z0 = 0, z1 = 100, fruit = SF1192.SOYBEAN, state = 1 },
  })
  local loc = ta:getCropNutrientRelationship(FID, 10, 10)
  T.eq("R3 LOCAL standing point: N IDEAL", loc.nutrients.N.relationship, TargetNutrientCore.REL.IDEAL)
  T.eq("R3 LOCAL standing point: exempt", loc.nutrients.N.exempt, true)
  local loc1 = ta:getCropNutrientRelationship(FID, 70, 10)
  T.ok("R3 LOCAL state-1 point: not exempt", not loc1.nutrients.N.exempt)
  T.ok("R3 LOCAL state-1 point: not IDEAL at N 10", loc1.nutrients.N.relationship ~= TargetNutrientCore.REL.IDEAL)
  -- SeasonalCropStress's relationshipAvailability maps an all-IDEAL report to 1.0
  -- (FS25_SeasonalCropStress CropStressModifier.lua :321-346, read, not loaded here):
  -- every relationship value here is one SCS already parses.
  local known = {}
  for _, v in pairs(TargetNutrientCore.REL) do known[v] = true end
  T.ok("R4 no new relationship value", known[rep.nutrients.N.relationship] == true)
end)

-- =====================================================================
-- T. Treatment advice and plan rows
-- =====================================================================
local function planHasN(rows)
  for _, r in ipairs(rows or {}) do if r.nutrient == "N" then return true end end
  return false
end

group("T", function()
  world(SF1192.SOYBEAN, 4, 5, 50, 55)
  local rx = SoilTreatmentDialog.buildPrescription(FID)
  T.ok("T1 [reached] the prescription was built", rx ~= nil and rx.n ~= nil)
  local nText = rx and rx.n and (rx.n.text or rx.n[1]) or ""
  T.ok("T1 exempt: the N line is the muted not-needed line (" .. tostring(nText) .. ")",
       tostring(nText):find("not needed", 1, true) ~= nil)
  T.ok("T1 exempt: no N product named", not tostring(nText):find("UREA", 1, true) and not tostring(nText):find("UAN", 1, true))
  T.eq("T2 exempt: no N row in the plan", planHasN(SoilTreatmentRates.buildPlanTableRows(FID)), false)

  world(SF1192.SOYBEAN, 1, 5, 50, 55)
  local rx1 = SoilTreatmentDialog.buildPrescription(FID)
  local t1 = rx1 and rx1.n and (rx1.n.text or rx1.n[1]) or ""
  T.ok("T3 state 1: today's N advice (" .. tostring(t1) .. ")", tostring(t1):find("not needed", 1, true) == nil)
  T.eq("T4 state 1: the N row returns", planHasN(SoilTreatmentRates.buildPlanTableRows(FID)), true)
end)

-- =====================================================================
-- M. The merged PDA block
-- =====================================================================
group("M", function()
  local function info(n, exempt, area)
    return { fieldArea = area or 1, nitrogenExempt = exempt,
             nitrogen = { value = n, status = exempt and "Good" or (n < 30 and "Poor" or "Good") },
             phosphorus = { value = 50, status = "Good" }, potassium = { value = 50, status = "Good" } }
  end
  local all = RfPdaSoilMerge.aggregateInfo({ info(5, true), info(15, true) })
  T.eq("M1 every member exempt: Good", all.nitrogen.status, "Good")
  T.eq("M1 every member exempt: the block is exempt", all.nitrogenExempt, true)
  T.eq("M1 the reading is the area-weighted soil value", all.nitrogen.value, 10)
  local mix = RfPdaSoilMerge.aggregateInfo({ info(5, true, 1), info(10, false, 1) })
  T.eq("M2 mixed: the N value is the block's area-weighted reading", mix.nitrogen.value, 7)
  T.eq("M2 mixed: the status is judged on the wheat member (N 10: Poor)", mix.nitrogen.status, "Poor")
  -- The judgement uses the non-exempt member's own crop targets, not the exempt lead's.
  local lead = info(5, true, 1); lead.cropTargets = { N = { min = 15, opt = 30 } }
  local wheatM = info(35, false, 1); wheatM.cropTargets = { N = { min = 40, opt = 60 } }
  local mt = RfPdaSoilMerge.aggregateInfo({ lead, wheatM })
  T.eq("M2b mixed: wheat at N 35 is Fair against its own target, not Good against soybean's", mt.nitrogen.status, "Fair")
  T.eq("M2 mixed: the block is not exempt", mix.nitrogenExempt, false)
  local none = RfPdaSoilMerge.aggregateInfo({ info(60, false, 1), info(10, false, 3) })
  T.eq("M3 no exempt member: today's area-weighted N", none.nitrogen.value, 22)
  T.eq("M3 no exempt member: today's status (Poor)", none.nitrogen.status, "Poor")
end)

-- =====================================================================
-- C. The console
-- =====================================================================
group("C", function()
  world(SF1192.SOYBEAN, 4, 5, 50, 55)
  local gui = SoilSettingsGUI.new()
  local fc = tostring(gui:consoleCommandFieldForecast(tostring(FID)))
  T.ok("C1 forecast on exempt: no Apply Nitrogen", not fc:find("Apply Nitrogen", 1, true))
  local fi = tostring(gui:consoleCommandFieldInfo(tostring(FID)))
  T.ok("C2 field info prints the flag", fi:find("Nitrogen Exempt (soybean or pea standing): Yes", 1, true) ~= nil)
  world(SF1192.SOYBEAN, 1, 5, 50, 55)
  T.ok("C3 forecast at state 1: Apply Nitrogen", tostring(gui:consoleCommandFieldForecast(tostring(FID))):find("Apply Nitrogen", 1, true) ~= nil)
  T.ok("C4 field info at state 1: No", tostring(gui:consoleCommandFieldInfo(tostring(FID))):find("standing): No", 1, true) ~= nil)
end)

-- =====================================================================
-- X. The flag drives every surface in this file
-- =====================================================================
local function surfaces(sys)
  local info = sys:getFieldInfo(FID)
  local rx = SoilTreatmentDialog.buildPrescription(FID)
  local nText = rx and rx.n and (rx.n.text or rx.n[1]) or ""
  local rep = sys.targetApplication:getCropNutrientRelationship(FID)
  local f = sys.fieldData[FID]
  return {
    status = info.nitrogen.status, fert = info.needsFertilization,
    urg = sys:getFieldUrgency(FID), vm = sys:_vmComputeUrgency(f, FID),
    adviceQuiet = tostring(nText):find("not needed", 1, true) ~= nil,
    planN = planHasN(SoilTreatmentRates.buildPlanTableRows(FID)),
    relIdeal = rep.nutrients.N.relationship == TargetNutrientCore.REL.IDEAL,
    forecastN = tostring(SoilSettingsGUI.new():consoleCommandFieldForecast(tostring(FID))):find("Apply Nitrogen", 1, true) ~= nil,
  }
end

group("X", function()
  local sys = world(SF1192.WHEAT, 4, 10, 50, 55)
  sys._nitrogenExemptFor = function() return true end
  local q = surfaces(sys)
  T.eq("X1 forced on wheat: status Good", q.status, "Good")
  T.eq("X1 forced on wheat: no FERT", q.fert, false)
  T.eq("X1 forced on wheat: urgency 0", q.urg, 0)
  T.eq("X1 forced on wheat: urgency layer 0", q.vm, 0)
  T.eq("X1 forced on wheat: advice quiet", q.adviceQuiet, true)
  T.eq("X1 forced on wheat: no N plan row", q.planN, false)
  T.eq("X1 forced on wheat: relationship IDEAL", q.relIdeal, true)
  T.eq("X1 forced on wheat: no Apply Nitrogen", q.forecastN, false)

  local soy = world(SF1192.SOYBEAN, 4, 10, 50, 55)
  soy._nitrogenExemptFor = function() return false end
  local a = surfaces(soy)
  T.eq("X2 forced off on soybean: status Poor", a.status, "Poor")
  T.eq("X2 forced off on soybean: FERT", a.fert, true)
  T.ok("X2 forced off on soybean: urgency above 0", a.urg > 0)
  T.ok("X2 forced off on soybean: urgency layer above 0", a.vm > 0)
  T.eq("X2 forced off on soybean: N advice", a.adviceQuiet, false)
  T.eq("X2 forced off on soybean: N plan row", a.planN, true)
  T.eq("X2 forced off on soybean: relationship not IDEAL", a.relIdeal, false)
  T.eq("X2 forced off on soybean: Apply Nitrogen", a.forecastN, true)
end)

-- =====================================================================
-- L. Land and farm cases: the flag is a field fact
-- =====================================================================
group("L", function()
  local owners = { own = 1, other = 2, none = 0 }
  for name, farmId in pairs(owners) do
    local sys = world(SF1192.SOYBEAN, 4, 10, 50, 55)
    g_farmlandManager = {
      getFarmlandOwner = function() return farmId end,
      getFarmlandById = function() return { id = FID, isOwned = farmId ~= 0 } end,
    }
    g_currentMission.getFarmId = function() return 1 end
    T.eq("L " .. name .. " land: the same flag", sys:getFieldInfo(FID).nitrogenExempt, true)
    T.eq("L " .. name .. " land: the same status", sys:getFieldInfo(FID).nitrogen.status, "Good")
  end
  g_farmlandManager = nil
  -- A contract (mission) field: Field Sentry puts it to sleep; the flag is the same.
  local sys = world(SF1192.SOYBEAN, 4, 10, 50, 55)
  FieldSentry_API = { isFieldSimDisabled = function() return true, "npc", false end }
  FieldSentry_Core = { reasonName = function() return "npc" end }
  T.eq("L contract field: the same flag", sys:getFieldInfo(FID).nitrogenExempt, true)
  FieldSentry_API, FieldSentry_Core = nil, nil
  -- A positional read (the Handful, the sprayer panel) carries the field flag.
  T.eq("L positional read carries the field flag", sys:getFieldInfo(FID, 10, 10).nitrogenExempt, true)
  -- The warning may read the crop at the player/vehicle-root sample, but the field-wide pea/soy
  -- nitrogen exemption and growth state remain tied to the field centre.
  SF1192.setGround({
    { x0 = 0, x1 = 20, z0 = 0, z1 = 20, fruit = SF1192.WHEAT, state = 10 },
    { x0 = 0, x1 = 100, z0 = 0, z1 = 100, fruit = SF1192.SOYBEAN, state = 4 },
  })
  g_farmlandManager = { getFarmlandIdAtWorldPosition = function() return FID end }
  local mixed = sys:getFieldInfo(FID, 10, 10)
  T.eq("L under-player stubble does not change field-centre nitrogen exemption", mixed.nitrogenExempt, true)
  T.eq("L under-player stubble does not replace field-centre growth state", mixed.growthState, 4)
  T.eq("L burn warning still follows under-player stubble", mixed.amendBurnRisk, false)
  g_farmlandManager = nil
  -- MP client: the flag is computed on read from the client's own density maps and
  -- synced field values, with no server state; a client without a server object reads it.
  local savedServer = g_server
  g_server = nil
  T.eq("L client read (g_server nil) computes the flag", sys:getFieldInfo(FID).nitrogenExempt, true)
  g_server = savedServer
end)
