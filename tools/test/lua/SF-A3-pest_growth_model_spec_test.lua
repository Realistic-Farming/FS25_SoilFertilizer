-- SF-A3-pest_growth_model_spec_test.lua: the in-season pest model (spec SF-A3 pest
-- growth, section 2 rules 1 to 11 and section 7), engine calibration.
--
-- Before this change the daily pass added (tier rate x season x crop x tuning + rain
-- bonus) x timeFactor to pestPressure, so a year under a host added about 8 to 12
-- points, the yield tiers at 20/50/75 were never reached, rain raised pests and an
-- insecticide pass protected for 30 season-scaled days. Now: a logistic step with
-- immigration in sub-steps of at most one real day, driven by temperature, crop stage,
-- natural enemies, rain (x0.7) and a regional pest year; the yield loss is the season
-- injury J.
--
-- The host read (the shared host step) is stubbed in every row: a row sets hostCrop,
-- hostLive and the growth state on the field, as the read would.
-- Every row drives the real functions (SoilFertilitySystem:_pestGrow, _pestYearStep,
-- _pestTempSnapshot, _processOneDailyField, updateDailySoil, saveToXMLFile /
-- loadFromXMLFile, getSoilStateTable / applySoilStateTable). Constants are the built
-- SoilConstants.PEST_GROWTH; rows that need a round number (G3) override one value and
-- put it back.
--
-- Acceptance rows: G1 f(T); G2 sub-steps; G3 logistic; G4 ripening; G5 injury and
-- loss; G6 generalist part; G7b protection stops growth for 10 real days; G8 rain;
-- G9 year step; G11 the shared yield helper does not read pests; G13 two farms; G14
-- contract fields freeze; G15 save and load; G16 derived insecticideDaysLeft; G19 slept
-- field; G21 cells; G22 temperature snapshot.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/config/SettingsSchema.lua, src/settings/Settings.lua, src/DiseaseSystem.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end
getXMLBool = getXMLBool or function(h, k) if h then return h[k] end end
setXMLBool = setXMLBool or function(h, k, v) if h then h[k] = v end end

local PG = SoilConstants.PEST_GROWTH
local GROUP_N = 0
local function group(name, fn)
  GROUP_N = GROUP_N + 1
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " ran to its end without a Lua error", false, tostring(err)) end
end

local function newSys(opts)
  opts = opts or {}
  g_currentMission = { environment = { currentDay = 1, daysPerPeriod = opts.dpm or 1, currentSeason = 2,
                                       currentPeriod = 4 },
                       missionInfo = {}, time = 0 }
  FieldSentry_API, FieldSentry_Core = nil, nil
  local settings = Settings.new({})
  local sys = setmetatable({ fieldData = {}, settings = settings, _dailyBatchDay = 1, _dailyBatchSeason = 2,
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {} },
    { __index = SoilFertilitySystem })
  sys.getEffectiveRainScale = function() return opts.rain and 1 or 0 end
  -- the host read is stubbed: the host a row sets on the field stays (no event)
  sys._carryElapsedMonths = function(_, f) f._carryMonths = 0; return 0 end
  sys._hostStep = function() return {} end
  sys._queueDailyHostReads = function() end
  sys.pestYearBands = { cereal = 1, maize = 1, pulse = 1, brassica = 1, potato = 1 }
  sys._pestBatchTemp = opts.T or 20
  return sys
end

--- A field under a living host at stage u (state / 10).
local function hostField(sys, id, crop, u, own, extra)
  local f = sys:getOrCreateField(id, true)
  f.hostLive, f.hostCrop = true, crop
  f.hostGrowthState, f.hostMinHarvestState = u * 10, 10
  f.pestPressure = own or 0
  f.pestGeneralist = 0
  f.pestEnemies = 1
  f.pestInjury, f.pestInjuryFruit = 0, crop
  for k, v in pairs(extra or {}) do f[k] = v end
  return f
end

--- dpm passes of _pestGrow (one game month).
local function month(sys, f, crop, dpm, u)
  for _ = 1, dpm do sys:_pestGrow(f, crop, 1 / dpm, u) end
end

local function with(tbl, key, val, fn)
  local old = tbl[key]; tbl[key] = val
  local ok, err = pcall(fn)
  tbl[key] = old
  if not ok then error(err, 0) end
end

-- =====================================================================
-- G1. Temperature response
-- =====================================================================
group("G1", function()
  local f = SoilFertilitySystem.pestTempResponse
  local c, m = PG.GROUPS.cereal, PG.GROUPS.maize
  T.eq("G1.1 cereal: 0 at Tb 3", f(3, c), 0)
  T.near("G1.2 cereal: 1 at To 22", f(22, c), 1, 1e-9)
  T.near("G1.3 cereal: linear between (12.5 C gives 0.5)", f(12.5, c), 0.5, 1e-9)
  T.near("G1.4 cereal (aphid-led): falls above To, 0.5 at 26", f(26, c), 0.5, 1e-9)
  T.eq("G1.5 cereal: 0 at Tx 30", f(30, c), 0)
  T.eq("G1.6 maize: 0 at Tb 10", f(10, m), 0)
  T.near("G1.7 maize (cutoff): stays 1 above To (35 C)", f(35, m), 1, 1e-9)
  T.near("G1.8 brassica and potato are cutoff groups, pulse declines", (f(33, PG.GROUPS.brassica) + f(33, PG.GROUPS.potato)) * 10 + f(33, PG.GROUPS.pulse), 20 + 1 / 7, 1e-9)
end)

-- =====================================================================
-- G2. Sub-steps: the month length does not change one month's result
-- =====================================================================
group("G2", function()
  local res = {}
  for _, dpm in ipairs({ 1, 3, 10, 15, 28 }) do
    local sys = newSys({ dpm = dpm, T = 20 })
    local f = hostField(sys, 1, "wheat", 0.8, 3, { pestEnemies = 0.5 })
    month(sys, f, "wheat", dpm, 0.8)
    res[dpm] = f.pestPressure
  end
  T.ok("G2.0 [reached] the month grew the population (" .. res[28] .. ")", res[28] > 5)
  for _, dpm in ipairs({ 1, 3, 10, 15 }) do
    T.ok(string.format("G2.%d NAMED: %d days per month gives the 28-day result within 1%% (%.4f vs %.4f)", dpm, dpm, res[dpm], res[28]),
         math.abs(res[dpm] - res[28]) <= 0.01 * res[28])
  end
end)

-- =====================================================================
-- G3. Logistic: own 1 at R 2.5, f 1, s 1, E 1, dry, no immigration
-- =====================================================================
group("G3", function()
  local pulse = PG.GROUPS.pulse
  with(pulse, "R", 2.5, function() with(pulse, "I", 0, function()
    local sys = newSys({ dpm = 3, T = 27 })
    local f = hostField(sys, 1, "soybean", 0.8, 1, { pestEnemies = 1 })
    month(sys, f, "soybean", 3, 0.8)
    T.near("G3.1 NAMED: one month gives 100 / (1 + 99 e^-2.5) = 10.96", f.pestPressure, 100 / (1 + 99 * math.exp(-2.5)), 0.01)
  end) end)
end)

-- =====================================================================
-- G4. Ripening decline
-- =====================================================================
group("G4", function()
  local sys = newSys({ dpm = 10, T = 25 })
  local f = hostField(sys, 1, "soybean", 1.0, 50)
  month(sys, f, "soybean", 10, 1.0)
  T.near("G4.1 NAMED: soybean ripe (u 1, m 3) multiplies own by e^-3 in one month", f.pestPressure, 50 * math.exp(-3), 1e-6)
end)

-- =====================================================================
-- G5. Injury and loss: wheat held at 40 for a month at heading
-- =====================================================================
group("G5", function()
  local sys = newSys({ dpm = 12, T = 0 })        -- below Tb: no growth, no immigration
  local f = hostField(sys, 1, "wheat", 0.8, 40)
  month(sys, f, "wheat", 12, 0.8)
  T.near("G5.0 [reached] the pressure held at 40", f.pestPressure, 40, 1e-9)
  T.near("G5.1 NAMED: J = 0.8 x (40 - 5) / 20 = 1.4 threshold-months", f.pestInjury, 1.4, 0.05)
  T.near("G5.2 NAMED: loss = 1.4 x 1.4 = 1.96%", sys:_pestDamagePct(f), 1.96, 0.05)
  sys.settings.nutrientCycles = true
  T.near("G5.3 the keep reads the same loss", sys:_pestKeepNow(f, "WHEAT"), 1 - 0.0196, 0.0005)
  sys:_pestRefreshDerived(f)
  T.near("G5.4 the synced percent is the same figure", f.pestDamagePct, 1.96, 0.05)
end)

-- =====================================================================
-- G6. The generalist part: does not multiply, halves each month, a spray leaves it
-- =====================================================================
group("G6", function()
  local sys = newSys({ dpm = 3, T = 25 })
  local f = hostField(sys, 1, "soybean", 0.8, 4, { pestGeneralist = 4 })
  -- all 4 points are the generalist part; immigration off so the own part stays 0
  with(PG.GROUPS.pulse, "I", 0, function()
    month(sys, f, "soybean", 3, 0.8)
  end)
  T.near("G6.1 NAMED: it halves in one month and does not multiply", f.pestGeneralist, 2, 1e-6)
  T.near("G6.2 the pressure is the generalist part only", f.pestPressure, 2, 1e-6)
  f.pestPressure = 12; f.pestGeneralist = 2                  -- own 10
  sys:_pestSpray(f, 1, 1)
  T.near("G6.3 NAMED: a full spray kills 90% of own and leaves the generalist part (1 + 2 = 3)", f.pestPressure, 3, 1e-9)
  T.near("G6.4 the generalist part is unchanged", f.pestGeneralist, 2, 1e-9)
end)

-- =====================================================================
-- G7b. Protection stops growth and immigration for 10 real days at 1, 12, 28 days/month
-- =====================================================================
group("G7b", function()
  -- R 0: immigration only, so the result is I x s x f x (unprotected months).
  with(PG.GROUPS.cereal, "R", 0, function()
    for _, dpm in ipairs({ 1, 12, 28 }) do
      local sys = newSys({ dpm = dpm, T = 22 })
      local f = hostField(sys, 1, "wheat", 0.8, 0, { insecticideMonthsLeft = PG.PROTECT_MONTHS })
      month(sys, f, "wheat", dpm, 0.8)
      T.near(string.format("G7b.%d NAMED: %d d/m: immigration runs only after the first third of the month", dpm, dpm),
             f.pestPressure, PG.GROUPS.cereal.I * (2 / 3), 0.002)
      T.eq(string.format("G7b.%d the residual is used up", dpm), f.insecticideMonthsLeft, 0)
    end
  end)
  -- growth: an own population does not change while protected
  local sys = newSys({ dpm = 12, T = 22 })
  local f = hostField(sys, 1, "wheat", 0.8, 10, { insecticideMonthsLeft = PG.PROTECT_MONTHS })
  for _ = 1, 4 do sys:_pestGrow(f, "wheat", 1 / 12, 0.8) end
  T.near("G7b.4 12 d/m: four passes (10 real days) leave own at 10", f.pestPressure, 10, 1e-9)
  sys:_pestGrow(f, "wheat", 1 / 12, 0.8)
  T.ok("G7b.5 the fifth pass grows again", f.pestPressure > 10)
end)

-- =====================================================================
-- G8. Rain: growth x 0.7, immigration unchanged
-- =====================================================================
group("G8", function()
  local function grow(rain, R, I)
    local out
    with(PG.GROUPS.cereal, "R", R, function() with(PG.GROUPS.cereal, "I", I, function()
      local sys = newSys({ dpm = 30, T = 22, rain = rain })
      local f = hostField(sys, 1, "wheat", 0.8, R > 0 and 10 or 0)
      sys:_pestGrow(f, "wheat", 1 / 30, 0.8)
      out = f.pestPressure
    end) end)
    return out
  end
  local K = 100
  local function rate(p1) return math.log((K / 10 - 1) / (K / p1 - 1)) * 30 end
  T.near("G8.1 NAMED: a rain day grows at 0.7 of the dry rate", rate(grow(true, 1, 0)) / rate(grow(false, 1, 0)), 0.7, 1e-6)
  T.near("G8.2 NAMED: immigration is the same on a rain day", grow(true, 0, 1), grow(false, 0, 1), 1e-12)
end)

-- =====================================================================
-- G9. The regional pest year
-- =====================================================================
group("G9", function()
  local sys = newSys({})
  local env = g_currentMission.environment
  env.currentPeriod = 3
  sys:_pestYearStep()
  T.eq("G9.1 [reached] the first batch rolls year 1", sys.pestYearIndex, 1)
  T.ok("G9.2 a seed was drawn", type(sys.pestYearSeed) == "number" and sys.pestYearSeed > 0)
  local bands = {}
  for k, v in pairs(sys.pestYearBands) do bands[k] = v end
  for p = 4, 11 do env.currentPeriod = p; sys:_pestYearStep() end
  T.eq("G9.3 no roll inside the year", sys.pestYearIndex, 1)
  env.currentPeriod = 2                          -- a skip from period 11 to 2
  sys:_pestYearStep()
  T.eq("G9.4 NAMED: a skip across the year end (11 to 2) rolls once", sys.pestYearIndex, 2)
  sys:_pestYearStep()
  T.eq("G9.5 the same period again does not roll", sys.pestYearIndex, 2)
  -- save and load keep the year and its bands
  local xml = {}
  sys:saveToXMLFile(xml, "soil")
  local bands2 = {}
  for k, v in pairs(sys.pestYearBands) do bands2[k] = v end
  local sys2 = newSys({})
  sys2.pestYearBands = nil
  sys2:loadFromXMLFile(xml, "soil")
  T.eq("G9.6 NAMED: a reload keeps the year index", sys2.pestYearIndex, 2)
  local same = true
  for k, v in pairs(bands2) do if sys2.pestYearBands[k] ~= v then same = false end end
  T.ok("G9.7 NAMED: a reload gives the same bands (no re-roll)", same)
  -- the ledger payload too
  local t = sys:getSoilStateTable()
  local sys3 = newSys({}); sys3.pestYearBands = nil
  sys3:applySoilStateTable(t)
  same = sys3.pestYearIndex == 2
  for k, v in pairs(bands2) do if sys3.pestYearBands[k] ~= v then same = false end end
  T.ok("G9.8 the StateLedger payload keeps the year and its bands", same)
  -- distribution over 10,000 draws
  local n = { [0] = 0, [1] = 0, [2] = 0 }
  local s = newSys({}); s.pestYearSeed = 12345
  for i = 1, 2000 do
    s.pestYearIndex = i; s:_pestYearRoll()
    for _, b in pairs(s.pestYearBands) do n[b] = n[b] + 1 end
  end
  T.ok(string.format("G9.9 NAMED: about 25/50/25 over 10,000 draws (%d/%d/%d)", n[0], n[1], n[2]),
       math.abs(n[0] / 10000 - 0.25) < 0.02 and math.abs(n[1] / 10000 - 0.5) < 0.02 and math.abs(n[2] / 10000 - 0.25) < 0.02)
  -- a bad year is not followed by a fixed pattern: P(bad | bad last year) near 1/4
  local bb, b = 0, 0
  for i = 1, 4000 do
    s.pestYearIndex = i; s:_pestYearRoll(); local prev = s.pestYearBands.cereal
    s.pestYearIndex = i + 1; s:_pestYearRoll()
    if prev == 2 then b = b + 1; if s.pestYearBands.cereal == 2 then bb = bb + 1 end end
  end
  T.ok(string.format("G9.10 consecutive years are independent (P(bad|bad) %.3f)", bb / b), math.abs(bb / b - 0.25) < 0.05)
  T.eq("G9.11 the immigration factor of a bad year is 10", (function() s.pestYearBands = { cereal = 2 }; return s:_pestYearFactor("cereal") end)(), 10)
end)

-- =====================================================================
-- G11. The shared yield helper does not read pestPressure
-- =====================================================================
group("G11", function()
  local sys = newSys({})
  local reads = 0
  local raw = { nitrogen = 60, phosphorus = 60, potassium = 60, organicMatter = 3, pH = 6.5, pestPressure = 90 }
  local spy = setmetatable({}, { __index = function(_, k) if k == "pestPressure" then reads = reads + 1 end return raw[k] end })
  local m90 = sys:_yieldModifierFromNutrients(spy, "WHEAT", 60, 60, 60, 1)
  raw.pestPressure = 0
  local m0 = sys:_yieldModifierFromNutrients(spy, "WHEAT", 60, 60, 60, 1)
  T.eq("G11.1 NAMED: _yieldModifierFromNutrients never reads pestPressure", reads, 0)
  T.eq("G11.2 a pressure of 90 does not change the helper's modifier", m90, m0)
end)

-- =====================================================================
-- G13, G14, G19. The daily pass: farms, contract fields, a slept field
-- =====================================================================
group("G13", function()
  local sys = newSys({ dpm = 3, T = 22 })
  local a = hostField(sys, 1, "wheat", 0.8, 10)
  local b = hostField(sys, 2, "wheat", 0.8, 10)
  a.farmId, b.farmId = 1, 2
  sys:_processOneDailyField(1, a)
  T.ok("G13.0 [reached] the daily pass grew field 1", a.pestPressure > 10)
  T.eq("G13.1 NAMED: field 2 (another farm) did not change by field 1's pass", b.pestPressure, 10)
  a.sessionCoverageFraction = 1
  sys:_pestSpray(a, 1, 1)
  T.eq("G13.2 a spray on field 1 does not touch field 2", b.pestPressure, 10)
end)

group("G14", function()
  local sys = newSys({ dpm = 3, T = 22 })
  local f = hostField(sys, 9, "wheat", 0.8, 10, { pestInjury = 2 })
  FieldSentry_API = { refreshContract = function() end,
                      isFieldSimDisabled = function(id) if id == 9 then return true, "npc", false, {} end return false, nil, false, {} end }
  FieldSentry_Core = { BLACKLIST = { NPC = "npc" } }
  sys:_processOneDailyField(9, f)
  T.eq("G14.1 NAMED: an NPC-contract field: no growth", f.pestPressure, 10)
  T.eq("G14.2 and no injury", f.pestInjury, 2)
  FieldSentry_API, FieldSentry_Core = nil, nil
  -- no host stored (unowned land, bare ground): no growth
  local g = sys:getOrCreateField(10, true); g.pestPressure = 0; g.hostLive = false; g.hostCrop = nil
  sys:_processOneDailyField(10, g)
  T.eq("G14.3 no stored host: no growth (immigration needs a host)", g.pestPressure, 0)
  local h = hostField(sys, 11, "grass", 0.5, 0)
  sys:_processOneDailyField(11, h)
  T.eq("G14.4 a non-crop host (grass): no growth", h.pestPressure, 0)
end)

group("G19", function()
  local sys = newSys({ dpm = 3, T = 22 })
  local f = hostField(sys, 5, "wheat", 0.8, 30, { pestInjury = 2 })
  FieldSentry_API = { refreshContract = function() end,
                      isFieldSimDisabled = function(id) if id == 5 then return true, "manual", false, {} end return false, nil, false, {} end }
  FieldSentry_Core = { BLACKLIST = { NPC = "npc", MANUAL = "manual" } }
  sys:_processOneDailyField(5, f)
  T.eq("G19.1 a slept field does not grow", f.pestPressure, 30)
  T.eq("G19.2 NAMED: a slept field keeps its injury J", f.pestInjury, 2)
  FieldSentry_API, FieldSentry_Core = nil, nil
end)

-- =====================================================================
-- G15. Save and load
-- =====================================================================
group("G15", function()
  local sys = newSys({ dpm = 3 })
  local f = hostField(sys, 3, "maize", 0.5, 30, { pestGeneralist = 4, pestInjury = 1.7, pestEnemies = 0.42,
    insecticideMonthsLeft = 0.2, pestHostMonths = 2.5, frozenPestKeep = 0.95, frozenPestKeepFruit = "maize" })
  local xml = {}
  sys:saveToXMLFile(xml, "soil")
  local s2 = newSys({ dpm = 3 })
  s2:loadFromXMLFile(xml, "soil")
  local g = s2.fieldData[3]
  local okAll = g ~= nil and math.abs(g.pestPressure - 30) < 1e-6 and math.abs(g.pestGeneralist - 4) < 1e-6
    and math.abs(g.pestInjury - 1.7) < 1e-6 and g.pestInjuryFruit == "maize" and math.abs(g.pestEnemies - 0.42) < 1e-6
    and math.abs(g.insecticideMonthsLeft - 0.2) < 1e-6 and math.abs(g.pestHostMonths - 2.5) < 1e-6
    and math.abs(g.frozenPestKeep - 0.95) < 1e-6 and g.frozenPestKeepFruit == "maize"
  T.ok("G15.1 NAMED: XML round trip keeps pestPressure, pestGeneralist, J, its crop, E, the residual and the keep", okAll)
  T.near("G15.2 the damage percent is restored from J (maize k 3: 5.1)", g.pestDamagePct, 5.1, 1e-6)
  local t = sys:getSoilStateTable()
  local s3 = newSys({ dpm = 3 }); s3:applySoilStateTable(t)
  local h = s3.fieldData[3]
  T.ok("G15.3 NAMED: StateLedger round trip keeps the same fields", h ~= nil and math.abs(h.pestGeneralist - 4) < 1e-6
    and math.abs(h.pestInjury - 1.7) < 1e-6 and h.pestInjuryFruit == "maize" and math.abs(h.insecticideMonthsLeft - 0.2) < 1e-6
    and math.abs(h.frozenPestKeep - 0.95) < 1e-6)
  -- an old save: no growth keys
  local old = { }
  old["soil.field(0)#id"] = 4
  old["soil.field(0)#pestPressure"] = 25
  old["soil.field(0)#insecticideDaysLeft"] = 20
  local s4 = newSys({ dpm = 3 }); s4:loadFromXMLFile(old, "soil")
  local o = s4.fieldData[4]
  T.ok("G15.4 NAMED: an old save: generalist 0, J 0, E 0.5, residual min(1/3, 20 / 3 days)",
       o.pestGeneralist == 0 and o.pestInjury == 0 and o.pestEnemies == 0.5 and math.abs(o.insecticideMonthsLeft - 1 / 3) < 1e-9)
  T.eq("G15.5 an old save keeps its pressure (all of it the field's own)", o.pestPressure, 25)
end)

-- =====================================================================
-- G16. insecticideDaysLeft derived from the months left
-- =====================================================================
group("G16", function()
  for _, c in ipairs({ { 1, 1 }, { 3, 1 }, { 28, 10 } }) do
    local sys = newSys({ dpm = c[1] })
    local f = hostField(sys, 1, "wheat", 0.8, 0)
    f.sessionCoverageFraction = 1
    sys:_grantCropProtection(1, f, "insecticide")
    T.near(string.format("G16.%d the grant is 1/3 month at %d d/m (no season scaling)", c[1], c[1]), f.insecticideMonthsLeft, 1 / 3, 1e-12)
    T.eq(string.format("G16.%d NAMED: insecticideDaysLeft = ceil(1/3 x %d) = %d", c[1], c[1], c[2]), f.insecticideDaysLeft, c[2])
  end
  local sys = newSys({ dpm = 3 })
  local f = hostField(sys, 1, "wheat", 0.8, 0)
  f.sessionCoverageFraction = 1
  sys:_grantCropProtection(1, f, "insecticide")
  sys:_processOneDailyField(1, f)
  T.eq("G16.4 NAMED: at 3 d/m the flag lasts one game day", f.insecticideDaysLeft, 0)
  -- with Time Guard present (the season-scaling authority) the residual is still 10 real days
  for _, c in ipairs({ { 3, 1, "5" }, { 28, 10, "6" } }) do
    local s2 = newSys({ dpm = c[1] })
    g_currentMission.timeGuard = { getContext = function() return { daysPerPeriod = c[1] } end }
    local g = hostField(s2, 1, "wheat", 0.8, 0)
    g.sessionCoverageFraction = 1
    s2:_grantCropProtection(1, g, "insecticide")
    T.near(string.format("G16.%sa NAMED: with Time Guard at %d d/m the residual is not season-scaled (1/3 month)", c[3], c[1]),
           g.insecticideMonthsLeft, 1 / 3, 1e-12)
    T.eq(string.format("G16.%sb and the flag shows %d day(s)", c[3], c[2]), g.insecticideDaysLeft, c[2])
    g_currentMission.timeGuard = nil
  end
end)

-- =====================================================================
-- G21. Cells follow the field value
-- =====================================================================
group("G21", function()
  local sys = newSys({ dpm = 3, T = 22 })
  local f = hostField(sys, 1, "wheat", 0.8, 20)
  f.zoneData = { a = { pestPressure = 10 }, b = { pestPressure = 30 }, c = { pestPressure = 50 }, d = { pestPressure = 0 } }
  sys:_processOneDailyField(1, f)
  local sum, n = 0, 0
  for _, c in pairs(f.zoneData) do sum = sum + c.pestPressure; n = n + 1 end
  T.near("G21.1 NAMED: after a pass the cell mean is the field value", sum / n, f.pestPressure, 1e-9)
  T.ok("G21.2 the SF-19 pattern stays (cell c is still 5x cell a)", math.abs(f.zoneData.c.pestPressure / f.zoneData.a.pestPressure - 5) < 1e-9)
  local before = f.zoneData.b.pestPressure
  sys:_pestSprayCell(f, f.zoneData.b, 1)
  T.near("G21.3 NAMED: a spray kills the cell under the boom by the same share (wheat 0.9)", f.zoneData.b.pestPressure, before * 0.1, 1e-9)
  sys:_pestSprayCell(f, f.zoneData.b, 1)
  T.near("G21.4 the same cell the same day is not killed twice", f.zoneData.b.pestPressure, before * 0.1, 1e-9)
  -- a sparse SF-19 pattern: one marked cell, 399 cells at 0
  local g = hostField(sys, 2, "wheat", 0.8, 15)
  g.zoneData = { m = { pestPressure = 15 } }
  for i = 1, 399 do g.zoneData["c" .. i] = { pestPressure = 0 } end
  sys:_pestRescaleCells(g)
  local s2, mx = 0, 0
  for _, c in pairs(g.zoneData) do s2 = s2 + c.pestPressure; mx = math.max(mx, c.pestPressure) end
  T.near("G21.5 NAMED: a sparse pattern keeps the mean at the field value (not lost at the 100 cap)", s2 / 400, 15, 1e-9)
  T.ok("G21.6 every cell stays in 0..100 and the marked cell stays the highest (" .. g.zoneData.m.pestPressure .. ")",
       mx <= 100 and g.zoneData.m.pestPressure == mx and g.zoneData.c1.pestPressure > 14)
end)

-- =====================================================================
-- R. The residual runs out with no growing host; old saves; the client forecast
-- =====================================================================
group("R", function()
  local sys = newSys({ dpm = 3, T = 22 })
  local f = hostField(sys, 1, "grass", 0.5, 0, { insecticideMonthsLeft = PG.PROTECT_MONTHS })
  sys:_processOneDailyField(1, f)
  T.eq("R1 NAMED: on a grass host the residual runs out in one game day at 3 d/m", f.insecticideMonthsLeft, 0)
  T.eq("R2 and the flag is off", f.insecticideDaysLeft, 0)
  -- an old save: a standing crop with no injury record counts its injury from the load
  local g = hostField(sys, 2, "wheat", 0.8, 40, { pestInjuryFruit = nil })
  g.pestInjuryFruit = nil
  sys._pestBatchTemp = 0
  for _ = 1, 3 do sys:_pestGrow(g, "wheat", 1 / 3, 0.8) end
  T.eq("R3 NAMED: an old save's standing crop gets its injured crop at the first pass", g.pestInjuryFruit, "wheat")
  T.near("R4 and its loss counts from the load (1.96%)", sys:_pestDamagePct(g), 1.96, 0.05)
  -- no crop on the field: the outlook is "normal", not the default group's band
  local b = sys:getOrCreateField(3, true); b.lastCrop = nil; b.hostLive = false
  sys.pestYearBands = { cereal = 1, maize = 1, pulse = 1, brassica = 1, potato = 2 }
  sys:_pestRefreshDerived(b)
  T.eq("R6 a field with no crop shows the normal outlook", b.pestOutlook, 1)
  -- a client: no J, the synced percent drives the forecast
  local client = { pestDamagePct = 4.2 }
  T.near("R5 NAMED: a client's keep reads the synced percent", sys:_pestKeepNow(client, "WHEAT"), 0.958, 1e-9)
end)

-- =====================================================================
-- CD. A spray on a second day: the daily reset of the session coverage restarts the share
-- =====================================================================
group("CD", function()
  local sys = newSys({ dpm = 3, T = 20 })
  local f = hostField(sys, 1, "wheat", 0.8, 30)
  f.sessionLastProduct = "INSECTICIDE"
  f.sessionCoverageFraction = 1
  sys:_pestSpray(f, sys:_pestCoverageDelta(f), 1)
  T.near("CD1 [reached] day 1: a full pass", f.pestPressure, 3, 1e-9)
  -- the next day: the daily pass resets the session (sessionCoverageFraction 0)
  f.sessionCoverageFraction = 0
  g_currentMission.environment.currentDay = 2
  f.pestPressure = 30
  f.sessionCoverageFraction = 0.5
  local c = sys:_pestCoverageDelta(f)
  T.near("CD2 NAMED: day 2, half the field: the share is 0.5, not 0.5 - 1", c, 0.5, 1e-12)
  sys:_pestSpray(f, c, 1)
  T.near("CD3 NAMED: and the day-2 pass kills (30 x 0.55)", f.pestPressure, 16.5, 1e-9)
  -- a secondary tank of a multi-tank rig: the session is this pass under the active
  -- tank's name (the hook holds the coverage while it replays the secondary)
  local g = hostField(sys, 2, "wheat", 0.8, 30)
  g.sessionLastProduct = "HERBICIDE"
  g.sessionCoverageFraction = 0.4
  T.eq("CD4 another product's session gives no share", sys:_pestCoverageDelta(g), 0)
  sys._multiTankCoverageHold = "HERBICIDE"      -- the hook names the active tank's product
  g.sessionCoverageFraction = 0.6
  T.near("CD5 NAMED: during a secondary-tank replay the pass's coverage counts", sys:_pestCoverageDelta(g), 0.2, 1e-12)
  -- a section over a neighbouring field whose session holds another product
  local nb = hostField(sys, 3, "wheat", 0.8, 30)
  nb.sessionLastProduct = "FERTILIZER"
  nb.sessionCoverageFraction = 0.9
  T.eq("CD6 NAMED: a neighbouring field's other-product session gives no share during the replay", sys:_pestCoverageDelta(nb), 0)
  sys._multiTankCoverageHold = nil
end)

-- =====================================================================
-- SP. Spray, a daily pass, spray again the same day: the pass keeps its growth
-- =====================================================================
group("SP", function()
  local sys = newSys({ dpm = 1, T = 20 })
  local f = hostField(sys, 1, "wheat", 0.8, 30)
  sys:_pestSpray(f, 0.5, 1)
  T.near("SP1 [reached] half the field: own x (1 - 0.45)", f.pestPressure, 30 * 0.55, 1e-9)
  sys:_pestGrow(f, "wheat", 1, 0.8)        -- the day's pass runs between the two ticks
  local grown = f.pestPressure
  T.ok("SP2 [reached] the pass grew the population", grown > 30 * 0.55)
  sys:_pestSpray(f, 0.5, 1)
  T.near("SP3 NAMED: the second half kills from the grown population: x (1 - 0.9) / (1 - 0.45)",
         f.pestPressure, grown * 0.1 / 0.55, 1e-9)
end)

-- =====================================================================
-- G22. The temperature snapshot
-- =====================================================================
group("G22", function()
  local sys = newSys({ dpm = 3 })
  sys._pestBatchTemp = nil
  sys._activeFieldList = {}; sys._activeListDirty = false
  sys.vmAvailable = function() return false end
  sys.DAILY_BATCH_SIZE, sys.DAILY_DRAIN_BUDGET_MS = 5, 3   -- set by the constructor, which this rig skips
  sys.settings.enabled, sys.settings.nutrientCycles = true, true
  local env = g_currentMission.environment
  env.currentDay = 7
  env.weather = { getCurrentMinMaxTemperatures = function() return 10, 20 end,
                  getCurrentTemperature = function() return 8 end }
  sys:updateDailySoil(1)
  T.eq("G22.1 NAMED: the batch temperature is the min/max midpoint, 15", sys._pestBatchTemp, 15)
  -- every field of the day reads it
  sys.pestYearBands = { cereal = 1, maize = 1, pulse = 1, brassica = 1, potato = 1 }   -- a normal year
  local a = hostField(sys, 1, "wheat", 0.8, 5)
  local b = hostField(sys, 2, "wheat", 0.8, 5)
  env.weather.getCurrentMinMaxTemperatures = function() return 30, 40 end   -- changes after the queue
  sys:_processOneDailyField(1, a); sys:_processOneDailyField(2, b)
  T.eq("G22.2 every field of the day uses the one value (same result)", a.pestPressure, b.pestPressure)
  local keepMission = g_currentMission
  local ref = newSys({ dpm = 3, T = 15 }); local c = hostField(ref, 1, "wheat", 0.8, 5)
  ref:_pestGrow(c, "wheat", 1 / 3, 0.8)
  g_currentMission = keepMission
  T.near("G22.3 and that value is 15 C", a.pestPressure, c.pestPressure, 1e-9)
  -- the call fails, WeatherGuard present
  env.weather = { getCurrentMinMaxTemperatures = function() error("no") end }
  g_currentMission.weatherGuard = { getClimate = function(_, s) return { meanTemp = s == 2 and 21.5 or 0 } end }
  env.currentDay = 8
  -- A day that arrives while the batch before it is pending waits behind it: the pending
  -- batch keeps its own temperature, and the waiting day takes one when it starts.
  sys:updateDailySoil(1)
  T.eq("G22.6 a waiting day does not change the pending batch's temperature", sys._pestBatchTemp, 15)
  sys:_drainDailyBatchSync()   -- update() does these two steps over the next frames
  sys:_startDeferredDay()
  T.eq("G22.4 the call fails: WeatherGuard's season mean", sys._pestBatchTemp, 21.5)
  g_currentMission.weatherGuard = nil
  env.currentDay = 9; env.currentSeason = 3
  sys:_drainDailyBatchSync()
  sys:updateDailySoil(1)
  T.eq("G22.5 NAMED: no weather and no WeatherGuard: the season table (autumn 10)", sys._pestBatchTemp, 10)
end)

T.summary()
