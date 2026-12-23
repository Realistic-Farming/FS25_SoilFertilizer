-- SF-A3-disease_carry_spec_test.lua
--
-- #1210, disease carry-over (src/carry/DiseaseCarry.lua on the host step,
-- src/carry/HostStep.lua). Spec SF-A3 (disease carry-over), section 7 disease rules 1 to
-- 10; acceptance A1 to A16, A18 to A22, A24 to A29.
--
-- THE DEFECT: development 9b36da8c grows disease pressure on every field with or without
-- a crop (SoilFertilitySystem.lua:5758-5826); the crop multiplier reads the last harvest;
-- the crop rotation multiplier and flat tillage cuts are the only rotation effects; a
-- fungicide on bare stubble lowers the pressure. In game on 9b36da8c a harvested wheat
-- field with no crop went from 0 to 3.27 disease in six days (probe 2026-12-06).
--
-- Every row drives production's own entries on the SF-A3-host_world.lua ground: the daily
-- pass (updateDailySoil, update frames), onHarvest, the tillage entries, the fungicide
-- paths, projectRotation, the real save and load, and the network streams.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/utils/DurationScaling.lua, src/FieldSentry.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/DiseaseSystem.lua, src/OrganicCertification.lua, src/utils/SoilUtils.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/SpatialPressures.lua, src/NeighbourCrossing.lua, src/integrations/SoilNetworkSyncBridge.lua, src/network/NetworkEvents.lua, tools/test/lua/SF-A3-host_world.lua, src/PlannedCrop.lua

getXMLBool = getXMLBool or function(handle, key) if handle then return handle[key] end end
setXMLBool = setXMLBool or function(handle, key, value) if handle then handle[key] = value end end

local function group(name, fn)
  local ok, err = xpcall(fn, debug and debug.traceback or function(e) return e end)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- Weather: a rain scale the daily pass reads (env.weather:getRainFallScale()).
local RAIN = 1.0
local function weather() g_currentMission.environment.weather = { getRainFallScale = function() return RAIN end } end
weather()
local DC = SoilConstants.DISEASE_CARRY

local function oneField(crop, state)
  HW.reset()
  HW.farmland(1, -10, -10, 40, 40)
  HW.field(1, 0, 0, 20, 20)                              -- 100 pixels: the rules do not depend on size
  if crop then HW.paint(1, crop, state, 1.0) end
end

local function rec(field, id)
  for _, r in ipairs(field.carryRecords or {}) do if r.id == id then return r end end
  return nil
end

local function setDpp(d) g_currentMission.environment.daysPerPeriod = d end

-- Run n daily passes from day d0 (monotonic = day).
local function days(sys, d0, n, opts)
  for d = d0, d0 + n - 1 do HW.runDay(sys, d, opts) end
  return d0 + n
end

-- ══════════════════════════════════════════════════════════
-- A1: NO HOST, NO RECORDS: NO DISEASE
-- ══════════════════════════════════════════════════════════
group("A1", function()
  for _, dpp in ipairs({ 1, 12, 28 }) do
    setDpp(dpp)
    oneField(nil)
    HW.paint(1, "WHEAT", 10, 1.0)                  -- wheat stubble
    local f = HW.newField({ lastCrop = "WHEAT", hostLive = false })
    local sys = HW.system({ [1] = f })
    RAIN = 1.0
    days(sys, 1000, 24 * dpp)
    T.eq("A1 no host, no records, 24 months of rain at " .. dpp .. " days per month: disease 0", f.diseasePressure, 0)
  end
  setDpp(1)
end)

-- ══════════════════════════════════════════════════════════
-- A2: GROWTH FROM THE HOST, NOT THE LAST HARVEST; NO ROTATION MULTIPLIER
-- ══════════════════════════════════════════════════════════
group("A2", function()
  oneField("WHEAT", 3)
  local f = HW.newField({ lastCrop = "SOYBEAN", lastCrop2 = "SOYBEAN", lastCrop3 = "SOYBEAN",
                          hostLive = true, hostCrop = "wheat", diseasePressure = 1 })
  local sys = HW.system({ [1] = f })
  local calls = 0
  local orig = SoilDiseaseSystem.rotationMult
  SoilDiseaseSystem.rotationMult = function(...) calls = calls + 1; return orig(...) end
  g_currentMission.environment.currentSeason = 2
  RAIN = 0
  f.dryDayCount = 0
  HW.runDay(sys, 2000)
  SoilDiseaseSystem.rotationMult = orig
  -- dry day 1 of 3: no rain bonus, no damping. LOW tier 0.6 x summer 0.9 x wheat 1.3.
  local dp = SoilConstants.DISEASE_PRESSURE
  local soil = SoilDiseaseSystem.soilHealthMult(f)
  T.near("A2 wheat after soybean grows with wheat's multiplier (1.3)", f.diseasePressure,
         1 + dp.GROWTH_RATE_LOW * dp.SEASONAL_SUMMER * 1.3 * soil, 1e-9)
  T.eq("A2b rotationMult is not called", calls, 0)
  g_currentMission.environment.currentSeason = 1
  RAIN = 1.0
end)

-- ══════════════════════════════════════════════════════════
-- A3, A4, A24: HOST END
-- ══════════════════════════════════════════════════════════
group("A3", function()
  oneField("WHEAT", 10)
  local f = HW.newField({ hostLive = true, hostCrop = "wheat", diseasePressure = 30, hostPeak = 30,
                          activeDisease = "septoria_tritici", activeDiseaseSeverity = 1.2,
                          diseaseDiscovered = true, fungicideDaysLeft = 6,
                          zoneData = { a = { diseasePressure = 40 }, b = { diseasePressure = 12 } } })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 3000)
  T.eq("A3 host end makes one record", #f.carryRecords, 1)
  local r = f.carryRecords[1] or {}
  T.ok("A3b of 30, septoria_tritici (R, H 6)", r.id == "septoria_tritici" and math.abs(r.amount - 30) < 1e-9
       and DC.PATHOGENS[r.id].cls == "R" and DC.PATHOGENS[r.id].h == 6)
  T.ok("A3c pressure 0, name nil, severity 1.0, discovered false, fungicideDaysLeft 0",
       f.diseasePressure == 0 and f.activeDisease == nil and f.activeDiseaseSeverity == 1.0
       and f.diseaseDiscovered == false and f.fungicideDaysLeft == 0)
  T.ok("A3d every cell 0", f.zoneData.a.diseasePressure == 0 and f.zoneData.b.diseasePressure == 0)
  T.eq("A3e the record keeps the scouted flag", r.seen, true)
end)

group("A4", function()
  oneField("WHEAT", 10)
  local f = HW.newField({ hostLive = true, hostCrop = "wheat", diseasePressure = 25, hostPeak = 25,
                          activeDisease = "stripe_rust", diseaseDiscovered = true })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 3000)
  T.eq("A4 stripe rust named: a tan_spot record (wheat's R/S disease with the largest H)",
       f.carryRecords[1] and f.carryRecords[1].id, "tan_spot")
  T.eq("A4b no rust record", rec(f, "stripe_rust"), nil)
  T.eq("A4c the tan_spot record is not marked scouted (the player scouted stripe rust)", f.carryRecords[1] and f.carryRecords[1].seen, false)
end)

group("A24", function()
  oneField("WHEAT", 10)
  local f = HW.newField({ hostLive = true, hostCrop = "wheat", diseasePressure = 40, hostPeak = 40,
                          activeDisease = "resistant_complex_cereal" })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 3000)
  T.ok("A24 a hybrid at host end arms the CD-10 cooldown", (f.hybridBlockedUntilDay or 0) > 3000)
  local r = rec(f, "resistant_complex_cereal")
  T.ok("A24b and leaves a hybrid record (R)", r ~= nil)
  T.eq("A24c the cereal complex names on a cereal host (strainForPair)",
       SoilFertilitySystem._carryHostId(r, "barley"), "resistant_complex_cereal")
  T.eq("A24d not on canola", SoilFertilitySystem._carryHostId(r, "canola"), nil)
end)

-- ══════════════════════════════════════════════════════════
-- A5, A26, A28: HARVEST
-- ══════════════════════════════════════════════════════════
group("A5", function()
  oneField("WHEAT", 8)
  local f = HW.newField({ diseasePressure = 33, activeDisease = "septoria_tritici", activeDiseaseSeverity = 1.2 })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 4000)                                   -- host start
  local before = f.diseasePressure
  local payloads = {}
  sys:subscribeHarvest("t", function(p) payloads[#payloads + 1] = p end)
  for _ = 1, 3000 do sys:onHarvest(1, 2, 13, 0.6, 13) end
  HW.paint(1, "WHEAT", 10, 0.80)                         -- 80 % cut, 20 % still standing
  T.ok("A26 3,000 onHarvest calls change no disease value, record or snapshot",
       f.diseasePressure == before and f.activeDisease == "septoria_tritici"
       and (f.carryRecords == nil or #f.carryRecords == 0) and f.hsFruit == nil)
  HW.runDay(sys, 4001)
  T.eq("A28 the pass after the harvest day is deferred", f._hostEvent.pendingEnd, true)
  T.eq("A28b and the pressure does not change on it", f.diseasePressure, before)
  HW.runDay(sys, 4002)                                   -- paused: no cut since the last pass
  T.eq("A5 a paused harvest ends the host at the next pass", f._hostEvent.ended, "wheat")
  HW.runDay(sys, 4003)
  payloads = {}
  sys:onHarvest(1, 2, 13, 0.6, 13)                       -- the harvest resumes
  local p = payloads[1] or {}
  T.ok("A5b the resumed harvest emits the snapshot pressure and disease on the bus",
       math.abs((p.diseasePressure or 0) - before) < 1e-9 and p.activeDisease == "septoria_tritici")
  sys:onHarvest(1, 5, 13, 0.6, 13)                       -- another fruit: no snapshot
  T.eq("A5c a different fruit does not get the snapshot", payloads[2] and payloads[2].diseasePressure, 0)
end)

-- ══════════════════════════════════════════════════════════
-- A6: DECAY
-- ══════════════════════════════════════════════════════════

group("A5d same crop again", function()
  oneField("WHEAT", 8)
  local f = HW.newField({ diseasePressure = 0, activeDisease = nil, fieldArea = 0.04 })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 4100)                                    -- wheat host
  f.diseasePressure, f.hostPeak, f.activeDisease = 40, 40, "septoria_tritici"
  for _ = 1, 20 do sys:onHarvest(1, 2, 13, 0.6, 13) end    -- harvest
  sys:onPlowing(1, 0.04, false, 0, nil, "plough")
  sys:onSowing(1, 0.04, 2, 0)                              -- wheat drilled into the wheat stubble
  HW.paint(1, "WHEAT", 1, 1.0)
  local savedAuth = SoilFertilitySystem.isTreatAuthorized
  SoilFertilitySystem.isTreatAuthorized = function() return true end
  f.sessionCoverageFraction = 1.0
  HW.runDay(sys, 4101)                                     -- deferred by the cut
  T.eq("A5d the pass after the harvest is deferred", f._hostEvent.pendingEnd, true)
  local okT = sys:applyNamedFungicide(1, "AZOXYSTROBIN", { farmId = 1, charge = true })
  T.eq("A5e a fungicide on the new wheat (sown after the cut) passes the gate", okT, true)
  HW.runDay(sys, 4102)
  SoilFertilitySystem.isTreatAuthorized = savedAuth
  T.ok("A5f wheat drilled after the wheat harvest: the old host ends and the new one starts",
       f._hostEvent.ended == "wheat" and f._hostEvent.started == "wheat")
  T.near("A5g and the old wheat leaves its record (amount 40), buried by the plough", (f.carryRecords and f.carryRecords[1] or {}).avail or -1, 0.145, 1e-9)
  T.ok("A5h the protection bought for the new wheat survives the end and start", (f.fungicideDaysLeft or 0) > 0)
end)

group("A12i pending end", function()
  oneField("WHEAT", 8)
  local f = HW.newField({ diseasePressure = 25 })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 4200)
  for _ = 1, 20 do sys:onHarvest(1, 2, 13, 0.6, 13) end
  HW.paint(1, "WHEAT", 10, 1.0)
  HW.runDay(sys, 4201)                                     -- pendingEnd
  local savedAuth = SoilFertilitySystem.isTreatAuthorized
  SoilFertilitySystem.isTreatAuthorized = function() return true end
  local ok, key = sys:applyNamedFungicide(1, "AZOXYSTROBIN", { farmId = 1, charge = true })
  SoilFertilitySystem.isTreatAuthorized = savedAuth
  T.ok("A12i a fungicide on harvested stubble while the end is deferred is refused", ok == false and key == "sf_treat_no_host")
  sys.settings.diseasePressure = false
  f.diseaseCarry = 20
  T.eq("A12j no inoculum line while disease is off", sys:diseaseCarryLine(f), nil)
end)


group("A5i other fruit on the farmland", function()
  HW.reset()
  HW.farmland(1, 0, 0, 100, 40)
  HW.field(1, 0, 0, 20, 20)                               -- field A: wheat, small
  HW.field(1, 40, 0, 40, 40)                              -- field B: maize, larger
  HW.paint(1, "WHEAT", 8, 1.0, { field = 1 })
  HW.paint(1, "MAIZE", 5, 1.0, { field = 2 })
  local f = HW.newField({ fieldArea = 0.2 })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 4300)
  T.eq("A5i the host is the larger crop (maize)", f.hostCrop, "maize")
  f.diseasePressure, f.hostPeak = 45, 45
  for _ = 1, 20 do sys:onHarvest(1, 2, 13, 0.6, 13) end    -- wheat combined on field A
  HW.paint(1, "CANOLA", 1, 1.0, { field = 1 })
  sys:onSowing(1, 0.04, 4, 0)                              -- canola drilled on field A
  HW.runDay(sys, 4301)
  HW.runDay(sys, 4302)
  T.ok("A5j a cut and a sowing of another fruit do not end the maize host", f.hostLive == true and f.hostCrop == "maize"
       and (f.carryRecords == nil or #f.carryRecords == 0) and f.diseasePressure >= 45)
end)

group("A12k cut window", function()
  oneField("WHEAT", 8)
  local f = HW.newField({ diseasePressure = 25, sessionCoverageFraction = 1.0 })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 4400)
  for _ = 1, 5 do sys:onHarvest(1, 2, 13, 0.6, 13) end    -- combined at 10:00, no pass yet
  local savedAuth = SoilFertilitySystem.isTreatAuthorized
  SoilFertilitySystem.isTreatAuthorized = function() return true end
  local ok, key = sys:applyNamedFungicide(1, "AZOXYSTROBIN", { farmId = 1, charge = true })
  SoilFertilitySystem.isTreatAuthorized = savedAuth
  T.ok("A12k a fungicide between the cut and the next pass is refused", ok == false and key == "sf_treat_no_host")
  -- a cover crop sown on bare ground opens no gate
  oneField(nil)
  local g = HW.newField({ hostLive = false })
  local sys2 = HW.system({ [1] = g })
  sys2:onSowing(1, 0.04, 10, 0)                            -- oilseed radish
  T.eq("A12l a cover crop (oilseed radish) does not set sownAfterEnd", g.sownAfterEnd, nil)
  -- a pass with no read right after a cut keeps the deferral
  oneField("WHEAT", 8)
  local h = HW.newField({ diseasePressure = 25 })
  local sys3 = HW.system({ [1] = h })
  HW.runDay(sys3, 4500)
  for _ = 1, 5 do sys3:onHarvest(1, 2, 13, 0.6, 13) end
  HW.reset()                                               -- the ground cannot be read today
  local before = h.diseasePressure
  HW.runDay(sys3, 4501)
  T.ok("A12m a pass with no read after a cut keeps the deferral (no growth)",
       h._hostEvent.pendingEnd == true and h.diseasePressure == before and h.cutSincePass == true)
end)


group("A12n gate details", function()
  -- a sown crop ploughed in before it became a host closes the gate again
  oneField(nil)
  local f = HW.newField({ hostLive = false })
  local sys = HW.system({ [1] = f })
  sys:onSowing(1, 0.04, 3, 0)                              -- barley drilled
  T.eq("A12n a drilled crop opens the gate", sys:isDiseaseTreatable(1), true)
  HW.runDay(sys, 4600)                                     -- ploughed in the same day: no barley on the ground
  T.eq("A12o ploughed in before it became a host: the gate closes", sys:isDiseaseTreatable(1), false)
  -- a cut of another fruit and no read: the standing host keeps growing
  HW.reset()
  HW.farmland(1, 0, 0, 100, 40)
  HW.field(1, 0, 0, 20, 20); HW.field(1, 40, 0, 40, 40)
  HW.paint(1, "BARLEY", 8, 1.0, { field = 1 })
  HW.paint(1, "WHEAT", 5, 1.0, { field = 2 })
  local g = HW.newField({ diseasePressure = 10 })
  local sys2 = HW.system({ [1] = g })
  HW.runDay(sys2, 4700)
  for _ = 1, 5 do sys2:onHarvest(1, 3, 13, 0.6, 13) end   -- the barley is combined
  HW.reset()                                               -- no read today
  HW.runDay(sys2, 4701)
  T.ok("A12p a cut of another fruit on a pass with no read does not defer the wheat host",
       g._hostEvent.pendingEnd == nil and g.cutSincePass == false)
end)

group("A6", function()
  for _, dpp in ipairs({ 1, 12, 28 }) do
    setDpp(dpp)
    oneField(nil)
    local f = HW.newField({ hostLive = false, carryDecayDay = 5000,
                            carryRecords = { { id = "nclb", crop = "maize", amount = 40, avail = 1, seen = false } } })
    local sys = HW.system({ [1] = f })
    HW.runDay(sys, 5000 + 8 * dpp)
    T.near("A6 an H 8 record is 50 % after 8 months at " .. dpp .. " days per month", f.carryRecords[1].amount, 20, 0.1)
  end
  setDpp(1)
  oneField(nil)
  local f = HW.newField({ hostLive = false, carryDecayDay = 6000,
                          carryRecords = { { id = "nclb", crop = "maize", amount = 40, avail = 1 } } })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 6005, { elapsed = 5 })
  T.near("A6b a catch-up of 5 repeats decays 5 days once", f.carryRecords[1].amount, 40 * 0.5 ^ (5 / 8), 1e-9)
  -- frozen 12 months (FieldSentry disabled), then the pass resumes
  local savedApi = FieldSentry_API.isFieldSimDisabled
  local off = true
  FieldSentry_API.isFieldSimDisabled = function() if off then return true, "t", false end return false, nil, false end
  HW.runDay(sys, 6011)
  T.near("A6c no decay while frozen", f.carryRecords[1].amount, 40 * 0.5 ^ (5 / 8), 1e-9)
  off = false
  HW.runDay(sys, 6017)
  T.near("A6d a field frozen 12 months decays 12 months on its next pass", f.carryRecords[1].amount,
         40 * 0.5 ^ (17 / 8), 1e-9)
  FieldSentry_API.isFieldSimDisabled = savedApi
  -- a first record made after a frozen spell does not take the spell
  oneField("WHEAT", 10)
  local g = HW.newField({ hostLive = true, hostCrop = "wheat", diseasePressure = 30, hostPeak = 30,
                          activeDisease = "septoria_tritici", carryDecayDay = 6100 })
  local sys2 = HW.system({ [1] = g })
  HW.runDay(sys2, 6124)                                  -- 24 months frozen, then the host ends
  T.near("A6e a first record after a frozen spell does not take the spell", g.carryRecords[1].amount, 30, 1e-9)
end)

-- ══════════════════════════════════════════════════════════
-- A7, A8, A9, A16, A29: BURIAL
-- ══════════════════════════════════════════════════════════
local function bareWith(records, extra)
  oneField(nil)
  local f = HW.newField({ hostLive = false, fieldArea = 1.0, carryRecords = records })
  for k, v in pairs(extra or {}) do f[k] = v end
  return f, HW.system({ [1] = f }, { weedPressure = true })
end

group("A7", function()
  local f, sys = bareWith({ { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 },
                            { id = "white_mold", crop = "soybean", amount = 15, avail = 1 } })
  for _ = 1, 1000 do sys:onPlowing(1, 0.001, false, 0, nil, "plough") end
  T.near("A7 1000 plough ticks that add up to the field: avail 0.145", rec(f, "tan_spot").avail, 0.145, 0.01)
  T.eq("A7b an S record is unchanged", rec(f, "white_mold").avail, 1)
  for _ = 1, 1000 do sys:onPlowing(1, 0.001, false, 0, nil, "plough") end
  T.near("A7c a second full plough changes nothing", rec(f, "tan_spot").avail, 0.145, 0.01)
  oneField("SOYBEAN", 10)
  local so = HW.newField({ hostLive = true, hostCrop = "soybean", diseasePressure = 25, hostPeak = 25,
                           activeDisease = "white_mold", fieldArea = 0.04 })
  local syss = HW.system({ [1] = so })
  syss:onPlowing(1, 0.04, false, 0, nil, "plough")
  HW.runDay(syss, 1700)
  T.eq("A7g an S record made after a plough is not buried (avail 1)", rec(so, "white_mold") and rec(so, "white_mold").avail, 1)
  local g, sys2 = bareWith({ { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } })
  for _ = 1, 1000 do sys2:onCultivation(1, 0.001, false, 0, nil, "chisel") end
  T.near("A7d 1000 chisel ticks: avail 0.64", rec(g, "tan_spot").avail, 0.64, 0.01)
  local h, sys3 = bareWith({ { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } })
  sys3:onPlowing(1, 0.1, false, 0, nil, "plough")
  T.near("A7e a 10 % plough strip: avail 0.905 + 0.1 x 0.095 = 0.9145", rec(h, "tan_spot").avail, 0.9145, 1e-9)
  local e, sys4 = bareWith({ { id = "ergot", crop = "rye", amount = 20, avail = 1 } })
  sys4:onPlowing(1, 1.0, false, 0, nil, "plough")
  T.near("A7f ergot after a plough: avail = s = 0.05", rec(e, "ergot").avail, 0.05, 1e-9)
end)

group("A8", function()
  oneField("WHEAT", 8)
  local f = HW.newField({ diseasePressure = 30, activeDisease = "septoria_tritici", fieldArea = 1.0 })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 7000)
  f.hostPeak = 30
  for _ = 1, 10 do sys:onHarvest(1, 2, 13, 0.6, 13) end   -- harvest at noon
  HW.paint(1, nil, 0, 1.0)                                -- ploughed at 18:00
  sys:onPlowing(1, 1.0, false, 0, nil, "plough")
  HW.runDay(sys, 7001)                                    -- deferred by the cut
  HW.runDay(sys, 7002)
  T.near("A8 harvest, plough the same day, then the passes: the new record has avail 0.145",
         rec(f, "septoria_tritici") and rec(f, "septoria_tritici").avail or -1, 0.145, 1e-9)
end)


group("A8b crop change", function()
  oneField("WHEAT", 8)
  local f = HW.newField({ hostLive = true, hostCrop = "wheat", diseasePressure = 6, hostPeak = 30,
                          activeDisease = "septoria_tritici", fieldArea = 0.04 })
  local sys = HW.system({ [1] = f })
  sys:onPlowing(1, 0.04, false, 0, nil, "plough")              -- ploughed under the old crop (sprayed down to 6)
  HW.paint(1, "CANOLA", 2, 1.0)                           -- and canola sown: one pass sees both
  HW.runDay(sys, 7100)
  local r = rec(f, "septoria_tritici") or {}
  T.ok("A8b an end and a start in one pass: both events", f._hostEvent.ended == "wheat" and f._hostEvent.started == "canola")
  T.near("A8c the ended crop's record keeps its burial (0.145)", r.avail or -1, 0.145, 1e-9)
  T.near("A8d and its peak (30), not the pressure after a host start reset", r.amount or -1, 30, 1e-9)
end)

group("A9", function()
  local f, sys = bareWith({ { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } })
  for _ = 1, 100 do sys:onCultivation(1, 0.1, nil, nil, nil, "weeder") end
  T.ok("A9 a weeder pass changes no share and no record",
       (f.tillChisel or 0) == 0 and (f.tillDisc or 0) == 0 and rec(f, "tan_spot").avail == 1)
end)

group("A16", function()
  local f, sys = bareWith({ { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } })
  sys:onCultivation(1, 1.0, false, 0, nil, "disc")
  T.near("A16 a disc harrow over the field: avail 0.45 + 0.1 x 0.55", rec(f, "tan_spot").avail, 0.505, 1e-9)
  sys:onPlowing(1, 1.0, false, 0, nil, "plough")
  T.near("A16b disc then plough: s = 0.0225, avail 0.12", rec(f, "tan_spot").avail, 0.0225 + 0.1 * 0.9775, 1e-9)
  local g, sys2 = bareWith({ { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } })
  sys2:onCultivation(1, 1.0, false, 0, nil, "subsoiler")
  T.near("A16c a subsoiler: s 0.85", rec(g, "tan_spot").avail, 0.85 + 0.1 * 0.15, 1e-9)
end)

group("A29", function()
  local f, sys = bareWith({ { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } })
  sys:onCultivation(1, 0.5, false, 0, nil, "disc")
  sys:onCultivation(1, 0.5, false, 0, nil, "disc")             -- the same half again (stated simplification)
  T.near("A29 two disc passes over the same half: the disc share reaches 1 (stated simplification)", f.tillDisc, 1, 1e-9)
end)

-- ══════════════════════════════════════════════════════════
-- A10, A11: THE INOCULUM TERM, FUNGICIDE AND THE RECORD SIZE
-- ══════════════════════════════════════════════════════════
local function growOneMonth(crop, recs, opts)
  opts = opts or {}
  oneField(crop, 3)
  local f = HW.newField({ hostLive = true, hostCrop = string.lower(crop), diseasePressure = opts.p or 22,
                          carryRecords = recs, fungicideDaysLeft = opts.fung or 0, dryDayCount = opts.dry or 0 })
  local sys = HW.system({ [1] = f })
  RAIN = opts.rain or 1.0
  HW.runDay(sys, opts.day or 8000)
  RAIN = 1.0
  return f
end

group("A10", function()
  local dp = SoilConstants.DISEASE_PRESSURE
  local without = growOneMonth("WHEAT", {})
  local with = growOneMonth("WHEAT", { { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } })
  T.near("A10 wheat after wheat with a record of 20 gains 0.09 x 20 x season x dry per month more",
         with.diseasePressure - without.diseasePressure, 0.09 * 20 * dp.SEASONAL_SPRING * 1.0, 1e-9)
  local dryW = growOneMonth("WHEAT", { { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } }, { rain = 0, dry = 3 })
  local dryN = growOneMonth("WHEAT", {}, { rain = 0, dry = 3 })
  T.near("A10b damped on a dry day (x DRY_GROWTH_MULT)", dryW.diseasePressure - dryN.diseasePressure,
         0.09 * 20 * dp.SEASONAL_SPRING * dp.DRY_GROWTH_MULT, 1e-9)
  local drought = growOneMonth("WHEAT", { { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } }, { rain = 0, dry = 10 })
  local droughtN = growOneMonth("WHEAT", {}, { rain = 0, dry = 10 })
  T.near("A10c none in a drought", drought.diseasePressure, droughtN.diseasePressure, 1e-9)
  local canola = growOneMonth("CANOLA", { { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } })
  local canolaN = growOneMonth("CANOLA", {})
  T.near("A10d canola after wheat gains nothing from the wheat record", canola.diseasePressure, canolaN.diseasePressure, 1e-9)
  T.near("A10e and the record stays", rec(canola, "tan_spot").amount, 20, 1e-9)
  local soy = growOneMonth("SOYBEAN", { { id = "sclerotinia_stem", crop = "canola", amount = 20, avail = 1 } }, { p = 9 })
  local soyN = growOneMonth("SOYBEAN", {}, { p = 9 })
  T.ok("A10f soybean after canola is fed by the sclerotinia_stem record", soy.diseasePressure > soyN.diseasePressure + 1e-6)
  T.eq("A10g and names white_mold at onset", soy.activeDisease, "white_mold")
  local wm = growOneMonth("WHEAT", { { id = "fhb", crop = "maize", amount = 20, avail = 1 } })
  T.ok("A10h wheat after maize is fed by the fhb record", wm.diseasePressure > without.diseasePressure + 1e-6)
  -- maize host end leaves an fhb record
  oneField("MAIZE", 9)
  local m = HW.newField({ hostLive = true, hostCrop = "maize", diseasePressure = 18, hostPeak = 18, activeDisease = "nclb" })
  local sysm = HW.system({ [1] = m })
  HW.runDay(sysm, 8100)
  T.ok("A10i a maize host end leaves nclb and fhb records of the same amount",
       rec(m, "nclb") ~= nil and rec(m, "fhb") ~= nil and rec(m, "fhb").amount == rec(m, "nclb").amount)
end)


group("A10j host start", function()
  oneField("WHEAT", 2)
  local f = HW.newField({ hostLive = false, carryDecayDay = 8200, fungicideDaysLeft = 9, sownAfterEnd = true,
                          carryRecords = { { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } } })
  local sys = HW.system({ [1] = f }, { diseasePressure = true })
  RAIN = 0
  HW.runDay(sys, 8200)
  RAIN = 1.0
  T.eq("A10j a host start does not turn the records into pressure", f._hostEvent.started, "wheat")
  T.ok("A10k the record keeps its amount and the pressure grows only by the day's terms",
       f.carryRecords[1].amount == 20 and f.diseasePressure < 5)
  T.eq("A10l protection bought after the sowing (sownAfterEnd) survives the host start", f.fungicideDaysLeft, 8)
end)

group("A11", function()
  for _, dpp in ipairs({ 1, 12, 28 }) do
    for _, tg in ipairs({ false, true }) do
      setDpp(dpp)
      oneField("WHEAT", 2)
      local f = HW.newField({ hostLive = true, hostCrop = "wheat", diseasePressure = 15, hostPeak = 15,
                              sessionCoverageFraction = 1.0,
                              carryRecords = { { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } } })
      local sys = HW.system({ [1] = f })
      local savedTG = g_currentMission.timeGuard
      if tg then g_currentMission.timeGuard = { getContext = function() return { daysPerPeriod = dpp } end } end
      sys:onFungicideApplied(1, 1.0)
      local label = dpp .. " days per month, Time Guard " .. tostring(tg)
      T.ok("A11 spray at emergence (" .. label .. "): the pressure falls and protection is granted",
           f.diseasePressure < 15 and (f.fungicideDaysLeft or 0) > 0)
      local p0 = f.diseasePressure
      HW.runDay(sys, 9000)
      T.ok("A11b under protection the inoculum term continues (" .. label .. ")", f.diseasePressure > p0)
      T.near("A11c and only it: the gain is S x E x season / days per month (" .. label .. ")",
             f.diseasePressure - p0, 0.09 * 20 * SoilConstants.DISEASE_PRESSURE.SEASONAL_SPRING / dpp, 1e-9)
      T.eq("A11d the record keeps its amount (" .. label .. ")", f.carryRecords[1].amount, 20)
      g_currentMission.timeGuard = savedTG
    end
  end
  setDpp(1)
  oneField("WHEAT", 8)
  local f = HW.newField({ hostLive = true, hostCrop = "wheat", diseasePressure = 41, hostPeak = 41,
                          sessionCoverageFraction = 1.0, activeDisease = "septoria_tritici" })
  local sys = HW.system({ [1] = f })
  sys:onFungicideApplied(1, 1.0)
  T.eq("A11e a spray the day before harvest takes the pressure to 0", f.diseasePressure, 0)
  HW.paint(1, "WHEAT", 10, 1.0)
  HW.runDay(sys, 9100)
  -- The spray cleared the name below onset, so the identity is wheat's largest-H R/S disease.
  local r = f.carryRecords and f.carryRecords[1]
  T.near("A11f the new record equals hostPeak (41), not the sprayed pressure", r and r.amount or -1, 41, 1e-9)
end)

-- ══════════════════════════════════════════════════════════
-- A12, A27: THE FUNGICIDE GATE
-- ══════════════════════════════════════════════════════════
group("A12", function()
  oneField(nil)
  local function bare(extra)
    local f = HW.newField({ hostLive = false, diseasePressure = 0, sessionCoverageFraction = 1.0,
                            carryRecords = { { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } } })
    for k, v in pairs(extra or {}) do f[k] = v end
    return f
  end
  local f = bare()
  local sys = HW.system({ [1] = f })
  local snap = function() return table.concat({ f.diseasePressure, f.fungicideDaysLeft or 0, f.carryRecords[1].amount,
                                                tostring(f.lastFungicide) }, "/") end
  local s0 = snap()
  sys:onFungicideApplied(1, 1.0)
  sys:onFungicideAppliedIncremental(1, 30)
  sys:onFungicideAppliedDirect(1, 1.0, 100, "AZOXYSTROBIN")
  T.eq("A12 the three fungicide entries leave a field with no host unchanged", snap(), s0)
  T.eq("A12b _grantCropProtection grants nothing", sys:_grantCropProtection(1, f, "fungicide"), false)
  local savedFtm = g_fillTypeManager
  g_fillTypeManager = { getFillTypeByIndex = function() return { name = "FUNGICIDE", index = 77 } end }
  local zone = SoilConstants.ZONE
  local cellKey = tostring(math.floor(5 / zone.CELL_SIZE) * 10000 + math.floor(5 / zone.CELL_SIZE))
  f.zoneData = { [cellKey] = { diseasePressure = 12, pestPressure = 0, weedPressure = 0 } }
  sys._lastSprayX, sys._lastSprayZ = 5, 5
  local okA, errA = pcall(sys.applyFertilizer, sys, 1, 77, 100, nil)
  g_fillTypeManager = savedFtm
  T.ok("A12c the applyFertilizer fungicide branch ran", okA, tostring(errA))
  T.eq("A12d and changed nothing", snap(), s0)
  T.eq("A12d2 nor the sprayed cell", f.zoneData[cellKey].diseasePressure, 12)
  local charged = 0
  local savedAuth = SoilFertilitySystem.isTreatAuthorized
  SoilFertilitySystem.isTreatAuthorized = function() return true end
  local ok, key = sys:applyNamedFungicide(1, "AZOXYSTROBIN", { farmId = 1, charge = true })
  SoilFertilitySystem.isTreatAuthorized = savedAuth
  T.ok("A12e applyNamedFungicide refuses: false, sf_treat_no_host", ok == false and key == "sf_treat_no_host")
  T.eq("A12f and changes nothing", snap(), s0)
  local g = bare({ sownAfterEnd = true, sownCrop = "WHEAT", diseasePressure = 5 })
  sys.fieldData[1] = g
  sys.fungicideAppliedDay = {}
  sys:onFungicideApplied(1, 1.0)
  T.ok("A12g a crop sown the same day (sownAfterEnd) can be sprayed", g.diseasePressure < 5)
  local h = bare({ sownCrop = "WHEAT", sownAfterEnd = false, diseasePressure = 5 })
  sys.fieldData[1] = h
  sys.fungicideAppliedDay = {}
  sys:onFungicideApplied(1, 1.0)
  T.eq("A12h a crop ploughed in without a harvest (sownCrop set, sownAfterEnd false) cannot", h.diseasePressure, 5)
end)

group("A27", function()
  oneField("POTATO", 5)
  local f = HW.newField({ diseasePressure = 30, fungicideDaysLeft = 6 })   -- an old save (hostLive nil), sownCrop nil
  local sys = HW.system({ [1] = f })
  sys.fungicideAppliedDay = {}
  local g = HW.newField({ diseasePressure = 30, sessionCoverageFraction = 1.0 })
  sys.fieldData[2] = g
  sys:onFungicideApplied(2, 1.0)
  T.ok("A27 hostLive nil (no read yet): the fungicide gate passes, as before", g.diseasePressure < 30)
  sys.fieldData[2] = nil
  HW.runDay(sys, 9500)
  T.eq("A27b a living crop on the ground, sownCrop nil: the first pass starts the host", f.hostCrop, "potato")
  T.ok("A27c and keeps the saved pressure (30 or more)", f.diseasePressure >= 30)
  T.ok("A27e and keeps its saved protection (an old save's first host start)", (f.fungicideDaysLeft or 0) > 0)
  -- no read possible at all: no event, no level rule, no growth
  HW.reset()
  local o = HW.newField({ diseasePressure = 30, lastCrop = "WHEAT" })
  local sys2 = HW.system({ [1] = o })
  HW.runDay(sys2, 9600)
  T.ok("A27d hostLive nil and no read: pressure 30 kept, no record",
       o.diseasePressure == 30 and (o.carryRecords == nil or #o.carryRecords == 0))
end)

-- ══════════════════════════════════════════════════════════
-- A13, A14, A18: FARMS, UNOWNED LAND, SETTINGS
-- ══════════════════════════════════════════════════════════
group("A13", function()
  HW.reset()
  HW.farmland(1, 0, 0, 100, 100); HW.field(1, 0, 0, 100, 100); HW.paint(1, "WHEAT", 3, 1.0)
  HW.farmland(2, 200, 0, 100, 100); HW.field(2, 200, 0, 100, 100); HW.paint(2, "WHEAT", 10, 1.0)
  local a = HW.newField({ hostLive = true, hostCrop = "wheat", diseasePressure = 10 })
  local b = HW.newField({ hostLive = true, hostCrop = "wheat", diseasePressure = 10, hostPeak = 10 })
  local sys = HW.system({ [1] = a, [2] = b })
  HW.runDay(sys, 10000)
  T.ok("A13 two farms' fields: each changes only by its own host",
       a.diseasePressure > 10 and a.hostLive == true and b.diseasePressure == 0 and b.hostLive == false)
end)

group("A14", function()
  oneField(nil)
  local f = HW.newField({ hostLive = false, carryDecayDay = 11000,
                          carryRecords = { { id = "tan_spot", crop = "wheat", amount = 20, avail = 1 } } })
  local sys = HW.system({ [2] = HW.newField() })            -- field 1 is not active (no owner)
  sys.fieldData[1] = f
  HW.runDay(sys, 11010)
  T.eq("A14 an unowned field: records do not change while it is frozen", f.carryRecords[1].amount, 20)
  sys:onPlowing(1, 1.0, false, 0, nil, "plough")
  T.near("A14b a plough applies burial", f.carryRecords[1].avail, 0.145, 1e-9)
  sys.activeFieldIds[1] = true; sys._activeListDirty = true   -- bought
  HW.runDay(sys, 11020)
  T.near("A14c decay catches up on the first pass after purchase (20 months)", f.carryRecords[1].amount,
         20 * 0.5 ^ (20 / 10), 1e-9)
end)

group("A18c host end with the setting off", function()
  oneField("WHEAT", 10)
  local f = HW.newField({ hostLive = true, hostCrop = "wheat", diseasePressure = 45, hostPeak = 45,
                          activeDisease = "septoria_tritici" })
  local sys = HW.system({ [1] = f }, { diseasePressure = false })
  HW.runDay(sys, 12100)
  T.ok("A18c disease off at the host end: the record is still made and the field cleared",
       f.hostLive == false and f.diseasePressure == 0 and rec(f, "septoria_tritici") ~= nil)
end)

group("A18", function()
  oneField(nil)
  local f = HW.newField({ hostLive = false, diseasePressure = 0, lastCrop = "BARLEY" })
  local sys = HW.system({ [1] = f }, { diseasePressure = false })
  sys:debugSetDisease(1, 24, "net_blotch")
  HW.runDay(sys, 12000)
  T.eq("A18 disease off: the level rule does not run", f.diseasePressure, 24)
  sys.settings.diseasePressure = true
  HW.runDay(sys, 12001)
  T.ok("A18b on again: the pressure on a bare field became a record on the first pass",
       f.diseasePressure == 0 and rec(f, "net_blotch") ~= nil and math.abs(rec(f, "net_blotch").amount - 24) < 1e-9)
end)

-- ══════════════════════════════════════════════════════════
-- A19, A20: SAVE, LOAD AND SYNC
-- ══════════════════════════════════════════════════════════
group("A19", function()
  local f = HW.newField({ hostLive = false, hostPeak = 0, hsFruit = "wheat", hsPressure = 31, hsDisease = "tan_spot",
                          hsSeverity = 0.8, tillPlough = 0.5, carryDecayDay = 77,
                          carryRecords = { { id = "tan_spot", crop = "wheat", amount = 20, avail = 0.5, seen = true },
                                           { id = "white_mold", crop = "soybean", amount = 12, avail = 1, seen = false } } })
  sys = HW.system({ [3] = f })
  sys:_diseaseCarryRefresh(f)
  local xml = {}
  local okS = pcall(sys.saveToXMLFile, sys, xml, "sf")
  local sys2 = HW.system({})
  local okL = pcall(sys2.loadFromXMLFile, sys2, xml, "sf")
  local g = sys2.fieldData[3] or {}
  T.ok("A19 the real XML save and load ran", okS and okL)
  T.ok("A19b records round-trip (id, crop, amount, avail, seen)",
       #(g.carryRecords or {}) == 2 and rec(g, "tan_spot").crop == "wheat" and rec(g, "tan_spot").avail == 0.5
       and rec(g, "tan_spot").seen == true and rec(g, "white_mold").amount == 12)
  T.ok("A19c the snapshot round-trips", g.hsFruit == "wheat" and g.hsPressure == 31 and g.hsDisease == "tan_spot")
  T.ok("A19d hostLive false and the shares round-trip", g.hostLive == false and g.tillPlough == 0.5)
  local t = sys:getSoilStateTable()
  local sys3 = HW.system({})
  sys3:applySoilStateTable(t, true)
  local h = sys3.fieldData[3] or {}
  T.ok("A19e StateLedger round-trip", #(h.carryRecords or {}) == 2 and h.hsFruit == "wheat" and h.hostLive == false)
  -- an old save: no host keys, a standing crop at 30
  local old = { ["sf.field(0)#id"] = 4, ["sf.field(0)#diseasePressure"] = 30, ["sf.field(0)#lastCrop"] = "WHEAT" }
  local sys4 = HW.system({})
  sys4:loadFromXMLFile(old, "sf")
  local o = sys4.fieldData[4]
  T.ok("A19f an old save loads with hostLive nil, its pressure and a carry clock",
       o.hostLive == nil and o.diseasePressure == 30 and type(o.carryDecayDay) == "number")
end)

group("A20", function()
  local f = HW.newField({ carryRecords = { { id = "tan_spot", crop = "wheat", amount = 20, avail = 0.5, seen = false } } })
  local sys = HW.system({ [1] = f })
  sys:_diseaseCarryRefresh(f)
  T.ok("A20 an unscouted record sends \"\" as the id", f.diseaseCarryId == "" and f.diseaseCarryClass == "R"
       and math.abs(f.diseaseCarry - 10) < 1e-9)
  local s = _sfMockStream()
  SoilNetworkEvents_WriteDiseaseCarry(s, { diseaseCarry = 12.5, diseaseCarryId = "white_mold", diseaseCarryClass = "S" })
  local a, id, cls = SoilNetworkEvents_ReadDiseaseCarry(s)
  local g = {}
  SoilNetworkEvents_ApplyDiseaseCarry(g, a, id, cls)
  T.ok("A20b stream round trip", g.diseaseCarry == 12.5 and g.diseaseCarryId == "white_mold" and g.diseaseCarryClass == "S")
  -- the bridge
  local arr = SoilNetworkSyncBridge.serializeFields and SoilNetworkSyncBridge.serializeFields({ [5] = HW.newField({
      diseaseCarry = 7, diseaseCarryId = "tan_spot", diseaseCarryClass = "R", lastCrop = "WHEAT" }) })
  if arr then
    local out = SoilNetworkSyncBridge.deserializeFields(arr)
    T.ok("A20c the bridge round-trips the summary", out and out[5] and out[5].diseaseCarry == 7
         and out[5].diseaseCarryId == "tan_spot" and out[5].diseaseCarryClass == "R")
  else
    T.ok("A20c [bridge encoder found]", false)
  end
end)

-- ══════════════════════════════════════════════════════════
-- A21: NO SPREAD OR BOUNDARY SEEDING WITHOUT A HOST
-- ══════════════════════════════════════════════════════════
group("A21", function()
  local zone = SoilConstants.ZONE
  local function grid(extra)
    local f = HW.newField({ diseasePressure = 20, _prevDisease = 25, zoneData = {} })
    for k, v in pairs(extra) do f[k] = v end
    for i = 0, 4 do for j = 0, 4 do
      local key = SpatialPressures:keyAt(i * zone.CELL_SIZE + 1, j * zone.CELL_SIZE + 1)
      f.zoneData[key] = { gx = i, gz = j, diseasePressure = (i == 2 and j == 2) and 30 or 0, pestPressure = 0 }
    end end
    return f
  end
  local function spread(f)
    local sys = HW.system({ [1] = f })
    SpatialPressures:run(sys, 1, f, 13000, nil, nil)
    local n = 0
    for _, c in pairs(f.zoneData) do if (c.diseasePressure or 0) > 0 then n = n + 1 end end
    return n
  end
  T.ok("A21a control: under a living host the seed cell spreads", spread(grid({ hostLive = true, hostCrop = "wheat" })) > 1)
  T.eq("A21 SpatialPressures spreads no disease with hostLive false (only the seed cell)", spread(grid({ hostLive = false })), 1)
  T.eq("A21c nor while a cut defers the host end", spread(grid({ hostLive = true, hostCrop = "wheat", _hostEvent = { pendingEnd = true } })), 1)
  -- boundary seeding: a conducive arc and a sure roll
  local savedM, savedR = NeighbourCrossing.boundaryMoisture, NeighbourCrossing.DISEASE_RATE
  NeighbourCrossing.boundaryMoisture = function() return 1.0 end
  NeighbourCrossing.DISEASE_RATE = 2.0
  local function seeds(f)
    local sys = HW.system({ [1] = f })
    return NeighbourCrossing:rollDiseaseCrossing(sys, 1, f, { { disease = 10 } }, 13000)
  end
  oneField("WHEAT", 4)
  T.ok("A21d control: a living host takes boundary seeding", seeds(grid({ hostLive = true, hostCrop = "wheat" })) >= 1)
  T.eq("A21b rollDiseaseCrossing seeds nothing with hostLive false", seeds(grid({ hostLive = false })), 0)
  NeighbourCrossing.boundaryMoisture, NeighbourCrossing.DISEASE_RATE = savedM, savedR
end)

-- ══════════════════════════════════════════════════════════
-- A25: THE PLANNER
-- ══════════════════════════════════════════════════════════
group("A25", function()
  oneField("WHEAT", 6)
  local f = HW.newField({ hostLive = true, hostCrop = "wheat", hostPeak = 30, diseasePressure = 12, lastCrop = "WHEAT" })
  local sys = HW.system({ [1] = f })
  sys.getFieldInfo = function() return { lastCrop = "WHEAT" } end
  local r = sys:projectRotation(1, "WHEAT")
  T.eq("A25 wheat standing at hostPeak 30: more disease for a wheat candidate", r and r.disease, "up")
  T.eq("A25b neutral for canola", sys:projectRotation(1, "CANOLA").disease, "neutral")
  f.carryRecords = { { id = "sclerotinia_stem", crop = "canola", amount = 20, avail = 1 } }
  T.eq("A25c a waiting Sclerotinia record: more disease for soybean", sys:projectRotation(1, "SOYBEAN").disease, "up")
end)

-- ══════════════════════════════════════════════════════════
-- A22: STABILITY OVER 30 YEARS (unit long run, 12 days per month)
-- ══════════════════════════════════════════════════════════
-- Wheat sown in period 7, harvested in period 5 (11 months a host); canola the same;
-- rain on 35 % of days (a fixed sequence); seasons by period (1-3 spring ...). One day per
-- month keeps the bench fast; sim4.py covers 12 days per month (spec section 2).
local function longRun(crops, years)
  setDpp(1)
  HW.reset()
  HW.farmland(1, 0, 0, 10, 10)
  HW.field(1, 0, 0, 10, 10)
  local f = HW.newField({ lastCrop = string.upper(crops[1]) })
  local sys = HW.system({ [1] = f })
  local harvests = {}
  local day = 20000
  local rainSeq = 0
  local idx = 1
  local crop = crops[1]
  HW.paint(1, string.upper(crop), 3, 1.0)
  for _ = 1, years do
    for period = 7, 18 do
      local p = ((period - 1) % 12) + 1
      g_currentMission.environment.currentSeason = math.floor((p - 1) / 3) + 1
      g_currentMission.environment.currentPeriod = p
      for _ = 1, 1 do
        rainSeq = rainSeq + 1
        RAIN = ((p * 7) % 20) < 7 and 1.0 or 0             -- the same wet months every year
        if p == 5 then                                    -- harvest
          harvests[#harvests + 1] = f.diseasePressure
          sys:onHarvest(1, HW.FRUITS[string.upper(crop)].index, 10, 0.5, 10)
          HW.paint(1, string.upper(crop), 10, 1.0)
        end
        if p == 7 then                                    -- sow the next crop
          idx = idx % #crops + 1
          crop = crops[idx]
          HW.paint(1, string.upper(crop), 3, 1.0)
          f.sownCrop = string.upper(crop); f.sownAfterEnd = true
        end
        HW.runDay(sys, day)
        day = day + 1
      end
    end
  end
  setDpp(1)
  RAIN = 1.0
  g_currentMission.environment.currentSeason = 1
  return harvests
end

group("A22", function()
  local h = longRun({ "wheat" }, 30)
  local last = { h[#h - 4], h[#h - 3], h[#h - 2], h[#h - 1], h[#h] }
  local lo, hi = math.min(unpack(last)), math.max(unpack(last))
  T.ok("A22 continuous no-till wheat settles (last 5 harvests within 1 point) below 30: "
       .. string.format("%.1f..%.1f", lo, hi), hi - lo <= 1 and hi < 30)
  local c = longRun({ "canola" }, 30)
  local lastc = { c[#c - 4], c[#c - 3], c[#c - 2], c[#c - 1], c[#c] }
  local loc, hic = math.min(unpack(lastc)), math.max(unpack(lastc))
  T.ok("A22b continuous canola settles below 80: " .. string.format("%.1f..%.1f", loc, hic), hic - loc <= 1 and hic < 80)
  local cw = longRun({ "canola", "wheat" }, 30)
  local m = 0
  for i = #cw - 5, #cw do m = math.max(m, cw[i] or 0) end
  T.ok("A22c canola-wheat stays below 40: " .. string.format("%.1f", m), m < 40)
end)

HW.restore()
