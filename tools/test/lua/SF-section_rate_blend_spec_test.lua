-- SF-section_rate_blend_spec_test.lua
--
-- The per-section rate blend of Variable Rate (installVariableRateHook, #479) and of the
-- See & Spray graduated rate (installSeeAndSprayHook, #678).
--
-- THE DEFECT THIS PINS: both hooks cleared the stored section rates at the start of the
-- tick, then blended `0.6 x previous + 0.4 x new` with the previous value read through
-- SoilSensorManager:getSectionRate, which answers 1.0 when nothing is stored. So every
-- tick blended from 1.0: MIN_RATE 0.30 was stored as 0.72, MAX_RATE 1.50 as 1.20, and the
-- `or rate` fallback never ran. Seen in game on development c03fc5eb: 0.72 where 0.30 was
-- expected.
--
-- THE FIX: clearSectionRates returns the table it cleared when the same product stored it;
-- each hook blends from that value for the section, and a section with none (or a product
-- change) takes the new rate. While Variable Rate is off, each hook clears the rates under
-- its own id (the area hook ignores any rates not stored this tick for its product).
--
-- THE ENTRY-POINT BAR: the REAL hooks are installed in production's order through
-- MAINT-232-section_sample_world.lua and driven through the class
-- Sprayer.onStartWorkAreaProcessing, the event WorkArea:onUpdateTick raises once per tick
-- (LUADOC Specializations/WorkArea.md). The REAL SoilSensorManager stores the rates. A row
-- sets what the game, the player or the save would: the soil values, the field split, the
-- product, the bought See & Spray option, the vehicle's Variable Rate switch, a section the
-- engine turns off, and the root vehicle of a trailed sprayer.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/SoilSensorManager.lua, src/specializations/SFNozzleEffects.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, tools/test/lua/MAINT-232-section_sample_world.lua

local W, boom, install, tick, section = SSW.W, SSW.boom, SSW.install, SSW.tick, SSW.section
local VR = SoilConstants.VARIABLE_RATE
local SS = SoilConstants.SEE_AND_SPRAY

local function near(a, b) return a ~= nil and b ~= nil and math.abs(a - b) < 1e-9 end
local function fmt(x) return x and string.format("%.4f", x) or "nil" end
local function rateForN(n)
    local deficit = math.max(0, VR.NUTRIENT_TARGET - n) / VR.NUTRIENT_TARGET
    return VR.MIN_RATE + deficit * (VR.MAX_RATE - VR.MIN_RATE)
end
local function field(t)
    t.zoneData = t.zoneData or {}
    t.pestPressure = t.pestPressure or 0
    t.diseasePressure = t.diseasePressure or 0
    t.weedPressure = t.weedPressure or 0
    return t
end
local function storedAt(sensorMgr, v, lat)
    local r = sensorMgr.sectionRates.boom
    return r and r[section(v, lat)]
end

-- ══════════════════════════════════════════════════════════
-- V: VARIABLE RATE (UAN32, N-only, rate from the N deficit)
-- ══════════════════════════════════════════════════════════
do
    W.weeds, W.splitX, W.endX = {}, math.huge, math.huge
    local f7 = field({ nitrogen = 80 })
    local sensorMgr = install({ [7] = f7, [8] = field({}) })
    sensorMgr:toggleVariableRate("boom")
    local v = boom("UAN32", false)

    tick(v)
    local got = storedAt(sensorMgr, v, 9)
    T.ok("V1 first tick over N 80 (at or above target): the stored weight is MIN_RATE " .. fmt(VR.MIN_RATE)
         .. ", not a blend from 1.0 (got " .. fmt(got) .. ")", near(got, VR.MIN_RATE))

    for _ = 1, 20 do tick(v) end
    got = storedAt(sensorMgr, v, 9)
    T.ok("V2 twenty ticks over the same ground: the weight stays MIN_RATE (got " .. fmt(got) .. ")",
         near(got, VR.MIN_RATE))

    f7.nitrogen = 0
    tick(v)
    got = storedAt(sensorMgr, v, 9)
    local want = VR.MIN_RATE * 0.6 + VR.MAX_RATE * 0.4
    T.ok("V3 the ground changes to N 0: one tick moves 40% of the way from last tick's MIN_RATE to MAX_RATE ("
         .. fmt(want) .. ", got " .. fmt(got) .. ")", near(got, want))

    for _ = 1, 60 do tick(v) end
    got = storedAt(sensorMgr, v, 9)
    T.ok("V4 steady over N 0: the weight reaches MAX_RATE " .. fmt(VR.MAX_RATE) .. " (got " .. fmt(got) .. ")",
         got ~= nil and math.abs(got - VR.MAX_RATE) < 1e-6)

    -- Variable Rate off for one tick clears the rates; back on, the first tick has no
    -- previous value and takes the new rate.
    sensorMgr:toggleVariableRate("boom")
    tick(v)
    T.eq("V5 Variable Rate off: no stored rates", sensorMgr.sectionRates.boom, nil)
    sensorMgr:toggleVariableRate("boom")
    f7.nitrogen = 35
    tick(v)
    got = storedAt(sensorMgr, v, 9)
    T.ok("V6 back on over N 35: the new rate " .. fmt(rateForN(35)) .. ", not a blend from 1.50 or 1.0 (got "
         .. fmt(got) .. ")", near(got, rateForN(35)))
end

-- Two fields under one boom (field 8 from x 39, lateral 14): each section blends from its
-- own value, never from another section's.
do
    W.weeds, W.splitX, W.endX = {}, 39, math.huge
    local f7, f8 = field({ nitrogen = 30 }), field({ nitrogen = 80 })
    local sensorMgr = install({ [7] = f7, [8] = f8 })
    sensorMgr:toggleVariableRate("boom")
    local v = boom("UAN32", false)
    tick(v)
    T.ok("V7 first tick: section 18 (field 8, N 80) MIN_RATE, section 15 (field 7, N 30) its own rate ("
         .. fmt(storedAt(sensorMgr, v, 18)) .. ", " .. fmt(storedAt(sensorMgr, v, 15)) .. ")",
         near(storedAt(sensorMgr, v, 18), VR.MIN_RATE) and near(storedAt(sensorMgr, v, 15), rateForN(30)))
    f7.nitrogen, f8.nitrogen = 80, 30
    tick(v)
    T.ok("V8 the two fields swap: each section moves 40% from its own last value ("
         .. fmt(storedAt(sensorMgr, v, 18)) .. ", " .. fmt(storedAt(sensorMgr, v, 15)) .. ")",
         near(storedAt(sensorMgr, v, 18), VR.MIN_RATE * 0.6 + rateForN(30) * 0.4)
         and near(storedAt(sensorMgr, v, 15), rateForN(30) * 0.6 + VR.MIN_RATE * 0.4))
    -- A section the engine turned off this tick keeps no rate (the clear still runs).
    section(v, 18).isActive = false
    tick(v)
    T.eq("V9 a section off this tick has no stored rate", storedAt(sensorMgr, v, 18), nil)
    section(v, 18).isActive = true
    f8.nitrogen = 0
    tick(v)
    T.ok("V10 back on, it has no value from last tick: it takes the new rate (got " .. fmt(storedAt(sensorMgr, v, 18)) .. ")",
         near(storedAt(sensorMgr, v, 18), VR.MAX_RATE))
end

-- ══════════════════════════════════════════════════════════
-- G: SEE & SPRAY GRADUATED RATE (insecticide, Variable Rate on)
-- ══════════════════════════════════════════════════════════
do
    W.weeds, W.splitX, W.endX = {}, math.huge, math.huge
    local f7 = field({ pestPressure = SS.FULL_RATE_PRESSURE })
    local sensorMgr = install({ [7] = f7, [8] = field({}) })
    sensorMgr:toggleVariableRate("boom")
    local v = boom("INSECTICIDE", true)

    tick(v)
    local got = storedAt(sensorMgr, v, 9)
    T.ok("G1 first tick at full-rate pest pressure: the stored weight is MAX_RATE " .. fmt(VR.MAX_RATE)
         .. ", not a blend from 1.0 (got " .. fmt(got) .. ")", near(got, VR.MAX_RATE))

    for _ = 1, 20 do tick(v) end
    got = storedAt(sensorMgr, v, 9)
    T.ok("G2 twenty ticks at the same pressure: the weight stays MAX_RATE (got " .. fmt(got) .. ")",
         near(got, VR.MAX_RATE))

    f7.pestPressure = SS.PEST_THRESHOLD
    tick(v)
    got = storedAt(sensorMgr, v, 9)
    local want = VR.MAX_RATE * 0.6 + VR.MIN_RATE * 0.4
    T.ok("G3 pressure falls to the threshold: one tick moves 40% of the way to MIN_RATE (" .. fmt(want)
         .. ", got " .. fmt(got) .. ")", near(got, want))
end

-- A section See & Spray skips this tick keeps no rate from an earlier tick (field 8 from
-- x 39, lateral 14: section 18 is on it).
do
    W.weeds, W.splitX, W.endX = {}, 39, math.huge
    local f8 = field({ pestPressure = SS.FULL_RATE_PRESSURE })
    local sensorMgr = install({ [7] = field({ pestPressure = SS.FULL_RATE_PRESSURE }), [8] = f8 })
    sensorMgr:toggleVariableRate("boom")
    local v = boom("INSECTICIDE", true)
    tick(v)
    f8.pestPressure = 0
    tick(v)
    T.ok("G4 section 18 now over no pests: skipped, and no rate kept from the last tick (got "
         .. fmt(storedAt(sensorMgr, v, 18)) .. ")",
         section(v, 18).isActive == false and storedAt(sensorMgr, v, 18) == nil)
    T.ok("G5 section 15, still over full pressure, keeps MAX_RATE", near(storedAt(sensorMgr, v, 15), VR.MAX_RATE))
end

-- ══════════════════════════════════════════════════════════
-- P: ANOTHER PRODUCT. A hook blends only from rates stored for the same product.
-- ══════════════════════════════════════════════════════════
do
    W.weeds, W.splitX, W.endX = {}, math.huge, math.huge
    local f7 = field({ nitrogen = 80, pestPressure = SS.FULL_RATE_PRESSURE })
    local sensorMgr = install({ [7] = f7, [8] = field({}) })
    sensorMgr:toggleVariableRate("boom")
    local v = boom("UAN32", true)                      -- See & Spray bought
    for _ = 1, 5 do tick(v) end                        -- UAN32 at N 80: 0.30
    v.spec_sprayer.workAreaParameters.sprayFillType = SSW.FT.UREA
    f7.nitrogen = 0
    tick(v)
    T.ok("P1 the product changes (UAN32 to UREA, N 0): the first tick takes the new rate " .. fmt(VR.MAX_RATE)
         .. ", not a blend from UAN32's 0.30 (got " .. fmt(storedAt(sensorMgr, v, 9)) .. ")", near(storedAt(sensorMgr, v, 9), VR.MAX_RATE))
    v.spec_sprayer.workAreaParameters.sprayFillType = SSW.FT.INSECTICIDE
    tick(v)
    T.ok("P2 then an insecticide on the See & Spray boom: the graduated rate starts at its own " .. fmt(VR.MAX_RATE)
         .. ", not from UREA's rates (got " .. fmt(storedAt(sensorMgr, v, 9)) .. ")", near(storedAt(sensorMgr, v, 9), VR.MAX_RATE))
end
do
    -- a sprayer without See & Spray: an insecticide gets no graduated rate, so the rates the
    -- fertilizer left must go, or they would share the insecticide's credit
    W.weeds, W.splitX, W.endX = {}, math.huge, math.huge
    local sensorMgr = install({ [7] = field({ nitrogen = 80 }), [8] = field({}) })
    sensorMgr:toggleVariableRate("boom")
    local v = boom("UAN32", false)
    tick(v)
    v.spec_sprayer.workAreaParameters.sprayFillType = SSW.FT.INSECTICIDE
    tick(v)
    T.eq("P3 an insecticide on a sprayer without See & Spray: the fertilizer's rates are cleared", sensorMgr.sectionRates.boom, nil)
end

-- ══════════════════════════════════════════════════════════
-- O: OFF. No rates are kept while Variable Rate is off.
-- ══════════════════════════════════════════════════════════
do
    W.weeds, W.splitX, W.endX = {}, math.huge, math.huge
    local sensorMgr = install({ [7] = field({ nitrogen = 80 }), [8] = field({}) })
    sensorMgr:toggleVariableRate("boom")
    local v = boom("UAN32", false)
    tick(v)
    g_SoilFertilityManager.settings.variableRateEnabled = false
    tick(v)
    T.eq("O1 the Variable Rate setting turned off: the stored rates are cleared", sensorMgr.sectionRates.boom, nil)
end
do
    -- a trailed See & Spray sprayer: See & Spray stores under the sprayer's id, Variable Rate
    -- clears under the tractor's
    W.weeds, W.splitX, W.endX = {}, math.huge, math.huge
    local sensorMgr = install({ [7] = field({ pestPressure = SS.FULL_RATE_PRESSURE }), [8] = field({}) })
    sensorMgr:toggleVariableRate("boom")
    local v = boom("INSECTICIDE", true)
    v.rootVehicle = { id = "tractor" }
    tick(v)
    T.ok("O2 a trailed See & Spray sprayer stores the graduated rate under its own id", near(storedAt(sensorMgr, v, 9), VR.MAX_RATE))
    sensorMgr:toggleVariableRate("boom")
    tick(v)
    T.eq("O3 Variable Rate off for it: its rates are cleared", sensorMgr.sectionRates.boom, nil)
end

SSW.restore()
